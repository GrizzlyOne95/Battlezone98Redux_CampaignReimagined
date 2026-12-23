"""Eye-view review renderer for cockpit meshes (replaces ad-hoc scratch scripts).

Renders what the pilot sees from the real in-game POV bone: 64 deg vertical FOV, 16:9,
one-sided (back faces culled, as the game draws them), triangles clipped to a near plane
so nothing drops out close to the eye, flat shading per submesh, glass skipped.

  Render-CockpitEye.py avfigh                          forward view -> avfigh-forward.jpg
  Render-CockpitEye.py cvtnk --view down --highlight Guns
  Render-CockpitEye.py avfigh --before old.mesh --out cmp.jpg   stacked: before on top, after below
  Render-CockpitEye.py Assets/Models/avfigh_cockpit.mesh --yaw 40 --pitch -20

Target is a unit name (Assets/Models/<unit>_cockpit.mesh or Assets/ModelFixes/<unit>_c.mesh)
or a mesh path. The eye position is the POV bone of the mesh's own skeleton in Assets/Models
(this includes CR's raised eyes); its rotation is the native VDF basis recorded as
alignment.povBasis in the cockpit's References/**/build.json receipt (some skeleton bind
bases, e.g. svtank's, are wrong), falling back to the bone basis when no receipt has one.
--before meshes are drawn from the same eye. --game resolves textures from the install too.

Coordinates: eye space is +X screen-left, +Y up, +Z forward (mesh data keeps raw Ogre X, so
skeleton X is mirrored first, as tankcockpits.raw_world does). Views: forward (0,0), down
(pitch -35), left (yaw +55), right (yaw -55); --yaw (positive = turn left) and --pitch
(positive = up) in degrees override them. --highlight paints every submesh whose material
name contains the text in red. --textured samples each submesh's DiffuseMap (perspective-correct UVs,
mip chosen per triangle, Lambert multiplied in); unresolved textures fall back to the flat colour with a warning.
"""
import argparse, io, math, re, sys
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


def eye_of(mesh_path, skeleton=None):
    """(position, basis columns) of the POV bone in mesh space, from the mesh's skeleton."""
    name = rd.read_mesh(mesh_path).skeleton_name
    sk_path = Path(skeleton) if skeleton else next((p for p in (ROOT / 'Assets/Models' / name, ROOT / 'Assets/ModelFixes' / name) if p.exists()), None) or find_texture(name, DEFAULT_GAME) or ROOT / 'Assets/Models' / name
    sk = rd.oss.SkeletonSerializer(io.BytesIO(sk_path.read_bytes())).read()
    _, world, eye, _ = rd.rig(sk_path, next(iter(sk.bones())).name)
    al = receipt(mesh_path) or {}
    if 'nativeBoneRotations' in al:      # walkers: the camera and the skin both follow the VDF rest pose
        return np.array(al['povPosition'], float), np.array(al['povBasis'], float)
    pos, basis = world[eye.handle]
    flip = np.diag([-1., 1., 1.])
    native = receipt_basis(mesh_path)
    return flip @ pos, (native if native is not None else flip @ basis @ flip)


def receipt_basis(mesh_path):
    al = receipt(mesh_path)
    return None if al is None else np.array(al['povBasis'], float)


def receipt(mesh_path):
    """Alignment block with the native POV rotation from the cockpit build receipt (References/**/build.json), if any.

    In game the GEO-named POV bone takes its local rotation from the stock VDF
    (tankcockpits.native_eye), which can differ from the skeleton bind (svtank). Position stays
    from the skeleton, because CR's raised eyes are patched there, not in the receipts."""
    import json
    name = Path(mesh_path).name.lower()
    unit = re.sub(r'(_cockpit|_c)\.mesh$', '', name)
    for f in sorted((ROOT / 'References').glob('**/build.json')):
        try:
            d = json.loads(f.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        al = d.get('alignment')
        if not isinstance(al, dict) or 'povBasis' not in al:
            continue
        outs = d.get('outputs') or {}
        names = {Path(str(k)).name.lower() for k in (outs.keys() if isinstance(outs, dict) else outs)}
        if str(al.get('base', '')).lower() == unit or name in names:
            return al
    return None


def submeshes(path, uv=False):
    """[(material, positions (V,3), triangles (T,3))] of the non-glass submeshes."""
    out = []
    mesh = rd.read_mesh(Path(path))
    al = receipt(path) or {}
    rot = al.get('nativeBoneRotations')
    flip = np.diag([-1., 1., 1.]) if al.get('poseSpace') == 'mesh' else np.eye(3)  # raw Ogre X, as the game skins it
    if rot:
        import walkerpose
        name = mesh.skeleton_name
        f = next((p for p in (ROOT / 'Assets/Models' / name, ROOT / 'Assets/ModelFixes' / name) if p.exists()), None) or find_texture(name, DEFAULT_GAME)
        skeleton = rd.oss.SkeletonSerializer(io.BytesIO(Path(f).read_bytes())).read()
    for s in mesh.submesh_list:
        if 'glass' in s.material_name.lower():
            continue
        p = (walkerpose.deformed(s, skeleton, rot, flip=flip)[0] if rot else rd.values(s.vertex_data, 1)[:, :3]).astype(float)
        t = s.index_array.reshape(-1, 3).astype(int)
        t = t[(t < len(p)).all(1)]
        if uv:
            out.append((s.material_name, p, t, rd.values(s.vertex_data, rd.om.VES.TEXTURE_COORDINATES)[:, :2].astype(float)))
        else:
            out.append((s.material_name, p, t))
    return out


DEFAULT_GAME = 'C:/Program Files (x86)/GOG Galaxy/Games/Battlezone 98 Redux'
_mat_cache, _file_index, _tex_cache = {}, {}, {}


def material_texture(name, alias='DiffuseMap'):
    """DiffuseMap/EmissiveMap file name for a material (follows `material A : Parent`), or None."""
    if not _mat_cache:
        for f in (ROOT / 'Materials').glob('*.material'):
            cur = None
            for line in f.read_text(encoding='utf-8', errors='replace').splitlines():
                m = re.match(r'\s*material\s+(\S+)(?:\s*:\s*(\S+))?', line)
                if m:
                    cur = _mat_cache.setdefault(m.group(1), [m.group(2), {}])
                    continue
                m = re.match(r'\s*set_texture_alias\s+(DiffuseMap|EmissiveMap)\s+(\S+)', line)
                if m and cur is not None:
                    cur[1].setdefault(m.group(1), m.group(2))
    for _ in range(8):
        e = _mat_cache.get(name)
        if not e:
            return None
        if alias in e[1]:
            return e[1][alias]
        name = e[0]
    return None


def find_texture(fname, game):
    if not _file_index:
        for d in (ROOT / 'Assets/Textures', Path(game) / 'BZ_ASSETS'):
            if d.exists():
                for f in d.rglob('*'):
                    if f.is_file():
                        _file_index.setdefault(f.name.lower(), f)
    return _file_index.get(fname.lower())


def texture_mips(material, game, alias='DiffuseMap'):
    """List of float RGB mip arrays (0 = full size) for the material's DiffuseMap or EmissiveMap, or None."""
    if (material, alias) in _tex_cache:
        return _tex_cache[material, alias]
    mips = None
    fname = material_texture(material, alias)
    path = find_texture(fname, game) if fname else None
    if path is None:
        if alias == 'DiffuseMap':
            print('warning: no texture for material %s (DiffuseMap %s)' % (material, fname), file=sys.stderr)
    else:
        try:
            im = Image.open(path).convert('RGB')
            mips = []
            while True:
                mips.append(np.asarray(im, np.float32) / 255)
                if min(im.size) <= 1:
                    break
                im = im.resize((max(1, im.width // 2), max(1, im.height // 2)), Image.BOX)
        except Exception as e:
            print('warning: cannot open texture %s for material %s: %s' % (path.name, material, e), file=sys.stderr)
    _tex_cache[material, alias] = mips
    return mips


def clip_near_attr(tris, attr):
    """Like clip_near, but attr (N,3,k) is interpolated per vertex."""
    keep = tris[:, :, 2] >= NEAR
    full = keep.all(1)
    out_t, out_a = [tris[full]], [attr[full]]
    for i in np.flatnonzero(~full & keep.any(1)):
        poly = []
        for a, b in ((0, 1), (1, 2), (2, 0)):
            pa, pb = tris[i][a], tris[i][b]
            if pa[2] >= NEAR:
                poly.append((pa, attr[i][a]))
            if (pa[2] >= NEAR) != (pb[2] >= NEAR):
                t = (NEAR - pa[2]) / (pb[2] - pa[2])
                poly.append((pa + (pb - pa) * t, attr[i][a] + (attr[i][b] - attr[i][a]) * t))
        for k in range(1, len(poly) - 1):
            out_t.append(np.array([[poly[0][0], poly[k][0], poly[k + 1][0]]]))
            out_a.append(np.array([[poly[0][1], poly[k][1], poly[k + 1][1]]]))
    return np.concatenate(out_t), np.concatenate(out_a)


def raster_textured(tris, uvs, shade, base, tex, width, height, project):
    """z-buffer raster with perspective-correct UV sampling. uvs (N,3,2), shade (N,), base (N,3) flat
    fallback colour, tex (N,) mip chains (or None). Returns float image (h,w,3)."""
    img = np.zeros((height, width, 3), np.float32) + np.array([0.53, 0.62, 0.72], np.float32)
    zbuf = np.full((height, width), np.inf, np.float32)
    for n in range(len(tris)):
        p = tris[n]
        xy = np.array([project(q) for q in p])
        x0, y0 = np.floor(xy.min(0)).astype(int)
        x1, y1 = np.ceil(xy.max(0)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, width - 1), min(y1, height - 1)
        if x0 > x1 or y0 > y1:
            continue
        X, Y = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        (ax, ay), (bx, by), (cx, cy) = xy
        den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(den) < 1e-9:
            continue
        l0 = ((by - cy) * (X - cx) + (cx - bx) * (Y - cy)) / den
        l1 = ((cy - ay) * (X - cx) + (ax - cx) * (Y - cy)) / den
        l2 = 1 - l0 - l1
        inside = (l0 >= 0) & (l1 >= 0) & (l2 >= 0)
        if not inside.any():
            continue
        z = 1.0 / (l0 / p[0, 2] + l1 / p[1, 2] + l2 / p[2, 2])
        zb = zbuf[y0:y1 + 1, x0:x1 + 1]
        m = inside & (z < zb)
        if not m.any():
            continue
        zb[m] = z[m]
        mips, glow = tex[n]
        lit = 0
        if mips is None:
            col = base[n]
        else:
            w0, w1, w2 = l0[m] / p[0, 2] * z[m], l1[m] / p[1, 2] * z[m], l2[m] / p[2, 2] * z[m]
            u = w0 * uvs[n, 0, 0] + w1 * uvs[n, 1, 0] + w2 * uvs[n, 2, 0]
            v = w0 * uvs[n, 0, 1] + w1 * uvs[n, 1, 1] + w2 * uvs[n, 2, 1]
            th0, tw0 = mips[0].shape[:2]
            d1, d2 = uvs[n, 1] - uvs[n, 0], uvs[n, 2] - uvs[n, 0]
            uv_area = abs(d1[0] * d2[1] - d1[1] * d2[0]) / 2 * th0 * tw0
            lvl = 0.5 * math.log2(max(uv_area / (abs(den) / 2), 1e-6))
            t = mips[int(min(max(round(lvl), 0), len(mips) - 1))]
            th, tw = t.shape[:2]
            col = t[np.floor(v * th).astype(int) % th, np.floor(u * tw).astype(int) % tw]   # Ogre v=0 is the image top
            if glow is not None:   # lamps and screens add their own light, unshaded
                g = next((q for q in glow if q.shape[0] <= th), glow[-1])
                gh, gw = g.shape[:2]
                lit = g[np.floor(v * gh).astype(int) % gh, np.floor(u * gw).astype(int) % gw]
        img[y0:y1 + 1, x0:x1 + 1][m] = col * shade[n] + lit
    return img


def render_textured(mesh_path, eye, basis, yaw, pitch, highlight, width, label, game, vfov=VFOV):
    height = round(width * 9 / 16)
    f = (height / 2) / math.tan(math.radians(vfov / 2))
    V = view_matrix(yaw, pitch)
    T, A, K, B, X = [], [], [], [], []
    shade_index = 0
    for name, p, t, uv in submeshes(mesh_path, uv=True):
        if highlight and highlight.lower() in name.lower():
            base, mips = np.array((1., .15, .1)), (None, None)
        else:
            base = np.array(PALETTE[shade_index % len(PALETTE)])
            mips = texture_mips(name, game), texture_mips(name, game, 'EmissiveMap')
            shade_index += 1
        tr = (((p - eye) @ basis)[t]) @ V.T
        at = uv[t]
        nr = np.cross(tr[:, 1] - tr[:, 0], tr[:, 2] - tr[:, 0])
        front = (nr * tr.mean(1)).sum(1) < 0
        tr, nr, at = tr[front], nr[front], at[front]
        nr /= np.linalg.norm(nr, axis=1, keepdims=True) + 1e-12
        T.append(tr)
        A.append(at)
        K.append(.4 + .6 * np.abs(nr @ LIGHT))
        B.append(np.repeat(base[None], len(tr), 0))
        X.extend([mips] * len(tr))
    T, A, K, B = np.concatenate(T), np.concatenate(A), np.concatenate(K), np.concatenate(B)
    # carry the source-triangle id through near clipping as a constant extra attribute
    ids = np.arange(len(T), dtype=float)
    T, attr = clip_near_attr(T, np.concatenate([A, np.repeat(ids[:, None, None], 3, 1)], axis=2))
    x, y, z = T[:, :, 0], T[:, :, 1], T[:, :, 2]
    hx, hy = width / 2 / f, height / 2 / f
    inside = ~(((x > hx * z).all(1)) | ((x < -hx * z).all(1)) | ((y > hy * z).all(1)) | ((y < -hy * z).all(1)))
    T, attr = T[inside], attr[inside]
    ids = np.rint(attr[:, 0, 2]).astype(int)
    project = lambda q: (width / 2 - q[0] * f / q[2], height / 2 - q[1] * f / q[2])
    img = raster_textured(T, attr[:, :, :2], K[ids], B[ids], [X[i] for i in ids], width, height, project)
    out = Image.fromarray(np.clip(img * 255, 0, 255).astype(np.uint8))
    ImageDraw.Draw(out).text((8, 6), label, fill=(255, 255, 255))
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


def render(mesh_path, eye, basis, yaw, pitch, highlight, width, label, textured=False, game=DEFAULT_GAME, vfov=VFOV):
    if textured:
        return render_textured(mesh_path, eye, basis, yaw, pitch, highlight, width, label, game, vfov=vfov)
    height = round(width * 9 / 16)
    f = (height / 2) / math.tan(math.radians(vfov / 2))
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
    ap.add_argument('--textured', action='store_true', help='sample DiffuseMap textures instead of flat colours')
    ap.add_argument('--game', default=DEFAULT_GAME, help='game install folder searched for stock textures')
    ap.add_argument('--fov', type=float, help='OpenShim FieldOfView (4:3 horizontal deg, e.g. 75/90/100)')
    ap.add_argument('--skeleton', help='take the eye from this skeleton (a stage-1 mesh names the plain rig, the shipped one the recoil rig with the CR eye)')
    ap.add_argument('--width', type=int, default=960)
    ap.add_argument('--out', help='output .jpg/.png (default <unit>-<view>.jpg in the current folder)')
    a = ap.parse_args()
    mesh = find_mesh(a.target)
    yaw, pitch = VIEWS[a.view]
    yaw = yaw if a.yaw is None else a.yaw
    pitch = pitch if a.pitch is None else a.pitch
    vfov = VFOV if a.fov is None else math.degrees(2 * math.atan(math.tan(math.radians(a.fov / 2)) / (4 / 3)))
    eye, basis = eye_of(mesh, a.skeleton)
    tag = a.view if a.yaw is None and a.pitch is None else 'yaw%g-pitch%g' % (yaw, pitch)
    fov_note = '' if a.fov is None else f' FOV={a.fov:g}'
    shots = []
    if a.before:
        shots.append(render(a.before, eye, basis, yaw, pitch, a.highlight, a.width, 'BEFORE ' + Path(a.before).name + fov_note, a.textured, a.game, vfov=vfov))
    shots.append(render(mesh, eye, basis, yaw, pitch, a.highlight, a.width, ('AFTER ' if a.before else '') + mesh.name + fov_note, a.textured, a.game, vfov=vfov))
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
