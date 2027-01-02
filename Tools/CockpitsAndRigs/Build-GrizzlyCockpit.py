"""Build avtank_cockpit.mesh: the HD Grizzly's cabin (grizzlycabin.py) with the outside tank's own nose, gun and sight.

    python Tools/CockpitsAndRigs/Build-GrizzlyCockpit.py [--out some.mesh]

Stages: this, then Build-WeaponRigs.py --models avtank (pin this stage in References/WeaponRigs/models.json), then Build-LiveCockpits.py.
"""
import hashlib, io, json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent)); sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import tankcockpits as tc, grizzlycabin as gc
from weaponrigs import base_asset_path
ROOT = Path(__file__).resolve().parents[2]; sh = tc.shared; SOURCE = base_asset_path(ROOT / 'Assets/ModelFixes/avtank.mesh'); GAME = Path(r'C:/Program Files (x86)/GOG Galaxy/Games/Battlezone 98 Redux')


def build():
    s, w, eye, shell = sh.rig(ROOT / 'Assets/Models/avtank_cockpit.skeleton', 'agr21bda'); tc.native_eye(w, eye, GAME, 'avtank', ROOT); w = tc.raw_world(w); origin, R = w[eye.handle]
    parts, meta = gc.geometry(sh.read_mesh(SOURCE), origin, R)
    cabin = {k: v for k, v in parts.items() if k not in gc.TEX.values()}
    raw, glass = sh.mesh_bytes(parts, s, w, eye, shell, skeleton_name='avtank_cockpit.skeleton', glass_parts=cabin); mesh = sh.oms.MeshSerializer(io.BytesIO(raw)).read()
    gun = next(x for x in mesh.submesh_list if x.material_name == gc.TEX['gun']); gun.clear_bone_assignments()
    for v in range(len(parts[gc.TEX['gun']][0])): gun.create_bone_assignment(v, 18, 1.)
    out = io.BytesIO(); sh.oms.MeshSerializer(out).write(mesh); return out.getvalue(), dict(meta, povPosition=origin.tolist(), povBasis=R.tolist(), glass=glass)


if __name__ == '__main__':
    data, meta = build(); out = Path(sys.argv[sys.argv.index('--out') + 1]) if '--out' in sys.argv else ROOT / 'Assets/Models/avtank_cockpit.mesh'; out.write_bytes(data)
    if '--out' not in sys.argv:
        sha = lambda b: hashlib.sha256(b).hexdigest(); glass = meta.pop('glass'); ref = ROOT / 'References/GrizzlyCockpit/build.json'; ref.parent.mkdir(exist_ok=True)
        ref.write_text(json.dumps(dict(schema=1, sources=dict(exteriorSha256=sha(Path(SOURCE).read_bytes())), outputs={'Assets/Models/avtank_cockpit.mesh': sha(data)}, alignment=dict(meta, base='avtank'), glass=glass), indent=2, default=str) + '\n', newline='\n')
    print(out.name, len(data), meta['triangles'])
