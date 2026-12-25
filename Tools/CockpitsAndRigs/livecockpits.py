"""The live instrument layer on the shipped kit cockpits: radar, needles, bars, horizon, lamps and caption tiles.

It is the last build stage, after the weapon rigs. Each cockpit gets one extra submesh, material <kit>Live, always
last; the kit's modelled needles are taken out of its index list, because the shader draws the moving ones. Nothing
else changes, so still(data) gives back the cockpit as every earlier stage left it, and the older Test-*.py suites
read their cockpits through it. Which triangles went is kept in References/LiveCockpits/build.json.
"""
import hashlib, json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent)); sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import numpy as np
import cockpitkit, livelayer, ogrelayout
import weaponrigs
ogre = weaponrigs.ogre

ROOT = Path(__file__).resolve().parents[2]
RECEIPT = ROOT / 'References/LiveCockpits/build.json'
KITS = {'CRV/NSDFCockpitKit': 'nsdf', 'CRV/CCACockpitKit': 'cca', 'CRV/CRACockpitKit': 'cra', 'CRV/BlackDogCockpitKit': 'bdog'}
LIVE = {k + 'Live': k for k in KITS}
# position and normal in stream 0, everything else in stream 1: skinned streams must not mix (Tools/ogrelayout.py)
LAYOUT = [(0, 2, 1, 0, 0), (0, 2, 4, 12, 0), (1, 1, 7, 0, 0), (1, 3, 7, 8, 1), (1, 3, 7, 24, 2), (1, 3, 7, 40, 3)]

digest = lambda data: hashlib.sha256(data).hexdigest()
encode = lambda mesh: ogrelayout.convert(ogre.write_mesh(mesh))[0]
receipts = lambda: json.loads(RECEIPT.read_text()) if RECEIPT.exists() else {}


def cockpits():
    """every shipped mesh that shows a kit cockpit"""
    found = [p for p in sorted((ROOT / 'Assets/Models').glob('*_cockpit.mesh')) + sorted((ROOT / 'Assets/ModelFixes').glob('*_c.mesh'))]
    return [p for p in found if any(k.encode() in p.read_bytes() for k in KITS)]


def is_live(mesh): return bool(mesh.submeshes) and mesh.submeshes[-1].material in LIVE


def still(data):
    """the cockpit without the live layer: the last submesh off, the kit's needles back where they were"""
    mesh = ogre.read_mesh(data)
    if not is_live(mesh): return data
    kit = LIVE[mesh.submeshes.pop().material]; key = digest(data); record = next((r for r in receipts().values() if r['live'] == key), None)
    if record is None: raise RuntimeError('this live cockpit is not in References/LiveCockpits/build.json: run Build-LiveCockpits.py')
    sub = next(s for s in mesh.submeshes if s.material == kit); index = np.asarray(sub.indices).reshape(-1, 3)
    for at, rows in record['needles']: index = np.insert(index, at, rows, axis=0)      # in ascending order, each at its place in the finished list
    sub.indices = tuple(int(i) for i in index.ravel()); return encode(mesh)


_parts = {}
def parts(material):
    if material not in _parts:
        name = next(n for n, m in cockpitkit.MATERIAL.items() if m == material)
        _parts[material] = {n: (p.reshape(-1, 3), t.reshape(-1, 2)) for n, (p, _, t) in cockpitkit.Kit(name).LOW.items()}
    return _parts[material]


def layer(mesh):
    """-> kit submesh, livelayer's arrays for it"""
    sub = next(s for s in mesh.submeshes if s.material in KITS); g = sub.geometry; a = lambda sem: np.asarray(g.attribute(sem), float)
    return sub, livelayer.layer(a(1), a(4), a(7)[:, :2], np.asarray(sub.indices).reshape(-1, 3), parts(sub.material), KITS[sub.material], True)


def live(data):
    """-> the still cockpit with its live layer, and the receipt that undoes it"""
    mesh = ogre.read_mesh(data); assert not is_live(mesh)
    sub, (A, J, drop, count, used) = layer(mesh); index = np.asarray(sub.indices).reshape(-1, 3)
    bones = {(b, w) for v, b, w in sub.bone_assignments if v in set(used.tolist())}; assert len(bones) == 1, ('the instruments hang on several bones', bones); bone, weight = bones.pop()
    needles = []
    for i in np.flatnonzero(drop):
        if needles and needles[-1][0] + len(needles[-1][1]) == i: needles[-1][1].append(index[i].tolist())
        else: needles.append([int(i), [index[i].tolist()]])
    sub.indices = tuple(int(i) for i in index[~drop].ravel()); A = A.astype('<f4'); assert len(A) < 65536
    buffers = {0: ogre.VertexBuffer(0, 24, A[:, :6].tobytes(), 0), 1: ogre.VertexBuffer(1, 56, A[:, 6:].tobytes(), 0)}
    new = type(sub)(**{**vars(sub), 'material': sub.material + 'Live', 'indices': tuple(int(i) for i in J.ravel()), 'geometry': ogre.Geometry(len(A), [ogre.VertexElement(*e) for e in LAYOUT], buffers), 'bone_assignments': tuple((i, bone, weight) for i in range(len(A))), 'name': ''})
    mesh.submeshes.append(new); out = encode(mesh)
    return out, {'kit': KITS[sub.material], 'still': digest(data), 'live': digest(out), 'instruments': dict(sorted(count.items())), 'triangles': len(J), 'vertices': len(A), 'needles': needles}
