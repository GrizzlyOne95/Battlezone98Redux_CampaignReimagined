"""Offline textured preview of the shipped crabrubb.mesh and dropoff.mesh (nswall diffuse).

blender -b --python Render-DemoRubbleDropoffPreview.py -- <out_dir>

(derived from Render-MissileDecoyPreview.py; was: Offline preview of apdecoy.mesh (toolkit importer + shipped DDS maps).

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
    sc.render.resolution_x, sc.render.resolution_y = 1600, 1600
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
    d = os.path.join(TEX, "crvnswall_d.dds")
    for name, dist in (("crabrubb", 30.0), ("dropoff", 14.0)):
        ob = import_mesh(os.path.join(MODELS, name + ".mesh"), name, [material(name, d)])
        zs = [(ob.matrix_world @ Vector(c)).z for c in ob.bound_box]
        tgt = (0, 0, (min(zs) + max(zs)) / 2)
        a = math.radians(-35)   # 3/4 view
        shoot(cam, os.path.join(out, name + "_34.png"), tgt,
              (math.cos(a) * dist, math.sin(a) * dist, tgt[2] + dist * 0.55), lens=50)
        bpy.data.objects.remove(ob, do_unlink=True)


if __name__ == "__main__":
    main()
