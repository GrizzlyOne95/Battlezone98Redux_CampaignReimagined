"""NSDF Super Repair / Super Ammo contract: doubled values, armory slots, loadable assets."""
import io, re, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
import ogrelayout
from bcdds import bc_dds_problem
from bzmodellibs import ogremesh_serializer as oms, bwd2_serializer as bwd2s


def odf(name):
    out = {}
    section = ""
    for line in (ROOT / "ODF" / (name + ".odf")).read_text().splitlines():
        line = line.split("//")[0].strip()
        if line.startswith("["):
            section = line.lower()
        elif "=" in line:
            k, v = line.split("=", 1)
            out[(section, k.strip().lower())] = v.strip().strip('"')
    return out


def check(ok, why):
    assert ok, why


for stock, sup, sect, key, model in (("naprepa", "napsrepa", "[healthpowerupclass]", "healthup", "apsrepa"),
                                      ("napammo", "napsammo", "[ammopowerupclass]", "ammoup", "apsammo")):
    a, b = odf(stock), odf(sup)
    check(int(b[(sect, key)]) == 2 * int(a[(sect, key)]), sup + " doubles " + key)
    check(b[("[gameobjectclass]", "scrapcost")] == "2", sup + " costs 2 scrap")
    check(b[("[gameobjectclass]", "baseName".lower())] == model, sup + " routes to its own model")
    check(odf(model) == b, model + " ODF matches " + sup)
    for ext in ("mesh", "skeleton", "vdf"):
        check((ROOT / "Assets/Models" / f"{model}.{ext}").is_file(), model + "." + ext)
    mesh = (ROOT / "Assets/Models" / f"{model}.mesh").read_bytes()
    check(not ogrelayout.mixed_skinned_submeshes(mesh), model + " skinned layout")
    m = oms.MeshSerializer(io.BytesIO(mesh)).read()
    check(len(m.submesh_list) > 0 and m.skeleton_name == model + ".skeleton", model + " mesh loads")
    vdf = bwd2s.VDFSerializer(open(ROOT / "Assets/Models" / (model + ".vdf"), "rb")).read()
    for o in vdf.all_geo_objects():
        check((ROOT / "Assets/Models" / (o.name + ".geo")).is_file(), "GEO " + o.name)
    for suffix in ("d", "N", "s", "e"):
        path = ROOT / "Assets/Textures" / f"{model}_{suffix}.dds"
        problem = bc_dds_problem(path.read_bytes(), 1024)
        check(problem is None, f"{path.name}: {problem}")
    mat = (ROOT / "Materials" / (model + ".material")).read_text()
    check(f"material {model} : CR_BZBase" in mat and f"{model}_N.dds" in mat, model + " material")
for name in ("avslf", "avslf5", "avslf6", "avsl7", "avsl8"):
    o = odf(name)
    check(o[("[producerclass]", "builditem1")] == "napsrepa" and o[("[producerclass]", "builditem2")] == "napsammo", name + " armory slots")
for name in ("avrecy", "avrec2"):
    t = (ROOT / "ODF" / (name + ".odf")).read_text()
    check('"naprepa"' in t and '"napammo"' in t and "napsrepa" not in t, name + " recycler keeps the base pickups")
print("SUPER_PICKUPS_PASS")
