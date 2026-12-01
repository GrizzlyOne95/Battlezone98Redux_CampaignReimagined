"""Untextured blockout of the CRA mobile repair/rearm unit (cvmru) with preview renders (v3, detailed).

    blender -b --python Tools/UnitsAndBuildings/Build-CraMruBlockout.py -- [out_dir]

Blender units are metres. The toolkit importer puts a vehicle's FRONT on -Y (avmru POV and
weapon hardpoints at -Y, rear emitters/smoke at +Y), so this blockout faces -Y too. Size class
and the stowed/deployed split follow avmru (3.13 x 5.97 x 2.28 m; avmru1 = rwi/lwi rear service
wings). Design language follows cvtnk/cvapc/cvmine/cvhaul/cvscav: tapered nose, slab hover pads
slung on struts, small high cab, louvre vents, bulky rear. Hull details are exact-boolean unions;
the arms, feet and mast are separate pivoted parts keyed over 21 frames (0 stowed -> 20 deployed) and
BVH-checked for clipping at every frame (the script exits 1 on any overlap).

Outputs (default <build root>/blockout): cvmru_{front34,rear34,side,deploy_strip,deployed,dispenser,lineup}.png
at 1600 px wide (rendered at 3200 and downsampled) plus cvmru_blockout.blend.

Build chain (build root = $CVMRU_BUILD_DIR, else <repo>/.build/cvmru; each stage reads the previous one):
    B="C:/Program Files/Blender Foundation/Blender 5.2/blender.exe"
    1. "$B" -b --python Tools/UnitsAndBuildings/Build-CraMruBlockout.py -- [out_dir]   -> blockout/
    2. "$B" -b --python Tools/UnitsAndBuildings/Export-CraMruVdf.py -- [blend] [stage_dir] [--install]   -> vdf_export/
    3. "$B" -b --python Tools/UnitsAndBuildings/Build-CraMruModel.py -- [--stage DIR] [--out DIR] [--install]   -> model/
    4. "$B" -b --python Tools/UnitsAndBuildings/Build-CraMruCockpit.py -- [out_dir] [hull.blend] [--install] [--no-render]   -> cockpit/
--install copies the result into the repo (Assets/, Materials/, References/); without it nothing outside the build root is written.
"""
import math
import os
import sys

import addon_utils
import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
BUILD = os.environ.get("CVMRU_BUILD_DIR") or os.path.join(ROOT, ".build", "cvmru")
OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv and sys.argv.index("--") + 1 < len(sys.argv) else os.path.join(BUILD, "blockout")

SLIVER_ASPECT = 20.0  # longest edge^2 / (2 * area) = longest edge / altitude on it
# Slivers (aspect > SLIVER_ASPECT) tolerated per object because the thin geometry is real, not a triangulation
# artifact. Recess depth is not the cause: every recess floor is >= 10 mm below its surface (audit_recess asserts >= 2 mm,
# and no step between crossing recesses is thinner than that). The needles are the 25 mm wide panel lines and slots:
# a 25 mm base in a face metres across triangulates into 25 mm x 1-2 m triangles, plus the nose chamfer strips
# (0.1 m wide x 1.6-1.9 m long) and the arm slot ends. Coplanar-only edge flips below cannot change that (flipping
# across a crease would move the surface into the arm pockets). The mast's sub-5 mm dish-on-shaft step is gone (dish
# base r 0.14 vs the shaft's 0.104), and the 1 mm weld merges the sub-mm vertex pairs the booleans leave.
# Counts measured after cleanup: cvmru 413 of 2978 triangles, arm 16/186, foot 10/72, mast 0/260 (was 424 / 16 / 10 / 20).
SLIVER_ALLOWANCE = {"cvmru": 413, "arm_r": 16, "arm_l": 16, "foot_r": 10, "foot_l": 10, "mast": 0}


def clear():
    bpy.ops.wm.read_homefile(use_empty=True)
    addon_utils.enable("bz98tools", default_set=True)


def to_object(bm, name):
    me = bpy.data.meshes.new(name)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def hull(points, name):
    bm = bmesh.new()
    for p in points:
        bm.verts.new(p)
    bmesh.ops.convex_hull(bm, input=list(bm.verts))
    # drop interior verts the hull left loose
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    return to_object(bm, name)


def mirror_pts(pts):
    return pts + [(-x, y, z) for x, y, z in pts if x != 0]


def box(center, size, name):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=size, verts=bm.verts)
    bmesh.ops.translate(bm, vec=center, verts=bm.verts)
    return to_object(bm, name)


def oriented(bm_fn, origin, direction, name):
    """Create a primitive along local +Z, then orient so +Z points along direction."""
    bm = bmesh.new()
    bm_fn(bm)
    q = Vector(direction).normalized().to_track_quat("Z", "Y")
    m = Matrix.Translation(origin) @ q.to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)
    return to_object(bm, name)


def cyl(origin, direction, r0, r1, length, name, segs=8, centered=False):
    def fn(bm):
        bmesh.ops.create_cone(bm, cap_ends=True, segments=segs, radius1=r0, radius2=r1, depth=length)
        if not centered:
            bmesh.ops.translate(bm, vec=(0, 0, length / 2), verts=bm.verts)
    return oriented(fn, origin, direction, name)


def beam(p0, p1, w, h, name):
    d = Vector(p1) - Vector(p0)

    def fn(bm):
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=(w, h, d.length), verts=bm.verts)
        bmesh.ops.translate(bm, vec=(0, 0, d.length / 2), verts=bm.verts)
    return oriented(fn, Vector(p0), d, name)


def manifold(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    ok = all(e.is_manifold for e in bm.edges) and len(bm.verts) > 0
    bm.free()
    return ok


def boolean(a, b, op):
    """Exact boolean a (op) b, applied; b is deleted. Asserts a changed and is manifold."""
    before = (len(a.data.vertices), len(a.data.polygons), round(sum(p.area for p in a.data.polygons), 4))
    bname = b.name
    mod = a.modifiers.new("bool", "BOOLEAN")
    mod.operation, mod.object, mod.solver = op, b, "EXACT"
    bpy.context.view_layer.objects.active = a
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(b)
    after = (len(a.data.vertices), len(a.data.polygons), round(sum(p.area for p in a.data.polygons), 4))
    assert after != before, f"{op} with {bname} changed nothing"
    assert manifold(a), f"{a.name} not manifold after {op}"


def union(a, b):
    boolean(a, b, "UNION")


def diff(a, b):
    boolean(a, b, "DIFFERENCE")


MIN_RECESS = 0.002  # every recess floor must sit at least 2 mm below the surface it is cut into
RECESS_LOG = []


def audit_recess(ob, p, n, u, v, w, h, d, out, name):
    """Ray-cast a 5 x 5 grid over the cutter footprint onto the surface before the cut. The depth under a sample is
    d - (hit - out). Where the cutter crosses an earlier, deeper recess it cuts nothing (negative depth) or lands on
    a floor of the same depth (|depth| < 0.1 mm, flush: no step). Any other depth must be at least MIN_RECESS, so
    no wall or step thinner than 2 mm is ever created. Logs the shallowest real depth; main() asserts it."""
    real = []
    for iu in range(5):
        for iv in range(5):
            q = Vector(p) + u * ((iu / 4 - 0.5) * (w - 0.002)) + v * ((iv / 4 - 0.5) * (h - 0.002))
            o = q + n * out
            hit = ob.ray_cast(o, -n, distance=out + d + 0.5)
            if not hit[0]:
                continue  # footprint sample off the solid (the cutter overhangs an edge): no wall there
            x = d - (hit[1] - o).length + out
            if x > 1e-4:
                real.append(x)
    thin = [x for x in real if x < MIN_RECESS]
    RECESS_LOG.append((ob.name, name, round((min(thin) if thin else min(real, default=0.0)) * 1000, 2)))


def recess(ob, p, n, w, h, d, up=(0, 0, 1), name="cut"):
    """Cut a w x h x d pocket into the planar facet through p with outward normal n.

    w runs along up x n (x for vertical/horizontal facets), h along n x w. The cutter pokes 5 cm
    outside the facet so the cut is a clean recess, never a box on top.
    """
    n = Vector(n).normalized()
    u = Vector(up).cross(n)
    if u.length < 1e-6:
        u = Vector((1, 0, 0))
    u.normalize()
    v = n.cross(u)
    out = 0.05
    audit_recess(ob, p, n, u, v, w, h, d, out, name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=(w, h, d + out), verts=bm.verts)
    bmesh.ops.translate(bm, vec=(0, 0, (out - d) / 2), verts=bm.verts)
    m = Matrix.Translation(p) @ Matrix((u, v, n)).transposed().to_4x4()
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)
    diff(ob, to_object(bm, name))


# --- fold rig constants (metres). Arm pivot = vertical knuckle axis inside the pad's storage bay. ---
PX, PY, PZ = 1.33, 0.30, 0.74   # arm pivot (x mirrored by side)
ARM_L, ARM_W, ARM_T = 1.6, 0.4, 0.2
HINGE_U, HINGE_DZ = 1.55, -0.16  # foot hinge, in the arm frame (u along the arm)
FOOT_W, BLADE_L, LIP_L = 0.36, 0.55, 0.20
BAY_X0, BAY_X1, BAY_Y0, BAY_Y1, BAY_Z0, BAY_Z1 = 1.08, 1.62, 0.05, 1.95, 0.40, 0.90
MAST_XY, MAST_Z0, MAST_RISE = (0.0, 0.45), 2.31, 0.6
FRAMES = 20
PART_NAMES = ("arm_r", "arm_l", "foot_r", "foot_l", "mast")


def arm(sx):
    """Service outrigger in its own frame (origin = knuckle pivot, +u = sx * x): slab + bored knuckle."""
    a = box((sx * ARM_L / 2, 0, 0), (ARM_L, ARM_W, ARM_T), "arm")
    for u in (0.6, 0.85, 1.1):
        recess(a, (sx * u, 0, ARM_T / 2), (0, 0, 1), 0.025, 0.26, 0.02, up=(0, 1, 0))
    union(a, cyl((0, 0, -0.28), (0, 0, 1), 0.17, 0.17, 0.40, "knuckle", segs=12))
    diff(a, cyl((0, 0, -0.35), (0, 0, 1), 0.06, 0.06, 0.6, "bore", segs=12))  # hull pin r=0.05 sits in it
    return a


def foot(sx):
    """Foot in its own frame (origin = hinge, hangs down at rest): blade + outward lip with tread slits."""
    f = box((0, 0, -BLADE_L / 2), (0.1, FOOT_W, BLADE_L), "foot")
    lip = box((sx * (LIP_L / 2 - 0.05), 0, -BLADE_L + 0.04), (LIP_L, FOOT_W, 0.08), "lip")
    for u in (0.04, 0.08, 0.12):
        recess(lip, (sx * u, 0, -BLADE_L), (0, 0, -1), 0.03, 0.28, 0.02, up=(0, 1, 0))
    union(f, lip)
    return f


def mast():
    """Sensor mast in its own frame (origin = well mouth + 1 cm): shaft drops into the well, head on top."""
    m = cyl((0, 0, -0.7), (0, 0, 1), 0.17, 0.10, 0.95, "mast", segs=12)
    union(m, cyl((0, 0, 0.0), (0, 0, 1), 0.27, 0.20, 0.08, "mastcollar", segs=12))
    d = Vector((0, -0.35, 1)).normalized()
    o = Vector((0, 0, 0.2))
    union(m, cyl(o, d, 0.14, 0.32, 0.14, "dish", segs=12))  # base r 0.14 clears the shaft (r 0.104 there) by 36 mm, not 4
    cap = o + d * 0.14
    diff(m, cyl(cap - d * 0.05, d, 0.24, 0.24, 0.12, "dishcut", segs=12))
    union(m, cyl(cap - d * 0.08, d, 0.035, 0.025, 0.22, "emitter", segs=6))
    return m


def body_details(mesh, HX):
    """Recesses cut into the planar facets of the stowed hull."""
    # nose front face (y=-3): headlamp sockets
    for sx in (1, -1):
        recess(mesh, (sx * 0.15, -3.0, 1.1), (0, -1, 0), 0.14, 0.09, 0.03, name="headlamp")
    # nose upper slope: lamp pods and a panel line
    nn = (0, -0.35, 0.6)
    for sx in (1, -1):
        recess(mesh, (sx * 0.25, -2.7, 1.375), nn, 0.16, 0.1, 0.03, name="noselamp")
    recess(mesh, (0, -2.7, 1.375), nn, 0.02, 0.4, 0.02, name="noseseam")
    # cab: front visor band + slit, rear window, side windows
    nf = (0, -0.8, 0.3)
    recess(mesh, (0, -0.2 + 0.3 * 0.45, 1.5 + 0.8 * 0.45), nf, 0.85, 0.22, 0.03, name="visor")
    recess(mesh, (0, -0.2 + 0.3 * 0.8, 1.5 + 0.8 * 0.8), nf, 0.5, 0.06, 0.03, name="visorslit")
    recess(mesh, (0, 1.2 - 0.4 * 0.55, 1.5 + 0.8 * 0.55), (0, 0.8, 0.4), 0.6, 0.12, 0.03, name="rearwin")
    for sx in (1, -1):
        for yc in (0.27, 0.72):
            recess(mesh, (sx * 0.55, yc, 1.9), (sx * 0.8, 0, 0.3), 0.35, 0.2, 0.03, name="sidewin")
    # deck top (z=1.55): panel lines
    recess(mesh, (0, -1.05, 1.55), (0, 0, 1), 1.9, 0.025, 0.02, up=(0, 1, 0), name="deckline")
    for sx in (1, -1):
        recess(mesh, (sx * 0.3, -0.675, 1.55), (0, 0, 1), 0.025, 0.75, 0.02, up=(0, 1, 0), name="deckline")
        # deck flank (x=+-1.05): seams
        recess(mesh, (sx * 1.05, -0.15, 1.25), (sx, 0, 0), 1.9, 0.025, 0.02, name="flankline")
        for yc in (-0.5, 0.4):
            recess(mesh, (sx * 1.05, yc, 1.25), (sx, 0, 0), 0.025, 0.5, 0.02, name="flankseam")
    # rear block top (z=2.1): panel lines
    recess(mesh, (0, 2.3, 2.1), (0, 0, 1), 0.025, 1.2, 0.02, up=(0, 1, 0), name="roofline")
    for y in (2.2, 2.8):
        recess(mesh, (0, y, 2.1), (0, 0, 1), 1.6, 0.025, 0.02, up=(0, 1, 0), name="roofline")
    # rear face (y=2.97): louvre banks, service hatch, seams
    for sx in (1, -1):
        for i in range(6):
            recess(mesh, (sx * 0.55, 2.97, 1.5 + 0.09 * i), (0, 1, 0), 0.6, 0.045, 0.04, name="rlouvre")
        recess(mesh, (sx * 0.62, 2.97, 1.22), (0, 1, 0), 0.025, 0.4, 0.02, name="rseam")
    recess(mesh, (0, 2.97, 1.25), (0, 1, 0), 0.44, 0.3, 0.03, name="hatch_svc")
    recess(mesh, (0, 2.97, 1.25), (0, 1, 0), 0.12, 0.04, 0.05, name="hatch_handle")
    recess(mesh, (0, 2.97, 1.0), (0, 1, 0), 1.9, 0.025, 0.02, name="rseam")
    # hover pads
    for sx in (1, -1):
        xo = sx * HX
        # top (z=0.95): panel lines
        recess(mesh, (sx * 1.31, 0.55, 0.95), (0, 0, 1), 0.025, 3.3, 0.02, up=(0, 1, 0), name="padline")
        for y in (-0.5, 0.5, 1.5):
            recess(mesh, (sx * 1.31, y, 0.95), (0, 0, 1), 0.42, 0.025, 0.02, up=(0, 1, 0), name="padline")
        # outer face (x=+-1.56): intake grille (front), exhaust grille (rear), marker lamps
        for i in range(4):
            recess(mesh, (xo, -0.75, 0.42 + 0.08 * i), (sx, 0, 0), 0.5, 0.04, 0.03, name="padgrille")
            recess(mesh, (xo, 2.15, 0.42 + 0.08 * i), (sx, 0, 0), 0.4, 0.04, 0.03, name="padgrille")
        recess(mesh, (xo, -1.55, 0.62), (sx, 0, 0), 0.12, 0.08, 0.03, name="marker")
        recess(mesh, (xo, 2.65, 0.64), (sx, 0, 0), 0.12, 0.08, 0.03, name="marker")
        # underside (z=0.31): thruster recesses
        for yc in (-0.4, 1.5):
            recess(mesh, (sx * 1.28, yc, 0.31), (0, 0, -1), 0.5, 0.7, 0.05, up=(0, 1, 0), name="thruster")
    # existing: rear block flank louvres and pad hatch slots
    for sx in (1, -1):
        for i in range(4):
            diff(mesh, box((sx * 1.05, 1.7 + 0.2 * i, 1.75), (0.2, 0.12, 0.35), "louvre"))
        diff(mesh, box((sx * HX, 0.5, 0.65), (0.2, 1.2, 0.3), "hatch"))


# Pod dispensers (repair/ammo pods, weapons grepa/gammo): one chute per side in the rear face (y=2.97),
# between the louvre banks above and the seam below, pods leave backward (+Y).
# Hardpoints: hp_cvmru_W1 / W2 sit at the chute mouths, local -Y (the toolkit's forward) along +Y.
# Their tag (chars 5-7 of the eventual GEO name) is deliberately not GC/GR/GM/GS/GG, and
# bz_hardpoint_class = 70 (CLASS_ID_WEAPON_HARDPOINT) means the hardpoint never receives weapon
# powerups, so a thumper pickup cannot replace the pod droppers.
DISP_X, DISP_Y, DISP_Z = 0.88, 2.97, 1.2
HARDPOINTS = (("hp_cvmru_W1", 1), ("hp_cvmru_W2", -1))


def dispenser_cuts(mesh):
    for sx in (1, -1):
        recess(mesh, (sx * DISP_X, DISP_Y, DISP_Z), (0, 1, 0), 0.22, 0.2, 0.12, name="chute")


def dispenser_adds(sx):
    """Launch lip under the chute mouth plus two cheek rails; all roots buried in the hull."""
    x = sx * DISP_X
    return [box((x, 3.02, 1.09), (0.3, 0.14, 0.04), "poddlip"),
            box((x - 0.115, 3.01, DISP_Z), (0.05, 0.12, 0.2), "poddrail"),
            box((x + 0.115, 3.01, DISP_Z), (0.05, 0.12, 0.2), "poddrail")]


def build_hull(name):
    HX = 1.56  # avmru half width
    # underbody spine (narrow, so the pads read as separate volumes) with a tapered nose
    mesh = hull(mirror_pts([(0.7, 2.9, 0.5), (0.7, -1.5, 0.5), (0.25, -3.0, 0.75),
                            (0.7, 2.9, 0.95), (0.7, -1.5, 0.95), (0.25, -3.0, 0.95)]), name)
    parts = [
        # deck: wedge nose, flat top
        hull(mirror_pts([(1.05, 2.97, 0.95), (1.05, -1.2, 0.95), (1.05, -1.2, 1.55), (1.05, 2.97, 1.55),
                         (0.3, -3.0, 1.0), (0.3, -3.0, 1.2), (0.55, -2.4, 1.55)]), "deck"),
        # bulky rear block, chamfered (cvapc: higher at the rear)
        hull(mirror_pts([(1.05, 2.97, 1.4), (1.05, 0.9, 1.4), (1.05, 2.97, 1.95), (1.05, 1.3, 2.0),
                         (0.9, 2.97, 2.1), (0.9, 1.6, 2.1)]), "rear"),
        # small high faceted cab, set back of mid-hull (cvscav / cvmine dome position)
        hull(mirror_pts([(0.7, -0.2, 1.5), (0.7, 1.2, 1.5), (0.4, 0.1, 2.3), (0.4, 0.8, 2.3)]), "cab"),
        # whip aerial (avmru tops out at z 2.58)
        cyl((0.75, 2.6, 2.0), (0, 0, 1), 0.04, 0.03, 0.58, "aerial", segs=6),
    ]
    for sx in (1, -1):
        # hover pad slab, chamfered nose and tail, low and outboard (cvtnk sponson / cvhaul nacelle)
        x0, x1 = sx * 1.0, sx * HX
        parts.append(hull([(x0, -1.4, 0.31), (x1, -1.4, 0.31), (x0, 2.5, 0.31), (x1, 2.5, 0.31),
                           (x0, -2.1, 0.55), (x1, -1.9, 0.6), (x0, 2.9, 0.6), (x1, 2.8, 0.65),
                           (x0, -1.4, 0.95), (x1, -1.4, 0.95), (x0, 2.5, 0.95), (x1, 2.5, 0.95)], "pad%d" % sx))
        for yc in (-0.6, 1.8):
            parts.append(box((sx * 0.85, yc, 0.72), (0.6, 0.35, 0.22), "strut"))
    for p in parts:
        union(mesh, p)
    body_details(mesh, HX)
    dispenser_cuts(mesh)
    # storage bays in the pad outer faces (cut after the face detail), hinge pins, mast well
    for sx in (1, -1):
        diff(mesh, box((sx * (BAY_X0 + BAY_X1) / 2, (BAY_Y0 + BAY_Y1) / 2, (BAY_Z0 + BAY_Z1) / 2),
                       (BAY_X1 - BAY_X0, BAY_Y1 - BAY_Y0, BAY_Z1 - BAY_Z0), "bay"))
    diff(mesh, cyl((MAST_XY[0], MAST_XY[1], 1.55), (0, 0, 1), 0.21, 0.21, 0.9, "mastwell", segs=16))
    for sx in (1, -1):
        union(mesh, cyl((sx * PX, PY, BAY_Z0 - 0.02), (0, 0, 1), 0.05, 0.05, BAY_Z1 - BAY_Z0 + 0.04, "hingepin", segs=12))

    # attached detail, unioned after the cuts so no recess is scarred (all roots buried)
    adds = []
    for sx in (1, -1):
        for yc in (-0.6, 1.8):
            # chamfered strut collars: flare at the spine and at the pad
            adds.append(hull([(sx * 0.68, yc + dy, 0.72 + dz) for dy in (-0.26, 0.26) for dz in (-0.17, 0.17)]
                             + [(sx * 0.80, yc + dy, 0.72 + dz) for dy in (-0.2, 0.2) for dz in (-0.13, 0.13)],
                             "collar_spine"))
            adds.append(hull([(sx * 1.02, yc + dy, 0.72 + dz) for dy in (-0.26, 0.26) for dz in (-0.17, 0.17)]
                             + [(sx * 0.90, yc + dy, 0.72 + dz) for dy in (-0.2, 0.2) for dz in (-0.13, 0.13)],
                             "collar_pad"))
        # hand rail along the deck edge: 3 posts + rail
        for y in (-1.0, -0.1, 0.8):
            adds.append(box((sx * 0.98, y, 1.64), (0.04, 0.04, 0.24), "railpost"))
        adds.append(box((sx * 0.98, -0.1, 1.74), (0.04, 1.9, 0.04), "rail"))
        # tie-down lugs
        for y in (-1.1, 0.75):
            adds.append(box((sx * 0.85, y, 1.57), (0.08, 0.08, 0.08), "lug"))
    # tool box (left) with lid, crate rack (right) with a bar across the crates
    toolbox = box((-0.55, -1.6, 1.6), (0.5, 0.6, 0.18), "toolbox")
    recess(toolbox, (-0.55, -1.6, 1.69), (0, 0, 1), 0.46, 0.02, 0.02, up=(0, 1, 0), name="lidseam")
    recess(toolbox, (-0.55, -1.6, 1.69), (0, 0, 1), 0.12, 0.05, 0.03, up=(0, 1, 0), name="lidgrip")
    adds.append(toolbox)
    adds.append(box((0.5, -2.0, 1.575), (0.4, 0.5, 0.15), "greeble2"))
    adds.append(box((0.84, -0.6, 1.62), (0.2, 0.45, 0.2), "crate"))
    adds.append(box((0.84, 0.1, 1.62), (0.2, 0.45, 0.2), "crate"))
    adds.append(box((0.84, -0.25, 1.73), (0.04, 1.05, 0.06), "crate_bar"))
    # antenna base and cab sensor dome
    adds.append(cyl((0.75, 2.6, 2.07), (0, 0, 1), 0.1, 0.07, 0.1, "aerial_base", segs=8))
    adds.append(cyl((-0.45, 2.0, 2.04), (0, 0, 1), 0.09, 0.07, 0.12, "dome", segs=8))  # rear roof, clear of the mast head
    for sx in (1, -1):
        adds += dispenser_adds(sx)
    for p in adds:
        union(mesh, p)
    mesh.name = name
    return mesh


def material(name, rgb, rough=0.9):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = 0.0
    return m


def bounds(ob):
    """World bounds of ob and its child parts (current pose)."""
    pts = [o.matrix_world @ Vector(c) for o in [ob] + list(ob.children_recursive) for c in o.bound_box]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    return lo, hi


def at_frame(f):
    bpy.context.scene.frame_set(int(f), subframe=f - int(f))
    bpy.context.view_layer.update()


def key(ob, path, idx, frame, val):
    getattr(ob, path)[idx] = val
    ob.keyframe_insert(path, index=idx, frame=frame)


def rig(hull):
    """Parent the moving parts to the hull and key the 21-frame deploy (pack = same keys reversed)."""
    sc = bpy.context.scene
    sc.frame_start, sc.frame_end = 0, FRAMES
    try:
        bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"
    except Exception:
        pass
    parts = {}
    for sx, side in ((1, "r"), (-1, "l")):
        a = arm(sx)
        a.name = "arm_" + side
        a.parent = hull
        a.location = (sx * PX, PY, PZ)
        f = foot(sx)
        f.name = "foot_" + side
        f.parent = a
        f.location = (sx * HINGE_U, 0, HINGE_DZ)
        st = sx * math.radians(90)
        key(a, "rotation_euler", 2, 0, st)
        key(a, "rotation_euler", 2, 12, 0.0)
        key(a, "rotation_euler", 2, FRAMES, 0.0)
        key(f, "rotation_euler", 1, 0, st)
        key(f, "rotation_euler", 1, 8, st)
        key(f, "rotation_euler", 1, FRAMES, 0.0)
        parts["arm_" + side], parts["foot_" + side] = a, f
    m = mast()
    m.name = "mast"
    m.parent = hull
    m.location = (MAST_XY[0], MAST_XY[1], MAST_Z0)
    key(m, "location", 2, 0, MAST_Z0)
    key(m, "location", 2, 6, MAST_Z0)
    key(m, "location", 2, 18, MAST_Z0 + MAST_RISE)
    key(m, "location", 2, FRAMES, MAST_Z0 + MAST_RISE)
    parts["mast"] = m
    return parts


def world_bvh(ob):
    bm = bmesh.new()
    bm.from_object(ob, bpy.context.evaluated_depsgraph_get())
    bm.transform(ob.matrix_world)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    tree = BVHTree.FromBMesh(bm)
    pts = [v.co.copy() for v in bm.verts]
    bm.free()
    return tree, pts


def near(pts_a, tree_b, bb=None):
    """Smallest distance from points to a BVH surface (optionally only points inside bb +- margin)."""
    best = 1e9
    for p in pts_a:
        if bb and not all(bb[0][i] - 0.15 <= p[i] <= bb[1][i] + 0.15 for i in range(3)):
            continue
        r = tree_b.find_nearest(p)
        if r[0] is not None and r[3] < best:
            best = r[3]
    return best


def clearance(hull, parts, steps):
    """BVH overlap of every part vs hull and vs every other part, at each step. Returns True if all pass."""
    names = list(parts)
    at_frame(0)
    htree, hpts = world_bvh(hull)
    ok_all = True
    print("CLEARANCE  frame | hull-overlap part-overlap | min gap mm (pair) | status", flush=True)
    for f in steps:
        at_frame(f)
        t = {n: world_bvh(parts[n]) for n in names}
        bad, gap, gp = [], 1e9, ""
        for n in names:
            if htree.overlap(t[n][0]):
                bad.append(n + "<>hull")
            bb = (Vector([min(p[i] for p in t[n][1]) for i in range(3)]), Vector([max(p[i] for p in t[n][1]) for i in range(3)]))
            for g, who in ((near(t[n][1], htree), n + "<>hull"), (near(hpts, t[n][0], bb), n + "<>hull")):
                if g < gap:
                    gap, gp = g, who
        for i, n in enumerate(names):
            for m in names[i + 1:]:
                if t[n][0].overlap(t[m][0]):
                    bad.append(n + "<>" + m)
                g = min(near(t[n][1], t[m][0]), near(t[m][1], t[n][0]))
                if g < gap:
                    gap, gp = g, n + "<>" + m
        ok = not bad
        ok_all &= ok
        print("  f%-5s | %-12s | %7.1f (%s) | %s" % (("%g" % f), ",".join(bad) or "-", gap * 1000, gp, "PASS" if ok else "FAIL"), flush=True)
    return ok_all


def import_ref(name):
    d = "Models" if name == "avmru" else "ModelFixes"
    before = set(bpy.data.objects)
    bpy.ops.import_scene.bz98_bzr_mesh(filepath=os.path.join(ROOT, "Assets", d, name + ".mesh"), import_materials=False)
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    assert meshes, "toolkit imported no mesh for " + name
    for o in meshes:
        for md in list(o.modifiers):
            o.modifiers.remove(md)
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
    for o in new:
        if o.type != "MESH":
            bpy.data.objects.remove(o)
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = name + "_ref"
    ob.data.materials.clear()
    return ob


def scene():
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 96
    sc.cycles.device = "CPU"
    sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y = 1600, 900
    sc.render.resolution_percentage = 200  # deviceScale 2, downsampled to 1600 afterwards
    sc.view_settings.view_transform = "Standard"
    w = bpy.data.worlds.new("sky")
    sc.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs[0].default_value = (0.55, 0.58, 0.62, 1)
    bg.inputs[1].default_value = 1.0
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy = 3.0
    sun.rotation_euler = (math.radians(50), 0, math.radians(35))
    sc.collection.objects.link(sun)
    bpy.ops.mesh.primitive_plane_add(size=200, location=(0, 0, 0))
    ground = bpy.context.active_object
    ground.name = "ground"
    ground.data.materials.append(material("ground_grey", (0.30, 0.30, 0.30), 1.0))
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.clip_start, cam.data.clip_end = 0.1, 500
    sc.collection.objects.link(cam)
    sc.camera = cam
    return cam


def shoot(cam, name, target, direction, dist, lens=50, elev=0.0, size=(1600, 900)):
    """direction: horizontal unit vector from target toward the camera."""
    cam.data.lens = lens
    sc = bpy.context.scene
    sc.render.resolution_x, sc.render.resolution_y = size
    d = Vector(direction).normalized()
    cam.location = Vector(target) + Vector((d.x * dist, d.y * dist, 0)) + Vector((0, 0, elev))
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    path = os.path.join(OUT, name)
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(path)
    img.scale(*size)
    img.filepath_raw = path
    img.save()
    bpy.data.images.remove(img)
    print("wrote", path, flush=True)


def strip(cam, name, target, frames, direction, dist, elev, tile=800):
    """Render each frame as a square tile and stitch them left to right into one image."""
    import numpy as np
    tiles = []
    for f in frames:
        at_frame(f)
        tn = "_tile_%d.png" % f
        shoot(cam, tn, target, direction, dist, elev=elev, size=(tile, tile))
        img = bpy.data.images.load(os.path.join(OUT, tn))
        tiles.append(np.array(img.pixels[:], dtype=np.float32).reshape(tile, tile, 4))
        bpy.data.images.remove(img)
        os.remove(os.path.join(OUT, tn))
    out = np.concatenate(tiles, axis=1)
    img = bpy.data.images.new("strip", out.shape[1], out.shape[0], alpha=False)
    img.pixels = out.ravel().tolist()
    img.filepath_raw = os.path.join(OUT, name)
    img.file_format = "PNG"
    img.save()
    print("wrote", img.filepath_raw, out.shape[1], "x", out.shape[0], flush=True)


def mesh_stats(ob):
    """(tris, ngons, degenerate, duplicate, slivers, overlap-free flag placeholder) of an object's polygons."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    ngons = sum(1 for f in bm.faces if len(f.verts) > 4)
    deg = sum(1 for f in bm.faces if f.calc_area() < 1e-8)
    seen, dup = set(), 0
    for f in bm.faces:
        k = frozenset(v.index for v in f.verts)
        dup += k in seen
        seen.add(k)
    sliv = 0
    for f in bm.faces:
        if len(f.verts) != 3:
            continue
        a = f.calc_area()
        lmax = max(e.calc_length() for e in f.edges)
        if a < 1e-12 or lmax * lmax / (2.0 * a) > SLIVER_ASPECT:
            sliv += 1
    nt = sum(len(f.verts) - 2 for f in bm.faces)
    bm.free()
    return dict(tris=nt, ngons=ngons, degenerate=deg, duplicate=dup, slivers=sliv)


def _min_angle(a, b, c):
    def ang(p, q, r):
        u, w = q - p, r - p
        lu, lw = u.length, w.length
        return math.acos(max(-1.0, min(1.0, u.dot(w) / (lu * lw)))) if lu > 0 and lw > 0 else 0.0
    return min(ang(a, b, c), ang(b, c, a), ang(c, a, b))


def flip_to_max_min_angle(bm, tol=2e-4):
    """Delaunay-style edge flips, only where the two triangles are coplanar (within tol metres, so the surface moves < 0.2 mm; the hull/arm gap is >= 10 mm)."""
    for _ in range(50):
        flipped = 0
        for e in bm.edges[:]:
            if not e.is_valid or len(e.link_faces) != 2:
                continue
            f1, f2 = e.link_faces
            if len(f1.verts) != 3 or len(f2.verts) != 3:
                continue
            a, b = e.verts
            c = next(v for v in f1.verts if v not in (a, b))
            d = next(v for v in f2.verts if v not in (a, b))
            if abs((d.co - a.co).dot(f1.normal)) > tol or abs((c.co - a.co).dot(f2.normal)) > tol:
                continue  # not coplanar: flipping would move the surface
            old = min(_min_angle(a.co, b.co, c.co), _min_angle(a.co, b.co, d.co))
            new = min(_min_angle(c.co, d.co, a.co), _min_angle(c.co, d.co, b.co))
            if new > old + 1e-6 and not any(x for x in c.link_edges if d in x.verts):
                # the new diagonal must lie inside the quad (convex): both new triangles keep the same winding
                n0 = (c.co - a.co).cross(d.co - a.co).dot(f1.normal)
                n1 = (d.co - b.co).cross(c.co - b.co).dot(f1.normal)
                if n0 * n1 <= 0:
                    continue
                if bmesh.utils.edge_rotate(e, True) is not None:
                    flipped += 1
        if not flipped:
            break


def cleanup(ob):
    """Full mesh hygiene before UV/export: merge, loose, degenerate, dup faces, coplanar dissolve, beauty triangulate."""
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-3)
    bmesh.ops.dissolve_degenerate(bm, dist=1e-5, edges=bm.edges[:])
    loose_e = [e for e in bm.edges if not e.link_faces]
    bmesh.ops.delete(bm, geom=loose_e, context="EDGES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_edges], context="VERTS")
    # duplicate faces (same vertex set): keep the first
    seen, drop = set(), []
    for f in bm.faces:
        k = frozenset(v.index for v in f.verts)
        if k in seen:
            drop.append(f)
        seen.add(k)
    if drop:
        bmesh.ops.delete(bm, geom=drop, context="FACES")
    bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(1.0), use_dissolve_boundaries=False,
                             verts=bm.verts[:], edges=bm.edges[:], delimit={"MATERIAL"})
    bmesh.ops.dissolve_degenerate(bm, dist=1e-5, edges=bm.edges[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.dissolve_degenerate(bm, dist=1e-5, edges=bm.edges[:])
    flip_to_max_min_angle(bm)
    # zero-area triangles (three collinear points) survive the passes above: collapse their shortest edge
    for _ in range(20):
        bad = [f for f in bm.faces if f.calc_area() < 1e-8]
        if not bad:
            break
        for f in bad:
            if f.is_valid:
                bmesh.ops.collapse(bm, edges=[min(f.edges, key=lambda e: e.calc_length())])
                break
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()


def clean_and_assert(ob):
    before = mesh_stats(ob)
    cleanup(ob)
    after = mesh_stats(ob)
    allow = SLIVER_ALLOWANCE.get(ob.name, 0)
    print("CLEAN", ob.name, "before", before, "after", after, flush=True)
    assert manifold(ob), f"{ob.name} not manifold after cleanup"
    assert after["degenerate"] == 0, f"{ob.name} degenerate faces {after['degenerate']}"
    assert after["duplicate"] == 0, f"{ob.name} duplicate faces {after['duplicate']}"
    assert after["slivers"] <= allow, f"{ob.name} slivers {after['slivers']} > allowance {allow}"


def tris(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def fmt(v):
    return tuple(round(c, 2) for c in v)


def main():
    os.makedirs(OUT, exist_ok=True)
    clear()
    grey = material("cvmru_blockout_grey", (0.55, 0.55, 0.55))
    amber = material("cvmru_blockout_parts", (0.75, 0.50, 0.12))
    stowed = build_hull("cvmru")
    stowed.data.materials.append(grey)
    parts = rig(stowed)
    for name, sx in HARDPOINTS:
        e = bpy.data.objects.new(name, None)
        e.empty_display_type, e.empty_display_size = "ARROWS", 0.25
        e.rotation_euler = (0, 0, math.pi)  # local -Y (forward) -> world +Y
        e.location = (sx * DISP_X, 3.0, DISP_Z)
        e.parent = stowed
        e["bz_hardpoint_class"] = 70
        bpy.context.scene.collection.objects.link(e)
    for p in parts.values():
        p.data.materials.append(amber)
    for o in [stowed] + list(parts.values()):
        clean_and_assert(o)
        assert manifold(o) and len(o.data.polygons) > 0, o.name
        print("TRIS", o.name, tris(o))
    at_frame(0)
    slo, shi = bounds(stowed)
    at_frame(FRAMES)
    dlo, dhi = bounds(stowed)
    at_frame(0)
    print("stowed bounds", fmt(slo), fmt(shi), "dims", fmt(shi - slo))
    print("deployed bounds", fmt(dlo), fmt(dhi), "dims", fmt(dhi - dlo))
    assert shi.x - slo.x <= 3.2, "stowed too wide"

    steps = [float(f) for f in range(FRAMES + 1)] + [f + 0.5 for f in range(FRAMES)]
    steps.sort()
    if not clearance(stowed, parts, steps):
        print("CLEARANCE FAILED", flush=True)
        sys.exit(1)
    print("CLEARANCE PASS: all %d steps (21 frames + 20 half-frames)" % len(steps), flush=True)
    for r in RECESS_LOG:
        print("RECESS", *r, flush=True)
    shallow = [r for r in RECESS_LOG if r[2] < MIN_RECESS * 1000 - 1e-6]
    assert not shallow, f"recesses under {MIN_RECESS * 1000:g} mm: {shallow}"
    if os.environ.get("CVMRU_NO_RENDER"):
        print("DONE (no render)", flush=True)
        return

    refs = {}
    for n in ("avmru", "cvmine", "cvhaul", "cvscav", "cvtnk", "cvapc"):
        o = import_ref(n)
        o.data.materials.append(grey)
        refs[n] = o
    av = refs["avmru"]
    alo, ahi = bounds(av)
    print("DIM avmru", fmt(ahi - alo), "cvmru stowed", fmt(shi - slo))

    # lineup row along +X (all front = -Y), each centred on Y=0, 1.2 m gaps
    order = ["avmru", "cvmru", "cvmine", "cvhaul", "cvscav", "cvtnk", "cvapc"]
    objs = {"cvmru": stowed, **refs}
    cursor = 0.0
    for n in order:
        o = objs[n]
        lo, hi = bounds(o)
        o.location.x += cursor - lo.x
        o.location.y -= (lo.y + hi.y) / 2
        bpy.context.view_layer.update()
        cursor = bounds(o)[1].x + 1.2
    cam = scene()
    for n in refs:
        refs[n].hide_render = True
    at_frame(0)
    lo, hi = bounds(stowed)
    c = Vector(((lo.x + hi.x) / 2, 0, 1.3))
    # front = -Y, so the front 3/4 camera sits at -Y
    shoot(cam, "cvmru_front34.png", c, (0.75, -0.95, 0), 13.0, elev=4.5)
    shoot(cam, "cvmru_rear34.png", c, (-0.75, 0.95, 0), 13.0, elev=4.5)
    shoot(cam, "cvmru_side.png", c, (1, 0, 0), 15.0, elev=0.9)
    at_frame(FRAMES)
    dl, dh = bounds(stowed)
    dc = Vector(((dl.x + dh.x) / 2, (dl.y + dh.y) / 2 + 0.3, 1.3))
    strip(cam, "cvmru_deploy_strip.png", dc, (0, 5, 10, 15, 20), (-0.75, 0.95, 0), 16.0, 8.0)
    shoot(cam, "cvmru_deployed.png", Vector((dc.x, 0, 1.2)), (0.5, -1.0, 0), 14.0, elev=5.0)
    at_frame(0)
    red = material("cvmru_hp_marker", (0.9, 0.05, 0.05), 0.5)
    marks = []
    off = stowed.matrix_world.translation  # the lineup pass moved the hull
    for name, sx in HARDPOINTS:  # empties do not render: stand-in arrows along the exit direction
        marks.append(cyl(off + Vector((sx * DISP_X, 3.0, DISP_Z)), (0, 1, 0), 0.025, 0.025, 0.4, "mk_shaft", segs=8))
        marks.append(cyl(off + Vector((sx * DISP_X, 3.4, DISP_Z)), (0, 1, 0), 0.07, 0.0, 0.14, "mk_head", segs=8))
    for m in marks:
        m.data.materials.append(red)
    shoot(cam, "cvmru_dispenser.png", off + Vector((DISP_X, 3.0, 1.2)), (0.75, 0.9, 0), 2.6, lens=50, elev=0.5)
    for m in marks:
        bpy.data.objects.remove(m)
    for n in refs:
        refs[n].hide_render = False
    los = [bounds(objs[n]) for n in order]
    gx0, gx1 = min(l[0].x for l in los), max(l[1].x for l in los)
    span = gx1 - gx0
    shoot(cam, "cvmru_lineup.png", Vector(((gx0 + gx1) / 2, 0, 1.6)), (0.0, -1.0, 0), span * 1.15, elev=span * 0.22)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "cvmru_blockout.blend"))
    print("DONE", flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        import traceback
        traceback.print_exc()
        sys.exit(1)
