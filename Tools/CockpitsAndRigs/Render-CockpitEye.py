"""Eye-view review renderer for cockpit meshes (replaces ad-hoc scratch scripts).

Renders what the pilot sees from the real in-game POV bone: 64 deg vertical FOV, 16:9,
one-sided (back faces culled, as the game draws them), triangles clipped to a near plane
so nothing drops out close to the eye, flat shading per submesh, glass skipped.

  Render-CockpitEye.py avfigh                          forward view -> avfigh-forward.jpg
  Render-CockpitEye.py cvtnk --view down --highlight Guns
  Render-CockpitEye.py avfigh --before old.mesh --out cmp.jpg   stacked: before on top, after below
  Render-CockpitEye.py Assets/Models/avfigh_cockpit.mesh --yaw 40 --pitch -20

Target is a unit name (Assets/Models/<unit>_cockpit.mesh or Assets/ModelFixes/<unit>_c.mesh)
or a mesh path. The eye is the POV bone of the mesh's own skeleton in Assets/Models (this
includes CR's raised eyes); --before meshes are drawn from the same eye.

Coordinates: eye space is +X screen-left, +Y up, +Z forward (mesh data keeps raw Ogre X, so
skeleton X is mirrored first, as tankcockpits.raw_world does). Views: forward (0,0), down
(pitch -35), left (yaw +55), right (yaw -55); --yaw (positive = turn left) and --pitch
(positive = up) in degrees override them. --highlight paints every submesh whose material
name contains the text in red.
"""
import argparse, io, math, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, str(Path(__file__).resolve().parent))
import reddevilcockpit as rd
import cockpitglass as cg

ROOT = Path(__file__).resolve().parents[2]
VFOV = 64.0
NEAR = .02
VIEWS = {'forward': (0, 0), 'down': (0, -35), 'left': (55, 0), 'right': (-55, 0)}
PALETTE = [(.55, .55, .58), (.5, .6, .5), (.6, .5, .45), (.45, .5, .6), (.6, .6, .45), (.5, .45, .55)]
LIGHT = np.array([.3, .8, -.5]) / np.linalg.norm([.3, .8, -.5])


def find_mesh(target):
    p = Path(target)
    if p.suffix.lower() == '.mesh':
        return p
    for folder, name in (('Assets/Models', target + '_cockpit.mesh'), ('Assets/ModelFixes', target + '_c.mesh')):
        if (ROOT / folder / name).exists():
            return ROOT / folder / name
    sys.exit('no cockpit mesh for ' + target)


def eye_of(mesh_path):
    """(position, basis columns) of the POV bone in mesh space, from the mesh's skeleton."""
    sk_path = ROOT / 'Assets/Models' / rd.read_mesh(mesh_path).skeleton_name
    sk = rd.oss.SkeletonSerializer(io.BytesIO(sk_path.read_bytes())).read()
    _, world, eye, _ = rd.rig(sk_path, next(iter(sk.bones())).name)
    pos, basis = world[eye.handle]
    flip = np.diag([-1., 1., 1.])
    return flip @ pos, flip @ basis @ flip


def submeshes(path):
    """[(material, positions (V,3), triangles (T,3))] of the non-glass submeshes."""
    out = []
    for s in rd.read_mesh(Path(path)).submesh_list:
        if 'glass' in s.material_name.lower():
            continue
        p = rd.values(s.vertex_data, 1)[:, :3].astype(float)
        t = s.index_array.reshape(-1, 3).astype(int)
        out.append((s.material_name, p, t[(t < len(p)).all(1)]))
    return out


def view_matrix(yaw, pitch):
    y, p = math.radians(yaw), math.radians(pitch)
    ry = np.array([[math.cos(y), 0, -math.sin(y)], [0, 1, 0], [math.sin(y), 0, math.cos(y)]])
    rx = np.array([[1, 0, 0], [0, math.cos(p), -math.sin(p)], [0, math.sin(p), math.cos(p)]])
    return rx @ ry   # column vector: eye space -> view space


def clip_near(tris, colors):
    """Clip camera-space triangles to z >= NEAR; polygons are fanned back into triangles."""
    keep = (tris[:, :, 2] >= NEAR)
    full = keep.all(1)
    out_t, out_c = [tris[full]], [colors[full]]
    for i in np.flatnonzero(~full & keep.any(1)):
        poly = []
        for a, b in ((0, 1), (1, 2), (2, 0)):
            pa, pb = tris[i][a], tris[i][b]
            if pa[2] >= NEAR:
                poly.append(pa)
            if (pa[2] >= NEAR) != (pb[2] >= NEAR):
                poly.append(pa + (pb - pa) * ((NEAR - pa[2]) / (pb[2] - pa[2])))
        for k in range(1, len(poly) - 1):
            out_t.append(np.array([[poly[0], poly[k], poly[k + 1]]]))
            out_c.append(colors[i][None])
    return np.concatenate(out_t), np.concatenate(out_c)


def render(mesh_path, eye, basis, yaw, pitch, highlight, width, label):
    height = round(width * 9 / 16)
    f = (height / 2) / math.tan(math.radians(VFOV / 2))
    V = view_matrix(yaw, pitch)
    T, C = [], []
    shade_index = 0
    for name, p, t in submeshes(mesh_path):
        if highlight and highlight.lower() in name.lower():
            base = np.array((1., .15, .1))
        else:
            base = np.array(PALETTE[shade_index % len(PALETTE)])
            shade_index += 1
        tr = (((p - eye) @ basis)[t]) @ V.T
        nr = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0])
        front = (nr * tr.mean(1)).sum(1) < 0   # one-sided: normal faces the eye (same rule as the old scratch renders)
        tr, nr = tr[front], nr[front]
        nr /= np.linalg.norm(nr, axis=1, keepdims=True) + 1e-12
        k = .4 + .6 * np.abs(nr @ LIGHT)
        T.append(tr)
        C.append(base[None] * k[:, None])
    T, C = clip_near(np.concatenate(T), np.concatenate(C))
    # drop what is wholly outside the frustum before the slow per-triangle raster
    x, y, z = T[:, :, 0], T[:, :, 1], T[:, :, 2]
    hx, hy = width / 2 / f, height / 2 / f
    inside = ~(((x > hx * z).all(1)) | ((x < -hx * z).all(1)) | ((y > hy * z).all(1)) | ((y < -hy * z).all(1)))
    project = lambda q: (width / 2 - q[0] * f / q[2], height / 2 - q[1] * f / q[2])
    img, _ = cg.raster(T[inside], C[inside], width, height, project)
    out = Image.fromarray(np.clip(img * 255, 0, 255).astype(np.uint8))
    ImageDraw.Draw(out).text((8, 6), label, fill=(255, 255, 255))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('target', help='unit name (avfigh) or mesh path')
    ap.add_argument('--view', choices=sorted(VIEWS), default='forward')
    ap.add_argument('--yaw', type=float, help='degrees, positive = turn left (overrides --view)')
    ap.add_argument('--pitch', type=float, help='degrees, positive = up (overrides --view)')
    ap.add_argument('--highlight', help='paint submeshes whose material name contains this in red')
    ap.add_argument('--before', help='older mesh: output stacks before (top) over after (bottom)')
    ap.add_argument('--width', type=int, default=960)
    ap.add_argument('--out', help='output .jpg/.png (default <unit>-<view>.jpg in the current folder)')
    a = ap.parse_args()
    mesh = find_mesh(a.target)
    yaw, pitch = VIEWS[a.view]
    yaw = yaw if a.yaw is None else a.yaw
    pitch = pitch if a.pitch is None else a.pitch
    eye, basis = eye_of(mesh)
    tag = a.view if a.yaw is None and a.pitch is None else 'yaw%g-pitch%g' % (yaw, pitch)
    shots = []
    if a.before:
        shots.append(render(a.before, eye, basis, yaw, pitch, a.highlight, a.width, 'BEFORE ' + Path(a.before).name))
    shots.append(render(mesh, eye, basis, yaw, pitch, a.highlight, a.width, ('AFTER ' if a.before else '') + mesh.name))
    sheet = Image.new('RGB', (shots[0].width, sum(s.height for s in shots) + 4 * (len(shots) - 1)))
    y = 0
    for s in shots:
        sheet.paste(s, (0, y))
        y += s.height + 4
    out = Path(a.out or '%s-%s.jpg' % (mesh.stem.replace('_cockpit', '').replace('_c', ''), tag))
    sheet.save(out, quality=90)
    print(out.resolve())


if __name__ == '__main__':
    main()
