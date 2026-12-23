"""Cockpit of the CRA mobile repair unit (cvmru), built from the CRA cockpit kit and the unit's own hull.

    python Tools/UnitsAndBuildings/Build-CraMruCockpit.py

Writes Assets/Models/cvmru_cockpit.mesh/.skeleton, Materials/CR_cvmru_cockpit.material and References/CVMruCockpit/build.json.
The liner follows the inside of the cab with the hull's own window layout; the hull seen through the windows is cut from
Assets/Models/cvmru.mesh and keeps its paint.

Cockpit coordinates (eye local): +X screen-left, +Y up, +Z forward, eye at the origin, identity basis. The liner is laid out in the
Blender hull frame (front = -Y); game space = (bx, bz, -by) of it.
"""
import hashlib
import io
import json
import sys
from collections import Counter
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "Tools"), str(ROOT / "Tools" / "CockpitsAndRigs")]

import cockpitframes as frames  # noqa: E402
import cockpitglass as cg  # noqa: E402
import combatcockpits  # noqa: E402
import kithardware  # noqa: E402
import reddevilcockpit as shared  # noqa: E402
from bzmodellibs import ogreskeleton as osk  # noqa: E402
import bzrmodelporter.spacial as sp  # noqa: E402

EYE_B = np.array([0.0, 0.50, 1.88])        # the eye: inside the cab, behind the visor band
WALL = 0.05                                # liner inset from the cab's outer planes
CHF = 0.04                                 # liner corner chamfer
Z_FLOOR, Z_BASE, Z_TOP = 1.33, 1.50, 2.25  # floor sunk into the deck, cab base, ceiling
CAB, DECK = "CRV/CRACockpitKit", "CRV/CVMRUDeck"
SKEL = "cvmru_cockpit.skeleton"
ROOTB, POVB, SHELL = "CVM11BDA", "CVM11POV", "CVM21BDA"   # VDF part names (Assets/Models/cvmru.vdf); 21BDA = cockpit shell
EYE_GAME = np.array([EYE_B[0], EYE_B[2], -EYE_B[1]])


def b2l(p):
    """Blender hull frame -> eye-local (+X left, +Y up, +Z forward)."""
    p = np.asarray(p, float)
    return np.stack([p[..., 0] - EYE_B[0], p[..., 2] - EYE_B[2], -(p[..., 1] - EYE_B[1])], -1)


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


# ---------------------------------------------------------------- cab liner (Blender frame)
def hw(z):
    return 0.7 - 0.375 * (max(z, Z_BASE) - 1.5) - 1.068 * WALL


def yf(z):
    return -0.2 + 0.375 * (max(z, Z_BASE) - 1.5) + 1.068 * WALL


def yr(z):
    return 1.2 - 0.5 * (max(z, Z_BASE) - 1.5) - 1.118 * WALL


def lat_bounds(e, z):
    if e in (0, 4):
        return -(hw(z) - CHF), hw(z) - CHF
    return yf(z) + CHF, yr(z) - CHF


def wp(e, lam, z):
    """Point on wall edge e (0 front, 2 right, 4 rear, 6 left) at lateral fraction lam, height z."""
    lo, hi = lat_bounds(e, z)
    lat = lo + lam * (hi - lo)
    if e == 0:
        return np.array([lat, yf(z), z])
    if e == 4:
        return np.array([lat, yr(z), z])
    return np.array([hw(z) if e == 2 else -hw(z), lat, z])


def lam_of(e, lat, z):
    lo, hi = lat_bounds(e, z)
    return (lat - lo) / (hi - lo)


def ring_pts(z):
    h, f, r, c = hw(z), yf(z), yr(z), CHF
    return [np.array(p) for p in ((-h + c, f, z), (h - c, f, z), (h, f + c, z), (h, r - c, z),
                                  (h - c, r, z), (-h + c, r, z), (-h, r - c, z), (-h, f + c, z))]


def make_openings():
    """(edge, lam0, lam1, z0, z1): the hull's own recess layout (visor band, slit, rear window, side windows)."""
    o = []
    for e, x, z0, z1 in ((0, 0.425, 1.757, 1.963), (0, 0.25, 2.112, 2.168), (4, 0.30, 1.887, 1.994)):
        zc = (z0 + z1) / 2
        o.append((e, lam_of(e, -x, zc), lam_of(e, x, zc), z0, z1))
    for e in (2, 6):
        for y0, y1 in ((0.095, 0.445), (0.545, 0.895)):
            o.append((e, lam_of(e, y0, 1.9), lam_of(e, y1, 1.9), 1.806, 1.994))
    return o


def opening_corners(o):
    e, l0, l1, z0, z1 = o
    return [wp(e, l0, z0), wp(e, l1, z0), wp(e, l1, z1), wp(e, l0, z1)]


def build_liner(M, openings):
    """Closed octagonal tub; a conforming grid so the only unmatched edges are the opening loops."""
    zs = sorted({Z_FLOOR, Z_BASE, Z_TOP} | {o[3] for o in openings} | {o[4] for o in openings})
    bps = {e: sorted({o[1] for o in openings if o[0] == e} | {o[2] for o in openings if o[0] == e}) for e in (0, 2, 4, 6)}
    M.lining = True
    for za, zb in zip(zs, zs[1:]):
        ra, rb = ring_pts(za), ring_pts(zb)
        for k in (1, 3, 5, 7):
            M.face(b2l([ra[k], ra[(k + 1) % 8], rb[(k + 1) % 8], rb[k]]))
        for e in (0, 2, 4, 6):
            toks = [0.0] + bps[e] + [1.0]
            for a, b in zip(toks, toks[1:]):
                if any(o[0] == e and a >= o[1] - 1e-9 and b <= o[2] + 1e-9 and za >= o[3] - 1e-9 and zb <= o[4] + 1e-9 for o in openings):
                    continue
                quad = b2l([wp(e, a, za), wp(e, b, za), wp(e, b, zb), wp(e, a, zb)])
                combatcockpits.Hardware.face(M, quad)      # plain record for the closure proof
                M.kit.tiled(quad, "armor", -quad.mean(0))
        for e in (0, 2, 4, 6):                              # the boards and markings see one wall under the windows, not its grid cells
            if zb <= Z_BASE + 1e-9 or za < Z_BASE - 1e-9 or za > Z_BASE + 1e-9:
                continue
            low = min(o[3] for o in openings if o[0] == e)
            quad = b2l([wp(e, 0, za), wp(e, 1, za), wp(e, 1, low), wp(e, 0, low)])
            M.walls.append(dict(p=quad, n=unit(np.cross(quad[1] - quad[0], quad[2] - quad[0])), rail=True, busy=[]))
    for w in M.walls:
        w["n"] = w["n"] if w["n"] @ -w["p"].mean(0) > 0 else -w["n"]
    for z, chart in ((Z_FLOOR, "floor"), (Z_TOP, "armor")):
        ring = []
        for k, p in enumerate(ring_pts(z)):
            ring.append(p)
            if k in (0, 2, 4, 6):
                ring += [wp(k, lam, z) for lam in (bps[k] if k in (0, 2) else bps[k][::-1])]
        ring = list(b2l(ring))
        c = np.mean(ring, 0)
        for a, b in zip(ring, ring[1:] + ring[:1]):
            combatcockpits.Hardware.face(M, [c, a, b])
        M.kit.tiled(ring_loc(z), chart, -c)
    M.lining = False


def ring_loc(z):
    return b2l(ring_pts(z))


def build_cabin_fittings(M):
    """One wide dash under the visor and the seat. Local coords (x left, y up, z forward)."""
    def f_of(u):                                            # inner front wall, forward distance at height u
        return EYE_B[1] - yf(EYE_B[2] + u)
    u_t, u_b, u_fl, u_k, xd = -0.15, -0.40, Z_FLOOR - EYE_B[2], Z_BASE - EYE_B[2], 0.45
    T, B, f_w = np.array([0, u_t, f_of(u_t)]), np.array([0, u_b, 0.20]), f_of(u_k)

    def pt(x, q, y=None):
        return np.array([x, q[1] if y is None else y, q[2]])
    M.cassette([pt(xd, T), pt(-xd, T), pt(-xd, B), pt(xd, B)], "console", .012)
    M.face([pt(xd, B), pt(-xd, B), pt(-xd, B, u_fl), pt(xd, B, u_fl)], "trim", (0, 0, -1))
    for sx in (1, -1):
        cheek = [pt(sx * xd, T), pt(sx * xd, B), pt(sx * xd, B, u_fl), np.array([sx * xd, u_fl, f_w]), np.array([sx * xd, u_k, f_w])]
        M.kit.tiled(cheek, "armor", (sx, 0, 0))
    M.kit.box((-0.24, u_fl, -0.34), (0.24, -0.31, 0.10), "seat")
    M.kit.box((-0.24, u_fl, -0.40), (0.24, 0.02, -0.34), "seat")
    return dict(dashTop=T.tolist(), dashBottom=B.tolist(), panels=M.panels)


def offset_loop(P, d):
    """Offset a planar closed polygon outward by d (perpendicular to every edge)."""
    P = [np.asarray(q, float) for q in P]
    nrm = frames.loop_normal(P)
    out = []
    for i in range(len(P)):
        a, b, c = P[i - 1], P[i], P[(i + 1) % len(P)]
        n1 = unit(np.cross(unit(b - a), nrm))
        n2 = unit(np.cross(unit(c - b), nrm))
        centre = np.mean(P, 0)
        if np.dot(n1, b - centre) < 0:
            n1, n2 = -n1, -n2
        out.append(b + d * (n1 + n2) / (1 + np.dot(n1, n2)))
    return out


def build_bezels(M, openings):
    """Continuous window frames (cockpitframes sweeps; the visor gets machined collars on its corners)."""
    for i, o in enumerate(openings):
        w, d = (0.04, 0.05) if i == 0 else (0.03, 0.04)
        loop = offset_loop([b2l(c) for c in opening_corners(o)], w / 2 + 0.001)   # inner edge flush with the opening
        frames.sweep(M.face, M.sweep_charts(), loop, w, d, closed=True, fillet=0, tile=0.7, frame="frame", body="frame")
        if i == 0:
            n = frames.loop_normal(loop)
            for k in range(4):
                frames.collar(M.face, M.sweep_charts(), loop[k], frames.node_axis(loop, k), w, d, n, frame="trim", body="trim")


# ---------------------------------------------------------------- the real hull through the windows (eye-local)
def clip_poly(poly, normal, off):
    """Keep the part of a convex polygon with normal.p >= off."""
    out = []
    for a, b in zip(poly, poly[1:] + poly[:1]):
        da, db = np.dot(normal, a) - off, np.dot(normal, b) - off
        if da >= 0:
            out.append(a)
        if (da >= 0) != (db >= 0):
            out.append(a + (b - a) * (da / (da - db)))
    return out


def hull_cues(source, openings):
    """Hull triangles the eye can hit through the windows, less the cab itself, with the hull's own normals and UVs."""
    sub, = shared.read_mesh(source).submesh_list
    get = lambda sem: shared.values(sub.vertex_data, sem).astype(float)
    P, N, U = get(shared.om.VES.POSITION) - EYE_GAME, get(shared.om.VES.NORMAL), get(shared.om.VES.TEXTURE_COORDINATES)
    F = sub.index_array.reshape(-1, 3)
    bone = np.zeros(len(P), int)
    for a in sub.bone_assignments():
        if a.weight > .5:
            bone[a.vertex_index] = a.bone_index
    V = np.c_[P, N, U]
    # the cab footprint in eye space; the deck under it is dropped, everything standing on it is the cab
    lo, hi = np.array([-0.705, 1.549 - EYE_B[2], -(1.205 - EYE_B[1])]), np.array([0.705, 9, 0.205 + EYE_B[1]])
    X0, Z0, Z1, DECK_Y = 0.68, 0.19 + EYE_B[1], -(1.19 - EYE_B[1]), 1.5501 - EYE_B[2]
    axis = lambda k, s: np.eye(8)[k] * s
    pieces = []
    for f in F:
        t = V[f]
        if bone[f].any() or ((t[:, :3] >= lo) & (t[:, :3] <= hi)).all():
            continue
        polys = [list(t)]
        if t[:, 1].max() <= DECK_Y:
            mid = clip_poly(clip_poly(list(t), axis(0, 1), -X0), axis(0, -1), -X0)
            polys = [clip_poly(list(t), axis(0, 1), X0), clip_poly(list(t), axis(0, -1), X0), clip_poly(mid, axis(2, 1), Z0) if mid else [], clip_poly(mid, axis(2, -1), -Z1) if mid else []]
        for q in polys:
            for j in range(1, len(q) - 1):
                tri = np.array([q[0], q[j], q[j + 1]])
                if np.linalg.norm(np.cross(tri[1, :3] - tri[0, :3], tri[2, :3] - tri[0, :3])) > 4e-6:
                    pieces.append(tri)
    pieces = np.array(pieces)
    rays = []
    for o in openings:
        c = [b2l(x) for x in opening_corners(o)]
        a, b = (g.reshape(-1, 1) for g in np.meshgrid(np.linspace(0, 1, 280), np.linspace(0, 1, 120)))
        rays.append((c[0] * (1 - a) + c[1] * a) * (1 - b) + (c[3] * (1 - a) + c[2] * a) * b)
    rays = np.concatenate(rays)
    rays /= np.linalg.norm(rays, axis=1)[:, None]
    _, k = cg.cast(np.zeros(3), rays, pieces[:, 0, :3], pieces[:, 1, :3], pieces[:, 2, :3], front_only=False)
    keep = pieces[np.unique(k[k >= 0])].reshape(-1, 8)
    keep[:, 3:6] /= np.linalg.norm(keep[:, 3:6], axis=1)[:, None]
    keep[:, :3] += EYE_GAME
    rows, ix = np.unique(keep.astype("<f4"), axis=0, return_inverse=True)
    return rows, ix.reshape(-1).astype("<u2")


# ---------------------------------------------------------------- export
def write_skeleton(path):
    sk = osk.Skeleton()
    root = sk.create_bone(ROOTB, 0)
    pov = sk.create_bone(POVB, 1, pos=sp.Vector3(*[float(x) for x in EYE_GAME]))
    sk.parent_bone(pov, root)
    sk.create_bone(SHELL, 2)
    out = io.BytesIO()
    shared.oss.SkeletonSerializer(out).write(sk)
    path.write_bytes(out.getvalue())


def sha(b):
    return hashlib.sha256(b).hexdigest()


MATERIAL_TEXT = """import * from "CR_BZBase.material"

material CRV/CVMRUDeck : CR_BZBaseCockpit
{
    set_texture_alias DiffuseMap cvmru_D.dds
    set_texture_alias NormalMap cvmru_N.dds
    set_texture_alias SpecularMap cvmru_S.dds
    set_texture_alias EmissiveMap cvmru_E.dds
}
"""


def checks(parts, liner, openings):
    """Finite geometry, nondegenerate triangles, closed liner (boundary = the opening loops only), clear aim corridor."""
    report = {}
    for name, (d, ix) in parts.items():
        assert np.isfinite(d).all(), name + " non-finite"
        tri = d[:, :3][ix.reshape(-1, 3)]
        area = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1) / 2
        assert (area > 1e-9).all(), name + " has degenerate triangles"
        report[name] = dict(vertices=len(d), triangles=len(ix) // 3, minArea=float(area.min()))
    tri = liner
    edges = Counter()
    for t in tri:
        key = [tuple(np.round(p, 5)) for p in t]
        for i in range(3):
            edges[tuple(sorted((key[i], key[(i + 1) % 3])))] += 1
    assert max(edges.values()) == 2, "liner has a non-manifold edge"
    boundary = [e for e, n in edges.items() if n == 1]
    adj = {}
    for p, q in boundary:
        adj.setdefault(p, set()).add(q)
        adj.setdefault(q, set()).add(p)
    assert all(len(v) == 2 for v in adj.values()), "liner opening loops are not simple"
    seen, loops = set(), 0
    for s0 in adj:
        if s0 in seen:
            continue
        loops += 1
        todo = [s0]
        while todo:
            q = todo.pop()
            if q not in seen:
                seen.add(q)
                todo.extend(adj[q] - seen)
    assert loops == len(openings), "liner boundary loops %d != openings %d" % (loops, len(openings))
    report["linerTriangles"] = len(tri)
    report["linerOpeningLoops"] = loops
    # aim corridor: yaw +-4 deg, pitch -2..+8 deg must reach 15 m without touching any cockpit or deck surface
    allt = np.concatenate([parts[k][0][:, :3][parts[k][1].reshape(-1, 3)] for k in parts])
    yaw, pit = np.meshgrid(np.radians(np.linspace(-4, 4, 17)), np.radians(np.linspace(-2, 8, 21)))
    dirs = np.stack([np.sin(yaw) * np.cos(pit), np.sin(pit), np.cos(yaw) * np.cos(pit)], -1)
    t, _ = cg.cast(np.zeros(3), dirs.reshape(-1, 3), allt[:, 0], allt[:, 1], allt[:, 2], front_only=False)
    report["aimCorridorBlockedRays"] = int(np.isfinite(t).sum())
    if np.isfinite(t).any():
        bad = np.isfinite(t)
        raise AssertionError("aim corridor blocked: %d rays, pitch %s..%s deg, yaw %s..%s deg, nearest %.3f m" % (
            bad.sum(), np.degrees(pit.ravel()[bad]).min(), np.degrees(pit.ravel()[bad]).max(),
            np.degrees(yaw.ravel()[bad]).min(), np.degrees(yaw.ravel()[bad]).max(), t[bad].min()))
    # forward view coverage, one-sided
    return report


def build():
    openings = make_openings()
    M = kithardware.KitHardware("cvmru", CAB, EYE_GAME, np.eye(3), combatcockpits.CRA_CHARTS)
    M.size = .8
    build_liner(M, openings)
    liner = np.array(M.rows)[:, :3][np.array(M.ix).reshape(-1, 3)] - EYE_GAME
    meta = build_cabin_fittings(M)
    build_bezels(M, openings)
    source = ROOT / "Assets" / "Models" / "cvmru.mesh"
    parts = {CAB: M.part(), DECK: hull_cues(source, openings)}
    skel_path = ROOT / "Assets" / "Models" / SKEL
    write_skeleton(skel_path)
    skeleton, world, eye, shell = shared.rig(skel_path, SHELL)
    origin, R = world[eye.handle]
    assert np.allclose(origin, EYE_GAME, atol=1e-6) and np.allclose(R, np.eye(3), atol=1e-6)
    local = {k: (np.column_stack([v[0][:, :3] - EYE_GAME, v[0][:, 3:]]), v[1]) for k, v in parts.items()}
    report = checks(local, liner, openings)
    raw, glass = shared.mesh_bytes(parts, skeleton, world, eye, shell, skeleton_name=SKEL, glass_parts={CAB: parts[CAB]})
    (ROOT / "Assets" / "Models" / "cvmru_cockpit.mesh").write_bytes(raw)
    (ROOT / "Materials" / "CR_cvmru_cockpit.material").write_text(MATERIAL_TEXT, newline="\n")
    receipt = dict(
        schema=2, hull="Assets/Models/cvmru.mesh", hullSha256=sha(source.read_bytes()),
        eye=dict(blenderHullFrame=EYE_B.tolist(), skeletonSpace=EYE_GAME.tolist(), povBone=POVB, shellBone=SHELL, basis="identity (+Z forward, +X screen-left, +Y up)"),
        materials=[CAB, DECK], atlas="Modelled cockpit kit cvckit; the hull keeps its own atlas", fitted=M.dressed,
        checks=report, fittings=meta, glass=glass, meshSha256=sha(raw))
    ref = ROOT / "References" / "CVMruCockpit"
    ref.mkdir(parents=True, exist_ok=True)
    (ref / "build.json").write_text(json.dumps(receipt, indent=2, default=float) + "\n", newline="\n")
    print("cvmru", {k: v["triangles"] for k, v in report.items() if isinstance(v, dict) and "triangles" in v}, "glass", glass["triangles"], M.dressed)


if __name__ == "__main__":
    build()
