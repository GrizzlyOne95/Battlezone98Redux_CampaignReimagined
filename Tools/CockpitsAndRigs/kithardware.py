"""Drop-in Hardware for cabins built from the modelled cockpit kits: same layouts, real parts instead of painted panels.

hardware(material, base, origin, R, charts, aspects) returns a KitHardware for a CONFIG whose material is a kit
material and the plain Hardware otherwise. A cassette becomes a housing in kit plate that carries the boards LAYOUT
names for it, packed in rows at one scale; frame sweeps and liners take their strips and plate from the kit sheet.
"""
import numpy as np
import combatcockpits as base_hw, cockpitframes as frames
import cockpitkit as ck
from kitcabins import caps

SIZE = dict(weapons=(194, 102), status=(194, 102), radio=(154, 102), engine=(194, 128), fuses=(154, 112), scope=(118, 118), caps=(196, 74), crt=(104, 88), keys=(76, 62), volts=(92, 92), press=(92, 92), louvre=(150, 90), nameplate=(196, 100))
# Boards per instrument cassette, in the order the cabin builder makes them (sign -1 = pilot's right comes first).
BANK = ('weapons', 'scope', 'status', 'volts', 'nameplate', 'press')
LAYOUT = {
    'avfigh': (BANK, ('caps', 'volts'), ('engine', 'fuses'), ('radio', 'louvre')),
    'avltnk': (('weapons', 'crt', 'status', 'volts', 'nameplate', 'press'), ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'volts')),
    'avhraz': (('status', 'scope', 'press'), ('engine', 'fuses'), ('weapons', 'crt', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'avwalk': (('status', 'crt', 'press'), ('engine', 'fuses'), ('weapons', 'scope', 'volts'), ('radio', 'louvre'), ('nameplate', 'keys')),
    'avrckt': (('engine', 'fuses'), ('radio', 'louvre', 'keys'), ('scope', 'status', 'press', 'nameplate'), ('weapons', 'caps', 'crt', 'volts', 'keys')),
    'svfigh': (BANK, ('engine', 'fuses'), ('radio', 'louvre')),
    'svltnk': (('weapons', 'status', 'volts', 'scope', 'press'), ('nameplate', 'engine'), ('fuses', 'volts'), ('radio', 'louvre')),
    'svwalk': (('status', 'press', 'volts'), ('engine',), ('weapons', 'scope'), ('radio', 'fuses'), ('nameplate', 'press')),
    'svhraz': (BANK, ('engine', 'fuses'), ('radio', 'louvre'), ('caps', 'press'))}
PLAQUE = {'svfigh': 'FLANKER', 'svltnk': 'CCA', 'svhraz': 'CCA', 'svwalk': 'GOLEM', 'avfigh': 'RAZOR', 'avltnk': 'WOLVERINE', 'avhraz': 'NSDF', 'avrckt': 'NSDF', 'avwalk': 'SASQUATCH'}
KITS = {v: k for k, v in ck.MATERIAL.items()}
CREAM = ('svfigh', 'svltnk', 'svwalk')      # cream enamel cabins with a blue-grey lower liner


def is_cca(base): return base.startswith('sv')


def fill(kit, name, c, n, up, k, base):
    w, h = SIZE[name]
    if name in ('weapons', 'status', 'radio', 'engine', 'fuses'): getattr(ck, name)(kit.board(c, n, up, k, w, h, 'teal' if name == 'engine' else 'cream')); return
    b = kit.board(c, n, up, k)
    if name == 'scope': b.scope(0, 0, 104)
    elif name == 'caps': caps(b, 1.)
    elif name == 'nameplate': caps(kit.board(np.asarray(c) + np.asarray(up) * .012 * k, n, up, k)); b.plaque(0, -38, PLAQUE[base], 1.15)
    elif name == 'crt': b.crt(0, 0, 'nav')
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
    for rows in splits(list(names)):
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

    def __init__(self, base, material, origin, R, charts, aspects=None):
        super().__init__(origin, R, charts, aspects); self.base = base; self.kit = ck.Kit(KITS[material]); self.lining = False; self.cream = base in CREAM; self.plate = 'armor' if self.cream else self.plate; self.boards = iter(LAYOUT.get(base, ())); r = self.kit.meta['rects']
        self.strips = dict(charts, frame=r['frame'], armor=r['body'], trim=r['trim'])

    def sweep_charts(self): return self.strips
    def part(self): return self.kit.rows(self.origin, self.R)

    def surface(self, p, chart, hint):
        """plate for one flat face: metric cells on anything board-sized, a strip on edges"""
        p = np.asarray(p, float); hint = -p.mean(0) if hint is None else np.asarray(hint, float); e = np.linalg.norm(np.roll(p, -1, 0) - p, axis=1)
        if chart == 'frame' and e.max() > .5: chart = 'armor'      # the screws of the frame strip smear on long rails
        if chart == 'frame' or np.sort(e)[0] < .05 or e.min() * e.max() < .006: return self.kit.face(p, dict(frame='frame', armor='body').get(chart, 'trim'), hint)
        n = np.cross(p[1] - p[0], p[2] - p[0]); n /= np.linalg.norm(n); n = n if n @ hint >= 0 else -n; part = 'teal' if chart == 'armor' and not self.cream else 'armor'
        if self.lining: part = 'floor' if n[1] > .85 and p[:, 1].mean() < -.7 else 'teal' if abs(n[0]) > .8 or is_cca(self.base) else 'armor'
        self.kit.tiled(p, part, hint)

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
            while k < .72 and len(names) > 1: names.pop(); k, spots = pack(poly, names)
            for name, x, y in spots: at = fc + (r * x + u * y) * .001; fill(self.kit, name, at, n, u, k, self.base); placed.append(name)
            self.scale = k
        self.panels.append(dict(chart=chart, points=p.tolist(), depth=depth, section=section, boards=placed, scale=round(float(k), 3) if kits else None))


def hardware(material, base, origin, R, charts, aspects=None):
    return KitHardware(base, material, origin, R, charts, aspects) if material in KITS else base_hw.Hardware(origin, R, charts, aspects)
