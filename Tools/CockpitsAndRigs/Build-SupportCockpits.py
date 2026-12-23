"""Build the support-unit cabins (supportcockpits.py) from the shipped exteriors. python Build-SupportCockpits.py [unit ...]"""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
from pathlib import Path
import argparse, hashlib, json, re
import supportcockpits as cp
import cockpitglass as cg
import eyeoverrides
from weaponrigs import base_asset_path
ROOT = Path(__file__).resolve().parents[2]; REF = ROOT / 'References/SupportCockpits'


def sha(path):
    b = Path(path).read_bytes(); return hashlib.sha256(b.replace(b'\r\n', b'\n') if Path(path).suffix == '.material' else b).hexdigest()


@lru_cache(1)
def scripts(game): return cg.material_scripts(cg.Sources(game=game, cr=str(ROOT)))


def mesh_path(base): return ROOT / ('Assets/ModelFixes/' + base + '_c.mesh' if base in cp.TABLE else 'Assets/Models/' + base + '_cockpit.mesh')


def build(job):
    base, game = job; src = cg.Sources(game=game, cr=str(ROOT)); ref = REF / base; ref.mkdir(parents=True, exist_ok=True); cfg = cp.CONFIG[base]
    source = Path(base_asset_path(src.model(base + '.mesh')[0])); bodyskel = Path(base_asset_path(src.model(cp.shared.read_mesh(source).skeleton_name)[0]))
    skel = Path(base_asset_path(src.model(base + '_c.skeleton')[0])) if base in cp.TABLE else bodyskel; name = base + ('_c' if base in cp.TABLE else '_cockpit') + '.skeleton'
    parts, handles, s, w, eye, shell, meta, native = cp.geometry(source, bodyskel, skel, base, Path(game), ROOT)
    raw, glass = cp.compile_mesh(parts, handles, s, w, eye, shell, base, meta, name); outputs = {}
    files = [(mesh_path(base), raw)] + ([] if base in cp.TABLE else [(ROOT / 'Assets/Models' / name, eyeoverrides.patch_skeleton(Path(name).stem, skel.read_bytes()))])
    text = 'import * from "CR_BZBase.material"\n'
    for ours, theirs in meta['hullMaterials'].items():
        aliases = re.findall(r'set_texture_alias\s+(\S+)\s+(\S+)', scripts(game)[theirs.lower()]); assert dict(aliases).get('DiffuseMap'), theirs
        text += '\nmaterial ' + ours + ' : CR_BZBaseCockpit\n{\n' + ''.join(f'    set_texture_alias {a} {b}\n' for a, b in aliases) + '}\n'
    if meta['hullMaterials']: files.append((ROOT / 'Materials' / ('CR_' + base + '_cockpit.material'), text.encode()))
    for path, content in files: path.write_bytes(content); outputs[path.relative_to(ROOT).as_posix()] = sha(path)
    receipt = dict(schema=1, base=base, sources=dict(exteriorSha256=sha(source), bodySkeletonSha256=sha(bodyskel), rigSha256=sha(skel), nativeSha256=hashlib.sha256(native).hexdigest()), outputs=outputs, alignment=meta, glass=glass, triangles={k: len(ix) // 3 for k, (_, ix) in parts.items()})
    (ref / 'build.json').write_text(json.dumps(receipt, indent=2) + '\n', newline='\n')
    return base, receipt['triangles'], [(p['boards'], p['scale']) for p in meta['panels'] if p['boards']], meta['dressed'], meta['hull']


if __name__ == '__main__':
    parser = argparse.ArgumentParser(); parser.add_argument('units', nargs='*'); parser.add_argument('--game', default=cg.GAME); parser.add_argument('--jobs', type=int, default=4); a = parser.parse_args()
    with ProcessPoolExecutor(a.jobs) as pool:
        jobs = {u: pool.submit(build, (u, str(a.game))) for u in a.units or cp.CONFIG}; bad = []
        for u, j in jobs.items():
            if j.exception(): bad.append(u); print('FAILED', u, repr(j.exception()), *(list(getattr(j.exception(), '__cause__', None).args)[-1:] if j.exception().__cause__ else []), flush=True)
            else: print('SUPPORT_BUILD', *j.result(), sep='\n   ', flush=True)
    _sys.exit(bool(bad))
