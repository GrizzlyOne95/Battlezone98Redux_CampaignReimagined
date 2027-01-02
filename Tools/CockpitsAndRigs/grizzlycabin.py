"""The HD Grizzly's own cabin: a driver's well let into the real front plate, on the NSDF cockpit kit.

Eye space (metres): +X the pilot's LEFT, +Y up, +Z forward. The eye is the stock one. The hull is the outside tank's own
surface at its own scale and slope, lowered by DROP as one rigid piece so the nose shows under the aim point; the gun and
the sight over it stay where the stock first-person gun is.
"""
import numpy as np
import tankcockpits as tc, cockpitframes as frames, cockpitglass
from cockpitkit import Kit, clip, weapons, status, engine, radio, fuses
from kitcabins import caps

sh = tc.shared; V = sh.om.VES
DROP = .26                                  # the front plate passes 8 cm over the stock eye; this puts it 18 cm under
X, Z0, Z1, COAM = .60, -.46, .66, .045      # the opening in the plate and the width of its rim
FLOOR, TURRET_SHIFT = -1.00, np.array([0, -.07, -.075])      # the sight moves with the first-person copy of the gun
TEX = dict(hull='CRV/avtankTankHull', gun='CRV/avtankTankGuns')


def outside(mesh):
    sub = next(s for s in mesh.submesh_list if s.material_name == 'avtank00'); tri = sub.index_array.reshape(-1, 3); owner = np.full(sub.vertex_data.vertex_count, -1)
    for a in sub.bone_assignments():
        if a.weight > .99: owner[a.vertex_index] = a.bone_index
    return sub, sh.values(sub.vertex_data, V.POSITION).astype(float), tri, owner[tri]


def cut(rows, ix, box):
    """take the rectangle box = x0, x1, z0, z1 (seen from above) out of a surface, keeping every vertex attribute"""
    x0, x1, z0, z1 = box; out, tris = [], []
    for t in ix.reshape(-1, 3):
        q = np.column_stack([rows[t][:, 0], rows[t][:, 2], rows[t]]).astype(float)
        if q[:, 0].max() <= x0 or q[:, 0].min() >= x1 or q[:, 1].max() <= z0 or q[:, 1].min() >= z1: pieces = [q]
        else:
            mid = clip(clip(q, 0, x0, 1), 0, x1, -1); pieces = [clip(q, 0, x0, -1), clip(q, 0, x1, 1)] + ([clip(mid, 1, z0, -1), clip(mid, 1, z1, 1)] if len(mid) else [])
        for p in pieces:
            if len(p) < 3: continue
            s = len(out); out.extend(p[:, 2:]); tris += [[s, s + i, s + i + 1] for i in range(1, len(p) - 1)]
    out = np.array(out); n, t = out[:, 3:6], out[:, 8:11]; n /= np.linalg.norm(n, axis=1)[:, None]; t -= n * (t * n).sum(1)[:, None]; t /= np.linalg.norm(t, axis=1)[:, None]
    return out, np.array(tris)


def facing(rows, tri):
    a, b, c = (rows[tri[:, i], :3] for i in range(3)); return (np.cross(b - a, c - a) * -a).sum(1) > 0


def geometry(mesh, origin, R):
    """{material: (rows, indices)} in model space and the facts for the receipt"""
    sub, p, tri, bone = outside(mesh); eye = lambda rows: np.column_stack([(rows[:, :3] - origin) @ R, rows[:, 3:6] @ R, rows[:, 6:8], rows[:, 8:11] @ R]).astype(float)
    q = (p[tri] - origin) @ R; on = lambda b: (bone == b).all(1)
    hull, ix, _ = tc.source_part(sub, on(2) & (q[:, :, 2].max(1) > -.9)); hull = eye(hull); hull[:, 1] -= DROP; ix = ix.reshape(-1, 3); T = hull[ix][:, :, :3]; ix = ix[facing(hull, ix)]
    def deck(x, z):
        d = cockpitglass.cast(np.array([x, 1.5, z]), np.array([[0, -1., 0]]), T[:, 0], T[:, 1], T[:, 2], front_only=False)[0][0]; assert np.isfinite(d), (x, z); return 1.5 - d
    hull, hix = cut(hull, ix, (-X, X, Z0, Z1))
    sight, six, _ = tc.source_part(sub, on(3) & (q[:, :, 2].min(1) > -.75)); sight = eye(sight); sight[:, :3] += TURRET_SHIFT; six = six.reshape(-1, 3); six = six[facing(sight, six)]
    gun, gix, _ = tc.source_part(sub, on(18))
    kit = Kit('avckit'); cabin(kit, deck)
    back = lambda rows: np.column_stack([rows[:, :3] @ R.T + origin, rows[:, 3:6] @ R.T, rows[:, 6:8], rows[:, 8:11] @ R.T]).astype('<f4')
    body = np.concatenate([hull, sight]); bix = np.concatenate([hix, six + len(hull)])
    parts = {TEX['gun']: (gun, gix.reshape(-1)), TEX['hull']: (back(body), bix.reshape(-1).astype('<u2')), kit.material: kit.rows(origin, R)}
    return parts, dict(hullDrop=DROP, opening=[-X, X, Z0, Z1], sightShift=TURRET_SHIFT.tolist(), triangles={k: len(i) // 3 for k, (_, i) in parts.items()})


def cabin(kit, deck):
    r = kit.meta['rects']; strips = dict(frame=r['frame'], armor=r['body'], trim=r['trim'])
    def face(points, chart='trim', hint=None, uvs=None):
        q = np.asarray(points, float); n = np.cross(q[1] - q[0], q[2] - q[0]); n /= np.linalg.norm(n); t = None if uvs is None else np.asarray(uvs, float)
        if n @ (-q.mean(0) if hint is None else np.asarray(hint, float)) < 0: q, n, t = q[::-1], -n, None if t is None else t[::-1]
        kit.fan(q, n, t) if t is not None else kit.face(q, dict(frame='frame', armor='body').get(chart, 'trim'), n)
    S = lambda s, *pts: [(s * x, y, z) for x, y, z in pts]
    zs = np.linspace(Z0, Z1, 7); lip = lambda x, z: max(deck(x + dx, z + dz) for dx in (-COAM, 0, COAM) for dz in (0, COAM if z > Z1 - .01 else 0)) + .012
    edge = {s: [(s * X, lip(s * X, z), z) for z in zs] for s in (1, -1)}; front = lip(0, Z1)
    # Rim: one padded coaming round the sides and the front, open behind the pilot's back.
    ring = [*edge[1], *[(x, front, Z1) for x in (.3, 0, -.3)], *edge[-1][::-1]]
    frames.sweep(face, strips, ring, .030, .026, closed=False, pref=(0, 1, 0), fillet=.05, steps=3, tile=.16, frame='trim', body='armor', cap='trim')
    # Wrap-around panel: a centre facet square to the pilot and a wing turned in on each side.
    top, low, zt, zb = front - .012, front - .165, .625, .545; c, w, tuck, rise = .225, .535, .175, .205      # rise: how far the two binnacles stand over the rim
    A = [(c, top, zt), (c, low, zb)]; B = [(w, top, zt - tuck), (w, low, zb - tuck)]
    centre = [A[0], (-c, top, zt), (-c, low, zb), A[1]]; kit.tiled(centre, 'teal', u=(1, 0, 0)); nc = np.cross(np.subtract(centre[1], centre[0]), np.subtract(centre[3], centre[0])); nc = nc if nc @ -np.mean(centre, 0) > 0 else -nc
    kit.tiled([(c, top, zt), (-c, top, zt), (-c, front - .012, Z1), (c, front - .012, Z1)], 'armor', hint=(0, 1, 0), u=(1, 0, 0))
    at = np.mean(centre, 0); kit.board(at + (.152, 0, 0), nc, k=1.06, w=112, h=104).crt(0, 2, 'nav', .98); caps(kit.board(at, nc, k=.97, w=184, h=84), 'CCSM', .96); kit.board(at - (.152, 0, 0), nc, k=1.06, w=112, h=104).scope(0, 0, 96)
    for s in (1, -1):
        # Binnacle: front face, hazard lip, sloping hood and the cheek towards the nose.
        ht = top + rise; C = [(c, ht, zt - .02), (w, ht, zt - tuck - .02)]; wing = S(s, C[0], C[1], B[1], A[1]); n = np.cross(np.subtract(wing[1], wing[0]), np.subtract(wing[3], wing[0])); n = n / np.linalg.norm(n); n = n if n @ -np.mean(wing, 0) > 0 else -n
        kit.tiled(wing, 'teal', u=(1, 0, 0)); e = np.subtract(wing[1], wing[0]); e = e / np.linalg.norm(e); down = np.cross(n, e); down = down if down[1] < 0 else -down; mid = (np.array(wing[0]) + wing[1]) / 2
        b = kit.board(mid + down * .112, n, k=1.50, w=194, h=102); weapons(b, 'CCSM') if s > 0 else status(b)
        b = kit.board(mid + down * .270, n, k=1.35, w=206, h=100, paint='teal')
        b.mounted(-62, 0, 78, 'OIL', 58).lamp(-8, 26, 'green', 1.1).toggle(-8, -4, True, 1.2).label(-8, -30, 'PUMP').mounted(56, 0, 78, 'TEMP', 7) if s > 0 else b.mounted(-56, 0, 78, 'VOLTS', 27).lamp(8, 26, 'amber', 1.1).toggle(8, -4, False, 1.2).label(8, -30, 'HEAT').mounted(62, 0, 78, 'PRESS', 33)
        bar = kit.edge(wing, n, -down, .008, 1.05); kit.rail(bar, n, 1.05)
        F = [(c, top, Z1 + .02), (w, top, Z1 - tuck + .02)]; kit.tiled(S(s, C[0], C[1], F[1], F[0]), 'teal', hint=(0, 1, .5), u=(1, 0, 0))
        kit.tiled(S(s, C[0], F[0], (c, low, Z1), A[1]), 'armor', hint=(-s, 0, 0)); kit.tiled(S(s, C[1], F[1], B[0], B[1]), 'armor', hint=(s, 0, 0))
        ex, ey = s * X, lambda z: np.interp(z, zs, [e[1] for e in edge[s]]) - .01
        kit.tiled([(s * w, top, zt - tuck), (ex, ey(zt - tuck), zt - tuck), (ex, ey(Z1), Z1), (s * w, front - .012, Z1)], 'armor', hint=(0, 1, 0), u=(1, 0, 0))
        # Side: an upper wall leaning in to an arm rest, then the lower wall down to the tread plate.
        rest, inner = -.57, .47
        for a, b in zip(range(6), range(1, 7)):
            za, zb_ = zs[a], zs[b]; kit.tiled([(ex, edge[s][a][1] - .005, za), (ex, edge[s][b][1] - .005, zb_), (s * (X - .03), rest, zb_), (s * (X - .03), rest, za)], 'teal', hint=(-s, .1, 0))
        kit.tiled([(s * (X - .03), rest, Z0), (s * (X - .03), rest, Z1), (s * inner, rest - .03, Z1), (s * inner, rest - .03, Z0)], 'armor', hint=(0, 1, 0))
        kit.tiled([(s * inner, rest - .03, Z0), (s * inner, rest - .03, Z1), (s * .40, FLOOR, Z1), (s * .40, FLOOR, Z0)], 'armor', hint=(-s, 0, 0))
        nw = (-s, .07, 0); wall = lambda y, z: (s * (X - .03 * (0 - y) / .5 - .002), y, z)
        b = kit.board(wall(-.405, .17), nw, k=1.25, w=154, h=102) if s > 0 else kit.board(wall(-.405, .17), nw, k=1.2, w=154, h=112, paint='teal'); radio(b) if s > 0 else fuses(b)
        b = kit.board((s * .52, rest - .012, .30), (-s * .25, 1, 0), up=(0, 0, 1), k=1.1); b.grab(0, 0, upright=True) if s > 0 else b.valve(0, 0, .62)
        bar = kit.edge([(s * (X - .03), rest, Z0), (s * (X - .03), rest, Z1), (s * inner, rest - .03, Z1), (s * inner, rest - .03, Z0)], np.array([-s * .22, .975, 0]), (-s, 0, 0), .006, 1.0); kit.rail(bar, np.array([-s * .22, .975, 0]), 1.0)
        kit.board(wall(-.245, -.14), nw, k=1.3).stencil(0, 0, 'NO STEP' if s > 0 else 'CAUTION HOT')
        kit.board(wall(-.36, -.14), nw, k=1.1).louvre(170, 110)
        kit.tiled(S(s, B[0], B[1], (X - .01, B[1][1], B[1][2]), (X - .002, ey(B[0][2]), B[0][2])), 'armor', hint=(0, .2, -1), u=(1, 0, 0))
        kit.tiled(S(s, A[1], B[1], (w, low - .05, Z1), (c, low - .05, Z1)), 'armor', hint=(0, -1, 0)); kit.tiled(S(s, B[1], (X - .01, B[1][1], B[1][2]), (X - .01, low - .05, Z1), (w, low - .05, Z1)), 'armor', hint=(0, -1, 0))
        # Knee panel, pedal.
        knee = S(s, (.13, low - .05, Z1), (X, low - .05, Z1), (X, FLOOR, Z1), (.13, FLOOR, Z1)); kit.tiled(knee, 'armor', hint=(0, 0, -1), u=(1, 0, 0))
        b = kit.board((s * .30, low - .17, Z1), (0, .12, -1), k=1.15, w=194 if s > 0 else 150, h=124 if s > 0 else 100, paint='teal'); engine(b) if s > 0 else b.louvre(150, 100)
        kit.tiled(S(s, (.20, -.90, .56), (.34, -.90, .56), (.34, -.985, .44), (.20, -.985, .44)), 'floor', hint=(0, 1, -1)); kit.face(S(s, (.20, -.90, .56), (.34, -.90, .56), (.34, -.985, .60), (.20, -.985, .60)), 'trim', hint=(0, 0, 1))
        kit.tiled(S(s, (.13, FLOOR, Z0), (.40, FLOOR, Z0), (.40, FLOOR, Z1), (.13, FLOOR, Z1)), 'floor', hint=(0, 1, 0))
    kit.tiled([(c, low, zb), (-c, low, zb), (-c, low - .05, Z1), (c, low - .05, Z1)], 'armor', hint=(0, -1, 0), u=(1, 0, 0))
    # Pedestal between the knees: name plate, keys, stick.
    h = .13; yz = [(low - .05, Z1), (-.66, .42), (-.72, -.10), (FLOOR, -.10)]
    for (y0, z0), (y1, z1) in zip(yz, yz[1:]): kit.tiled([(h, y0, z0), (-h, y0, z0), (-h, y1, z1), (h, y1, z1)], 'teal', hint=(0, .5, -.5), u=(1, 0, 0))
    for s in (1, -1): kit.tiled([(s * h, y, z) for y, z in [*yz, (FLOOR, Z1)]], 'armor', hint=(s, 0, 0))
    n = (0, .97, -.2); on = lambda z: (0, np.interp(z, (-.1, .42), (-.72, -.66)), z)
    a, b = (np.array([0, y, z]) for y, z in yz[:2]); m = np.cross([1., 0, 0], b - a); m = m if m[1] > 0 else -m; kit.board(a + (b - a) * .55, m, k=1.0).plaque(0, 0, 'GRIZZLY', 1.5); kit.board(on(.335), n, k=1.15, w=200, h=92).keys(-50, 4, 'oooaoooxooxa', 1.1).lamp(20, 20, 'green', 1.2).lamp(50, 20, 'amber', 1.2).toggle(20, -14, True, 1.2).toggle(50, -14, False, 1.2).knob(80, 0, 40, 22); kit.board(on(.14), n).stick(0, 0, 1.1)
    # Windscreen arch and roof rails; the gun passes 5 cm above them.
    arch = [(.560, edge[1][-1][1] + .006, .615), (.445, .215, .250), (-.445, .215, .250), (-.560, edge[-1][-1][1] + .006, .615)]
    frames.sweep(face, strips, arch, .024, .022, closed=False, pref=(0, .4, 1), fillet=.07, steps=4, tile=.2)
    for s, i in ((1, 1), (-1, 2)):
        knot = frames.corner(arch, i, closed=False, radius=.07); end = (s * .445, .215, -.30); frames.sweep(face, strips, [frames.inset(knot, end, .012), end], .020, .018, closed=False, pref=(0, 1, 0), fillet=0, tile=.2)
        frames.collar(face, strips, knot, frames.node_axis(arch, i, closed=False), .024, .022, (0, .4, 1), length=.05, grow=1.35)
        foot = np.array(arch[0 if s > 0 else 3]); up = np.array(arch[i]) - foot; up /= np.linalg.norm(up); frames.collar(face, strips, foot + up * .012, up, .024, .022, (0, .4, 1), length=.06, grow=1.6)
