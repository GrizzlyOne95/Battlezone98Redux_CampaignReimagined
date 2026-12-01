"""Build the CRA MRU (cvmru) Ogre mesh + skeleton from the exported VDF/GEOs, UV-islanded for texturing.

    blender -b --python Tools/UnitsAndBuildings/Build-CraMruModel.py -- [--stage DIR] [--out DIR] [--install]

1. Stage: DIR (default <build root>/vdf_export, Export-CraMruVdf.py output) must hold the same
   cvmru.vdf as Assets/Models/cvmru.vdf plus its GEOs.
2. Port: the installed toolkit's port_models (VDF + GEO -> .mesh/.skeleton) runs into <out>/port. The hull
   GEOs carry no UVs or texture, so the port gives one flat-colour submesh.
3. UV islands (for a later texture-projection pass): hull and parts are unwelded per bone, seams go on hard
   edges (> HARD_DEG) and between top/sides, underside and rear faces, the toolkit's angle-based unwrap
   flattens each island, every island is rescaled to one texel density (UV area proportional to 3D area),
   and Blender's packer orients them with MARGIN spacing; repack() then re-places them pixel-accurately (conservative
   raster per island, disk-dilated by PAD_PX/2, first fit, 90 degree turns for rectangles) at the largest uniform scale
   that fits: ~68% atlas fill with every gap >= PAD_PX (8 px at 2048 = 4 px at 1024). The moving parts (AR1/AR2, FT1/FT2, MST) are
   separate bones, so they get their own islands in the same atlas.
4. The submesh is renamed CR_cvmru and written with the stock two-stream layout via Tools/ogrelayout.py,
   with tangents from the UVs. Placeholder material (Materials/cvmru.material) points at the stock CRA
   cvmine hull atlas; no new image.

--install copies cvmru.mesh/.skeleton to Assets/Models. <out> also gets uv_layout.png and build.json.
All Ogre/VDF I/O goes through the BZ98RBlenderToolKit serializers (Tools/bzmodellibs.py).
"""
import hashlib
import io
import json
import os
import runpy
import shutil
import sys
from pathlib import Path

import bpy
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
for _env, _name in (("BZ_TOOLKIT_DIR", "BZ98RBlenderToolKit"), ("BZ_TOOLBOX_DIR", "Battlezone98_Modding_Toolbox")):
    _p = ROOT.parent / _name
    if _env not in os.environ and _p.is_dir():
        os.environ[_env] = str(_p)
import ogrelayout  # noqa: E402
from bzmodellibs import ogremesh as om, ogremesh_serializer as oms  # noqa: E402

_argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def _opt(name, default):
    return Path(_argv[_argv.index(name) + 1]) if name in _argv else Path(default)


BUILD = os.environ.get("CVMRU_BUILD_DIR") or str(ROOT / ".build" / "cvmru")
STAGE = _opt("--stage", os.path.join(BUILD, "vdf_export"))
OUT = _opt("--out", os.path.join(BUILD, "model"))
INSTALL = "--install" in _argv
MATERIAL = "CR_cvmru"
HARD_DEG = 30.0      # dihedral angle that cuts a seam and splits vertex normals
MARGIN = 0.0040      # Blender packer margin (atlas fraction); only used to orient the islands for the repack
PACK_ROTATE = "AXIS_ALIGNED"  # packer rotation; beat "ANY" (57.6% vs 53.4% fill)
PAD_PX = 8           # gap kept between islands, in atlas pixels at ATLAS_PX: 8 px at 2048 = 4 px at 1024 (mip bleed)
ATLAS_PX = 2048


def sha(b):
    return hashlib.sha256(b).hexdigest()


def port():
    ship_vdf = ROOT / "Assets" / "Models" / "cvmru.vdf"
    assert sha((STAGE / "cvmru.vdf").read_bytes()) == sha(ship_vdf.read_bytes()), "stage VDF differs from Assets/Models/cvmru.vdf"
    pdir = OUT / "port"
    if pdir.exists():
        shutil.rmtree(pdir)
    pdir.mkdir(parents=True)
    argv = sys.argv
    sys.argv = ["port_models", "--dest", str(pdir), "--person", "False", "--turret", "False", str(STAGE / "cvmru.vdf")]
    try:
        runpy.run_module("bz98tools.bzrmodelporter.port_models", run_name="__main__")
    finally:
        sys.argv = argv
    return pdir


def read_ported(pdir):
    mesh = oms.MeshSerializer(io.BytesIO((pdir / "cvmru.mesh").read_bytes())).read()
    assert len(mesh.submesh_list) == 1
    sub = mesh.submesh_list[0]
    vd = sub.vertex_data
    e = vd.vertex_declaration.find_by_semantic(om.VES.POSITION)
    vb = vd.get_vertex_buffer(e.source)
    rows = np.frombuffer(bytes(vb.buffer), dtype="<f4").reshape(vd.vertex_count, -1)[:, :6].astype(np.float64)
    bones = np.zeros(vd.vertex_count, dtype=int)
    for i in range(vd.vertex_count):
        a = list(sub.bone_assignments_by_vertex_index(i))
        assert len(a) == 1 and abs(a[0].weight - 1.0) < 1e-6
        bones[i] = a[0].bone_index
    return mesh, rows[:, :3], rows[:, 3:6], bones, np.asarray(sub.index_array, dtype=int).reshape(-1, 3)


def _disk(r):
    return [(dy, dx) for dy in range(-r, r + 1) for dx in range(-r, r + 1) if dy * dy + dx * dx <= r * r]


def raster_core(tris):
    """Conservative cell coverage of triangles [n,3,2] given in atlas pixels (min corner at 0,0): every cell the
    triangle touches is set (each edge is pushed out by the cell's half-extent)."""
    w = int(np.ceil(tris[..., 0].max())) + 1
    h = int(np.ceil(tris[..., 1].max())) + 1
    core = np.zeros((h, w), dtype=bool)
    for t in tris:
        a2 = (t[1, 0] - t[0, 0]) * (t[2, 1] - t[0, 1]) - (t[2, 0] - t[0, 0]) * (t[1, 1] - t[0, 1])
        if abs(a2) < 1e-12:
            continue
        x0, x1 = int(np.floor(t[:, 0].min())), int(np.ceil(t[:, 0].max())) + 1
        y0, y1 = int(np.floor(t[:, 1].min())), int(np.ceil(t[:, 1].max())) + 1
        gx, gy = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
        ok = np.ones(gx.shape, dtype=bool)
        sg = 1.0 if a2 > 0 else -1.0
        for i in range(3):
            p, q = t[i], t[(i + 1) % 3]
            d = q - p
            ln = np.hypot(d[0], d[1])
            if ln < 1e-12:
                continue
            nx, ny = -sg * d[1] / ln, sg * d[0] / ln
            ok &= nx * (gx - p[0]) + ny * (gy - p[1]) + 0.5 * (abs(nx) + abs(ny)) >= 0
        core[y0:y1, x0:x1] |= ok
    return core


def dilate(core, r):
    pad = np.zeros((core.shape[0] + 2 * r, core.shape[1] + 2 * r), dtype=bool)
    pad[r:r + core.shape[0], r:r + core.shape[1]] = core
    out = np.zeros_like(pad)
    for dy, dx in _disk(r):
        out |= np.roll(pad, (dy, dx), axis=(0, 1))
    return out


def repack(muv, mchart, cids, atlas=ATLAS_PX, pad_px=PAD_PX):
    """Re-place the islands of a Blender-packed layout (orientations kept, 90 degree turns tried for rectangles) with a
    pixel-accurate first-fit packer: each island's conservative raster is dilated by pad_px / 2 and may not overlap any
    other, so islands end >= pad_px apart, thin islands and recess holes get filled, and one scale factor k (uniform
    texel density) is bisected to the largest that fits. Returns the new muv."""
    r = pad_px // 2
    n = len(cids)
    base, rows = [], []
    for c in cids:
        sel = np.where(mchart == c)[0]
        t = muv[sel]
        base.append((t - t.reshape(-1, 2).min(0)) * atlas)
        rows.append(sel)
    area0 = float(uv_a_sum(muv))

    def rect_pos(occ, frontier, h, w):
        hc = min(atlas, frontier + h)
        if h > atlas or w > atlas:
            return None
        s = np.zeros((hc + 1, atlas + 1), np.int32)
        s[1:, 1:] = occ[:hc].cumsum(0, dtype=np.int32).cumsum(1, dtype=np.int32)
        win = s[h:, w:] - s[:-h, w:] - s[h:, :-w] + s[:-h, :-w]
        nz = np.flatnonzero(win == 0)
        if not len(nz):
            return None
        return divmod(int(nz[0]), win.shape[1])

    def mask_pos(occ, frontier, m):
        h, w = m.shape
        if h > atlas or w > atlas:
            return None
        hc = min(atlas, frontier + h)
        corr = np.fft.irfft2(np.fft.rfft2(occ[:hc].astype(np.float64)) * np.conj(np.fft.rfft2(m.astype(np.float64), s=(hc, atlas))), s=(hc, atlas))
        nz = np.flatnonzero(corr[:hc - h + 1, :atlas - w + 1] < 0.5)
        if not len(nz):
            return None
        return divmod(int(nz[0]), atlas - w + 1)

    def attempt(k):
        occ = np.zeros((atlas, atlas), dtype=bool)
        frontier = 0
        out = [None] * n
        order = sorted(range(n), key=lambda i: -(base[i][..., 0].max() * base[i][..., 1].max()))
        for i in order:
            best = None
            for rot in (0, 1):
                t = base[i] * k
                if rot:
                    t = np.stack([t[..., 1], t[..., 0].max() - t[..., 0]], axis=-1)
                core = raster_core(t)
                h, w = core.shape[0] + 2 * r, core.shape[1] + 2 * r
                solid = core.mean() >= 0.9 or h * w < 1500
                if rot and not solid:
                    break
                if solid:
                    m = np.ones((h, w), dtype=bool)
                    pos = rect_pos(occ, frontier, h, w)
                else:
                    m = dilate(core, r)
                    pos = mask_pos(occ, frontier, m)
                if pos is not None and (best is None or pos[0] + h < best[0][0] + best[2].shape[0]):
                    best = (pos, t, m)
            if best is None:
                return None
            (y, x), t, m = best
            win = occ[y:y + m.shape[0], x:x + m.shape[1]]
            assert win.shape == m.shape and not (win & m).any(), ("repack overlap", i, y, x)  # re-check rect_pos/FFT
            win |= m
            frontier = max(frontier, y + m.shape[0])
            out[i] = t + np.array([x + r, y + r])
        res = np.zeros_like(muv)
        for i in range(n):
            res[rows[i]] = out[i] / atlas
        return res

    lo, hi = 1.1, 1.35  # measured: k 1.24 fits (fill ~0.63), 1.26 does not; k = 1 is the Blender layout (fill 0.41)
    best = None
    for it in range(5):
        k = (lo + hi) / 2
        got = attempt(k)
        print("REPACK", it, "k", round(k, 4), "fill", round(area0 * k * k, 4) if got is not None else "no fit", flush=True)
        if got is None:
            hi = k
        else:
            best, lo = got, k
    if best is None:
        best = attempt(lo)
    assert best is not None, "repack found no layout"
    return best


def unwrap(pos, nrm, bones, tris):
    """UV islands. Returns per-triangle uv [T,3,2], tangent hint [T,3], island id, kept triangles, per-corner normals
    [T,3,3], chart id per triangle, stats.

    Every chart (faces joined across soft edges of one class) is its own island: no host/skirt projection, so no
    triangle shares or collapses another chart's texels. Vertex normals are split per chart (area-weighted face
    normals of that chart), so hard edges are real seams in the mesh."""
    key, wid, wpos = {}, np.zeros(len(pos), dtype=int), []
    for i, p in enumerate(pos):  # weld per bone so every part is its own connected set
        k = (int(bones[i]),) + tuple(np.round(p, 4))
        if k not in key:
            key[k] = len(wpos)
            wpos.append(p)
        wid[i] = key[k]
    wpos = np.array(wpos)
    faces, keep = [], []
    for t, tri in enumerate(tris):
        f = [int(wid[v]) for v in tri]
        if len(set(f)) == 3 and np.linalg.norm(np.cross(wpos[f[1]] - wpos[f[0]], wpos[f[2]] - wpos[f[0]])) > 1e-9:
            faces.append(f)
            keep.append(t)
    dropped = len(tris) - len(keep)  # zero-area slivers in the source GEOs
    tris = tris[keep]
    nf = len(faces)
    fn = np.array([np.cross(wpos[f[1]] - wpos[f[0]], wpos[f[2]] - wpos[f[0]]) for f in faces])
    area = np.linalg.norm(fn, axis=1) / 2
    fn /= (area * 2)[:, None]
    part_of = np.array([int(bones[t[0]]) for t in tris])

    def cls(n):  # game space: +Y up, +Z forward
        return 1 if n[1] < -0.5 else (2 if n[2] < -0.6 else 0)  # underside, rear, other

    fcls = [cls(n) for n in fn]
    edge_faces = {}
    for fi, f in enumerate(faces):
        for k in range(3):
            edge_faces.setdefault(tuple(sorted((f[k], f[(k + 1) % 3]))), []).append(fi)
    # 1. charts: faces joined across soft edges of one class; hard edges and class changes are seams
    cos_hard = np.cos(np.radians(HARD_DEG))
    par = list(range(nf))

    def find(x):
        while par[x] != x:
            par[x] = par[par[x]]
            x = par[x]
        return x

    for e, fl in edge_faces.items():
        if len(fl) == 2 and float(fn[fl[0]] @ fn[fl[1]]) >= cos_hard and fcls[fl[0]] == fcls[fl[1]]:
            par[find(fl[0])] = find(fl[1])
    chart = np.array([find(i) for i in range(nf)])
    majf = np.ones(nf, dtype=bool)

    # 2. unwrap every chart
    mf = np.where(majf)[0]
    seams = {e for e, fl in edge_faces.items() if len(fl) != 2 or chart[fl[0]] != chart[fl[1]]}
    used = sorted({v for fi in mf for v in faces[fi]})
    vnew = {v: i for i, v in enumerate(used)}
    me = bpy.data.meshes.new("cvmru_uv")
    me.from_pydata([tuple(wpos[v]) for v in used], [], [[vnew[v] for v in faces[fi]] for fi in mf])
    me.update()
    ob = bpy.data.objects.new("cvmru_uv", me)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    ekey = {tuple(sorted(e.vertices)): e for e in me.edges}
    for e in seams:
        k = tuple(sorted((vnew.get(e[0], -1), vnew.get(e[1], -1))))
        if k in ekey:
            ekey[k].use_seam = True
    me.uv_layers.new(name="UVMap")
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.unwrap(method="ANGLE_BASED", margin=0.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    uvl = me.uv_layers.active.data  # re-fetched after every mode switch: the old reference goes stale
    muv = np.array([[uvl[li].uv[0], uvl[li].uv[1]] for li in range(len(me.loops))]).reshape(len(mf), 3, 2)
    marea, mfn = area[mf], fn[mf]
    mchart = chart[mf]
    cids = sorted(set(mchart.tolist()))
    uv_a0 = np.abs(np.cross(muv[:, 1] - muv[:, 0], muv[:, 2] - muv[:, 0])) / 2
    fallback = []
    for c in cids:  # uniform density: UV area = 3D area (metres); a chart that collapsed goes planar
        m = mchart == c
        r = uv_a0[m] / marea[m]
        if not np.isfinite(r).all() or (r < 1e-3 * np.median(r)).any():
            nn = (mfn[m] * marea[m][:, None]).sum(0)
            nn /= np.linalg.norm(nn)
            ax = np.cross(nn, [0.0, 1.0, 0.0] if abs(nn[1]) < 0.9 else [1.0, 0.0, 0.0])
            ax /= np.linalg.norm(ax)
            ay = np.cross(nn, ax)
            for j in np.where(m)[0]:
                for k in range(3):
                    q = wpos[faces[mf[j]][k]]
                    muv[j, k] = (q @ ax, q @ ay)
            fallback.append(int(c))
        a2 = (np.abs(np.cross(muv[m][:, 1] - muv[m][:, 0], muv[m][:, 2] - muv[m][:, 0])) / 2).sum()
        s = np.sqrt(marea[m].sum() / a2)
        cen = muv[m].reshape(-1, 2).mean(0)
        muv[m] = (muv[m] - cen) * s + cen
    for j, poly in enumerate(me.polygons):
        for k, li in enumerate(poly.loop_indices):
            uvl[li].uv = tuple(muv[j, k])
    me.update()
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.context.scene.tool_settings.use_uv_select_sync = True
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(udim_source="CLOSEST_UDIM", rotate=True, rotate_method=PACK_ROTATE, shape_method="CONCAVE",
                            margin_method="FRACTION", margin=MARGIN)
    bpy.ops.object.mode_set(mode="OBJECT")
    uvl = me.uv_layers.active.data
    muv = np.array([[uvl[li].uv[0], uvl[li].uv[1]] for li in range(len(me.loops))]).reshape(len(mf), 3, 2)

    muv = repack(muv, mchart, cids)
    uv = np.zeros((nf, 3, 2))
    tan = np.zeros((nf, 3))
    isl = np.zeros(nf, dtype=int)
    uv[mf] = muv
    order = {c: i for i, c in enumerate(cids)}
    for fi in range(nf):
        isl[fi] = order[int(chart[fi])]
        t = np.cross(fn[fi], [0.0, 1.0, 0.0] if abs(fn[fi][1]) < 0.9 else [1.0, 0.0, 0.0])  # fallback tangent only
        tan[fi] = t / max(np.linalg.norm(t), 1e-12)
    # split vertex normals: area-weighted face normals of the vertex's own chart (hard edges stay hard)
    acc = {}
    for fi, f in enumerate(faces):
        for k in range(3):
            key = (f[k], int(chart[fi]))
            acc[key] = acc.get(key, 0.0) + fn[fi] * area[fi]
    tn = np.zeros((nf, 3, 3))
    for fi, f in enumerate(faces):
        for k in range(3):
            v = acc[(f[k], int(chart[fi]))]
            tn[fi, k] = v / max(np.linalg.norm(v), 1e-12)
    assert np.isfinite(uv).all() and uv.min() >= 0.0 and uv.max() <= 1.0, (uv.min(), uv.max())
    fill = float(uv_a_sum(muv))
    stats = dict(islands=len(cids), atlasFill=round(fill, 4), planarFallbackCharts=fallback,
                 droppedSourceSlivers=int(dropped), seamEdges=len(seams), hardAngleNormals=True)
    return uv, tan, isl, tris, tn, chart, stats


def uv_a_sum(muv):
    return (np.abs(np.cross(muv[:, 1] - muv[:, 0], muv[:, 2] - muv[:, 0])) / 2).sum()


def tangents(rows, index, hint, hostn):
    """Per-vertex tangent from UV gradients; vertices only on collapsed skirt triangles use the host plate's."""
    t = np.zeros((len(rows), 3))
    for tri in index.reshape(-1, 3):
        p = rows[tri, :3].astype(float)
        uv = rows[tri, 6:8].astype(float)
        a, b = uv[1] - uv[0], uv[2] - uv[0]
        det = a[0] * b[1] - b[0] * a[1]
        if abs(det) > 1e-12:
            v = ((p[1] - p[0]) * b[1] - (p[2] - p[0]) * a[1]) / det
            for i in tri:
                t[i] += v
    n = rows[:, 3:6].astype(float)
    t -= n * (t * n).sum(1)[:, None]
    ln = np.linalg.norm(t, axis=1)
    weak = ln <= 1e-9
    t[weak] = hint[weak] - n[weak] * (hint[weak] * n[weak]).sum(1)[:, None]
    ln = np.linalg.norm(t, axis=1)
    still = ln <= 1e-9  # hint parallel to the normal: use an in-plane axis perpendicular to the normal
    if still.any():
        t[still] = np.cross(n[still], hostn[still])
        ln = np.linalg.norm(t, axis=1)
    assert (ln > 1e-9).all(), "vertex without tangent"
    return (t / ln[:, None]).astype("<f4")


def build_mesh(src, pos, tn, chart, bones, uv, tan, tris):
    vmap, rows, vb, hint, idx = {}, [], [], [], []
    for t in range(len(tris)):
        for k in range(3):
            v = int(tris[t][k])
            key = (v, int(chart[t]), round(float(uv[t, k, 0]), 6), round(float(uv[t, k, 1]), 6))
            if key not in vmap:
                vmap[key] = len(rows)
                rows.append(np.r_[pos[v], tn[t, k], uv[t, k]])
                vb.append(int(bones[v]))
                hint.append(tan[t])
            idx.append(vmap[key])
    rows = np.array(rows, dtype="<f4")
    idx = np.array(idx, dtype="<u2")
    assert len(rows) < 65535
    hint = np.array(hint)
    hostn = np.cross(rows[:, 3:6].astype(float), [0.0, 1.0, 0.0]) + np.array([1e-6, 0.0, 0.0])
    data = np.column_stack([rows, tangents(rows, idx, hint, hostn)]).astype("<f4")
    mesh = om.Mesh()
    mesh.skeleton_name = "cvmru.skeleton"
    mesh.aabb = src.aabb
    mesh.bound_radius = src.bound_radius
    mesh.write_empty_name_table = src.write_empty_name_table
    sub = mesh.create_submesh()
    sub.material_name = MATERIAL
    sub.index_count = len(idx)
    sub.indices_32_bit = False
    sub.set_index_buffer(idx.tobytes())
    vd = sub.create_vertex_data(len(data))
    ogrelayout.fill_vertex_data(vd, data)
    for i, b in enumerate(vb):
        sub.create_bone_assignment(i, b, 1.0)
    out = io.BytesIO()
    oms.MeshSerializer(out).write(mesh)
    return out.getvalue(), rows, idx


def layout_png(uv, island, path):
    """Island fill + outline, drawn with numpy and saved through bpy (Blender's Python has no PIL)."""
    S = 2048
    img = np.zeros((S, S, 3), dtype=np.float32) + 0.1
    rng = np.random.RandomState(3)
    cols = rng.randint(80, 255, (island.max() + 1, 3)) / 255.0
    for t in range(len(uv)):
        p = uv[t] * (S - 1)
        c = cols[island[t]]
        x0, y0 = np.floor(p.min(0)).astype(int)
        x1, y1 = np.ceil(p.max(0)).astype(int)
        xs, ys = np.meshgrid(np.arange(max(x0, 0), min(x1, S - 1) + 1), np.arange(max(y0, 0), min(y1, S - 1) + 1))
        d = (p[1, 1] - p[2, 1]) * (p[0, 0] - p[2, 0]) + (p[2, 0] - p[1, 0]) * (p[0, 1] - p[2, 1])
        if abs(d) < 1e-9:
            continue
        a = ((p[1, 1] - p[2, 1]) * (xs - p[2, 0]) + (p[2, 0] - p[1, 0]) * (ys - p[2, 1])) / d
        b = ((p[2, 1] - p[0, 1]) * (xs - p[2, 0]) + (p[0, 0] - p[2, 0]) * (ys - p[2, 1])) / d
        inside = (a >= 0) & (b >= 0) & (a + b <= 1)
        img[ys[inside], xs[inside]] = c * 0.35
        for i in range(3):
            q0, q1 = p[i], p[(i + 1) % 3]
            n = int(max(abs(q1 - q0).max(), 1)) + 1
            tt = np.linspace(0, 1, n)[:, None]
            pts = (q0 + (q1 - q0) * tt).round().astype(int)
            img[np.clip(pts[:, 1], 0, S - 1), np.clip(pts[:, 0], 0, S - 1)] = c
    m = PAD_PX // 2 * S // ATLAS_PX
    img[[m, S - 1 - m], m:S - m] = 0.5
    img[m:S - m, [m, S - 1 - m]] = 0.5
    rgba = np.ones((S, S, 4), dtype=np.float32)
    rgba[..., :3] = img[::-1]  # image row 0 is the bottom in Blender
    im = bpy.data.images.new("cvmru_uv_layout", S, S, alpha=False)
    im.pixels.foreach_set(rgba.ravel())
    im.filepath_raw = str(path)
    im.file_format = "PNG"
    im.save()


MATERIAL_TEXT = """import * from "CR_BZBase.material"

// Placeholder: reuses the stock CRA cvmine hull atlas until the cvmru texture pass replaces it.
material CR_cvmru : CR_BZBase
{
\tset_texture_alias DiffuseMap cvmine_d.dds
\tset_texture_alias NormalMap cvmine_N.dds
\tset_texture_alias SpecularMap cvmine_S.dds
\tset_texture_alias EmissiveMap cvmine_e.dds

\tset $diffuse "1 1 1"
\tset $ambient "1 1 1"
\tset $specular ".7 .7 .7"
\tset $shininess "127"
}
"""


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    pdir = port()
    src, pos, nrm, bones, tris = read_ported(pdir)
    uv, tan, island, tris2, tn, chart, stats = unwrap(pos, nrm, bones, tris)
    raw, rows, idx = build_mesh(src, pos, tn, chart, bones, uv, tan, tris2)
    skel = (pdir / "cvmru.skeleton").read_bytes()
    (OUT / "cvmru.mesh").write_bytes(raw)
    (OUT / "cvmru.skeleton").write_bytes(skel)
    layout_png(uv, island, OUT / "uv_layout.png")
    isl_bones = {}
    for t in range(len(tris2)):
        isl_bones.setdefault(int(island[t]), set()).add(int(bones[tris2[t][0]]))
    um = uv.reshape(-1, 2)
    info = dict(stats, triangles=len(tris2), vertices=len(rows), hardAngleDeg=HARD_DEG, margin=MARGIN, padPx=PAD_PX, atlasPx=ATLAS_PX,
                uvRange=[um.min(0).tolist(), um.max(0).tolist()],
                islandBones={str(k): sorted(v) for k, v in sorted(isl_bones.items())},
                meshSha256=sha(raw), skeletonSha256=sha(skel))
    (OUT / "build.json").write_text(json.dumps(info, indent=2) + "\n", newline="\n")
    (OUT / "cvmru.material").write_text(MATERIAL_TEXT, newline="\n")
    if INSTALL:
        shutil.copyfile(OUT / "cvmru.mesh", ROOT / "Assets" / "Models" / "cvmru.mesh")
        shutil.copyfile(OUT / "cvmru.skeleton", ROOT / "Assets" / "Models" / "cvmru.skeleton")
        mat = ROOT / "Materials" / "cvmru.material"
        if not mat.exists():  # never clobber the textured material with the placeholder
            mat.write_text(MATERIAL_TEXT, newline="\n")
    print("CVMRU", stats, "tris", len(tris2), "verts", len(rows), "uv", um.min(0), um.max(0), flush=True)


main()
