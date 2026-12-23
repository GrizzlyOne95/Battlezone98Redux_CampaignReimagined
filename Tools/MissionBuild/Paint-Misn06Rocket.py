"""Paint the CCA rocket's textures from the strip layout Author-Misn06Rocket.py records.

Run through Build-Misn06Rocket.py (needs numpy, scipy and Pillow). Each strip is a
wrapped piece of hull: across is round the axis, down is towards the engines. All
panel lines, rivets, wear and grime are drawn in that surface frame, at twice the
final size, from the recorded panel outlines; no image is copied or projected.
Normals are DirectX style (green towards the bottom of the image), as Redux reads them.
"""
from concurrent.futures import ProcessPoolExecutor
import json
import math
from pathlib import Path
import re
import zlib

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import binary_erosion, gaussian_filter

ROOT = Path(__file__).resolve().parents[2]
TEXTURES = ROOT / 'References/Misn06Rocket/Textures'
SS = 2           # painted at twice the atlas size

# sRGB colour, shine (specular map) and how readily the edges chip to bare metal.
PAINT = {
    'Ivory': ((202, 190, 164), .20, 1.0), 'Alternate panel': ((163, 155, 136), .24, 1.0),
    'Bright trim': ((205, 198, 178), .46, .5), 'Steel': ((101, 101, 97), .40, .8),
    'Bell alloy': ((166, 158, 139), .36, .8), 'Dark recess': ((38, 39, 38), .07, .0),
    'Engine ceramic': ((62, 73, 74), .15, .8), 'Red': ((172, 32, 22), .20, .6),
    'Amber lamp': ((255, 196, 62), .45, .0), 'Red lamp': ((232, 30, 18), .45, .0),
    'Bell liner': ((74, 56, 40), .20, .0),
}
BARE = np.array((198, 196, 188), 'f4') / 255
GRIME = np.array((52, 41, 31), 'f4') / 255


def smooth(a, s):
    return gaussian_filter(a, s, mode=('nearest', 'wrap'))


def noise(rng, shape, sy, sx, octaves=1):
    out = np.zeros(shape, 'f4')
    for o in range(octaves):
        n = smooth(rng.random(shape, 'f4'), (max(.6, sy / 2 ** o), max(.6, sx / 2 ** o)))
        out += (n - n.mean()) / (n.std() + 1e-9) / 2 ** o
    return out / out.std()


class Strip:
    """One wrapped strip at painting size. Drawing may run past either side; it wraps."""

    def __init__(self, name, info, density):
        self.name, self.info, self.k = name, info, density * SS          # k: painting pixels per metre
        self.w, self.h = info['w'] * SS, info['h'] * SS
        self.edge = self.w // 4
        self.rng = np.random.default_rng(zlib.crc32(name.encode()))
        shape = (self.h, self.w)
        self.color = np.zeros((*shape, 3), 'f4'); self.shine = np.zeros(shape, 'f4'); self.chip = np.zeros(shape, 'f4')
        self.lift = np.zeros(shape, 'f4'); self.ident = np.zeros(shape, 'i4')
        self.relief = np.zeros(shape, 'f4'); self.tone = np.ones(shape, 'f4'); self.dirt = np.zeros(shape, 'f4')
        self.glow = np.zeros((*shape, 3), 'f4')
        self.panels = {}; self.masks = {}
        self.lay_cards()

    def draw(self, painter, rows=None):
        """painter(ImageDraw, ox, oy) draws on a widened canvas; returns it folded back to one period."""
        top, end = rows or (0, self.h)
        im = Image.new('L', (self.w + 2 * self.edge, end - top), 0); painter(ImageDraw.Draw(im), self.edge, -top)
        a = np.asarray(im, 'f4'); e, w = self.edge, self.w; out = a[:, e:e + w].copy()
        for part, at in ((a[:, :e], slice(w - e, w)), (a[:, e + w:], slice(0, e))):
            out[:, at] = np.where(np.abs(part) > np.abs(out[:, at]), part, out[:, at])
        return out

    def rows(self, ys, margin):
        """The rows a shape touches; only those are worked on."""
        top = int(np.clip(min(ys) - margin, 0, self.h - 1)); return top, int(np.clip(max(ys) + margin + 1, top + 1, self.h))

    def lay_cards(self):
        for card in sorted(self.info['cards'], key=lambda c: (2 if 'machinery well' in c['part'] else c['paint'].endswith('lamp'), c['lift'])):      # wells cover the lamp ring
            name = card['part']; number = re.search(r' plate (\d+)$', name)
            if number:      # opposite plates share texels, so they are one panel
                n = 16 if 'tapered hull' in name else 12
                name = name[:number.start()] + ' plate %d' % (int(number[1]) % (n // 2))
            faces = [[(x * SS, y * SS) for x, y in f] for f in card['faces']]
            xs = [x for f in faces for x, _ in f]; ys = [y for f in faces for _, y in f]; top, end = self.rows(ys, 2)
            mask = np.zeros((self.h, self.w), bool)
            mask[top:end] = self.draw(lambda d, ox, oy: [d.polygon([(x + ox, y + oy) for x, y in f], fill=255) for f in faces], (top, end)) > 127
            if max(xs) - min(xs) > self.w * .6:
                xs = [x + self.w if x < self.w / 2 else x for x in xs]
            row = round((min(ys) + max(ys)) / 2 / (self.k * 2))
            key = (name, card['paint'], row) if number else (name, card['paint'], row, round((min(xs) + max(xs)) / 2 / self.k))
            ident = zlib.crc32(repr(key).encode()) & 0x3fffffff
            col, shine, chip = PAINT[card['paint']]
            lift = card['lift'] if 'socket' not in name and 'lens' not in name else .06
            if 'machinery well' in name: lift = -.26 + 1.6 * (lift - .16)       # reads as a sunken bay
            step = .05 * math.tanh(lift / .10)
            if 'seam bed' in name: step = -.05
            self.color[mask] = np.array(col, 'f4') / 255; self.shine[mask] = shine; self.chip[mask] = chip
            self.lift[mask] = lift; self.relief[mask] = step; self.ident[mask] = ident
            box = [min(xs), min(ys), max(xs), max(ys)]
            old = self.panels.get(ident)
            if old:
                b = old['box']
                # halves of a panel split by the strip's edge
                if box[0] - b[2] > self.w / 2: b[0] += self.w; b[2] += self.w
                elif b[0] - box[2] > self.w / 2: box[0] += self.w; box[2] += self.w
                box = [min(b[0], box[0]), min(b[1], box[1]), max(b[2], box[2]), max(b[3], box[3])]
            self.panels[ident] = {'name': name, 'paint': card['paint'], 'box': box}
        bare = self.ident == 0                      # slivers beside the nose tip
        self.color[bare] = np.array(PAINT['Bright trim'][0], 'f4') / 255; self.shine[bare] = PAINT['Bright trim'][1]

    def on(self, ident, inset=0):
        if ident not in self.masks:
            m = np.pad(self.ident == ident, ((0, 0), (8, 8)), 'wrap')
            self.masks[ident] = {0: m[:, 8:-8], 5: binary_erosion(m, iterations=5)[:, 8:-8]}
        return self.masks[ident][5 if inset else 0]

    # ---- drawn detail -------------------------------------------------------------------------
    def groove(self, lines, width, mask, depth=.05, dark=.55):
        """Panel line: a cut in the relief and a dark hairline in the paint."""
        w = max(1, round(width * self.k)); top, end = self.rows([y for l in lines for _, y in l], w); at = slice(top, end)
        a = self.draw(lambda d, ox, oy: [d.line([(x + ox, y + oy) for x, y in l], fill=255, width=w, joint='curve') for l in lines], (top, end)) / 255 * mask[at]
        self.relief[at] -= depth * a; self.tone[at] *= 1 - dark * a

    def rivets(self, points, mask, r=.055):
        r *= self.k; top, end = self.rows([y for _, y in points], r); at = slice(top, end)
        a = self.draw(lambda d, ox, oy: [d.ellipse((x + ox - r, y + oy - r, x + ox + r, y + oy + r), fill=255) for x, y in points], (top, end)) / 255 * mask[at]
        self.relief[at] += .03 * a; self.tone[at] *= 1 - .12 * a

    def block(self, box, mask, raise_by=0.0, tone=1.0, shine=None, paint=None, round_by=.12):
        x0, y0, x1, y1 = box
        if x1 - x0 < 2 or y1 - y0 < 2: return
        top, end = self.rows((y0, y1), 1); at = slice(top, end)
        a = self.draw(lambda d, ox, oy: d.rounded_rectangle((x0 + ox, y0 + oy, x1 + ox, y1 + oy), radius=min(round_by * self.k, (x1 - x0) / 2, (y1 - y0) / 2), fill=255), (top, end)) / 255 * mask[at]
        self.relief[at] += raise_by * a; self.lift[at] += raise_by * 2 * a; self.tone[at] *= 1 + (tone - 1) * a
        if paint:
            col, sh, _ = PAINT[paint]; self.color[at] += (np.array(col, 'f4') / 255 - self.color[at]) * a[..., None]; self.shine[at] += (sh - self.shine[at]) * a

    def free(self, box, inner, used):
        """True when the whole box lies on this plate, clear of covers and earlier detail; it is then taken."""
        x0, y0, x1, y1 = (round(v) for v in box)
        if y0 < 0 or y1 > self.h: return False
        xs = np.arange(x0, x1) % self.w
        if not inner[y0:y1][:, xs].all() or used[y0:y1][:, xs].any(): return False
        used[y0:y1, xs] = True; return True

    def dress(self, ident, panel):
        """Give a hull plate its rivets and one or two pieces of plating detail."""
        rng = np.random.default_rng(ident); k = self.k; x0, y0, x1, y1 = panel['box']; w, h = x1 - x0, y1 - y0
        inner, face = self.on(ident, 5), self.on(ident)
        if not face.any(): return
        self.tone[face] *= rng.choice([.91, .955, .985, 1.0, 1.015, 1.03])
        if rng.random() < .18: self.color[face] *= np.array((1.0, .965, .90), 'f4')            # an older, yellowed plate
        m = .30 * k; step = .62 * k
        ys = np.arange(y0 + m, y1 - m + 1, step); xs = np.arange(x0 + m, x1 - m + 1, step)
        self.rivets([(x, y) for y in ys for x in (x0 + m, x1 - m)] + [(x, y) for x in xs for y in (y0 + m, y1 - m)], inner)
        if w < 1.6 * k or h < 1.6 * k: return
        used = np.zeros((self.h, self.w), bool); todo = 4 if w * h > 22 * k * k else 3 if w * h > 12 * k * k else 2
        for kind in rng.permutation(['stair', 'stair', 'stripes', 'hatch', 'vent', 'bay', 'port', 'conduit', 'hatch', 'boxes']):
            if not todo: break
            for _ in range(14):
                if self.detail(str(kind), rng, x0, y0, x1, y1, inner, face, used): todo -= 1; break

    def detail(self, kind, rng, x0, y0, x1, y1, inner, face, used):
        """Draw one piece of plating at a random clear spot; False when it does not fit there."""
        k, w, h = self.k, x1 - x0, y1 - y0
        half = {'hatch': (rng.uniform(.6, .95), rng.uniform(.7, 1.2)), 'vent': (rng.uniform(.6, 1.0), .17 * int(rng.integers(4, 7))),
                'bay': (rng.uniform(.7, 1.05), rng.uniform(.8, 1.3)), 'port': (.52, .52), 'boxes': (.55, rng.uniform(.5, .9))}
        if kind in half:
            a, b = half[kind]; a, b, g = a * k, b * k, .24 * k
            if w < 2 * (a + g) + 2 or h < 2 * (b + g) + 2: return False
            cx, cy = rng.uniform(x0 + a + g, x1 - a - g), rng.uniform(y0 + b + g, y1 - b - g); box = (cx - a, cy - b, cx + a, cy + b)
            if not self.free((box[0] - g, box[1] - g, box[2] + g, box[3] + g), inner, used): return False
        if kind == 'stair':
            # stepped joint running fore and aft, the plate on one side a shade darker
            x = x0 + w * rng.uniform(.15, .85); pts = [(x, y0)]; y = y0
            for _ in range(int(rng.integers(2, 4))):
                y += h * rng.uniform(.18, .34); nx = np.clip(x + w * rng.choice([-1, 1]) * rng.uniform(.08, .20), x0 + .12 * w, x1 - .12 * w)
                pts += [(x, y), (nx, y)]; x = nx
            pts.append((x, y1)); lane = [p[0] for p in pts]; side = x0 if rng.random() < .5 else x1
            for (ax, ay), (bx, by) in zip(pts, pts[1:]):         # the joint may pass under covers, not through other detail
                r = [round(v) for v in (min(ax, bx) - 5, max(min(ay, by) - 5, 0), max(ax, bx) + 5, min(max(ay, by) + 5, self.h))]
                if used[r[1]:r[3]][:, np.arange(r[0], r[2]) % self.w].any(): return False
            for (ax, ay), (bx, by) in zip(pts, pts[1:]):
                r = [round(v) for v in (min(ax, bx) - 9, max(min(ay, by) - 9, 0), max(ax, bx) + 9, min(max(ay, by) + 9, self.h))]
                used[r[1]:r[3], np.arange(r[0], r[2]) % self.w] = True
            top, end = self.rows((y0, y1), 1); at = slice(top, end)
            a = self.draw(lambda d, ox, oy: d.polygon([(px + ox, py + oy) for px, py in pts + [(side, y1), (side, y0)]], fill=255), (top, end)) / 255 * face[at]
            self.tone[at] *= 1 - .075 * a; self.relief[at] += .012 * a
            self.groove([pts], .085, inner)
        elif kind == 'stripes':
            n = int(rng.integers(3, 6)); x = rng.uniform(x0 + .5 * k, x1 - (.5 + .3 * n) * k); a, b = sorted(rng.uniform(.06, .94, 2))
            if b - a < .4 or not self.free((x - .2 * k, y0 + h * a - 4, x + (n - 1) * .3 * k + .2 * k, y0 + h * b + 4), inner, used): return False
            for j in range(n): self.groove([[(x + j * .30 * k, y0 + h * a), (x + j * .30 * k, y0 + h * (b - (b - a) * .12 * (j % 3)))]], .10, inner, .045, .62)
        elif kind == 'hatch':
            self.block((box[0] - .09 * k, box[1] - .09 * k, box[2] + .09 * k, box[3] + .09 * k), inner, -.05, .42, round_by=.25)
            self.block(box, inner, .06, 2.32, round_by=.20)
            self.block((cx + a * .45, cy - .22 * k, cx + a * .70, cy + .22 * k), inner, -.03, .5, round_by=.05)
            self.rivets([(cx + u * (a - .16 * k), cy + v * (b - .16 * k)) for u in (-1, 1) for v in (-1, 0, 1)], inner, .05)
        elif kind == 'vent':
            n = round(b / (.17 * k)); self.block((cx - a - .12 * k, cy - b - .12 * k, cx + a + .12 * k, cy + b + .12 * k), inner, .02, .84, round_by=.1)
            for j in range(n): self.block((cx - a, cy - b + (j * .34 + .06) * k, cx + a, cy - b + (j * .34 + .26) * k), inner, -.06, .28, round_by=.03)
        elif kind == 'bay':
            self.block((box[0] - .1 * k, box[1] - .1 * k, box[2] + .1 * k, box[3] + .1 * k), inner, .03, .88, round_by=.3)
            self.block(box, inner, -.12, 1, paint='Dark recess', round_by=.22); self.clutter(rng, box, inner)
        elif kind == 'boxes':
            for v in (-1, 0, 1) if b > .7 * k else (-.6, .6):
                y = cy + v * b * .66; self.block((cx - a, y - .20 * k, cx + a, y + .20 * k), inner, .08, .95, round_by=.06); self.block((cx + a * .2, y - .11 * k, cx + a * .75, y + .11 * k), inner, -.03, .45, round_by=.03)
        elif kind == 'port':
            for r, up, tone in ((.52, -.04, .5), (.42, .06, 1.9), (.20, -.05, .45)):
                self.block((cx - r * k, cy - r * k, cx + r * k, cy + r * k), inner, up, tone, round_by=r)
        elif kind == 'conduit':
            n = int(rng.integers(2, 4)); x = rng.uniform(x0 + .5 * k, x1 - (.5 + .26 * n) * k)
            if not self.free((x - .2 * k, y0 + .14 * k, x + .9 * k, y1 - .14 * k), inner, used): return False
            for j in range(n): self.block((x + j * .26 * k, y0 + .16 * k, x + (j * .26 + .17) * k, y1 - .16 * k), inner, .055, .93, paint='Steel' if j == 1 else None, round_by=.08)
            for y in np.arange(y0 + .7 * k, y1 - .5 * k, 1.5 * k): self.block((x - .10 * k, y, x + (n * .26 + .02) * k, y + .20 * k), inner, .03, .80, round_by=.03)
        return True

    def clutter(self, rng, box, mask, count=9):
        """Small machinery packed in a recess."""
        x0, y0, x1, y1 = box; w, h, g = x1 - x0, y1 - y0, .07 * self.k
        for _ in range(count):
            p, q = rng.uniform(.14, .34) * w, rng.uniform(.10, .26) * h; x, y = rng.uniform(x0 + g, x1 - g - p), rng.uniform(y0 + g, y1 - g - q)
            self.block((x, y, x + p, y + q), mask, rng.uniform(.03, .07), rng.uniform(.75, 1.2), paint=rng.choice(['Steel', 'Steel', 'Bell alloy']), round_by=.04)

    def lamps(self):
        yy, xx = np.mgrid[0:self.h, 0:self.w]
        for ident, p in self.panels.items():
            if p['paint'] not in ('Amber lamp', 'Red lamp'): continue
            x0, y0, x1, y1 = p['box']; m = self.on(ident)
            if not m.any(): continue
            dx = (xx[m] - (x0 + x1) / 2 + self.w / 2) % self.w - self.w / 2
            d = (np.abs(dx / ((x1 - x0) / 2)) ** 3 + np.abs((yy[m] - (y0 + y1) / 2) / ((y1 - y0) / 2)) ** 3) ** (1 / 3)
            hot, rim = (((1, .93, .58), (1, .56, .05)) if p['paint'] == 'Amber lamp' else ((1, .30, .16), (.86, .03, .01)))
            f = np.clip(d / .9, 0, 1)[:, None] ** 1.6; lens = (np.array(hot) * (1 - f) + np.array(rim) * f).astype('f4')
            inside = np.clip((1.02 - d) / .10, 0, 1)[:, None]
            dark = np.array(PAINT['Dark recess'][0], 'f4') / 255
            self.color[m] = dark + (lens * .95 - dark) * inside; self.glow[m] = lens * inside
            self.relief[m] += .05 * np.clip(1 - d, 0, 1)

    # ---- weather and output -------------------------------------------------------------------
    def finish(self, shade, soot):
        """shade and soot run down the strip: how sheltered, and how burnt, each row is."""
        k, rng, shape = self.k, self.rng, (self.h, self.w); lit = self.glow.max(-1) > .02
        h = smooth(self.relief, .9); near, wide = smooth(self.relief, .10 * k), smooth(self.relief, .035 * k)
        blot, grain = noise(rng, shape, .9 * k, .9 * k, 3), noise(rng, shape, 1.2, 1.2)
        speck = noise(rng, shape, .05 * k, .05 * k, 2)
        crevice = np.clip((near - h) / .022, 0, 1); ridge = np.clip((h - wide) / .010, 0, 1)
        deep = np.clip((smooth(self.lift, .35 * k) - self.lift) / .20, 0, 1)
        # grime washes aft out of every seam, in broken streaks
        col = noise(rng, (1, self.w), .1, .06 * k)[0]; source = crevice * np.clip(.35 + .5 * col + .35 * blot, 0, 1.3)
        run = np.zeros(self.w, 'f4'); streak = np.empty(shape, 'f4'); keep = math.exp(-1 / (1.5 * k))
        for y in range(self.h): run = np.maximum(run * keep, source[y]); streak[y] = run
        streak = smooth(streak, (3, 1.1)) * np.clip(.75 + .35 * noise(rng, shape, 1.6 * k, .05 * k), 0, 1.4)
        c = self.color * self.tone[..., None]
        c = c * (1 + .030 * blot + .012 * grain)[..., None]
        chip = np.clip(ridge * self.chip * np.clip(speck * .9 + .15 * blot - .10, 0, 1) * 1.2, 0, .85)[..., None]
        c = c + (BARE - c) * chip
        dirt = np.clip(.40 * crevice + .34 * streak + .06 * np.clip(blot, 0, 2), 0, .8)[..., None]
        c = c * (1 - dirt) + c * GRIME / .20 * dirt * .45
        shade, soot = shade[:, None], np.clip(soot[:, None] * (1 + .22 * blot + .25 * col[None]), 0, 1)
        c = c * ((1 - .42 * deep) * shade)[..., None]
        c = c + (np.array((.075, .062, .052), 'f4') - c) * (soot * .86)[..., None]
        c = np.where(lit[..., None], self.color, c)
        s = np.clip(self.shine * (1 + .10 * speck + .10 * blot) * (1 - .75 * dirt[..., 0]) + .32 * chip[..., 0], 0, 1) * (1 - .7 * soot) * (.5 + .5 * shade)
        spill = np.stack([smooth(self.glow[..., i], .30 * k) + .5 * smooth(self.glow[..., i], .8 * k) for i in range(3)], -1)
        e = np.where(lit[..., None], self.glow, np.clip(spill * c * 1.1, 0, .5))
        gy, gx = np.gradient(np.pad(h, ((0, 0), (2, 2)), 'wrap')); gy, gx = gy[:, 2:-2] * k, gx[:, 2:-2] * k
        n = np.stack([-gx, -gy, np.ones_like(gx)], -1); n /= np.linalg.norm(n, axis=-1, keepdims=True)
        return {'d': np.clip(c, 0, 1), 's': np.repeat(s[..., None], 3, -1), 'e': np.clip(e, 0, 1), 'n': n}


def envelope_shade(layout):
    """How sheltered each strip row is by wider parts of the rocket fore or aft of it."""
    rows = {}; profile = []; at = 0.0
    for name in ('deck', 'hull', 'upper', 'nose'):
        info = layout['strips'][name]; pts = info['profile'][:-1] if name == 'deck' else info['profile']
        for a, r in pts: profile.append((at + a / layout['density'], r))
        rows[name] = at; at += pts[-1][0] / layout['density']
    s, r = np.array(profile).T
    grid = np.arange(0, at, .05); radius = np.interp(grid, s, r); shade = np.ones_like(grid)
    for i, g in enumerate(grid):
        d = np.abs(grid - g); near = (d > .02) & (d < 4.5)
        steep = np.clip((radius[near] - radius[i]) / (d[near] + .15) - .24, 0, 1).max(initial=0)      # .24: the cone's own taper
        shade[i] = 1 - .62 * steep
    out = {}
    for name, start in rows.items():
        info = layout['strips'][name]; h = info['h'] * SS
        along = start + (h - .5 - np.arange(h)) / (layout['density'] * SS)
        out[name] = gaussian_filter(np.interp(along, grid, shade), 4).astype('f4')
    return out


def paint_strip(name, info, density, shade):
    strip = Strip(name, info, density); k = strip.k; h = strip.h; full = np.ones((h, strip.w), 'f4')
    up = (h - .5 - np.arange(h)) / k                         # metres from the aft end
    soot = np.zeros(h, 'f4')
    if name in ('hull', 'upper', 'nose'):
        for ident, panel in list(strip.panels.items()):
            if ' plate ' in panel['name'] or panel['name'] in ('Repair panel face', 'Lower service hatch panel', 'Hatch inset', 'Command inset') or panel['name'].endswith(('machinery well tray', 'machinery well cover')): strip.dress(ident, panel) if ' plate ' in panel['name'] else trim(strip, ident, panel)
        if name == 'hull': soot = .20 * np.exp(-up / 2.2)
    if name == 'nose':
        tip = (strip.color[..., 0] == np.float32(PAINT['Bright trim'][0][0] / 255)).astype('f4'); tip[h // 2:] = 0
        strip.groove([[(-9, h - v * k), (strip.w + 9, h - v * k)] for v in (17.9, 19.6, 21.6)], .09, tip, .05, .5)
        strip.groove([[((i + .5 * j) * strip.w / 4, h - a * k), ((i + .5 * j) * strip.w / 4, h - b * k)] for i in range(5) for j, (a, b) in enumerate(((15.5, 17.9), (17.9, 19.6)))], .09, tip, .04, .45)
        strip.rivets([((i + .5) * strip.w / 28, h - v * k) for i in range(28) for v in (17.65, 18.15)], tip, .06)
    if name == 'deck':
        plain = (strip.lift < .012).astype('f4'); n = 12
        strip.groove([[((i + .0) * strip.w / n, 0), (i * strip.w / n, h)] for i in range(n + 1)], .11, plain, .05, .5)
        for at in (3.95, 4.9): strip.groove([[(-9, h - at * k), (strip.w + 9, h - at * k)]], .09, plain, .05, .5)
        strip.rivets([((i + .5) * strip.w / 72, h - at * k) for i in range(72) for at in (3.65, 5.2, .35)], plain, .07)
        for i in range(n):
            x = (i + .22) * strip.w / n
            if i % 3 == 0:
                for j in range(4): strip.block((x, h - (4.75 - j * .19) * k, x + 1.6 * k, h - (4.66 - j * .19) * k), plain, -.05, .4, round_by=.02)
        soot = .50 * np.exp(-up / 1.6)
    if name == 'can':
        body = (strip.lift < .025).astype('f4'); ceramic = np.isclose(strip.color[..., 0], 62 / 255, atol=.01).astype('f4')
        ring = [h - (v - 3.0) * 97 / 77.58216095 * k for v in (3.35, 5.05, 9.95, 12.35)]
        strip.groove([[(-9, y), (strip.w + 9, y)] for y in ring], .10, body, .05, .55)
        strip.rivets([((i + .5) * strip.w / 24, y + d * k) for i in range(24) for y in ring for d in (-.24, .24)], body, .06)
        y0, y1 = h - 6.6 * 1.25029 * k, h - 2.4 * 1.25029 * k; rows = 9
        for j in range(rows + 1): strip.groove([[(-9, y0 + (y1 - y0) * j / rows), (strip.w + 9, y0 + (y1 - y0) * j / rows)]], .05, ceramic, .03, .45)
        for j in range(rows): strip.groove([[((i + .5 * (j % 2)) * strip.w / 18, y0 + (y1 - y0) * j / rows), ((i + .5 * (j % 2)) * strip.w / 18, y0 + (y1 - y0) * (j + 1) / rows)] for i in range(19)], .05, ceramic, .03, .45)
        for i in range(162):
            j = int(strip.rng.integers(rows)); c = int(strip.rng.integers(18)); x = (c + .5 * (j % 2)) * strip.w / 18
            strip.block((x, y0 + (y1 - y0) * j / rows, x + strip.w / 18, y0 + (y1 - y0) * (j + 1) / rows), ceramic, 0, strip.rng.uniform(.88, 1.12), round_by=0)
        for i in range(4):      # access covers between the casing seams
            x = (i + .5) * strip.w / 4; y = h - 8.0 * 1.25029 * k
            strip.block((x - .55 * k, y - .8 * k, x + .55 * k, y + .8 * k), body, -.04, .5, round_by=.2)
            strip.block((x - .47 * k, y - .72 * k, x + .47 * k, y + .72 * k), body, .05, 1.9, round_by=.16)
        shade = (1 - .50 * np.exp(-(h / k - up) / 1.7)).astype('f4'); soot = .72 * np.exp(-up / 2.4)
    if name in ('bell', 'throat'):
        strip.color[strip.ident == 0] = np.array(PAINT['Bell liner'][0], 'f4') / 255
        if name == 'bell':
            prof = [p[0] * SS / k for p in info['profile']]; outer = up > prof[3]
            tint = np.exp(-(up - prof[3]) / 1.1)[:, None, None] * outer[:, None, None]
            strip.color = strip.color * (1 - .55 * tint) + strip.color * np.array((1.15, .86, .72), 'f4') * .55 * tint      # heat colour at the lip
            strip.color[~outer] = np.array((86, 68, 52), 'f4') / 255
            strip.groove([[(i * strip.w / 40, h), (i * strip.w / 40, h - prof[1] * k)] for i in range(41)], .05, full, .03, .35)
            soot = np.where(outer, .38 * np.exp(-(up - prof[3]) / .9), .25 + .55 * np.clip(1 - up / prof[1], 0, 1)).astype('f4')
        else:
            soot = np.full(h, .70, 'f4')
            strip.groove([[(-9, h - v * k), (strip.w + 9, h - v * k)] for v in (.5, 1.0, 1.5, 2.0)], .10, full, .05, .5)
    if shade is None: shade = np.ones(h, 'f4')
    strip.lamps()
    return strip.finish(shade, soot)


def trim(strip, ident, panel):
    """Small covers: bolted corners and a raised rim."""
    k = strip.k; x0, y0, x1, y1 = panel['box']; m = .20 * k; inner, face = strip.on(ident, 5), strip.on(ident); rng = np.random.default_rng(ident)
    strip.tone[face] *= rng.uniform(.92, 1.04)
    strip.rivets([(x, y) for x in (x0 + m, (x0 + x1) / 2, x1 - m) for y in (y0 + m, (y0 + y1) / 2, y1 - m) if (x, y) != ((x0 + x1) / 2, (y0 + y1) / 2)], inner, .05)
    if panel['name'].endswith('tray'):
        strip.clutter(rng, panel['box'], inner, 16)
    elif panel['name'] == 'Command inset':
        strip.groove([[(x0, y), (x1, y)] for y in np.linspace(y0, y1, 8)[1:-1]], .08, inner, .04, .4)
    elif y1 - y0 > 2.4 * k:
        strip.groove([[(x0, y0 + (y1 - y0) * f), (x1, y0 + (y1 - y0) * f)] for f in ((.33,) if rng.random() < .5 else (.7,))], .06, inner, .035, .4)


def paint_under(size, density):
    """Underside of the engine deck: ribs, rings and soot round the eight engine sockets."""
    n = size * SS; k = n * .49 / (9.6 * 97 / 77.58216095); y, x = np.mgrid[0:n, 0:n] - (n - 1) / 2; r, a = np.hypot(x, y) / k, np.arctan2(y, x)
    rng = np.random.default_rng(6); blot = noise(rng, (n, n), 14, 14, 3); relief = np.zeros((n, n), 'f4')
    rib = np.abs((a / (math.tau / 16) + .5) % 1 - .5) * math.tau / 16 * r
    relief += .10 * (rib < .16) - .06 * (np.abs(r - 3.5) < .10) - .06 * (np.abs(r - 11.2) < .10)
    socket = np.min([np.hypot(x / k - 8.752 * math.cos(math.tau * i / 8), y / k - 8.752 * math.sin(math.tau * i / 8)) for i in range(8)], 0)
    relief += .10 * ((socket > 2.8) & (socket < 3.5)); relief = gaussian_filter(relief, 1)
    c = np.array(PAINT['Steel'][0], 'f4') / 255 * .62 * (1 + .06 * blot)[..., None] * np.clip(.45 + .12 * socket, .45, 1)[..., None]
    c = c * (1 - .5 * np.clip((gaussian_filter(relief, 5) - relief) / .03, 0, 1))[..., None]
    gy, gx = np.gradient(relief); v = np.stack([-gx * k, -gy * k, np.ones_like(gx)], -1); v /= np.linalg.norm(v, axis=-1, keepdims=True)
    return {'d': np.clip(c, 0, 1), 's': np.full((n, n, 3), .14, 'f4'), 'e': np.zeros((n, n, 3), 'f4'), 'n': v}


def halve(a):
    h, w = a.shape[:2]; return a.reshape(h // SS, SS, w // SS, SS, 3).mean((1, 3))


def paint():
    layout = json.loads((TEXTURES / 'paint-layout.json').read_text(encoding='utf-8')); size, density = layout['size'], layout['density']
    fill = {'d': (.42, .40, .35), 's': (.15,) * 3, 'e': (0, 0, 0), 'n': (0, 0, 1)}
    atlas = {k: np.tile(np.array(v, 'f4'), (size, size, 1)) for k, v in fill.items()}
    shades = envelope_shade(layout)

    def place(maps, info, wrap):
        for suffix, a in maps.items():
            a = halve(a); x, y, g = info['x'], info['y'], 3
            if wrap: a = np.pad(a, ((0, 0), (wrap + g, wrap + g), (0, 0)), 'wrap')
            else: a = np.pad(a, ((0, 0), (g, g), (0, 0)), 'edge')
            a = np.pad(a, ((g, g), (0, 0), (0, 0)), 'edge'); atlas[suffix][y - g:y - g + a.shape[0], x - g:x - g + a.shape[1]] = a
    strips = {n: i for n, i in layout['strips'].items() if n not in ('under', 'hidden')}
    with ProcessPoolExecutor(4) as pool:         # strips are independent and seeded by name
        jobs = {n: pool.submit(paint_strip, n, i, density, shades.get(n)) for n, i in strips.items()}
        for name, job in jobs.items(): place(job.result(), strips[name], strips[name]['pad'] // 2)
    under = layout['strips']['under']; place(paint_under(under['w'], density), under, 0)
    for suffix, a in atlas.items():
        if suffix == 'n': a = a / np.linalg.norm(a, axis=-1, keepdims=True) * .5 + .5
        im = Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype('u1'))
        if suffix in ('s', 'e'): im = im.resize((size // 2, size // 2), Image.BOX)
        im.save(TEXTURES / ('cr06rok_%s.png' % suffix), optimize=True)


if __name__ == '__main__':
    paint()
