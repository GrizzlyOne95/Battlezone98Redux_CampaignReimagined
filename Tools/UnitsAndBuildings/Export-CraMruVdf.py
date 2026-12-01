"""Export the CRA MRU blockout (cvmru) to a game VDF through the BZ98RBlenderToolKit exporter.

    blender -b --python Tools/UnitsAndBuildings/Export-CraMruVdf.py -- [blend] [stage_dir] [--install]

Reads the blend written by Build-CraMruBlockout.py (default <build root>/blockout/cvmru_blockout.blend),
turns it into the toolkit's scene layout, and calls the installed toolkit's VDF exporter. That
exporter writes <stage_dir>\\cvmru.vdf plus one .geo per class-60 part; the VDF is then copied to
Assets/Models/cvmru.vdf. The .geo files stay in stage_dir (the Ogre mesh/skeleton conversion that
turns VDF + GEO into Redux assets is a separate step). Nothing here writes bytes by hand.

Axis conversion. The toolkit maps Blender (x, y, z) to game (x, z, y) with no sign change (see
export_vdf.py GEO.matrix and export_geo.py vertices), and game forward is +Z, so toolkit forward is
Blender +Y. The blockout faces -Y. Every object is therefore rotated 180 degrees about Z first
(mesh data, rest transforms and F-curve keys), which puts the nose on game +Z and the rear
dispensers on game -Z. The cockpit eye (0, 0.50, 1.88) in the blockout frame ends at game
(0, 1.88, -0.50). Markers are created directly in the toolkit frame.

Exits 1 if the reload through the toolkit is missing a part, a class, a parent or the ANIM keys.
"""
import math
import os
import shutil
import sys

import addon_utils
import bpy
from mathutils import Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
BUILD = os.environ.get("CVMRU_BUILD_DIR") or os.path.join(ROOT, ".build", "cvmru")
_RAW = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
INSTALL = "--install" in _RAW
ARGS = [a for a in _RAW if not a.startswith("--")]
BLEND = ARGS[0] if len(ARGS) > 0 else os.path.join(BUILD, "blockout", "cvmru_blockout.blend")
STAGE = ARGS[1] if len(ARGS) > 1 else os.path.join(BUILD, "vdf_export")
SHIP = os.path.join(ROOT, "Assets", "Models", "cvmru.vdf")
FRAMES = 20  # deploy = frames 0..20 (21 keys), pack = the same range reversed

# name -> (class, parent, source/placement). Game position for markers is (x, y up, z forward).
BDA, POV = "cvm11bda", "cvm11pov"
EXPECT = {
    BDA: (60, "world"),
    POV: (40, BDA),
    "cvm11dul": (77, BDA), "cvm11dur": (77, BDA),
    "cvm11sml": (76, BDA), "cvm11smr": (76, BDA),
    "cvm11pd1": (70, BDA), "cvm11pd2": (70, BDA),
    "cvm11ar1": (60, BDA), "cvm11ar2": (60, BDA),
    "cvm11ft1": (60, "cvm11ar1"), "cvm11ft2": (60, "cvm11ar2"),
    "cvm11mst": (60, BDA),
}
RENAME = {"cvmru": "CVM11BDA", "arm_r": "CVM11AR1", "arm_l": "CVM11AR2", "foot_r": "CVM11FT1",
          "foot_l": "CVM11FT2", "mast": "CVM11MST", "hp_cvmru_W1": "CVM11PD1", "hp_cvmru_W2": "CVM11PD2"}
# Markers in game space (x, up, forward). Pads span game x 1.0..1.56 each side, z -2.5..1.4, underside 0.31.
MARKERS = {
    "CVM11POV": (40, (0.0, 1.88, -0.50)),
    "CVM11DUL": (77, (-1.28, 0.05, -2.0)), "CVM11DUR": (77, (1.28, 0.05, -2.0)),
    "CVM11SML": (76, (-1.28, 0.96, -2.2)), "CVM11SMR": (76, (1.28, 0.96, -2.2)),
}
MARKER_RADIUS = 0.074  # stock marker GEO radius


def fail(msg):
    print("EXPORT FAIL:", msg)
    sys.exit(1)


def core():
    addon_utils.enable("bz98tools", default_set=True)
    import importlib
    return importlib.import_module("bz98tools.export_vdf"), importlib.import_module("bz98tools.import_vdf"), \
        importlib.import_module("bz98tools.vdf_file")


def conj_rot_z180(objs, iter_fcurves):
    """Rotate the whole scene 180 degrees about Z: v -> (-x, -y, z) in every local frame."""
    r = Matrix.Rotation(math.pi, 4, "Z")
    seen = set()
    for o in objs:
        if o.type == "MESH" and o.data.as_pointer() not in seen:
            seen.add(o.data.as_pointer())
            o.data.transform(r)
            o.data.update()
        if o.rotation_mode != "XYZ":
            fail("%s uses rotation mode %s" % (o.name, o.rotation_mode))
        o.location = (-o.location.x, -o.location.y, o.location.z)
        o.rotation_euler = (-o.rotation_euler.x, -o.rotation_euler.y, o.rotation_euler.z)
        if any(abs(v) > 1e-6 for v in o.matrix_parent_inverse.translation) or o.matrix_parent_inverse != Matrix.Identity(4):
            fail("%s has a parent inverse" % o.name)
        ad = o.animation_data
        if ad and ad.action:
            for fc in iter_fcurves(ad.action):
                flip = (fc.data_path == "location" and fc.array_index in (0, 1)) or (
                    fc.data_path == "rotation_euler" and fc.array_index in (0, 1))
                if fc.data_path not in ("location", "rotation_euler", "scale"):
                    fail("unexpected curve %s on %s" % (fc.data_path, o.name))
                if flip:
                    for kp in fc.keyframe_points:
                        kp.co[1] = -kp.co[1]
                        kp.handle_left[1] = -kp.handle_left[1]
                        kp.handle_right[1] = -kp.handle_right[1]
                    fc.update()


def box_object(name, lo, hi):
    me = bpy.data.meshes.new(name)
    x0, y0, z0 = lo
    x1, y1, z1 = hi
    v = [(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)]
    f = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    me.from_pydata(v, [], f)
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def marker_object(name, cls, loc, rot=(0.0, 0.0, 0.0)):
    """A tiny pyramid GEO. The toolkit importer only rebuilds a part that has a .geo (or is class 15/40),
    so marker classes (70-77) carry a token mesh like the stock ones; the engine ignores it on vehicles."""
    me = bpy.data.meshes.new(name)
    h = 0.04
    me.from_pydata([(-h, -h, -h), (h, -h, -h), (0, h, -h), (0, 0, h)], [], [(0, 2, 1), (0, 1, 3), (1, 2, 3), (2, 0, 3)])
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.location = loc
    ob.rotation_euler = rot
    set_geo(ob, cls, False)
    return ob


def set_geo(ob, cls, mesh):
    g = ob.GEOPropertyGroup
    g.GEOType = cls
    g.GEOFlags = 0
    if mesh:
        g.BoundsMode = "RECALC"
        g.GenerateCollision = True
    else:
        g.BoundsMode = "AUTO"
        g.GenerateCollision = False
        g.SphereRadius = MARKER_RADIUS


def build_scene(export_vdf):
    bpy.ops.wm.open_mainfile(filepath=BLEND)
    addon_utils.enable("bz98tools", default_set=True)
    sc = bpy.context.scene
    keep = set(RENAME)
    for o in list(bpy.data.objects):
        if o.name not in keep:
            bpy.data.objects.remove(o, do_unlink=True)
    hull = bpy.data.objects["cvmru"]
    hull.location = (0.0, 0.0, 0.0)
    sc.frame_set(0)  # stowed pose is the rest pose
    objs = list(sc.objects)
    conj_rot_z180(objs, export_vdf._iter_action_fcurves)
    for old, new in RENAME.items():
        bpy.data.objects[old].name = new
    for o in list(sc.objects):
        o.parent_type = "OBJECT"
    hull = bpy.data.objects["CVM11BDA"]

    for name, (cls, (gx, gy, gz)) in MARKERS.items():
        e = marker_object(name, cls, (gx, gz, gy))  # toolkit frame: Blender y is game z, Blender z is game y
        e.parent = hull
    for name in ("CVM11PD1", "CVM11PD2"):
        old = bpy.data.objects[name]
        e = marker_object(name + "_m", 70, tuple(old.location), tuple(old.rotation_euler))
        bpy.data.objects.remove(old, do_unlink=True)
        e.name = name
        e.parent = hull
    for o in sc.objects:
        if o.type == "MESH" and o.GEOPropertyGroup.GEOType != 70 and o.name not in MARKERS:
            set_geo(o, 60, True)

    # Vehicle collision helpers (not GEOs): outer = hull bounds, inner = the solid core.
    verts = [v.co for v in hull.data.vertices]
    lo = [min(c[i] for c in verts) for i in range(3)]
    hi = [max(c[i] for c in verts) for i in range(3)]
    outer = box_object("outer_col", lo, hi)
    inner = box_object("inner_col", (lo[0] * 0.5, lo[1] * 0.8, lo[2] + 0.25), (hi[0] * 0.5, hi[1] * 0.8, hi[2] * 0.8))

    p = sc.SDFVDFPropertyGroup
    p.Name = "Chinese MRU"
    p.VehicleType, p.VehicleSize = 1, 2
    p.LOD1, p.LOD2, p.LOD3, p.LOD4, p.LOD5 = 5.0, 3.4028234663852886e38, 3.4028234663852886e38, 3.4028234663852886e38, 3.4028234663852886e38
    p.Mass, p.CollMult, p.DragCoefficient = 1750.0, 1.0, 0.0008
    sc.AnimationCollection.clear()
    for index, start, length in ((0, 0, FRAMES + 1), (1, FRAMES, -(FRAMES + 1))):
        item = sc.AnimationCollection.add()
        item.Index, item.Start, item.Length, item.Loop, item.Speed = index, start, length, 1, 15.0
    sc.frame_start, sc.frame_end = 0, FRAMES
    sc.frame_set(0)
    return hull


def verify(vdf_path, import_vdf, vdf_file):
    errors = []
    parsed = vdf_file.parse_vdf(open(vdf_path, "rb").read())
    got = {}
    for _, raw in parsed.iter_part_records():
        g = vdf_file._read_record(raw)
        if g.name and g.name.lower() != "null":
            got[g.name.lower()] = (g, g.type, g.parent.lower())
    for name, (cls, parent) in EXPECT.items():
        if name not in got:
            errors.append("missing GEO " + name)
        elif got[name][1] != cls or got[name][2] != parent:
            errors.append("%s is class %s parent %s, want %s %s" % (name, got[name][1], got[name][2], cls, parent))
    extra = sorted(set(got) - set(EXPECT))
    if extra:
        errors.append("unexpected GEOs " + ", ".join(extra))
    if parsed.colp_data is None or not any(parsed.colp_data):
        errors.append("COLP empty")
    if parsed.scps_data is None:
        errors.append("SPCS missing")
    if len(parsed.anim_elements) != 2:
        errors.append("ANIM elements: %d" % len(parsed.anim_elements))
    names = {o.name.lower(): o for o in parsed.anim_orientations}
    moved = {n: (o.rotationcount, o.positioncount) for n, o in names.items() if o.rotationcount or o.positioncount}
    for n in ("cvm11ar1", "cvm11ar2", "cvm11ft1", "cvm11ft2"):
        if moved.get(n, (0, 0))[0] == 0:
            errors.append("no rotation keys on " + n)
    if moved.get("cvm11mst", (0, 0))[1] == 0:
        errors.append("no position keys on cvm11mst")
    if len(parsed.anim_rotations) == 0 or len(parsed.anim_positions) == 0:
        errors.append("empty key arrays")
    pov = got.get(POV)
    if pov and max(abs(a - b) for a, b in zip(pov[0].matrix[9:12], (0.0, 1.88, -0.50))) > 0.01:
        errors.append("POV at %s, want (0, 1.88, -0.5)" % (pov[0].matrix[9:12],))
    for pd in ("cvm11pd1", "cvm11pd2"):
        if pd in got and got[pd][0].matrix[8] > -0.9:  # front row z: launch direction must be game -Z (rearward)
            errors.append("%s front row %s does not point rearward" % (pd, got[pd][0].matrix[6:9]))
    print("GEOs:", {n: (v[1], v[2], [round(x, 3) for x in v[0].matrix[9:12]]) for n, v in sorted(got.items())})
    print("ANIM elements:", [(e.index, e.start, e.length, e.loop, e.speed) for e in parsed.anim_elements])
    print("ANIM keys: rot %d pos %d; moved %s" % (len(parsed.anim_rotations), len(parsed.anim_positions), moved))
    print("COLP:", [round(x, 2) for x in parsed.colp_data or []], "SPCS", parsed.scps_data)

    # Reload through the importer in an empty scene.
    bpy.ops.wm.read_homefile(use_empty=True)
    addon_utils.enable("bz98tools", default_set=True)
    import_vdf.load(bpy.context, vdf_path)
    objs = {o.name.lower(): o for o in bpy.context.scene.objects}
    if not objs:
        errors.append("reload produced no objects")
    for name, (cls, parent) in EXPECT.items():
        o = objs.get(name)
        if o is None:
            errors.append("reload missing " + name)
            continue
        if int(o.GEOPropertyGroup.GEOType) != cls:
            errors.append("reload %s class %s" % (name, o.GEOPropertyGroup.GEOType))
        par = o.parent.name.lower() if o.parent else "world"
        if par != parent:
            errors.append("reload %s parent %s, want %s" % (name, par, parent))
    print("reload objects:", len(objs))
    return errors


def main():
    export_vdf, import_vdf, vdf_file = core()
    os.makedirs(STAGE, exist_ok=True)
    for f in os.listdir(STAGE):
        if f.lower().startswith("cvm11") and f.lower().endswith(".geo") or f.lower() == "cvmru.vdf":
            os.remove(os.path.join(STAGE, f))
    build_scene(export_vdf)
    vdf_path = os.path.join(STAGE, "cvmru.vdf")
    export_vdf.export(bpy.context, filepath=vdf_path, ExportAnimations=True)
    errors = verify(vdf_path, import_vdf, vdf_file)
    if errors:
        for e in errors:
            print("EXPORT FAIL:", e)
        sys.exit(1)
    if INSTALL:
        shutil.copyfile(vdf_path, SHIP)
        print("wrote", SHIP, os.path.getsize(SHIP), "bytes; GEOs in", STAGE)
    else:
        print("wrote", vdf_path, "(not installed; pass --install); GEOs in", STAGE)


main()
