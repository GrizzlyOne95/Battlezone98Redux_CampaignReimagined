#!/usr/bin/env python3
"""Static checks for the unit animation-slot model fixes (Tools/CockpitsAndRigs/Build-UnitAnimSlots.py).

For every shipped file:
  * element 4 exists, starts on the deploy end frame (element 0's last frame), and loops
    (loop 0) on producers or plays once (loop 1) on the Armory (cvslf);
  * every part that moves during element 4 is keyed on every frame of it, its first key is
    the deploy end pose and its pose on the last frame equals the first (the loop wraps from
    start+length-1 straight back to start; the one-shot returns to rest);
  * every keyed track reaches the last frame element 4 plays (past its last key the engine
    shows key 0, the undeployed pose);
  * element 4 moves exactly the listed parts; every other part holds its deploy end pose
    (avrecy/bvrecy: only the smoke stack SM5 moves, the side panels hold);
  * Tools/CockpitsAndRigs/Audit-SdfLoops.py finds no seam, skipped frame, velocity break or jump;
  * file-specific fixes: avmuf/bvmuf arm swing is a sine on every frame with deploy elements
    untouched, bvrecy names match the skeleton's case.
Tugs (svhaul, avhaul, bvhaul, cvhaul): no blank track; elements 0/1 keep their stock one-shot
spans (cvhaul, which has no stock ANIM, uses av/bv's; svhaul's 1.1 s is stretched to their 8 s)
and 1 replays 0 in reverse; the pickup
moves only the gs1 cargo hardpoint, keyed on every frame, from the ground pickup spot (well below
its end) to its carry pose (rest pulled toward the hull: cvhaul 4.375 m; avhaul/bvhaul 1.25 m and
svhaul 0.6 m so the cargo stops in front of the cockpit). With the game files, each tug's
skeleton has the gs1 bone at the hardpoint's VDF rest position under the VDF part's parent
(cvhaul's comes from Assets/ModelFixes/cvhaul.skeleton).
When the Redux models (mesh + skeleton) are available (--game, default the GOG install), every
moving part must name a skeleton bone, with vertices unless it is a hardpoint (gs*/hp*). Static
stock tracks without a bone (svrecy's gs1/gs2, the tugs' _COL) are only noted. Without the game
files that check is skipped (CI has none).
cvartl, avmru, bvmru: the camera part is level (it was rolled or turned half a turn, and the cabin with it).
Flame parts: every class 75 part a References/NacelleJets/<unit>/build.json records is in the
shipped VDF with its recorded parent and matrix, listed nacelles are class 67, and in any shipped
VDF with a class 75 part every class 67 nacelle has its own class 75 child. A receipt's
newNacelles (CR-added housing carriers) are class 67 under their recorded parent and matrix, have
their GEO in Assets/ModelFixes (300-1500 triangles per flame on average), a recorded flame
under them that points rearward (-z) in the VDF pose, and their bone (under the recorded
parent) in the stage skeleton and in Assets/Models/<unit>_recoil.skeleton when the unit is rigged.

  python Tools/CockpitsAndRigs/Test-UnitAnimSlots.py [--game <Redux dir>]
"""
import sys as _sys; from pathlib import Path as _Path
_sys.path.insert(0, str(_Path(__file__).resolve().parent.parent))  # Tools/ root: shared libs (bzmodellibs, bcdds, ...)
import argparse
import importlib.util
import io
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
FIXES = os.path.join(ROOT, "Assets", "ModelFixes")
sys.path.insert(0, HERE)
import bzmodellibs  # noqa: E402

DEFAULT_GAME = r"C:\Program Files (x86)\GOG Galaxy\Games\Battlezone 98 Redux"

# file: (element 4 loop value: 0 forever, 1 once; the only parts element 4 may move). Every
# other part must hold its deploy end pose for the whole element.
FILES = {
    "avmuf.vdf": (0, {"AMU11AR1", "AMU11AR2"}),
    "bvmuf.vdf": (0, {"BMU11AR1", "BMU11AR2"}),
    "avrecy.vdf": (0, {"aRE11SM5"}),            # smoke stack only; side panels hold
    "bvrecy.vdf": (0, {"bRE11SM5"}),
    "svrecy.vdf": (0, {"SRE11RAD", "SRE11AR1", "SRE11AR2"}),
    "cvrecy.vdf": (0, {"CRE11AMR", "CRE11ARL"}),
    "svmuf.vdf": (0, {"smu11bsh", "smu11drl", "smu11drr"}),
    "cvmuf.vdf": (0, {"CMF11LD1", "CMF11LD2"}),
    "avcnst.vdf": (0, {"acv11twr"}),
    "bvcnst.vdf": (0, {"bcv11twr"}),
    "cvcnst.vdf": (0, {"CCN11BDC"}),
    "svcnst.vdf": (0, {"scv11twr"}),
    "cvslf.vdf": (1, {"CAM11ARM"}),
}
# Tugs: (cargo hardpoint, stock element 0, stock element 1, start pose, carry pose), poses in gs1's parent frame.
# Tug::Simulate plays 0 on pickup and 1 on dropoff and waits for each, so both stay one-shot and 1 mirrors 0.
# Starts are the measured attach spots on the ground; carry poses are rest minus 1.25 m / 0.6 m / plus 4.375 m Z.
TUGS = {
    "svhaul.vdf": ("sha11gs1", (1, 121), (121, -121), (0, -4.352, 13.18), (0, 0.070, 2.986)),
    "avhaul.vdf": ("aha11gs1", (0, 121), (120, -121), (0, -3.118, 14.393), (0, 0.074, 3.723)),
    "bvhaul.vdf": ("bha11gs1", (0, 121), (120, -121), (0, -3.118, 14.393), (0, 0.074, 3.723)),
    "cvhaul.vdf": ("COX11GS1", (0, 121), (120, -121), (0, -3.08, 4.60), (0, 0.5, -2.125)),  # no stock ANIM
}
EPS_DEG, EPS_M = 1e-3, 1e-5


def load_audit():
    spec = importlib.util.spec_from_file_location("audit", os.path.join(HERE, "Audit-SdfLoops.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def model_paths(game, model):
    """{"mesh": path, "skeleton": path} of the shipped (Assets/ModelFixes) or stock files."""
    paths = {}
    for ext in ("mesh", "skeleton"):
        for d in (FIXES, os.path.join(game, "BZ_ASSETS", "common", "models"),
                  os.path.join(game, "BZ_ASSETS", "common", "models", "TRO")):
            p = os.path.join(d, model + "." + ext)
            if os.path.exists(p):
                paths[ext] = p
                break
    return paths


def read_skeleton(game, model):
    path = model_paths(game, model).get("skeleton")
    if path is None:
        return None
    ser_s = bzmodellibs.ogreskeleton_serializer
    return ser_s.SkeletonSerializer(io.BytesIO(open(path, "rb").read())).read()


def bones_with_vertices(game, model):
    """{bone name: vertex count} from the shipped or stock .mesh/.skeleton, or None."""
    ser_s, ser_m = bzmodellibs.ogreskeleton_serializer, bzmodellibs.ogremesh_serializer
    paths = model_paths(game, model)
    if len(paths) < 2:
        return None
    skel = ser_s.SkeletonSerializer(io.BytesIO(open(paths["skeleton"], "rb").read())).read()
    mesh = ser_m.MeshSerializer(io.BytesIO(open(paths["mesh"], "rb").read())).read()
    counts = {b.name: 0 for b in skel.bones()}
    by_handle = {b.handle: b.name for b in skel.bones()}
    for vba in mesh.all_bone_assignments():
        if vba.bone_index in by_handle:
            counts[by_handle[vba.bone_index]] += 1
    return counts


def check_flames(err):
    """Flame parts (Build-UnitAnimSlots applies References/NacelleJets/<unit>/build.json):
    every recorded class 75 part is in the shipped VDF under its recorded nacelle with the
    recorded matrix, every listed nacelle is class 67, and in every shipped VDF with any class
    75 part each class 67 nacelle has a class 75 child (one class 75 part turns off every
    automatic under-nacelle flame, so a nacelle without its own would go dark). Returns the
    number of files checked."""
    vdfs = {}

    def vdf(unit):
        if unit not in vdfs:
            path = os.path.join(FIXES, unit + ".vdf")
            vdfs[unit] = (bzmodellibs.bwd2_serializer.VDFSerializer(io.BytesIO(open(path, "rb").read())).read()
                          if os.path.exists(path) else None)
        return vdfs[unit]

    base = os.path.join(ROOT, "References", "NacelleJets")
    added = set()  # units where CR adds class 75 parts; elsewhere they are stock's own (bvrdev en1-3)
    for unit in sorted(os.listdir(base)):
        path = os.path.join(base, unit, "build.json")
        if not os.path.exists(path):
            continue
        r = json.load(open(path))
        parts, nacelles, new = r.get("vdfParts") or [], r.get("nacelles") or [], r.get("newNacelles") or []
        if not (parts or nacelles or new):
            continue
        if parts:
            added.add(unit)
        name = unit + ".vdf"
        v = vdf(unit)
        if v is None:
            err(name, "receipt records flame parts but Assets/ModelFixes has no %s" % name)
            continue
        objs = {o.name: o for o in v.primary_objects()}
        for n in nacelles:
            if n not in objs or objs[n].class_id != 67:
                err(name, "%s should be a class 67 nacelle" % n)
        for n in new:  # carrier housings: a CR-added class 67 part with its own GEO and bone
            o = objs.get(n["name"])
            if o is None or o.class_id != 67 or o.parent_name() != n["parent"]:
                err(name, "new nacelle %s should be class 67 under %s" % (n["name"], n["parent"]))
            else:
                t = o.transform
                have = (t.rx, t.ry, t.rz, t.ux, t.uy, t.uz, t.fx, t.fy, t.fz, t.px, t.py, t.pz)
                if max(abs(a - b) for a, b in zip(have, n["matrix"])) > 1e-5:
                    err(name, "new nacelle %s matrix differs from the receipt" % n["name"])
            flames = [p for p in parts if p["parent"] == n["name"]]
            geo_path = os.path.join(FIXES, n["geo"])
            if not os.path.exists(geo_path):
                err(name, "new nacelle %s has no Assets/ModelFixes/%s" % (n["name"], n["geo"]))
            elif flames:  # 300-1500 housing triangles per flame on average
                g = bzmodellibs.geo_serializer.GeoSerializer(io.BytesIO(open(geo_path, "rb").read())).read()
                each = len(list(g.faces())) / len(flames)
                if not 300 <= each <= 1500:
                    err(name, "new nacelle %s housings average %d triangles, want 300-1500" % (n["name"], each))
            if not flames:
                err(name, "new nacelle %s has no recorded class 75 flame under it" % n["name"])
            for p in flames:  # a flame burns along its front axis: it must point rearward (-z) in the VDF pose
                o = objs.get(p["name"])
                if o is None:
                    continue  # reported below
                front = (o.transform.fx, o.transform.fy, o.transform.fz)
                o = objs.get(o.parent_name())
                while o is not None:  # rows are the part's axes in its parent's frame
                    t = o.transform
                    front = tuple(front[0] * a + front[1] * b + front[2] * c for a, b, c in zip((t.rx, t.ry, t.rz), (t.ux, t.uy, t.uz), (t.fx, t.fy, t.fz)))
                    o = objs.get(o.parent_name())
                if front[2] >-0.5 * math.sqrt(sum(x * x for x in front)):
                    err(name, "flame %s points %s in the VDF pose, not rearward" % (p["name"], tuple(round(x, 2) for x in front)))
            b = n["bone"]
            for sk in (os.path.join(FIXES, n["skeleton"]), os.path.join(ROOT, "Assets", "Models", unit + "_recoil.skeleton")):
                if not os.path.exists(sk):
                    continue
                s = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer(io.BytesIO(open(sk, "rb").read())).read()
                bone = next((x for x in s.bones() if x.name == b["name"]), None)
                if bone is None or bone.parent is None or bone.parent.name != b["parent"]:
                    err(name, "%s lacks bone %s under %s" % (os.path.relpath(sk, ROOT), b["name"], b["parent"]))
        for p in parts:
            o = objs.get(p["name"])
            if o is None:
                err(name, "recorded flame part %s missing" % p["name"])
                continue
            if o.class_id != 75 or o.parent_name() != p["parent"]:
                err(name, "%s is class %d under %s, recorded 75 under %s" % (p["name"], o.class_id, o.parent_name(), p["parent"]))
            t = o.transform
            have = (t.rx, t.ry, t.rz, t.ux, t.uy, t.uz, t.fx, t.fy, t.fz, t.px, t.py, t.pz)
            if max(abs(a - b) for a, b in zip(have, p["matrix"])) > 1e-5:
                err(name, "%s matrix differs from the receipt" % p["name"])
    checked = 0
    for f in sorted(os.listdir(FIXES)):
        if not f.lower().endswith(".vdf") or f[:-4] not in added:
            continue
        v = vdf(f[:-4])
        objs = list(v.primary_objects())
        if not any(o.class_id == 75 for o in objs):
            continue
        checked += 1
        lit = {o.parent_name() for o in objs if o.class_id == 75}
        for o in objs:
            if o.class_id == 67 and o.name not in lit:
                err(f, "nacelle %s has no class 75 flame part (the file's other class 75 parts turn off its automatic flame)" % o.name)
    return checked


def check_hardpoints(err):
    """Hardpoint parts (Build-UnitAnimSlots applies References/Hardpoints/<unit>.json): each
    recorded part hangs from the part that owns its weapon geometry (`parent` == `owner`, so a
    turret or barrel weapon follows it and a hull weapon follows nothing that rotates), is in the
    shipped VDF with the recorded class, parent and matrix, and is the first part a depth-first
    search on name[5:8] reaches (the engine's lookup: BZ1.5 all_decompiled.c 187157-187191; a
    second part with the same suffix would shadow it). Returns the number of receipts checked."""
    base = os.path.join(ROOT, "References", "Hardpoints")
    if not os.path.isdir(base):
        return 0
    checked = 0
    for f in sorted(os.listdir(base)):
        if not f.endswith(".json"):
            continue
        r = json.load(open(os.path.join(base, f)))
        name = f[:-5] + ".vdf"
        path = os.path.join(FIXES, name)
        if not os.path.exists(path):
            err(name, "hardpoint receipt but Assets/ModelFixes has no %s" % name)
            continue
        checked += 1
        prim = list(bzmodellibs.bwd2_serializer.VDFSerializer(io.BytesIO(open(path, "rb").read())).read().primary_objects())
        objs = {o.name: o for o in prim}
        kids = {}
        for o in prim:
            kids.setdefault(o.parent_name() if o.parent_name() in objs and o.parent_name() != o.name else None, []).append(o.name)

        def first(suffix, at=None):
            for n in kids.get(at, []):
                if n[5:8].upper() == suffix:
                    return n
                hit = first(suffix, n)
                if hit:
                    return hit
            return None

        for p in r.get("parts") or []:
            if p.get("owner") != p["parent"]:
                err(name, "%s is parented to %s, but its weapon geometry belongs to %s" % (p["name"], p["parent"], p.get("owner")))
            o = objs.get(p["name"])
            if o is None:
                err(name, "recorded hardpoint %s missing" % p["name"])
                continue
            if o.class_id != p["klass"] or o.parent_name() != p["parent"]:
                err(name, "%s is class %d under %s, recorded %d under %s" % (p["name"], o.class_id, o.parent_name(), p["klass"], p["parent"]))
            t = o.transform
            have = (t.rx, t.ry, t.rz, t.ux, t.uy, t.uz, t.fx, t.fy, t.fz, t.px, t.py, t.pz)
            if max(abs(a - b) for a, b in zip(have, p["matrix"])) > 1e-5:
                err(name, "%s matrix differs from the receipt" % p["name"])
            hit = first(p["name"][5:8].upper())
            if hit != p["name"]:
                err(name, "a name[5:8] search for %s finds %s" % (p["name"][5:8], hit))
    return checked


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--game", default=DEFAULT_GAME)
    args = ap.parse_args()
    if not bzmodellibs.require_or_skip("Test-UnitAnimSlots"):
        return
    A = load_audit()
    errors = []

    def err(name, msg):
        errors.append("%s: %s" % (name, msg))

    have_game = os.path.isdir(os.path.join(args.game, "BZ_ASSETS"))

    def check_bones(name, parts, moving):
        if not have_game:
            return
        counts = bones_with_vertices(args.game, name[:-4])
        if counts is None:
            err(name, "mesh/skeleton not found under --game")
            return
        for p in parts:
            hardpoint = p["name"][-3:-1].lower() in ("gs", "hp")
            if p["name"] not in counts:
                if p["name"] in moving:
                    err(name, "moving track %r names no skeleton bone" % p["name"])
                else:
                    print("note: %s track %r names no skeleton bone (static)" % (name, p["name"]))
            elif p["name"] in moving and counts[p["name"]] == 0 and not hardpoint:
                err(name, "moving track %r drives a bone with no vertices" % p["name"])

    for name, (gs1, el0, el1, start, carry) in TUGS.items():
        path = os.path.join(FIXES, name)
        if not os.path.exists(path):
            err(name, "missing from Assets/ModelFixes")
            continue
        els, parts = A.read_anim(path)
        el = {e["index"]: e for e in els}
        if any(not p["name"].strip() for p in parts):
            err(name, "blank-named track still present")
        if (el[0]["start"], el[0]["length"], el[0]["loop"]) != el0 + (1,) or                 (el[1]["start"], el[1]["length"], el[1]["loop"]) != el1 + (1,):
            err(name, "tug elements 0/1 are not %s %s" % (el0, el1))
        f0 = A.element_frames(el[0])
        if A.element_frames(el[1]) != f0[::-1]:
            err(name, "element 1 does not replay element 0 in reverse")
        moving = set()
        for p in parts:
            for kind, rot in (("rot", True), ("pos", False)):
                keys = p[kind]
                if not keys:
                    continue
                dist = (lambda a, b: math.degrees(A.qangle(a, b))) if rot else math.dist
                poses = [A.sample(keys, f, rot) for f in f0]
                if max(dist(poses[0], q) for q in poses) > (EPS_DEG if rot else EPS_M):
                    moving.add(p["name"])
        if moving != {gs1}:
            err(name, "pickup should move only %s, moves %s" % (gs1, sorted(moving)))
        g = next((p for p in parts if p["name"] == gs1), None)
        if g is not None:
            keys = {k[0]: k[1] for k in g["pos"]}
            gaps = [f for f in range(f0[0], f0[-1] + 1) if f not in keys]
            if gaps:
                err(name, "%s: no key on frames %s" % (gs1, gaps[:5]))
            p0, p1 = A.sample(g["pos"], f0[0], False), A.sample(g["pos"], f0[-1], False)
            if math.dist(p0, start) > 0.01:
                err(name, "%s starts at %s, expected the ground pickup spot %s" % (gs1, p0, start))
            if math.dist(p1, carry) > 0.01:
                err(name, "%s ends at %s, expected the carry pose %s" % (gs1, p1, carry))
            if have_game:
                skel = read_skeleton(args.game, name[:-4])
                bone = skel.get_bone_by_name(gs1) if skel is not None and skel.bone_name_exists(gs1) else None
                vdf = bzmodellibs.bwd2_serializer.VDFSerializer(io.BytesIO(open(path, "rb").read())).read()
                part = next(o for o in vdf.primary_objects(raw=True) if o.name == gs1)
                if bone is None:
                    err(name, "skeleton has no %s bone" % gs1)
                else:
                    at = (bone.position.x, bone.position.y, bone.position.z)
                    t = part.transform
                    rest = (t.px, t.py, t.pz)
                    if math.dist(at, rest) > EPS_M * 10:
                        err(name, "%s bone at %s, hardpoint rests at %s" % (gs1, at, rest))
                    if bone.parent is None or bone.parent.name != part.parent:
                        err(name, "%s bone parent %s, VDF parent %s" % (gs1, bone.parent and bone.parent.name, part.parent))
        check_bones(name, parts, moving)

    for name, (loop, movers) in FILES.items():
        path = os.path.join(FIXES, name)
        if not os.path.exists(path):
            err(name, "missing from Assets/ModelFixes")
            continue
        els, parts = A.read_anim(path)
        el = {e["index"]: e for e in els}
        if name == "bvrecy.vdf":
            low = [p["name"] for p in parts if p["name"].startswith("bre11") and p["name"][5:7].lower() in ("ge", "lg", "po", "sm")]
            if low:
                err(name, "names not matching the skeleton case: %s" % low)
        e0, e4 = el.get(0), el.get(4)
        if e4 is None:
            err(name, "no element 4")
            continue
        deploy_end = e0["start"] + e0["length"] - 1
        if e4["start"] != deploy_end or e4["length"] < 2:
            err(name, "element 4 %s does not start on the deploy end frame %d" % ((e4["start"], e4["length"]), deploy_end))
        if e4["loop"] != loop:
            err(name, "element 4 loop %d, expected %d" % (e4["loop"], loop))
        frames = A.element_frames(e4)
        first, last = frames[0], frames[-1]
        moving = set()
        for p in parts:
            for kind, rot in (("rot", True), ("pos", False), ("scl", False)):
                keys = p[kind]
                if not keys:
                    continue
                if keys[-1][0] < last:
                    err(name, "%s %s keys end at %d, before element 4's last frame %d" % (p["name"], kind, keys[-1][0], last))
                    continue
                dist = (lambda a, b: math.degrees(A.qangle(a, b))) if rot else math.dist
                eps = EPS_DEG if rot else EPS_M
                poses = [A.sample(keys, f, rot) for f in frames]
                if max(dist(poses[0], q) for q in poses) <= eps:
                    continue
                moving.add(p["name"])
                if dist(poses[0], poses[-1]) > eps:
                    err(name, "%s %s: last frame %d differs from first by %.4f" % (p["name"], kind, last, dist(poses[0], poses[-1])))
                have = {k[0] for k in keys}
                gaps = [f for f in frames if f not in have]
                if gaps:
                    err(name, "%s %s: no key on frames %s" % (p["name"], kind, gaps[:5]))
                if first not in have:
                    err(name, "%s %s: no key on the deploy end frame %d" % (p["name"], kind, first))
        if moving != movers:
            err(name, "element 4 must move exactly %s (all else holds the deploy end pose), moves %s"
                % (sorted(movers), sorted(moving)))
        if name in ("avmuf.vdf", "bvmuf.vdf"):
            if (e0["start"], e0["length"]) != (0, 36) or (el[1]["start"], el[1]["length"]) != (35, -36) or (e4["start"], e4["length"]) != (35, 40):
                err(name, "deploy/idle elements changed from stock")
        check_bones(name, parts, moving)

    audit_args = argparse.Namespace(seam_deg=0.5, seam_m=0.01, vel_deg=1.5, vel_m=0.05, jump_deg=4.0, jump_m=0.15,
                                    jump_ratio=3.0, sparse_deg=135.0)
    for name in list(FILES) + list(TUGS):
        path = os.path.join(FIXES, name)
        if os.path.exists(path):
            for x in A.audit_file(path, audit_args):
                if x["looping"] and x["kind"] in A.BLOCKING:
                    err(name, "audit %s el%d %s frame %d %.3f %s" % (x["kind"], x["element"], x["part"], x["frame"], x["magnitude"], x["unit"]))

    for path, part in ((os.path.join(FIXES, "cvartl.vdf"), "CAR11POV"), (os.path.join(ROOT, "Assets", "Models", "avmru.vdf"), "bng11pov"), (os.path.join(ROOT, "Assets", "Models", "bvmru.vdf"), "bng11pov")):
        pov = [o for o in bzmodellibs.bwd2_serializer.VDFSerializer(io.BytesIO(open(path, "rb").read())).read().all_geo_objects(raw=True) if o.name == part]
        if not pov or any(math.dist(o.transform.to_rufp_xyz()[:9], (1, 0, 0, 0, 1, 0, 0, 0, 1)) > 1e-6 for o in pov):
            err(os.path.basename(path), "camera part %s is not level: the cabin would be drawn turned" % part)

    flame_files = check_flames(err)
    hardpoint_files = check_hardpoints(err)

    if not have_game:
        print("note: no Redux install at %s; skeleton/vertex checks skipped" % args.game)
    for e in errors:
        print("FAIL", e)
    print("%d files, %d with flame parts, %d hardpoint receipts, %d failures"
          % (len(FILES) + len(TUGS), flame_files, hardpoint_files, len(errors)))
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
