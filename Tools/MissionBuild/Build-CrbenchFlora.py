"""Build the crbench (demo01 benchmark) dressing: pools, streams and a cascade, solid trees and undergrowth.

Everything is a fixed table, so the benchmark is repeatable: no streaming, no frame-rate-dependent scheduling.

  * Water reuses Build-Misn18Water.model (priority-flood pools, D8 streams, one cascade) on demo01.hg2 with its
    constants retuned. NOTHING IS CARVED: the stock demo01.hg2 is read, never written, so its terrain fingerprint (and the
    HD paint entry in Config/cr_terrain_hd.json) stay valid. Water keeps clear of the map's objects and of the lanes the
    scripted battle uses.
  * Trees: the existing c17frst1..4 plant ODFs (i76building2 + [PlantClass]) on the map's forest-painted (TRN type 1) cells,
    jittered grid, fixed seed, capped, nearest the battle first. crbench.lua builds them once at Start.
  * Undergrowth: the existing cr17_mire_* ferns and cr17_fl_* flowers/grass on grass and forest cells, in 200 m tiles of one
    mesh each, as CRJungle17 does (Ogre StaticGeometry from the fixed table, nothing streamed).

Outputs: Scripts/CRBenchSites.lua, Assets/Models/crbench_{pools,streams,cascade}.mesh.

  python Tools/MissionBuild/Build-CrbenchFlora.py [--stock DIR] [--toolbox DIR] [--preview out.png] [--report]
"""
from pathlib import Path
import argparse
import importlib.util
import json
import math
import random
import re
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
STOCK = Path(r"C:\Users\iestu\Documents\GIT\Battlezone_Source\BZ1\Redux\zfs_dump\bzone")
MIN_Z = 97280
ORIGIN = (2048.0, 0.0, 99328.0)            # water meshes are local to this point (render z is mirrored)
REGION = (1250.0, 98950.0, 2800.0, 100050.0)   # x0, z0, x1, z1: where the battle can be seen from (fog ends at 250 m)
WATER_REGION = (1250.0, 98600.0, 3300.0, 100400.0)  # water is modelled over a wider box than the plants
SEED = 20261208
TREE_CAP = 420
TREE_SPACING = 17.0
TREE_ODFS = ["c17frst1", "c17frst2", "c17frst3", "c17frst4"]
TILE = 400.0
THIN = 2.1   # spacing multiplier: ~1/4.4 of the full-density plant count
# (mesh, spacing m, scale range, tile distance, cell types it grows on (TRN type), keep probability by type)
GROUND = [
    ("cr17_mire_ferna.mesh", 6.5, (0.7, 1.4), 260, {0: .55, 1: 1.0}),
    ("cr17_mire_fernb.mesh", 7.0, (0.8, 1.4), 260, {0: .5, 1: 1.0}),
    ("cr17_mire_frond.mesh", 7.0, (0.9, 1.8), 260, {0: .45, 1: .9}),
    ("cr17_fl_fern.mesh", 14.0, (1.3, 2.0), 220, {0: .6, 1: 1.0}),
    ("cr17_fl_fernb.mesh", 14.0, (1.3, 2.0), 220, {0: .6, 1: 1.0}),
    ("cr17_fl_grass.mesh", 10.0, (1.5, 2.2), 150, {0: 1.0, 1: .4}),
    ("cr17_fl_grassseed.mesh", 11.0, (1.5, 2.2), 150, {0: 1.0, 1: .3}),
    ("cr17_fl_tuft.mesh", 11.0, (1.5, 2.2), 150, {0: 1.0, 1: .3}),
    ("cr17_fl_sedge.mesh", 12.0, (1.5, 2.2), 150, {0: .8, 1: .5}),
    ("cr17_fl_cottongrass.mesh", 15.0, (1.5, 2.2), 150, {0: .7}),
    ("cr17_fl_anemone.mesh", 15.0, (2.2, 3.2), 150, {0: .5, 1: .6}),
    ("cr17_fl_bunchberry.mesh", 15.0, (2.2, 3.2), 150, {1: .9}),
    ("cr17_fl_twinflower.mesh", 15.0, (2.2, 3.2), 150, {1: .9}),
    ("cr17_fl_harebell.mesh", 18.0, (1.7, 2.4), 150, {0: .6}),
    ("cr17_fl_saxifrage.mesh", 18.0, (2.4, 3.4), 150, {2: 1.0, 0: .2}),
    ("cr17_fl_lupine.mesh", 24.0, (1.3, 1.8), 220, {0: .5}),
    ("cr17_fl_fireweed.mesh", 24.0, (1.0, 1.4), 220, {0: .5}),
    ("cr17_frock1.mesh", 40.0, (1.3, 4.5), 0, {1: .5, 2: 1.0}),
    ("cr17_frock2.mesh", 40.0, (0.6, 2.2), 0, {1: .5, 2: 1.0}),
    ("cr17_frock4.mesh", 46.0, (1.2, 4.5), 0, {1: .5, 2: 1.0}),
    ("cr17_frock6.mesh", 36.0, (0.5, 2.0), 0, {1: .5, 2: 1.0, 0: .15}),
    ("cr17_frock8.mesh", 42.0, (0.8, 3.1), 0, {1: .5, 2: 1.0}),
]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).resolve().parent / file)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def stock_scene(stock):
    """(object positions, path polylines by label) from the converted crbench.bzn text."""
    text = (ROOT / "Missions" / "crbench.bzn").read_bytes().decode("latin-1").replace("\r", "")
    objects = [(float(m[1]), float(m[2])) for m in re.finditer(r"posit_x \[1\] =\n(\S+)\n\s*posit_y \[1\] =\n\S+\n\s*posit_z \[1\] =\n(\S+)", text)]
    paths = {}
    for m in re.finditer(r"label = (\S+)\npointCount \[1\] =\n(\d+)\npoints \[\d+\] =\n((?:  [xz] \[1\] =\n\S+\n)+)", text):
        v = [float(x) for x in re.findall(r"\] =\n(\S+)\n", m[3])]
        paths[m[1]] = list(zip(v[0::2], v[1::2]))
    return objects, paths


def lanes(paths):
    """The polylines the scripted battle drives along (all straight foe/friend routes included)."""
    def p(name):
        return paths[name][0]
    goal = p("build1")
    out = [paths["go_path"], [p("spawn_point")] + paths["go_path"][:1]]
    for foe in ("foe1", "foe2"):
        out.append([p(foe), goal])
    out.append([p("friend1"), p("spawn_point")])
    out.append([p("art1"), goal])
    out.append(paths["camera1"])
    return out


def build(stock, toolbox, want_preview=None, write=True):
    sys.path.insert(0, str(toolbox))
    from battlezone.terrain.hg2 import read_hg2
    from battlezone.terrain.mat import read_mat
    w = load("build_misn18_water", "Build-Misn18Water.py")
    _, h = read_hg2(stock / "demo01.hg2")
    g = h.astype(float) * .1
    R, C = g.shape
    tiles = read_mat(stock / "demo01.mat", 4, 4)

    def tile(x, z):
        return int(tiles[int((z - MIN_Z) / 20), int(x / 20)]) >> 12

    objects, paths = stock_scene(stock)
    fury = lanes(paths)
    X = np.arange(C) * 5.
    Z = np.arange(R) * 5. + MIN_Z
    XX, ZZ = np.meshgrid(X, Z)
    outside = (XX < WATER_REGION[0]) | (XX > WATER_REGION[2]) | (ZZ < WATER_REGION[1]) | (ZZ > WATER_REGION[3])
    # --- water: Build-Misn18Water.model with demo01's constants ---------------------------------
    w.ORIGIN = ORIGIN
    w.MESHES = {"pools": "crbench_pools.mesh", "streams": "crbench_streams.mesh", "cascade": "crbench_cascade.mesh"}
    w.MATERIALS = {"pools": "CR17/Pools", "streams": "CR17/Streams", "cascade": "CR18/Cascade"}
    w.MODELS = ROOT / "Assets" / "Models"
    w.OBJECT_PAD, w.PATH_PAD, w.ZONE_PAD = 30, 40, 0
    w.POOL_RANGE, w.POOL_MIN_CELLS, w.POOL_MIN_DEPTH, w.POOL_SPACING = (60, 1200), 40, 1.0, 180
    w.INFLOW_ACC, w.MIN_STREAM, w.CASCADE_MIN_DROP, w.FALL_LIP = 60, 30, 0.0, None
    start = paths["spawn_point"][0]
    zones = [(start[0], start[1], 50, "base"), (*paths["build1"][0], 150, "transport")]
    excl = w.exclusion(g.shape, zones, fury, objects) | outside
    excl_stream = w.exclusion(g.shape, zones, fury, objects, w.STREAM_MARGIN) | outside
    # Outside the region the terrain drops to a notional sea, so basins and streams drain there instead of being rejected.
    g_model = np.where(outside, float(g.min()) - 30., g)
    m = w.model(g_model, excl, zones, excl_stream)
    wet = m["pool_cells"].copy()
    for x, _, z, hw in m["stream_points"]:
        iz, ix = round((z - MIN_Z) / 5), round(x / 5)
        wet[max(0, iz - 2):iz + 3, max(0, ix - 2):ix + 3] = True
    assert not (m["pool_cells"] & excl).any(), "pool inside an exclusion"
    # --- placement helpers ---------------------------------------------------------------------
    near_wet = np.zeros(g.shape, bool)
    ys, xs = np.nonzero(wet)
    for dz in range(-3, 4):
        for dx in range(-3, 4):
            near_wet[np.clip(ys + dz, 0, R - 1), np.clip(xs + dx, 0, C - 1)] = True
    gy, gx = np.gradient(g, 5.)
    slope = np.hypot(gx, gy)
    lane_clear = w.exclusion(g.shape, [], fury, objects, 0)         # 40 m on lanes, 30 m on objects

    def height(x, z):
        fr, fc = (z - MIN_Z) / 5., x / 5.
        r0, c0 = int(min(R - 2, max(0, fr))), int(min(C - 2, max(0, fc)))
        a, b = fr - r0, fc - c0
        return float(g[r0, c0] * (1 - a) * (1 - b) + g[r0, c0 + 1] * (1 - a) * b
                     + g[r0 + 1, c0] * a * (1 - b) + g[r0 + 1, c0 + 1] * a * b)

    def ok(x, z, lane_pad=True, max_slope=.9):
        if not (REGION[0] <= x <= REGION[2] and REGION[1] <= z <= REGION[3]):
            return False
        r, c = round((z - MIN_Z) / 5), round(x / 5)
        return not near_wet[r, c] and slope[r, c] < max_slope and not (lane_pad and lane_clear[r, c])

    # --- trees ---------------------------------------------------------------------------------
    rng = random.Random(SEED)
    cands = []
    x = REGION[0]
    while x <= REGION[2]:
        z = REGION[1]
        while z <= REGION[3]:
            px, pz = x + rng.uniform(-6, 6), z + rng.uniform(-6, 6)
            t = tile(px, pz) if REGION[0] <= px <= REGION[2] and REGION[1] <= pz <= REGION[3] else -1
            if t == 1 and ok(px, pz, max_slope=.6) and rng.random() < .8:
                cands.append((px, pz, rng.choice(TREE_ODFS)))
            z += TREE_SPACING
        x += TREE_SPACING
    focus = np.array([p for line in fury for p in line])
    cands.sort(key=lambda c: (float(np.min(np.hypot(focus[:, 0] - c[0], focus[:, 1] - c[1]))), c[0], c[1]))
    chosen = cands[:TREE_CAP]
    trees = [{"odf": o, "position": [round(px, 2), round(height(px, pz), 2), round(pz, 2)], "yaw": round(rng.uniform(0, 6.2832), 3)}
             for px, pz, o in chosen]
    tree_pts = np.array([(t["position"][0], t["position"][2]) for t in trees]).reshape(-1, 2)
    # --- undergrowth ---------------------------------------------------------------------------
    layers = []
    total = 0
    for mesh, spacing, (s0, s1), dist, kinds in GROUND:
        by_tile = {}
        step = spacing * (THIN if "frock" not in mesh else 1.0)
        x = REGION[0]
        while x <= REGION[2]:
            z = REGION[1]
            while z <= REGION[3]:
                px, pz = x + rng.uniform(-step / 2, step / 2), z + rng.uniform(-step / 2, step / 2)
                if REGION[0] <= px <= REGION[2] and REGION[1] <= pz <= REGION[3]:
                    keep = kinds.get(tile(px, pz), 0)
                    r, c = round((pz - MIN_Z) / 5), round(px / 5)
                    if keep and rng.random() < keep and not near_wet[r, c] and slope[r, c] < 1.0 and not (
                            len(tree_pts) and np.min(np.hypot(tree_pts[:, 0] - px, tree_pts[:, 1] - pz)) < 2.5):
                        by_tile.setdefault((int(px // TILE), int(pz // TILE)), []).append(
                            [round(px, 2), round(height(px, pz), 2), round(pz, 2), round(rng.uniform(0, 6.283), 3),
                             round(rng.uniform(s0, s1), 2)])
                z += step
            x += step
        for key in sorted(by_tile):
            layer = {"mesh": mesh, "instances": by_tile[key]}
            if dist:
                layer["distance"] = dist
            layers.append(layer)
            total += len(by_tile[key])
    data = {"layers": layers, "trees": trees,
            "water": {"pools": {"mesh": w.MESHES["pools"], "material": w.MATERIALS["pools"]},
                      "streams": {"mesh": w.MESHES["streams"], "material": w.MATERIALS["streams"]},
                      "cascade": {"mesh": w.MESHES["cascade"], "material": w.MATERIALS["cascade"]},
                      "position": list(ORIGIN)}}
    info = {"trees": len(trees), "tree_candidates": len(cands), "layers": len(layers), "plants": total,
            "pools": len(m["pools"]), "pool_cells": int(m["pool_cells"].sum()), "streams": m["streams"],
            "stream_points": len(m["stream_points"]), "cascade_drop": m["cascade"]["drop"]}
    if want_preview:
        from PIL import Image
        shade = np.clip(128 + 20 * (gx - gy), 0, 255)
        img = np.stack([shade] * 3, -1).astype(np.uint8)
        img[outside] = img[outside] // 3
        img[m["pool_cells"]] = (40, 200, 220)
        for sx, _, sz, _ in m["stream_points"]:
            img[round((sz - MIN_Z) / 5), round(sx / 5)] = (20, 60, 255)
        for t in trees:
            img[round((t["position"][2] - MIN_Z) / 5), round(t["position"][0] / 5)] = (0, 160, 0)
        for ox, oz in objects:
            img[round((oz - MIN_Z) / 5), round(ox / 5)] = (255, 0, 0)
        for line in fury:
            for px, pz in line:
                img[round((pz - MIN_Z) / 5), round(px / 5)] = (255, 255, 0)
        r0, r1 = round((WATER_REGION[1] - MIN_Z) / 5), round((WATER_REGION[3] - MIN_Z) / 5)
        c0, c1 = round(WATER_REGION[0] / 5), round(WATER_REGION[2] / 5)
        Image.fromarray(img[r0:r1, c0:c1][::-1]).resize(((c1 - c0) * 3, (r1 - r0) * 3), Image.NEAREST).save(want_preview)
    if write:
        w.write_meshes(m, toolbox)
        lua = "-- Generated by Tools/MissionBuild/Build-CrbenchFlora.py (fixed seed %d): crbench dressing tables.\nreturn %s\n" % (
            SEED, w.lua(data))
        (ROOT / "Scripts" / "CRBenchSites.lua").write_text(lua, encoding="utf-8", newline="\n")
    return info


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stock", type=Path, default=STOCK)
    ap.add_argument("--toolbox", type=Path, default=ROOT.parent / "Battlezone98_Modding_Toolbox")
    ap.add_argument("--preview", type=Path)
    ap.add_argument("--report", action="store_true", help="compute and print only; write nothing")
    a = ap.parse_args()
    print(json.dumps(build(a.stock, a.toolbox, a.preview, not a.report), indent=1))
