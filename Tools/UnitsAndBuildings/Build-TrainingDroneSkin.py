"""Generate avtest-style crash-test / training-drone reskin for avfigh (avdrne_D.dds).

Reads Assets/Textures/avfigh_D.dds, preserves its exact UV islands, rivets,
panel seams, weathering, and red/green/blue indicator lights, and remaps the
NSDF teal hull panels and white invasion stripes into avtest's weathered
ochre-gold / charcoal-black diagonal hazard stripe aesthetic.

Writes:
  Assets/Textures/avdrne_D.dds   (1024x1024 BC1_UNORM with full mip chain)
  Materials/avdrne.material      (material avdrne00 : CR_BZBase)

Usage:
    python Tools/UnitsAndBuildings/Build-TrainingDroneSkin.py
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bcdds import save_bc


def build_reskin(src_path: Path) -> Image.Image:
    # Work at 1024x1024 (clean power-of-two for BC1 full mip chain)
    im = Image.open(src_path).convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)
    arr = np.asarray(im, dtype=np.float32) / 255.0
    r, g, b = arr[:, :, 0], arr[:, :, 1], arr[:, :, 2]

    maxc = np.maximum(np.maximum(r, g), b)
    minc = np.minimum(np.minimum(r, g), b)
    chroma = maxc - minc
    lum = 0.299 * r + 0.587 * g + 0.114 * b

    # Preserve bright red/green/blue indicator lights & blue intake rings
    is_red_light = (r > 0.45) & (r - g > 0.22) & (r - b > 0.22)
    is_green_light = (g > 0.45) & (g - r > 0.22) & (g - b > 0.22)
    is_blue_light = (b > 0.40) & (b - r > 0.20) & (b - g > 0.05)
    preserve_light = is_red_light | is_green_light | is_blue_light

    # Detect NSDF teal-green hull panels (g >= r and b >= r, moderate luminance)
    is_teal = (~preserve_light) & (lum > 0.08) & ((g - r) > 0.025) & ((b - r) > 0.015)

    # Detect bright white/light-grey invasion stripes & star markings
    is_white_stripe = (~preserve_light) & (lum > 0.48) & (chroma < 0.16)

    # Diagonal hazard stripe pattern (45-deg charcoal-black & weathered gold, avtest style)
    yy, xx = np.mgrid[0:1024, 0:1024]
    stripe_phase = ((xx + yy) // 22) % 2  # 0 or 1
    hazard_dark = (stripe_phase == 0)

    out = arr.copy()

    # 1. Remap NSDF teal armor panels -> avtest weathered ochre-gold (R: 1.0, G: 0.80, B: 0.34)
    #    scaled by the original panel luminance so all panel lines, rivets, and AO survive.
    ochre_r = np.clip(lum * 1.45 + 0.04, 0.0, 1.0)
    ochre_g = np.clip(lum * 1.15 + 0.02, 0.0, 1.0)
    ochre_b = np.clip(lum * 0.48, 0.0, 1.0)

    out[:, :, 0] = np.where(is_teal, ochre_r, out[:, :, 0])
    out[:, :, 1] = np.where(is_teal, ochre_g, out[:, :, 1])
    out[:, :, 2] = np.where(is_teal, ochre_b, out[:, :, 2])

    # 2. Turn bright white invasion stripes into bold avtest yellow-and-black hazard chevrons!
    #    Keep weathering/scratches by multiplying by original luminance.
    haz_r = np.where(hazard_dark, lum * 0.20, np.clip(lum * 1.02, 0.0, 1.0))
    haz_g = np.where(hazard_dark, lum * 0.19, np.clip(lum * 0.80, 0.0, 1.0))
    haz_b = np.where(hazard_dark, lum * 0.17, np.clip(lum * 0.26, 0.0, 1.0))

    out[:, :, 0] = np.where(is_white_stripe, haz_r, out[:, :, 0])
    out[:, :, 1] = np.where(is_white_stripe, haz_g, out[:, :, 1])
    out[:, :, 2] = np.where(is_white_stripe, haz_b, out[:, :, 2])

    # 3. Subtle warm industrial tint on mid-tone neutral metal panels (avtest grime)
    is_metal = (~preserve_light) & (~is_teal) & (~is_white_stripe) & (lum > 0.12) & (chroma < 0.12)
    out[:, :, 0] = np.where(is_metal, np.clip(out[:, :, 0] * 1.06, 0.0, 1.0), out[:, :, 0])
    out[:, :, 1] = np.where(is_metal, np.clip(out[:, :, 1] * 1.00, 0.0, 1.0), out[:, :, 1])
    out[:, :, 2] = np.where(is_metal, np.clip(out[:, :, 2] * 0.86, 0.0, 1.0), out[:, :, 2])

    # 4. Stamp a weathered black/gold bullseye target on the upper dorsal panel island
    #    (centered at x=335, y=195 in 1024x1024 space, clipped strictly to teal hull pixels)
    cx, cy = 335.0, 195.0
    rad = np.hypot(xx - cx, yy - cy)
    ring_dark = is_teal & (
        ((rad >= 40.0) & (rad <= 52.0))
        | ((rad >= 18.0) & (rad <= 28.0))
        | (rad <= 8.0)
    )
    out[:, :, 0] = np.where(ring_dark, out[:, :, 0] * 0.22, out[:, :, 0])
    out[:, :, 1] = np.where(ring_dark, out[:, :, 1] * 0.22, out[:, :, 1])
    out[:, :, 2] = np.where(ring_dark, out[:, :, 2] * 0.22, out[:, :, 2])

    return Image.fromarray(np.clip(out * 255.0, 0, 255).astype(np.uint8), mode="RGB")


def write_material() -> None:
    mat = """import * from "CR_BZBase.material"

material avdrne00 : CR_BZBase
{
\tset_texture_alias DiffuseMap avdrne_D.dds
\tset_texture_alias NormalMap avfigh_N.dds
\tset_texture_alias SpecularMap avfigh_S.dds
\tset_texture_alias EmissiveMap avfigh_E.dds
\tset_texture_alias ACTMap avfigh00_ACT.dds

\tset $diffuse "1 1 1"
\tset $ambient "1 1 1"
\tset $specular ".7 .7 .7"
\tset $shininess "127"
\tset $glow "1 1 1"
}
"""
    (ROOT / "Materials" / "avdrne.material").write_text(mat, encoding="latin-1")


def main() -> None:
    src = ROOT / "Assets" / "Textures" / "avfigh_D.dds"
    dest = ROOT / "Assets" / "Textures" / "avdrne_D.dds"
    img = build_reskin(src)
    save_bc(img, dest, fmt="BC1_UNORM")
    write_material()
    print(f"Wrote {dest} ({dest.stat().st_size} bytes) and Materials/avdrne.material")


if __name__ == "__main__":
    main()
