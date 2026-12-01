"""Build the NSDF Super Repair (apsrepa) and Super Ammo (apsammo) pickups.

    python Tools/UnitsAndBuildings/Build-SuperPickups.py --demo <extract/loose> --demo-sw <extract/zfs_bzsw>

Source: the Battlezone 0.7 demo repair drone (aprepa) and ammo pod (apammo).
Every file here is written with the shared toolkit serializers:

* The demo VDF is read, its parts are renamed (apsrp0/apsrp1, apsam0), and it is
  written back as apsrepa.vdf / apsammo.vdf. The demo GEOs are copied under the
  new names, so stock aprepa/apammo and their retail GEOs stay untouched.
* The toolbox legacy port turns the VDF+GEO into the skinned Ogre mesh and the
  skeleton; ogrelayout.convert puts it in the stock two-stream layout.
* The demo 256 px palette texture (appowr00.map, shared by both models) is
  decoded with the stock moon.act object palette (mean error vs the GEO face
  colours: about 21 per channel, identical for every planet palette), upscaled
  4x to 1024 px, and given a DirectX normal map derived from its luminance, a
  specular map, and an emissive map limited to the saturated indicator colours
  (yellow lamps, cyan and red lights). BC1 DDS with mips via bcdds.
"""
import argparse, io, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
import ogrelayout  # noqa: E402
from bcdds import save_bc  # noqa: E402
from bzmodellibs import bwd2_serializer as bwd2s, legacy_port as lp, legacy  # noqa: E402
import battlezone.images.legacy_map as lm  # noqa: E402
from battlezone.terrain.palettes import get_stock_palette  # noqa: E402

SIZE = 1024
MODELS = {
    "repair": dict(src="aprepa", name="apsrepa", geos={"ana11bda": "apsrp0", "ana11bdc": "apsrp1"}),
    "ammo": dict(src="apammo", name="apsammo", geos={"aam11bda": "apsam0"}),
}


def decode(sw_dir):
    w, h, a = lm.decode_map((Path(sw_dir) / "appowr00.map").read_bytes(), get_stock_palette("moon.act"))
    return Image.fromarray(np.asarray(a)[..., :3].astype(np.uint8))


def textures(base):
    """Diffuse, normal (DirectX), specular and emissive for the upscaled atlas."""
    d = base.resize((SIZE, SIZE), Image.LANCZOS).filter(ImageFilter.UnsharpMask(2, 60, 2))
    rgb = np.asarray(d, np.float32)
    lum = (rgb @ [0.299, 0.587, 0.114]) / 255.0
    hgt = np.asarray(Image.fromarray((lum * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.5)), np.float32) / 255.0
    gx = (np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1)) * 4.0
    gy = (np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)) * 4.0
    n = np.stack([-gx, -gy, np.ones_like(gx)], -1)  # DirectX: +Y down the image
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    normal = Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8))
    hsv = np.asarray(d.convert("HSV")).astype(int)
    lamp = (hsv[..., 1] > 110) & (hsv[..., 2] > 150)           # saturated, bright: lamps and lights only
    mask = Image.fromarray((lamp * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(1.5))
    m = np.asarray(mask, np.float32)[..., None] / 255.0
    emissive = Image.fromarray((rgb * m).clip(0, 255).astype(np.uint8))
    spec = np.clip(40 + lum * 90, 0, 255)
    specular = Image.fromarray(np.dstack([spec, spec, spec]).astype(np.uint8))
    specular = Image.fromarray(np.where(lamp[..., None], 200, np.asarray(specular)).astype(np.uint8))
    return d, normal, specular, emissive, float(lamp.mean())


def material(name):
    return f"""import * from "CR_BZBase.material"

// NSDF Super pickup (ODF/naps*.odf); built by Tools/UnitsAndBuildings/Build-SuperPickups.py.
material {name} : CR_BZBase
{{
	set_texture_alias DiffuseMap {name}_d.dds
	set_texture_alias NormalMap {name}_N.dds
	set_texture_alias SpecularMap {name}_s.dds
	set_texture_alias EmissiveMap {name}_e.dds

	set $diffuse "1 1 1"
	set $ambient "1 1 1"
	set $specular ".3 .3 .3"
	set $shininess "48"
}}
"""


def build_model(key, demo, outdir):
    info = MODELS[key]
    name = info["name"]
    vdf = bwd2s.VDFSerializer(open(demo / (info["src"] + ".vdf"), "rb")).read()
    objs = list(vdf.all_geo_objects())
    rename = {o.name.lower(): info["geos"][o.name.lower()] for o in objs}
    for o in objs:
        o.name = rename[o.name.lower()]
    # re-link children to the renamed parents
    stream = io.BytesIO()
    src_vdf = bwd2s.VDFSerializer(open(demo / (info["src"] + ".vdf"), "rb")).read()
    src = list(src_vdf.all_geo_objects())
    for o, s in zip(objs, src):
        if s.parent != "WORLD":
            o.set_parent(objs[[x.name.lower() for x in src].index(s.parent.lower())])
    bwd2s.VDFSerializer(stream).write(vdf)
    vdf_bytes = stream.getvalue()
    geo = {v + ".geo": (demo / (k + ".geo")).read_bytes() for k, v in info["geos"].items()}
    result = lp.build_port(vdf_bytes, "vdf", name, lambda f: geo[f.lower()],
                           lp.PortOptions(texture_format="none", headlights=False, normals="smooth"))
    assert not result.warnings, result.warnings
    for sub in result.mesh.submeshes:
        sub.material = name
    mesh, _ = ogrelayout.convert(lp.write_mesh(result.mesh))
    (outdir / (name + ".mesh")).write_bytes(mesh)
    (outdir / (name + ".skeleton")).write_bytes(lp.write_skeleton(result.skeleton))
    (outdir / (name + ".vdf")).write_bytes(vdf_bytes)
    for fname, data in geo.items():
        (outdir / fname).write_bytes(data)
    return name


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--demo", required=True, help="folder with the demo aprepa/apammo .vdf and .geo")
    ap.add_argument("--demo-sw", required=True, help="folder with the demo appowr00.map (256 px)")
    args = ap.parse_args()
    demo = Path(args.demo)
    models = ROOT / "Assets/Models"
    tex = ROOT / "Assets/Textures"
    d, n, s, e, frac = textures(decode(args.demo_sw))
    for key in MODELS:
        name = build_model(key, demo, models)
        save_bc(d, tex / f"{name}_d.dds")
        save_bc(n, tex / f"{name}_N.dds")
        save_bc(s, tex / f"{name}_s.dds")
        save_bc(e, tex / f"{name}_e.dds")
        (ROOT / "Materials" / f"{name}.material").write_text(material(name), encoding="utf-8", newline="\n")
        print("built", name)
    print(f"emissive covers {frac * 100:.2f}% of the atlas")


if __name__ == "__main__":
    main()
