"""Offline contracts for the 28 support-unit cabins; no Blender or game required. python Test-SupportCockpits.py [unit ...]"""
# The shipped meshes may carry the weapon-rig layer (Build-WeaponRigs.py), which retargets a mesh at <name>_recoil.skeleton; skeleton selectors are compared with that suffix removed.
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent))
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import json, re
import numpy as np
import supportcockpits as cp
import cockpitglass as cg
import kitchecks
import weaponrigs
ROOT = Path(__file__).resolve().parents[2]; REF = ROOT / 'References/SupportCockpits'
# exteriors with something worth seeing from their eye; the others look out over their own nose
HULL = {'bvrckt', 'avartl', 'bvartl', 'svartl', 'cvapc', 'avhaul', 'svhaul', 'bvhaul', 'avscav', 'bvscav', 'avmru', 'bvmru', 'avturr', 'bvturr'}
VES = cp.shared.om.VES


def values(sub): return np.column_stack([cp.shared.values(sub.vertex_data, sem) for sem in (VES.POSITION, VES.NORMAL, VES.TEXTURE_COORDINATES, VES.TANGENT)])


def unit(base):
    count = 0
    def check(ok, label):
        nonlocal count
        assert ok, base + ': ' + label
        count += 1
    cfg = cp.CONFIG[base]; receipt = json.loads((REF / base / 'build.json').read_text()); meta = receipt['alignment']; stem = base + ('_c' if base in cp.TABLE else '_cockpit')
    path = ROOT / ('Assets/ModelFixes' if base in cp.TABLE else 'Assets/Models') / (stem + '.mesh'); mesh = cp.shared.read_still(path)
    members = {r['source'].replace('\\', '/'): r['runtime'] for r in json.loads((ROOT / 'Shipping/shipping.lock.json').read_text(encoding='utf-8-sig'))['files']}
    for out in receipt['outputs']: check(members.get(out) == Path(out).name, 'shipping member ' + out)
    check(mesh.skeleton_name in (stem + '.skeleton', base + '_cockpit_recoil.skeleton'), 'rig resource ' + mesh.skeleton_name); check((ROOT / 'Assets/Models' / mesh.skeleton_name).exists() or base in cp.TABLE and mesh.skeleton_name == stem + '.skeleton', 'rig file, or the stock one')
    if (ROOT / 'Assets/Models' / mesh.skeleton_name).exists():
        s, w, eye, shell = cp.shared.rig(ROOT / 'Assets/Models' / mesh.skeleton_name, meta['shell'])      # the rig this mesh loads, recoil variant included
        w = cp.tank.raw_world(w)
        check(np.allclose(w[eye.handle][0], meta['povPosition']) and eye.name == meta['pov'] and shell.handle == meta['shellHandle'], 'stock eye and shell bone')
        rig = weaponrigs.read_skeleton((ROOT / 'Assets/Models' / mesh.skeleton_name).read_bytes()); vdf = next((p for p in (ROOT / 'Assets/ModelFixes' / (base + '.vdf'), ROOT / 'Assets/Models' / (base + '.vdf')) if p.exists()), None)
        parts = cp.live_parts(rig, cp.tank.legacy.read_vdf(vdf), eye.name, shell.name) if vdf else meta['liveParts']      # units on the stock VDF: as recorded at build time
        check(not cp.rides_eye(rig, eye.name, shell.name), 'the cabin does not hang on the camera bone')
        for pose, (turn, drift) in cp.live_seat(rig, parts, eye.name, shell.name).items(): check(turn < 1 and drift < .03, f'{pose}: in play the cabin is turned {turn:.0f} degrees and {drift:.2f} m off the eye')
    origin, R = np.array(meta['povPosition']), np.eye(3); helpers = weaponrigs.rig_helper_handles(mesh)
    kit = cp.MATERIAL[cfg['faction']]; names = [m.material_name for m in mesh.submesh_list]; check(names == [kit] + list(meta['hullMaterials']) + ['CRWX_CockpitGlass'], 'material batches ' + str(names))
    script = ROOT / 'Materials' / ('CR_' + base + '_cockpit.material'); check(script.exists() == bool(meta['hullMaterials']), 'a material script only for a cabin that shows its hull')
    text = script.read_text() if script.exists() else ''; check(all('material ' + m + ' : CR_BZBaseCockpit' in text for m in meta['hullMaterials']), 'hull materials defined')
    tris, labels = [], []
    for sub in mesh.submesh_list:
        d = values(sub); p, n, uv, t = d[:, :3], d[:, 3:6], d[:, 6:8], d[:, 8:11]; ix = sub.index_array.reshape(-1, 3); tri = p[ix]; assign = list(sub.bone_assignments()); name = sub.material_name
        check(np.isfinite(d).all(), 'finite attributes ' + name); check(np.allclose(np.linalg.norm(n, axis=1), 1, atol=.003), 'unit normals ' + name)
        check(np.allclose(np.linalg.norm(t, axis=1), 1, atol=.003) and np.abs((n * t).sum(1)).max() < .003, 'orthonormal tangents ' + name)
        check((np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1) > 1e-10).all(), 'no zero-area faces ' + name)
        whole = len(meta['hull']['wholeParts']) if name in meta['hullMaterials'] else 0; moving = {a.bone_index for a in assign} - {meta['shellHandle'], *helpers}
        check(len(assign) == len(d) == len({a.vertex_index for a in assign}) and all(a.weight == 1 for a in assign), 'one full weight per vertex ' + name); check(len(moving) <= whole, f'only whole parts ride their own bones {name} {moving}')
        if name.startswith('CRWX'): continue
        if name == kit: check(uv.min() >= 0 and uv.max() <= 1, 'UVs inside the kit sheet')
        tris.append(tri); labels += [name] * len(tri)
    clash = cp.clashes(cfg); check(not clash, f'housings stand clear of the shell and each other: {clash}')
    tr = np.concatenate(tris); hull = np.array(labels) != kit; a, b, c = tr[:, 0], tr[:, 1], tr[:, 2]
    if cfg.get('longer'):      # barrels lengthened into view: every muzzle on a 16:9 screen, and the pilot's flash moved with it
        odfs = {p.stem: dict(re.findall(r'^(\w+)\s*=\s*"?([^"\r\n]*)', p.read_text(errors='replace'), re.M)) for p in (ROOT / 'ODF').glob('*.odf')}; long = meta['hull']['longer']; check(len(long) == 4, 'all four barrels lengthened'); by = {b.name: b.handle for b in weaponrigs.read_skeleton(next((ROOT / 'Assets').rglob(mesh.skeleton_name)).read_bytes()).bones}
        for part, far in long.items():
            q = np.concatenate([(values(m)[[x.vertex_index for x in m.bone_assignments() if x.bone_index == by[part]], :3].reshape(-1, 3) - origin) @ R for m in mesh.submesh_list]); q = q[q[:, 2] > q[:, 2].max() - .03]
            check((abs(q[:, 0] / q[:, 2]) < np.tan(np.radians(32.3)) * 16 / 9 * .9).all() and (abs(q[:, 1] / q[:, 2]) < np.tan(np.radians(32.3))).all(), 'muzzle on screen ' + part)
        for name, odf in odfs.items():      # and every variant that borrows this cabin
            if name != base and odf.get('baseName', '').lower() != base: continue
            for i in '1234':
                hullflash, flash = (np.array(odf[k + i].split(), float) for k in ('flashOffset', 'cockpitFlashOffset')); check(np.allclose(flash - hullflash, [0, 0, max(long.values()) + .05], atol=.01), f'{name}: flash at the lengthened muzzle {i}')
    check(6000 < (~hull).sum() < 13000, 'cabin triangle budget'); check(meta['innerShell']['boundaryLoops'] == 1 and receipt['glass']['bone'] == meta['shell'], 'one canopy opening, glass on the shell')
    check(not meta['hull']['aimCorridorBlockers'], 'no hull in the aim corridor'); check(set(cfg['nobones']).isdisjoint(k.lower() for m in meta['hull']['triangles'].values() for k in m), 'dropped bones stay out')
    def cast(yaw, pitch):
        y, p = np.radians(yaw), np.radians(pitch); return cg.cast(origin, np.column_stack([np.cos(p) * np.sin(y), np.sin(p), np.cos(p) * np.cos(y)]), a, b, c)
    for pitch, label in ((-80, 'floor'), (85, 'roof'), (0, 'rear')):
        yaw = np.array([180]) if label == 'rear' else np.arange(-180, 180, 10); check(np.isfinite(cast(yaw, np.full(len(yaw), pitch))[0]).all(), 'closed ' + label)
    yaw, pitch = (v.ravel() for v in np.meshgrid(np.arange(-10, 11, 2), np.arange(0, 11, 2))); check(np.isinf(cast(yaw, pitch)[0]).all(), 'clear aim corridor')
    yaw, pitch = (v.ravel() for v in np.meshgrid(np.arange(-52, 53, 2), np.arange(-34, 21, 2))); dist, hit = cast(yaw, pitch); seen = int((np.isfinite(dist) & hull[np.maximum(hit, 0)]).sum())
    check((seen > 0) == (base in HULL), f'exterior in view: {seen} samples'); kitchecks.panels(check, meta, mesh.submesh_list[0], base)
    path, kind, _ = cg.cockpit_mesh(cg.Sources(game=str(ROOT / 'Local/no-game'), cr=str(ROOT)), base); check(Path(path).name == stem + '.mesh', f'{kind} {path} is the cabin the game picks')
    return dict(base=base, checks=count, cabin=int((~hull).sum()), hull=int(hull.sum()), hullSamples=seen)


if __name__ == '__main__':
    units = _sys.argv[1:] or list(cp.CONFIG); bad = []; assert len(cp.CONFIG) == 28 and HULL <= set(cp.CONFIG)
    with ProcessPoolExecutor(4) as pool:
        for base, job in [(u, pool.submit(unit, u)) for u in units]:
            if job.exception(): bad.append(base); print('FAIL', base, repr(job.exception()))
            else: print(json.dumps(job.result()))
    print('SUPPORT_COCKPITS_FAIL ' + ' '.join(bad) if bad else f'SUPPORT_COCKPITS_PASS {len(units)}'); _sys.exit(bool(bad))
