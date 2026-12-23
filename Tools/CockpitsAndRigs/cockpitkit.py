"""The faction cockpit kits (NSDF, CCA, CRA, Black Dog): modelled switches, dials, lamps, screens, boards and plate for faction cabins.

Kit(name) loads References/CockpitKits/<name>.npz (parts in mm with their sheet UVs) and collects finished
triangles; rows() hands them to a cockpit builder as eye-space rows (position, normal, uv). One texture sheet
per faction (Assets/Textures/<name>_{d,N,s,e}.dds, Materials/CR_cockpit_kits.material) serves every cabin.
The parts, sheet and printing are authored outside this repository (BZ_FactionCockpitKits and BZ_BDogCockpitKit, gen_cr.py).

Eye space here: +X is the pilot's LEFT, +Y up, +Z forward, as in the raw Ogre meshes.
"""
import json, math
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
MATERIAL = {'avckit': 'CRV/NSDFCockpitKit', 'svckit': 'CRV/CCACockpitKit', 'cvckit': 'CRV/CRACockpitKit', 'bvckit': 'CRV/BlackDogCockpitKit'}
CRA_KEYS = dict(g='green', r='red', f='fire', l='lock', i='light', u='gun', o='oil', w='wave', c='ring', x='off')
rz = lambda d: (lambda c, s: np.array([[c, -s, 0], [s, c, 0], [0, 0, 1.]]))(math.cos(math.radians(d)), math.sin(math.radians(d)))
rx = lambda d: (lambda c, s: np.array([[1., 0, 0], [0, c, -s], [0, s, c]]))(math.cos(math.radians(d)), math.sin(math.radians(d)))
unit = lambda v: np.asarray(v, float) / np.linalg.norm(v)


def clip(poly, k, c, sign):
    """Sutherland-Hodgman: keep the part of a 2D polygon with sign*(x[k]-c)>=0."""
    out = []
    for i in range(len(poly)):
        a, b = poly[i], poly[(i + 1) % len(poly)]; da, db = sign * (a[k] - c), sign * (b[k] - c)
        if da >= 0: out.append(a)
        if da * db < 0: out.append(a + (b - a) * da / (da - db))
    out = [q for i, q in enumerate(out) if np.linalg.norm(q - out[i - 1]) > 1e-6]
    return np.array(out) if len(out) >= 3 else np.zeros((0, 2))


class Kit:
    def __init__(self, name):
        z = np.load(ROOT / 'References/CockpitKits' / (name + '.npz')); m = json.loads(str(z['meta']))
        self.name, self.material, self.kit, self.meta = name, MATERIAL[name], m['kit'], m
        self.LOW = {k[2:]: (z[k].astype(float), z['n/' + k[2:]].astype(float), z['t/' + k[2:]].astype(float)) for k in z.files if k.startswith('p/')}
        self.PW, self.PH = m['plate']; self.P, self.N, self.T = [], [], []

    def out(self, p, n, t): self.P.append(p); self.N.append(n); self.T.append(t)

    def dial(self, face, v):
        """needle angle, degrees clockwise from 12 o'clock"""
        lo, hi = self.meta['faces'][face]; return self.meta['sweep'] * (2 * (v - lo) / (hi - lo) - 1)

    def board(self, c, n, up=(0, 1, 0), k=1., w=0, h=0, paint='cream', d=10., lift=None):
        """a Board centred at c on a wall whose normal is n. With w x h (mm, before the scale k) it gets its own plate standing d mm proud"""
        n = unit(n); u = np.asarray(up, float); u = unit(u - n * (u @ n)); r = np.cross(u, n)
        lift = (d - .5 if w else .3) if lift is None else lift
        b = Board(self, self.out, np.asarray(c, float) + n * lift * k * .001, r, u, n, k)
        return b.plate(w, h, paint, d=d) if w else b

    def face(self, poly, part='teal', hint=None):
        """one flat polygon with a part of the sheet stretched over its bounding box: rails and edges"""
        q = np.asarray(poly, float); n = unit(sum(np.cross(q[i] - q[0], q[i + 1] - q[0]) for i in range(1, len(q) - 1)))
        if n @ (-q.mean(0) if hint is None else np.asarray(hint, float)) < 0: q, n = q[::-1], -n
        e = q - np.roll(q, 1, 0); u = unit(e[np.argmax((e ** 2).sum(1))]); v = np.cross(n, u); st = np.c_[(q - q[0]) @ u, (q - q[0]) @ v]
        lo, size = st.min(0), np.maximum(np.ptp(st, axis=0), 1e-6); x0, y0, x1, y1 = self.meta['rects'][part]
        self.fan(q, n, np.c_[x0 + (x1 - x0) * (st[:, 0] - lo[0]) / size[0], y1 - (y1 - y0) * (st[:, 1] - lo[1]) / size[1]])

    def fan(self, q, n, t):
        i = np.array([(0, a, a + 1) for a in range(1, len(q) - 1)]); p = q[i]
        keep = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1) > 1e-8
        self.out(p[keep], np.broadcast_to(n, p.shape)[keep], t[i][keep])

    def tiled(self, poly, part='teal', hint=None, u=None, anchor=(.037, .021, .013), k=1.):      # the default keeps seams off the pilot's centre line
        """clip a flat polygon into metric cells of a wall part (armor, teal, floor, seat), so rivet rows and ribs keep their size"""
        p = np.asarray(poly, float); n = unit(sum(np.cross(p[i] - p[0], p[i + 1] - p[0]) for i in range(1, len(p) - 1)))
        if len(p) == 4 and round(float(np.linalg.norm(p[1] - p[3]) - np.linalg.norm(p[0] - p[2])), 4) < 0: p = np.roll(p, -1, 0)      # fold a bent panel along its shorter diagonal, so left and right match
        if len(p) > 3 and abs((p - p[0]) @ n).max() > 1e-5: [self.tiled(p[[0, i, i + 1]], part, n if hint is None and n @ -p.mean(0) >= 0 else -n if hint is None else hint, u, anchor, k) for i in range(1, len(p) - 1)]; return      # a bent polygon would tear away from its neighbours
        if n @ (-p.mean(0) if hint is None else np.asarray(hint, float)) < 0: p, n = p[::-1], -n
        u = np.array([0, 0, 1.]) if u is None else np.asarray(u, float); u = u - n * (u @ n)
        u = unit(u) if np.linalg.norm(u) > .1 else unit(np.array([1., 0, 0]) - n * n[0]); v = np.cross(n, u)
        a = np.asarray(anchor, float); a = a + n * ((p[0] - a) @ n); st = np.c_[(p - a) @ u, (p - a) @ v]; cu, cv = np.array(self.meta['cells'][part]) * k; x0, y0, x1, y1 = self.meta['rects'][part]
        for i in range(math.floor(st[:, 0].min() / cu + 1e-6), math.ceil(st[:, 0].max() / cu - 1e-6)):
            for j in range(math.floor(st[:, 1].min() / cv + 1e-6), math.ceil(st[:, 1].max() / cv - 1e-6)):
                q = st
                for axis, c, sign in ((0, i * cu, 1), (0, (i + 1) * cu, -1), (1, j * cv, 1), (1, (j + 1) * cv, -1)):
                    q = clip(q, axis, c, sign)
                    if not len(q): break
                if len(q): self.fan(a + q[:, :1] * u + q[:, 1:] * v, n, np.c_[x0 + (x1 - x0) * (q[:, 0] / cu - i), y1 - (y1 - y0) * (q[:, 1] / cv - j)])

    def edge(self, poly, n, way, inset, k, slope=.6):
        """the band of the hazard rail (24 k mm high) that runs inside one edge of a flat polygon, the edge that lies furthest along `way`; None where the edge is too short for it"""
        p = np.asarray(poly, float); q = np.roll(p, -1, 0); mid = (p + q) / 2; L = np.linalg.norm(q - p, axis=1); way = unit(np.asarray(way, float) - n * (np.asarray(way, float) @ n)); ok = (abs((q - p) @ way) < slope * L) & (L > .16)
        if not ok.any(): return None
        i = int(np.argmax(np.where(ok, mid @ way, -1e9))); u = unit(q[i] - p[i]); v = np.cross(n, u); v = -v if v @ way > 0 else v; st = np.c_[(p - p[i]) @ u, (p - p[i]) @ v]; h = .024 * k
        if st[:, 1].max() < inset + h + .02: return None
        st = clip(clip(st, 1, inset, 1), 1, inset + h, -1)
        if len(st) < 3 or np.ptp(st[:, 0]) < .12: return None
        lo, hi = st[:, 0].min() + .006, st[:, 0].max() - .006; st = clip(clip(st, 0, lo, 1), 0, hi, -1)
        return p[i] + st[:, :1] * u + st[:, 1:] * v if len(st) >= 3 else None

    def rail(self, band, n, k):
        """the hazard rail on such a band, 2.5 mm proud so it never fights the plate behind it"""
        b = np.asarray(band, float) + unit(n) * .0025; e = np.roll(b, -1, 0) - b; u = unit(e[np.argmax(np.linalg.norm(e, axis=1))]); v = np.cross(unit(n), u); self.tiled(b, 'haz', n, u, b[np.argmin(b @ v)] + unit(n) * 0, k)

    def box(self, a, b, part='teal'):
        """a closed axis-aligned box"""
        a, b = np.minimum(a, b).astype(float), np.maximum(a, b).astype(float)
        for x in range(3):
            y, z = (x + 1) % 3, (x + 2) % 3
            for side in (a, b):
                q = np.array([(a, a), (b, a), (b, b), (a, b)], float); pts = np.zeros((4, 3)); pts[:, x] = side[x]; pts[:, y] = q[:, 0, y]; pts[:, z] = q[:, 1, z]
                hint = np.zeros(3); hint[x] = 1 if side is b else -1; self.tiled(pts, part, hint, anchor=a)

    def rows(self, origin=(0, 0, 0), R=None):
        """welded vertex rows (position, normal, uv) in model space and the index list"""
        p, n, t = (np.concatenate(q).reshape(-1, k) for q, k in ((self.P, 3), (self.N, 3), (self.T, 2))); R = np.eye(3) if R is None else np.asarray(R)
        tri = p.reshape(-1, 3, 3); uv = t.reshape(-1, 3, 2); e, f = uv[:, 1] - uv[:, 0], uv[:, 2] - uv[:, 0]
        ok = (np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1) > 2e-10) & (abs(e[:, 0] * f[:, 1] - e[:, 1] * f[:, 0]) > 1e-12)
        data = np.c_[np.asarray(origin, float) + p @ R.T, n @ R.T, t].astype('<f4').reshape(-1, 3, 8)[ok].reshape(-1, 8)
        rows, ix = np.unique(data, axis=0, return_inverse=True); assert len(rows) < 65536, 'cabin fits 16-bit indices'
        return rows, ix.reshape(-1).astype('<u2')


class Board:
    """a mounting face: c = centre in eye-space metres, r / u / n = its right, up and outward (towards the pilot) axes; everything on it is placed in mm from the centre. out(P, N, T) takes finished triangles"""
    def __init__(s, kit, out, c, r, u, n, k=1.): s.kit, s.LOW, s.out, s.c, s.A, s.k = kit, kit.LOW, out, np.asarray(c, float), np.array([r, u, n], float), k * .001
    def put(s, name, x=0., y=0., z=0., k=1., M=None, off=(0, 0, 0), P=None):
        p, n, t = s.LOW[name]; p = (p if P is None else P) + np.array(off, float); M = np.eye(3) if M is None else M; s.out(s.c + ((p @ M.T) * k + [x, y, z]) @ s.A * s.k, (n @ M.T) @ s.A, t); return s
    def world(s, x, y, z=0.): return s.c + np.array([x, y, z], float) @ s.A * s.k
    def plate(s, w, h, paint="cream", x=0, y=0, d=10., z=0., part=None):      # any size: corners and screws keep their scale
        part = part or "plate_" + paint; p = s.LOW[part][0].copy(); p[..., 0] += np.sign(p[..., 0]) * (w - s.kit.PW) / 2; p[..., 1] += np.sign(p[..., 1]) * (h - s.kit.PH) / 2; p[..., 2] = np.where(p[..., 2] < -9, -d, p[..., 2]); return s.put(part, x, y, z, P=p)
    def gauge(s, x, y, d, face, v): k = d / 78; s.put("gauge", x, y, k=k); s.put("face_" + face, x, y, k=k); s.put("needle", x, y, k=k, M=rz(-s.kit.dial(face, v))); return s.put("hub", x, y, k=k)
    def toggle(s, x, y, up=True, k=1.):
        if s.kit.kit == "cra": s.put("rockbox", x, y, k=k); return s.put("rocker", x, y, 2.8 * k, k=k, M=rx(13 if up else -13))
        s.put("nut", x, y, k=k); return s.put("lever", x, y, k * 4.6, k=k, M=rx(-26 if up else 26))
    def guard(s, x, y, k=1.): s.put("guardbase", x, y, k=k); return s.put("guard", x, y, k=k)
    def knob(s, x, y, a=0., d=24.): return s.put("knob", x, y, k=d / 24, M=rz(-a))
    def tile(s, x, y, t, k=1.): s.put("tilebox", x, y, k=k); return s.put("tile_" + t, x, y, k=k)
    def lamp(s, x, y, c, k=1.): s.put("lampbox", x, y, k=k); return s.put("lamp_" + c, x, y, k=k)
    def label(s, x, y, t, k=1.): return s.put("label_" + t, x, y, k=k)
    def read(s, x, y, t, k=1.): s.put("displaybox", x, y, k=k); return s.put("read_" + t, x, y, k=k)
    def scope(s, x, y, d): k = d / 104; s.put("scope", x, y, k=k); s.put("hood", x, y, 11 * k, k=k); return s.put("scopeface", x, y, k=k)
    def slot(s, x, y, a, k=1.):      # T-handle in a gated slot, a = -1 (down) .. 1 (up)
        M = rx(-34 * a); s.put("slot", x, y, k=k); s.put("arm", x, y, k * 2, k=k, M=M); g = M @ [0, 0, 32.]; return s.put("grip", x + g[0] * k, y + g[1] * k, (2 + g[2]) * k, k=k)
    def stencil(s, x, y, t, k=1.): return s.put("stencil_" + t, x, y, k=k)
    def selector(s, x, y, ring, i=1, k=1.): s.put("ring_" + ring, x, y, k=k); s.put("skirt", x, y, k=k); return s.put("pointer", x, y, k=k, M=rz(-(-100 + 50 * i)))
    def mounted(s, x, y, d, face, v): s.put("mount", x, y, k=d / 78); k = d / 78; s.put("gauge", x, y, 4 * k, k=k); s.put("face_" + face, x, y, 4 * k, k=k); s.put("needle", x, y, 4 * k, k=k, M=rz(-s.kit.dial(face, v))); return s.put("hub", x, y, 4 * k, k=k)
    def valve(s, x, y, k=1.): s.put("wheel", x, y, k=k); [s.put("spoke", x, y, 26 * k, k=k, M=rz(a) @ rx(-90)) for a in (0, 120, 240)]; return s.put("boss", x, y, k=k)
    def grab(s, x, y, k=1., upright=False): M = rz(90 if upright else 0); [s.put("foot", x + (0 if upright else q) * k, y + (q if upright else 0) * k, k=k, M=M) for q in (-40, 40)]; return s.put("bar", x, y, 34 * k, k=k, M=M)
    def stick(s, x=0, y=0, k=1.): [s.put(n, x, y, k=k) for n in ("boot", "shaft", "stick", "trigger")]; return s
    def plaque(s, x, y, t, k=1.): return s.put("plaque_" + t, x, y, k=k)
    def grille(s, x, y, k=1.): return s.put("grille", x, y, k=k)
    def breaker(s, x, y, k=1.): return s.put("breaker", x, y, k=k)
    def plug(s, x, y, k=1.): return s.put("plug", x, y, k=k)
    def stripe(s, x, y, k=1.): return s.put("stripe", x, y, k=k)
    def badge(s, x, y, d=54.): return s.put("badge", x, y, k=d / 54)
    def louvre(s, w, h, x=0, y=0, d=10.):
        s.plate(w, h, x=x, y=y, d=d, part="louvre"); n = max(2, round((h - 20) / 14)); p = s.LOW["slat"][0].copy(); p[..., 0] *= (w - 20) / 100
        for i in range(n): s.put("slat", x, y + (h - 20) * ((i + .5) / n - .5), P=p)
        return s
    def mush(s, x, y, k=1.): s.put("mushbase", x, y, k=k); return s.put("mush", x, y, k=k)      # CRA: big red stop button
    def leds(s, x, y, k=1.): s.put("leds", x, y, k=k); return s.put("ledface", x, y, k=k)      # CRA: strip of six circuits, red and green
    def level(s, x, y, n=1, k=1.): s.put("level", x, y, k=k); return s.put(f"level_{n}", x, y, k=k)      # CRA: upright bar meter
    def keys(s, x, y, pat=None, k=1.):      # 4 x 3 lit keys; NSDF: o = lit, a = amber, x = dark; CRA: letters of CRA_KEYS
        if s.kit.kit == "cra":
            s.put("keybox", x, y, k=k)
            for i, c in enumerate(pat or "flwcgrgiuoxc"): s.put("key_" + CRA_KEYS[c], x + (i % 4 - 1.5) * 13.8 * k, y + (1 - i // 4) * 13.2 * k, k=k)
            return s
        pat = pat or "oooaoooaooox"
        s.put("keybox", x, y, k=k)
        for i, c in enumerate(pat): s.put("key_" + {"o": "on", "a": "amber", "x": "off"}[c], x + (i % 4 - 1.5) * 13.6 * k, y + (1 - i // 4) * 13. * k, k=k)
        return s
    def bar(s, x, y, n=1, k=1.): s.put("displaybox", x, y, k=k); return s.put(f"bar_{n}", x, y, k=k)
    def crt(s, x, y, n="nav", k=1.):      # CRA prints nav as a terrain profile
        n = "map" if n == "nav" and s.kit.kit == "cra" else n; s.put("crt", x, y, k=k); return s.put("crt_" + n, x, y, k=k)
    def push(s, x, y, k=1., red=False): return s.put("push_red" if red else "push", x, y, k=k)
    def square(s, x, y, on=True, k=1.): s.put("sqbox", x, y, k=k); return s.put("sq_on" if on else "sq_off", x, y, k=k)
    def hose(s, x, y, l=120., red=1, vert=False):      # three armoured hoses between two clamps; red = which one is red
        M = rz(90 if vert else 0)
        for i in range(3):
            n = "cable_red" if i == red else "cable"; p = s.LOW[n][0].copy(); p[..., 0] *= l / 120; o = (i - 1) * 14.; s.put(n, x + (o if vert else 0), y + (0 if vert else o), 5.2, M=M, P=p)
        [s.put("clamp", x + (0 if vert else q), y + (q if vert else 0), M=M) for q in (-l / 2 + 8, l / 2 - 8)]; return s


# Ready boards; each fills a Board whose plate has the size named here (mm).
HARD = dict(C='CANNON', R='ROCKET', M='MORTAR', S='SPECIAL')
def weapons(b, hard='CRS'):      # 190 x 98 : one key and switch per hardpoint of the unit, never the name of a weapon: those change in play
    n = len(hard); g, k = {4: (33, .95), 5: (27.5, .84)}.get(n, (40, 1.))
    for i, h in enumerate(hard): x = -92 + 16.5 * k + i * g; b.tile(x, 31, HARD[h], k).toggle(x, 5, i < 2, 1.25 * k).label(x, -14, str(i + 1), 1.05)
    b.read(-52, -34, "rockets" if "R" in hard else "ammo", .9).selector(4, -34, "arm", 1, .62); b.mush(66, 17, 1.05) if b.kit.kit == "cra" else b.guard(66, 21, 1.1)
    return b.label(66, -7, "MASTER ARM", .8).knob(66, -24, 30, 20).label(66, -41, "SALVO", .8)
def status(b):      # 190 x 98 : NSDF and CRA lit keys and bar meters / CCA and Black Dog twin dials
    if b.kit.kit == "cra": [b.lamp(-80 + i * 18, -36, c, 1.05) for i, c in enumerate(("green", "red", "red", "blue"))]; return b.keys(-53, 10, k=1.05).level(3, 11, 1).level(29, 11, 2).leds(68, 6, .95).label(16, -34, "SYSTEMS", 1.15)
    if b.kit.kit == "bdog": b.gauge(-56, 9, 68, "PRESS", 32).gauge(56, 9, 68, "TEMP", 7); [b.lamp(x, 34, c, .95) for x, c in ((-10, "green"), (10, "amber"))]; [b.toggle(x, -38, u) for x, u in ((-72, True), (-44, True), (44, False), (72, True))]; return b.read(0, 8, "ammo", .6).label(0, -12, "COOLANT", .95).knob(0, -33, 40, 20)
    if b.kit.kit == "nsdf": return b.keys(-55, 14, "oooaoooxooxa").bar(24, 28, 1).bar(24, -2, 2).knob(74, 24, 40, 22).knob(74, -6, -50, 22).label(-55, -24, "SYSTEMS", 1.1).label(24, -24, "COOLANT").toggle(-70, -38, True).toggle(-48, -38, False).lamp(74, -34, "amber")
    b.gauge(-51, 11, 68, "PRESS", 32).gauge(51, 11, 68, "TEMP", 7); [b.square(0, y, u, .95) for y, u in ((30, True), (4, False))]; [b.push(-72 + i * 29, -39, .85, i == 5) for i in range(6)]; return b.toggle(0, -20, True, 1.1)
def warnings(b, on, k=1.):      # one row of caps, 36 k mm apart
    [b.tile((i - (len(on) - 1) / 2) * 36 * k, 0, t, k) for i, t in enumerate(on)]; return b
def radio(b):      # 150 x 98
    b.grille(-45, 14).read(30, 27, "radio").selector(8, -12, "radio", 1, .85).knob(52, -7, 65, 22).label(52, -24.5, "VOL", .85).label(30, -40, "RADIO"); [b.toggle(x, -24, u) for x, u in ((-57, True), (-33, False))]; return b.label(-45, -40, "SQUELCH", .9)
def engine(b):      # 190 x 124
    b.mounted(-52, 18, 70, "VOLTS", 27).label(-52, -44, "ENGINE", .95).toggle(-82, -46, True).toggle(-22, -46, True)
    for i, (t, u, c) in enumerate((("PUMP", 1, "green"), ("HEAT", 0, "off"), ("NAV", 1, "green"), ("BEACON", 1, "amber"))): x = 7 + i * 23; b.lamp(x, 44, c, 1.1).toggle(x, 18, u, 1.2).label(x, -6 if i % 2 == 0 else -16, t, .9)
    return b.knob(18, -40, -70, 24).label(58, -40, "CABIN")
def fuses(b, n=6):      # 150 x 110
    if b.kit.kit == "cra": b.leds(-46, 12, 1.05).label(-46, -40, "FUSES", 1.2); [b.breaker(x, 34, 1.4) for x in (-6, 16)]; b.label(5, 14, "PUMP", .95).toggle(-6, -8, True).toggle(16, -8, False).lamp(48, 34, "amber", 1.1).knob(48, 4, 20, 22); return b.plug(5, -36, 1.1).label(46, -34, "INTERCOM")
    [b.breaker(-52 + (i % 3) * 26, 34 - (i // 3) * 24, 1.5) for i in range(n)]; b.label(-26, -9, "FUSES", 1.2); [b.plug(x, -34, 1.2) for x in (-46, -10)]; b.lamp(45, 30, "amber", 1.1).knob(45, 2, 20, 22); return b.label(40, -30, "INTERCOM")
