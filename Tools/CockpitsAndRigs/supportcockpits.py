"""Cabins for the support units (rocket tanks, howitzers, turrets, APCs, tugs, minelayers, scavengers, repair units) and svsav.

One CONFIG entry per unit: the canopy (rim + struts), the instrument housings with their kit boards, and the unit's own
hull seen past them. Everything is in metres round the unchanged pilot's eye: x sideways, y up, z ahead. Points given
for x > 0 are mirrored. The hull is never remodelled: hull_view() keeps the triangles of the shipped exterior the pilot
can see (parts rigid with the eye) and every part that moves on its own as a whole piece on its own bone.
"""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from collections import defaultdict
import numpy as np
import reddevilcockpit as shared
import combatcockpits as hardware
import tankcockpits as tank
import kithardware
import cockpitglass as cg
import eyeoverrides
import weaponrigs

MATERIAL = dict(nsdf='CRV/NSDFCockpitKit', cca='CRV/CCACockpitKit', cra='CRV/CRACockpitKit', bdog='CRV/BlackDogCockpitKit')
TABLE = ('avartl', 'bvartl', 'svartl', 'avturr', 'svturr', 'bvturr')      # the engine draws <base>_c.mesh for these
MOVING = (65, 66, 67, 68)      # VDF classes the engine turns by itself: turret, rotor, nacelle, fin


# ---------------------------------------------------------------- housings: (quad for x > 0 or centred, boards, chart, depth)
def wide(boards, w=.50, y=-.47, z=1.02, w2=None, y2=-.74, z2=.72, depth=.030):
    w2 = w * .92 if w2 is None else w2
    return dict(quad=[(-w, y, z), (w, y, z), (w2, y2, z2), (-w2, y2, z2)], boards=[boards], depth=depth)
def pair(right, left, x0=.14, x1=.62, y=-.48, z=1.10, x0b=None, x1b=None, y2=-.74, z2=.78, dz=0., depth=.030):
    """two housings beside a keel; dz pulls the outer edges towards the pilot"""
    x0b = x0 if x0b is None else x0b; x1b = x1 * .93 if x1b is None else x1b
    return dict(quad=[(x0, y, z), (x1, y, z - dz), (x1b, y2, z2 - dz), (x0b, y2, z2)], boards=[right, left], depth=depth)
def wing(right, left, w=.78, y=-.50, z=.74, y2=-.77, back=-.10, depth=.026):
    return dict(quad=[(w * .80, y, z), (w * .97, y + .01, back + .12), (w * .89, y2, back - .06), (w * .66, y2 - .03, z - .22)], boards=[right, left], depth=depth)
def keel(boards, w=.15, y=-.75, z=.76, y2=-.94, z2=.30, depth=.022):
    return dict(quad=[(-w, y, z), (w, y, z), (w, y2, z2), (-w, y2, z2)], boards=[boards], depth=depth)
def over(boards, w=.40, y=.40, z=.92, w2=None, y2=.58, z2=.52, depth=.026):
    w2 = w * 1.05 if w2 is None else w2
    return dict(quad=[(-w, y, z), (w, y, z), (w2, y2, z2), (-w2, y2, z2)], boards=[boards], depth=depth)
def cheeks(right, left, x=.52, y=.36, z=.86, x2=.80, y2=.12, z2=.60, h=.20, depth=.024):
    """small housings on the canopy shoulders"""
    return dict(quad=[(x, y, z), (x2, y2, z2), (x2 * 1.02, y2 + h, z2 - .16), (x * 1.02, y + h, z - .16)], boards=[right, left], depth=depth)


# ---------------------------------------------------------------- canopies: (rim half from the bottom centre up, strut halves, centre struts)
# w, lip, z: sill half-width, height, distance; top, w2, z2: header height, half-width, distance; roof: cabin roof
def cage(w, lip, z, top, w2, z2, roof):
    """trapezoid windscreen, header bar, side rails back over the pilot"""
    return [(w * .80, lip, z), (w, lip + .06, z - .16), (w2, top, z2)], [[(w2, top, z2), (w * .92, roof, .12)], [(w * .80, lip, z), (w2 * .96, top, z2)]], []
def vee(w, lip, z, top, w2, z2, roof):
    """tall narrow screen between two long diagonal struts"""
    return [(w * .42, lip, z), (w * .30, top, z2)], [[(w * 1.02, lip + .01, z * .42), (w * .30, top, z2)], [(w * .42, lip, z), (w * 1.02, lip + .01, z * .42)]], []
def visor(w, lip, z, top, w2, z2, roof):
    """wide armoured slit with canted corner posts"""
    return [(w * .62, lip, z), (w, lip + .05, z * .62), (w * 1.02, top - .02, z2 * .62), (w2, top, z2)], [[(w * .62, lip, z), (w2, top, z2)], [(w2, top, z2), (w2 * 1.05, roof, .10)]], []
def bubble(w, lip, z, top, w2, z2, roof):
    """round nose glass on two bent ribs"""
    m = (w * .74, (lip + top) * .5 + .02, (z + z2) * .5 + .02)
    return [(0, lip - .02, z + .10), (w * .56, lip, z), (w, lip + .12, z * .60), (w * 1.02, top - .06, z * .46), (w2, top, z2)], [[(w * .56, lip, z), m, (w2, top, z2)], [m, (w * 1.06, m[1] - .02, -.25)], [(w2, top, z2), (w2 * 1.1, roof, .08)]], []
def bay(w, lip, z, top, w2, z2, roof):
    """upright box window with corner posts and side lights"""
    return [(w * .92, lip, z), (w2 * .92, top, z2)], [[(w * .92, lip, z), (w * 1.05, lip, z * .15)], [(w2 * .92, top, z2), (w * 1.05, top + .04, z2 * .15)]], []
def prow(w, lip, z, top, w2, z2, roof):
    """pointed screen: the lower rail runs forward to a nose node, two raked posts carry a short header"""
    return [(0, lip - .05, z + .24), (w * .70, lip, z + .02), (w * 1.04, lip + .16, z * .52), (w2, top, z2)], [[(w * .70, lip, z + .02), (w2, top, z2)], [(w2, top, z2), (w * .80, roof, .05)], [(w * 1.04, lip + .16, z * .52), (w * 1.06, lip + .06, -.20)]], []


def seat(q, width, lip, front, back):
    """a housing below the sill moves back, down and inward until it stands clear of the front wall, the sill and the side walls"""
    p = np.array(q['quad'], float)
    if p[:, 1].max() > 0: return q
    p[:, 2] -= max(0, p[:, 2].max() + .035 - front); p[:, 1] -= max(0, p[:, 1].max() + .02 - lip)
    if len(q['boards']) == 2: p[:, 0] -= max(0, (solid(p, q['depth'])[0][:, 0] - wall(solid(p, q['depth'])[0], width, lip, front, back)).max() + .005)
    return dict(q, quad=[tuple(v) for v in p.round(4).tolist()])


def wall(p, w, lip, front, back):
    """half width of the inner shell at each point"""
    return np.interp(p[:, 2], [back, .15, front], [w * 1.08, w * 1.03, w]) * np.interp(-p[:, 1], [-lip, .98 * .72, .98], [1, .98, .66])


def solid(quad, depth):
    """the eight corners of a housing and its facing normal, as KitHardware.cassette builds it"""
    p = np.array(quad, float); c = p.mean(0); n = np.linalg.svd(p - c)[2][-1]; p = p - ((p - c) @ n)[:, None] * n; n = n if n @ -c >= 0 else -n
    return np.r_[p, c + (p - c) * .95 + n * depth], n


def clashes(cfg, slack=.005):
    """housings that go through the front wall, the side walls, the sill, the floor or each other: [(what, metres)]"""
    w, lip, front, back = (cfg[k] for k in ('width', 'lip', 'front', 'back')); jobs, out = [], []
    for q in cfg['housings']: jobs += [(b[0], *solid(mirror(q['quad'], s), q['depth'])) for s, b in zip((1,) if len(q['boards']) == 1 else (-1, 1), q['boards'])]
    for name, p, _ in jobs:
        if p[:, 1].max() > 0: continue      # overhead
        out += [(name + ' ' + k, round(float(v), 3)) for k, v in (('front', p[:, 2].max() - front), ('side', (abs(p[:, 0]) - wall(p, w, lip, front, back)).max()), ('sill', p[:, 1].max() - lip), ('floor', -.98 - p[:, 1].min())) if v > slack]
    for i, (a, p, n) in enumerate(jobs):
        for b, q, m in jobs[:i]:      # separating axes of two convex boxes
            ep, eq = [p[(k + 1) % 4] - p[k] for k in range(4)] + [n], [q[(k + 1) % 4] - q[k] for k in range(4)] + [m]
            axes = [n, m] + [np.cross(e, n) for e in ep[:4]] + [np.cross(e, m) for e in eq[:4]] + [np.cross(e, f) for e in ep for f in eq]; axes = [x / np.linalg.norm(x) for x in axes if np.linalg.norm(x) > 1e-6]
            v = min(min((p @ x).max() - (q @ x).min(), (q @ x).max() - (p @ x).min()) for x in axes)
            if v > slack: out.append((a + ' x ' + b, round(float(v), 3)))
    return out


def unit(faction, plaque, hard, shape, dims, housings, **k):
    """dims: width, lip, front, roof, header half-width, header z, header elevation in degrees (0: up at the roof)"""
    w, lip, front, roof, w2, z2, el = dims; top = z2 * np.tan(np.radians(el)) if el else roof
    return dict(dict(faction=faction, plaque=plaque, hard=hard, canopy=shape(w, lip, front, top, w2, z2, roof), housings=[seat(q, w, lip, front, -.60) for q in housings], width=w, lip=lip, front=front, roof=roof, back=-.60, tube=.032, role='support', drop=(), bones=(), nobones=()), **k)


N, C, R, B = 'nsdf', 'cca', 'cra', 'bdog'
# The NSDF and Black Dog turret guns end 60 degrees left of the gunner, off the screen: in the cabin only, the plain tube of each barrel (vehicle z, metres) is
# longer so the muzzles and their recoil show at the left (user, 2026-12-25). The ODF's cockpitFlashOffset<N> moves the flash by the same distance.
LONG_BARRELS = dict(parts=('de11blc', 'de11bld', 'de11ble', 'de11blf'), tube=(.650, .9355), add=2.28, tiles=5)
CONFIG = {
    # rocket tanks
    'bvrckt': unit(B, 'WOLVERINE', 'RRSM', cage, (.82, -.56, 1.08, .50, .50, .92, 22), [pair(('status', 'volts'), ('scope', 'nameplate'), x0=.29, x1=.74, y=-0.58), wide(('weapons', 'caps'), w=.26, y=-0.62, z=0.98, y2=-.78, z2=.72), wing(('engine', 'fuses'), ('radio', 'louvre'), w=.82)]),
    'svrckt': unit(C, 'TUSKER', 'RRMS', prow, (.80, -.44, 1.10, .48, .40, .88, 23), [wide(('scope', 'weapons', 'status', 'press'), w=.54, y=-.46, z=1.04), wing(('engine', 'volts'), ('fuses', 'radio')), keel(('nameplate',))], nobones=('srt11bda',)),
    # howitzers: tall gun-layer's glass, sight and range instruments first
    'avartl': unit(N, 'HOWITZER', 'MMMM', bay, (.80, -.50, 1.05, .54, .62, .92, 24), [wide(('weapons', 'scope', 'nameplate', 'systems'), w=.60, y=-.53, z=1.00), wing(('engine', 'fuses'), ('radio', 'volts')), keel(('caps',))], nobones=('aar11ty1',)),
    'svartl': unit(C, 'HOWITZER', 'M', vee, (.78, -.48, 1.15, .58, .60, .62, 0), [pair(('weapons', 'press'), ('scope', 'nameplate'), x0=.10, x1=.44, y=-.52, z=1.06), wing(('engine', 'volts'), ('status', 'radio')), keel(('caps',))], nobones=('sar11ty1',), shell='SAR11STE'),
    'cvartl': unit(R, 'HOWITZER', 'M', visor, (.84, -.46, 1.12, .48, .56, 1.00, 19), [wide(('weapons', 'scope', 'nameplate', 'crt'), w=.52, y=-.48, z=1.05), wing(('engine', 'fuses'), ('radio', 'louvre'), w=.82), keel(('caps',))]),
    'bvartl': unit(B, 'HOWITZER', 'M', cage, (.82, -.50, 1.05, .52, .50, .92, 22), [pair(('scope', 'status'), ('weapons', 'nameplate'), x0=.16, x1=.66, y=-.53, z=1.02), wing(('engine', 'volts'), ('fuses', 'radio')), keel(('caps',))], nobones=('bar11ty1',)),
    # turrets: gunner's cage, compact boards
    'avturr': unit(N, 'TURRET', 'CCCC', cage, (.72, -.50, 1.00, .48, .38, .88, 21), [pair(('weapons', 'volts'), ('status', 'nameplate'), x0=.06, x1=.50, y=-.53, z=.95), wing(('scope', 'press'), ('radio', 'fuses'), w=.70)], longer=LONG_BARRELS),
    'svturr': unit(C, 'TURRET', 'CCC', bay, (.62, -.46, .86, .48, .52, .72, 24), [wide(('weapons', 'scope', 'nameplate'), w=.44, y=-.49, z=.80, z2=.56), wing(('engine', 'press'), ('radio', 'volts'), w=.62, z=.58)], nobones=('stu11ty1', 'stu11tx1', 'stu11tx2', 'stu11bgc', 'stu11bgca', 'stu11bgcb', 'stu11bdb', 'stu11pov', 'stu11nrr', 'stu11nrl'), shell='STU11fld'),
    'bvturr': unit(B, 'TURRET', 'CCCC', visor, (.74, -.48, 1.00, .46, .50, .92, 19), [wide(('weapons', 'scope', 'status', 'nameplate'), w=.50, y=-.50, z=.94), wing(('engine', 'volts'), ('radio', 'louvre'), w=.72)], longer=LONG_BARRELS),
    # personnel carriers: broad crew cab
    'avapc': unit(N, 'APC', '', visor, (.98, -.46, 1.12, .48, .62, 1.00, 19), [wide(('scope', 'status', 'nameplate', 'systems', 'volts'), w=.66, y=-.48, z=1.05), wing(('engine', 'fuses'), ('radio', 'louvre'), w=.96), over(('caps', 'keys'), w=.36, y=.47, z=.78, y2=.56, z2=.50)]),
    'svapc': unit(C, 'APC', '', bubble, (.80, -.46, 1.16, .50, .40, .94, 22), [pair(('scope', 'volts'), ('status', 'nameplate'), x0=.08, x1=.52, y=-0.50, z=1.04), wing(('engine', 'press'), ('radio', 'fuses'), w=.80), keel(('caps',))]),
    'cvapc': unit(R, 'APC', '', cage, (.88, -.38, .70, .50, .42, .68, 22), [pair(('scope', 'status'), ('crt', 'nameplate', 'volts'), x0=.10, x1=.60, y=-0.41, z=0.64, y2=-0.67, z2=0.44), wing(('engine', 'fuses'), ('radio', 'press'), w=.92), keel(('caps',))]),
    'bvapc': unit(B, 'APC', '', bay, (.96, -.46, 1.12, .50, .80, .94, 22), [wide(('status', 'scope', 'nameplate', 'press'), w=.60, y=-.48, z=1.05), wing(('engine', 'volts'), ('radio', 'fuses'), w=.94), keel(('caps',))]),
    # tugs: low deck in view, load controls
    'avhaul': unit(N, 'TUG', '', cage, (.84, -.56, 1.02, .50, .50, .92, 22), [pair(('engine', 'nameplate'), ('scope', 'status'), x0=.12, x1=.64, y=-.59, z=.96), wing(('fuses', 'volts'), ('radio', 'press'), w=.82)]),
    'svhaul': unit(C, 'TUG', '', bay, (.80, -.54, 1.04, .52, .64, .90, 23), [wide(('engine', 'scope', 'nameplate', 'press'), w=.54, y=-.57, z=.98), wing(('fuses', 'volts'), ('radio', 'status'), w=.78)], nobones=('sha11twr',), shell='sha11bda'),
    'cvhaul': unit(R, 'TUG', '', bubble, (.84, -.52, 1.06, .50, .42, .90, 23), [wide(('scope', 'status', 'nameplate', 'volts'), w=.52, y=-0.55, z=0.96), wing(('engine', 'fuses'), ('radio', 'louvre'), w=.84), keel(('caps',))], nobones=('cox11bda',)),
    'bvhaul': unit(B, 'TUG', '', prow, (.82, -.56, .98, .50, .42, .84, 24), [wide(('engine', 'scope', 'nameplate', 'volts'), w=.52, y=-.59, z=.94), wing(('status', 'press'), ('radio', 'fuses'), w=.80)]),
    # minelayers
    'avmine': unit(N, 'MINELAYER', 'S', prow, (.74, -.42, .86, .48, .40, .78, 24), [pair(('weapons', 'volts'), ('scope', 'nameplate'), x0=.08, x1=.52, y=-0.45, z=0.84), wing(('engine', 'fuses'), ('radio', 'press'), w=.74), keel(('caps',))], nobones=('ami11bda',)),
    'svmine': unit(C, 'MINELAYER', 'S', cage, (.80, -.46, 1.12, .48, .50, .96, 21), [pair(('weapons', 'scope'), ('status', 'nameplate'), x0=.10, x1=.60, y=-0.49, z=1.02), wing(('engine', 'volts'), ('radio', 'fuses'), w=.78)], nobones=('smi11bda',)),
    'cvmine': unit(R, 'MINELAYER', 'S', bay, (.80, -.35, .74, .48, .48, .68, 23), [wide(('weapons', 'scope', 'nameplate', 'status'), w=.52, y=-0.38, z=0.68, y2=-0.64, z2=0.48), wing(('engine', 'fuses'), ('radio', 'volts'), w=.78)]),
    'bvmine': unit(B, 'MINELAYER', 'S', vee, (.74, -.42, .86, .52, .56, .54, 0), [wide(('weapons', 'scope', 'nameplate'), w=.36, y=-0.45, z=0.80), wing(('engine', 'volts'), ('radio', 'status'), w=.74), keel(('caps',))], nobones=('bmi11bda',)),
    # scavengers
    'avscav': unit(N, 'SCAVENGER', '', visor, (.80, -.28, .62, .48, .42, .60, 20), [wide(('engine', 'scope', 'nameplate', 'systems'), w=.48, y=-0.31, z=0.56, y2=-0.57, z2=0.36), wing(('fuses', 'volts'), ('radio', 'louvre'), w=.78)]),
    'svscav': unit(C, 'SCAVENGER', '', prow, (.80, -.50, 1.06, .48, .42, .88, 24), [pair(('scope', 'press'), ('status', 'nameplate'), x0=.08, x1=.52, y=-.53, z=1.02), wing(('engine', 'volts'), ('radio', 'fuses'), w=.78), keel(('caps',))], nobones=('ssc11bda',), shell='SSC11BDA'),
    'cvscav': unit(R, 'SCAVENGER', '', vee, (.80, -.33, .66, .54, .62, .52, 0), [pair(('scope', 'nameplate'), ('status', 'volts'), x0=.08, x1=.42, y=-0.36, z=0.60, y2=-0.62, z2=0.40), wing(('engine', 'fuses'), ('radio', 'press'), w=.78)]),
    'bvscav': unit(B, 'SCAVENGER', '', bubble, (.80, -.28, .62, .50, .36, .58, 23), [wide(('scope', 'status', 'nameplate', 'volts'), w=.46, y=-0.31, z=0.56, y2=-0.57, z2=0.36), wing(('engine', 'press'), ('radio', 'louvre'), w=.78), keel(('caps',))]),
    # repair units
    'avmru': unit(N, 'REPAIR', 'SS', bay, (.80, -.50, 1.06, .50, .66, .94, 22), [pair(('weapons', 'volts'), ('systems', 'nameplate'), x0=.12, x1=.60, y=-.53, z=1.00), wing(('engine', 'fuses'), ('radio', 'press'), w=.78), keel(('caps',))], shell='bng11bda'),
    'bvmru': unit(B, 'REPAIR', 'SS', cage, (.80, -.50, 1.06, .48, .48, .94, 21), [wide(('weapons', 'scope', 'nameplate', 'volts'), w=.54, y=-.53, z=1.00), wing(('engine', 'press'), ('radio', 'status'), w=.78)], shell='bng11bda'),
    # the Soviet Fury
    'svsav': unit(C, 'FURY', 'CR', vee, (.82, -.60, 1.10, .58, .56, .58, 0), [wide(('scope', 'weapons', 'nameplate'), w=.40, y=-0.62, z=0.96), wing(('engine', 'volts'), ('status', 'radio'), w=.82), keel(('press', 'press'))], drop=(((-20, -20, -30), (20, 20, 30)),)),     # its nose is black and cut off from the cabin: a floating mask
}

for _b, _c in CONFIG.items():
    kithardware.PLAQUE[_b] = _c['plaque']; kithardware.HARD[_b] = _c['hard']


# ---------------------------------------------------------------- cabin
def mirror(p, s): return [(s * x, y, z) for x, y, z in p]


def cabin(h, cfg):
    half, struts, centre = cfg['canopy']; w, lip, front, roof, back = (cfg[k] for k in ('width', 'lip', 'front', 'roof', 'back'))
    jobs = []
    for q in cfg['housings']:
        if len(q['boards']) == 1: jobs.append((q['quad'], q['boards'][0], q))
        else: jobs += [(mirror(q['quad'], s), b, q) for s, b in zip((-1, 1), q['boards'])]
    h.boards = iter([b for _, b, _ in jobs])
    for quad, _, q in jobs: h.cassette(quad, 'console', q['depth'])
    loop = mirror(half[::-1], -1) + [p for p in half if p[0] > 1e-9 or p is half[0]]
    if half[0][0] <= 1e-9: loop = mirror(half[:0:-1], -1) + list(half)
    h.rim(loop, cfg['tube'])
    for s in (-1, 1):
        for line in struts: h.strut(mirror(line, s), cfg['tube'] * 1.05, fillet=.04)
        h.strut([(s * w * .94, lip, front * .96), (s * w * 1.08, lip, back), (s * w * 1.08, roof, back), (s * w * .63, roof, front * .30)], .038, fillet=.05)
        h.cassette([(s * w * .94, -.76, back + .06), (s * w * .88, -.76, .55), (s * w * .66, -.91, .55), (s * w * .66, -.91, back + .06)], 'armor', .012)
        for z in (-.22, -.06, .10, .26): h.beam((s * .20, -.94, z), (s * w * .62, -.94, z), .015, 'frame')
    for line in centre: h.strut(line, cfg['tube'], fillet=.04)
    topology = h.enclosure(cfg)
    for x in (-w * .70, 0, w * .70): h.beam((x, -.87, back + .015), (x, roof - .04, back + .015), .022, 'frame')
    h.cassette([(-.18, -.19, back + .045), (.18, -.19, back + .045), (.18, -.51, back + .045), (-.18, -.51, back + .045)], 'armor', .015)
    return topology


# ---------------------------------------------------------------- the real hull
def clip(poly, normal, off):
    out = []
    for i, a in enumerate(poly):
        b = poly[(i + 1) % len(poly)]; da, db = normal @ a[:3] - off, normal @ b[:3] - off
        if da >= 0: out.append(a)
        if (da > 1e-9 and db < -1e-9) or (da < -1e-9 and db > 1e-9): out.append(a + (b - a) * (da / (da - db)))
    return out


def outside(poly, box):
    """the parts of a convex polygon outside an axis-aligned box, as convex polygons"""
    done, rest = [], poly
    for k in range(3):
        for s, v in ((1, box[1][k]), (-1, -box[0][k])):
            n = np.zeros(3); n[k] = s; piece = clip(rest, n, v)
            if len(piece) >= 3: done.append(piece)
            rest = clip(rest, -n, -v)
            if len(rest) < 3: return done
    return done


def lineage(b):
    out = [b]
    while b.parent is not None: b = b.parent; out.append(b)
    return out


def moves(skeleton, vdf):
    """names (lower case) of bones that turn or travel against their parent: engine-driven classes and clip tracks"""
    out = {p.name.lower() for p in vdf.parts if p.klass in MOVING}; clips = skeleton.animations; clips = clips() if callable(clips) else clips
    for a in (clips.values() if isinstance(clips, dict) else clips):
        for t in a.track_map.values():
            if any(abs(k.translation.x) + abs(k.translation.y) + abs(k.translation.z) > .004 or abs(k.rotation.w) < .99999 for k in t.keyframe_list): out.add(t.target_bone.name.lower())
    return out


def rigid_with(a, b, moving):
    A, B = lineage(a), lineage(b); hb = {q.handle: i for i, q in enumerate(B)}
    for i, q in enumerate(A):
        if q.handle in hb: return not any(p.name.lower() in moving for p in A[:i] + B[:hb[q.handle]])
    return not any(p.name.lower() in moving for p in A + B)      # separate roots of one body


CUBE = 288      # pixels per 90 degree view
SIDE = int(CUBE / 2 * (1 - np.tan(np.radians(15))))      # side views: columns out to 75 degrees off the nose
VIEWS = (((1, 0, 0), (0, 1, 0), (0, 0, 1)), ((0, 0, -1), (0, 1, 0), (1, 0, 0)), ((0, 0, 1), (0, 1, 0), (-1, 0, 0)), ((1, 0, 0), (0, 0, -1), (0, 1, 0)), ((1, 0, 0), (0, 0, 1), (0, -1, 0)))      # ahead, both sides, up, down


def visible(tris, views=5):
    """index of the nearest eye-facing triangle per pixel, for the views round an eye at the origin (-1 = open sky)"""
    out = []; n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0]); front = np.flatnonzero((n * tris[:, 0]).sum(1) < 0)
    for view in VIEWS[:views]:
        M = np.array(view, float).T; img = np.full((CUBE, CUBE), -1); near = np.zeros((CUBE, CUBE)); q = tris[front] @ M
        for i, t in zip(front, q):
            if t[:, 2].max() < .02: continue
            poly = np.array(clip(list(t), np.array([0, 0, 1.]), .02) if t[:, 2].min() < .02 else t)
            if len(poly) < 3: continue
            xy = (poly[:, :2] / poly[:, 2:] + 1) * CUBE / 2; iz = 1 / poly[:, 2]
            for k in range(1, len(poly) - 1):
                a, b, c = xy[0], xy[k], xy[k + 1]; x0, y0 = np.maximum(np.floor(np.minimum(np.minimum(a, b), c)), 0).astype(int); x1, y1 = np.minimum(np.ceil(np.maximum(np.maximum(a, b), c)), CUBE).astype(int); area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
                if x0 >= x1 or y0 >= y1 or abs(area) < 1e-9: continue
                X, Y = np.arange(x0, x1) + .5, (np.arange(y0, y1) + .5)[:, None]; u = ((b[0] - X) * (c[1] - Y) - (b[1] - Y) * (c[0] - X)) / area; v = ((c[0] - X) * (a[1] - Y) - (c[1] - Y) * (a[0] - X)) / area; w = 1 - u - v
                z = u * iz[0] + v * iz[k] + w * iz[k + 1]; box = near[y0:y1, x0:x1]; m = (u >= -1e-9) & (v >= -1e-9) & (w >= -1e-9) & (z > box); box[m] = z[m]; img[y0:y1, x0:x1][m] = i
        out.append(img)
    return out


def lengthen(tris, tube, add, tiles):
    """a barrel along +z made `add` metres longer in its plain tube (from z0 to z1). The tube keeps its shape in one piece; its paint runs up and down it `tiles` times (odd), so it has no seam.
    The smooth shading leans from one end to the other: it runs once over the whole length, or the muzzle light shows the lengths as dashes (live 2026-12-25)."""
    assert tiles % 2 == 1
    a, b = tube; tris = tris.copy(); z = tris[:, :, 2]; z[abs(z - a) < .003] = a; z[abs(z - b) < .002] = b
    plain = ((z == a) | (z == b)).all(1) & (np.ptp(z, axis=1) > 0); pipe, rest = tris[plain], tris[~plain]; far = rest[:, :, 2].min(1) >= b; assert plain.any() and (far | (rest[:, :, 2].max(1) <= a)).all(), 'no plain tube there'
    key = lambda v: tuple(np.round(v[:2], 4).tolist()); rings = []
    for q in (a, b):      # each end's corners in order round the outline, counter-clockwise
        near = defaultdict(set)
        for t in pipe:
            ends = {key(v) for v in t if v[2] == q}
            if len(ends) == 2: u, v = ends; near[u].add(v); near[v].add(u)
        assert near and all(len(v) == 2 for v in near.values()), 'the tube is not one closed ring'; ring = [min(near)]
        while len(ring) < len(near): ring.append(next(n for n in sorted(near[ring[-1]]) if n not in ring))
        r = np.array(ring); area = (r[:, 0] * np.roll(r[:, 1], -1) - np.roll(r[:, 0], -1) * r[:, 1]).sum(); rings.append(ring if area > 0 else ring[::-1])
    assert len(rings[0]) == len(rings[1]), 'the ends have different corners'; shape = [(np.array(r) - np.mean([np.min(r, 0), np.max(r, 0)], 0)) / np.ptp(r, axis=0) for r in rings]
    shift = min(range(len(rings[0])), key=lambda k: np.linalg.norm(shape[0] - np.roll(shape[1], -k, 0), axis=1).sum()); line = {(end, c): i for end, r in ((a, rings[0]), (b, rings[1][shift:] + rings[1][:shift])) for i, c in enumerate(r)}
    start, stop = np.array(rings[0]), np.roll(np.array(rings[1]), -shift, 0); which = np.array([[line[v[2], key(v)] for v in t] for t in pipe]); top = pipe[:, :, 2] == b
    rest = rest.copy(); rest[far, :, 2] += add; out = [rest]
    side = [frozenset(w.tolist()) for w in which]; assert all(len(s) == 2 for s in side); table = {(s, int(k), bool(e)): v for s, w, h, f in zip(side, which, top, pipe) for k, e, v in zip(w, h, f)}
    ends = [np.array([[table[s, int(k), e] for k in w] for s, w in zip(side, which)]) for e in (False, True)]      # every corner's two ends, on its own flat of the barrel
    for i in range(tiles):
        g = ((i + top) / tiles)[..., None]; q = ends[0] * (1 - g) + ends[1] * g; q[:, :, 3:6] /= np.linalg.norm(q[:, :, 3:6], axis=2, keepdims=True); q[:, :, 6:8] = np.where((top ^ bool(i % 2))[..., None], ends[1][:, :, 6:8], ends[0][:, :, 6:8])
        q[:, :, :2] = start[which] * (1 - g) + stop[which] * g; q[:, :, 2] = a + (b + add - a) * g[..., 0]; out.append(q)
    return np.concatenate(out)


def hull_view(mesh, skeleton, eye, origin, R, moving, cabin_tris, box, cfg):
    """{material: (rows[pos, normal, uv, tangent], bone names)} of the exterior the pilot sees, plus an audit."""
    faces, mats, bones, whole = [], [], [], []
    B = {b.handle: b for b in skeleton.bones()}; fixed = {}; longer = cfg.get('longer'); added = {}
    for sub in mesh.submesh_list:
        if sub.material_name.startswith('CRWX') or 'nacjet' in sub.material_name.lower() or 'headlight' in sub.material_name.lower(): continue
        data, ix, used = tank.source_part(sub); owner = {a.vertex_index: a.bone_index for a in sub.bone_assignments() if a.weight > .5}
        for t in ix.reshape(-1, 3):
            hs = {owner.get(int(used[i])) for i in t}
            if len(hs) != 1 or None in hs: continue
            b = B[hs.pop()]; name = b.name.lower()
            if cg.is_cockpit_bone(name) or name in cfg['nobones']: continue
            if b.handle not in fixed: fixed[b.handle] = rigid_with(b, eye, moving)
            tri = data[t].astype(float)
            if np.linalg.norm(np.cross(tri[1, :3] - tri[0, :3], tri[2, :3] - tri[0, :3])) < 1e-9: continue
            polys = [tri]
            if fixed[b.handle]:
                local = tri.copy(); local[:, :3] = (tri[:, :3] - origin) @ R; polys = [local]
                for bx in [box] + list(cfg['drop']): polys = [q for p in polys for q in outside(list(p), np.array(bx, float))]
                polys = [np.array([p[0], p[i], p[i + 1]]) for p in polys for i in range(1, len(p) - 1)]
                polys = [p for p in polys if np.linalg.norm(np.cross(p[1, :3] - p[0, :3], p[2, :3] - p[0, :3])) > 1e-6]
                for p in polys: p[:, :3] = p[:, :3] @ R.T + origin
            for p in polys: faces.append(p); mats.append(sub.material_name); bones.append(b.name); whole.append(not fixed[b.handle])
    for name in [n for n in sorted(set(bones)) if longer and n.lower()[1:] in longer['parts']]:
        mine = [i for i, b in enumerate(bones) if b == name]; assert len({mats[i] for i in mine}) == 1 and all(whole[i] for i in mine), name; new = lengthen(np.array([faces[i] for i in mine]), longer['tube'], longer['add'], longer['tiles']); added[name] = longer['add']; m = mats[mine[0]]
        rest = [i for i in range(len(faces)) if bones[i] != name]; faces, mats, bones, whole = ([v[i] for i in rest] + extra for v, extra in ((faces, list(new)), (mats, [m] * len(new)), (bones, [name] * len(new)), (whole, [True] * len(new))))
    if not faces: return {}, dict(triangles={}, wholeParts=[], aimCorridorBlockers=[], visibleSamples=0)      # the entry drops the whole hull
    faces = np.array(faces); mats, bones, whole = np.array(mats), np.array(bones), np.array(whole); n = len(faces)
    allp = (np.concatenate([faces[:, :, :3], cabin_tris]) - origin) @ R; imgs = [np.where(i >= n, -1, i) for i in visible(allp, 3)]; imgs[1][:, SIDE:] = -1; imgs[2][:, :CUBE - SIDE] = -1; seen = np.unique(np.concatenate([i.ravel() for i in imgs])); seen = seen[seen >= 0]
    # connected pieces of what is seen; anything thinner than three pixels is an edge-on skin, not a shape
    keep = np.zeros(n, bool); keep[seen] = True; group = np.arange(n); at = {}
    def find(i):
        while group[i] != i: group[i] = group[group[i]]; i = group[i]
        return i
    for i in np.flatnonzero(keep):
        for v in faces[i][:, :3]:
            key = tuple(np.round(v, 3)); j = at.setdefault(key, i); group[find(i)] = find(j)
    roots = np.array([find(i) if i >= 0 else -1 for i in range(n)]); strong = defaultdict(int)
    for hit in imgs:
        img = np.where(hit >= 0, roots[np.maximum(hit, 0)], -1); core = img[1:-1, 1:-1]; solid = core >= 0
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)): solid &= img[1 + dy:CUBE - 1 + dy, 1 + dx:CUBE - 1 + dx] == core
        for r, c in zip(*np.unique(core[solid], return_counts=True)): strong[int(r)] += int(c)
    keep &= np.array([whole[i] or strong.get(int(roots[i]), 0) >= cfg.get('least', 60) for i in range(n)])
    for name in set(bones[whole]):      # a moving part comes whole or not at all
        m = whole & (bones == name); vis = sum(int(np.isin(i, np.flatnonzero(m)).sum()) for i in imgs); keep[m] = (vis >= 150 and name.lower() not in cfg['nobones']) or name.lower() in cfg['bones']
    t10 = np.tan(np.radians(10)) * CUBE / 2; mid = CUBE // 2; aim = imgs[0][mid:int(mid + t10), int(mid - t10):int(mid + t10)]; blocked = sorted({(mats[i], bones[i]) for i in np.unique(aim) if i >= 0 and keep[i]})
    out, audit = {}, {}
    for m in dict.fromkeys(mats[keep]):
        sel = keep & (mats == m); rows = faces[sel].reshape(-1, 11); names = np.repeat(bones[sel], 3)
        f = rows.astype('<f4'); f[:, 3:6] /= np.maximum(np.linalg.norm(f[:, 3:6], axis=1), 1e-9)[:, None]; f[:, 8:11] -= f[:, 3:6] * (f[:, 3:6] * f[:, 8:11]).sum(1)[:, None]; bad = np.linalg.norm(f[:, 8:11], axis=1) < 1e-4
        for i in np.flatnonzero(bad): f[i, 8:11] = np.cross(np.eye(3)[np.argmin(abs(f[i, 3:6]))], f[i, 3:6])
        f[:, 8:11] /= np.linalg.norm(f[:, 8:11], axis=1)[:, None]
        code = {b: i for i, b in enumerate(dict.fromkeys(names))}; u, inv = np.unique(np.column_stack([f, [code[b] for b in names]]).astype('<f4'), axis=0, return_inverse=True); rev = {i: b for b, i in code.items()}
        ix = inv.reshape(-1).astype('<u2'); assert len(u) < 65536; t = u[ix.reshape(-1, 3), :3]; ok = np.linalg.norm(np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), axis=1) > 1e-9; ix = ix.reshape(-1, 3)[ok].reshape(-1); used, ix = np.unique(ix, return_inverse=True); u = u[used]
        out[m] = (u[:, :11].astype('<f4'), ix.reshape(-1).astype('<u2'), [rev[int(i)] for i in u[:, 11]])
        audit[m] = {b: int((sel & (bones == b)).sum()) for b in dict.fromkeys(bones[sel])}
    return out, dict(triangles=audit, wholeParts=sorted({str(b) for b in bones[keep & whole]}), aimCorridorBlockers=[list(map(str, b)) for b in blocked], visibleSamples=sum(int(np.isin(i, np.flatnonzero(keep)).sum()) for i in imgs), **(dict(longer={n: added[n] for n in sorted(added)}) if added else {}))


# ---------------------------------------------------------------- one unit
def _chain(skel, *names):
    by = {b.handle: b for b in skel.bones}; out = {}
    for b in map(skel.bone, names):
        while b is not None: out[b.handle] = b; b = by.get(b.parent)
    return by, out


def rides_eye(skel, eye, shell):
    """aiming turns the POV bone, with the pitch reversed: a cabin on it or below it swings twice as far as the view, the wrong way (live 2026-12-23)"""
    return skel.bone(eye).handle in _chain(skel, shell)[1]


def live_parts(skel, vdf, *names):
    """{pose: {bone: row-major rotation + position, skeleton axes}} for the VDF parts above the named bones: at rest, and at the end of the first sequence (deployed)"""
    _, chain = _chain(skel, *names); mirror = np.diag([-1., 1, 1]); out = dict(rest={}, end={}); parts = {p.name: p for p in vdf.band(0)}; tracks = {t.name: t for t in vdf.tracks}
    seq = next((s for s in vdf.sequences if s.length > 1), None); last = seq.start + seq.length - 1 if seq else 0
    for b in chain.values():
        if b.name not in parts: continue
        m = parts[b.name].matrix; R, p = np.array(m[:9]).reshape(3, 3).T, np.array(m[9:]); out['rest'][b.name] = [*(mirror @ R @ mirror).ravel().tolist(), *(mirror @ p).tolist()]
        t = tracks.get(b.name); key = lambda ks: min(ks, key=lambda k: abs(k[0] - last))[1]
        if t and t.rotations: w, x, y, z = key(t.rotations); R = _rotation((-x, -y, -z, w))
        if t and t.positions: p = np.array(key(t.positions))
        out['end'][b.name] = [*(mirror @ R @ mirror).ravel().tolist(), *(mirror @ np.array(p)).tolist()]
    out = {k: {n: [round(x, 6) + 0. for x in v] for n, v in d.items()} for k, d in out.items()}
    return out if any(np.abs(np.subtract(v, out['rest'][n])).max() > 1e-4 for n, v in out['end'].items()) else dict(rest=out['rest'])


def _rotation(q): return np.column_stack([weaponrigs.flash._rotate(q, e) for e in np.eye(3)])


def live_seat(skel, parts, eye, shell):
    """{pose: (degrees the shell is turned against the eye, eye's drift inside the cabin)} in play. The game gives a bone named like a VDF part that
    part's rotation, and its position unless it is the POV, under the bone's own skeleton parent. Matched every live frame of 2026-12-23."""
    by, chain = _chain(skel, eye, shell); E, S = skel.bone(eye).handle, skel.bone(shell).handle; bind = {}; out = {}
    def world(b, pose, done):
        if b.handle not in done:
            R, p = _rotation(tuple(b.orientation)), np.array(b.position, float); m = pose.get(b.name)
            if m: R, p = np.array(m[:9]).reshape(3, 3), p if b.handle == E else np.array(m[9:])
            if b.parent in by: Q, o = world(by[b.parent], pose, done); R, p = Q @ R, o + Q @ p
            done[b.handle] = (R, p)
        return done[b.handle]
    for h in chain.values(): world(h, {}, bind)
    for name, pose in parts.items():
        done = {}
        for h in chain.values(): world(h, pose, done)
        (Re, pe), (Rs, ps) = done[E], done[S]; D = Rs @ bind[S][0].T; cos = (np.trace(Re.T @ D) - 1) / 2       # the cabin is modelled level, on the vehicle's axes
        out[name] = float(np.degrees(np.arccos(np.clip(cos, -1, 1)))), float(np.linalg.norm(D.T @ (pe - ps) + bind[S][1] - bind[E][1]))
    return out


def native_vdf(base, game, root):
    raw = tank.legacy_port.AssetSource(folders=[root / 'Assets/ModelFixes', root / 'Assets/Models'], archives=[_Path(game) / 'bzone.zfs', _Path(game) / 'tro_cam.zfs'])(base + '.vdf'); assert raw, base + '.vdf'; return raw


def hull_material(base, name): return 'CRV/' + base + '_' + name.split('/')[-1]


def geometry(source, bodyskel, skelpath, base, game, root):
    """source + bodyskel: the exterior; skelpath: the rig the first-person mesh uses (camera authority)."""
    cfg = CONFIG[base]; s = shared.oss.SkeletonSerializer(__import__('io').BytesIO(_Path(skelpath).read_bytes())).read(); named = {b.name.lower(): b for b in s.bones()}
    s, w, eye, shell = shared.rig(_Path(skelpath), cfg.get('shell') or cockpit_bone(source, bodyskel, named)); native = native_vdf(base, game, root); w = tank.raw_world(w); w[eye.handle] = (w[eye.handle][0], np.eye(3)); origin, R = w[eye.handle]
    vdf = tank.legacy.read_vdf(native); moving = moves(s, vdf)
    material = MATERIAL[cfg['faction']]; h = kithardware.KitHardware(base, material, origin, R, hardware.CCA_CHARTS); topology = cabin(h, cfg); parts = {material: h.part()}; d, ix = parts[material]
    x = cfg['width'] * 1.13; box = cfg.get('box') or ((-x, -1.25, cfg['back'] - .10), (x, cfg['roof'] + .06, cfg['front'] + .05))
    body = shared.oss.SkeletonSerializer(__import__('io').BytesIO(_Path(bodyskel).read_bytes())).read(); beye = next(b for b in body.bones() if cg.is_pov_bone(b.name)); hull, audit = hull_view(shared.read_mesh(_Path(source)), body, beye, origin, R, moving | moves(body, vdf), d[ix.reshape(-1, 3), :3], np.array(box, float), cfg)
    handles = {}
    for m, (rows, i, names) in hull.items():
        k = hull_material(base, m); parts[k] = (rows, i)
        def bone(n):
            b = named.get(n.lower()) or named.get((n[:3] + '2' + n[4:]).lower())
            assert b is not None, f'{base}: {n} is not in the cockpit rig'; return b.handle
        fixed = {n: (shell.handle if n not in audit['wholeParts'] else bone(n)) for n in set(names)}; handles[k] = np.array([fixed[n] for n in names])
    rig = weaponrigs.read_skeleton(eyeoverrides.patch_skeleton(base + ('_c' if base in TABLE else '_cockpit'), _Path(skelpath).read_bytes())); live = live_parts(rig, vdf, eye.name, shell.name)
    assert not rides_eye(rig, eye.name, shell.name), f'{base}: the cabin hangs on the camera bone ({shell.name})'
    for pose, (turn, drift) in live_seat(rig, live, eye.name, shell.name).items(): assert turn < 1 and drift < .03, f'{base} {pose}: in play the cabin is turned {turn:.0f} degrees and {drift:.2f} m off the eye'
    meta = dict(liveParts=live, pov=eye.name, povPosition=origin.tolist(), povBasis=R.tolist(), shell=shell.name, shellHandle=shell.handle, layout={k: cfg[k] for k in ('width', 'lip', 'front', 'roof', 'back', 'role')}, panels=h.panels, innerShell=topology, hull=audit, hullMaterials={hull_material(base, m): m for m in hull}, cabinTriangles=len(ix) // 3, dressed=h.dressed, plaque=cfg['plaque'], hardpoints=cfg['hard'], glassPolicy='cabin-only')
    return parts, handles, s, w, eye, shell, meta, native


def cockpit_bone(source, bodyskel, named):
    """the bone the unit's present cockpit rides on"""
    s = shared.oss.SkeletonSerializer(__import__('io').BytesIO(_Path(bodyskel).read_bytes())).read(); B = {b.handle: b.name for b in s.bones()}; count = defaultdict(int)
    for sub in shared.read_mesh(_Path(source)).submesh_list:
        for a in sub.bone_assignments():
            if cg.is_cockpit_bone(B[a.bone_index]): count[B[a.bone_index]] += 1
    best = max(count, key=count.get) if count else next(b.name for b in s.bones() if b.name.lower().endswith('11bda'))      # svsav has no cockpit of its own
    assert best and best.lower() in named, f'no cockpit bone {best}'; return best


def compile_mesh(parts, handles, s, w, eye, shell, base, meta, skeleton_name):
    cab = MATERIAL[CONFIG[base]['faction']]
    return shared.mesh_bytes(parts, s, w, eye, shell, skeleton_name=skeleton_name, glass_parts={cab: parts[cab]}, part_bones=handles)
