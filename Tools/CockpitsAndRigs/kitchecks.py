"""Checks for cabins built from the modelled cockpit kits (kithardware.py), shared by the cockpit tests."""
import numpy as np
import cockpitkit as ck

KITS = {v: k for k, v in ck.MATERIAL.items()}
RESIZED = {'frame', 'body', 'trim', 'rubber', 'armor', 'teal', 'floor', 'seat', 'plate_cream', 'plate_teal', 'louvre', 'slat', 'cable', 'cable_red'}      # strips, plates and hoses made to any size
_parts = {}


def is_kit(material): return material in KITS


def keys(uv): return [tuple(sorted(map(tuple, t))) for t in np.rint(np.asarray(uv, float) * 65536).astype(int).tolist()]


def sheet(name):
    """every triangle of the kit's parts by its place on the sheet -> edge lengths (mm)"""
    if name not in _parts:
        d = {}
        for part, (p, _, t) in ck.Kit(name).LOW.items():
            if part in RESIZED: continue
            for key, tri in zip(keys(t), p): d.setdefault(key, []).append(edges(tri))
        _parts[name] = d
    return _parts[name]


def edges(tri):
    """sorted edge lengths: they fix a triangle's shape without relying on which corner comes first"""
    q = np.asarray(tri, float); return np.sort(np.linalg.norm(np.roll(q, -1, 0) - q, axis=1))


def parts(check, sub, label, least=1500, smallest=.6, largest=2.8):
    """compiled mesh: every modelled part is a uniform copy of its original (round dials, unstretched lettering) at a readable size"""
    p = ck_values(sub, 'POSITION'); uv = ck_values(sub, 'TEXTURE_COORDINATES')[:, :2]; ix = sub.index_array.reshape(-1, 3); known = sheet(KITS[sub.material_name]); seen = 0; low, high = 9., 0.
    for key, t in zip(keys(uv[ix]), ix):
        if key not in known: continue
        e = edges(p[t]) * 1000; best = None
        for o in known[key]:
            if o.min() < .8: continue       # slivers carry float noise
            r = e / o; best = min(best or (9., 0.), (r.max() / r.min(), float(r.mean())))
        if best is None: continue
        seen += 1; low, high = min(low, best[1]), max(high, best[1])
        check(best[0] < 1.03, f'{label}: modelled kit part is stretched or skewed ({best[0]:.3f})')
    check(seen >= least, f'{label}: only {seen} triangles of modelled kit parts reached the mesh')
    check(smallest <= low and high <= largest, f'{label}: kit parts scaled {low:.2f} to {high:.2f}, unreadable or oversized')
    return dict(partTriangles=seen, scale=[round(low, 2), round(high, 2)])


def panels(check, meta, sub, label, **kw):
    """receipt + mesh: flat instrument housings that each carry real boards"""
    for panel in meta['panels']:
        q = np.array(panel['points']); n = np.cross(q[1] - q[0], q[2] - q[0]); n /= np.linalg.norm(n)
        check(abs((q - q[0]) @ n).max() < 1e-8, label + ': housing mounting face is planar, no self-intersection')
        check(panel['chart'] == 'armor' or len(panel['boards']) > 0, label + ': instrument housing without instruments')
    check(sum(len(p['boards']) for p in meta['panels']) >= 5, label + ': enough instrument boards')
    return parts(check, sub, label, **kw)


def ck_values(sub, semantic):
    import reddevilcockpit as shared
    return shared.values(sub.vertex_data, getattr(shared.om.VES, semantic))
