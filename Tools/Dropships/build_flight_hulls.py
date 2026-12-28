#!/usr/bin/env python3
"""Build avdropt and avdroph, the NSDF dropship's cruise hulls, from the shipped avdropc.

Same model, materials and collision as avdropc (ramps shut); only ANIM differs. The repairdepot class plays ANIM
index 0 once when the object is created, as for the ramps:

  avdropt  engine pods swing their lift bells aft and the legs tuck up, then stay there
  avdroph  the same keys backwards: pods upright and legs down again before touchdown

Scripts/CRDropFX.lua tilts the jets by the same curve (FX.LAYOUTS.avdrop.tilt); keep TILT, FRAMES and FPS equal there.

  python Tools/Dropships/build_flight_hulls.py [--check]
"""
import io
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))
from bzmodellibs import bwd2_serializer as ser  # noqa: E402
from bzrmodelporter.spacial import Quaternion, Vector3  # noqa: E402  (bzmodellibs put it on the path)

BASE = "avdropc"
TILT, FRAMES, FPS = 30.0, 45, 15.0             # degrees aft, 3 s
LEG_UP, LEG_FRAMES = 2.3, 30                   # build_dropship.GEAR_UP
PODS = ("adr11nc1", "adr11nc2")
LEGS = ("adr11lg1", "adr11lg2", "adr11lg3", "adr11lg4")
NOTES = {"avdropt": "engine pods swinging aft and legs tucking up for the cruise",
         "avdroph": "engine pods swinging back upright and legs coming down before touchdown"}
HULLS = {"avdropt": (0, FRAMES + 1), "avdroph": (FRAMES, -(FRAMES + 1))}      # ANIM index 0: start, length


def ease(u):
    u = min(1.0, max(0.0, u))
    return u * u * (3.0 - 2.0 * u)


def parts(tree):
    for item in tree:
        if isinstance(item, (list, tuple)):
            yield from parts(item)
        else:
            yield item


def sdf_bytes(start, length):
    sdf = ser.SDFSerializer(io.BytesIO((ROOT / f"Assets/ModelFixes/{BASE}.sdf").read_bytes())).read()
    anim = sdf.anim_obj
    at = {}
    for name in PODS + LEGS:
        obj = next(o for o in parts(sdf.object_list) if o.name == name)
        at[name] = (obj.transform.px, obj.transform.py, obj.transform.pz)
    for name in PODS:       # about the pod's own pivot; a negative X key swings what hangs below it aft
        half = [math.radians(TILT) * ease(f / FRAMES) / 2 for f in range(FRAMES + 1)]
        key(anim, name, [(math.cos(a), -math.sin(a), 0.0, 0.0) for a in half], [at[name]] * (FRAMES + 1))
    for name in LEGS:
        x, y, z = at[name]
        key(anim, name, [(1.0, 0.0, 0.0, 0.0)] * (FRAMES + 1),
            [(x, y + LEG_UP * ease(f / LEG_FRAMES), z) for f in range(FRAMES + 1)])
    for index in list(anim.animation_map):
        if index != 0:
            del anim.animation_map[index]
    clip = anim.animation_map[0]
    clip.start, clip.length, clip.speed = start, length, FPS
    out = io.BytesIO()
    ser.SDFSerializer(out).write(sdf)
    return out.getvalue()


def key(anim, name, turns, places):
    """One key per frame, as stock moving parts have."""
    mesh = anim.mesh_map[name]
    mesh.orientation_start, mesh.orientation_length = len(anim.orientation_keyframe_list), len(turns)
    for f, q in enumerate(turns):
        anim.create_orientation_keyframe(f, Quaternion(*q))
    mesh.position_start, mesh.position_length = len(anim.position_keyframe_list), len(places)
    for f, p in enumerate(places):
        anim.create_position_keyframe(f, Vector3(*p))


def outputs():
    for name, (start, length) in HULLS.items():
        yield f"Assets/ModelFixes/{name}.sdf", sdf_bytes(start, length)
        odf = (ROOT / f"ODF/{BASE}.odf").read_bytes()
        note = (f"// {name}: {BASE} with its {NOTES[name]} (ANIM index 0, played once when built).\r\n"
                "// Built by Tools/Dropships/build_flight_hulls.py; flown by Scripts/CRShuttle.lua.\r\n")
        yield f"ODF/{name}.odf", note.encode() + odf[odf.index(b"[GameObjectClass]"):]
        for path in (f"Assets/ModelFixes/{BASE}.mesh", f"Assets/ModelFixes/{BASE}.skeleton", f"Materials/{BASE}.material"):
            yield path.replace(BASE, name), (ROOT / path).read_bytes().replace(BASE.encode(), name.encode())


def main():
    check = "--check" in sys.argv[1:]
    stale = []
    for path, data in outputs():
        target = ROOT / path
        if check:
            if not target.is_file() or target.read_bytes().replace(b"\r\n", b"\n") != data.replace(b"\r\n", b"\n"):
                stale.append(path)
        else:
            target.write_bytes(data)
            print(f"{path}: {len(data)} bytes")
    if stale:
        sys.exit("stale, run build_flight_hulls.py: " + ", ".join(stale))


if __name__ == "__main__":
    main()
