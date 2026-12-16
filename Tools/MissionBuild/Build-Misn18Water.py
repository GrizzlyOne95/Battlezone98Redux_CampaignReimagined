"""Build the mission 18 (Achilles) water: standing pools, streams that run down into
them and one cascade, as baked meshes plus a run-length watermask for CRWake.

Modelled on Tools/MissionBuild/Build-Misn17Jungle.py (priority-flood pools, D8 stream routing on a
blurred surface, the same ribbon and pool-quad bakes, and its `water_mask`, imported
rather than copied) with three differences:

  * NOTHING IS CARVED. Misn17 cuts channel beds into its heightmap; here every pool
    fills an existing closed basin and every stream follows the existing gradient, so
    Missions/misn18.hg2 is read, never written, and its hash is pinned in the manifest.
  * Water is kept out of everything the mission needs: the 24 tornado keep-clear
    circles (Build-Misn18Storm.keep_clear: start/recycler, transport and thrusters, the
    discovery point, every spawn, the ambush column, which also covers the dropship
    ring of CRDrop18) plus a pad, the polylines of the spawn/return/dontgo paths the
    Fury arrivals use, and every stock object. A pool touching that area is rejected; a
    stream ends where it would enter it.
  * One cascade: the steepest drop on the kept streams is cut out of the stream mesh,
    drawn as its own sheet (CR18/Cascade) and given a mist emitter at its foot.

Outputs (Tools/MissionBuild/Build-Misn18Storm.py calls this too, so one run writes everything):

  Assets/Models/cr18_pools.mesh, cr18_streams.mesh, cr18_cascade.mesh
  Scripts/CRStorm18Sites.lua            the `watermask`, `water` and `cascade` keys
  References/Misn18Storm/source-assets.json   hashes (water section)

  python Tools/MissionBuild/Build-Misn18Water.py --stock <Battlezone_Source>/BZ1/1.5/Battlezone_Install/stock
  python -I Tools/MissionBuild/Build-Misn18Water.py --check       (CI: outputs match the manifest)
"""
from pathlib import Path
import argparse
import hashlib
import heapq
import importlib.util
import json
import math
import struct
import sys

try:
    import numpy as np
except ImportError:     # --check needs only the standard library
    np = None

ROOT = Path(__file__).resolve().parents[2]
HG2 = ROOT / "Missions" / "misn18.hg2"
SITES = ROOT / "Scripts" / "CRStorm18Sites.lua"
MANIFEST = ROOT / "References" / "Misn18Storm" / "source-assets.json"
MODELS = ROOT / "Assets" / "Models"
MESHES = {"pools": "cr18_pools.mesh", "streams": "cr18_streams.mesh", "cascade": "cr18_cascade.mesh"}
MATERIALS = {"pools": "CR18/Pools", "streams": "CR18/Streams", "cascade": "CR18/Cascade"}
OUTPUTS = [MODELS / n for n in MESHES.values()]

MIN_X, MIN_Z = 0, 97280
ORIGIN = (1280.0, 0.0, 99840.0)    # meshes are local to this point (render z is mirrored)
MARGIN = 5                          # cells kept dry at the map edge

ZONE_PAD = 30            # m added to every keep-clear circle
PATH_PAD = 45            # m either side of the Fury spawn/return/dontgo path polylines
OBJECT_PAD = 28          # m around every stock object
POOLS = 4                # standing pools chosen
POOL_MIN_CELLS, POOL_MAX_CELLS = 60, 1500
POOL_MIN_DEPTH = 1.3     # m of fill over the lowest cell
POOL_SPACING = 260       # m between chosen pools
POOL_RANGE = (330, 1400) # m from the base/transport: near enough to be seen, outside the zones
INFLOWS = 2              # streams into each pool
INFLOW_ACC = 60          # drainage cells (5 m) where a stream starts
MIN_STREAM = 20          # m
STREAM_DEPTH = .45       # m over the lowest ground of a section: OpenShim terrain micro-relief adds up to 0.6 m
STREAM_CAP = 7.0         # m: widest half-width, for ground too flat to have banks
FALL_LIP = (1710., 98420.)   # (x, z) on the cliff the waterfall runs down; None: CASCADE_RUN below
FALL_EDGE = 12.          # m lost within 10 m of stream: where the water leaves the stream bed
FALL_MIN_DROP = 60.      # m
FALL_LEDGES = (28., 74., 112.)  # m down the fall where a rock ledge throws the water clear
FALL_ACC, FALL_FEED = 12, 160   # drainage cells and m of the stream above it
FALL_POOL = 1.2          # m of water over the lowest ground of the basin below
ROCK_SPACING = 7.        # m between boulder clumps on a bank, on average
MAX_BURIED = .05         # share of a stream's centre that may lie under the ground
CASCADE_RUN = 22         # m of stream length for the steepest-drop search
CASCADE_MIN_DROP = 6.0   # m
STREAM_MARGIN = 10       # m: a stream ends this much sooner, so its drawn width and mask stay clear too
N8 = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).resolve().parent / file)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


j17 = load("build_misn17_jungle", "Build-Misn17Jungle.py")
ribbon = load("stream_ribbon", "stream_ribbon.py")


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def lua(v):
    if isinstance(v, dict):
        return "{" + ",".join(k + "=" + lua(x) for k, x in v.items()) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    return json.dumps(v)


def flood(h):
    """Priority flood from the border: the surface with every closed basin filled."""
    R, C = h.shape
    fill = h.copy()
    seen = np.zeros(h.shape, bool)
    seen[[0, -1], :] = True
    seen[:, [0, -1]] = True
    pq = [(fill[r, c], r, c) for r, c in zip(*np.nonzero(seen))]
    heapq.heapify(pq)
    while pq:
        v, r, c = heapq.heappop(pq)
        for dr, dc in N8:
            rr, cc = r + dr, c + dc
            if 0 <= rr < R and 0 <= cc < C and not seen[rr, cc]:
                seen[rr, cc] = True
                fill[rr, cc] = max(h[rr, cc], v + 1e-3)
                heapq.heappush(pq, (fill[rr, cc], rr, cc))
    return fill


def stock_inputs(stock, toolbox):
    """(zones, path polylines, object positions) from the stock .bzn, exactly as the
    storm builder reads them."""
    sys.path.insert(0, str(toolbox))
    from battlezone.bzn.bz1 import read_bzn
    storm = load("build_misn18_storm", "Build-Misn18Storm.py")
    bzn = read_bzn(Path(stock) / "misn18.bzn", odf_dirs=[Path(stock)])
    objects, points = [], []
    for o in bzn.objects:
        t = o.fields["transform"].value
        objects.append((o.label, t[9], t[11], o.prjid))
        points.append((t[9], t[11]))
    paths, lines = {}, {}
    for p in bzn.paths:
        name = p["label"].value.rstrip(b"\0").decode()
        paths[name] = [(round(x), round(z)) for x, z in p["points"].value]
        lines[name] = [(float(x), float(z)) for x, z in p["points"].value]
    zones = storm.keep_clear(objects, paths)
    fury = [pl for n, pl in lines.items() if n.startswith(("spawn", "return", "dontgo", "transfound"))]
    return zones, fury, points


def exclusion(shape, zones, fury, points, extra=0):
    """True where water must not be: zones + pad, Fury path corridors, stock objects."""
    R, C = shape
    X = np.arange(C) * 5.
    Z = np.arange(R) * 5. + MIN_Z
    XX, ZZ = np.meshgrid(X, Z)
    out = np.zeros(shape, bool)
    for x, z, r, _ in zones:
        out |= (XX - x) ** 2 + (ZZ - z) ** 2 < (r + ZONE_PAD + extra) ** 2
    for x, z in points:
        out |= (XX - x) ** 2 + (ZZ - z) ** 2 < (OBJECT_PAD + extra) ** 2
    for line in fury:
        for (ax, az), (bx, bz) in zip(line, line[1:]) if len(line) > 1 else [(line[0], line[0])]:
            dx, dz = bx - ax, bz - az
            l2 = dx * dx + dz * dz
            t = np.clip(((XX - ax) * dx + (ZZ - az) * dz) / l2, 0, 1) if l2 else 0
            out |= (XX - (ax + dx * t)) ** 2 + (ZZ - (az + dz * t)) ** 2 < (PATH_PAD + extra) ** 2
    return out


def pool_tile(mesh, x, z, level):
    verts, indices = mesh
    base = len(verts)
    for ox, oz in [(-2.5, -2.5), (2.5, -2.5), (2.5, 2.5), (-2.5, 2.5)]:
        verts.append(vertex(x + ox, level, z + oz, (0, 1, 0), (x + ox) / 18, (z + oz) / 18))
    indices.extend([base, base + 1, base + 2, base, base + 2, base + 3])


def waterfall(g, blocked, height, meshes, stream_points, pool_cells, ribbons):
    """The fall at FALL_LIP: a stream down to the lip, the leap, rapids to the basin below
    and a pool there. The existing streams are all drawn whole."""
    for q in ribbons:
        ribbon.emit(q, ORIGIN, *meshes["streams"])
        stream_points += ribbon.points(q)
    blocked = blocked | edge_band(g.shape)
    cell = lambda x, z: (round((z - MIN_Z) / 5), round(x / 5))
    pts = lambda cells: [(c * 5., r * 5. + MIN_Z) for r, c in cells]
    lip = cell(*FALL_LIP)
    head = ribbon.brink(g, lip, blocked, MIN_Z, height, STREAM_DEPTH, FALL_ACC, FALL_FEED, FALL_EDGE)
    edge = head[-4]          # the sheet starts under the last of the stream, so no gap shows
    foot, drop, ledges = ribbon.leap(edge, height, ORIGIN, *meshes["cascade"], ledges=FALL_LEDGES)
    if drop < FALL_MIN_DROP:
        raise SystemExit("the waterfall drops only %.1f m" % drop)
    run = ribbon.downhill(g, cell(foot[0], foot[2]), blocked, 200)
    basin = run[-1]
    level = float(g[basin]) + FALL_POOL
    tiles = j17.pool_tiles(g, [basin], level, blocked)
    if tiles.sum() > POOL_MAX_CELLS:
        raise SystemExit("the plunge basin does not hold a pool: %d cells" % tiles.sum())
    for r, c in zip(*np.nonzero(tiles)):
        if not pool_cells[r, c]:
            pool_tile(meshes["pools"], c * 5., r * 5. + MIN_Z, level)
            pool_cells[r, c] = True
    shore = next((i for i, p in enumerate(run) if g[p] < level - .3), len(run) - 1)
    tail = ribbon.sections([(foot[0], foot[2])] + pts(run[1:shore + 1]), height, STREAM_DEPTH, 5., level, taper=1.)
    for q in tail:
        # White water where the fall lands, easing off over 15 m.
        q["fall"] = max(q["fall"], 1 - q["s"] / 15)
    for q in (head, tail):
        ribbon.emit(q, ORIGIN, *meshes["streams"])
        stream_points += ribbon.points(q)
        ribbons.append(q)
    return {"x": round(foot[0], 2), "y": round(foot[1], 2), "z": round(foot[2], 2), "drop": round(float(drop), 2),
            "top": [round(edge["x"], 2), round(float(edge["level"]), 2), round(edge["z"], 2)], "ledges": ledges}


def edge_band(shape):
    out = np.ones(shape, bool)
    out[MARGIN:-MARGIN, MARGIN:-MARGIN] = False
    return out


def model(g, excl, zones, excl_stream):
    """Pools, streams and the cascade on the heightmap `g` (metres, 5 m grid). Pure."""
    R, C = g.shape
    X = np.arange(C) * 5.
    Z = np.arange(R) * 5. + MIN_Z
    fill = flood(g)
    # --- pools ---------------------------------------------------------------------
    deep = (fill - g) > .6
    label = np.full(g.shape, -1)
    comps = []
    for r, c in zip(*np.nonzero(deep)):
        if label[r, c] >= 0:
            continue
        comp = [(r, c)]
        label[r, c] = len(comps)
        k = 0
        while k < len(comp):
            a, b = comp[k]
            k += 1
            for dr, dc in N8:
                rr, cc = a + dr, b + dc
                if 0 <= rr < R and 0 <= cc < C and deep[rr, cc] and label[rr, cc] < 0:
                    label[rr, cc] = len(comps)
                    comp.append((rr, cc))
        comps.append(comp)
    anchors = [(z[0], z[1]) for z in zones if z[3] in ("base", "transport")]
    cands = []
    for i, comp in enumerate(comps):
        cells = tuple(np.array(comp).T)
        if len(comp) < 40:
            continue
        r0, r1, c0, c1 = cells[0].min(), cells[0].max(), cells[1].min(), cells[1].max()
        # The pool, bank and all, must stay clear (one cell of dilation + the pad).
        win = excl[max(0, r0 - 2):r1 + 3, max(0, c0 - 2):c1 + 3]
        wl = label[max(0, r0 - 2):r1 + 3, max(0, c0 - 2):c1 + 3] == i
        if (win & wl).any():
            continue
        if r0 < MARGIN or c0 < MARGIN or r1 > R - 1 - MARGIN or c1 > C - 1 - MARGIN:
            continue
        level = min(float(fill[cells].max()), float(g[cells].min()) + 2.)
        if len(comp) > POOL_MAX_CELLS:
            level = min(level, float(np.sort(g[cells])[POOL_MAX_CELLS - 1]))
        wet = int((g[cells] <= level + .2).sum())
        depth = level - float(g[cells].min())
        if wet < POOL_MIN_CELLS or depth < POOL_MIN_DEPTH:
            continue
        cx, cz = float(X[cells[1]].mean()), float(Z[cells[0]].mean())
        near = min(math.hypot(cx - ax, cz - az) for ax, az in anchors)
        if not POOL_RANGE[0] <= near <= POOL_RANGE[1]:
            continue
        cands.append({"id": i, "cells": wet, "level": level, "depth": depth, "x": cx, "z": cz,
                      "score": min(wet, 900) * min(depth, 3.0) / (1 + near / 700.)})
    cands.sort(key=lambda c: (-c["score"], c["id"]))
    chosen = []
    for c in cands:
        if all(math.hypot(c["x"] - o["x"], c["z"] - o["z"]) >= POOL_SPACING for o in chosen):
            c["tiles"] = j17.pool_tiles(g, comps[c["id"]], c["level"], excl)
            # Two basins joined by shallow water are one lake; keep the better one.
            if any((c["tiles"] & o["tiles"]).any() for o in chosen):
                continue
            chosen.append(c)
        if len(chosen) == POOLS:
            break
    pool_level = {c["id"]: c["level"] for c in chosen}
    pool_cells = np.zeros(g.shape, bool)
    pverts, pindices = [], []
    for c in chosen:
        for r, cc in zip(*np.nonzero(c["tiles"])):
            pool_cells[r, cc] = True
            pool_tile((pverts, pindices), X[cc], Z[r], c["level"])
    # --- streams: real downhill runs into each pool (the basins are closed: no outflow) ---
    runs = ribbon.inflows(g, pool_cells, excl_stream | edge_band(g.shape), INFLOWS, INFLOW_ACC, MIN_STREAM,
                          [c["tiles"] for c in chosen])
    height = ribbon.ground(g, MIN_Z)
    ribbons = []
    for k, cells, acc in runs:
        pts = [(X[c], Z[r]) for r, c in cells]
        ribbons.append(ribbon.sections(pts, height, STREAM_DEPTH, STREAM_CAP, chosen[k]["level"]))
    meshes = {"pools": (pverts, pindices), "streams": ([], []), "cascade": ([], [])}
    stream_points = []
    if FALL_LIP:
        cascade = waterfall(g, excl_stream, height, meshes, stream_points, pool_cells, ribbons)
    else:
        # The cascade: the steepest CASCADE_RUN of any stream.
        best = None
        for ri, q in enumerate(ribbons):
            for i in range(len(q)):
                j = next((j for j in range(i, len(q)) if q[j]["s"] - q[i]["s"] >= CASCADE_RUN), None)
                if j is not None and (best is None or q[i]["level"] - q[j]["level"] > best[0]):
                    best = (q[i]["level"] - q[j]["level"], ri, i, j)
        if best is None or best[0] < CASCADE_MIN_DROP:
            raise SystemExit("no stream drop of %.1f m in %d m: the cascade has nowhere to go (best %s)" % (CASCADE_MIN_DROP, CASCADE_RUN, best))
        drop_m, cri, ci, cj = best
        for ri, q in enumerate(ribbons):
            spans = [(0, len(q) - 1, "streams")]
            if ri == cri:
                spans = [(0, ci, "streams"), (ci, cj, "cascade"), (cj, len(q) - 1, "streams")]
            for a, b, which in spans:
                if b > a:
                    ribbon.emit(q[a:b + 1], ORIGIN, *meshes[which])
            stream_points += ribbon.points(q)
        top, foot = ribbons[cri][ci], ribbons[cri][cj]
        cascade = {"x": round(foot["x"], 2), "y": round(float(foot["level"]), 2), "z": round(foot["z"], 2),
                   "drop": round(float(drop_m), 2), "top": [round(top["x"], 2), round(float(top["level"]), 2), round(top["z"], 2)]}
    worst = max(ribbon.buried(q, height) for q in (ribbons[:-2] if FALL_LIP else ribbons))   # the fall's feed is a steep gully
    if worst > MAX_BURIED:
        raise SystemExit("a stream has %d%% of its centre under the ground" % (100 * worst))
    # mist at the foot of the fall, a little off the sheet
    return {"pools": chosen, "pool_cells": pool_cells, "meshes": meshes, "stream_points": stream_points,
            "streams": len(ribbons), "cascade": cascade, "pool_level": pool_level, "ribbons": ribbons, "ground": g}


def vertex(x, y, z, normal, u, v):
    return (x - ORIGIN[0], y, -(z - ORIGIN[2]), float(normal[0]), float(normal[1]), float(normal[2]), u, v)


def quad(vs, ix, a, b, c, d):
    # Faces up (+Y) whatever the corner order.
    p = [np.array(vs[i][:3]) for i in (a, b, c)]
    if np.cross(p[1] - p[0], p[2] - p[0])[1] < 0:
        b, d = d, b
    ix.extend([a, b, c, a, c, d])


def write_meshes(m, toolbox):
    sys.path.insert(0, str(toolbox))
    from battlezone.meshes import ogre
    MODELS.mkdir(parents=True, exist_ok=True)
    height = ribbon.ground(m["ground"], MIN_Z)
    rocks = {k: ribbon.Rocks(ogre, ROOT / "Assets" / "Models", height, ORIGIN, 18018, "CR18/StreamRock") for k in ("streams", "cascade")}
    for q in m["ribbons"]:
        rocks["streams"].along(q, ROCK_SPACING)
    for ledge in m["cascade"].pop("ledges", ()):
        rocks["cascade"].ledge(*ledge)
    rocks["cascade"].basin(m["cascade"]["x"], m["cascade"]["z"])
    for key, (verts, indices) in m["meshes"].items():
        assert verts and indices, "no %s geometry" % key
        if key != "pools":
            (MODELS / MESHES[key]).write_bytes(ribbon.mesh_bytes(ogre, MATERIALS[key], verts, indices, rocks[key]))
            continue
        geo = ogre.Geometry(vertex_count=len(verts), elements=[ogre.VertexElement(0, 2, 1, 0, 0),
                            ogre.VertexElement(0, 2, 4, 12, 0), ogre.VertexElement(0, 1, 7, 24, 0)],
                            buffers={0: ogre.VertexBuffer(0, 32, b"".join(struct.pack("<8f", *v) for v in verts), 0)})
        mesh = ogre.OgreMesh(version="[MeshSerializer_v1.100]", endian="<",
                             submeshes=[ogre.SubMesh(material=MATERIALS[key], uses_shared_vertices=False, indices=indices,
                                                     use32bit=len(verts) > 65535, operation=4, geometry=geo)])
        (MODELS / MESHES[key]).write_bytes(ogre.write_mesh(mesh))


def sites_data(m, shape):
    """The keys spliced into CRStorm18Sites.lua (last in the table, from `watermask`)."""
    mask = j17.water_mask(m["pool_cells"], m["stream_points"], 0, 0, shape)
    pos = [ORIGIN[0], ORIGIN[1], ORIGIN[2]]
    return {
        "watermask": mask,
        "water": {"pools": {"mesh": MESHES["pools"], "position": pos, "material": MATERIALS["pools"]},
                  "streams": {"mesh": MESHES["streams"], "position": pos, "material": MATERIALS["streams"]},
                  "cascade": {"mesh": MESHES["cascade"], "position": pos, "material": MATERIALS["cascade"]},
                  "pools_info": [{"x": round(c["x"]), "z": round(c["z"]), "level": round(c["level"], 2),
                                  "cells": c["cells"]} for c in m["pools"]]},
        "cascade": {k: v for k, v in m["cascade"].items() if k != "ledges"},
    }


def splice(text, data):
    tail = "".join("," + k + "=" + lua(v) for k, v in data.items())
    i = text.find(",watermask=")
    if i < 0:
        i = text.rindex("}")
    return text[:i] + tail + "}\n"


def compute(stock, toolbox):
    sys.path.insert(0, str(toolbox))
    from battlezone.terrain.hg2 import read_hg2
    _, h = read_hg2(HG2)
    g = h.astype(float) * .1
    zones, fury, points = stock_inputs(stock, toolbox)
    excl = exclusion(g.shape, zones, fury, points)
    m = model(g, excl, zones, exclusion(g.shape, zones, fury, points, STREAM_MARGIN))
    # Belt and braces: not one water cell in an exclusion.
    wet = np.zeros(g.shape, bool)
    wet |= m["pool_cells"]
    for x, _, z, w in m["stream_points"]:
        iz, ix = round((z - MIN_Z) / 5), round(x / 5)
        wet[iz, ix] = True
    assert not (wet & excl).any(), "water inside an exclusion zone"
    data = sites_data(m, g.shape)
    mask = data["watermask"]
    for i, row in enumerate(mask["rows"]):
        for k in range(0, len(row), 2):
            assert not excl[mask["firstRow"] + i, row[k]:row[k] + row[k + 1]].any(), "watermask cell inside an exclusion zone"
    return g, m, data


def update_manifest(extra):
    manifest = json.loads(MANIFEST.read_text())
    manifest.setdefault("outputs", {})
    for p in OUTPUTS + [SITES]:
        manifest["outputs"][p.name] = sha_lua(p) if p.suffix == ".lua" else sha(p)
    manifest["water"] = extra
    MANIFEST.write_text(json.dumps(manifest, indent=2) + "\n", newline="\n")


def sha_lua(path):
    return hashlib.sha256(Path(path).read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def build(stock, toolbox, write_sites=True):
    g, m, data = compute(stock, toolbox)
    write_meshes(m, toolbox)
    if write_sites:
        text = SITES.read_text(encoding="utf-8")
        SITES.write_text(splice(text, data), encoding="utf-8", newline="\n")
        update_manifest(info(m, data))
    return g, m, data


def info(m, data):
    return {"heightmap": "Missions/misn18.hg2", "heightmapSha256": sha(HG2), "carved": False,
            "pools": len(m["pools"]), "poolCells": int(m["pool_cells"].sum()), "streams": m["streams"],
            "streamPoints": len(m["stream_points"]), "maskCells": data["watermask"]["cells"],
            "cascadeDrop": data["cascade"]["drop"]}


def preview(g, m, stock, toolbox, path):
    from PIL import Image
    zones, fury, points = stock_inputs(stock, toolbox)
    excl = exclusion(g.shape, zones, fury, points)
    gy, gx = np.gradient(g)
    shade = np.clip(128 + 20 * (gx - gy), 0, 255)
    img = np.stack([shade] * 3, -1).astype(np.uint8)
    img[excl] = img[excl] // 2 + (90, 0, 0)
    img[m["pool_cells"]] = (40, 200, 220)
    for x, _, z, w in m["stream_points"]:
        img[round((z - MIN_Z) / 5), round(x / 5)] = (20, 60, 255)
    c = m["cascade"]
    img[round((c["z"] - MIN_Z) / 5) - 2:round((c["z"] - MIN_Z) / 5) + 3, round(c["x"] / 5) - 2:round(c["x"] / 5) + 3] = (255, 255, 0)
    Image.fromarray(img[::-1]).resize((img.shape[1] * 2, img.shape[0] * 2), Image.NEAREST).save(path)


def check():
    manifest = json.loads(MANIFEST.read_text())
    bad = [p.name for p in OUTPUTS if not p.exists() or sha(p) != manifest["outputs"].get(p.name)]
    water = manifest.get("water") or {}
    if water.get("heightmapSha256") != sha(HG2):
        bad.append("Missions/misn18.hg2 (water was modelled on a different heightmap; it must stay uncarved)")
    if "watermask=" not in SITES.read_text(encoding="utf-8"):
        bad.append("CRStorm18Sites.lua watermask")
    if bad:
        raise SystemExit("Misn18 water outputs differ from the manifest: " + ", ".join(bad))
    print("Misn18 water outputs match the manifest.")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stock", type=Path)
    ap.add_argument("--toolbox", type=Path, default=ROOT.parent / "Battlezone98_Modding_Toolbox")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--preview", type=Path, help="with --report: write a top-down review image")
    ap.add_argument("--report", action="store_true", help="compute and print the selection; write nothing")
    a = ap.parse_args()
    if a.check:
        check()
    elif a.stock and a.report:
        g, m, data = compute(a.stock, a.toolbox)
        if a.preview:
            preview(g, m, a.stock, a.toolbox, a.preview)
        print(json.dumps({"info": info(m, data), "pools": data["water"]["pools_info"], "cascade": m["cascade"]}, indent=1))
    elif a.stock:
        g, m, data = build(a.stock, a.toolbox)
        print("Built misn18 water:", info(m, data))
    else:
        ap.error("--stock or --check required")
