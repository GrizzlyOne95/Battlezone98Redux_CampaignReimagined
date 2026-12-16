#!/usr/bin/env python3
"""Build CR's four replacement scrap meshes (npscr1, npscr2, npscr3, sscr_1).

Replaces the stock 4-6 triangle scrap tetrahedra with detailed, manifold,
torn-metal wreckage solids mapped with face-local UVs to CR's broken-metal
fracture interior texture set (cr_scrap_metal_{d,n,s,e}.dds, copied from
OpenShim's 512 px openshim_fracture_interior*.dds).

Run with Blender 5.2 headless:
    blender --background --python Tools/Assets/Build-ScrapMeshes.py -- [--render <dir>]

Every binary .mesh is written and verified exclusively through
BZ98RBlenderToolKit's ogremesh_serializer (via Tools/bzmodellibs.py).
"""
from __future__ import annotations

import argparse
import io
import math
import struct
import sys
from collections import deque
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "Tools"))
from bzmodellibs import ogremesh as om, ogremesh_serializer as oms  # noqa: E402

MODEL_DIR = ROOT / "Assets" / "ModelFixes"
TEX_DIR = ROOT / "Assets" / "Textures"

TILE_M = 0.85  # metres per 512 px broken-metal texture tile (~600 px/m)

SCRAP_SPECS = (
    ("npscr1", "scarpmat2", "npscr1.skeleton"),
    ("npscr2", "scrapmat3", "npscr2.skeleton"),
    ("npscr3", "scrapmat4", "npscr3.skeleton"),
    ("sscr_1", "scrapmat", "sscr_1.skeleton"),
)


# ------------------------------------------------------------------ Blender helpers
def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_prism_obj(
    name: str,
    poly_xy: list[tuple[float, float]],
    z0: float,
    z1: float,
    *,
    top_scale: float = 1.0,
    top_shift: tuple[float, float] = (0.0, 0.0),
    z_jitter: list[tuple[float, float]] | None = None,
    loc: tuple[float, float, float] = (0.0, 0.0, 0.0),
    rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> bpy.types.Object:
    """Create a closed, watertight extruded polygon slab (triangulated)."""
    mesh = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)

    bm = bmesh.new()
    cx = sum(p[0] for p in poly_xy) / len(poly_xy)
    cy = sum(p[1] for p in poly_xy) / len(poly_xy)
    bot_verts = []
    top_verts = []
    for i, (x, y) in enumerate(poly_xy):
        dz0, dz1 = z_jitter[i] if z_jitter else (0.0, 0.0)
        bot_verts.append(bm.verts.new((x, y, z0 + dz0)))
        tx = cx + (x - cx) * top_scale + top_shift[0]
        ty = cy + (y - cy) * top_scale + top_shift[1]
        top_verts.append(bm.verts.new((tx, ty, z1 + dz1)))

    n = len(poly_xy)
    bm.faces.new(list(reversed(bot_verts)))
    bm.faces.new(top_verts)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((bot_verts[i], bot_verts[j], top_verts[j], top_verts[i]))

    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(mesh)
    bm.free()

    mat = (
        Matrix.Translation(Vector(loc))
        @ Euler(tuple(math.radians(a) for a in rot_deg), "XYZ").to_matrix().to_4x4()
    )
    mesh.transform(mat)
    mesh.update()
    return obj


def make_box_obj(
    name: str,
    size: tuple[float, float, float],
    loc: tuple[float, float, float] = (0.0, 0.0, 0.0),
    rot_deg: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> bpy.types.Object:
    sx, sy, sz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
    poly = [(-sx, -sy), (sx, -sy), (sx, sy), (-sx, sy)]
    return make_prism_obj(name, poly, -sz, sz, loc=loc, rot_deg=rot_deg)


def mesh_fingerprint(obj: bpy.types.Object) -> tuple[int, int, float]:
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    vol = abs(bm.calc_volume())
    res = (len(bm.verts), len(bm.faces), round(vol, 6))
    bm.free()
    return res


def assert_manifold(obj: bpy.types.Object, label: str) -> None:
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.edges.ensure_lookup_table()
    bad = [e for e in bm.edges if not e.is_manifold]
    bm.free()
    if bad:
        raise RuntimeError(f"{label}: mesh is non-manifold ({len(bad)} non-manifold edges)")


def apply_boolean(
    target: bpy.types.Object,
    cutter: bpy.types.Object,
    operation: str,
    label: str,
) -> None:
    """Apply one EXACT boolean, assert it changed the mesh and left it manifold."""
    before = mesh_fingerprint(target)
    mod = target.modifiers.new(name=f"Bool_{label}", type="BOOLEAN")
    mod.operation = operation
    mod.solver = "EXACT"
    mod.object = cutter

    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)

    bpy.data.objects.remove(cutter, do_unlink=True)

    # Triangulate non-planar faces immediately after each boolean to keep subsequent
    # exact booleans numerically rock-solid.
    bm = bmesh.new()
    bm.from_mesh(target.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(target.data)
    bm.free()
    target.data.update()

    after = mesh_fingerprint(target)
    if after == before:
        raise RuntimeError(f"{label}: boolean {operation} had no effect ({before})")
    assert_manifold(target, label)


def full_cleanup(obj: bpy.types.Object, label: str) -> None:
    """Full Blender hygiene pass per BZ_MODEL_RULES.md."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)

    # 1. Merge by distance
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
    # 2. Remove loose geometry
    loose_v = [v for v in bm.verts if not v.link_edges]
    if loose_v:
        bmesh.ops.delete(bm, geom=loose_v, context="VERTS")
    loose_e = [e for e in bm.edges if not e.link_faces]
    if loose_e:
        bmesh.ops.delete(bm, geom=loose_e, context="EDGES")
    # 3. Degenerate dissolve
    bmesh.ops.dissolve_degenerate(bm, dist=1e-4, edges=bm.edges[:])
    # 4. Limited dissolve of coplanar faces
    bmesh.ops.dissolve_limit(
        bm,
        angle_limit=math.radians(0.5),
        use_dissolve_boundaries=False,
        verts=bm.verts[:],
        edges=bm.edges[:],
    )
    # 5. Split concave and non-planar faces
    bmesh.ops.connect_verts_concave(bm, faces=bm.faces[:])
    bmesh.ops.connect_verts_nonplanar(bm, angle_limit=math.radians(0.5), faces=bm.faces[:])
    # 6. Beauty triangulate
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    # 7. Dissolve any tiny post-triangulation slivers (area < 1e-7) without welding distant verts
    bmesh.ops.dissolve_degenerate(bm, dist=2e-4, edges=bm.edges[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])

    # Assertions: no non-manifold edges, no loose verts, no degenerate triangles
    bad_edges = [e for e in bm.edges if not e.is_manifold]
    degen_faces = [f for f in bm.faces if f.calc_area() < 1e-7]
    loose_after = [v for v in bm.verts if not v.link_faces]
    if bad_edges or degen_faces or loose_after:
        bm.free()
        raise RuntimeError(
            f"{label}: cleanup failed (non-manifold={len(bad_edges)}, "
            f"degen={len(degen_faces)}, loose={len(loose_after)})"
        )

    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()


# ------------------------------------------------------------------ 4 scrap shapes
# All built in Blender Z-up coordinates (+Z up), then grounded so min_z = 0.
# Footprint targets match the stock scrap size classes:
#   npscr1: ~1.18 x 0.90 x 0.36 m (low jagged armor slab + bent rib + upturned flap)
#   sscr_1: ~1.16 x 0.92 x 0.42 m (creased wedge plate + snapped beam + flange)
#   npscr2: ~1.30 x 1.95 x 0.98 m (tilted bulkhead + bent girder + sheared fins)
#   npscr3: ~2.55 x 3.05 x 1.04 m (crashed chassis deck + folded wall + ribs + cowling)

def build_npscr1() -> bpy.types.Object:
    """Small scrap: jagged torn hull plate with a bent structural rib & upturned flap."""
    # Main jagged thick armor slab resting near ground
    plate_poly = [
        (-0.36, -0.40),
        (0.18, -0.44),
        (0.58, -0.26),
        (0.76, 0.08),
        (0.52, 0.38),
        (0.06, 0.42),
        (-0.32, 0.24),
        (-0.40, -0.08),
    ]
    z_jit = [
        (0.0, 0.02), (0.0, -0.01), (0.01, 0.03), (0.02, 0.01),
        (0.0, 0.02), (0.0, -0.01), (0.01, 0.01), (0.0, 0.0),
    ]
    base = make_prism_obj(
        "npscr1", plate_poly, 0.0, 0.11, top_scale=0.94, z_jitter=z_jit
    )

    # Upturned sheared corner flap buried into the right-rear edge
    flap_poly = [(-0.26, -0.20), (0.30, -0.16), (0.34, 0.14), (0.04, 0.24), (-0.28, 0.12)]
    flap = make_prism_obj(
        "flap", flap_poly, -0.05, 0.06, top_scale=0.92,
        loc=(0.24, 0.06, 0.14), rot_deg=(24, -28, 18),
    )
    apply_boolean(base, flap, "UNION", "npscr1_flap")

    # Structural I-rib / box beam welded diagonally across the slab
    rib = make_box_obj("rib", (0.86, 0.13, 0.14), loc=(0.08, -0.04, 0.11), rot_deg=(4, -6, 28))
    apply_boolean(base, rib, "UNION", "npscr1_rib")

    # Jagged secondary armor shard fused along the front-left
    shard_poly = [(-0.22, -0.15), (0.20, -0.18), (0.26, 0.08), (-0.06, 0.20), (-0.24, 0.05)]
    shard = make_prism_obj(
        "shard", shard_poly, -0.04, 0.07, top_scale=0.88,
        loc=(-0.10, -0.12, 0.10), rot_deg=(-14, 16, -22),
    )
    apply_boolean(base, shard, "UNION", "npscr1_shard")

    # Recessed panel seam cut into the top of the main plate
    groove = make_box_obj("groove", (0.34, 0.14, 0.06), loc=(-0.02, 0.16, 0.115), rot_deg=(0, 0, 12))
    apply_boolean(base, groove, "DIFFERENCE", "npscr1_recess")

    return base


def build_sscr_1() -> bpy.types.Object:
    """Unit-drop scrap: folded wedge hull fragment with a protruding snapped strut."""
    # Lower jagged base deck
    deck_poly = [
        (-0.34, -0.36),
        (0.28, -0.40),
        (0.66, -0.14),
        (0.58, 0.30),
        (0.08, 0.42),
        (-0.34, 0.22),
    ]
    base = make_prism_obj("sscr_1", deck_poly, 0.0, 0.10, top_scale=0.93)

    # Folded upper armor wing (creased ~34 deg along the spine)
    wing_poly = [(-0.36, -0.24), (0.36, -0.20), (0.42, 0.14), (0.12, 0.28), (-0.32, 0.20)]
    wing = make_prism_obj(
        "wing", wing_poly, -0.05, 0.065, top_scale=0.92,
        loc=(0.12, 0.08, 0.16), rot_deg=(32, -16, -14),
    )
    apply_boolean(base, wing, "UNION", "sscr1_wing")

    # Snapped structural strut jutting out diagonally from the tear
    strut = make_box_obj("strut", (0.88, 0.12, 0.11), loc=(0.18, -0.06, 0.16), rot_deg=(8, -22, -32))
    apply_boolean(base, strut, "UNION", "sscr1_strut")

    # Chunky torn bulkhead collar / flange on the left side
    collar_poly = [(-0.18, -0.20), (0.16, -0.22), (0.20, 0.12), (-0.08, 0.22), (-0.22, 0.04)]
    collar = make_prism_obj(
        "collar", collar_poly, -0.04, 0.14, top_scale=0.84,
        loc=(-0.18, 0.04, 0.11), rot_deg=(-10, 18, 25),
    )
    apply_boolean(base, collar, "UNION", "sscr1_collar")

    # Recessed hatch/vent cut into the folded wing
    cut = make_box_obj("cut", (0.28, 0.16, 0.06), loc=(0.14, 0.12, 0.22), rot_deg=(32, -16, -14))
    apply_boolean(base, cut, "DIFFERENCE", "sscr1_recess")

    return base


def build_npscr2() -> bpy.types.Object:
    """Medium scrap: tilted bulkhead slab leaning on jagged base + bent girder + fins."""
    # Broad jagged foundation slab (matching stock ~1.2 x 2.0 m footprint)
    base_poly = [
        (-0.38, -0.94),
        (0.30, -0.96),
        (0.76, -0.44),
        (0.80, 0.36),
        (0.36, 0.94),
        (-0.26, 0.88),
        (-0.42, 0.18),
    ]
    base = make_prism_obj("npscr2", base_poly, 0.0, 0.16, top_scale=0.93)

    # Heavy tilted bulkhead wall rising to ~0.95 m
    wall_poly = [
        (-0.52, -0.78),
        (0.46, -0.72),
        (0.58, 0.10),
        (0.28, 0.78),
        (-0.36, 0.64),
        (-0.56, -0.10),
    ]
    wall = make_prism_obj(
        "wall", wall_poly, -0.10, 0.12, top_scale=0.90,
        loc=(0.14, -0.04, 0.44), rot_deg=(12, -52, 10),
    )
    apply_boolean(base, wall, "UNION", "npscr2_wall")

    # Bent structural box girder thrusting diagonally through the wreckage
    girder1 = make_box_obj("girder1", (1.28, 0.20, 0.18), loc=(0.16, 0.18, 0.36), rot_deg=(18, -32, 42))
    apply_boolean(base, girder1, "UNION", "npscr2_girder1")

    # Counter-angled secondary sheared armor fin
    fin_poly = [(-0.34, -0.28), (0.38, -0.22), (0.44, 0.18), (-0.10, 0.34), (-0.38, 0.12)]
    fin = make_prism_obj(
        "fin", fin_poly, -0.06, 0.08, top_scale=0.88,
        loc=(0.24, -0.34, 0.34), rot_deg=(-28, 22, -24),
    )
    apply_boolean(base, fin, "UNION", "npscr2_fin")

    # Torn brace rib on the opposite side
    brace = make_box_obj("brace", (0.92, 0.16, 0.14), loc=(-0.04, 0.38, 0.24), rot_deg=(-14, 24, -18))
    apply_boolean(base, brace, "UNION", "npscr2_brace")

    # Recessed panel cut into the main tilted bulkhead face
    recess = make_box_obj("recess", (0.42, 0.52, 0.08), loc=(0.22, -0.06, 0.48), rot_deg=(12, -52, 10))
    apply_boolean(base, recess, "DIFFERENCE", "npscr2_recess")

    return base


def build_npscr3() -> bpy.types.Object:
    """Large scrap: crashed hull deck + folded superstructure + dual ribs + cowling."""
    # Broad jagged hull deck (matching stock ~2.6 x 3.1 m footprint)
    deck_poly = [
        (-0.74, -0.96),
        (0.42, -1.02),
        (1.48, -0.58),
        (1.76, 0.46),
        (1.38, 1.56),
        (0.56, 2.08),
        (-0.36, 1.72),
        (-0.78, 0.62),
    ]
    base = make_prism_obj("npscr3", deck_poly, 0.0, 0.20, top_scale=0.94)

    # Folded heavy superstructure bulkhead rising to ~1.0 m
    super_poly = [
        (-0.88, -0.82),
        (0.84, -0.74),
        (1.02, 0.22),
        (0.46, 0.94),
        (-0.62, 0.80),
        (-0.96, 0.04),
    ]
    super_wall = make_prism_obj(
        "super_wall", super_poly, -0.14, 0.16, top_scale=0.90,
        loc=(0.48, 0.52, 0.32), rot_deg=(18, -26, 14),
    )
    apply_boolean(base, super_wall, "UNION", "npscr3_super")

    # Tilted sheared turret/engine cowling block fused into the front-right
    cowl_poly = [
        (-0.56, -0.46), (0.48, -0.52), (0.64, 0.08),
        (0.32, 0.56), (-0.42, 0.48), (-0.62, -0.04),
    ]
    cowl = make_prism_obj(
        "cowl", cowl_poly, -0.10, 0.34, top_scale=0.78,
        loc=(0.82, -0.18, 0.24), rot_deg=(-14, 18, -26),
    )
    apply_boolean(base, cowl, "UNION", "npscr3_cowl")

    # Twin broken structural girders jutting out from the wreck
    rib1 = make_box_obj("rib1", (1.95, 0.24, 0.20), loc=(0.36, 0.96, 0.42), rot_deg=(16, -24, 34))
    apply_boolean(base, rib1, "UNION", "npscr3_rib1")

    rib2 = make_box_obj("rib2", (1.65, 0.22, 0.18), loc=(0.14, -0.26, 0.32), rot_deg=(-12, 20, -42))
    apply_boolean(base, rib2, "UNION", "npscr3_rib2")

    # Rear torn armor wing jutting toward +Y
    tail_poly = [(-0.48, -0.44), (0.52, -0.38), (0.56, 0.30), (0.04, 0.56), (-0.54, 0.26)]
    tail = make_prism_obj(
        "tail", tail_poly, -0.08, 0.10, top_scale=0.88,
        loc=(0.32, 1.38, 0.34), rot_deg=(36, 12, -18),
    )
    apply_boolean(base, tail, "UNION", "npscr3_tail")

    # Two recessed panel cuts into the superstructure & cowling
    cut1 = make_box_obj("cut1", (0.62, 0.56, 0.10), loc=(0.54, 0.48, 0.45), rot_deg=(18, -26, 14))
    apply_boolean(base, cut1, "DIFFERENCE", "npscr3_recess1")

    cut2 = make_box_obj("cut2", (0.46, 0.38, 0.10), loc=(0.82, -0.18, 0.54), rot_deg=(-14, 18, -26))
    apply_boolean(base, cut2, "DIFFERENCE", "npscr3_recess2")

    return base


BUILDERS = {
    "npscr1": build_npscr1,
    "npscr2": build_npscr2,
    "npscr3": build_npscr3,
    "sscr_1": build_sscr_1,
}


# ------------------------------------------------------------------ Face-local UV & Ogre export
def blender_to_ogre(v: np.ndarray) -> np.ndarray:
    """Right-handed Z-up (Blender) -> Y-up (Ogre): (x, y, z) -> (x, z, -y)."""
    return np.array([v[0], v[2], -v[1]], dtype=np.float64)


def build_ogre_mesh_bytes(
    obj: bpy.types.Object,
    material_name: str,
    skeleton_name: str,
    seed: int,
) -> tuple[bytes, dict]:
    """Convert cleaned Blender mesh to Ogre .mesh with planar-facet face-local UVs & tangents."""
    mesh_data = obj.data
    verts_ogre = np.array([blender_to_ogre(np.array(v.co)) for v in mesh_data.vertices], dtype=np.float64)
    # Ground min_y to exactly 0.0 so scrap sits flush on terrain
    verts_ogre[:, 1] -= verts_ogre[:, 1].min()

    tris = []
    normals = []
    for poly in mesh_data.polygons:
        assert len(poly.vertices) == 3, "Mesh must be triangulated before export"
        i0, i1, i2 = poly.vertices
        p0, p1, p2 = verts_ogre[i0], verts_ogre[i1], verts_ogre[i2]
        n = np.cross(p1 - p0, p2 - p0)
        ln = np.linalg.norm(n)
        if ln < 1e-9:
            continue
        tris.append((i0, i1, i2))
        normals.append(n / ln)

    # Group connected coplanar triangles into planar facets so flat armor plates
    # get ONE seamless face-local UV frame with zero diagonal UV seams.
    edge_to_tris: dict[tuple[int, int], list[int]] = {}
    for ti, (i0, i1, i2) in enumerate(tris):
        for a, b in ((i0, i1), (i1, i2), (i2, i0)):
            key = (min(a, b), max(a, b))
            edge_to_tris.setdefault(key, []).append(ti)

    visited = [False] * len(tris)
    facets: list[list[int]] = []
    for start in range(len(tris)):
        if visited[start]:
            continue
        facet = []
        q = deque([start])
        visited[start] = True
        n0 = normals[start]
        while q:
            cur = q.popleft()
            facet.append(cur)
            i0, i1, i2 = tris[cur]
            for a, b in ((i0, i1), (i1, i2), (i2, i0)):
                for nb in edge_to_tris[(min(a, b), max(a, b))]:
                    if not visited[nb] and float(np.dot(normals[nb], n0)) > 0.996:
                        visited[nb] = True
                        q.append(nb)
        facets.append(facet)

    rng = np.random.default_rng(seed)
    rows = []
    indices = []

    for facet in facets:
        # Average outward normal of this planar facet
        fn = np.mean([normals[ti] for ti in facet], axis=0)
        fn /= np.linalg.norm(fn)

        # Find longest boundary edge (or longest edge) of the facet for +u axis
        edge_counts: dict[tuple[int, int], int] = {}
        for ti in facet:
            i0, i1, i2 = tris[ti]
            for a, b in ((i0, i1), (i1, i2), (i2, i0)):
                k = (min(a, b), max(a, b))
                edge_counts[k] = edge_counts.get(k, 0) + 1
        cand_edges = [e for e, c in edge_counts.items() if c == 1] or list(edge_counts.keys())
        best_u = None
        best_len = -1.0
        for a, b in cand_edges:
            d = verts_ogre[b] - verts_ogre[a]
            d = d - np.dot(d, fn) * fn
            ld = float(np.linalg.norm(d))
            if ld > best_len:
                best_len = ld
                best_u = d / ld
        u_axis = best_u
        v_axis = np.cross(fn, u_axis)
        v_axis /= np.linalg.norm(v_axis)

        origin = verts_ogre[tris[facet[0]][0]]
        ou = float(rng.uniform(0.0, 1.0))
        ov = float(rng.uniform(0.0, 1.0))

        for ti in facet:
            i0, i1, i2 = tris[ti]
            tn = normals[ti]
            # Project u_axis onto exact triangle plane for tangent
            tan = u_axis - np.dot(u_axis, tn) * tn
            lt = float(np.linalg.norm(tan))
            tan = (tan / lt) if lt > 1e-8 else u_axis
            for vi in (i0, i1, i2):
                p = verts_ogre[vi]
                rel = p - origin
                u = float(np.dot(rel, u_axis)) / TILE_M + ou
                v = float(np.dot(rel, v_axis)) / TILE_M + ov
                indices.append(len(rows))
                rows.append((
                    float(p[0]), float(p[1]), float(p[2]),
                    float(tn[0]), float(tn[1]), float(tn[2]),
                    u, v,
                    float(tan[0]), float(tan[1]), float(tan[2]),
                ))

    data = np.array(rows, dtype="<f4").reshape(-1, 11)
    pts = data[:, :3]
    lo = pts.min(axis=0).tolist()
    hi = pts.max(axis=0).tolist()
    radius = float(np.linalg.norm(pts, axis=1).max())

    ogre_mesh = om.Mesh()
    ogre_mesh.skeleton_name = skeleton_name
    ogre_mesh.skeletally_animated = True

    sub = ogre_mesh.create_submesh()
    sub.material_name = material_name
    sub.index_count = len(indices)
    sub.indices_32_bit = len(data) >= 65536
    sub.set_index_buffer(np.array(indices, dtype="<u4" if sub.indices_32_bit else "<u2").tobytes())

    vd = sub.create_vertex_data(len(data))
    layout = (
        (om.VET.FLOAT3, om.VES.POSITION, 0),
        (om.VET.FLOAT3, om.VES.NORMAL, 12),
        (om.VET.FLOAT2, om.VES.TEXTURE_COORDINATES, 24),
        (om.VET.FLOAT3, om.VES.TANGENT, 32),
    )
    for kind, semantic, offset in layout:
        vd.vertex_declaration.create_vertex_element(0, kind, semantic, offset, 0)
    vd.create_vertex_buffer(data.tobytes(), 0, 11 * 4)

    for vi in range(len(data)):
        sub.create_bone_assignment(vi, 0, 1.0)

    ogre_mesh.aabb = om.AxisAlignedBoundingBox(*lo, *hi)
    ogre_mesh.bound_radius = radius

    out = io.BytesIO()
    oms.MeshSerializer(out).write(ogre_mesh)
    raw = out.getvalue()

    stats = {
        "verts": len(data),
        "tris": len(indices) // 3,
        "facets": len(facets),
        "lo": tuple(round(x, 3) for x in lo),
        "hi": tuple(round(x, 3) for x in hi),
        "size_m": tuple(round(hi[i] - lo[i], 3) for i in range(3)),
        "bytes": len(raw),
    }
    return raw, stats


def verify_written_mesh(path: Path, expected_mat: str, expected_skel: str) -> None:
    """Reload the shipped .mesh binary with BZ98RBlenderToolKit and assert integrity."""
    with open(path, "rb") as f:
        m = oms.MeshSerializer(f).read()
    assert m.skeleton_name == expected_skel, f"{path.name}: skeleton {m.skeleton_name!r} != {expected_skel!r}"
    assert len(m.submesh_list) == 1, f"{path.name}: expected 1 submesh, got {len(m.submesh_list)}"
    sm = m.submesh_list[0]
    assert sm.material_name == expected_mat, f"{path.name}: mat {sm.material_name!r} != {expected_mat!r}"
    vd = sm.vertex_data
    assert vd is not None and vd.vertex_count > 24, f"{path.name}: too few verts ({vd.vertex_count if vd else 0})"
    assert len(sm.index_array) % 3 == 0 and len(sm.index_array) > 0
    assert len(sm.bone_assignment_map) == vd.vertex_count, f"{path.name}: missing bone assignments"
    assert abs(m.aabb.min_y) < 1e-4, f"{path.name}: min_y={m.aabb.min_y} not grounded"


# ------------------------------------------------------------------ Render shipped .mesh binaries
def load_ogre_mesh_into_blender(path: Path, name: str) -> bpy.types.Object:
    """Import a shipped .mesh binary via BZ98RBlenderToolKit for honest visual checks."""
    with open(path, "rb") as f:
        m = oms.MeshSerializer(f).read()
    sm = m.submesh_list[0]
    vd = sm.vertex_data
    buf = dict(vd.vertex_buffers())[0]
    raw = buf.buffer
    stride = buf.vertex_size

    verts = []
    uvs = []
    for i in range(vd.vertex_count):
        x, y, z = struct.unpack_from("<3f", raw, i * stride)
        u, v = struct.unpack_from("<2f", raw, i * stride + 24)
        # Ogre Y-up -> Blender Z-up: (x, y, z) -> (x, -z, y)
        verts.append((x, -z, y))
        uvs.append((u, 1.0 - v))

    idx = sm.index_array
    faces = [(int(idx[i]), int(idx[i + 1]), int(idx[i + 2])) for i in range(0, len(idx), 3)]

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    uv_layer = mesh.uv_layers.new(name="UVMap")
    for poly in mesh.polygons:
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            uv_layer.data[li].uv = uvs[vi]
    mesh.update()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def make_scrap_preview_material() -> bpy.types.Material:
    mat = bpy.data.materials.new("cr_scrap_preview")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    def add_tex(fname: str, colorspace: str):
        node = nt.nodes.new("ShaderNodeTexImage")
        img = bpy.data.images.load(str(TEX_DIR / fname))
        img.colorspace_settings.name = colorspace
        node.image = img
        return node

    t_d = add_tex("cr_scrap_metal_d.dds", "sRGB")
    t_n = add_tex("cr_scrap_metal_n.dds", "Non-Color")
    t_s = add_tex("cr_scrap_metal_s.dds", "Non-Color")
    t_e = add_tex("cr_scrap_metal_e.dds", "sRGB")

    nt.links.new(t_d.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_s.outputs["Color"], bsdf.inputs["Specular IOR Level"])
    bsdf.inputs["Roughness"].default_value = 0.55
    bsdf.inputs["Metallic"].default_value = 0.35

    nmap = nt.nodes.new("ShaderNodeNormalMap")
    nmap.inputs["Strength"].default_value = 1.0
    nt.links.new(t_n.outputs["Color"], nmap.inputs["Color"])
    nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    nt.links.new(t_e.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 1.2
    return mat


def render_shipped_meshes(out_dir: Path) -> None:
    """Render all four shipped .mesh binaries side by side from two angles."""
    out_dir.mkdir(parents=True, exist_ok=True)
    clear_scene()

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 720
    scene.view_settings.view_transform = "AgX"

    # Neutral moon-dust ground plane
    bpy.ops.mesh.primitive_plane_add(size=24.0, location=(0.0, 0.0, -0.002))
    ground = bpy.context.active_object
    gmat = bpy.data.materials.new("Ground")
    gmat.use_nodes = True
    gmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.18, 0.17, 0.16, 1.0)
    gmat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.92
    ground.data.materials.append(gmat)

    mat = make_scrap_preview_material()

    # Arrange the 4 shipped binaries in a clear row
    placements = [
        ("npscr1", (-3.2, 0.0, 0.0)),
        ("sscr_1", (-1.4, 0.0, 0.0)),
        ("npscr2", (0.7, 0.0, 0.0)),
        ("npscr3", (3.5, 0.0, 0.0)),
    ]
    for name, loc in placements:
        obj = load_ogre_mesh_into_blender(MODEL_DIR / f"{name}.mesh", name)
        obj.location = loc
        obj.data.materials.append(mat)

    # World ambient + key sun + cool rim light
    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.09, 0.10, 0.12, 1.0)
    bg.inputs["Strength"].default_value = 0.8

    sun_data = bpy.data.lights.new("Sun", type="SUN")
    sun_data.energy = 3.2
    sun = bpy.data.objects.new("Sun", sun_data)
    sun.rotation_euler = (math.radians(48), math.radians(15), math.radians(-35))
    bpy.context.collection.objects.link(sun)

    rim_data = bpy.data.lights.new("Rim", type="AREA")
    rim_data.energy = 120.0
    rim_data.size = 6.0
    rim = bpy.data.objects.new("Rim", rim_data)
    rim.location = (-2.0, 5.5, 4.0)
    rim.rotation_euler = (math.radians(125), 0.0, 0.0)
    bpy.context.collection.objects.link(rim)

    cam_data = bpy.data.cameras.new("Cam")
    cam_data.lens = 42.0
    cam = bpy.data.objects.new("Cam", cam_data)
    bpy.context.collection.objects.link(cam)
    scene.camera = cam

    def aim_and_render(cam_pos, target, fname):
        cam.location = Vector(cam_pos)
        direction = Vector(target) - cam.location
        cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = str(out_dir / fname)
        bpy.ops.render.render(write_still=True)

    # Overview of all 4 shipped scrap meshes
    aim_and_render((0.2, -7.2, 4.2), (0.3, 0.1, 0.35), "scrap_lineup_front.png")
    # Closer low-angle hero shot of npscr1, sscr_1, npscr2
    aim_and_render((-1.2, -3.6, 1.6), (-0.8, 0.0, 0.25), "scrap_closeup_small_med.png")
    # Closer shot of npscr3 from opposite quarter
    aim_and_render((5.8, 2.8, 2.2), (3.5, 0.2, 0.35), "scrap_closeup_large.png")


def main() -> None:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser()
    parser.add_argument("--render", type=Path, default=None, help="Render shipped .mesh previews to this dir")
    args = parser.parse_args(argv)

    for idx, (name, mat_name, skel_name) in enumerate(SCRAP_SPECS):
        clear_scene()
        obj = BUILDERS[name]()
        full_cleanup(obj, name)
        raw, stats = build_ogre_mesh_bytes(obj, mat_name, skel_name, seed=1998 + idx * 37)
        out_path = MODEL_DIR / f"{name}.mesh"
        out_path.write_bytes(raw)
        verify_written_mesh(out_path, mat_name, skel_name)
        print(
            f"WROTE {name}.mesh: {stats['verts']} verts, {stats['tris']} tris, "
            f"{stats['facets']} facets, size={stats['size_m']} m, {stats['bytes']} B"
        )

    if args.render is not None:
        render_shipped_meshes(args.render)
        print(f"RENDERED previews to {args.render}")


if __name__ == "__main__":
    main()
