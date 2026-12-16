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
HEAD_ACC = 10       # drainage cells where a stream first shows, as a trickle
EDGE = .25          # m the sheet runs on into the bank, so terrain LOD and micro-relief never open a gap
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
                u = n if n is not None and acc[n] >= HEAD_ACC else None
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
        prev = min(prev, lo + depth * (.4 + .6 * min(1, s[i] / taper)))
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
            u, v = max(0, i - 3), min(n - 1, i + 3)
            steep = (level[u] - level[v]) / max(s[v] - s[u], .1)     # fast water runs narrow
            limit = max(.4, cap * min(1, .08 + .92 * s[i] / taper) * (.8 + .2 * wander) / (1 + 1.5 * steep))
            if turn * sign > 0:      # inside of a bend: never reach past its centre, or the sheet folds
                limit = min(limit, max(.8, .8 * span / abs(turn)))
            o = 0.
            while o < limit and height(p[i][0] - t[i][1] * o * sign, p[i][1] + t[i][0] * o * sign) < level[i] + EDGE:
                o += .25
            reach[i, k], closed[i, k] = min(o, limit), o < limit
    reach = np.stack([np.maximum(relax(reach[:, k], 2), .4) for k in (0, 1)], 1)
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
        f = min(q["fall"], 1.)        # above 1 the shader reads a free-falling sheet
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


def downhill(g, cell, blocked, limit):
    """Cells of steepest descent from `cell` until the ground stops falling."""
    sm, path = smooth3(g), [cell]
    while 5 * len(path) < limit:
        r, c = path[-1]
        d, to = max(((sm[r, c] - sm[r + a, c + b]) / math.hypot(a, b), (r + a, c + b)) for a, b in N8)
        if d <= 0 or blocked[to]:
            break
        path.append(to)
    return path


def uphill(g, cell, blocked, min_acc, limit):
    """Cells from the source down to `cell`, along the largest drainage."""
    R, C = g.shape
    sm, acc, up = smooth3(g), np.ones(g.shape), {}
    for i in np.argsort(-sm, axis=None, kind="stable"):
        r, c = divmod(int(i), C)
        if 0 < r < R - 1 and 0 < c < C - 1:
            d, to = max(((sm[r, c] - sm[r + a, c + b]) / math.hypot(a, b), (r + a, c + b)) for a, b in N8)
            if d > 0:
                up.setdefault(to, []).append((r, c))
                acc[to] += acc[r, c]
    path = [cell]
    while 5 * len(path) < limit:
        n = max(up.get(path[-1], []), key=lambda q: (acc[q], q), default=None)
        if n is None or acc[n] < min_acc or blocked[n]:
            break
        path.append(n)
    return path[::-1]


def brink(g, lip, blocked, min_z, height, depth, acc, feed, edge):
    """Sections of the stream that feeds a waterfall, ending where it leaves the rock: the top
    of the face that the cell `lip` is on, where the stream loses `edge` metres in 10."""
    over = downhill(g, lip, blocked, 40)
    head = sections([(c * 5., r * 5. + min_z) for r, c in uphill(g, lip, blocked, acc, feed) + over[1:3]],
                    height, depth, 3., taper=20.)
    x, z = lip[1] * 5., lip[0] * 5. + min_z
    at = min(range(len(head)), key=lambda i: math.hypot(head[i]["x"] - x, head[i]["z"] - z))
    while at > 4 and head[at - 4]["level"] - head[at]["level"] >= edge:
        at -= 1
    return head[:at + 1]


def plunge(lip, height, speed=3., ledges=()):
    """The line water takes off the section `lip` down a face: free fall, sliding along the
    rock where it touches, thrown clear again where the rock drops away. Ends where the
    ground is gentle. [(x, y, z, seconds, m clear of the rock, (dir x, dir z))], 1 m apart. At each of
    `ledges` (metres down the line) a rock ledge throws the water out, level.
    Returns the line and where the ledges are, (x, y, z, (dir x, dir z))."""
    x, z = lip["x"], lip["z"]
    y, v, dt = lip["level"], np.array([lip["t"][0] * speed, 0., lip["t"][1] * speed]), .02
    out, run, t, total, ledges = [(x, y, z, 0., 0., tuple(lip["t"]))], 0., 0., 0., list(ledges)
    thrown = []
    while t < 60:
        v[1] -= 9.8 * dt
        v *= 1 - .012 * np.linalg.norm(v) * dt          # spray drag: levels off near 28 m/s
        x, y, z, t = x + v[0] * dt, y + v[1] * dt, z + v[2] * dt, t + dt
        rock = height(x, z) + .25
        if y <= rock:
            n = np.array([height(x - 1.5, z) - height(x + 1.5, z), 3., height(x, z - 1.5) - height(x, z + 1.5)])
            n /= np.linalg.norm(n)
            y = rock
            v -= n * min(0., float(v @ n)) * 1.04
            v *= 1 - .5 * dt
            if n[1] > .88 and t > 1:                     # under about 28 degrees
                break
        step = float(np.linalg.norm(v)) * dt
        run, total = run + step, total + step
        if ledges and total >= ledges[0] and y <= rock:
            ledges.pop(0)
            h = math.hypot(v[0], v[2]) or 1
            v = np.array([v[0] / h * 6.5, 1., v[2] / h * 6.5])
            y = rock + .8
            thrown.append((float(x), float(y), float(z), (float(v[0] / 6.5), float(v[2] / 6.5))))
        if run >= 1:
            h = math.hypot(v[0], v[2]) or 1
            out.append((x, y, z, t, y - rock + .25, (v[0] / h, v[2] / h)))
            run = 0.
    return out, thrown


def leap(lip, height, origin, verts, indices, half=2.6, ledges=()):
    """A waterfall: three ragged sheets along `plunge`, back to front so the blending is right
    from the open side. uv1.x fades the side edges; uv1.y runs 1 (lip) to 5 (three seconds
    down), which the FLOW kind turns into streaks, white water and tears.
    Returns the landing point (x, y, z), the height fallen and the ledges' points."""
    line, thrown = plunge(lip, height, ledges=ledges)
    ways = np.stack([relax([q[5][k] for q in line], 12) for k in (0, 1)], 1)
    spine = np.stack([relax([q[k] for q in line], 3) for k in (0, 1, 2)], 1)
    cols = 10
    for layer, (lift, wide, shift) in enumerate(((0., .8, .31), (.35, 1., 0.), (.8, 1.15, .67))):
        base, run = len(verts), 0.
        for i, (q, way) in enumerate(zip(line, ways)):
            way = way / (np.linalg.norm(way) or 1)
            nx, nz = -way[1], way[0]
            near, far = spine[max(0, i - 1)], spine[min(len(line) - 1, i + 1)]
            d = np.array((far[0] - near[0], far[1] - near[1], -(far[2] - near[2])))
            n = np.cross(d, (nx, 0, -nz))
            n = n / (np.linalg.norm(n) or 1)
            if n[1] < 0:
                n = -n
            if i:
                run += float(np.linalg.norm(spine[i] - spine[i - 1]))
            grow = min(1., i / 6)                            # the layers part after the lip
            mouth = .45 + .55 * min(1., i / 10)              # as narrow as the stream at first
            w = half * mouth * (1 + (wide - 1) * grow) * (1 + .5 * min(1., q[3] / 5)) * (1 + .12 * math.sin(run / 6.1 + layer))
            for j in range(cols + 1):
                a = 2 * j / cols - 1
                out = grow * (lift + .25 * math.sin(a * 5.3 + run / 3.7 + layer * 2))
                x = spine[i][0] + nx * a * w + n[0] * out
                z = spine[i][2] + nz * a * w - n[2] * out
                y = max(spine[i][1] + n[1] * out, height(x, z) + .5 + .1 * layer)
                verts.append((x - origin[0], y, -(z - origin[2]), *map(float, n), a * w / U_TILE + shift,
                              (lip["s"] + run) / V_TILE + shift, .5 * (1 - abs(a) ** 3) * min(1., (len(line) - 1 - i) / 2), 1 + 4 * min(1., q[3] / 3)))
            if i:
                for j in range(cols):
                    k = base + i * (cols + 1) + j
                    indices.extend([k - cols - 1, k - cols, k + 1, k - cols - 1, k + 1, k])
    x, y, z = map(float, spine[-1])
    return (x, y, z), lip["level"] - y, thrown


def wash(foot, way, height, origin, verts, indices, reach=10.):
    """Where a waterfall lands on flat ground: a film of white water spreading from `foot`
    and thinning to nothing, further ahead than behind. Returns its points for the wake mask."""
    rings, spokes, marks = 7, 24, []
    base = len(verts)
    for i in range(rings + 1):
        r = i / rings
        for j in range(spokes + 1):
            a = math.tau * j / spokes
            c, s = math.cos(a), math.sin(a)
            far = reach * r * (1 + .45 * c) * (1 + .13 * math.sin(3 * a + 1) + .09 * math.sin(7 * a))
            x = foot[0] + (way[0] * c - way[1] * s) * far
            z = foot[2] + (way[1] * c + way[0] * s) * far
            verts.append((x - origin[0], height(x, z) + .3, -(z - origin[2]), 0., 1., 0.,
                          4 * j / spokes, far / V_TILE, .4 * (1 - r * r), .75 * (1 - r)))
            if 0 < i < rings:
                marks.append((x, height(x, z), z, 2.5))
            if i and j:
                k = base + i * (spokes + 1) + j
                n = spokes + 1
                indices.extend([k - n - 1, k - n, k, k - n - 1, k, k - 1])
    return marks


def points(secs):
    """(x, level, z, half width) for the wake mask."""
    return [(q["x"], q["level"], q["z"], q["half"]) for q in secs]


def buried(secs, height, tolerance=.3):
    """Share of the centre line that lies under the ground: the defect this replaces."""
    v = [q["row"][ACROSS] for q in secs]
    return sum(y < height(x, z) - tolerance for x, y, z, *_ in v) / max(1, len(v))


class Rocks:
    """Boulders for stream sources, banks and waterfall ledges, baked from the cr17_frock
    meshes into one submesh of the water mesh. Looks only: nothing collides with them, so
    the ones within reach of a vehicle stay under about a metre."""
    SMALL, LARGE = (1, 4, 5, 8, 9), (2, 6, 7)

    def __init__(self, ogre, models, height, origin, seed, material="CR17/ForestRock"):
        self.material = material
        self.ogre, self.height, self.origin = ogre, height, origin
        self.rng = np.random.default_rng(seed)
        self.shapes = {}
        for k in self.SMALL + self.LARGE:
            sub = ogre.read_mesh((models / ("cr17_frock%d.mesh" % k)).read_bytes()).submeshes[0]
            geo = sub.geometry
            a = np.frombuffer(geo.buffers[0].data, "<f4").reshape(geo.vertex_count, 6)
            uv = np.frombuffer(geo.buffers[1].data, np.uint8).reshape(geo.vertex_count, 12)[:, 4:]
            self.shapes[k] = a[:, :3], a[:, 3:], uv.copy().view("<f4"), list(sub.indices)
        self.verts, self.indices, self.count = [], [], 0

    def put(self, x, z, scale, large=False, y=None, sink=.25):
        k = int(self.rng.choice(self.LARGE if large else self.SMALL))
        p, n, uv, idx = self.shapes[k]
        a = self.rng.uniform(0, math.tau)
        turn = np.array([[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]])
        y = (self.height(x, z) if y is None else y) - sink * scale
        at = np.array([x - self.origin[0], y, -(z - self.origin[2])])
        base = len(self.verts)
        self.verts += [(*map(float, q), *map(float, m), *map(float, t))
                       for q, m, t in zip(p @ turn.T * scale * (1, self.rng.uniform(.75, 1.1), 1) + at, n @ turn.T, uv)]
        self.indices += [base + i for i in idx]
        self.count += 1

    def along(self, secs, spacing, source=True):
        """Boulders round the head of a stream and scattered in clumps down both banks."""
        side = lambda q, o: (q["x"] - q["t"][1] * o, q["z"] + q["t"][0] * o)
        if source:
            for _ in range(7):
                q, o = secs[int(self.rng.integers(0, min(4, len(secs))))], self.rng.normal(0, 1.3)
                x, z = side(q, o)
                self.put(x - q["t"][0] * 1.5, z - q["t"][1] * 1.5, self.rng.uniform(.8, 1.6), large=self.rng.random() < .6)
        s = self.rng.exponential(spacing)
        while s < secs[-1]["s"]:
            q = min(secs, key=lambda e: abs(e["s"] - s))
            sign = self.rng.choice((-1, 1))
            edge = abs(q["row"][0 if sign < 0 else -1][3])
            for _ in range(int(self.rng.integers(1, 4))):
                x, z = side(q, sign * edge * self.rng.uniform(.7, 1.1) + self.rng.normal(0, .5))
                self.put(x + self.rng.normal(0, 1), z + self.rng.normal(0, 1), self.rng.uniform(.7, 2.), large=self.rng.random() < .15)
            s += self.rng.exponential(spacing)

    def ledge(self, x, y, z, way):
        """A shelf of rock under the point where a waterfall is thrown clear."""
        for o, size in ((-5., 6.5), (0., 8.), (4.6, 7.), (-9., 4.5), (8.6, 4.), (-2.4, 5.), (2.6, 5.5)):
            px, pz = x - way[1] * o - way[0] * 1.2, z + way[0] * o - way[1] * 1.2
            self.put(px, pz, size * self.rng.uniform(.85, 1.15), large=True, y=self.height(px, pz), sink=.35)

    def basin(self, x, z, spread=4.5, n=16):
        """Boulders round the point where a waterfall lands."""
        for _ in range(n):
            a, r = self.rng.uniform(0, math.tau), spread * self.rng.uniform(.7, 1.6)
            self.put(x + r * math.cos(a), z + r * math.sin(a), self.rng.uniform(.9, 2.2), large=self.rng.random() < .3)

    def submesh(self):
        o, n = self.ogre, len(self.verts)
        geo = o.Geometry(vertex_count=n, elements=[
            o.VertexElement(0, 2, 1, 0, 0), o.VertexElement(0, 2, 4, 12, 0), o.VertexElement(1, 11, 5, 0, 0), o.VertexElement(1, 1, 7, 4, 0)],
            buffers={0: o.VertexBuffer(0, 24, b"".join(struct.pack("<6f", *v[:6]) for v in self.verts), 0),
                     1: o.VertexBuffer(1, 12, b"".join(struct.pack("<I2f", 0xFFFFFFFF, *v[6:]) for v in self.verts), 0)})
        return o.SubMesh(material=self.material, uses_shared_vertices=False, indices=self.indices,
                         use32bit=n > 65535, operation=4, geometry=geo)


def mesh_bytes(ogre, material, verts, indices, rocks=None):
    geo = ogre.Geometry(vertex_count=len(verts), elements=[
        ogre.VertexElement(0, 2, 1, 0, 0), ogre.VertexElement(0, 2, 4, 12, 0),
        ogre.VertexElement(0, 1, 7, 24, 0), ogre.VertexElement(0, 1, 7, 32, 1)],
        buffers={0: ogre.VertexBuffer(0, 40, b"".join(struct.pack("<10f", *v) for v in verts), 0)})
    return ogre.write_mesh(ogre.OgreMesh(version="[MeshSerializer_v1.100]", endian="<", submeshes=[
        ogre.SubMesh(material=material, uses_shared_vertices=False, indices=indices,
                     use32bit=len(verts) > 65535, operation=4, geometry=geo)]
        + ([rocks.submesh()] if rocks and rocks.count else [])))
