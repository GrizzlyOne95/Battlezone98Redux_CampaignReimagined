"""Base-pad lights for the OpenShim terrain paint packs.

Painted worlds drop the crhd tiles, and with them the stock atlas emissive that
lit base tiles. Each 8-layer pack paints base pads with layer 4, so this builds
openshim_<world>_auto_layer4_e.dds from that layer's own diffuse and wires it
into the paint binding (paint.emissive + paint.emissiveTiles; OpenShim builds
without paint emissive ignore both keys).

Lights come from Tools/TerrainHD/base_emissives.json: every world gets its
sparse UV status strips in its colour, grown by paint.stripScale; worlds whose pad art has painted light
strips ("padHighlights") also light those, found as thin bright detail
(luminance above its local blur), never by flat albedo threshold.

  python Tools/Terrain/terrain_paint_pad_emissive.py [--worlds titan ...] [--preview out.png]

Merge-TerrainPaintPacks.py re-wires the binding after installing a pack.
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEXTURES = ROOT / "Assets/Textures"
RECIPE = ROOT / "Tools/TerrainHD/base_emissives.json"
MANIFEST = ROOT / "Config/cr_terrain_hd.json"
PAD_LAYER = 4


def emissive_name(world):
    return f"openshim_{world}_auto_layer{PAD_LAYER}_e.dds"


def wire(world, binding):
    """Point an 8-layer paint binding's pad layer at its _e tile, if built."""
    paint = binding["paint"]
    if binding["sliceCount"] != 18 or not (TEXTURES / emissive_name(world)).exists():
        for key in ("emissive", "emissiveTiles"):
            paint.pop(key, None)
        return False
    settings = json.loads(RECIPE.read_text())["paint"]
    paint["emissive"] = [settings["strength"] if i == PAD_LAYER else 0 for i in range(8)]
    paint["emissiveTiles"] = [emissive_name(world) if i == PAD_LAYER else "" for i in range(8)]
    return True


def build(world, recipe):
    """Return the pad emissive as an RGB uint8 array the size of the pad diffuse."""
    import numpy as np
    from PIL import Image, ImageFilter

    pad = Image.open(TEXTURES / f"openshim_{world}_auto_layer{PAD_LAYER}.dds").convert("RGB")
    n = pad.width
    diffuse = np.asarray(pad, np.float32) / 255
    settings = recipe["worlds"][world]
    colour = np.array(settings["color"], np.float32)
    colour /= colour.max()

    y, x = (np.mgrid[0:n, 0:n].astype(np.float32) + .5) / n
    strips = np.zeros((n, n), np.float32)
    grow = recipe["paint"]["stripScale"]
    for u, v, width, height in settings["rectangles"]:
        # Grow each authored strip about its centre: at the paint's 20 m
        # repeat the crhd-sized strips are a few centimetres wide.
        u, v = u + width * (1 - grow[0]) / 2, v + height * (1 - grow[1]) / 2
        width, height = width * grow[0], height * grow[1]
        distance = np.maximum(np.abs(x - u - width / 2) - width / 2, np.abs(y - v - height / 2) - height / 2)
        strips = np.maximum(strips, np.clip(.5 - distance * n, 0, 1))
    light = strips[:, :, None] * colour

    if settings.get("padHighlights"):
        def smooth(a, b, t):
            t = np.clip((t - a) / (b - a), 0, 1)
            return t * t * (3 - 2 * t)
        luma = diffuse @ np.array([.2126, .7152, .0722], np.float32)
        blur = np.asarray(Image.fromarray(np.uint8(luma * 255)).filter(ImageFilter.GaussianBlur(24)), np.float32) / 255
        h = settings["padHighlights"]
        lines = smooth(h["detail"][0], h["detail"][1], luma - blur) * smooth(h["luma"][0], h["luma"][1], luma)
        light = np.maximum(light, lines[:, :, None] * (.4 * diffuse + .6 * colour))
    return np.uint8(np.clip(light, 0, 1) * 255 + .5)


def main():
    from PIL import Image
    sys.path.insert(0, str(ROOT / "Tools"))
    from bcdds import save_bc

    recipe = json.loads(RECIPE.read_text())
    manifest = json.loads(MANIFEST.read_text())
    painted = {w for w in recipe["worlds"]
               if (TEXTURES / f"openshim_{w}_auto_layer{PAD_LAYER}.dds").exists()}
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--worlds", nargs="+", choices=sorted(painted), default=sorted(painted))
    parser.add_argument("--preview", type=Path, help="Write a diffuse | emissive sheet instead of DDS files")
    args = parser.parse_args()

    sheet = []
    for world in args.worlds:
        rgb = build(world, recipe)
        cover = float((rgb.max(axis=2) > 8).mean())
        print(f"{world}: {cover:.2%} lit")
        if args.preview:
            pad = Image.open(TEXTURES / f"openshim_{world}_auto_layer{PAD_LAYER}.dds").convert("RGB").resize((512, 512))
            sheet.append((pad, Image.fromarray(rgb).resize((512, 512), Image.LANCZOS)))
            continue
        save_bc(Image.fromarray(rgb).convert("RGBA"), TEXTURES / emissive_name(world), "BC3_UNORM")
        material = next(m for m in manifest["materials"].values()
                        if "paint" in m and m["tiles"].get("0") == f"openshim_{world}_auto_layer0.dds")
        wire(world, material)
    if args.preview:
        out = Image.new("RGB", (1024, 512 * len(sheet)))
        for i, (pad, e) in enumerate(sheet):
            out.paste(pad, (0, 512 * i))
            out.paste(e, (512, 512 * i))
        out.save(args.preview)
    else:
        MANIFEST.write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    main()
