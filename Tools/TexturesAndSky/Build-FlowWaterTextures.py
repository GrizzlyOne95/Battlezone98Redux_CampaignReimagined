"""Tiling textures for running water (the FLOW kind in Shaders/cr17_surface.hlsl).

  Assets/Textures/cr17_flow_n.dds     ripple normals, DXT5nm layout: x in alpha, y in green
  Assets/Textures/cr17_flow_foam.dds  foam, equalised: a texel's value is the share of the
                                      surface that is clearer than it, so the shader's
                                      threshold IS the foam coverage

v runs downstream. Both are drawn from a fixed seed; nothing is sampled from a photo.

  python Tools/TexturesAndSky/Build-FlowWaterTextures.py [--preview out.png]
"""
from pathlib import Path
import argparse
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bcdds import save_bc  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
TEX = ROOT / "Assets" / "Textures"
N = 1024


def spectrum(rng, low, high, slope, stretch):
    """Periodic noise with power between `low` and `high` cycles; stretch > 1 draws it out along v."""
    k = np.fft.fftfreq(N) * N
    ky, kx = np.meshgrid(k, k, indexing="ij")
    r = np.hypot(kx, ky * stretch)
    band = np.where((r >= low) & (r <= high), np.maximum(r, 1) ** -slope, 0)
    h = np.fft.ifft2(np.fft.fft2(rng.standard_normal((N, N))) * band).real
    return h / h.std()


def rank(a):
    out = np.empty(a.size)
    out[np.argsort(a, axis=None)] = np.linspace(0, 1, a.size)
    return out.reshape(a.shape)


def ripples(rng):
    swell = spectrum(rng, 3, 24, 1.4, 1.8)
    warp = spectrum(rng, 2, 8, 1.2, 1.0) * 14
    y, x = np.mgrid[0:N, 0:N].astype(float)
    # Folded noise gives the sharp crests of water, rounded troughs between them.
    crest = -np.abs(spectrum(rng, 5, 40, 1.1, 1.5))
    crest = map_coordinates(crest, [y + warp, x + np.roll(warp, 311, 0)], order=1, mode="grid-wrap")
    h = gaussian_filter(.55 * swell + .9 * crest + .10 * spectrum(rng, 40, 140, .8, 1.2), 1.2, mode="wrap")
    return h / h.std()


def foam(rng):
    pts = rng.random((900, 2)) * N
    tiled = np.concatenate([pts + (a * N, b * N) for a in (-1, 0, 1) for b in (-1, 0, 1)])
    y, x = np.mgrid[0:N, 0:N].astype(float)
    wx, wy = spectrum(rng, 3, 20, 1.3, 1.0) * 16, spectrum(rng, 3, 20, 1.3, 1.0) * 16
    d, _ = cKDTree(tiled * (1, 1)).query(np.stack([y + wy, x + wx], -1).reshape(-1, 2), k=2, workers=-1)
    lace = np.exp(-((d[:, 1] - d[:, 0]).reshape(N, N) / 7.) ** 1.2)      # bubble walls
    clumps = rank(spectrum(rng, 2, 14, 1.0, 2.2))                          # drifts drawn out downstream
    return rank(gaussian_filter(clumps * .62 + lace * (.25 + .45 * clumps) + .05 * spectrum(rng, 60, 220, .4, 1.0), .7, mode="wrap"))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--preview", type=Path)
    a = ap.parse_args()
    rng = np.random.default_rng(17170)
    h = ripples(rng)
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 2.2
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 2.2
    ln = np.sqrt(dx * dx + dy * dy + 1)
    nx, ny = (-dx / ln * .5 + .5), (-dy / ln * .5 + .5)
    u8 = lambda v: np.round(np.clip(v, 0, 1) * 255).astype(np.uint8)
    normal = np.stack([np.full((N, N), 255, np.uint8), u8(ny), np.full((N, N), 255, np.uint8), u8(nx)], -1)
    f = u8(foam(rng))
    save_bc(Image.fromarray(normal, "RGBA"), TEX / "cr17_flow_n.dds", "BC3_UNORM", separate_alpha=True)
    save_bc(Image.fromarray(np.stack([f] * 3, -1)), TEX / "cr17_flow_foam.dds", "BC1_UNORM")
    if a.preview:
        rgb = np.stack([u8(nx), u8(ny), u8(1 / ln)], -1)
        Image.fromarray(np.concatenate([rgb, np.stack([f] * 3, -1)], 1)).save(a.preview)
    print("flow water textures written")


if __name__ == "__main__":
    main()
