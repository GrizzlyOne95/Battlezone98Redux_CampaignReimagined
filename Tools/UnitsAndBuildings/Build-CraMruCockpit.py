"""Offline cockpit prototype for the CRA mobile repair/rearm unit (cvmru).

    blender -b --python Tools/UnitsAndBuildings/Build-CraMruCockpit.py -- [out_dir] [hull.blend] [--install] [--no-render]

Needs BZ_TOOLKIT_DIR / BZ_TOOLBOX_DIR (see Tools/bzmodellibs.py), found as siblings when unset.
The mesh, skeleton, material entry and a receipt go to <out_dir>/export, review renders to <out_dir>.
--install also writes the shipped set (Assets/Models/cvmru_cockpit.mesh/.skeleton,
Materials/CR_cvmru_cockpit.material, References/CVMruCockpit/build.json), so a re-run reproduces it.
Nothing is deployed to a game folder.

The hull comes from the latest blockout .blend (Build-CraMruBlockout.py output, read only; the pods
version if it exists, else the fold version). The blockout has no VDF yet, so this script DEFINES the
eye (EYE_B, Blender hull frame, front = -Y) inside the cab behind the recessed visor band and writes a
placeholder skeleton whose POV bone sits there.

Reused from the CRA cockpits: the CRV/CVBomberCockpit atlas (crvchcp_*.dds, shared by cvtnk, cvhraz,
cvltnk, cvrckt), its charts (dark trim liner, red frame plate, yellow armor hazard strip, instrument
art), and cockpitframes.py sweeps for the window bezels. No new atlas: the cvmru materials are new
names over the same textures.

Cockpit coordinates (eye local): +X screen-left, +Y up, +Z forward, eye at the origin, identity
basis. Game/skeleton space = (bx, bz, -by) of the Blender hull frame (the toolkit importer's map, checked
against cvscav/cvmine/cvhaul asymmetric vertices).
"""
import hashlib
import io
import json
import math
import os
import sys
from collections import Counter
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

ROOT = Path(os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")))
sys.path.insert(0, str(ROOT / "Tools"))
sys.path.insert(0, str(ROOT / "Tools" / "CockpitsAndRigs"))
for _env, _name in (("BZ_TOOLKIT_DIR", "BZ98RBlenderToolKit"), ("BZ_TOOLBOX_DIR", "Battlezone98_Modding_Toolbox")):
    _p = ROOT.parent / _name
    if _env not in os.environ and _p.is_dir():
        os.environ[_env] = str(_p)

import cockpitframes as frames  # noqa: E402
import cockpitglass as cg  # noqa: E402
import cvhrazcockpit as cra  # noqa: E402  (the CRA atlas charts)
import reddevilcockpit as shared  # noqa: E402
from bzmodellibs import ogreskeleton as osk  # noqa: E402
import bzrmodelporter.spacial as sp  # noqa: E402

_a = [x for x in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []) if not x.startswith("--")]
INSTALL = "--install" in sys.argv
BUILD = Path(os.environ.get("CVMRU_BUILD_DIR") or ROOT / ".build" / "cvmru")
OUT = Path(_a[0]) if _a else BUILD / "cockpit"
HULL_BLEND = Path(_a[1]) if len(_a) > 1 else BUILD / "blockout" / "cvmru_blockout.blend"
EXPORT = OUT / "export"

# ---------------------------------------------------------------- design constants (Blender hull frame, metres)
EYE_B = np.array([0.0, 0.50, 1.88])        # the defined eye: inside the cab, behind the visor band
FOV_V = 64.0                               # vertical FOV of the game's first-person camera, 16:9
WALL = 0.05                                # liner inset from the cab's outer planes
CHF = 0.04                                 # liner corner chamfer
Z_FLOOR, Z_BASE, Z_TOP = 1.33, 1.50, 2.25  # floor sunk into the deck, cab base, ceiling
CAB, DECK = "CRV/CVMRUCockpit", "CRV/CVMRUDeck"   # unique cvmru material names (CRA cockpit atlas)
SKEL = "cvmru_cockpit.skeleton"
ROOTB, POVB, SHELL = "CVM11BDA", "CVM11POV", "CVM21BDA"   # VDF part names (Assets/Models/cvmru.vdf); 21BDA = cockpit shell
CHN = {k: tuple(float(x) for x in v) for k, v in cra.CHARTS.items()}
ATLAS = 1024
EYE_GAME = np.array([EYE_B[0], EYE_B[2], -EYE_B[1]])


def b2l(p):
    """Blender hull frame -> eye-local (+X left, +Y up, +Z forward)."""
    p = np.asarray(p, float)
    return np.stack([p[..., 0] - EYE_B[0], p[..., 2] - EYE_B[2], -(p[..., 1] - EYE_B[1])], -1)


def unit(v):
    v = np.asarray(v, float)
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


# ---------------------------------------------------------------- face accumulator
class Mesher:
    def __init__(self):
        self.rows, self.idx = [], []

    def plate_uvs(self, p, n, chart, tile, centre=None, edge=None):
        """Planar projection in the face's own frame, folded to stay inside the chart rectangle."""
        x0, y0, x1, y1 = CHN[chart]
        w, h = x1 - x0, y1 - y0
        c = p.mean(0) if centre is None else centre
        e = (p[1] - p[0]) if edge is None else edge
        e = e - n * np.dot(n, e)
        u = unit(e)
        v = np.cross(n, u)
        tv = tile * h / w
        out = []
        for q in p:
            s = 0.04 + 0.92 * frames._mirror(np.dot(q - c, u) / tile + .5)
            t = 0.04 + 0.92 * frames._mirror(np.dot(q - c, v) / tv + .5)
            out.append((x0 + w * s, y1 - h * t))
        return out

    def face(self, points, chart="trim", hint=None, uvs=None, tile=1.0, frame=None):
        p = np.array(points, float)
        normal = unit(np.cross(p[1] - p[0], p[2] - p[0]))
        hint = -p.mean(0) if hint is None else np.asarray(hint, float)
        if np.dot(normal, hint) < 0:
            p = p[::-1]
            normal = -normal
            uvs = None if uvs is None else list(reversed(uvs))
        if uvs is None:
            uvs = self.plate_uvs(p, normal, chart, tile, *(frame or (None, None)))
        start = len(self.rows)
        for v, uv in zip(p, uvs):
            self.rows.append([*v, *normal, *uv])
        for i in range(1, len(p) - 1):
            self.idx.extend([start, start + i, start + i + 1])

    def fan(self, ring, chart="trim", tile=1.0):
        """Closed convex ring with collinear points: fan from the centroid (no degenerate triangles)."""
        c = np.mean(ring, 0)
        for a, b in zip(ring, ring[1:] + ring[:1]):
            self.face([c, a, b], chart, tile=tile)

    def arrays(self):
        return np.array(self.rows, dtype="<f4"), np.array(self.idx, dtype="<u2")


# ---------------------------------------------------------------- hull import
def read_hull(path):
    bpy.ops.wm.open_mainfile(filepath=str(path))
    bpy.context.scene.frame_set(0)
    hull = bpy.data.objects["cvmru"]
    me = hull.data
    me.calc_loop_triangles()
    d = dict(
        V=np.array([v.co[:] for v in me.vertices], float),
        T=np.array([lt.vertices[:] for lt in me.loop_triangles], int),
        P=np.array([lt.polygon_index for lt in me.loop_triangles], int),
        PN=np.array([p.normal[:] for p in me.polygons], float),
        PC=np.array([p.center[:] for p in me.polygons], float),
        polys=[list(p.vertices) for p in me.polygons],
        extra=[],
    )
    d["PE"] = np.array([d["V"][pl[1]] - d["V"][pl[0]] for pl in d["polys"]], float)
    inv = hull.matrix_world.inverted()
    for n in ("arm_l", "arm_r", "foot_l", "foot_r", "mast"):
        o = bpy.data.objects.get(n)
        if o is not None:
            m = inv @ o.matrix_world
            d["extra"].append(([tuple(m @ v.co) for v in o.data.vertices], [list(p.vertices) for p in o.data.polygons]))
    return d


# ---------------------------------------------------------------- cab liner geometry (Blender frame)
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


def build_liner(M, openings):
    """Closed octagonal tub; a conforming grid so the only unmatched edges are the opening loops."""
    zs = sorted({Z_FLOOR, Z_BASE, Z_TOP} | {o[3] for o in openings} | {o[4] for o in openings})
    bps = {e: sorted({o[1] for o in openings if o[0] == e} | {o[2] for o in openings if o[0] == e}) for e in (0, 2, 4, 6)}
    for za, zb in zip(zs, zs[1:]):
        ra, rb = ring_pts(za), ring_pts(zb)
        for k in (1, 3, 5, 7):
            M.face(b2l([ra[k], ra[(k + 1) % 8], rb[(k + 1) % 8], rb[k]]), "trim", tile=0.9)
        for e in (0, 2, 4, 6):
            toks = [0.0] + bps[e] + [1.0]
            for a, b in zip(toks, toks[1:]):
                if any(o[0] == e and a >= o[1] - 1e-9 and b <= o[2] + 1e-9 and za >= o[3] - 1e-9 and zb <= o[4] + 1e-9
                       for o in openings):
                    continue
                M.face(b2l([wp(e, a, za), wp(e, b, za), wp(e, b, zb), wp(e, a, zb)]), "trim", tile=0.9)
    for z, chart in ((Z_FLOOR, "trim"), (Z_TOP, "frame")):
        ring = []
        pts = ring_pts(z)
        for k, p in enumerate(pts):
            ring.append(p)
            if k in (0, 2, 4, 6):
                lams = bps[k]
                for lam in (lams if k in (0, 2) else lams[::-1]):
                    ring.append(wp(k, lam, z))
        M.fan(list(b2l(ring)), chart, tile=1.2)


def opening_corners(o):
    e, l0, l1, z0, z1 = o
    return [wp(e, l0, z0), wp(e, l1, z0), wp(e, l1, z1), wp(e, l0, z1)]


# ---------------------------------------------------------------- instruments and fittings (eye-local)
def cassette(M, centre, p_up, n, w, crop, lift=0.012, margin=0.011, plate=None, h=None):
    """Raised instrument block: art on top with its crop aspect kept, dark chamfered sides on the dash."""
    c, p, n = np.asarray(centre, float), unit(p_up), unit(n)
    r = np.cross(p, n)
    if crop is not None:
        x0, y0, x1, y1 = crop
        h = w * (y1 - y0) / (x1 - x0)

    def at(s, t, dn):
        return c + r * s + p * t + n * dn
    top = [at(-w / 2, h / 2, lift), at(w / 2, h / 2, lift), at(w / 2, -h / 2, lift), at(-w / 2, -h / 2, lift)]
    if crop is not None:
        M.face(top, "console", n, [(x0 / ATLAS, y0 / ATLAS), (x1 / ATLAS, y0 / ATLAS), (x1 / ATLAS, y1 / ATLAS), (x0 / ATLAS, y1 / ATLAS)])
    else:
        M.face(top, plate, n, tile=0.5)
    m = margin
    base = [at(-w / 2 - m, h / 2 + m, 0), at(w / 2 + m, h / 2 + m, 0), at(w / 2 + m, -h / 2 - m, 0), at(-w / 2 - m, -h / 2 - m, 0)]
    for i in range(4):
        j = (i + 1) % 4
        q = [base[i], base[j], top[j], top[i]]
        M.face(q, "trim", np.mean(q, 0) - (c + n * lift / 2), tile=0.3)
    return h


def box_closed(M, lo, hi, chart, tile=0.8):
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    c = (np.array(lo, float) + np.array(hi, float)) / 2
    for q in ([(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0)], [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)],
              [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)], [(x0, y1, z0), (x1, y1, z0), (x1, y1, z1), (x0, y1, z1)],
              [(x0, y0, z0), (x0, y1, z0), (x0, y1, z1), (x0, y0, z1)], [(x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)]):
        M.face(q, chart, np.mean(q, 0) - c, tile=tile)


# Instrument crops in the 1024 px CRA atlas (crvchcp_d): reused art, aspect preserved by cassette().
CROP_SCOPE = (36, 50, 596, 305)       # terrain scope + clock + bars: mast / sensor readout
CROP_DEPLOY = (536, 392, 1006, 628)   # green lamp row, symbol display, rocker switches: deploy status
CROP_PODS = (776, 56, 996, 192)       # eight amber lamps: pod-ammo / repair-pod counter bank
CROP_GAUGES = (20, 366, 500, 660)     # three dials: hover / power cluster
CROP_BAR_L = (52, 528, 134, 642)      # green level bars: repair pods
CROP_BAR_R = (386, 528, 462, 642)     # green level bars: ammo pods


def build_cabin_fittings(M):
    """Dash, instrument banks, seat. Local coords (x left, y up, z forward)."""
    f_of = lambda u: EYE_B[1] - yf(EYE_B[2] + u)          # inner front wall, forward distance at height u
    u_t, u_b, u_fl = -0.15, -0.40, Z_FLOOR - EYE_B[2]
    T, B = np.array([0, u_t, f_of(u_t)]), np.array([0, u_b, 0.20])
    f_w = f_of(Z_BASE - EYE_B[2])                           # vertical wall below the cab base
    u_k = Z_BASE - EYE_B[2]
    xd = 0.45
    s = unit(B - T)
    n = unit(np.array([0, -s[2], s[1]]))                    # up and back, toward the eye
    if n[1] < 0:
        n = -n
    p = -s
    L = np.linalg.norm(B - T)
    pt = lambda x, yy, zz: np.array([x, yy, zz])
    # closed dash wedge: panel plane, back face, two cheeks (the front and bottom lie on the liner)
    M.face([pt(xd, T[1], T[2]), pt(-xd, T[1], T[2]), pt(-xd, B[1], B[2]), pt(xd, B[1], B[2])], "frame", n, tile=1.2)
    M.face([pt(xd, u_b, B[2]), pt(-xd, u_b, B[2]), pt(-xd, u_fl, B[2]), pt(xd, u_fl, B[2])], "trim", pt(0, 0, -1), tile=0.9)
    for sx in (1, -1):
        cheek = [pt(sx * xd, T[1], T[2]), pt(sx * xd, B[1], B[2]), pt(sx * xd, u_fl, B[2]), pt(sx * xd, u_fl, f_w), pt(sx * xd, u_k, f_w)]
        M.face(cheek, "trim", pt(sx, 0, 0), tile=0.9)
    mid = (T + B) / 2

    def spot(s_c, t_c):
        return T - p * t_c + np.cross(p, n) * s_c
    # row A: deploy status (screen-left), mast/sensor readout, pod counter bank (screen-right)
    ha = cassette(M, spot(-0.285, 0.03 + 0.0628), p, n, 0.25, CROP_DEPLOY)
    cassette(M, spot(0.0, 0.03 + 0.0613), p, n, 0.27, CROP_SCOPE)
    cassette(M, spot(0.28, 0.03 + 0.068), p, n, 0.22, CROP_PODS)
    # row B: repair-pod bars, gauge cluster, ammo-pod bars
    t_b = 0.19
    hb = cassette(M, spot(0.0, t_b + 0.0827), p, n, 0.27, CROP_GAUGES)
    cassette(M, spot(-0.22, t_b + 0.0625), p, n, 0.09, CROP_BAR_L)
    cassette(M, spot(0.22, t_b + 0.0637), p, n, 0.085, CROP_BAR_R)
    # yellow hazard lip along the dash's near edge
    cassette(M, spot(0.0, 0.405), p, n, 0.84, None, lift=0.008, margin=0.008, plate="armor", h=0.028)
    # seat: cushion and back (closed boxes, red plate)
    box_closed(M, (-0.24, u_fl, -0.34), (0.24, -0.31, 0.10), "frame")
    box_closed(M, (-0.24, u_fl, -0.40), (0.24, 0.02, -0.34), "frame")
    return dict(dashTop=T.tolist(), dashBottom=B.tolist(), dashLength=float(L), rowAheight=float(ha), rowBheight=float(hb))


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
        big = i == 0
        w, d = (0.04, 0.05) if big else (0.03, 0.04)
        loop = offset_loop([b2l(c) for c in opening_corners(o)], w / 2 + 0.001)   # inner edge flush with the opening
        frames.sweep(M.face, CHN, loop, w, d, closed=True, fillet=0, tile=0.7)
        if big:
            n = frames.loop_normal(loop)
            for k in range(4):
                frames.collar(M.face, CHN, loop[k], frames.node_axis(loop, k), w, d, n)


# ---------------------------------------------------------------- exterior cues from the real hull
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


def select_cues(hull, openings):
    V, T, P = hull["V"], hull["T"], hull["P"]
    tri = V[T]
    lo_b, hi_b = np.array([-0.705, -0.205, 1.549]), np.array([0.705, 1.205, 9])
    inside = ((tri >= lo_b) & (tri <= hi_b)).all(2).all(1)          # whole triangle inside the cab footprint: the cab itself
    X0, Y0, Y1 = 0.68, -0.19, 1.19
    pieces = []                                                    # (3x3 points, polygon id)
    for k in np.nonzero(~inside)[0]:
        t = [tri[k][0], tri[k][1], tri[k][2]]
        if tri[k][:, 2].max() <= 1.5501:                           # deck plane: keep only what lies outside the cab footprint
            regions = [clip_poly(t, np.array([1., 0, 0]), X0), clip_poly(t, np.array([-1., 0, 0]), X0)]
            mid = clip_poly(clip_poly(clip_poly(t, np.array([1., 0, 0]), -X0), np.array([-1., 0, 0]), -X0), np.array([0, -1., 0]), -Y0)
            top = clip_poly(clip_poly(clip_poly(t, np.array([1., 0, 0]), -X0), np.array([-1., 0, 0]), -X0), np.array([0, 1., 0]), Y1)
            regions += [mid, top]
        else:
            regions = [t]
        for poly in regions:
            for j in range(1, len(poly) - 1):
                a, b, c = poly[0], poly[j], poly[j + 1]
                if np.linalg.norm(np.cross(b - a, c - a)) > 4e-6:
                    pieces.append((np.array([a, b, c]), P[k]))
    pts = np.array([p for p, _ in pieces])
    pid = np.array([q for _, q in pieces])
    # visibility from the eye through the real openings (fine ray grid), then whole polygons that were hit
    loc = b2l(pts)
    rays = []
    for o in openings:
        c = [b2l(x) for x in opening_corners(o)]
        nu, nv = 140, 60
        for a in np.linspace(0, 1, nu):
            for b in np.linspace(0, 1, nv):
                q = (c[0] * (1 - a) + c[1] * a) * (1 - b) + (c[3] * (1 - a) + c[2] * a) * b
                rays.append(unit(q))
    rays = np.array(rays)
    t, k = cg.cast(np.zeros(3), rays, loc[:, 0], loc[:, 1], loc[:, 2], front_only=False)
    hit = np.unique(k[k >= 0])
    keep_polys = set(pid[hit])
    sel = [i for i in range(len(pts)) if pid[i] in keep_polys]
    return pts[sel], pid[sel], len(pieces), len(hit)


def add_cues(M, hull, pts, pid):
    for tri, q in zip(pts, pid):
        n_b = hull["PN"][q]
        n_l = np.array([n_b[0], n_b[2], -n_b[1]])
        centre = b2l(hull["PC"][q])
        pe = hull["PE"][q]
        edge = np.array([pe[0], pe[2], -pe[1]])
        M.face(b2l(tri), "frame", n_l, tile=2.0, frame=(centre, edge))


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

material {cab} : CR_BZBaseCockpit
{{
    set_texture_alias DiffuseMap crvchcp_d.dds
    set_texture_alias NormalMap crvchcp_N.dds
    set_texture_alias SpecularMap crvcca_patch_s.dds
    set_texture_alias EmissiveMap crvchcp_e.dds
    set_texture_alias ACTMap CRV_CVBomberCockpit_ACT.dds
}}

material {deck} : CR_BZBaseCockpit
{{
    set_texture_alias DiffuseMap crvchcp_d.dds
    set_texture_alias NormalMap crvchcp_N.dds
    set_texture_alias SpecularMap crvcca_patch_s.dds
    set_texture_alias EmissiveMap crvchcp_e.dds
    set_texture_alias ACTMap CRV_CVBomberCockpit_ACT.dds
}}
"""


def checks(parts, shell_range, openings):
    """Finite geometry, nondegenerate triangles, closed liner (boundary = the opening loops only), clear aim corridor."""
    report = {}
    for name, (d, ix) in parts.items():
        assert np.isfinite(d).all(), name + " non-finite"
        tri = d[:, :3][ix.reshape(-1, 3)]
        area = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1) / 2
        assert (area > 1e-9).all(), name + " has degenerate triangles"
        report[name] = dict(vertices=len(d), triangles=len(ix) // 3, minArea=float(area.min()))
    d, ix = parts[CAB]
    a, b = shell_range
    tri = d[:, :3][ix.reshape(-1, 3)][a:b]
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
    hull = read_hull(HULL_BLEND)
    openings = make_openings()
    cabin, deck = Mesher(), Mesher()
    build_liner(cabin, openings)
    shell_range = (0, len(cabin.idx) // 3)
    meta = build_cabin_fittings(cabin)
    build_bezels(cabin, openings)
    pts, pid, n_pieces, n_hit = select_cues(hull, openings)
    add_cues(deck, hull, pts, pid)
    parts = {CAB: cabin.arrays(), DECK: deck.arrays()}
    # world = origin + local (identity basis); the placeholder skeleton carries the same origin
    for name in parts:
        d, ix = parts[name]
        d = d.copy()
        d[:, :3] += EYE_GAME.astype("<f4")
        parts[name] = (d, ix)
    EXPORT.mkdir(parents=True, exist_ok=True)
    skel_path = EXPORT / SKEL
    write_skeleton(skel_path)
    skeleton, world, eye, shell = shared.rig(skel_path, SHELL)
    origin, R = world[eye.handle]
    assert np.allclose(origin, EYE_GAME, atol=1e-6) and np.allclose(R, np.eye(3), atol=1e-6)
    # checks run in eye-local space
    local = {k: (np.column_stack([v[0][:, :3] - EYE_GAME, v[0][:, 3:]]), v[1]) for k, v in parts.items()}
    report = checks(local, shell_range, openings)
    raw, glass = shared.mesh_bytes(parts, skeleton, world, eye, shell, skeleton_name=SKEL, glass_parts={CAB: parts[CAB]})
    (EXPORT / "cvmru_cockpit.mesh").write_bytes(raw)
    (EXPORT / "CR_cvmru_cockpit.material").write_text(MATERIAL_TEXT.format(cab=CAB, deck=DECK), newline="\n")
    receipt = dict(
        schema=1, hullBlend=(HULL_BLEND.resolve().relative_to(BUILD.resolve()).as_posix()
                             if HULL_BLEND.resolve().is_relative_to(BUILD.resolve()) else HULL_BLEND.name),
        hullBlendSha256=sha(HULL_BLEND.read_bytes()), hullTriangles=len(hull["T"]),
        eye=dict(blenderHullFrame=EYE_B.tolist(), skeletonSpace=EYE_GAME.tolist(), povBone=POVB, shellBone=SHELL,
                 basis="identity (+Z forward, +X screen-left, +Y up)", fovVertical=FOV_V, aspect="16:9"),
        materials=[CAB, DECK], atlas="crvchcp_d/N/e + crvcca_patch_s + CRV_CVBomberCockpit_ACT (existing CRA cockpit atlas)",
        crops=dict(scope=CROP_SCOPE, deploy=CROP_DEPLOY, pods=CROP_PODS, gauges=CROP_GAUGES, barL=CROP_BAR_L, barR=CROP_BAR_R),
        cues=dict(clippedPieces=n_pieces, rayHitTriangles=n_hit, triangles=len(pid)),
        checks=report, fittings=meta, glass=glass, meshSha256=sha(raw))
    (EXPORT / "cvmru_cockpit_build.json").write_text(json.dumps(receipt, indent=2, default=float) + "\n", newline="\n")
    if INSTALL:
        models = ROOT / "Assets" / "Models"
        (models / "cvmru_cockpit.mesh").write_bytes(raw)
        (models / "cvmru_cockpit.skeleton").write_bytes(skel_path.read_bytes())
        (ROOT / "Materials" / "CR_cvmru_cockpit.material").write_text(MATERIAL_TEXT.format(cab=CAB, deck=DECK), newline="\n")
        ref = ROOT / "References" / "CVMruCockpit"
        ref.mkdir(parents=True, exist_ok=True)
        (ref / "build.json").write_text(json.dumps(receipt, indent=2, default=float) + "\n", newline="\n")
    print("TRIS", {k: v["triangles"] for k, v in report.items() if isinstance(v, dict) and "triangles" in v}, "glass", glass["triangles"])
    return hull, openings, receipt


# ---------------------------------------------------------------- renders from the reloaded mesh
def reload_mesh():
    mesh = shared.read_mesh(EXPORT / "cvmru_cockpit.mesh")
    subs = []
    for s in mesh.submesh_list:
        vd = s.vertex_data
        pos = shared.values(vd, shared.om.VES.POSITION)
        uv = shared.values(vd, shared.om.VES.TEXTURE_COORDINATES)
        subs.append((s.material_name, pos, uv, s.index_array.reshape(-1, 3)))
    return subs


def game_to_blender(p):
    p = np.asarray(p, float)
    return np.stack([p[:, 0], -p[:, 2], p[:, 1]], 1)


def make_tex_material(name, emission_strength=1.0, ghost=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    if ghost is not None:
        bsdf = nt.nodes.new("ShaderNodeBsdfDiffuse")
        bsdf.inputs["Color"].default_value = (0.6, 0.6, 0.62, 1)
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        mix.inputs[0].default_value = 1.0 - ghost
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(bsdf.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs[0])
        return m
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(str(ROOT / "Assets/Textures/crvchcp_d.dds"))
    tex.image.alpha_mode = "NONE"
    em = nt.nodes.new("ShaderNodeTexImage")
    em.image = bpy.data.images.load(str(ROOT / "Assets/Textures/crvchcp_e.dds"))
    em.image.colorspace_settings.name = "sRGB"
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.65
    bsdf.inputs["Metallic"].default_value = 0.15
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(em.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = emission_strength
    # one-sided, like the engine: back faces are skipped
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(geo.outputs["Backfacing"], mix.inputs[0])
    nt.links.new(bsdf.outputs[0], mix.inputs[1])
    nt.links.new(tr.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs[0])
    return m


def build_scene(subs, with_hull=None, ghost=0.82, emission=1.0):
    bpy.ops.wm.read_homefile(use_empty=True)
    import addon_utils
    addon_utils.enable("bz98tools", default_set=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 64
    sc.cycles.device = "CPU"
    sc.cycles.use_denoising = True
    sc.cycles.transparent_max_bounces = 16
    sc.view_settings.view_transform = "Standard"
    mat = make_tex_material("cvmru_cockpit_mat", emission)
    for name, pos, uv, tri in subs:
        if name.startswith("CRWX"):
            continue                                              # glass skipped, as in the other eye renders
        me = bpy.data.meshes.new(name)
        verts = game_to_blender(pos)
        faces = [(int(a), int(b), int(c)) for a, b, c in tri]        # the axis map is a pure rotation: winding is kept
        me.from_pydata(verts.tolist(), [], faces)
        uvl = me.uv_layers.new(name="uv")
        for poly in me.polygons:
            for li, vi in zip(poly.loop_indices, poly.vertices):
                u, v = uv[vi][:2]
                uvl.data[li].uv = (u, 1.0 - v)
        me.update()
        me.materials.append(mat)
        ob = bpy.data.objects.new(name, me)
        sc.collection.objects.link(ob)
    if with_hull is not None:
        gm = make_tex_material("ghost", ghost=ghost)
        for verts, polys in [(with_hull["V"].tolist(), with_hull["polys"])] + with_hull["extra"]:
            me = bpy.data.meshes.new("hull")
            me.from_pydata(verts, [], polys)
            me.update()
            me.materials.append(gm)
            sc.collection.objects.link(bpy.data.objects.new("hull", me))
    # ground plane at the hull's ground level (z = 0)
    bpy.ops.mesh.primitive_plane_add(size=300, location=(0, 0, 0))
    g = bpy.context.active_object
    gmat = bpy.data.materials.new("ground")
    gmat.diffuse_color = (0.26, 0.24, 0.20, 1)
    gmat.use_nodes = True
    gmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.26, 0.24, 0.20, 1)
    g.data.materials.append(gmat)
    return sc


def set_world(sc, sky, strength):
    w = bpy.data.worlds.new("w")
    sc.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs[0].default_value = (*sky, 1)
    bg.inputs[1].default_value = strength


def add_light(kind, loc, energy, rot=None, size=0.2):
    ld = bpy.data.lights.new(kind, kind)
    ld.energy = energy
    if kind == "POINT":
        ld.shadow_soft_size = size
    ob = bpy.data.objects.new(kind, ld)
    ob.location = loc
    if rot:
        ob.rotation_euler = rot
    bpy.context.scene.collection.objects.link(ob)
    return ob


def make_cam(sc, loc, direction, fov_v=FOV_V, w=1600, h=900, lens=None):
    cd = bpy.data.cameras.new("cam")
    cd.sensor_fit = "VERTICAL"
    if lens is None:
        cd.angle = math.radians(fov_v)
    else:
        cd.lens = lens
        cd.sensor_fit = "AUTO"
    cd.clip_start, cd.clip_end = 0.02, 500
    cam = bpy.data.objects.new("cam", cd)
    cam.location = loc
    cam.rotation_euler = Vector(direction).normalized().to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(cam)
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = w, h, 100
    return cam


def eye_dir(yaw, pitch):
    y, p = math.radians(yaw), math.radians(pitch)
    return (math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p))      # yaw positive = left (+X when facing -Y)


def render(sc, path):
    sc.render.filepath = str(path)
    sc.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(write_still=True)


def eye_renders(subs):
    shots = [("cvmru_cockpit_forward", 0, 0, False), ("cvmru_cockpit_down", 0, -35, False),
             ("cvmru_cockpit_left", 55, 0, False), ("cvmru_cockpit_right", -55, 0, False),
             ("cvmru_cockpit_lowlight", 0, -12, True)]
    for name, yaw, pitch, dark in shots:
        sc = build_scene(subs, emission=3.0 if dark else 1.0)
        if dark:
            set_world(sc, (0.01, 0.012, 0.02), 1.0)
            add_light("POINT", tuple(EYE_B + np.array([0, 0.0, 0.05])), 0.4)
        else:
            set_world(sc, (0.62, 0.68, 0.76), 1.2)
            add_light("POINT", tuple(EYE_B + np.array([0.0, -0.05, 0.28])), 18.0, size=0.25)
            add_light("SUN", (0, 0, 10), 3.0, rot=(math.radians(50), 0, math.radians(35)))
        make_cam(sc, tuple(EYE_B), eye_dir(yaw, pitch))
        render(sc, OUT / (name + ".png"))
        print("RENDER", name, "yaw", yaw, "pitch", pitch, flush=True)


def guide_renders(subs, hull):
    def marker(sc):
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.06, location=tuple(EYE_B))
        s = bpy.context.active_object
        m = bpy.data.materials.new("red")
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs[0].default_value = (1, 0.1, 0.05, 1)
        em.inputs[1].default_value = 12
        o = nt.nodes.new("ShaderNodeOutputMaterial")
        nt.links.new(em.outputs[0], o.inputs[0])
        s.data.materials.append(m)
        for pitch, rad in ((0, 0.012), (FOV_V / 2, 0.006), (-FOV_V / 2, 0.006)):
            d = Vector(eye_dir(0, pitch))
            bpy.ops.mesh.primitive_cylinder_add(radius=rad, depth=7, vertices=8)
            c = bpy.context.active_object
            c.location = Vector(EYE_B) + d * 3.5
            c.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
            c.data.materials.append(m)
    for name, loc, target, lens in (("cvmru_cockpit_pov_guide_34", (-6.5, -7.5, 4.2), (0, -0.3, 1.5), 40),
                                    ("cvmru_cockpit_pov_guide_side", (11.0, -0.2, 2.1), (0, -0.2, 1.7), 55)):
        sc = build_scene(subs, with_hull=hull, ghost=0.80)
        set_world(sc, (0.62, 0.68, 0.76), 1.0)
        add_light("SUN", (0, 0, 10), 3.5, rot=(math.radians(50), 0, math.radians(35)))
        marker(sc)
        make_cam(sc, loc, Vector(target) - Vector(loc), lens=lens)
        render(sc, OUT / (name + ".png"))
        print("RENDER", name, flush=True)


def main():
    assert HULL_BLEND is not None and HULL_BLEND.is_file(), "no cvmru hull blend found"
    OUT.mkdir(parents=True, exist_ok=True)
    print("HULL", HULL_BLEND, flush=True)
    hull, openings, receipt = build()
    subs = reload_mesh()
    print("RELOADED", [(n, len(t)) for n, p, u, t in subs], flush=True)
    if "--no-render" in sys.argv:
        return
    eye_renders(subs)
    guide_renders(subs, hull)


if __name__ == "__main__":
    main()
