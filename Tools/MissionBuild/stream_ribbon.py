"""Running water that follows the ground: routing and cross-section meshes shared by the
misn17, misn18 and crbench water builders.

A stream is a chain of cross-sections. Each has ONE level water surface that only falls
downstream, and reaches sideways until the ground rises through it, so the terrain draws
the banks. Where the ground is too flat to do that within `cap` metres the sheet is
lowered onto the ground and its depth attribute fades to zero, so no straight edge shows.

Vertex: position, normal, uv0 (metres across / U_TILE, metres along / V_TILE),
uv1 (water depth in metres, fall in metres per metre). The FLOW kind in
Shaders/cr17_surface.hlsl reads uv1: depth gives the clear shallow edge and bank foam,
fall gives speed and rapids.
"""
import math
import struct

import numpy as np

STEP = 2.5          # m between cross-sections
ACROSS = 4          # quads either side of the centre line
U_TILE, V_TILE = 6., 10.
EDGE = .12          # m the sheet runs on into the bank, so terrain LOD never opens a gap
N8 = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def smooth3(g):
    s = np.pad(g, 1, mode="edge")
    return (s[1:-1, 1:-1] * 4 + (s[:-2, 1:-1] + s[2:, 1:-1] + s[1:-1, :-2] + s[1:-1, 2:]) * 2
            + s[:-2, :-2] + s[:-2, 2:] + s[2:, :-2] + s[2:, 2:]) / 16


def inflows(g, pool_cells, blocked, limit, min_acc, min_length, pools):
    """Streams that really run downhill into each pool: steepest descent on the lightly
    smoothed ground, never on a flooded surface (that climbs over ridges), walked upstream
    from the shore along the largest drainage. Returns [(pool index, cells head -> pool, acc)]."""
    R, C = g.shape
    sm = smooth3(g)
    acc = np.ones(g.shape)
    up = {}
    for i in np.argsort(-sm, axis=None, kind="stable"):
        r, c = divmod(int(i), C)
        if pool_cells[r, c] or r in (0, R - 1) or c in (0, C - 1):
            continue
        d, to = max(((sm[r, c] - sm[r + a, c + b]) / math.hypot(a, b), (r + a, c + b)) for a, b in N8)
        if d > 0:
            up.setdefault(to, []).append((r, c))
            acc[to] += acc[r, c]
    out, used = [], set()
    for k, tiles in enumerate(pools):
        heads = sorted(((acc[u], u, (int(r), int(c))) for r, c in zip(*np.nonzero(tiles)) for u in up.get((int(r), int(c)), [])),
                       reverse=True)
        taken = 0
        for a, u, shore in heads:
            if taken == limit or a < min_acc:
                break
            path = [shore]
            while u is not None and not blocked[u] and u not in used:
                path.append(u)
                n = max(up.get(u, []), key=lambda q: (acc[q], q), default=None)
                u = n if n is not None and acc[n] >= min_acc else None
            if sum(5 * math.dist(p, q) for p, q in zip(path, path[1:])) < min_length:
                continue
            used.update(path[1:])
            taken += 1
            out.append((k, path[::-1], [float(acc[p]) for p in path[::-1]]))
    return out


def ground(g, min_z):
    """Height sampler for the 5 m grid. The terrain draws each square as two triangles; this
    takes the higher of the two ways to split it, so water never slips under either."""
    R, C = g.shape

    def height(x, z):
        fr, fc = min(max((z - min_z) / 5., 0), R - 1.001), min(max(x / 5., 0), C - 1.001)
        r, c = int(fr), int(fc)
        a, b = fr - r, fc - c
        h00, h01, h10, h11 = float(g[r, c]), float(g[r, c + 1]), float(g[r + 1, c]), float(g[r + 1, c + 1])
        one = h00 + (h10 - h00) * a + (h11 - h10) * b if a > b else h00 + (h01 - h00) * b + (h11 - h01) * a
        two = h00 + (h10 - h00) * a + (h01 - h00) * b if a + b < 1 else h11 + (h01 - h11) * (1 - a) + (h10 - h11) * (1 - b)
        return max(one, two)
    return height


def resample(pts, step=STEP):
    pts = np.asarray(pts, float)
    s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(pts, axis=0).T))])
    n = max(2, int(round(s[-1] / step)) + 1)
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])], 1), t


def relax(v, passes):
    v = np.array(v, float)
    for _ in range(passes):
        if len(v) > 2:
            v[1:-1] = (v[:-2] + v[1:-1] * 2 + v[2:]) / 4
    return v


def sections(pts, height, depth=.28, cap=7., end_level=None, taper=60.):
    """Cross-sections along `pts` ((x, z), head first). Pure geometry, no mesh layout."""
    p, s = resample(pts)
    p = relax(p, 6)
    n = len(p)
    t = np.empty_like(p)
    for i in range(n):
        d = p[min(n - 1, i + 1)] - p[max(0, i - 1)]
        t[i] = d / (math.hypot(*d) or 1)
    level, prev = [], math.inf
    for i in range(n):
        # The spring starts as a trickle and deepens over `taper` metres.
        lo = min(height(p[i][0] - t[i][1] * o, p[i][1] + t[i][0] * o) for o in (-1.5, 0, 1.5))
        prev = min(prev, lo + depth * (.5 + .5 * min(1, s[i] / taper)))
        level.append(prev)
    if end_level is not None:
        level = [max(y, end_level + .02) for y in level]
    reach = np.zeros((n, 2))
    closed = np.ones((n, 2), bool)
    for i in range(n):
        a, b = t[max(0, i - 2)], t[min(n - 1, i + 2)]
        turn = math.atan2(a[0] * b[1] - a[1] * b[0], a[0] * b[0] + a[1] * b[1])
        span = s[min(n - 1, i + 2)] - s[max(0, i - 2)]
        for k, sign in enumerate((-1, 1)):
            # On flat ground nothing stops the water, so the bank wanders instead of running straight.
            wander = math.sin(s[i] / 7.3 + 2.1 * k + p[0][0]) * .6 + math.sin(s[i] / 3.1 + 4.4 * k + p[0][1]) * .4
            limit = cap * (.55 + .45 * min(1, s[i] / taper)) * (.8 + .2 * wander)
            if turn * sign > 0:      # inside of a bend: never reach past its centre, or the sheet folds
                limit = min(limit, max(1.2, .8 * span / abs(turn)))
            o = 0.
            while o < limit and height(p[i][0] - t[i][1] * o * sign, p[i][1] + t[i][0] * o * sign) < level[i] + EDGE:
                o += .25
            reach[i, k], closed[i, k] = min(o, limit), o < limit
    reach = np.stack([np.maximum(relax(reach[:, k], 2), .6) for k in (0, 1)], 1)
    out = []
    for i in range(n):
        u, v = max(0, i - 2), min(n - 1, i + 2)
        fall = (level[u] - level[v]) / max(s[v] - s[u], .1)
        row = []
        for j in range(-ACROSS, ACROSS + 1):
            k = 0 if j < 0 else 1
            f = abs(j) / ACROSS
            o = reach[i, k] * f * (1 if j > 0 else -1)
            x, z = p[i][0] - t[i][1] * o, p[i][1] + t[i][0] * o
            ground = height(x, z)
            y, wet = level[i], level[i] - ground
            fade = min(1., (1 - f) / .5)
            if wet > 0 and not closed[i, k]:
                y = ground + wet * fade + .03 * (1 - fade)
                wet *= fade
            if j in (-ACROSS, ACROSS):
                wet = min(wet, 0.)
            # Both ends melt into the ground (the pool end lies under the pool's own sheet).
            wet *= min(1., (s[i] + .5) / 4)
            if end_level is not None:
                wet *= min(1., (s[-1] - s[i] + .5) / 4)
            row.append((x, y, z, o, wet))
        out.append({"row": row, "s": float(s[i]), "fall": max(0., fall), "t": t[i], "level": level[i], "x": float(p[i][0]),
                    "z": float(p[i][1]), "half": float(reach[i].mean())})
    return out


def courses(pts, height, depth, cap, end_level=None, taper=15., min_length=20.):
    """`sections`, cut wherever the ground climbs through the water: the stream ends at the
    foot of the rise and a new one starts from its crest. Pieces under `min_length` go."""
    out, todo = [], [np.asarray(pts, float)]
    while todo:
        p, s = resample(todo.pop())
        if s[-1] < min_length:
            continue
        q = sections(p, height, depth, cap, end_level, taper)
        ground = [min(height(x, z) for x, _, z, *_ in e["row"][ACROSS - 1:ACROSS + 2]) for e in q]
        cut = next((i for i, e in enumerate(q) if ground[i] > e["level"] - .02), None)
        if cut is None:
            out.append(q)
            continue
        back = next((i for i in range(cut, len(q)) if ground[i] < q[i]["level"] - .05), len(q))
        crest = max(range(cut, back), key=lambda i: ground[i])
        if q[cut]["s"] >= min_length:
            out.append(q[:cut + 1])
        rest = p[max(crest, cut + 1):]
        if len(rest) > 1:
            todo.append(rest)
    return out


def emit(secs, origin, verts, indices, v0=0.):
    """Append the sections as an (ACROSS * 2)-wide strip; render z is mirrored."""
    base, w = len(verts), 2 * ACROSS + 1
    for q in secs:
        f = q["fall"]
        ln = math.sqrt(1 + f * f)
        normal = (q["t"][0] * f / ln, 1 / ln, -q["t"][1] * f / ln)
        for x, y, z, o, wet in q["row"]:
            verts.append((x - origin[0], y, -(z - origin[2]), *normal, o / U_TILE, v0 + q["s"] / V_TILE, wet, f))
    for i in range(len(secs) - 1):
        for j in range(w - 1):
            a, b = base + i * w + j, base + i * w + j + 1
            c, d = b + w, a + w
            p = [np.array(verts[q][:3]) for q in (a, b, c)]
            if np.cross(p[1] - p[0], p[2] - p[0])[1] < 0:
                b, d = d, b
            indices.extend([a, b, c, a, c, d])


def points(secs):
    """(x, level, z, half width) for the wake mask."""
    return [(q["x"], q["level"], q["z"], q["half"]) for q in secs]


def buried(secs, height, tolerance=.3):
    """Share of the centre three vertices that lie under the ground: the defect this replaces."""
    v = [p for q in secs for p in q["row"][ACROSS - 1:ACROSS + 2]]
    return sum(y < height(x, z) - tolerance for x, y, z, *_ in v) / max(1, len(v))


def mesh_bytes(ogre, material, verts, indices):
    geo = ogre.Geometry(vertex_count=len(verts), elements=[
        ogre.VertexElement(0, 2, 1, 0, 0), ogre.VertexElement(0, 2, 4, 12, 0),
        ogre.VertexElement(0, 1, 7, 24, 0), ogre.VertexElement(0, 1, 7, 32, 1)],
        buffers={0: ogre.VertexBuffer(0, 40, b"".join(struct.pack("<10f", *v) for v in verts), 0)})
    return ogre.write_mesh(ogre.OgreMesh(version="[MeshSerializer_v1.100]", endian="<", submeshes=[
        ogre.SubMesh(material=material, uses_shared_vertices=False, indices=indices,
                     use32bit=len(verts) > 65535, operation=4, geometry=geo)]))
