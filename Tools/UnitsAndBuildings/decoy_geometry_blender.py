"""Blender (headless) half of Build-MissileDecoy.py: model the apdecoy canister.

Run: blender -b --factory-startup --python decoy_geometry_blender.py -- <out.npz>

A squat countermeasure canister (~1.2 m): body cylinder, base collar,
shoulder, emitter cap and dome, three splayed legs with foot pads.
Every attached part is unioned into the hull with its root buried; the two
panel bands are recesses cut into the body facets. EXACT booleans are applied
one at a time and each must change the mesh and leave it manifold.

Writes triangle corners (Ogre Y-up), corner normals, part ids and face-local
UV seeds to the npz; Build-MissileDecoy.py lays out the atlas and writes the
.mesh with the toolkit serializer.
"""
import math
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

# Part ids (material slot index). Cutters carry their id onto the faces they make.
BODY, BAND, COLLAR, LEG, EMITTER, CAP = range(6)
PART_NAMES = ["body", "band", "collar", "leg", "emitter", "cap"]
SIDES = 24


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = []
    for name in PART_NAMES:
        m = bpy.data.materials.new(name)
        mats.append(m)
    return mats


def to_object(bm, name, part, mats):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    for m in mats:
        me.materials.append(m)
    for p in me.polygons:
        p.material_index = part
    return ob


def frustum(name, r0, r1, z0, z1, part, mats, sides=SIDES):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=sides,
                          radius1=r0, radius2=r1, depth=z1 - z0,
                          matrix=Matrix.Translation((0, 0, (z0 + z1) / 2)))
    return to_object(bm, name, part, mats)


def dome(name, r, zc, part, mats):
    """Closed hemisphere-ish dome: rings above zc plus a flat base disc."""
    bm = bmesh.new()
    rings = 5
    verts = []
    for i in range(rings):
        a = (math.pi / 2) * i / rings
        ring = [bm.verts.new((r * math.cos(a) * math.cos(2 * math.pi * k / SIDES),
                              r * math.cos(a) * math.sin(2 * math.pi * k / SIDES),
                              zc + r * 0.75 * math.sin(a))) for k in range(SIDES)]
        verts.append(ring)
    top = bm.verts.new((0, 0, zc + r * 0.75))
    for i in range(rings - 1):
        for k in range(SIDES):
            a, b = verts[i][k], verts[i][(k + 1) % SIDES]
            c, d = verts[i + 1][(k + 1) % SIDES], verts[i + 1][k]
            bm.faces.new((a, b, c, d))
    for k in range(SIDES):
        bm.faces.new((verts[-1][k], verts[-1][(k + 1) % SIDES], top))
    bm.faces.new(list(reversed(verts[0])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return to_object(bm, name, part, mats)


def strut(name, p0, p1, w, part, mats):
    """Square-section bar from p0 to p1 (closed box, oriented along the bar)."""
    p0, p1 = Vector(p0), Vector(p1)
    axis = (p1 - p0)
    length = axis.length
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=(w, w, length), verts=bm.verts)
    rot = axis.to_track_quat("Z", "Y").to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=Matrix.Translation((p0 + p1) / 2) @ rot, verts=bm.verts)
    return to_object(bm, name, part, mats)


def box(name, c, size, part, mats, rz=0.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=size, verts=bm.verts)
    bmesh.ops.transform(bm, matrix=Matrix.Translation(c) @ Matrix.Rotation(rz, 4, "Z"), verts=bm.verts)
    return to_object(bm, name, part, mats)


def ring_cutter(name, r_in, r_out, z0, z1, part, mats):
    """Annulus solid: outer cylinder minus inner cylinder (built directly as one closed tube)."""
    bm = bmesh.new()
    outer_b, outer_t, inner_b, inner_t = [], [], [], []
    for k in range(SIDES):
        a = 2 * math.pi * (k + 0.5) / SIDES  # half-step phase: no edges coincide with the hull's
        c, s = math.cos(a), math.sin(a)
        outer_b.append(bm.verts.new((r_out * c, r_out * s, z0)))
        outer_t.append(bm.verts.new((r_out * c, r_out * s, z1)))
        inner_b.append(bm.verts.new((r_in * c, r_in * s, z0)))
        inner_t.append(bm.verts.new((r_in * c, r_in * s, z1)))
    for k in range(SIDES):
        n = (k + 1) % SIDES
        bm.faces.new((outer_b[k], outer_b[n], outer_t[n], outer_t[k]))
        bm.faces.new((inner_b[n], inner_b[k], inner_t[k], inner_t[n]))
        bm.faces.new((outer_t[k], outer_t[n], inner_t[n], inner_t[k]))
        bm.faces.new((inner_b[k], inner_b[n], outer_b[n], outer_b[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return to_object(bm, name, part, mats)


def is_manifold(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    ok = all(e.is_manifold for e in bm.edges) and len(bm.edges) > 0
    bm.free()
    return ok


def tri_nonplanar(ob, tol=1e-4):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bad = []
    for f in bm.faces:
        if len(f.verts) > 3:
            n = f.normal
            o = f.verts[0].co
            if any(abs((v.co - o).dot(n)) > tol for v in f.verts):
                bad.append(f)
    if bad:
        bmesh.ops.triangulate(bm, faces=bad)
    bm.to_mesh(ob.data)
    bm.free()


def signature(ob):
    me = ob.data
    co = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", co)
    return (len(me.vertices), len(me.polygons), round(float(np.abs(co).sum()), 5))


def boolean(target, cutter, op, label):
    tri_nonplanar(target)
    tri_nonplanar(cutter)
    before = signature(target)
    mod = target.modifiers.new(label, "BOOLEAN")
    mod.operation = op
    mod.solver = "EXACT"
    mod.object = cutter
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(cutter, do_unlink=True)
    after = signature(target)
    assert after != before, f"boolean {label} changed nothing"
    assert is_manifold(target), f"boolean {label} left a non-manifold mesh"
    print(f"bool {label:<14} {op:<10} verts {before[0]}->{after[0]} faces {before[1]}->{after[1]}")


def build():
    mats = reset()
    hull = frustum("hull", 0.22, 0.22, 0.26, 0.94, BODY, mats)
    # Base collar overlaps the body bottom (root buried inside the body).
    boolean(hull, frustum("collar", 0.265, 0.235, 0.16, 0.34, COLLAR, mats), "UNION", "collar")
    # Shoulder taper into the emitter seat.
    boolean(hull, frustum("shoulder", 0.225, 0.165, 0.90, 1.01, CAP, mats), "UNION", "shoulder")
    # Emitter: short drum plus a domed lens; drum root sits inside the shoulder.
    boolean(hull, frustum("emitdrum", 0.15, 0.15, 0.97, 1.07, EMITTER, mats), "UNION", "emitdrum")
    boolean(hull, dome("emitdome", 0.145, 1.065, EMITTER, mats), "UNION", "emitdome")
    # Three splayed legs: strut root buried in the collar, foot on the ground.
    for i in range(3):
        a = 2 * math.pi * i / 3 + math.pi / 6
        d = Vector((math.cos(a), math.sin(a), 0))
        root = d * 0.12 + Vector((0, 0, 0.36))
        foot = d * 0.48 + Vector((0, 0, 0.045))
        boolean(hull, strut(f"leg{i}", root, foot, 0.065, LEG, mats), "UNION", f"leg{i}")
        pad_c = d * 0.49 + Vector((0, 0, 0.025))
        boolean(hull, box(f"pad{i}", pad_c, (0.16, 0.11, 0.05), LEG, mats, rz=a), "UNION", f"pad{i}")
    # Two recessed panel bands cut into the body facets (15 mm deep).
    for i, z in enumerate((0.50, 0.74)):
        boolean(hull, ring_cutter(f"band{i}", 0.205, 0.30, z, z + 0.045, BAND, mats), "DIFFERENCE", f"band{i}")
    # Recessed vent slots on the shoulder-side body, between the legs.
    for i in range(3):
        a = 2 * math.pi * i / 3 - math.pi / 6
        c = Vector((math.cos(a), math.sin(a), 0)) * 0.225 + Vector((0, 0, 0.84))
        boolean(hull, box(f"vent{i}", c, (0.03, 0.11, 0.05), BAND, mats, rz=a), "DIFFERENCE", f"vent{i}")
    return hull


def export(ob, path):
    me = ob.data
    me.set_sharp_from_angle(angle=math.radians(35))
    me.calc_loop_triangles()
    tris = me.loop_triangles
    n = len(tris)
    corner_normals = me.corner_normals
    pos = np.zeros((n, 3, 3), np.float32)
    nor = np.zeros((n, 3, 3), np.float32)
    fnor = np.zeros((n, 3), np.float32)
    part = np.zeros(n, np.int32)
    poly = np.zeros(n, np.int32)
    for i, t in enumerate(tris):
        part[i] = me.polygons[t.polygon_index].material_index
        poly[i] = t.polygon_index
        fnor[i] = me.polygons[t.polygon_index].normal
        for j, (vi, li) in enumerate(zip(t.vertices, t.loops)):
            pos[i, j] = me.vertices[vi].co
            nor[i, j] = corner_normals[li].vector

    # Blender Z-up -> Ogre Y-up (x, z, -y).
    def conv(a):
        return np.stack([a[..., 0], a[..., 2], -a[..., 1]], -1)

    np.savez(path, pos=conv(pos), nor=conv(nor), fnor=conv(fnor), part=part, poly=poly,
             parts=np.array(PART_NAMES))
    print(f"exported {n} triangles, {len(me.vertices)} verts, manifold={is_manifold(ob)}")


if __name__ == "__main__":
    out = sys.argv[sys.argv.index("--") + 1]
    hull = build()
    export(hull, out)
