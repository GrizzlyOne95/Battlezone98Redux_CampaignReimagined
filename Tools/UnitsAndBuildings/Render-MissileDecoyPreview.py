"""Offline preview of the shipped apdecoy.mesh (toolkit importer + shipped DDS maps).

blender -b --python Render-MissileDecoyPreview.py -- <out_dir>

Renders three close turntable angles, the first again with the beacon dome's
dark blink frame (apdecoy_close_020_domeoff.png), and one ~60 m
combat-distance frame (70 deg horizontal FOV, 1280x720), with a CR nav beacon
(apcamr.mesh) beside the decoy in the 60 m frame for the "decoy, not beacon"
read. Each submesh gets its own material, in submesh order.
"""
import math
import os
import sys

import addon_utils
import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODELS = os.path.join(ROOT, "Assets", "Models")
TEX = os.path.join(ROOT, "Assets", "Textures")


def clear():
    bpy.ops.wm.read_homefile(use_empty=True)
    addon_utils.enable("bz98tools", default_set=True)


def import_mesh(path, name, mats):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.bz98_bzr_mesh(filepath=path, import_materials=False)
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    assert meshes, f"toolkit imported no mesh objects from {path}"
    meshes.sort(key=lambda o: o.name)   # SubMesh0, SubMesh1, ... in .mesh order
    assert len(meshes) == len(mats), f"{path}: {len(meshes)} submeshes, {len(mats)} materials"
    for o, m in zip(meshes, mats):
        o.data.materials.clear()
        o.data.materials.append(m)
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
    ob.name = name
    print(f"imported {name}: {len(ob.data.vertices)} verts, {len(ob.data.polygons)} faces, dims {tuple(round(d, 3) for d in ob.dimensions)}")
    return ob


def material(name, d, e=None, emit=4.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    def tex(path, color=True):
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = bpy.data.images.load(path)
        node.image.colorspace_settings.name = "sRGB" if color else "Non-Color"
        node.interpolation = "Closest" if False else "Linear"
        return node
    nt.links.new(tex(d).outputs[0], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.55
    bsdf.inputs["Metallic"].default_value = 0.35
    if e:
        node = tex(e)
        node.name = "emission"
        nt.links.new(node.outputs[0], bsdf.inputs["Emission Color"])
        bsdf.inputs["Emission Strength"].default_value = emit
    return m


def scene():
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 48
    sc.cycles.device = "CPU"
    sc.render.resolution_x, sc.render.resolution_y = 1280, 720
    sc.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("sky")
    sc.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs[0].default_value = (0.32, 0.30, 0.27, 1)
    bg.inputs[1].default_value = 0.6
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy = 3.5
    sun.rotation_euler = (math.radians(50), 0, math.radians(35))
    sc.collection.objects.link(sun)
    bpy.ops.mesh.primitive_plane_add(size=400, location=(0, 0, 0))
    ground = bpy.context.active_object
    gm = bpy.data.materials.new("ground")
    gm.use_nodes = True
    gb = next(n for n in gm.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    gb.inputs["Base Color"].default_value = (0.20, 0.16, 0.11, 1)
    gb.inputs["Roughness"].default_value = 0.95
    ground.data.materials.append(gm)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.clip_start, cam.data.clip_end = 0.05, 2000
    sc.collection.objects.link(cam)
    sc.camera = cam
    return cam


def shoot(cam, path, target, loc, lens=None, fov=None):
    if fov:
        cam.data.lens_unit = "FOV"
        cam.data.angle = math.radians(fov)
    else:
        cam.data.lens_unit = "MILLIMETERS"
        cam.data.lens = lens
    cam.location = Vector(loc)
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print("wrote", path)


def main():
    out = sys.argv[sys.argv.index("--") + 1]
    os.makedirs(out, exist_ok=True)
    clear()
    cam = scene()
    d, e = os.path.join(TEX, "apdecoy_cr_d.dds"), os.path.join(TEX, "apdecoy_cr_e.dds")
    dome = material("apdecoy_cr_dome", d, e, emit=1.5)  # 4.0 clips the orange to white
    decoy = import_mesh(os.path.join(MODELS, "apdecoy.mesh"), "apdecoy", [material("apdecoy", d, e), dome])
    lo = min((decoy.matrix_world @ Vector(c)).z for c in decoy.bound_box)
    hi = max((decoy.matrix_world @ Vector(c)).z for c in decoy.bound_box)
    tgt = (0, 0, (lo + hi) / 2)   # the canister hovers (centred in the apcamr collision box)
    for i, deg in enumerate((20, 140, 260)):
        a = math.radians(deg)
        elev = tgt[2] + (0.3 if i != 1 else 1.0)
        shoot(cam, os.path.join(out, f"apdecoy_close_{deg:03d}.png"), tgt,
              (math.cos(a) * 3.2, math.sin(a) * 3.2, elev), lens=50)
    # Dark blink frame: the dome material's second anim_texture frame.
    lit = dome.node_tree.nodes["emission"].image
    dome.node_tree.nodes["emission"].image = bpy.data.images.load(os.path.join(TEX, "apdecoy_cr_dome_off.dds"))
    a = math.radians(20)
    shoot(cam, os.path.join(out, "apdecoy_close_020_domeoff.png"), tgt,
          (math.cos(a) * 3.2, math.sin(a) * 3.2, tgt[2] + 0.3), lens=50)
    dome.node_tree.nodes["emission"].image = lit
    beacon = import_mesh(os.path.join(MODELS, "apcamr.mesh"), "apcamr",
                         [material("apcamr", os.path.join(TEX, "crnvns_d.dds"), os.path.join(TEX, "crnvns_e.dds"))])
    beacon.location.x += 4.0
    # ~60 m, pilot eye height ~2.5 m, 70 deg horizontal FOV (roughly the game's default).
    shoot(cam, os.path.join(out, "apdecoy_60m.png"), (2.0, 0, 1.0), (2.0 - 60.0 * math.cos(math.radians(25)),
          -60.0 * math.sin(math.radians(25)), 2.5), fov=70)


if __name__ == "__main__":
    main()
