"""stream_ribbon: water stays on the ground, falls only downstream and has closed banks."""
import importlib.util
import math
from pathlib import Path

import numpy as np

spec = importlib.util.spec_from_file_location("stream_ribbon", Path(__file__).resolve().parents[1] / "MissionBuild" / "stream_ribbon.py")
rb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rb)

# A V-shaped valley falling along +x, 5 m grid: banks of 1 in 4, valley floor 1 in 8.
R, C = 41, 81
X, Z = np.meshgrid(np.arange(C) * 5., np.arange(R) * 5.)
valley = 100 - X / 8 + abs(Z - 100) / 4
h = rb.ground(valley, 0)
line = [(x, 100.) for x in range(20, 300, 5)]
q = rb.sections(line, h)
levels = [s["level"] for s in q]
assert all(a >= b for a, b in zip(levels, levels[1:])), "the level never rises downstream"
assert rb.buried(q, h) == 0
assert all(abs(s["row"][0][3]) < 7 and s["row"][0][4] <= 0 and s["row"][-1][4] <= 0 for s in q), "both banks end dry"
assert max(s["row"][rb.ACROSS][4] for s in q) > .15, "the middle holds water"
assert abs(q[len(q) // 2]["fall"] - 1 / 8) < .02

# A ridge across the valley: one stream before it, one after, nothing under it.
ridge = valley + 12 * np.exp(-((X - 160) / 12) ** 2)
h = rb.ground(ridge, 0)
assert rb.buried(rb.sections(line, h), h) > .05, "the fixture must bury an uncut stream"
pieces = rb.courses(line, h, .3, 7.)
assert len(pieces) == 2 and max(rb.buried(p, h) for p in pieces) < .05

# Routing: the inflow comes down the valley into the pool and never climbs.
pool = np.zeros((R, C), bool)
pool[18:23, 70:75] = True
runs = rb.inflows(valley, pool, np.zeros((R, C), bool), 2, 20, 50, [pool])
assert runs, "an inflow is found"
for _, cells, acc in runs:
    g = [valley[c] for c in cells]
    assert all(a >= b - .2 for a, b in zip(g, g[1:])) and acc[0] <= acc[-2]

verts, idx = [], []
rb.emit(q, (0., 0., 0.), verts, idx)
assert max(idx) == len(verts) - 1 and all(len(v) == 10 and all(map(math.isfinite, v)) for v in verts)
for i in range(0, len(idx), 3):
    a, b, c = (np.array(verts[k][:3]) for k in idx[i:i + 3])
    assert np.cross(b - a, c - a)[1] >= -1e-6, "faces point up"
# A waterfall: off a 60 m cliff, never under the rock, thrown clear at its ledge, down to the flat.
cliff = np.interp(X, [0, 100, 140, 400], [60., 59., 0., 0.]) + 0 * Z
h = rb.ground(cliff, 0)
lip = {"x": 99., "z": 100., "level": h(99., 100.) + .3, "t": (1., 0.), "s": 0.}
path, ledges = rb.plunge(lip, h, ledges=(25.,))
assert all(q[1] >= h(q[0], q[2]) for q in path) and path[-1][1] < 2, "the water stays over the rock and lands"
assert len(ledges) == 1 and max(q[4] for q in path if q[0] > ledges[0][0]) > 2, "the ledge throws it clear"
verts, idx = [], []
foot, drop, _ = rb.leap(lip, h, (0., 0., 0.), verts, idx)
assert drop > 55 and max(idx) == len(verts) - 1 and all(all(map(math.isfinite, v)) for v in verts)
assert max(v[9] for v in verts) <= 5 and min(v[9] for v in verts) == 1
print("stream ribbon OK")
