"""Recolour the Black Dog sleeve and glove for the CCA pilot's first-person arms.

    python Tools/CockpitsAndRigs/Build-SSPiloArmTexture.py [--game DIR]

Reads the stock bdspilo_D.dds (the UV layout of the borrowed arms) and writes
Assets/Textures/cr_sspilo_arm_D.dds: 1024^2 DXT1 with mips, the cloth in the red
of the stock CCA suit (sspilo_D.dds), the glove in dark leather brown. Texels the
arms do not use are filled flat so they compress away.
"""
import argparse
import io
import os
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

THIS_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(THIS_DIR))
from pilot_fp_rig import ROOT, MeshSerializer  # noqa: E402

GOG_GAME = r"C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux"
SIZE = 1024
SUIT = np.array([0.62, 0.105, 0.075])   # brightest worn cloth on sspilo_D
GLOVE = np.array([0.30, 0.20, 0.16])


def uv_mask(want_glove: bool) -> np.ndarray:
    """Texels used by the arm submesh: the glove (finger/hand bones) or the sleeve."""
    from PIL import ImageDraw
    from pilot_fp_rig import SkeletonSerializer
    fixes = ROOT / "Assets" / "ModelFixes"
    with (fixes / "sspilo_fp.mesh").open("rb") as fh:
        sm = list(MeshSerializer(fh, ogre_space=True).read().submeshes())[3]
    with (fixes / "sspilo_fp.skeleton").open("rb") as fh:
        names = {b.handle: b.name for b in SkeletonSerializer(fh, ogre_space=True).read().bones()}
    best = {}
    for a in sm.bone_assignments():
        if a.weight > best.get(a.vertex_index, (0.0, 0))[0]:
            best[a.vertex_index] = (a.weight, a.bone_index)
    glove = {v for v, (_, h) in best.items() if "Hand" in names[h] or "Finger" in names[h]}
    vd = sm.vertex_data
    el = next(e for e in vd.vertex_declaration.vertex_element_list if int(e.semantic) == 7)  # VES_TEXTURE_COORDINATES
    vb = vd.get_vertex_buffer(el.source)
    buf = bytes(vb.buffer)
    uv = [struct.unpack_from("<2f", buf, i * vb.vertex_size + el.offset) for i in range(vd.vertex_count)]
    im = Image.new("L", (SIZE, SIZE), 0)
    draw = ImageDraw.Draw(im)
    for tri in np.array(sm.get_index_array()).reshape(-1, 3):
        if (sum(int(v) in glove for v in tri) >= 2) == want_glove:
            draw.polygon([(uv[v][0] % 1.0 * SIZE, uv[v][1] % 1.0 * SIZE) for v in tri], fill=255, outline=255)
    return np.asarray(im, dtype=np.float32) / 255.0


def pad_edges(img: np.ndarray, used: np.ndarray, steps: int = 10) -> np.ndarray:
    """Grow the used texels outward from inside the seams. The outermost texels go
    too: the source blends its light grey background into them."""
    known = np.asarray(Image.fromarray((used * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(5))) > 127
    for _ in range(steps):
        total, count = np.zeros_like(img), np.zeros(known.shape, dtype=np.float32)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)):
            k = np.roll(known, (dy, dx), (0, 1))
            total += np.roll(img, (dy, dx), (0, 1)) * k[..., None]
            count += k
        grow = ~known & (count > 0)
        img = np.where(grow[..., None], total / np.maximum(count, 1)[..., None], img)
        known |= grow
    return np.where(known[..., None], img, SUIT * 0.25)


def dxt1_mips(img: Image.Image) -> bytes:
    levels, head = [], None
    while True:
        buf = io.BytesIO()
        img.save(buf, "DDS", pixel_format="DXT1")
        data = buf.getvalue()
        head = head or bytearray(data[:128])
        levels.append(data[128:])
        if img.size == (1, 1):
            break
        img = img.resize((max(1, img.size[0] // 2), max(1, img.size[1] // 2)), Image.Resampling.LANCZOS)
    struct.pack_into("<I", head, 8, struct.unpack_from("<I", head, 8)[0] | 0x20000)
    struct.pack_into("<I", head, 28, len(levels))
    struct.pack_into("<I", head, 108, struct.unpack_from("<I", head, 108)[0] | 0x400008)
    return bytes(head) + b"".join(levels)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--game", default=GOG_GAME)
    args = ap.parse_args()
    src = next(p for p in Path(args.game, "BZ_ASSETS", "pc", "textures").rglob("*") if p.name.lower() == "bdspilo_d.dds")
    a = np.asarray(Image.open(src).convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS), dtype=np.float32) / 255.0
    lum = a @ np.array([0.30, 0.59, 0.11], dtype=np.float32)
    sleeve, glove = uv_mask(False), uv_mask(True)
    out = np.zeros_like(a) + SUIT * 0.25
    for mask, tint in ((sleeve, SUIT), (glove, GLOVE)):
        ref = np.percentile(lum[mask > 0.5], 92)
        shade = np.clip(lum / ref, 0.0, 1.35)[..., None]
        out = np.where(mask[..., None] > 0.5, shade * tint + 0.10 * np.clip(shade - 0.9, 0, 1), out)
    out = pad_edges(out.astype(np.float32), np.maximum(sleeve, glove))
    img = Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")
    dst = ROOT / "Assets" / "Textures" / "cr_sspilo_arm_D.dds"
    dst.write_bytes(dxt1_mips(img))
    print(f"wrote {dst.relative_to(ROOT)} ({os.path.getsize(dst)} bytes)")


if __name__ == "__main__":
    main()
