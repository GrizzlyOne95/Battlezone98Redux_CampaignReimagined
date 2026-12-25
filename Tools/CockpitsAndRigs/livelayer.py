"""The live instrument layer of a finished kit cabin, as plain arrays. Shared, byte for byte, by BZ_FactionCockpitKits/live and Campaign-Reimagined/Tools/CockpitsAndRigs.
layer(P, N, UV, F, parts, faction, real) finds every instrument by its place in the kit's atlas.
P, N, UV: the kit submesh; F: its triangles; parts: {name: (positions mm n x 3, atlas uv n x 2)} of the kit, needle zero at 12 o'clock.
-> (vertices n x 20: position, normal, uv0 (2), uv1 (4), uv2 (4), uv3 (4)), triangles, mask of the static needle triangles to drop, counts, kit vertices it was read from."""
import numpy as np
LIFT = .45      # mm in front of the painted face
FACES = ("TEMP", "PRESS", "OIL", "VOLTS"); SWEEP = (-135., 135.)
# captions: which of the four numbers, which two bits (4 ** n), and how it lights: 0 has its own glow, 1 painted unlit -> amber, 2 painted unlit -> red
TILES = {n: (i // 6, 4 ** (i % 6), k) for i, (n, k) in enumerate([("CANNON", 0), ("ROCKET", 0), ("MORTAR", 0), ("SPECIAL", 0), ("ARMED", 0), ("SAFE", 0), ("LOCK", 0), ("HEAT", 0), ("BRAKE", 0), ("COMM", 0), ("LAMPS", 0), ("COOLANT", 1), ("ENG L", 1), ("ENG R", 1), ("HULL", 2), ("AMMO", 2), ("HARD1", 0), ("HARD2", 0), ("HARD3", 0), ("HARD4", 0), ("HARD5", 0)])}
# HARD1..5 are the weapon keys above the numbers 1..5 of the armament board: each answers to its own hardpoint, the other weapon captions to any of their type
KEY_UP = 45 / 1.05      # cockpitkit.weapons: a key stands 45 board mm over its number, which is drawn at 1.05

def layer(P, N, UV, F, parts, faction, real=False, own=None):
    """own = (sweep, [(panel, x, y, w, h, mode, arg)]) for a cabin with its own painted atlas instead of the kit's parts: flat panels, needles painted out"""
    us, cra = faction == "nsdf", faction == "cra"; sweep, lamps = own or (SWEEP, ()); found = {}; count = {}; drop = np.zeros(len(F), bool); out = []
    def place(name):      # the part's mm -> atlas: u = a + x k, v = b - y k, from the vertices of its front
        p, q = parts[name]; top = p[:, 2] > p[:, 2].max() - 1e-3 if np.ptp(p[:, 2]) > 1e-3 and name.startswith(("lamp", "key", "tile")) else np.ones(len(p), bool); p, q = p[top], q[top]
        k = np.ptp(q[:, 0]) / np.ptp(p[:, 0]); return q[:, 0].mean() - p[:, 0].mean() * k, q[:, 1].mean() + p[:, 1].mean() * k, k
    def find(name):      # -> [(triangles, S)]: S takes the part's own (x, y, z, 1) mm to the cabin
        if name in found: return found[name]
        if name not in parts: return []
        p, q = parts[name]; e = .5 / 2048; lo, hi = q.min(0) - e, q.max(0) + e; t = np.where(((UV[F].min(1) > lo) & (UV[F].max(1) < hi)).all(1))[0]; found[name] = res = []
        if not len(t): return res
        lab = {v: v for v in np.unique(F[t])}; same = {}
        def root(v):
            while lab[v] != v: v = lab[v]
            return v
        for v in lab: same.setdefault(tuple(P[v].round(5)), []).append(v)      # split seams still belong together
        for g in same.values(): [lab.__setitem__(root(v), root(g[0])) for v in g]
        for a, b, c in F[t]: lab[root(b)] = root(a); lab[root(c)] = root(a)
        owner = np.array([root(v) for v in F[t][:, 0]])
        for g in np.unique(owner):
            T = t[owner == g]; v = np.unique(F[T]); d = ((UV[v][:, None] - q[None]) ** 2).sum(-1); j = d.argmin(1); assert own or d.min(1).max() < 1e-7, (name, "is not where the atlas says", d.min(1).max())
            L = p[j]
            if own: a_, b_, k_ = place(name); L = np.c_[(UV[v][:, 0] - a_) / k_, (b_ - UV[v][:, 1]) / k_, np.zeros(len(v))]      # any flat cut of the panel will do
            flat = np.ptp(L[:, 2]) < 1e-3; n = N[F[T]].mean((0, 1)); n /= np.linalg.norm(n); one = np.ones(len(L)); S = np.linalg.lstsq(np.c_[L[:, :2], one] if flat else np.c_[L, one], P[v], rcond=None)[0]
            if flat: z = n * np.linalg.norm(S[0]); S = np.array([S[0], S[1], z, S[2] - z * L[0, 2]])
            k = np.linalg.norm(S[:3], axis=1); err = np.abs(np.c_[L, one] @ S - P[v]).max(); assert err < 3e-4 and np.ptp(k) < (.08 if own else .03) * k[0], (name, err, k); assert S[2] @ n > 0, name; res.append((T, S))
        return res
    seed = lambda S: float(np.modf(abs(S[3] @ [127.1, 311.7, 74.7]) * 7.3)[0])
    def emit(name, c, n, uv, mm, mode, ph, arg, row):      # corners t x 3 x 3
        k = place(name)[2]; bad = (np.cross(c[:, 1] - c[:, 0], c[:, 2] - c[:, 0]) * n.sum(1)).sum(1) < 0
        for a in (c, n, uv, mm): a[bad] = a[bad][:, ::-1]
        m = len(c) * 3; out.append(np.c_[c.reshape(-1, 3), n.reshape(-1, 3), uv.reshape(-1, 2), mm.reshape(-1, 2), np.full(m, mode), np.full(m, ph), np.tile(np.array(arg, float), (m, 1)), np.tile([k, -k, *row], (m, 1))]); count[name] = count.get(name, 0) + 1
    def copy(name, mode, arg, row=(0, 0), at=None):      # the part's own surface, a hair in front of itself
        for T, S in find(name):
            if at: arg, row = at(S)
            a, b, k = place(name); uv = UV[F[T]].copy(); sd = seed(S); emit(name, P[F[T]] + N[F[T]] * np.linalg.norm(S[0]) * LIFT, N[F[T]].copy(), uv, np.stack([(uv[..., 0] - a) / k, (b - uv[..., 1]) / k], -1), mode, sd, arg(sd) if callable(arg) else arg, row)
    def disc(name, r, sides, z, mode, arg, row):      # a flat plate over the part's middle
        a = np.radians(np.arange(sides) * 360. / sides); ring = np.c_[r * np.cos(a), r * np.sin(a)]; plate(name, np.array([[ring[0], ring[i], ring[i + 1]] for i in range(1, sides - 1)]), z, mode, arg, row)
    def plate(name, t, z, mode, arg, row, at=(0, 0)):
        for T, S in find(name):
            m = len(t); c = (np.c_[t.reshape(-1, 2) + at, np.full(m * 3, z), np.ones(m * 3)] @ S).reshape(-1, 3, 3); n = np.tile(S[2] / np.linalg.norm(S[2]), (m, 3, 1)); u, v, k = place(name); sd = seed(S + sum(at))
            emit(name, c, n, np.stack([u + (t[..., 0] + at[0]) * k, v - (t[..., 1] + at[1]) * k], -1), t.copy(), mode, sd, arg(sd) if callable(arg) else arg, row)
    if own: disc("scopeface", 37.4, 24, 1., 1, (6., 0, 0, 0), (0, 0))
    else: copy("scopeface", 1, (6., 0, 0, 0))
    for i, face in enumerate(FACES):
        disc("face_" + face, 31, 12, 1.4 if own else 4.6, 2, lambda sd: (*sweep, 9 + 8 * sd, 27.5), (0, i))
    for name, x, y, w, h, mode, arg in lamps: q = np.array([(-w, -h), (w, -h), (w, h), (-w, h)]) / 2; plate(name, q[[[0, 1, 2], [0, 2, 3]]], .6, mode, arg, (0, 0), (x, y))
    nd = find("needle"); assert own or len(nd) == sum(v for k, v in count.items() if k.startswith("face_")), ("needles and dials differ", len(nd), count)
    for T, _ in nd: drop[T] = True
    if us: copy("bar_1", 3, (-20.6, 3.35, 14, 7.2), (3.6, 222.3)); copy("bar_2", 3, (-20.6, 3.35, 14, 7.2), (3.6, 322.3)); copy("crt_sys", 3, (-14., 3.1, 16, 9.8), (16.8, 152.2)); copy("crt_nav", 4, (4., -3., .9, 21.5)); copy("key_on", 5, lambda s: (2, .45 + .8 * s, 0, 0)); copy("key_amber", 5, lambda s: (1, 1.1 + .7 * s, 0, 0))
    if cra: copy("crt_sys", 3, (-16.2, 3.15, 16, 9.85), (15.6, 152.2)); copy("ledface", 7, (0, 0, 0, 0)); copy("crt_map", 8, (0, 0, 0, 0)); [copy("level_" + n, 9, (-21.25, 3.34, 13, 3.9), (1.55, int(n))) for n in "12"]; [copy("key_" + n, 5, lambda s: (2, .6 + .9 * s, 0, 0)) for n in ("green", "red")]
    [copy("lamp_" + c, 5, f) for c, f in (("green", lambda s: (0, 2.2 + 1.5 * s, 1, 0)), ("amber", lambda s: (1, 1.3, 2, 0)), ("red", lambda s: (1, .9, 3, 0)), ("blue", lambda s: (0, 3 + s, 1, 0)))]
    if real:
        keys = [(S[3] + S[1] * KEY_UP, np.linalg.norm(S[0]) * 6, i) for i in range(1, 6) for _, S in find("label_%d" % i)]; slots = []      # where each numbered key must stand
        def caption(name, S):
            i = next((i for c, r, i in keys if np.linalg.norm((S[3] - c) @ S[:2].T) / np.linalg.norm(S[0]) < r and name[5:] in ("CANNON", "ROCKET", "MORTAR", "SPECIAL")), 0); w, bits, k = TILES["HARD%d" % i if i else name[5:]]
            if i: slots.append(i)
            return np.eye(4)[w], (k, bits)
        [copy("tile_" + n, 6, None, at=lambda S, n=n: caption("tile_" + n, S)) for n in TILES if not n.startswith("HARD")]
        assert sorted(slots) == list(range(1, len(keys) + 1)), ("every numbered weapon key needs its own hardpoint", slots); count.update({"hardpoint_%d" % i: 1 for i in slots})
    A, j = np.unique(np.concatenate(out).round(6), axis=0, return_inverse=True); return A, j.reshape(-1, 3), drop, count, np.unique(F[np.concatenate([T for r in found.values() for T, _ in r])])
