"""The live instrument layer: every kit cockpit has it, it is the only thing that changed, and it rebuilds exactly."""
import re, subprocess, sys, unittest
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import numpy as np
import livecockpits as lc

def plain(sub): g = sub.geometry; return sub.material, sub.uses_shared_vertices, sub.use32bit, sub.operation, sub.name, list(sub.bone_assignments), g.vertex_count, list(g.elements), {k: (b.vertex_size, b.data) for k, b in g.buffers.items()}      # everything but the triangle list and file offsets


def check(path):
    """-> list of what is wrong with one shipped cockpit"""
    bad = []; data = path.read_bytes(); r = lc.receipts().get(path.relative_to(lc.ROOT).as_posix())
    if r is None: return [path.name + ': no receipt']
    if lc.digest(data) != r['live']: return [path.name + ': differs from its receipt; run Build-LiveCockpits.py']
    base = lc.still(data); a, b = lc.ogre.read_mesh(base), lc.ogre.read_mesh(data)
    if lc.digest(base) != r['still']: bad.append('taking the layer off does not give the earlier stage')
    if lc.live(base)[0] != data: bad.append('does not rebuild to the same bytes')
    if len(b.submeshes) != len(a.submeshes) + 1 or b.submeshes[-1].material not in lc.LIVE: bad.append('the live layer is not the one extra, last submesh')
    for s, t in zip(a.submeshes, b.submeshes):
        if plain(s) != plain(t): bad.append(s.material + ' changed')
        gone = len(s.indices) // 3 - len(t.indices) // 3
        if gone != (sum(len(rows) for _, rows in r['needles']) if s.material in lc.KITS else 0): bad.append(s.material + ' lost triangles that are not needles')
    g = b.submeshes[-1].geometry; P = np.asarray(g.attribute(1), float); T = np.asarray(b.submeshes[-1].indices).reshape(-1, 3)
    if not all(np.isfinite(np.asarray(g.attribute(k, i), float)).all() for k, i in ((1, 0), (4, 0), (7, 0), (7, 1), (7, 2), (7, 3))): bad.append('not finite')
    if (np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1) < 1e-12).any(): bad.append('empty triangles')
    odfs = list((lc.ROOT / 'ODF').rglob(path.name.split('_')[0] + '.odf')); keys = sum(k.startswith('hardpoint_') for k in r['instruments'])
    hard = {int(n) for n in re.findall(r'(?im)^\s*weaponHard(\d)\s*=\s*"?G', odfs[0].read_text(errors='ignore'))} if odfs else None
    if hard is None or (keys and hard != set(range(1, keys + 1))) or (hard and not keys): bad.append('%d weapon keys, but the ship has hardpoints %s' % (keys, hard))
    return [path.name + ': ' + x for x in bad]


class Live(unittest.TestCase):
    def test_cockpits(self):
        paths = lc.cockpits(); self.assertEqual({p.relative_to(lc.ROOT).as_posix() for p in paths}, set(lc.receipts()))
        with ProcessPoolExecutor(6) as pool: self.assertEqual([x for r in pool.map(check, paths) for x in r], [])

    def test_shader(self):
        names = {x.split()[1] for x in (lc.ROOT / 'Materials/CR_cockpit_live.material').read_text().splitlines() if x.startswith('material ')}
        self.assertEqual(names, set(lc.LIVE))
        lua = (lc.ROOT / 'Scripts/CRCockpitLive.lua').read_text()
        order = [x for x in __import__('re').search(r'local TILES = \{(.*?)\}', lua, 16).group(1).replace('"', '').replace('\n', ' ').split(',')]
        self.assertEqual([x.strip() for x in order if x.strip()], list(lc.livelayer.TILES), 'the Lua and the mesh must number the caption tiles alike')


if __name__ == '__main__': unittest.main()
