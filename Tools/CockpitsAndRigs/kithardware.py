"""Drop-in Hardware for cabins built from the modelled cockpit kits: same layouts, real parts instead of painted panels.

hardware(material, base, origin, R, charts, aspects) returns a KitHardware for a CONFIG whose material is a kit
material and the plain Hardware otherwise. A cassette becomes a housing in kit plate that carries the boards LAYOUT
names for it, packed in rows at one scale; frame sweeps and liners take their strips and plate from the kit sheet.
"""
import numpy as np
import combatcockpits as base_hw, cockpitframes as frames
import cockpitkit as ck
from kitcabins import caps

SIZE = dict(weapons=(194, 102), status=(194, 102), radio=(154, 102), engine=(194, 128), fuses=(154, 112), scope=(118, 118), caps=(196, 74), crt=(104, 88), systems=(104, 88), keys=(76, 62), volts=(92, 92), press=(92, 92), louvre=(150, 90), nameplate=(196, 100))
# Boards per instrument cassette, in the order the cabin builder makes them (sign -1 = pilot's right comes first).
WIDE = ('weapons', 'scope', 'status', '|', 'crt', 'nameplate', 'systems')
BANK = ('weapons', 'scope', 'status', 'volts', 'nameplate', 'press')
LAYOUT = {
    'cvmru': (('engine', 'scope', 'status', '|', 'radio', 'nameplate', 'fuses'),),
    'cvtnk': (('weapons', 'nameplate'), ('status', 'radio'), ('scope',)),
    'avfigh': (BANK, ('caps', 'volts'), ('engine', 'fuses'), ('radio', 'louvre')),
    'avltnk': (('weapons', 'crt', 'status', 'volts', 'nameplate', 'press'), ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'volts')),
    'avhraz': (('status', 'scope', 'press'), ('engine', 'fuses'), ('weapons', 'crt', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'avwalk': (('status', 'crt', 'press'), ('engine', 'fuses'), ('weapons', 'scope', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'avrckt': (('engine', 'fuses'), ('radio', 'louvre', 'keys'), ('scope', 'status', 'press', 'nameplate'), ('weapons', 'caps', 'crt', 'volts', 'keys')),
    'bvraz': (BANK, ('caps', 'volts'), ('engine', 'fuses'), ('radio', 'louvre')),
    'bvltnk': (('weapons', 'scope', 'status', 'volts', 'nameplate', 'press'), ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'volts')),
    'bvhraz': (('status', 'scope', 'press'), ('engine', 'fuses'), ('weapons', 'nameplate', 'volts'), ('radio', 'louvre'), ('caps', 'press')),
    'bvwalk': (('status', 'nameplate', 'press'), ('engine', 'fuses'), ('weapons', 'scope', 'volts'), ('radio', 'louvre'), ('caps', 'volts')),
    'bvrdev': (BANK, ('radio', 'louvre'), ('engine', 'fuses')),
    'cvfigh': (WIDE, ('engine', 'fuses'), ('radio', 'louvre')),
    'cvhraz': (WIDE, ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'keys')),
    'cvhtnk': (WIDE, ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'keys'), ('fuses',)),
    'cvltnk': (('status', 'press', 'volts'), ('engine', 'fuses'), ('weapons', 'scope'), ('radio', 'louvre')),
    'cvwalk': (('status', 'crt', 'press'), ('engine', 'fuses'), ('weapons', 'scope', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'cvrckt': (('status', 'crt', 'press'), ('engine', 'fuses'), ('weapons', 'scope', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'cvturr': (('status', 'crt', 'engine', 'press'), ('weapons', 'scope', 'radio', 'volts'), ('nameplate', 'keys')),
    'svfigh': (BANK, ('engine', 'fuses'), ('radio', 'louvre')),
    'svltnk': (('weapons', 'status', 'volts', 'scope', 'press'), ('nameplate', 'engine'), ('fuses', 'volts'), ('radio', 'louvre')),
    'svwalk': (('status', 'press', 'volts'), ('engine',), ('weapons', 'scope'), ('radio', 'fuses'), ('nameplate', 'press')),
    'svhraz': (BANK, ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'press'))}
# Names from the game's vehicle lists (*.vxt: avltnk is the Bobcat, avrckt the Wolverine), else the class or the faction.
PLAQUE = {'svfigh': 'FLANKER', 'svltnk': 'CCA', 'svhraz': 'CCA', 'svwalk': 'GOLEM', 'avfigh': 'RAZOR', 'avltnk': 'BOBCAT', 'avhraz': 'NSDF', 'avrckt': 'WOLVERINE', 'avwalk': 'SASQUATCH',
    **dict.fromkeys(('bvraz', 'bvltnk', 'bvhraz', 'bvwalk', 'bvrdev'), 'BLACK DOG'),
    'cvfigh': 'FIGHTER', 'cvhraz': 'BOMBER', 'cvltnk': 'LIGHT TANK', 'cvtnk': 'TANK', 'cvhtnk': 'HEAVY TANK', 'cvrckt': 'ROCKET TANK', 'cvturr': 'TURRET', 'cvwalk': 'WALKER', 'cvmru': 'REPAIR'}
# The unit's hardpoints in ODF order (weaponHard1..4: GC cannon, GR rocket, GM mortar, GS special): one key and switch each on the weapons board.
HARD = {'avfigh': 'CCRS', 'avltnk': 'CRS', 'avhraz': 'CRR', 'avwalk': 'CCM', 'avrckt': 'RRMS', 'avtank': 'CCSM', 'svfigh': 'CCRS', 'svltnk': 'CMRS', 'svhraz': 'CRR', 'svwalk': 'CCM', 'svtank': 'CCMS',
    'bvraz': 'CCR', 'bvltnk': 'CRS', 'bvhraz': 'CMRS', 'bvwalk': 'CC', 'bvrdev': 'CRSM', 'bvtank': 'CCMS', 'cvfigh': 'CCS', 'cvhraz': 'RR', 'cvltnk': 'CMRS', 'cvtnk': 'CCS', 'cvhtnk': 'CCMS', 'cvrckt': 'RRMS', 'cvturr': 'CCCC', 'cvwalk': 'CCM'}
KITS = {v: k for k, v in ck.MATERIAL.items()}
CREAM = ('svfigh', 'svltnk', 'svwalk')      # cream enamel cabins with a blue-grey lower liner


def is_cca(base): return base.startswith('sv')
def is_cra(base): return base.startswith('cv')      # olive plate throughout, lacquer red housings, yellow frames


def fill(kit, name, c, n, up, k, base):
    w, h = SIZE[name]
    if name == 'weapons': ck.weapons(kit.board(c, n, up, k, w, h, 'cream'), HARD[base]); return
    if name in ('status', 'radio', 'engine', 'fuses'): getattr(ck, name)(kit.board(c, n, up, k, w, h, 'teal' if name == 'engine' else 'cream')); return
    b = kit.board(c, n, up, k)
    if name == 'scope': b.scope(0, 0, 104)
    elif name == 'caps': caps(b, HARD.get(base, ''))
    elif name == 'nameplate': caps(kit.board(np.asarray(c) + np.asarray(up) * .012 * k, n, up, k), HARD.get(base, '')); b.plaque(0, -38, PLAQUE[base], 1.15)
    elif name in ('crt', 'systems'): b.crt(0, 0, 'nav' if name == 'crt' else 'sys')
    elif name == 'keys': b.keys(0, 0)
    elif name == 'louvre': b.louvre(w - 10, h - 10)
    else: b.mounted(0, 0, 78, *(('VOLTS', 27) if name == 'volts' else ('PRESS', 33)))


def splits(items):
    """every way to break a list into consecutive rows"""
    for cut in range(1 << (len(items) - 1)):
        rows = [[items[0]]]
        for i, it in enumerate(items[1:]):
            if cut >> i & 1: rows.append([it])
            else: rows[-1].append(it)
        yield rows


def pack(poly, names, gap=9., most=1.6):
    """largest common scale (and mm positions) that keeps the boards inside a convex polygon given in mm, counter-clockwise or not"""
    q = np.asarray(poly, float); c = q.mean(0); e = np.roll(q, -1, 0) - q; m = np.c_[-e[:, 1], e[:, 0]]; m /= np.linalg.norm(m, axis=1)[:, None]; m *= np.sign(((c - q) * m).sum(1))[:, None]; best = (0, None)
    fixed = [r.split() for r in ' '.join(names).split('|')] if '|' in names else None      # '|' in a layout forces the row break there
    if fixed: most = 2.1
    for rows in [fixed] if fixed else splits(list(names)):
        H = sum(max(SIZE[n][1] for n in r) for r in rows) + gap * (len(rows) - 1); y = H / 2; spots = []
        for r in rows:
            h = max(SIZE[n][1] for n in r); x = -(sum(SIZE[n][0] for n in r) + gap * (len(r) - 1)) / 2
            for n in r: spots.append((n, x + SIZE[n][0] / 2, y - h / 2)); x += SIZE[n][0] + gap
            y -= h + gap
        P = np.array([(x + sx * SIZE[n][0] / 2, y + sy * SIZE[n][1] / 2) for n, x, y in spots for sx in (-1, 1) for sy in (-1, 1)])
        for shift in np.linspace(-.25, .25, 21):      # slide the block along the up axis: tapered housings are wider at the top
            o = c + np.array([0, shift * np.ptp(q[:, 1])]); room = ((o - q) * m).sum(1)
            if room.min() <= 0: continue
            need = -(P @ m.T).min(0); k = min(most, (room / np.maximum(need, 1e-9)).min() * .97)
            if k > best[0] + 1e-6: best = (k, [(n, *(o + np.array([x, y]) * k)) for n, x, y in spots])
    return best


class KitHardware(base_hw.Hardware):
    plate = 'teal'      # housing fronts
    least, size = .72, 1.      # smallest board scale before a board is dropped; size of the wall fittings

    def __init__(self, base, material, origin, R, charts, aspects=None):
        super().__init__(origin, R, charts, aspects); self.base = base; self.kit = ck.Kit(KITS[material]); self.lining = False; self.cream = base in CREAM; self.plate = 'armor' if self.cream else self.plate; self.boards = iter(LAYOUT.get(base, ())); r = self.kit.meta['rects']
        self.strips = dict(charts, frame=r['frame'], armor=r['body'], trim=r['trim']); self.walls, self.dressed = [], None

    def sweep_charts(self): return self.strips
    def dress(self):
        if self.dressed is None: self.dressed = dress(self.kit, self.walls, self.size)
    def part(self):
        self.dress(); return self.kit.rows(self.origin, self.R)

    def surface(self, p, chart, hint):
        """plate for one flat face: metric cells on anything board-sized, a strip on edges"""
        p = np.asarray(p, float); hint = -p.mean(0) if hint is None else np.asarray(hint, float); e = np.linalg.norm(np.roll(p, -1, 0) - p, axis=1)
        if chart == 'frame' and e.max() > .5: chart = 'armor'      # the screws of the frame strip smear on long rails
        if chart == 'frame' or np.sort(e)[0] < .05 or e.min() * e.max() < .006: return self.kit.face(p, dict(frame='frame', armor='body').get(chart, 'trim'), hint)
        n = np.cross(p[1] - p[0], p[2] - p[0]); n /= np.linalg.norm(n); n = n if n @ hint >= 0 else -n; part = 'teal' if chart == 'armor' and not self.cream and not is_cra(self.base) else 'armor'
        if self.lining: part = 'floor' if n[1] > .85 and p[:, 1].mean() < -.7 else 'armor' if is_cra(self.base) else 'teal' if abs(n[0]) > .8 or is_cca(self.base) else 'armor'
        self.kit.tiled(p, part, hint)
        if self.lining and part != 'floor' and abs(n[1]) < .75: self.walls.append(dict(p=p, n=n, rail=True, busy=[]))

    def face(self, points, chart='trim', hint=None, uvs=None):
        super().face(points, chart, hint, uvs)      # the plain rows stay as the record the closure proofs read
        if uvs is None or self.lining or chart not in ('frame', 'armor', 'trim'): return self.surface(points, chart, hint)
        q = np.asarray(points, float); n = np.cross(q[1] - q[0], q[2] - q[0]); n /= np.linalg.norm(n); t = np.asarray(uvs, float)
        if n @ (-q.mean(0) if hint is None else np.asarray(hint, float)) < 0: q, n, t = q[::-1], -n, t[::-1]
        self.kit.fan(q, n, t)

    def enclosure(self, cfg):
        self.lining = True
        try: return super().enclosure(cfg)
        finally: self.lining = False

    def cassette(self, p, chart='console', depth=.035, section=None):
        p = np.array(p, float); c = p.mean(0); n = np.linalg.svd(p - c)[2][-1]; p -= ((p - c) @ n)[:, None] * n
        if n @ -c < 0: n = -n
        front = c + (p - c) * .95 + n * depth
        for i in range(4): j = (i + 1) % 4; q = [p[i], p[j], front[j], front[i]]; self.face(q, 'armor', np.mean(q, 0) - c - n * depth / 2)
        self.kit.tiled(p, 'armor', -n)
        up = np.array([0, 1., 0]) if abs(n[1]) < .97 else np.array([0, 0, 1.]); e = p[1] - p[0]; g = p[2] - p[1]; r = np.cross(up, n)
        r = max((e, g), key=lambda v: abs(v @ r) / np.linalg.norm(v)) * 1.; r *= np.sign(r @ np.cross(up, n)); r /= np.linalg.norm(r); u = np.cross(n, r)
        kits = () if chart == 'armor' else next(self.boards, ())
        self.kit.tiled(front, ('floor' if n[1] > .85 else 'armor') if chart == 'armor' else self.plate, n, u=r, anchor=front.mean(0))
        frames.sweep(self.face, self.sweep_charts(), list(front), .010, .010, closed=True, pref=n, fillet=.012, frame='frame', body='frame')
        placed = []; fc = front.mean(0)
        if kits:
            poly = np.c_[(front - fc) @ r, (front - fc) @ u] * 1000; poly = poly.mean(0) + (poly - poly.mean(0)) * .95; names = list(kits); k, spots = pack(poly, names)
            while k < self.least and len(names) > 1: names.pop(); k, spots = pack(poly, names)
            bar = self.kit.edge(front, n, -u, .022, .9)      # the faction's hazard rail along the lower edge, where the boards leave room for it
            if bar is not None:
                w = u - n * (u @ n); lim = max((q - fc) @ w for q in bar) * 1000 + 4; low = ck.clip(poly, 1, lim, 1); kk, ss = pack(low, names) if len(low) else (0, None)
                if kk >= .86 * k: k, spots = kk, ss; self.kit.rail(bar, n, .9)
                else: bar = None
            for name, x, y in spots: at = fc + (r * x + u * y) * .001; fill(self.kit, name, at, n, u, k, self.base); placed.append(name)
            self.scale = k; self.walls.append(dict(p=front, n=n, rail=False, bar=bar, busy=[(fc + (r * x + u * y) * .001, .5 * float(np.hypot(*SIZE[name])) * k * .001) for name, x, y in spots]))
        self.panels.append(dict(chart=chart, points=p.tolist(), depth=depth, section=section, boards=placed, scale=round(float(k), 3) if kits else None))


def dress(kit, walls, size=1.):
    """hull markings and small fittings for whatever wall the pilot can still see bare: a hazard rail under each side sill, the insignia hatch, stencil plates and a grab handle per side, or one hatch ahead.
    The eye is the origin; a spot counts only when straight lines from it reach the whole item past everything built so far. Returns what was fitted."""
    def scan(): T = np.concatenate([np.asarray(q, float).reshape(-1, 3, 3) for q in kit.P]); e1 = T[:, 1] - T[:, 0]; return e1, T[:, 2] - T[:, 0], -T[:, 0], np.cross(-T[:, 0], e1)
    rays0 = [scan()]; hot, done, rails = [], [], []      # new geometry is appended, so the indices in hot stay good

    def seen(points):
        def hit(d, e1, e2, s, qv):
            h = np.cross(d, e2); a = (e1 * h).sum(1); ok = abs(a) > 1e-12; f = np.where(ok, 1 / np.where(ok, a, 1), 0); u = f * (s * h).sum(1); v = f * (qv @ d); t = f * (e2 * qv).sum(1)
            return ok & (u > 0) & (v > 0) & (u + v < 1) & (t > 1e-3) & (t < .985)
        near = [q[hot] for q in rays0[0]]      # what blocked the last spots mostly blocks the next one too
        if hot and any(hit(d, *near).any() for d in points): return False
        for d in points:
            m = np.flatnonzero(hit(d, *rays0[0]))
            if len(m): hot.extend(int(i) for i in m if i not in hot); del hot[:-60]; return False
        return True
    along = lambda bar, r: [bar[np.argmin(bar @ r)] + (bar[np.argmax(bar @ r)] - bar[np.argmin(bar @ r)]) * i / 40 for i in range(41)]
    for w in walls:
        p, n = w['p'], w['n']; w['up'] = up = ck.unit(np.array([0, 1., 0]) - n * n[1]); w['r'] = r = np.cross(up, n); c = p.mean(0); q = np.c_[(p - c) @ r, (p - c) @ up]; e = np.roll(q, -1, 0) - q; z = np.cross(np.c_[e, 0 * e[:, 0]], np.c_[np.roll(e, -1, 0), 0 * e[:, 0]])[:, 2]
        if (z < 0).sum() > (z > 0).sum(): q = q[::-1]; e = np.roll(q, -1, 0) - q; z = -z
        m = np.c_[-e[:, 1], e[:, 0]]; m = m / np.maximum(np.linalg.norm(m, axis=1), 1e-9)[:, None]; w.update(c=c, q=q, m=m, convex=bool((z > -1e-7).all()))
        if w.get('bar') is not None: rails += along(w['bar'], r)
        if w['rail'] and abs(n[0]) > .5:
            for inset in (.014, .03, .046, .062):
                bar = kit.edge(p, n, up, inset, 1.25 * size, .35)
                if bar is not None and np.ptp(bar @ r) > .15 and seen([bar.mean(0) + (b - bar.mean(0)) * .7 for b in bar]): kit.rail(bar, n, 1.25 * size); w['busy'].append(('below', min((b - c) @ up for b in bar))); done.append('rail'); rails += along(bar, r); break

    def fit(name, W, H, sizes, side):
        """the best visible spot for a plate of W x H mm: big, near, square to the eye, and inside the view of a pilot glancing at the instruments"""
        spots, P = [], np.array(rails).reshape(-1, 3)
        for k in np.array(sizes) * size:
            hw, hh = W * k / 2000, H * k / 2000; g = np.array([(a * hw, b * hh) for a in (-1, 0, 1) for b in (-1, 0, 1)])
            for i, w in enumerate(walls):
                lo, hi = w['q'].min(0) + (hw, hh), w['q'].max(0) - (hw, hh)
                if not w['convex'] or (lo > hi).any() or (name == 'hatch' and w.get('hatch')): continue
                xs, ys = np.arange(lo[0], hi[0] + 1e-9, .02), np.arange(lo[1], hi[1] + 1e-9, .02); X, Y = (v.ravel() for v in np.meshgrid(xs, ys, indexing='ij'))
                A = w['c'] + X[:, None] * w['r'] + Y[:, None] * w['up']; D = np.linalg.norm(A, axis=1); e_ = 1e-9      # the cheap tests for the whole grid first, a hair loose; the exact ones follow
                ok = (A[:, 2] > .08 - e_) & (-(A @ w['n']) / D > .30 - e_) & (A[:, 1] / D > -.80 - e_) & ((A[:, 0] * side > .12 * size - e_) if side else (abs(A[:, 0]) < .10 * size + e_))
                for x, y in zip(X[ok], Y[ok]):
                    cs = g + (x, y)
                    if ((cs[:, None] - w['q'][None]) * w['m'][None]).sum(2).min() < .012: continue
                    at = w['c'] + w['r'] * x + w['up'] * y; d = np.linalg.norm(at); face = -(at @ w['n']) / d
                    if at[2] < .08 or (side and at[0] * side < .12 * size) or (not side and abs(at[0]) > .10 * size) or face < .30 or at[1] / d < -.80: continue
                    if any(y + hh > b[1] - .006 if isinstance(b[0], str) else np.linalg.norm(at - b[0]) < b[1] + np.hypot(hw, hh) * .85 for b in w['busy']): continue
                    if len(P) and ((abs((P - at) @ w['r']) < hw + .01) & (abs((P - at) @ w['up']) < hh + .036) & (abs((P - at) @ w['n']) < .04)).any(): continue
                    ahead_ = at / d; h = ck.unit(np.cross([0, 1., 0], ahead_)); v = np.cross(ahead_, h)
                    if abs(w['r'] @ v) > .5 * abs(w['r'] @ h): continue      # would read tilted more than 27 degrees
                    full = np.array([w['c'] + w['r'] * a + w['up'] * b for a, b in cs]); ahead = full @ [0, -.5, .866]; view = (ahead > .05).all() and (abs(full[:, 0]) < .72 * ahead).all() and (abs(full @ [0, .866, .5]) < .42 * ahead).all()
                    spots.append((face * k * k / d ** 2 * (4. if view else 1.), i, k, at, full))
        for score, i, k, at, full in sorted(spots, key=lambda q: (-round(q[0], 6), q[1], tuple(np.round(q[3], 5)))):
            if not seen(full): continue
            w = walls[i]; w['busy'].append((at, np.hypot(W, H) * k * .000425)); b = kit.board(at, w['n'], w['up'], k); (b.grab(0, 0) if name == 'grab' else b.put(name)); done.append(name); w['hatch'] = w.get('hatch') or name == 'hatch'; rays0[0] = scan(); return True
        return False
    sw = lambda t: float(np.ptp(kit.LOW['stencil_' + t][0][..., 0]))
    if not [fit('hatch', 160, 110, (1.7, 1.4, 1.15, .95, .8), side) for side in (1, -1)].count(True): fit('hatch', 160, 110, (1.1, .9, .75), 0)      # one each side, or one ahead: three in a row is too many
    for side, names in ((1, ('CAUTION HOT', 'NO STEP')), (-1, ('PULL TO OPEN', 'DANGER'))):
        fit('grab', 98, 60, (1.3, 1.1), side)
        for t in names: fit('stencil_' + t, sw(t), 19, (1.3, 1.1, .9), side)
    return done


def hardware(material, base, origin, R, charts, aspects=None):
    return KitHardware(base, material, origin, R, charts, aspects) if material in KITS else base_hw.Hardware(origin, R, charts, aspects)
