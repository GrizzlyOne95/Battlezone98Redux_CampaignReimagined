#!/usr/bin/env python3
"""misns1 highland route map contract (BZR #1323).

Missions/misns1cr.bzn carries crs1_canyon: lowerpath off the CCA plateau and west, then south down the valley to the
Soviet base front. Scripts/misns1cr.lua's route end matches the path's last point, and the route stays off the
highland between the two bases on the shipped heightmap (Missions/misns1.hg2), where the straight line climbs it.
The heightmap check needs the Modding Toolbox (Tools/bzmodellibs.py); it skips locally without it and fails in CI.
"""
from pathlib import Path
import math
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
import bzmodellibs  # noqa: E402

text = (ROOT / "Missions/misns1cr.bzn").read_bytes().decode("latin-1")
assert "\r\n" in text and "\n" not in text.replace("\r\n", ""), "the BZN keeps CRLF line endings"
text = text.replace("\r\n", "\n")

paths = {}
for block in text.split("[AiPath]\n")[1:]:
    label = re.search(r"^label = (.*)$", block, re.M)[1]
    size = int(re.search(r"^size \[1\] =\n(\d+)$", block, re.M)[1])
    assert size == len(label), "label size matches: " + label
    count = int(re.search(r"^pointCount \[1\] =\n(\d+)$", block, re.M)[1])
    xs = [float(v) for v in re.findall(r"^  x \[1\] =\n(\S+)$", block, re.M)]
    zs = [float(v) for v in re.findall(r"^  z \[1\] =\n(\S+)$", block, re.M)]
    assert len(xs) == len(zs) == count, label
    paths[label] = list(zip(xs, zs))
declared = int(re.search(r"^\[AiPaths\]\ncount \[1\] =\n(\d+)$", text, re.M)[1])
assert declared == len(paths) == text.count("[AiPath]\n"), "AiPaths count matches the blocks"

route, lower = paths["crs1_canyon"], paths["lowerpath"]
assert len(route) >= 10
assert route[0] == lower[0], "the route starts where lowerpath does"
shared = 0
while shared < min(len(route), len(lower)) and route[shared] == lower[shared]:
    shared += 1
assert shared >= 20, "the route follows lowerpath off the plateau and west (%d shared points)" % shared

lua = (ROOT / "Scripts/misns1cr.lua").read_text(encoding="utf-8")
end = re.search(r'local PATH, END_X, END_Z = "crs1_canyon", (\d+), (\d+)', lua)
assert end, "the Lua names the route and its end"
assert (float(end[1]), float(end[2])) == route[-1], "the Lua route end is the path's last point"
assert "addObject = function(R, h) HighlandRoute.AddObject(R, h) end" in lua
assert "update = function(R, _, authority) HighlandRoute.Update(R, authority) end" in lua
assert "HighlandRoute.Load(R)" in lua

objects = {}
for block in text.split("[GameObject]\n")[1:]:
    label = re.search(r"^label = (.*)$", block, re.M)
    if label:
        pos = re.search(r"^pos \[1\] =\n  x \[1\] =\n(\S+)\n  y \[1\] =\n\S+\n  z \[1\] =\n(\S+)$", block, re.M)
        objects.setdefault(label[1], (float(pos[1]), float(pos[2])))
factory, base = objects["avmuf1_factory"], objects["svrecy2_recycler"]
assert math.dist(route[-1], base) < 200, "the route ends at the Soviet base front"

doc = (ROOT / "Docs/MISNS1_COOP.md").read_text(encoding="utf-8")
assert "`crs1_canyon`" in doc and "#1323" in doc, "the mission doc describes the route"

if not bzmodellibs.require_or_skip("misns1 highland heightmap check"):
    print("misns1 highland route contract passed (heightmap check skipped)")
    sys.exit(0)
sys.path.insert(0, str(bzmodellibs.toolbox_root()))
from battlezone.terrain.hg2 import read_hg2  # noqa: E402

header, heights = read_hg2(ROOT / "Missions/misns1.hg2")
trn = (ROOT / "Missions/misns1.trn").read_text(encoding="latin-1")
min_x = float(re.search(r"^MinX=(\S+)", trn, re.M)[1])
min_z = float(re.search(r"^MinZ=(\S+)", trn, re.M)[1])
width = float(re.search(r"^Width=(\S+)", trn, re.M)[1])
step = width / heights.shape[1]


def height(x, z):
    i = min(max(int(round((z - min_z) / step)), 0), heights.shape[0] - 1)
    j = min(max(int(round((x - min_x) / step)), 0), heights.shape[1] - 1)
    return heights[i, j] / 10.0  # decimetres (the factory reads 188.6 m in the BZN's 190.1 m)


def profile(points):
    out = []
    for a, b in zip(points, points[1:]):
        n = max(1, int(math.dist(a, b) / step))
        out += [height(a[0] + (b[0] - a[0]) * t / n, a[1] + (b[1] - a[1]) * t / n) for t in range(n)]
    return out


def steepest(samples, window=4):
    return max(abs(samples[i + window] - samples[i]) / (window * step) for i in range(len(samples) - window))


plateau = height(*factory)
assert abs(plateau - 189) < 5, "the CCA factory stands on the plateau: %.1f m" % plateau
straight = profile([factory, base])
along = profile(route)
assert max(straight) > plateau + 100, "the straight line climbs the highland: %.0f m" % max(straight)
assert max(along) <= plateau + 6, "the route never climbs above the plateau: %.0f m" % max(along)
assert steepest(along) < 0.5 and steepest(straight) > 1.0, (steepest(along), steepest(straight))
print("misns1 highland route contract passed: %d points (%d shared with lowerpath), route peak %.0f m, "
      "steepest grade %.2f; the straight line peaks at %.0f m, grade %.2f"
      % (len(route), shared, max(along), steepest(along), max(straight), steepest(straight)))
