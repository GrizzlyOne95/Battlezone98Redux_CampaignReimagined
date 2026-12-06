#!/usr/bin/env python
"""Bake per-texel roughness into the alpha of the unit/building ACT maps.

The ACT maps (Assets/Textures/*_ACT.dds, RGB = AO / curvature (0.5 flat) /
thickness) ship as DXT1 with no alpha. This writes a derived perceptual
roughness into alpha and re-encodes them BC3 (texconv -sepalpha). OpenShim's
Enhanced unit shader reads it when [DX11Enhanced] ActRoughness = 1; alpha 1.0
(any DXT1 or the neutral default) means "no data" there, so every stored value
stays inside [0.12, 0.92] (the shader's OSE_PBR_MIN/MAX_ROUGHNESS).

Pairing: each ACT map is named by the CR_BZBase material blocks that set
`ACTMap`; the same block (after inheritance) names its SpecularMap,
EmissiveMap and $shininess, all on the same UV0. An ACT map whose materials
disagree on the specular or emissive map, whose specular map cannot be found,
or that is a 4x4 placeholder (no bake) is skipped and listed. When they
disagree only on $shininess (cockpit overlays inherit 32), the material named
after the map (avtank00 for avtank00_ACT.dds) sets it; with no such material
the map is skipped. The diffuse map is not an input.

Heuristic (perceptual roughness, per texel at ACT resolution):
  t      = saturate((L - 0.03) / (0.40 - 0.03)), L = specular luminance (shader
           weights) on an absolute scale shared by every map: spec 0.40+ (bright
           painted metal) reads glossy, spec 0.03 or less (dirt, rubber, concrete) matte
  h      = lerp(0.88, 0.22, t)
  h     -= 0.10 * convex           convex = saturate((curvature - 0.5) * 4): worn edges
  h     += 0.15 * crevice          crevice = 1 - smoothstep(0.10, 0.60, AO)
  h      = lerp(h, 0.15, smoothstep(0.05, 0.30, emissive max channel))
  Not anchored to today's derive_legacy_roughness(shininess, spec) (about 0.37
  for $shininess 127): the map sets the absolute gloss, so a dull map reads
  rougher overall and bright metal glossier. legacyMean stays in the sidecar.
  alpha  = clamp(round(h * 255), 31, 234)

Idempotent: ACT and CR-owned inputs are read from git at --base-ref, never the
working tree; stock specular/emissive maps come from --stock-dir (hashes
recorded). Writes Tools/UnitsAndBuildings/act_roughness.json.

  py -E -P Tools/UnitsAndBuildings/Build-ActRoughness.py [--only avtank00_ACT.dds,...]
        [--base-ref <commit>] [--stock-dir <BZ_ASSETS/pc/textures>] [--preview-dir <dir>] [--dry-run]
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bcdds import save_bc, texconv_path, bc_dds_problem  # noqa: E402

DEFAULT_BASE = "c2be5e8034360cb796e26853ac906a80fa08ba29"
DEFAULT_STOCK = r"C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux\BZ_ASSETS\pc\textures"
TEXTURES = "Assets/Textures/"
SIDECAR = ROOT / "Tools/UnitsAndBuildings/act_roughness.json"
BASES = {"CR_BZBase", "CR_BZBaseCockpit"}
DEFAULT_SHININESS = 32.0  # CR_BZBase / CR_BZBaseCockpit
BLOCK = re.compile(r"^material[ \t]+(\S+)(?:[ \t]*:[ \t]*(\S+))?[^{]*?\{.*?\n\}", re.S | re.M)
ALIAS = re.compile(r"^\s*set_texture_alias\s+(\w+)\s+(\S+)", re.M)
SHININESS = re.compile(r'^\s*set\s+\$shininess\s+"([^"]+)"', re.M)

MIN_R, MAX_R = 0.12, 0.92           # OSE_PBR_MIN/MAX_ROUGHNESS
ALPHA_LO, ALPHA_HI = 31, 234         # ceil(0.12 * 255), floor(0.92 * 255)
ALPHA_SAFE_MAX = 244                 # shader treats >= 0.96 (244.8) as "no data"; BC3 alpha
                                     # endpoints overshoot a flat 234 block by up to ~7
ROUGH_DULL, ROUGH_GLOSSY = 0.88, 0.22
SPEC_DULL, SPEC_GLOSSY = 0.03, 0.40          # absolute specular luminance end points
CONVEX_SMOOTH, CREVICE_ROUGH = 0.10, 0.15
EMISSIVE_ROUGHNESS = 0.15
MIP_CHECK_LEVELS = (2, 4, 5)                # 128, 32, 16 px; 8 px and below sit on BC1 565 steps (8/255 blue)
MIP_TOLERANCE = 8.0                  # of 255, per RGB channel mean vs the pristine mip 0


def sha(data):
    return hashlib.sha256(data).hexdigest()


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True).stdout


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def decode(raw, name, tmp):
    """Decode mip 0 of a DDS (via texconv) or a PNG to float RGBA in 0..1."""
    if raw[:4] != b"DDS ":
        from io import BytesIO
        return np.asarray(Image.open(BytesIO(raw)).convert("RGBA"), np.float32) / 255.0
    src = Path(tmp) / "in.dds"
    src.write_bytes(raw)
    out = Path(tmp) / "out"
    out.mkdir(exist_ok=True)
    subprocess.run([str(texconv_path()), "-nologo", "-ft", "png", "-f", "R8G8B8A8_UNORM", "-y",
                    "-o", str(out), str(src)], check=True, stdout=subprocess.DEVNULL)
    return np.asarray(Image.open(out / "in.png").convert("RGBA"), np.float32) / 255.0


def mip_chain(raw, tmp, width, height):
    """Every mip of a BC DDS decoded to RGBA8 arrays (texconv keeps the chain)."""
    src = Path(tmp) / "mip.dds"
    src.write_bytes(raw)
    out = Path(tmp) / "mipout"
    out.mkdir(exist_ok=True)
    subprocess.run([str(texconv_path()), "-nologo", "-ft", "dds", "-f", "R8G8B8A8_UNORM", "-y",
                    "-o", str(out), str(src)], check=True, stdout=subprocess.DEVNULL)
    data = (out / "mip.dds").read_bytes()
    offset = 148 if data[84:88] == b"DX10" else 128
    levels = []
    for level in range(max(width, height).bit_length()):
        w, h = max(1, width >> level), max(1, height >> level)
        levels.append(np.frombuffer(data, np.uint8, w * h * 4, offset).reshape(h, w, 4))
        offset += w * h * 4
    return levels


def resample(img, shape):
    if img.shape[:2] == shape:
        return img
    rgba = Image.fromarray(np.clip(img * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA")
    return np.asarray(rgba.resize((shape[1], shape[0]), Image.BOX), np.float32) / 255.0


def legacy_roughness(shininess, spec_mask):
    """openshim_enhanced_base-sm4.hlsl derive_legacy_roughness (before normal-variance filtering)."""
    alpha = np.sqrt(2.0 / (max(shininess, 0.0) + 2.0))
    base = np.clip(np.sqrt(alpha), MIN_R, MAX_R)
    return np.clip(base * (1.0 - (spec_mask - 0.5) * 2.0 * 0.10), MIN_R, MAX_R)


def bake(act, spec, emissive, shininess):
    """Return (roughness in 0..1 at ACT resolution, stats). Inputs are float RGBA at ACT size."""
    lum = spec[..., :3] @ np.array([0.299, 0.587, 0.114], np.float32)
    lo, hi = np.percentile(lum, [2, 98])
    t = np.clip((lum - SPEC_DULL) / (SPEC_GLOSSY - SPEC_DULL), 0.0, 1.0)
    h = ROUGH_DULL + (ROUGH_GLOSSY - ROUGH_DULL) * t
    h -= CONVEX_SMOOTH * np.clip((act[..., 1] - 0.5) * 4.0, 0.0, 1.0)
    h += CREVICE_ROUGH * (1.0 - smoothstep(0.10, 0.60, act[..., 0]))
    legacy = legacy_roughness(shininess, np.clip(lum, 0.0, 1.0))
    if emissive is not None:
        h = h + (EMISSIVE_ROUGHNESS - h) * smoothstep(0.05, 0.30, emissive[..., :3].max(-1))
    h = np.clip(h, MIN_R, MAX_R)
    stats = {"legacyMean": round(float(legacy.mean()), 4), "mean": round(float(h.mean()), 4),
             "p5": round(float(np.percentile(h, 5)), 4), "p95": round(float(np.percentile(h, 95)), 4),
             "specP2": round(float(lo), 4), "specP98": round(float(hi), 4)}
    return h, legacy, stats


def load_materials():
    mats = {}
    for mf in sorted((ROOT / "Materials").glob("*.material")):
        for m in BLOCK.finditer(mf.read_bytes().decode("utf-8", "replace")):
            body = m.group(0)
            shin = SHININESS.search(body)
            mats[m.group(1)] = (m.group(2), {a.group(1): a.group(2) for a in ALIAS.finditer(body)},
                                float(shin.group(1).split()[0]) if shin else None)
    return mats


def resolved(mats, name, seen=()):
    """(aliases, shininess, inherits CR_BZBase) after walking the parent chain."""
    parent, aliases, shin = mats[name]
    if parent in mats and parent not in seen:
        pa, ps, pb = resolved(mats, parent, seen + (name,))
        return {**pa, **aliases}, shin if shin is not None else ps, pb or parent in BASES
    return aliases, shin if shin is not None else DEFAULT_SHININESS, parent in BASES


def pairings(mats):
    """ACT file (lower case) -> (set of (specular, emissive) over every material using it,
    set of their shininess values, shininess of the material named after the ACT stem or None)."""
    out = {}
    for name in mats:
        aliases, shin, base = resolved(mats, name)
        if base and "ACTMap" in aliases:
            act = aliases["ACTMap"].lower()
            emissive = aliases.get("EmissiveMap", "").lower()
            maps, shins, primary = out.get(act, (set(), set(), None))
            maps.add((aliases.get("SpecularMap", "white.png").lower(), "" if emissive in ("", "black.dds") else emissive))
            shins.add(shin)
            if name.lower() + "_act.dds" == act:
                primary = shin
            out[act] = (maps, shins, primary)
    return out


class Sources:
    """CR textures from git at the base ref first (they shadow stock), then the stock folder."""

    def __init__(self, base_ref, stock_dir):
        self.base_ref = base_ref
        listing = git("ls-tree", "-r", "--name-only", base_ref, "--", TEXTURES).decode().splitlines()
        self.cr = {Path(p).name.lower(): p for p in listing}
        self.stock = {p.name.lower(): p for p in Path(stock_dir).rglob("*")
                      if p.suffix.lower() in (".dds", ".png")} if Path(stock_dir).is_dir() else {}

    def get(self, name):
        """(bytes, origin) or (None, None)."""
        if name in self.cr:
            return git("show", f"{self.base_ref}:{self.cr[name]}"), "cr:" + self.cr[name]
        if name in self.stock:
            return self.stock[name].read_bytes(), "stock:" + self.stock[name].name
        return None, None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base-ref", default=DEFAULT_BASE)
    ap.add_argument("--stock-dir", default=DEFAULT_STOCK)
    ap.add_argument("--only", help="comma-separated ACT file names (pilot set); default all")
    ap.add_argument("--preview-dir", help="write <act>.png: spec | ACT rgb | legacy roughness | baked roughness")
    ap.add_argument("--dry-run", action="store_true", help="compute and verify, write no textures/sidecar")
    args = ap.parse_args()

    src = Sources(args.base_ref, args.stock_dir)
    if not src.stock:
        raise SystemExit(f"stock texture folder {args.stock_dir} is missing or empty; pass --stock-dir")
    pairs = pairings(load_materials())
    acts = sorted(n for n in src.cr if n.endswith("_act.dds"))
    if args.only:
        wanted = {n.strip().lower() for n in args.only.split(",")}
        missing = wanted - set(acts)
        if missing:
            raise SystemExit(f"--only names not found at {args.base_ref}: {sorted(missing)}")
        acts = [n for n in acts if n in wanted]

    previous = json.loads(SIDECAR.read_text()) if SIDECAR.is_file() else {"files": {}, "skipped": {}}
    entries, skipped = dict(previous.get("files", {})), dict(previous.get("skipped", {}))
    worst_mip, worst_alpha = 0.0, 0
    with tempfile.TemporaryDirectory() as tmp:
        for act_name in acts:
            path = src.cr[act_name]
            file_name = Path(path).name
            entries.pop(file_name, None)
            skipped.pop(file_name, None)
            combos, shins, primary = pairs.get(act_name, (None, set(), None))
            act_raw = git("show", f"{args.base_ref}:{path}")
            w, h = (int.from_bytes(act_raw[16:20], "little"), int.from_bytes(act_raw[12:16], "little"))
            reason = None
            if not combos:
                reason = "no CR_BZBase material sets it as ACTMap"
            elif len(combos) > 1:
                reason = "materials disagree on specular/emissive: " + "; ".join(
                    f"{s}|{e or '-'}" for s, e in sorted(combos))
            elif len(shins) > 1 and primary is None:
                reason = "materials disagree on shininess and none is named after the map: " + ", ".join(
                    f"{v:g}" for v in sorted(shins))
            elif max(w, h) < 64:
                reason = f"{w}x{h} placeholder, no bake"
            if reason is None:
                spec_name, emis_name = next(iter(combos))
                # Cockpit overlays (CR_BZBaseCockpit, default 32) often reuse the hull's ACT map;
                # the hull material named after the map sets the anchor.
                shininess = primary if primary is not None else next(iter(shins))
                spec_raw, spec_origin = src.get(spec_name)
                emis_raw, emis_origin = src.get(emis_name) if emis_name else (None, None)
                if spec_raw is None:
                    reason = f"specular {spec_name} not found in CR or stock"
                elif emis_name and emis_raw is None:
                    reason = f"emissive {emis_name} not found in CR or stock"
            if reason:
                skipped[file_name] = reason
                print(f"SKIP {file_name}: {reason}", flush=True)
                continue

            act = decode(act_raw, act_name, tmp)
            spec = resample(decode(spec_raw, spec_name, tmp), act.shape[:2])
            emis = resample(decode(emis_raw, emis_name, tmp), act.shape[:2]) if emis_raw else None
            rough, legacy, stats = bake(act, spec, emis, shininess)

            out = np.clip(act * 255.0 + 0.5, 0, 255).astype(np.uint8)
            out[..., 3] = np.clip(np.rint(rough * 255.0), ALPHA_LO, ALPHA_HI).astype(np.uint8)
            target = (ROOT / path) if not args.dry_run else Path(tmp) / file_name
            save_bc(Image.fromarray(out, "RGBA"), target, "BC3_UNORM", separate_alpha=True)
            o_raw = target.read_bytes()
            problem = bc_dds_problem(o_raw, w, h, b"DXT5")
            if problem:
                raise SystemExit(f"{file_name}: {problem}")
            # Reference is the pristine mip-0 mean, not the pristine mips: the baked chains carry
            # their own padding drift (abcomm mip 7 is +26 in B). A box-filtered chain keeps the
            # mean; an alpha-weighted one (no -sepalpha) does not.
            after = mip_chain(o_raw, tmp, w, h)
            ref = act[..., :3].reshape(-1, 3).mean(0) * 255.0
            levels = [lv for lv in MIP_CHECK_LEVELS if lv < len(after)]
            drift = max(float(np.abs(ref - after[lv][..., :3].reshape(-1, 3).mean(0)).max()) for lv in levels)
            alpha_lo = min(int(m[..., 3].min()) for m in after)
            alpha_hi = max(int(m[..., 3].max()) for m in after)
            if drift > MIP_TOLERANCE:
                raise SystemExit(f"{file_name}: mip RGB mean drifted {drift:.1f}/255 at mips {levels}")
            if alpha_hi > ALPHA_SAFE_MAX:
                raise SystemExit(f"{file_name}: encoded alpha reaches {alpha_hi}; the shader would read it as no data")
            worst_mip, worst_alpha = max(worst_mip, drift), max(worst_alpha, alpha_hi)
            entries[file_name] = {"specular": spec_origin, "emissive": emis_origin, "shininess": shininess,
                                  "inputSha256": sha(act_raw), "specularSha256": sha(spec_raw),
                                  "emissiveSha256": sha(emis_raw) if emis_raw else None,
                                  "outputSha256": sha(o_raw), "outputBytes": len(o_raw), "inputBytes": len(act_raw),
                                  "mipRgbDrift": round(drift, 2), "alphaRange": [alpha_lo, alpha_hi], **stats}
            print(f"{file_name}: shin {shininess:g} legacy {stats['legacyMean']:.3f} -> mean {stats['mean']:.3f} "
                  f"p5 {stats['p5']:.3f} p95 {stats['p95']:.3f} mipdrift {drift:.2f} alpha {alpha_lo}..{alpha_hi}", flush=True)
            if args.preview_dir:
                pd = Path(args.preview_dir)
                pd.mkdir(parents=True, exist_ok=True)
                grey = lambda x: np.repeat(x[..., None], 3, -1)  # noqa: E731
                strip = np.concatenate([spec[..., :3], act[..., :3], grey(legacy), grey(rough)], axis=1)
                Image.fromarray(np.clip(strip * 255 + 0.5, 0, 255).astype(np.uint8)).save(pd / (file_name[:-4] + ".png"))

    done = len(entries)
    print(f"\nbaked {done}, skipped {len(skipped)}; worst mip RGB drift {worst_mip:.2f}/255, worst alpha {worst_alpha}")
    if args.dry_run:
        return
    payload = sum(e["outputBytes"] - e["inputBytes"] for e in entries.values())
    sidecar = {"schema": "cr-act-roughness-v1", "baseRef": args.base_ref, "separateAlphaMips": True,
               "alphaRange": [ALPHA_LO, ALPHA_HI], "noDataAlpha": 255,
               "method": __doc__.split("Heuristic")[1].split("Idempotent")[0].strip(),
               "addedBytes": payload, "files": dict(sorted(entries.items())), "skipped": dict(sorted(skipped.items()))}
    SIDECAR.write_text(json.dumps(sidecar, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
