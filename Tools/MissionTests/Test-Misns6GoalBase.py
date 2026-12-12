#!/usr/bin/env python3
"""misns6 goal base map contract (BZR #1322).

Missions/misns6cr.bzn carries a Black Dog base on the command centre's mesa (abcafe8_i76building): two power plants,
three gun towers, a silo, a comm tower and a factory, all team 5. This checks the objects, their facing, the BZN
counts and line endings, that every building stands on flat ground at heightmap level (Missions/misns6.hg2, footprints
from the meshes in Assets/ModelFixes), that footprints keep their gaps, that each tower sits by a power plant, and
that the script and AIP drive the base. The terrain and mesh checks need the Modding Toolbox (Tools/bzmodellibs.py);
they skip locally without it and fail in CI.
"""
from pathlib import Path
import io
import math
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
import bzmodellibs  # noqa: E402

GOAL = "abcafe8_i76building"
BASE = {
    "crs6_power1": "bblpow", "crs6_power2": "bblpow",
    "crs6_tower1": "bbtowe", "crs6_tower2": "bbtowe", "crs6_tower3": "bbtowe",
    "crs6_silo": "bbsilo", "crs6_comm": "bbcomm", "crs6_factory": "bvmuf",
}
REACH, GAP, TOWER_POWER, FLAT = 250.0, 10.0, 125.0, 0.35

raw = (ROOT / "Missions/misns6cr.bzn").read_bytes().decode("latin-1")
assert "\r\n" in raw and "\n" not in raw.replace("\r\n", ""), "the BZN keeps CRLF line endings"
text = raw.replace("\r\n", "\n")

NUM = r"\n(\S+)"
objects, seqnos = {}, []
blocks = text.split("[GameObject]\n")[1:]
for block in blocks:
    odf = re.search(r"^PrjID \[1\] =\n(\S+)$", block, re.M)[1]
    seqnos.append(int(re.search(r"^seqno \[1\] =\n(\d+)$", block, re.M)[1]))
    label = re.search(r"^label = (.*)$", block, re.M)
    pos = re.search(r"^pos \[1\] =\n  x \[1\] =" + NUM + r"\n  y \[1\] =" + NUM + r"\n  z \[1\] =" + NUM, block, re.M)
    team = int(re.search(r"^team \[1\] =\n(\d+)$", block, re.M)[1])
    front = [float(re.search(r"^  front_%s \[1\] =\n(\S+)$" % a, block, re.M)[1]) for a in "xyz"]
    right = [float(re.search(r"^  right_%s \[1\] =\n(\S+)$" % a, block, re.M)[1]) for a in "xyz"]
    posit = [float(re.search(r"^  posit_%s \[1\] =\n(\S+)$" % a, block, re.M)[1]) for a in "xyz"]
    coms = re.findall(r"^pos \[1\] =\n  x \[1\] =" + NUM + r"\n  y \[1\] =" + NUM + r"\n  z \[1\] =" + NUM, block, re.M)
    perceived = re.search(r"^perceivedTeam \[1\] =\n(\d+)$", block, re.M)
    if label:
        objects[label[1]] = {"odf": odf, "x": float(pos[1]), "y": float(pos[2]), "z": float(pos[3]), "team": team,
                             "perceived": int(perceived[1]) if perceived else None, "front": front, "right": right,
                             "posit": posit,
                             "com": [float(v) for v in coms[-1]]}

size = int(re.search(r"^size \[1\] =\n(\d+)$", text, re.M)[1])
seq_count = int(re.search(r"^seq_count \[1\] =\n(\d+)$", text, re.M)[1])
assert size == len(blocks), "the object count matches the blocks (%d, %d)" % (size, len(blocks))
assert len(set(seqnos)) == len(seqnos), "seqnos are unique"
assert seq_count > max(seqnos), "seq_count stays above every seqno"

# A deployed producer's undefptr is the obj_addr of the geyser it stands on; a dangling one aborts the mission load
# ("failed to load game files" at the factory).
addrs = {re.search(r"^obj_addr = (\S+)$", b, re.M)[1]: b for b in blocks}
fac = next(b for b in blocks if re.search(r"^label = crs6_factory$", b, re.M))
geyser = addrs.get(re.search(r"^undefptr = (\S+)$", fac, re.M)[1])
assert geyser and re.search(r"^PrjID \[1\] =\neggeizr1$", geyser, re.M), "crs6_factory's undefptr names its geyser"
assert blocks.index(geyser) < blocks.index(fac), "the factory's geyser loads before the factory"
assert re.search(r"^label = crs6_factory_geyser$", geyser, re.M), "the factory stands on crs6_factory_geyser"
g = objects["crs6_factory_geyser"]
assert math.dist((g["x"], g["z"]), (objects["crs6_factory"]["x"], objects["crs6_factory"]["z"])) < 1, \
    "crs6_factory_geyser is under the factory"

goal = objects[GOAL]
for label, odf in BASE.items():
    o = objects.get(label)
    assert o, "the BZN has " + label
    assert o["odf"] == odf, "%s is a %s" % (label, odf)
    assert o["team"] == 5 and o["perceived"] in (None, 5), label + " is a Black Dog object"
    assert [o["x"], o["y"], o["z"]] == o["posit"], label + " pos matches its transform"
    assert math.dist((o["x"], o["z"]), (o["com"][0], o["com"][2])) < 5, label + " centre of mass moved with it"
    f, r = o["front"], o["right"]
    assert f[1] == 0 and abs(math.hypot(f[0], f[2]) - 1) < 1e-6, label + " stands upright"
    assert r == [f[2], 0, -f[0]], label + " has a right-handed level transform"
    assert math.dist((o["x"], o["z"]), (goal["x"], goal["z"])) <= REACH, label + " is in the goal base"
towers = [k for k, v in BASE.items() if v == "bbtowe"]
powers = [k for k, v in BASE.items() if v == "bblpow"]
for t in towers:
    near = min(math.dist((objects[t]["x"], objects[t]["z"]), (objects[p]["x"], objects[p]["z"])) for p in powers)
    assert near <= TOWER_POWER, "%s stands by a power plant (%.0f m)" % (t, near)

lua = (ROOT / "Scripts/misns6cr.lua").read_text(encoding="utf-8")
assert re.search(r"^local GOAL_BASE = true\b", lua, re.M), "the goal base is on"
assert re.search(r"^\s*combatAI = true,", lua, re.M), "the CR combat AI runs the Black Dog units"
assert 'GetHandle("crs6_factory")' in lua and "Restored.GoalBase()" in lua, "the script funds the factory"

aip = (ROOT / "ODF/crns6.aip").read_text(encoding="latin-1")
muf = (ROOT / "ODF/bvmuf.odf").read_text(encoding="latin-1")
buildable = {m.lower() for m in re.findall(r'^\s*buildItem\d+\s*=\s*"([^"]+)"', muf, re.M | re.I)}
defense = re.search(r"^ACCOUNT Defense\[.*?^#DATA$(.*?)^#END_DATA$", aip, re.M | re.S)
assert defense, "crns6.aip has a Defense account"
wanted = {m.lower() for m in re.findall(r'^\s*\d+\s*,\s*"([^"]+)"', defense[1], re.M)}
assert wanted & buildable, "the factory can build something in the Defense account"

doc = (ROOT / "Docs/MISNS6_COOP.md").read_text(encoding="utf-8")
assert "#1322" in doc and "`crs6_factory`" in doc, "the mission doc describes the base"

if not bzmodellibs.require_or_skip("misns6 goal base terrain and mesh check"):
    print("misns6 goal base contract passed (terrain and mesh check skipped)")
    sys.exit(0)
sys.path.insert(0, str(bzmodellibs.toolbox_root()))
from battlezone.terrain.hg2 import read_hg2  # noqa: E402
from bzmodellibs import ogremesh_serializer  # noqa: E402

header, heights = read_hg2(ROOT / "Missions/misns6.hg2")
trn = (ROOT / "Missions/misns6.trn").read_text(encoding="latin-1")
min_x = float(re.search(r"^MinX=(\S+)", trn, re.M)[1])
min_z = float(re.search(r"^MinZ=(\S+)", trn, re.M)[1])
step = float(re.search(r"^Width=(\S+)", trn, re.M)[1]) / heights.shape[1]


def height(x, z):
    i = min(max(int(round((z - min_z) / step)), 0), heights.shape[0] - 1)
    j = min(max(int(round((x - min_x) / step)), 0), heights.shape[1] - 1)
    return heights[i, j] / 10.0


def radius(odf):
    box = ogremesh_serializer.MeshSerializer(io.BytesIO((ROOT / "Assets/ModelFixes" / (odf + ".mesh")).read_bytes()))
    box = box.read().aabb
    r = max(math.hypot(x, z) for x in (box.min_x, box.max_x) for z in (box.min_z, box.max_z))
    return max(r, 20.0) if odf == "bvmuf" else r  # the factory's deploy arms and build bay need room


assert abs(height(goal["x"], goal["z"]) - goal["y"]) < 1.0, "the heightmap lines up with the goal building"
placed = {k: v for k, v in objects.items() if math.dist((v["x"], v["z"]), (goal["x"], goal["z"])) < REACH + 150}
radii = {k: radius(v["odf"]) if (ROOT / "Assets/ModelFixes" / (v["odf"] + ".mesh")).exists() else 3.0
         for k, v in placed.items()}
for label in BASE:
    o, r = objects[label], radii[label]
    ground = height(o["x"], o["z"])
    assert abs(o["y"] - ground) < 0.5, "%s sits on the ground (%.2f, %.2f)" % (label, o["y"], ground)
    worst = 0.0
    for dx in range(-int(r) - 5, int(r) + 6, 5):
        for dz in range(-int(r) - 5, int(r) + 6, 5):
            if dx * dx + dz * dz <= (r + 5) ** 2:
                worst = max(worst, abs(height(o["x"] + dx, o["z"] + dz) - ground))
    assert worst <= FLAT, "%s stands on flat ground (%.2f m)" % (label, worst)
    for other, p in placed.items():
        if other == label or {label, other} == {"crs6_factory", "crs6_factory_geyser"}:
            continue
        gap = math.dist((o["x"], o["z"]), (p["x"], p["z"])) - r - radii[other]
        assert gap >= GAP, "%s keeps clear of %s (%.1f m)" % (label, other, gap)
print("misns6 goal base contract passed (%d buildings)" % len(BASE))
