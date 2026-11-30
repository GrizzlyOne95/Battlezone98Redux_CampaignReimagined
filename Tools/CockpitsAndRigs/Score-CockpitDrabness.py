"""Cheap "drabness score" for the custom cockpits (Assets/Models/*_cockpit.mesh).

Renders each cockpit textured (Render-CockpitEye.py --textured) from the forward and down views,
keeps only cockpit pixels (not the sky-blue background), pools both views and measures:
  lum_std  std of luminance (0-1)            flat/uniform interiors score low
  lum_mean mean luminance (0-1)              very dark interiors score low
  chroma   std of chroma (max-min RGB)       one-colour washes score low
  hues     hue bins (12 x 30 deg) holding >= 3% of cockpit pixels with saturation > .15
  detail   mean |Laplacian| of luminance over cockpit pixels (panel edges, buttons, screens)
Score (0-100) = 100 * (.30*min(lum_std/.20,1) + .15*min(lum_mean/.30,1)
                      + .25*(.5*min(chroma/.10,1) + .5*min(hues/4,1)) + .30*min(detail/.15,1))
The reference values (.20 / .30 / .10 / 4 / .15) are rough "this is clearly busy" levels, not fitted.
Flagged = score below --ratio (default .6) of the mean score of the reference cockpits (avrckt, avtank).

  Score-CockpitDrabness.py                 all cockpits
  Score-CockpitDrabness.py cvtnk svtank --sheet out.jpg --json out.json
"""
import argparse, importlib.util, json, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('render_cockpit_eye', HERE / 'Render-CockpitEye.py')
rce = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rce)

BG = np.array([0.53, 0.62, 0.72], np.float32)
REFERENCE = ('avrckt', 'avtank')
VIEWS = ('forward', 'down')


def laplacian(lum):
    p = np.pad(lum, 1, mode='edge')
    return np.abs(4 * lum - p[:-2, 1:-1] - p[2:, 1:-1] - p[1:-1, :-2] - p[1:-1, 2:])


def measure(images):
    lums, chromas, sats, hues, laps = [], [], [], [], []
    for im in images:
        a = np.asarray(im.convert('RGB'), np.float32) / 255
        bg = (np.abs(np.round(a * 255) - np.round(BG * 255)) < 1.5).all(2)
        # label text sits in the top-left corner; ignore it
        bg[:20, :140] = True
        mask = ~bg
        mx, mn = a.max(2), a.min(2)
        lum = a @ np.array([.2126, .7152, .0722], np.float32)
        lap = laplacian(lum)
        # drop pixels whose Laplacian touches background (silhouette edge is not detail)
        inner = mask.copy()
        for sh in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            inner &= np.roll(mask, sh, axis=(0, 1))
        sat = (mx - mn) / np.maximum(mx, 1e-4)
        r, g, b = a[..., 0], a[..., 1], a[..., 2]
        d = np.maximum(mx - mn, 1e-6)
        h = np.where(mx == r, ((g - b) / d) % 6, np.where(mx == g, (b - r) / d + 2, (r - g) / d + 4)) * 60
        lums.append(lum[mask]); chromas.append((mx - mn)[mask]); sats.append(sat[mask]); hues.append(h[mask]); laps.append(lap[inner])
    lum, chroma, sat, hue, lap = map(np.concatenate, (lums, chromas, sats, hues, laps))
    n = max(len(lum), 1)
    bins = np.bincount((hue[sat > .15] // 30).astype(int) % 12, minlength=12)
    hues_n = int((bins >= .03 * n).sum())
    m = dict(coverage=n / sum(im.width * im.height for im in images),
             lum_std=float(lum.std()) if len(lum) else 0., lum_mean=float(lum.mean()) if len(lum) else 0.,
             chroma=float(chroma.std()) if len(lum) else 0., hues=hues_n,
             detail=float(lap.mean()) if len(lap) else 0.)
    m['score'] = 100 * (.30 * min(m['lum_std'] / .20, 1) + .15 * min(m['lum_mean'] / .30, 1)
                        + .25 * (.5 * min(m['chroma'] / .10, 1) + .5 * min(hues_n / 4, 1))
                        + .30 * min(m['detail'] / .15, 1))
    return m


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('units', nargs='*', help='unit names (default: every Assets/Models/*_cockpit.mesh)')
    ap.add_argument('--width', type=int, default=480)
    ap.add_argument('--game', default=rce.DEFAULT_GAME)
    ap.add_argument('--ratio', type=float, default=.6, help='flag below this fraction of the reference mean')
    ap.add_argument('--sheet', help='write a contact sheet of the textured forward views')
    ap.add_argument('--json', help='write results as JSON')
    a = ap.parse_args()
    units = a.units or sorted(p.name[:-len('_cockpit.mesh')] for p in (rce.ROOT / 'Assets/Models').glob('*_cockpit.mesh'))
    rows, fwd = [], {}
    for u in units:
        mesh = rce.find_mesh(u)
        eye, basis = rce.eye_of(mesh)
        shots = []
        for v in VIEWS:
            yaw, pitch = rce.VIEWS[v]
            shots.append(rce.render(mesh, eye, basis, yaw, pitch, None, a.width, u + ' ' + v, True, a.game))
        fwd[u] = shots[0]
        rows.append(dict(unit=u, **measure(shots)))
    refs = [r['score'] for r in rows if r['unit'] in REFERENCE]
    ref_mean = float(np.mean(refs)) if refs else None
    thr = a.ratio * ref_mean if ref_mean else None
    for r in rows:
        r['flag'] = bool(thr is not None and r['score'] < thr)
    rows.sort(key=lambda r: r['score'])
    print('%-9s %6s %7s %8s %7s %5s %7s %6s' % ('unit', 'score', 'lumstd', 'lummean', 'chroma', 'hues', 'detail', 'cover'))
    for r in rows:
        print('%-9s %6.1f %7.3f %8.3f %7.3f %5d %7.4f %6.2f %s' % (
            r['unit'], r['score'], r['lum_std'], r['lum_mean'], r['chroma'], r['hues'], r['detail'], r['coverage'],
            'FLAG' if r['flag'] else ''))
    if thr is not None:
        print('reference mean (%s) = %.1f, flag threshold = %.1f' % ('+'.join(REFERENCE), ref_mean, thr))
    if a.json:
        Path(a.json).write_text(json.dumps(dict(referenceMean=ref_mean, threshold=thr, units=rows), indent=1))
    if a.sheet:
        cols = 4
        w, h = next(iter(fwd.values())).size
        order = [r['unit'] for r in rows]
        sheet = Image.new('RGB', (cols * w, -(-len(order) // cols) * h))
        score = {r['unit']: r for r in rows}
        for i, u in enumerate(order):
            im = fwd[u].copy()
            ImageDraw.Draw(im).rectangle((0, 0, 200, 20), fill=(0, 0, 0))
            ImageDraw.Draw(im).text((6, 5), '%s  %.1f%s' % (u, score[u]['score'], ' FLAG' if score[u]['flag'] else ''), fill=(255, 255, 255))
            sheet.paste(im, ((i % cols) * w, (i // cols) * h))
        sheet.save(a.sheet, quality=88)
        print(Path(a.sheet).resolve())


if __name__ == '__main__':
    main()
