"""Build the CRA MRU (cvmru) Ogre mesh + skeleton from the exported VDF/GEOs, UV-islanded for texturing.

    blender -b --python Tools/UnitsAndBuildings/Build-CraMruModel.py -- [--stage DIR] [--out DIR] [--install]

1. Stage: DIR (default <build root>/vdf_export, Export-CraMruVdf.py output) must hold the same
   cvmru.vdf as Assets/Models/cvmru.vdf plus its GEOs.
2. Port: the installed toolkit's port_models (VDF + GEO -> .mesh/.skeleton) runs into <out>/port. The hull
   GEOs carry no UVs or texture, so the port gives one flat-colour submesh.
3. UV islands (for a later texture-projection pass): hull and parts are unwelded per bone, seams go on hard
   edges (> HARD_DEG) and between top/sides, underside and rear faces, the toolkit's angle-based unwrap
   flattens each island, every island is rescaled to one texel density (UV area proportional to 3D area),
   and Blender's packer fits ONE atlas with MARGIN spacing. The moving parts (AR1/AR2, FT1/FT2, MST) are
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
HARD_DEG = 50.0      # dihedral angle that cuts a seam
MAJOR_AREA = 0.3     # m^2: charts at least this big (or a part's largest) get their own island
MARGIN = 0.006       # atlas margin as a fraction of the atlas (~12 px at 2048)
PACK_ROTATE = "AXIS_ALIGNED"  # packer rotation; beat "ANY" (57.6% vs 53.4% fill)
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


def unwrap(pos, nrm, bones, tris):
    """UV islands. Returns per-triangle uv [T,3,2], tangent hint [T,3], island id, kept triangles, major mask, stats.

    Major charts (>= MAJOR_AREA, or the largest of their part) are unwrapped and packed. Smaller charts (recess
    walls, slats) have no room for their own gutters: they are projected onto the plate they touch with that
    island's own 3D->UV map, so they cost no atlas area and their tangent follows the plate."""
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
    carea = {}
    for fi in range(nf):
        carea[int(chart[fi])] = carea.get(int(chart[fi]), 0.0) + area[fi]
    cpart = {int(chart[fi]): int(part_of[fi]) for fi in range(nf)}
    # 2. major charts; a part with no big chart promotes its largest
    major = {c for c, a in carea.items() if a >= MAJOR_AREA}
    for pt in set(cpart.values()):
        if not any(cpart[c] == pt for c in major):
            major.add(max((c for c in carea if cpart[c] == pt), key=lambda c: carea[c]))
    # 3. skirt charts: host = adjacent already-hosted chart of the same part with the longest shared border
    cb = {}
    for e, fl in edge_faces.items():
        if len(fl) == 2 and chart[fl[0]] != chart[fl[1]] and part_of[fl[0]] == part_of[fl[1]]:
            a, b = int(chart[fl[0]]), int(chart[fl[1]])
            length = float(np.linalg.norm(wpos[e[0]] - wpos[e[1]]))
            cb[(a, b)] = cb.get((a, b), 0.0) + length
            cb[(b, a)] = cb.get((b, a), 0.0) + length
    host = {c: c for c in major}
    pending = sorted(c for c in carea if c not in major)
    while pending:
        best = None
        for c in pending:
            cand = {o: length for (x, o), length in cb.items() if x == c and o in host}
            if cand:
                o = max(sorted(cand), key=lambda k: cand[k])
                if best is None or cand[o] > best[2]:
                    best = (c, o, cand[o])
        if best is None:  # disconnected from every major: becomes one
            c = pending[0]
            host[c] = c
            major.add(c)
            pending.remove(c)
            continue
        host[best[0]] = host[best[1]]
        pending.remove(best[0])
    majf = np.array([int(chart[fi]) in major for fi in range(nf)])

    # 4. unwrap the major faces only
    mf = np.where(majf)[0]
    seams = {e for e, fl in edge_faces.items() if any(int(chart[f]) in major for f in fl)
             and (len(fl) != 2 or chart[fl[0]] != chart[fl[1]])}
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

    uv = np.zeros((nf, 3, 2))
    tan = np.zeros((nf, 3))
    isl = np.zeros(nf, dtype=int)
    uv[mf] = muv
    order = {c: i for i, c in enumerate(cids)}
    # Per major chart: 2D affine from in-plane coords (q.ax, q.ay) to UV. A 3D fit on a flat chart is
    # rank-deficient along the normal and sends off-plane skirt vertices to UVs in the thousands.
    maps = {}
    for c in cids:
        m = mchart == c
        P = np.array([wpos[faces[mf[j]][k]] for j in np.where(m)[0] for k in range(3)])
        Q = muv[m].reshape(-1, 2)
        nn = (mfn[m] * marea[m][:, None]).sum(0)
        nn /= np.linalg.norm(nn)
        ax = np.cross(nn, [0.0, 1.0, 0.0] if abs(nn[1]) < 0.9 else [1.0, 0.0, 0.0])
        ax /= np.linalg.norm(ax)
        ay = np.cross(nn, ax)
        sol = np.linalg.lstsq(np.c_[P @ ax, P @ ay, np.ones(len(P))], Q, rcond=None)[0]
        maps[c] = (sol, ax, ay, P, Q)
    for fi in range(nf):
        c = int(chart[fi])
        if majf[fi]:
            isl[fi] = order[c]
            continue
        M, ax, ay, P, Q = maps[int(host[c])]
        isl[fi] = order[int(host[c])]
        for k in range(3):  # nearest host vertex: a recess wall's floor edge projects into the plate's cut-out
            q = wpos[faces[fi][k]]  # hole (empty texels), so snap to the rim instead of projecting
            uv[fi, k] = Q[int(np.argmin(((P - q) ** 2).sum(1)))]
        t = M[0, 0] * ax + M[1, 0] * ay  # dU/dx within the host plane
        tan[fi] = t / max(np.linalg.norm(t), 1e-12)
    assert np.isfinite(uv).all() and uv.min() >= 0.0 and uv.max() <= 1.0, (uv.min(), uv.max())
    fill = float(uv_a_sum(muv))
    stats = dict(islands=len(cids), atlasFill=round(fill, 4), skirtTriangles=int((~majf).sum()), planarFallbackCharts=fallback,
                 droppedSourceSlivers=int(dropped), seamEdges=len(seams), majorAreaM2=MAJOR_AREA)
    return uv, tan, isl, tris, majf, stats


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


def build_mesh(src, pos, nrm, bones, uv, tan, tris):
    vmap, rows, vb, hint, idx = {}, [], [], [], []
    for t in range(len(tris)):
        for k in range(3):
            v = int(tris[t][k])
            key = (v, round(float(uv[t, k, 0]), 6), round(float(uv[t, k, 1]), 6))
            if key not in vmap:
                vmap[key] = len(rows)
                rows.append(np.r_[pos[v], nrm[v], uv[t, k]])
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
    m = int(MARGIN * S)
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
    uv, tan, island, tris2, majf, stats = unwrap(pos, nrm, bones, tris)
    raw, rows, idx = build_mesh(src, pos, nrm, bones, uv, tan, tris2)
    skel = (pdir / "cvmru.skeleton").read_bytes()
    (OUT / "cvmru.mesh").write_bytes(raw)
    (OUT / "cvmru.skeleton").write_bytes(skel)
    layout_png(uv[majf], island[majf], OUT / "uv_layout.png")
    isl_bones = {}
    for t in range(len(tris2)):
        isl_bones.setdefault(int(island[t]), set()).add(int(bones[tris2[t][0]]))
    um = uv[majf].reshape(-1, 2)
    info = dict(stats, triangles=len(tris2), vertices=len(rows), hardAngleDeg=HARD_DEG, margin=MARGIN,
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
