#!/usr/bin/env python
"""Bake horizon-based ambient occlusion from the HD terrain pack height maps
(alpha of each *_n.dds) into the paired diffuse slice colour.

Idempotent: inputs are always read from git at --base-ref (never from the
working tree), so re-running never compounds. Writes Tools/TerrainHD/height_ao.json.

  py -E -P Tools/Terrain/Bake-TerrainHeightAO.py [--strength 0.6] [--radius 0.4]
        [--base-ref <commit>] [--preview-dir <dir> --preview-worlds ga,ma,mn]
"""
import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bcdds import save_bc, texconv_path, bc_dds_problem  # noqa: E402

DEFAULT_BASE = "49ceca9baef8b29875ae5d587cb3a0c7f9280e31"
DIFFUSE_SLOTS = [0, 1, 2, 3, 9, 10, 11, 12]
NORMAL_SLOTS = [5, 6, 7, 8, 14, 15, 16, 17]
TEXTURES = "Assets/Textures/"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def git_show(ref, relative):
    return subprocess.run(["git", "-C", str(ROOT), "show", f"{ref}:{relative}"],
                          check=True, capture_output=True).stdout


def decode_dds(raw, tmp):
    """Decode mip 0 of a BC DDS to an RGBA uint8 array via texconv."""
    src = Path(tmp) / "in.dds"
    src.write_bytes(raw)
    out = Path(tmp) / "out"
    out.mkdir(exist_ok=True)
    subprocess.run([str(texconv_path()), "-nologo", "-ft", "png", "-f", "R8G8B8A8_UNORM", "-y",
                    "-o", str(out), str(src)], check=True, stdout=subprocess.DEVNULL)
    return np.asarray(Image.open(out / "in.png").convert("RGBA")).copy()


MIP_CHECK_LEVELS = (4, 7, 9)
MIP_TOLERANCE = 8.0  # of 255, per RGB channel mean


def mip_means(raw, tmp, size=2048):
    """Per-channel RGB mean of the chosen mip levels (texconv decodes the BC chain to RGBA8)."""
    src = Path(tmp) / "mip.dds"
    src.write_bytes(raw)
    out = Path(tmp) / "mipout"
    out.mkdir(exist_ok=True)
    subprocess.run([str(texconv_path()), "-nologo", "-ft", "dds", "-f", "R8G8B8A8_UNORM", "-y",
                    "-o", str(out), str(src)], check=True, stdout=subprocess.DEVNULL)
    data = (out / "mip.dds").read_bytes()
    offset = 148 if data[84:88] == b"DX10" else 128
    result = {}
    for level in range(max(MIP_CHECK_LEVELS) + 1):
        side = max(1, size >> level)
        count = side * side * 4
        if level in MIP_CHECK_LEVELS:
            px = np.frombuffer(data, np.uint8, count, offset).reshape(-1, 4)
            result[level] = px[:, :3].mean(axis=0)
        offset += count
    return result


def height_ao(alpha, height_m, repeat_m, radius_m, directions=16, steps=16):
    """Cosine-weighted horizon AO (1 = open) on a wrapped height field."""
    size = alpha.shape[0]
    texel = repeat_m / size
    h = gaussian_filter(alpha.astype(np.float32) / 255.0, 1.0, mode="wrap") * height_m
    radius_px = max(2.0, radius_m / texel)
    # Distances grow geometrically so near contact detail is well sampled.
    dist = np.unique(np.maximum(1, np.round(radius_px * np.geomspace(0.05, 1.0, steps))).astype(int))
    occ = np.zeros_like(h)
    for k in range(directions):
        a = 2 * np.pi * (k + 0.5) / directions
        slope = np.zeros_like(h)
        for d in dist:
            dx, dy = int(round(np.cos(a) * d)), int(round(np.sin(a) * d))
            if dx == 0 and dy == 0:
                continue
            metres = np.hypot(dx, dy) * texel
            rise = np.roll(h, (-dy, -dx), axis=(0, 1)) - h
            fall = 1.0 - (metres / radius_m) ** 2 if metres < radius_m else 0.0
            slope = np.maximum(slope, rise / metres * fall)
        occ += slope * slope / (1.0 + slope * slope)  # sin^2(horizon elevation)
    return np.clip(1.0 - occ / directions, 0.0, 1.0)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--strength", type=float, default=0.6)
    ap.add_argument("--radius", type=float, default=0.4, help="AO radius in metres")
    ap.add_argument("--base-ref", default=DEFAULT_BASE)
    ap.add_argument("--preview-dir")
    ap.add_argument("--preview-worlds", default="GA,MA,MN", help="material prefixes")
    ap.add_argument("--dry-run", action="store_true", help="compute stats and previews, write no textures/sidecar")
    args = ap.parse_args()

    materials = json.loads((ROOT / "Config/cr_terrain_hd.json").read_text())["materials"]
    entries, stats, mip_worst = {}, {}, {}
    previews = {p.strip().upper() for p in args.preview_worlds.split(",")}
    done = set()
    with tempfile.TemporaryDirectory() as tmp:
        for name, mat in materials.items():
            paint = mat.get("paint")
            if not paint:
                continue
            prefix = name.split("_")[0]
            for i, repeat in enumerate(paint["repeatMeters"]):
                diffuse = mat["tiles"][str(DIFFUSE_SLOTS[i])]
                normal = mat["tiles"][str(NORMAL_SLOTS[i])]
                if diffuse in done:
                    raise SystemExit(f"{diffuse} is bound twice; cannot bake per-layer")
                done.add(diffuse)
                d_raw = git_show(args.base_ref, TEXTURES + diffuse)
                n_raw = git_show(args.base_ref, TEXTURES + normal)
                for raw in (d_raw, n_raw):
                    problem = bc_dds_problem(raw, 2048, 2048, b"DXT5")
                    if problem:
                        raise SystemExit(f"{diffuse}/{normal} at {args.base_ref}: {problem}")
                d = decode_dds(d_raw, tmp)
                n = decode_dds(n_raw, tmp)
                ao = height_ao(n[:, :, 3], paint["heightMeters"][i], repeat, args.radius)
                factor = 1.0 + (ao - 1.0) * args.strength
                factor /= factor.mean()  # mean-preserving: keeps the accepted per-layer palette
                scaled = np.rint(d[:, :, :3] * factor[:, :, None])
                clipped = int(np.count_nonzero(scaled > 255))
                out = d.copy()
                out[:, :, :3] = np.clip(scaled, 0, 255).astype(np.uint8)
                path = ROOT / TEXTURES / diffuse
                target = path if not args.dry_run else Path(tmp) / diffuse
                save_bc(Image.fromarray(out, "RGBA"), target, "BC3_UNORM", separate_alpha=True)
                o_raw = target.read_bytes()
                o_sha = sha(o_raw)
                # Reference is the pristine full-resolution mean, not the pristine mips: some
                # pristine chains were encoded alpha-weighted (e.g. Moon L2 mip 9 is +6 off its own mip 0).
                ref = d[:, :, :3].reshape(-1, 3).mean(axis=0)
                before = {lv: ref for lv in MIP_CHECK_LEVELS}
                after = mip_means(o_raw, tmp)
                worst = max(float(np.abs(before[lv] - after[lv]).max()) for lv in MIP_CHECK_LEVELS)
                mip_worst[prefix] = max(mip_worst.get(prefix, 0.0), worst)
                if worst > MIP_TOLERANCE:
                    raise SystemExit(f"{diffuse}: mip colour mean drifted {worst:.1f}/255 (> {MIP_TOLERANCE}) at mips "
                                     f"{MIP_CHECK_LEVELS}; the encode is not preserving the chain")
                entries[diffuse] = {"material": name, "layer": i, "normal": normal,
                                    "repeatMeters": repeat, "heightMeters": paint["heightMeters"][i],
                                    "inputSha256": sha(d_raw), "normalSha256": sha(n_raw), "outputSha256": o_sha, "clippedChannelValues": clipped,
                                    "clippedFraction": clipped / scaled.size}
                q = np.percentile(ao, [1, 5, 50])
                stats.setdefault(prefix, []).append(
                    (float(ao.mean()), float(q[0]), float(ao.min()), float(out[:, :, :3].mean() / d[:, :, :3].mean()), clipped / scaled.size))
                print(f"{name} L{i} {diffuse}: ao mean {ao.mean():.3f} p1 {q[0]:.3f} min {ao.min():.3f} "
                      f"colour x{(out[:, :, :3].mean() / d[:, :, :3].mean()):.3f} clip {100 * clipped / scaled.size:.3f}%", flush=True)
                if args.preview_dir and prefix in previews:
                    pd = Path(args.preview_dir)
                    pd.mkdir(parents=True, exist_ok=True)
                    c = slice(512, 1536)
                    pair = np.concatenate([d[c, c, :3], out[c, c, :3]], axis=1)
                    Image.fromarray(pair).save(pd / f"{prefix}_L{i}_{diffuse[:-4]}.png")
    print("\nPer-world AO (layer mean of: ao mean, ao p1, ao min, colour factor mean)")
    for prefix, rows in stats.items():
        a = np.array(rows)
        print(f"{prefix}: layers {len(rows)} ao_mean {a[:, 0].mean():.3f} ao_p1 {a[:, 1].mean():.3f} "
              f"ao_min {a[:, 2].min():.3f} colour {a[:, 3].mean():.3f} clip% {100 * a[:, 4].mean():.3f}")
    print("Worst mip 4/7/9 RGB-mean difference vs pristine mip 0 mean (of 255): "
          + ", ".join(f"{k} {v:.2f}" for k, v in mip_worst.items()))
    if args.dry_run:
        side = ROOT / "Tools/TerrainHD/height_ao.json"
        if side.is_file():
            old = json.loads(side.read_text())["files"]
            same = sum(1 for k, v in entries.items() if old.get(k, {}).get("outputSha256") == v["outputSha256"])
            print(f"IDEMPOTENCY: {same}/{len(entries)} would-be output sha256 match the sidecar")
    if not args.dry_run:
        sidecar = {"schema": "cr-terrain-height-ao-v1", "baseRef": args.base_ref,
                   "strength": args.strength, "meanPreserving": True, "separateAlphaMips": True, "radiusMeters": args.radius,
                   "method": "16-direction cosine-weighted horizon AO on wrapped alpha height; factor = lerp(1, ao, strength) normalised to mean 1 per layer; rgb *= factor (clipped to 255); alpha untouched",
                   "files": dict(sorted(entries.items()))}
        (ROOT / "Tools/TerrainHD/height_ao.json").write_text(json.dumps(sidecar, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
