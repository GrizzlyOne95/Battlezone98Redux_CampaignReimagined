#!/usr/bin/env python3
"""Convert the ground-kickup sprite art for CRWake to DDS.

    python Tools/TexturesAndSky/Build-KickupTextures.py SOURCE_DIR

SOURCE_DIR holds cr_kick_regolith.png, cr_kick_ice.png, cr_kick_clod.png and
cr_kick_puff.png: 256x256 RGBA cut-outs (alpha from brightness, transparent
edges). Each becomes Assets/Textures/<name>.dds, DXT5 with a full mip chain,
the same layout as the shipped cr_*.dds weather art. Needs Pillow.

    python Tools/TexturesAndSky/Build-KickupTextures.py --cut-ice

Cuts four single shards out of the SHIPPED Assets/Textures/cr_kick_ice.dds (alpha connected
components) and writes cr_kick_ice_a..d.dds: 128x128, one shard centred on a transparent canvas
with room to rotate, soft alpha edges kept. Deterministic; the CRWake/*Chips_A..D systems use them
(Ogre particles cannot pick a sheet cell). Needs Pillow, numpy and scipy.

    python Tools/TexturesAndSky/Build-KickupTextures.py --cut-regolith

The same for the SHIPPED cr_kick_regolith.dds -> cr_kick_regolith_a..d.dds: the four largest rocks
(the faint dust haze never reaches the alpha threshold), used by CRWake/RegolithChips_A..D and
CR/Moon/KickDust_A..D.

    python Tools/TexturesAndSky/Build-KickupTextures.py --cut-clod

The same for the SHIPPED cr_kick_clod.dds -> cr_kick_clod_a..d.dds: the four largest compact dirt clods (CRWake
MudClods_A..D and GrassBits_A..D). The sheet's green blades fuse with clods or each other at every alpha
threshold (and carry stray pixels), so they are not cut.

    python Tools/TexturesAndSky/Build-KickupTextures.py --make-puff-variants

Writes cr_kick_puff_b..d.dds: procedurally generated shape variants of the SHIPPED cr_kick_puff.dds (which stays
variant A), for the Mars and Venus wake dust (CRWake/MarsDust_*, AshDust_*). Needs Pillow and numpy.

    python Tools/TexturesAndSky/Build-KickupTextures.py --cut-snow

The same for the SHIPPED cr_snow.dds -> cr_snow_a..d.dds: two star flakes and two clumps (the weather snow and
Europa ice templates, split into four sibling systems per layer).
"""
import io
import struct
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "Assets" / "Textures"
NAMES = ("cr_kick_regolith", "cr_kick_ice", "cr_kick_clod", "cr_kick_puff")


def dxt5_blocks(img):
    """Pillow's DXT5 encoder, without its 128 byte header."""
    buf = io.BytesIO()
    img.save(buf, format="DDS", pixel_format="DXT5")
    return buf.getvalue()[128:]


def write_dds(path, img):
    levels, data, cur = 0, b"", img
    while True:
        data += dxt5_blocks(cur)
        levels += 1
        if cur.width == 1 and cur.height == 1:
            break
        cur = cur.resize((max(1, cur.width // 2), max(1, cur.height // 2)), Image.BOX)
    top = max(16, (img.width // 4) * (img.height // 4) * 16)
    header = struct.pack("<4sI", b"DDS ", 124)
    header += struct.pack("<6I", 0xA1007, img.height, img.width, top, 0, levels)
    header += b"\0" * 44
    header += struct.pack("<2I4s5I", 32, 4, b"DXT5", 0, 0, 0, 0, 0)
    header += struct.pack("<5I", 0x401008, 0, 0, 0, 0)
    path.write_bytes(header + data)


CUT_THRESHOLD = 64      # alpha that separates one shard from its neighbours
CUT_MIN_AREA = 700      # px of a shard at that threshold worth cutting
CUT_GROW = 3            # px of soft edge taken around a shard
CUT_CANVAS = 128        # shard <= ~64 px, so a 45 degree turn still fits
SNOW_MIN_AREA = 300     # whole flakes and clumps on the snow sheet are 350-1000 px; the 160-250 px ones are small
CLOD_MIN_AREA = 350     # dirt clods on the clod sheet are 400-1000 px; the 70-300 px bits are grit
REGOLITH_MIN_AREA = 300  # rocks on the regolith sheet are 20-30 px; the fifth largest is 276 px


def pick_ice(shards):
    # Four distinct shapes: the biggest, the most elongated, the most compact, then the next biggest.
    picked = []
    for pick in (lambda s: -s["area"], lambda s: -s["elong"], lambda s: s["elong"], lambda s: -s["area"]):
        best = min((s for s in shards if all(s is not p for p in picked)), key=lambda s: (pick(s), s["key"]))
        picked.append(best)
    return picked


def pick_regolith(shards):
    # The four largest rocks (area, then position, so the order is deterministic).
    return sorted(shards, key=lambda s: (-s["area"], s["key"]))[:4]


def pick_snow(shards):
    # Two star flakes (the lowest solidity: area over convex-hull area) and the two biggest clumps. Two flakes fused
    # together (the 44 x 28 px component) are rejected by elongation, as are fragments below SNOW_MIN_AREA.
    flakes = [s for s in shards if s["elong"] < 1.5 and s["ext"] <= 52]
    stars = sorted(flakes, key=lambda s: (s["solidity"], s["key"]))[:2]
    clumps = [s for s in flakes if all(s is not t for t in stars)]
    return stars + sorted(clumps, key=lambda s: (-s["area"], s["key"]))[:2]


def pick_clod(shards):
    # The four largest compact brown clods. The green blades are elongated (or fused to a clod / each other at
    # the sheet's alpha), so they are excluded by shape and colour: a clod is brown (R > G + 8) and elongation < 1.9.
    # A clod is also at most 52 px across: the 1699 px component is a clod fused to a blade (60 x 80 px).
    clods = [s for s in shards if s["elong"] < 1.9 and s["rg"] > 8.0 and s["ext"] <= 52]
    return sorted(clods, key=lambda s: (-s["area"], s["key"]))[:4]


def cut_ice():
    cut_sheet("cr_kick_ice", CUT_MIN_AREA, pick_ice, "shards")


def cut_snow():
    cut_sheet("cr_snow", SNOW_MIN_AREA, pick_snow, "flakes")


def cut_clod():
    cut_sheet("cr_kick_clod", CLOD_MIN_AREA, pick_clod, "clods")


def cut_regolith():
    cut_sheet("cr_kick_regolith", REGOLITH_MIN_AREA, pick_regolith, "rocks")


def cut_sheet(stem, min_area, pick_four, what):
    import numpy as np
    from scipy import ndimage
    from scipy.spatial import ConvexHull

    sheet = np.array(Image.open(OUT / f"{stem}.dds").convert("RGBA"))
    alpha = sheet[:, :, 3]
    labels, count = ndimage.label(alpha > CUT_THRESHOLD, structure=np.ones((3, 3)))
    shards = []
    for index in range(1, count + 1):
        mask = labels == index
        area = int(mask.sum())
        if area < min_area:
            continue
        ys, xs = np.nonzero(mask)
        eig = np.linalg.eigvalsh(np.cov(np.stack([xs, ys])))
        rgb = sheet[:, :, :3][mask].astype(float).mean(axis=0)
        shards.append({"mask": mask, "area": area, "rg": float(rgb[0] - rgb[1]),
                       "ext": int(max(xs.max() - xs.min(), ys.max() - ys.min()) + 1),
                       "solidity": float(area / ConvexHull(np.stack([xs, ys], 1)).volume), "elong": float(np.sqrt(eig[1] / max(eig[0], 1e-6))),
                       "key": (int(ys.min()), int(xs.min()))})
    assert len(shards) >= 4, f"only {len(shards)} {what} found"
    picked = pick_four(shards)
    solid = labels > 0
    for letter, shard in zip("abcd", picked):
        others = solid & ~shard["mask"]
        keep = ndimage.binary_dilation(shard["mask"], iterations=CUT_GROW) & ~others & (alpha > 0)
        ys, xs = np.nonzero(keep)
        crop = sheet[ys.min():ys.max() + 1, xs.min():xs.max() + 1].copy()
        crop[~keep[ys.min():ys.max() + 1, xs.min():xs.max() + 1]] = 0
        h, w = crop.shape[:2]
        assert max(h, w) <= CUT_CANVAS * 0.72, (letter, w, h)
        canvas = np.zeros((CUT_CANVAS, CUT_CANVAS, 4), np.uint8)
        y0, x0 = (CUT_CANVAS - h) // 2, (CUT_CANVAS - w) // 2
        canvas[y0:y0 + h, x0:x0 + w] = crop
        write_dds(OUT / f"{stem}_{letter}.dds", Image.fromarray(canvas, "RGBA"))
        print("wrote", OUT / f"{stem}_{letter}.dds", f"{w}x{h} area {shard['area']} elong {shard['elong']:.2f}")


# Procedural puff variants. The shipped cr_kick_puff.dds (variant A) is one dust cloud, so every Mars and Venus
# particle had the same shape. Each variant is domain-warped fBm inside its own lumpy silhouette, with streaks
# along its own direction, rank-matched to A's alpha distribution (so coverage, mean alpha and the histogram are
# A's exactly) and tinted with A's mean colour and tone spread. Fixed seeds: deterministic.
PUFF_SIZE = 256
PUFF_VARIANTS = {   # letter: (seed, streak direction in degrees, silhouette lumps, silhouette lumpiness)
    "b": (1101, 8.0, 5, 0.26),
    "c": (2202, 68.0, 4, 0.30),
    "d": (3303, 122.0, 6, 0.22),
}


def _value_noise(np, rng, size, cells):
    grid = rng.rand(cells + 1, cells + 1)
    grid[-1, :] = grid[0, :]
    grid[:, -1] = grid[:, 0]
    t = np.linspace(0.0, cells, size, endpoint=False)
    i = t.astype(int)
    f = t - i
    f = f * f * (3.0 - 2.0 * f)
    top = grid[np.ix_(i, i)] * (1 - f)[None, :] + grid[np.ix_(i, i + 1)] * f[None, :]
    bot = grid[np.ix_(i + 1, i)] * (1 - f)[None, :] + grid[np.ix_(i + 1, i + 1)] * f[None, :]
    return top * (1 - f)[:, None] + bot * f[:, None]


def _noise_at(np, grid, px, py):
    """Smooth value noise sampled at arbitrary (px, py) lattice coordinates (wrapping)."""
    m = grid.shape[0]
    ix, iy = np.floor(px).astype(int), np.floor(py).astype(int)
    fx, fy = px - ix, py - iy
    fx, fy = fx * fx * (3.0 - 2.0 * fx), fy * fy * (3.0 - 2.0 * fy)
    ix, iy = ix % m, iy % m
    ix1, iy1 = (ix + 1) % m, (iy + 1) % m
    top = grid[iy, ix] * (1 - fx) + grid[iy, ix1] * fx
    bot = grid[iy1, ix] * (1 - fx) + grid[iy1, ix1] * fx
    return top * (1 - fy) + bot * fy


def _fbm(np, rng, size, base_cells, octaves=5):
    total, amp, norm = np.zeros((size, size)), 1.0, 0.0
    for octave in range(octaves):
        total += amp * _value_noise(np, rng, size, base_cells * (2 ** octave))
        norm += amp
        amp *= 0.5
    return total / norm


def make_puff_variant(np, seed, streak_deg, lumps, lumpiness, reference):
    rng = np.random.RandomState(seed)
    n = PUFF_SIZE
    yy, xx = np.mgrid[0:n, 0:n].astype(float)
    cx = cy = (n - 1) / 2.0
    x, y = (xx - cx) / (n / 2.0), (yy - cy) / (n / 2.0)
    # Domain warp: the lookup coordinates are pushed around by two low-frequency fBm fields.
    wx, wy = _fbm(np, rng, n, 3, 4) - 0.5, _fbm(np, rng, n, 3, 4) - 0.5
    wxx, wyy = x, y
    x, y = x + 0.55 * wx, y + 0.55 * wy
    # Lumpy, non-circular silhouette: an ellipse whose radius carries a few random harmonics.
    theta = np.arctan2(y, x)
    tilt = rng.uniform(0.0, np.pi)
    stretch = rng.uniform(1.10, 1.35)
    ex = (x * np.cos(tilt) + y * np.sin(tilt)) / stretch
    ey = (-x * np.sin(tilt) + y * np.cos(tilt)) * stretch ** 0.5
    radius = np.hypot(ex, ey)
    bumps = np.zeros_like(theta)
    for k in range(2, lumps + 2):
        bumps += rng.uniform(0.4, 1.0) * np.cos(k * theta + rng.uniform(0, 2 * np.pi)) / k
    edge = 0.70 * (1.0 + lumpiness * bumps / 1.2)
    shape = np.clip(1.0 - radius / edge, 0.0, 1.0)
    # Internal streaks: noise stretched along the variant's direction.
    ang = np.deg2rad(streak_deg)
    u = (xx - cx) * np.cos(ang) + (yy - cy) * np.sin(ang)
    v = -(xx - cx) * np.sin(ang) + (yy - cy) * np.cos(ang)
    streak_rng = np.random.RandomState(seed + 7)
    streaks = np.zeros((n, n))
    for octave, (along, across, amp) in enumerate(((60.0, 14.0, 1.0), (40.0, 8.0, 0.6), (24.0, 5.0, 0.35))):
        grid = streak_rng.rand(64, 64)
        streaks += amp * _noise_at(np, grid, u / along + 32.0, v / across + 32.0)
    streaks /= 1.95
    # Cloud body: fBm sampled at the warped coordinates (a second, stronger warp: the swirls and wisps).
    body = np.zeros((n, n))
    px, py = (wxx + 1.2 * wx) * 6.0, (wyy + 1.2 * wy) * 6.0
    for octave in range(6):
        body += (0.55 ** octave) * _noise_at(np, rng.rand(64, 64), px * (2 ** octave) + 20.0, py * (2 ** octave) + 20.0)
    body /= sum(0.55 ** o for o in range(6))
    density = shape ** 0.55 * (0.1 + 0.9 * body ** 1.6) * (0.85 + 0.3 * streaks)
    # Wispy edges: a little high-frequency erosion where the density is low.
    density = density * (0.6 + 0.8 * _fbm(np, rng, n, 24, 3))
    density[shape <= 0.0] = 0.0
    # Hard bound: everything stays inside a lumpy disc of radius <= 0.42 of the size (A's own extent is ~0.42),
    # fading smoothly to 0 from 70 % of that radius, so the sprite can never be clipped square by its quad.
    theta0 = np.arctan2(wyy, wxx)
    bound = 0.42 * n * (0.92 + 0.08 * np.cos(2 * theta0 + rng.uniform(0, 2 * np.pi))
                        * np.cos(3 * theta0 + rng.uniform(0, 2 * np.pi)))
    r0 = np.hypot(xx - cx, yy - cy)
    fade = np.clip((bound - r0) / (0.30 * bound), 0.0, 1.0)
    inside = r0 < bound
    density *= fade * fade * (3.0 - 2.0 * fade)
    # Rank-match the alpha channel to A's: identical histogram, coverage and mean alpha.
    order = np.argsort(density.ravel(), kind="stable")
    alpha = np.zeros(n * n)
    alpha[order] = np.sort(reference[:, :, 3].ravel())
    alpha = alpha.reshape(n, n)
    alpha[~inside] = 0.0   # the rank match must not hand alpha to pixels outside the disc
    border = np.ones((n, n), bool)
    border[10:-10, 10:-10] = False
    assert alpha[border].max() == 0.0, "alpha reaches the outer 10 px band"
    # Greyscale-warm tone like A: its mean colour over the visible body, a little streak-driven shading.
    visible = reference[:, :, 3] > 32
    tint = reference[:, :, :3][visible].mean(axis=0)
    spread = reference[:, :, :3][visible].std() / tint.mean()
    shade = (streaks - streaks.mean()) / max(streaks.std(), 1e-6) * spread
    rgb = tint[None, None, :] * (1.0 + shade[:, :, None])
    out = np.zeros((n, n, 4), np.uint8)
    out[:, :, :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    out[:, :, 3] = alpha.astype(np.uint8)
    return out


def make_puff_variants():
    import numpy as np

    reference = np.array(Image.open(OUT / "cr_kick_puff.dds").convert("RGBA")).astype(float)
    ref_alpha = reference[:, :, 3]
    for letter, (seed, streak_deg, lumps, lumpiness) in PUFF_VARIANTS.items():
        pixels = make_puff_variant(np, seed, streak_deg, lumps, lumpiness, reference)
        write_dds(OUT / f"cr_kick_puff_{letter}.dds", Image.fromarray(pixels, "RGBA"))
        a = pixels[:, :, 3].astype(float)
        band = np.ones(a.shape, bool)
        band[10:-10, 10:-10] = False
        print(f"  outer 10 px band max alpha {a[band].max():.0f} (A {ref_alpha[band].max():.0f})")
        print("wrote", OUT / f"cr_kick_puff_{letter}.dds",
              f"mean alpha {a.mean():.1f} (A {ref_alpha.mean():.1f}) coverage>8 {(a > 8).mean():.3f} (A {(ref_alpha > 8).mean():.3f})"
              f" coverage>160 {(a > 160).mean():.3f} (A {(ref_alpha > 160).mean():.3f})")


def main():
    if sys.argv[1:] == ["--cut-ice"]:
        cut_ice()
        return
    if sys.argv[1:] == ["--make-puff-variants"]:
        make_puff_variants()
        return
    if sys.argv[1:] == ["--cut-snow"]:
        cut_snow()
        return
    if sys.argv[1:] == ["--cut-clod"]:
        cut_clod()
        return
    if sys.argv[1:] == ["--cut-regolith"]:
        cut_regolith()
        return
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src = Path(sys.argv[1])
    for name in NAMES:
        img = Image.open(src / f"{name}.png").convert("RGBA")
        assert img.size == (256, 256), (name, img.size)
        write_dds(OUT / f"{name}.dds", img)
        print("wrote", OUT / f"{name}.dds")


if __name__ == "__main__":
    main()
