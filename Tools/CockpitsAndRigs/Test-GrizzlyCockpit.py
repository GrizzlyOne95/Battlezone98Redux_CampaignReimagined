"""Checks for avtank_cockpit.mesh. python Tools/CockpitsAndRigs/Test-GrizzlyCockpit.py [mesh]"""
import io, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent)); sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import numpy as np, tankcockpits as tc, cockpitglass, grizzlycabin as gc
ROOT = Path(__file__).resolve().parents[2]; sh = tc.shared; V = sh.om.VES; bad = []
def check(ok, text): print('ok  ' if ok else 'FAIL', text); ok or bad.append(text)


def load(path):
    out = {}
    for s in sh.read_mesh(Path(path)).submesh_list:
        v = lambda k: sh.values(s.vertex_data, k).astype(float)
        out[s.material_name] = (v(V.POSITION), v(V.NORMAL), v(V.TEXTURE_COORDINATES)[:, :2], s.index_array.reshape(-1, 3), [(a.vertex_index, a.bone_index, a.weight) for a in s.bone_assignments()])
    return out


m = load(next((a for a in sys.argv[1:] if a.endswith('.mesh')), ROOT / 'Assets/Models/avtank_cockpit.mesh')); eye = np.array([0, 1.4254159927368164, 1.229254961013794])
solid = {k: v for k, v in m.items() if 'glass' not in k.lower() and not k.endswith('KitLive')}      # the live layer is a see-through overlay
T = np.concatenate([p[t] for p, _, _, t, _ in solid.values()]) - eye; N = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]); area = np.linalg.norm(N, axis=1)
check(np.isfinite(T).all() and (area > 1e-10).all(), 'finite positions, no empty triangles')
check(all(abs(np.linalg.norm(n, axis=1) - 1).max() < .01 for _, n, *_ in solid.values()), 'unit normals')
flip = np.concatenate([(np.cross(p[t][:, 1] - p[t][:, 0], p[t][:, 2] - p[t][:, 0]) * n[t].mean(1)).sum(1) < 0 for p, n, _, t, _ in solid.values()]); check(flip.mean() < .002, f'faces wind the way their normals point ({flip.sum()} do not)')
# What the pilot sees: a ray that meets the back of a face first looks through a hole.
yaw, pitch = np.meshgrid(np.radians(np.arange(-88, 88.1, 1.5)), np.radians(np.arange(-80, 46, 1.5))); D = np.c_[(np.sin(yaw) * np.cos(pitch)).ravel(), np.sin(pitch).ravel(), (np.cos(yaw) * np.cos(pitch)).ravel()]
cast = lambda front: cockpitglass.cast(np.zeros(3), D, T[:, 0], T[:, 1], T[:, 2], front_only=front)[0]
near, face = cast(False), cast(True); hole = np.isfinite(near) & (face > near + .003); deg = np.degrees(np.c_[yaw.ravel(), pitch.ravel()])
for y, p in deg[hole][:12]: print('     see-through at yaw', y, 'pitch', p)
check(not hole.any(), f'no ray of {len(D)} sees through a face ({hole.sum()})')
aim = (abs(deg[:, 0]) <= 10) & (abs(deg[:, 1]) <= 9); gun = m[gc.TEX['gun']]; check(not np.isfinite(near[aim]).any(), 'nothing within 9 degrees of the aim point')
low = (deg[:, 1] < -45) & (abs(deg[:, 0]) < 60); check(np.isfinite(near[low]).all(), 'closed below the pilot')
T0 = m[gc.TEX['hull']]; H = T0[0][T0[3]] - eye; seen = np.isfinite(cockpitglass.cast(np.zeros(3), D, H[:, 0], H[:, 1], H[:, 2])[0]) & (abs(cockpitglass.cast(np.zeros(3), D, H[:, 0], H[:, 1], H[:, 2])[0] - face) < 1e-4); check(seen[deg[:, 1] > -32].sum() > 30, f'the real nose shows in the normal view ({seen.sum()} rays)')
bones = {b for _, b, _ in gun[4]}; check(len(bones) == 1 and not bones & {b for k, v in solid.items() if k != gc.TEX['gun'] for _, b, _ in v[4]}, 'the whole gun rides one bone of its own')
total = sum(len(x[3]) for x in m.values()); check(total < 16000, f'{total} triangles')
sys.exit(f'{len(bad)} failed' if bad else 0)
