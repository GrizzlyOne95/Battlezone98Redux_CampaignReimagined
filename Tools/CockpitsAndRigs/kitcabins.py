"""Instrument layouts built from the cockpit kits (cockpitkit.py). Eye space: +X is the pilot's LEFT, +Y up, +Z forward, metres.

Each function skins the cabin's own planes with kit plate and fits the boards; hull, guns, eye and window outline belong to the
unit builders. Board sizes are millimetres before the scale k.
"""
import numpy as np
from cockpitkit import weapons, status, warnings, engine, radio, fuses

UP, FWD, REAR = (0, 1, 0), (0, 0, 1), (0, 0, -1)
CAPS = (('GUN', 'ROCKET', 'LOCK', 'COMM', 'HEAT'), ('ENG L', 'ENG R', 'HULL', 'AMMO', 'COOLANT'))


def caps(b, k=1.):
    """both warning rows on one plate of 190 x 72"""
    for y, row in zip((16, -16), CAPS):
        for i, t in enumerate(row): b.tile((i - 2) * 36 * k, y * k, t, k)
    return b


# Stock Grizzly triangles that stay: the two horns with their factory warning stripes.
GRIZZLY_KEEP = [2, 3, 37, 38]


def grizzly(kit, points, tri):
    """Grizzly: the stock cabin's planes keep their exact position; every painted panel becomes kit plate and modelled boards.
    Returns the stock triangles this replaces."""
    replaced = [i for i in range(len(tri)) if i not in GRIZZLY_KEEP]
    for i in replaced:
        p = points[tri[i]]; n = np.cross(p[1] - p[0], p[2] - p[0]); n /= np.linalg.norm(n); c = p.mean(0)
        part = 'floor' if n[1] > .9 and c[1] < -.6 and abs(c[0]) > .12 else 'armor' if n[1] < -.5 or c[1] < -.6 else 'teal'
        kit.tiled(p, part, hint=n, u=(1, 0, 0) if abs(n[2]) > .8 or abs(n[1]) > .8 else (0, 0, 1))
    # Pod fronts: armament left, engine right.
    n = (0, .32, -.95)
    weapons(kit.board((.299, -.573, .629), n, k=1.72, w=194, h=112)); engine(kit.board((-.299, -.573, .629), n, k=1.62, w=206, h=126, paint='teal'))
    # Pod tops, the row in the forward view: attitude screen and keys left, search scope and systems screen right.
    n = (0, .86, -.51); mid = lambda x: (x, -.431, .724)
    b = kit.board(mid(.315), n, k=1.2, w=250, h=108); b.crt(62, 0, 'nav', .92).keys(-62, 10, 'oooaoooxooxa', 1.15).label(-62, -36, 'NAV', 1.1)
    b = kit.board(mid(-.315), n, k=1.2, w=250, h=108); b.crt(-62, 0, 'sys', .92).scope(56, 0, 92)
    b = kit.board((0, -.431, .724), n, k=1.12, w=200, h=80); caps(b, 1.02)
    # Centre bridge: name plate, status board, stick and louvre, going back towards the seat.
    n = (0, .95, -.32); at = lambda z: (0, -.467 + (z - .664) * (.389 / 1.142), z)
    kit.board(at(.61), n).plaque(0, 0, 'GRIZZLY', 1.7)
    status(kit.board(at(.485), n, k=1.15, w=194, h=102)); kit.board(at(.25), n).stick(0, 0, 1.15); kit.board(at(-.02), n, k=1.3).louvre(150, 130)
    # Sills: radio over a grab bar left, fuses and cooling valve right; louvres towards the rear.
    for s in (1, -1):
        n = (-s * .51, .86, 0); sill = lambda x, z: (s * x, -.467 + (x - .478) * (.273 / .459), z)
        if s > 0: radio(kit.board(sill(.70, .29), n, k=1.5, w=154, h=102))
        else: fuses(kit.board(sill(.70, .29), n, k=1.4, w=154, h=112, paint='teal'))
        b = kit.board(sill(.555, .42), n, k=1.25)
        if s > 0: b.grab(0, 0)
        else: b.valve(0, 0, .8)
    # Overhead: systems and fuse boards out of the sight line, seen when looking up.
    b = kit.board((.262, .424, .22), (0, -1, 0), up=REAR, k=1.6, w=250, h=130); [b.lamp(x, 40, c, 1.3).toggle(x, 8, u, 1.4).label(x, -22, t, 1.1) for x, c, u, t in ((-90, 'green', 1, 'PUMP'), (-45, 'green', 1, 'NAV'), (0, 'off', 0, 'HEAT'), (45, 'amber', 1, 'BEACON'), (90, 'off', 0, 'CABIN'))]; b.label(0, -46, 'SYSTEMS', 1.3)
    kit.board((.262, .424, .50), (0, -1, 0), up=REAR, k=1.5).louvre(240, 90)
    return replaced



def czar(kit, corners, loop, lipy, lower, out, base, bottom, coam):
    """CZar deck hatch: a sunk tub with the boards on its walls. loop/lipy = the opening on the real deck (front, right side,
    rear, left side), lower(x,z) = the wall foot under it, out(x,z)/base = the coaming's outer edge."""
    n = len(loop); K = n // 4
    strip = lambda q, hint: [kit.tiled([q[a] for a in t], 'teal', hint=hint, k=.5) for t in ((0, 1, 2), (0, 2, 3))]      # bent quads as triangles, so neighbours share their edges
    for i in range(n):      # rolled steel coaming round the cut, then the wall below it
        j = (i + 1) % n; (ax, az), (bx, bz) = loop[i], loop[j]; (oax, oaz), (obx, obz) = out(ax, az), out(bx, bz); mid = np.array([(ax + bx) / 2, 0, (az + bz) / 2])
        strip([(oax, base[i], oaz), (obx, base[j], obz), (obx, lipy[j], obz), (oax, lipy[i], oaz)], mid)
        strip([(oax, lipy[i], oaz), (obx, lipy[j], obz), (bx, lipy[j], bz), (ax, lipy[i], az)], UP)
        for tri in ([(ax, lipy[i], az), (bx, lipy[j], bz), lower(bx, bz)], [(ax, lipy[i], az), lower(bx, bz), lower(ax, az)]): kit.tiled(tri, 'teal', hint=-mid, u=(1, 0, 0) if i // K in (0, 2) else (0, 0, 1))
    kit.tiled([lower(*c) for c in corners], 'floor', hint=UP)

    def point(side, s, t):
        f = s * K; i = min(int(f), K - 1); f -= i; p, q = side * K + i, (side * K + i + 1) % n
        top = np.array([loop[p][0], lipy[p], loop[p][1]]) * (1 - f) + np.array([loop[q][0], lipy[q], loop[q][1]]) * f
        return top + ((np.array(lower(*loop[p])) * (1 - f) + np.array(lower(*loop[q])) * f) - top) * t
    def at(side, s, t): c = point(side, s, t); d, e = point(side, .9, t) - point(side, .1, t), point(side, s, .9) - point(side, s, .1); m = np.cross(d, e); return c, m * np.sign(m @ -np.array([c[0], 0, c[2]]))
    # Front wall: armament left, twin dials right, warning caps above the scope, a gauge each side of it.
    weapons(kit.board(*at(0, .25, .27), k=1.3, w=194, h=102)); status(kit.board(*at(0, .75, .27), k=1.3, w=194, h=102))
    kit.board(*at(0, .5, .68)).scope(0, 0, 120); b = kit.board(*at(0, .19, .68), k=1.15); b.mounted(0, 0, 84, 'VOLTS', 27)
    b = kit.board(*at(0, .81, .68), k=1.15); b.mounted(0, 0, 84, 'PRESS', 33)
    # Side walls (3 = left, 1 = right): radio and guarded switches left, engine and fuses right, hoses along the foot.
    radio(kit.board(*at(3, .70, .30), k=1.3, w=154, h=102)); engine(kit.board(*at(1, .33, .34), k=1.2, w=194, h=128, paint='teal')); fuses(kit.board(*at(1, .74, .34), k=1.2, w=154, h=112))
    kit.board(*at(3, .30, .30), k=1.3).louvre(120, 100); kit.board(*at(3, .5, .72), k=1.3).hose(0, 0, 330); kit.board(*at(1, .5, .80), k=1.3).hose(0, 0, 330, 0)
    kit.board((0, bottom, .10), UP, up=FWD).stick(0, 0, 1.2)
    kit.board((0, max(lipy[:K + 1]) , loop[0][1] + coam / 2), UP, up=FWD, k=1.3).plaque(0, 0, 'CZAR', .9)
