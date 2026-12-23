"""Verify the Black Dog, CCA (Soviet), and CRA (Chinese) pilot FP rigs
(`bspilo_fp`, `sspilo_fp`, `cspilo_fp`) and their user ODF presentation keys."""

from __future__ import annotations

import math
import re
import sys
import unittest
from collections import defaultdict
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

MeshSerializer = bzmodellibs.ogremesh_serializer.MeshSerializer
SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer
from bzrmodelporter.spacial import Quaternion, Vector3  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parent))
from pilot_fp_rig import compute_bind_world_mats, extract_positions, quat_to_mat  # noqa: E402

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"
PROTOTYPES = ROOT / "References" / "PilotPrototypes"

COMMON_CLIPS = (
    "idle",
    "idleParachute",
    "landParachute",
    "jump",
    "runForward",
    "runBackward",
    "runLeft",
    "runRight",
    "walkForward",
    "walkBackward",
    "walkLeft",
    "walkRight",
    "stand2Kneel",
    "fireRecoilSniper",
    "kneel2stand",
    "death1",
    "death2",
    "Take_001",
    "crRecoilPlasma",
    "crRecoilSniper",
    "crSniperEmpty",
    "inspect",
)


def max_rotation_angle_deg(track) -> float:
    kfs = track.keyframe_list
    if not kfs:
        return 0.0
    return max(
        math.degrees(2.0 * math.acos(max(-1.0, min(1.0, abs(kf.rotation.w)))))
        for kf in kfs
    )


class PilotFPRolloutTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.rigs = {}
        for prefix in ("bspilo", "sspilo", "cspilo"):
            with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                skel = SkeletonSerializer(fh, ogre_space=True).read()
            with (MODEL_FIXES / f"{prefix}_fp.mesh").open("rb") as fh:
                mesh = MeshSerializer(fh, ogre_space=True).read()
            cls.rigs[prefix] = (skel, mesh, {b.handle: b.name for b in skel.bones()})

    def test_bspilo_hierarchy_laser_and_clips(self) -> None:
        skel, mesh, h2n = self.rigs["bspilo"]
        skel.verify()
        self.assertEqual(skel.blendmode, 1, "bspilo_fp.skeleton must use ANIMBLEND_CUMULATIVE")
        self.assertEqual(skel.get_bone_by_name("fp_kick").parent.name, "fp_proc")
        self.assertEqual(skel.get_bone_by_name("bsp21mg1").parent.name, "fp_kick")
        self.assertEqual(skel.get_bone_by_name("fp_arms_root").parent.name, "fp_kick")
        self.assertEqual(skel.get_bone_by_name("cr_laser").parent.name, "cr_barrel")

        subs = list(mesh.submeshes())
        self.assertEqual(len(subs), 4)
        self.assertEqual([sm.material_name for sm in subs], ["bspilo2", "scope", "fa_bspilo_arm_fp", "fa_bspilo_laser"])

        arm_weighted = defaultdict(int)
        for ba in subs[2].bone_assignments():
            arm_weighted[h2n[ba.bone_index]] += 1
        for side in ("L", "R"):
            for seg in ("UpperArm", "Forearm", "Hand"):
                self.assertGreater(arm_weighted[f"Bip01_{side}_{seg}"], 0)

        for clip in COMMON_CLIPS + ("idleEject",):
            self.assertIn(clip, skel.animation_map, f"bspilo_fp missing clip {clip}")

        # Verify laser beam turns off in idle and scales to 1000 in fireRecoilSniper
        idle_laser = {t.target_bone.name: t for t in skel.animation_map["idle"].tracks()}["cr_laser"]
        snipe_laser = {t.target_bone.name: t for t in skel.animation_map["fireRecoilSniper"].tracks()}["cr_laser"]
        self.assertAlmostEqual(idle_laser.keyframe_list[0].scale.z, 1.0, places=3)
        self.assertGreater(snipe_laser.keyframe_list[0].scale.z, 500.0)

        # Verify additive recoil & empty clips never touch fp_carry or cr_laser
        for clip in ("crRecoilPlasma", "crRecoilSniper", "crSniperEmpty"):
            by_b = {t.target_bone.name: t for t in skel.animation_map[clip].tracks()}
            self.assertNotIn("fp_carry", by_b)
            self.assertNotIn("cr_laser", by_b)

    def test_bspilo_unique_animation_suite(self) -> None:
        skel, _, _ = self.rigs["bspilo"]
        with (MODEL_FIXES / "aspilo_fp.skeleton").open("rb") as fh:
            asp_skel = SkeletonSerializer(fh, ogre_space=True).read()

        # 1. Tactical carry stance is distinct from NSDF aspilo_fp
        bs_idle_carry = {t.target_bone.name: t for t in skel.animation_map["idle"].tracks()}["fp_carry"]
        as_idle_carry = {t.target_bone.name: t for t in asp_skel.animation_map["idle"].tracks()}["fp_carry"]
        bt0, at0 = bs_idle_carry.keyframe_list[0].translation, as_idle_carry.keyframe_list[0].translation
        dist = math.sqrt((bt0.x - at0.x) ** 2 + (bt0.y - at0.y) ** 2 + (bt0.z - at0.z) ** 2)
        self.assertGreater(dist, 0.015, "bspilo_fp idle carry should be distinct from aspilo_fp")

        # 2. Sniper transition arms dial -> laser ON -> lever pull, and kneel2stand reverses cleanly
        s2k = {t.target_bone.name: t for t in skel.animation_map["stand2Kneel"].tracks()}
        k2s = {t.target_bone.name: t for t in skel.animation_map["kneel2stand"].tracks()}
        self.assertAlmostEqual(s2k["cr_laser"].keyframe_list[0].scale.z, 1.0, places=3)
        self.assertGreater(s2k["cr_laser"].keyframe_list[-1].scale.z, 500.0)
        self.assertGreater(max_rotation_angle_deg(s2k["cr_dial"]), 80.0)
        self.assertGreater(k2s["cr_laser"].keyframe_list[0].scale.z, 500.0)
        self.assertAlmostEqual(k2s["cr_laser"].keyframe_list[-1].scale.z, 1.0, places=3)

        # 3. Additive plasma & sniper recoil impulses + empty bolt/lever lock
        for clip in ("crRecoilPlasma", "crRecoilSniper"):
            by_b = {t.target_bone.name: t for t in skel.animation_map[clip].tracks()}
            self.assertLess(min(kf.translation.z for kf in by_b["fp_kick"].keyframe_list), -0.010)  # KICK_SHARE of the full kick
            self.assertGreater(max_rotation_angle_deg(by_b["fp_kick"]), 0.7)
            for req in ("cr_barrel", "cr_bolt", "fa_bspLever", "cr_trigger", "Bip01_R_Finger11"):
                self.assertIn(req, by_b, f"bspilo_fp {clip} missing {req}")
        self.assertIn("Bip01_L_Hand", {t.target_bone.name for t in skel.animation_map["crRecoilSniper"].tracks()})

        empty_by_b = {t.target_bone.name: t for t in skel.animation_map["crSniperEmpty"].tracks()}
        self.assertIn("fa_bspLever", empty_by_b)
        self.assertIn("cr_bolt", empty_by_b)

        # 4. Unique two-handed tactical inspect: laser test-pulse (off at start/end, on mid-clip),
        #    bolt/lever press-check, and clean return to zero
        insp = {t.target_bone.name: t for t in skel.animation_map["inspect"].tracks()}
        for req in ("fp_carry", "cr_laser", "fa_bspLever", "cr_bolt", "Bip01_L_Hand", "Bip01_R_Finger1"):
            self.assertIn(req, insp, f"bspilo_fp inspect missing {req}")
        laser_scales = [kf.scale.z for kf in insp["cr_laser"].keyframe_list]
        self.assertAlmostEqual(laser_scales[0], 1.0, places=3)
        self.assertAlmostEqual(laser_scales[-1], 1.0, places=3)
        self.assertGreater(max(laser_scales), 500.0, "bspilo_fp inspect should test-pulse the laser emitter")
        bolt_kfs = insp["cr_bolt"].keyframe_list
        self.assertAlmostEqual(bolt_kfs[0].translation.z, 0.0, places=4)
        self.assertAlmostEqual(bolt_kfs[-1].translation.z, 0.0, places=4)
        self.assertGreater(
            max(math.sqrt(kf.translation.x**2 + kf.translation.y**2 + kf.translation.z**2) for kf in bolt_kfs),
            0.015,
            "bspilo_fp inspect should perform a visible bolt press-check",
        )

    def test_sspilo_hierarchy_arms_and_clips(self) -> None:
        for prefix, expected_subs, expected_mats in (
            ("sspilo", 4, ["sspilo2", "scope", "sspilo2", "cr_sspilo_arm_fp"]),
        ):
            with self.subTest(pilot=prefix):
                skel, mesh, h2n = self.rigs[prefix]
                skel.verify()
                self.assertEqual(skel.blendmode, 1)
                gun_root = f"{prefix[:3]}21mg1"
                self.assertEqual(skel.get_bone_by_name("fp_kick").parent.name, "fp_proc")
                self.assertEqual(skel.get_bone_by_name(gun_root).parent.name, "fp_kick")
                self.assertEqual(skel.get_bone_by_name("fp_arms_root").parent.name, "fp_kick")
                for part in ("cr_barrel", "cr_muzzle", "cr_scope"):
                    self.assertEqual(skel.get_bone_by_name(part).parent.name, gun_root)

                subs = list(mesh.submeshes())
                self.assertEqual(len(subs), expected_subs)
                self.assertEqual([sm.material_name for sm in subs], expected_mats)

                arm_sm = subs[-1]
                arm_weighted = defaultdict(int)
                for ba in arm_sm.bone_assignments():
                    arm_weighted[h2n[ba.bone_index]] += 1
                for side in ("L", "R"):
                    for seg in ("UpperArm", "Forearm", "Hand"):
                        self.assertGreater(arm_weighted[f"Bip01_{side}_{seg}"], 0)

                for clip in COMMON_CLIPS + ("idleElect", "idleEject"):
                    self.assertIn(clip, skel.animation_map, f"{prefix}_fp missing clip {clip}")

                # Additive recoil & empty clips
                for clip in ("crRecoilPlasma", "crRecoilSniper", "crSniperEmpty"):
                    by_b = {t.target_bone.name: t for t in skel.animation_map[clip].tracks()}
                    self.assertNotIn("fp_carry", by_b)
                    self.assertIn("cr_barrel", by_b)
                    self.assertIn("cr_muzzle", by_b)

                # Recoil kicks backward (-Z) and pitches up (-X)
                for clip in ("crRecoilPlasma", "crRecoilSniper"):
                    kick = {t.target_bone.name: t for t in skel.animation_map[clip].tracks()}["fp_kick"]
                    self.assertLess(min(kf.translation.z for kf in kick.keyframe_list), -0.010)  # KICK_SHARE of the full kick
                    self.assertGreater(max_rotation_angle_deg(kick), 0.7)

                # sspilo preserves its 16 custom animated scope shroud tracks in stand2Kneel
                if prefix == "sspilo":
                    s2k_bones = {t.target_bone.name for t in skel.animation_map["stand2Kneel"].tracks()}
                    self.assertIn("fa_sspCapRear", s2k_bones)
                    self.assertIn("fa_sspCapFront", s2k_bones)
                    self.assertIn("fa_sspFin00", s2k_bones)
                    self.assertIn("fa_sspObjective", s2k_bones)

    def test_sspilo_and_cspilo_have_fingers(self) -> None:
        for prefix, arm_subs in (("sspilo", [3]), ("cspilo", [2])):
            with self.subTest(pilot=prefix):
                skel, mesh, h2n = self.rigs[prefix]
                subs = list(mesh.submeshes())
                weighted = {h2n[ba.bone_index] for i in arm_subs for ba in subs[i].bone_assignments()}
                idle = {t.target_bone.name for t in skel.animation_map["idle"].tracks()}
                for side in ("L", "R"):
                    for finger in range(5):
                        self.assertIn(f"Bip01_{side}_Finger{finger}1", weighted)
                        self.assertIn(f"Bip01_{side}_Finger{finger}1", idle)

    def test_cspilo_rifle_handle_and_scope(self) -> None:
        skel, mesh, h2n = self.rigs["cspilo"]
        self.assertEqual(skel.blendmode, 1)
        self.assertEqual(skel.get_bone_by_name("csp21mg1").parent.name, "fp_kick")
        subs = list(mesh.submeshes())
        self.assertEqual(
            [sm.material_name for sm in subs],
            ["cra_pilot_gun", "scope", "cra_pilot_body_fp", "cra_pilot_limbs_fp"],
        )
        gun = {h2n[ba.bone_index] for ba in subs[0].bone_assignments()}
        self.assertEqual(gun, {"csp21mg1", "cr_barrel", "cr_bolt", "cr_scope", "cr_trigger", "fa_bspLever"})
        for clip in COMMON_CLIPS + ("idleEject",):
            self.assertIn(clip, skel.animation_map, f"cspilo_fp missing clip {clip}")
        s2k = {t.target_bone.name: t for t in skel.animation_map["stand2Kneel"].tracks()}

        def travel(name):
            kfs = s2k[name].keyframe_list if name in s2k else []
            return max((math.sqrt(k.translation.x**2 + k.translation.y**2 + k.translation.z**2) for k in kfs), default=0.0)

        self.assertGreater(travel("fa_bspLever"), 0.06, "the charging handle is racked")
        # Sliding the scope forward puts the lens behind the rifle's mount.
        self.assertLess(travel("cr_scope"), 1e-6)

    def test_new_pilot_materials_exist(self) -> None:
        defined = set()
        for path in (ROOT / "Materials").glob("*.material"):
            defined |= set(re.findall(r"^material\s+(\S+)", path.read_text(encoding="utf-8", errors="replace"), re.M))
        for name in ("cspilo.mesh", "cspilo_fp.mesh", "sspilo_fp.mesh"):
            with (MODEL_FIXES / name).open("rb") as fh:
                for sm in MeshSerializer(fh, ogre_space=True).read().submeshes():
                    if sm.material_name != "scope":  # the engine creates this one
                        self.assertIn(sm.material_name, defined, name)
        self.assertTrue({"cra_pilot_body_tm", "cra_pilot_limbs_tm"} <= defined)

    def test_pilot_user_odfs_wired(self) -> None:
        for odf_name in (
            "bsuser.odf",
            "ssuser.odf",
            "ssusera.odf",
            "ssuserb.odf",
            "ssuserc.odf",
            "csuser.odf",
            "csusera.odf",
            "csuserb.odf",
        ):
            with self.subTest(odf=odf_name):
                text = (ROOT / "ODF" / odf_name).read_text(encoding="utf-8", errors="replace")
                person = text.split("[PersonClass]", 1)[1]
                self.assertIn('flashOffset1 = "0 0 0"', person)
                self.assertIn('recoilAnimation1 = "crRecoilPlasma"', person)
                self.assertIn("recoilCockpit1 = 1", person)
                self.assertIn('flashOffset2 = "0 0 0"', person)
                self.assertIn('recoilAnimation2 = "crRecoilSniper"', person)
                self.assertIn("recoilCockpit2 = 1", person)
                self.assertIn('emptyAnimation2 = "crSniperEmpty"', person)
                self.assertIn('inspectAnimation = "inspect"', person)

    def test_motion_bone_draw_clips_and_stacking(self) -> None:
        """What the game plays is idle or a run clip plus our clip, never our clip alone."""
        for prefix in ("aspilo", "bspilo", "sspilo", "cspilo"):
            with self.subTest(pilot=prefix):
                with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                    skel = SkeletonSerializer(fh, ogre_space=True).read()
                chain = []
                bone = skel.get_bone_by_name("fp_kick")
                while bone is not None:
                    chain.append(bone.name)
                    bone = bone.parent
                self.assertEqual(chain, ["fp_kick", "fp_proc", "fp_proc_pivot", "fp_carry"])
                rest = skel.get_bone_by_name("fp_proc")
                self.assertEqual((rest.position.x, rest.position.y, rest.position.z), (0.0, 0.0, 0.0))
                keyed = {n: {t.target_bone.name for t in a.tracks()} for n, a in skel.animation_map.items()}
                for name, bones in keyed.items():
                    self.assertFalse({"fp_proc", "fp_proc_pivot"} & bones, f"{name} keys the procedural bone")
                for name in ("crDrawPlasma", "crDrawSniper"):
                    for run in ("idle", "runForward", "runBackward", "runLeft", "runRight"):
                        self.assertFalse(keyed[name] & keyed[run], f"{name} and {run} key the same bone")
                # Overlays start and end adding nothing: no pop, and no pose applied twice over idle.
                for name in ("crDrawPlasma", "crDrawSniper", "inspect"):
                    for track in skel.animation_map[name].tracks():
                        for kf in (track.keyframe_list[0], track.keyframe_list[-1]):
                            t = kf.translation
                            self.assertLess(math.hypot(t.x, t.y, t.z), 1e-3, f"{name} {track.target_bone.name}")
                            self.assertGreater(abs(kf.rotation.w), 0.9999, f"{name} {track.target_bone.name}")

    def test_rifle_points_where_the_shots_go(self) -> None:
        """Shots leave straight along the view, so the standing rifle must too."""
        limits = {"idle": (1.5, 2.5), "walkForward": (3.0, 4.0), "runForward": (4.0, 6.5),
                  "runBackward": (4.0, 6.5), "runLeft": (4.0, 6.5), "runRight": (4.0, 6.5)}
        for prefix in ("aspilo", "bspilo", "sspilo", "cspilo"):
            with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                skel = SkeletonSerializer(fh, ogre_space=True).read()
            for clip, (max_yaw, max_pitch) in limits.items():
                track = {t.target_bone.name: t for t in skel.animation_map[clip].tracks()}["fp_carry"]
                for kf in track.keyframe_list:
                    q = kf.rotation
                    # The barrel runs along +Z in the bind pose, as the view does.
                    fx = 2.0 * (q.x * q.z + q.w * q.y)
                    fy = 2.0 * (q.y * q.z - q.w * q.x)
                    fz = 1.0 - 2.0 * (q.x * q.x + q.y * q.y)
                    yaw = abs(math.degrees(math.atan2(fx, fz)))
                    pitch = abs(math.degrees(math.asin(max(-1.0, min(1.0, fy)))))
                    self.assertLess(yaw, max_yaw, f"{prefix} {clip}: rifle points sideways")
                    self.assertLess(pitch, max_pitch, f"{prefix} {clip}: rifle points up or down")

    def test_left_sleeve_opening_stays_out_of_view(self) -> None:
        """The cut end of the left sleeve must stay off screen at FOV 100, 16:9."""
        tan_y = 0.75 * math.tan(math.radians(50.0))
        tan_x = tan_y * 16.0 / 9.0
        for prefix in ("aspilo", "bspilo", "sspilo", "cspilo"):
            with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                skel = SkeletonSerializer(fh, ogre_space=True).read()
            with (MODEL_FIXES / f"{prefix}_fp.mesh").open("rb") as fh:
                mesh = MeshSerializer(fh, ogre_space=True).read()
            names = {b.handle: b.name for b in skel.bones()}
            bind = compute_bind_world_mats(skel)
            sleeve = next(handle for handle, name in names.items() if name == "Bip01_L_UpperArm")
            # Joined across submeshes, so a seam between two sleeve parts is no opening.
            edges = defaultdict(int)
            for sm in mesh.submeshes():
                on_arm = {a.vertex_index for a in sm.bone_assignments() if a.bone_index == sleeve and a.weight > 0.5}
                if not on_arm:
                    continue
                pos = extract_positions(sm.vertex_data)
                spot = [tuple(np.round(q, 4)) for q in pos]
                for f in np.array(sm.get_index_array()).reshape(-1, 3):
                    for a, b in ((f[0], f[1]), (f[1], f[2]), (f[2], f[0])):
                        if a in on_arm and b in on_arm:
                            edges[tuple(sorted((spot[a], spot[b])))] += 1
            rim = [q for edge, uses in edges.items() if uses == 1 for q in edge]
            local = np.linalg.inv(bind["Bip01_L_UpperArm"]) @ np.c_[np.array(rim), np.ones(len(rim))].T
            # Only the shoulder half: the CRA sleeve pieces also overlap at the elbow.
            elbow = (np.linalg.inv(bind["Bip01_L_UpperArm"]) @ bind["Bip01_L_Forearm"])[:3, 3]
            local = local[:, elbow @ local[:3] < 0.5 * (elbow @ elbow)]
            self.assertGreater(local.shape[1], 10, prefix)
            clips = {n: {t.target_bone.name: t.keyframe_list for t in a.tracks()} for n, a in skel.animation_map.items()}
            pov = next(b.name for b in skel.bones() if b.name[5:8].lower() == "pov")
            for name in ("idle", "runForward", "runBackward", "runLeft", "runRight", "stand2Kneel",
                         "fireRecoilSniper", "kneel2stand", "crDrawPlasma", "crDrawSniper"):
                layers = [clips["idle"]] * name.startswith("cr") + [clips[name]]
                for i in range(max(len(k) for k in clips[name].values())):

                    def world(bone):
                        m = np.eye(4)
                        m[:3, :3] = quat_to_mat(bone.orientation)
                        m[:3, 3] = (bone.position.x, bone.position.y, bone.position.z)
                        for n, tracks in enumerate(layers):
                            if bone.name in tracks:
                                kfs = tracks[bone.name]
                                k = kfs[min(i, len(kfs) - 1) if n == len(layers) - 1 else 0]
                                m[:3, 3] += (k.translation.x, k.translation.y, k.translation.z)
                                m[:3, :3] = m[:3, :3] @ quat_to_mat(k.rotation)
                        return world(bone.parent) @ m if bone.parent else m

                    at = (np.linalg.inv(world(skel.get_bone_by_name(pov)))
                          @ world(skel.get_bone_by_name("Bip01_L_UpperArm")) @ local)
                    x, y, z = at[:3]
                    seen = (z > 0.08) & (np.abs(x) < z * tan_x) & (np.abs(y) < z * tan_y)
                    with self.subTest(pilot=prefix, clip=name, key=i):
                        self.assertEqual(int(seen.sum()), 0, "open sleeve end on screen")

    def test_forearms_do_not_wring_the_sleeve(self) -> None:
        """The elbow only bends: no clip rolls a forearm against its upper arm."""
        for prefix in ("aspilo", "bspilo", "sspilo", "cspilo"):
            with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                skel = SkeletonSerializer(fh, ogre_space=True).read()
            clips = {n: {t.target_bone.name: t.keyframe_list for t in a.tracks()} for n, a in skel.animation_map.items()}
            for name in COMMON_CLIPS + ("crDrawPlasma", "crDrawSniper"):
                # These play on top of idle.
                over_idle = name == "inspect" or name.startswith("cr")
                for side in ("L", "R"):
                    fore = f"Bip01_{side}_Forearm"
                    if fore not in clips[name]:
                        continue
                    base = quat_to_mat(clips["idle"][fore][0].rotation) if over_idle else np.eye(3)
                    # In the upper arm's frame, where a plain bend has no roll.
                    bind = quat_to_mat(skel.get_bone_by_name(fore).orientation)
                    rolls = []
                    for key in clips[name][fore]:
                        r = bind @ base @ quat_to_mat(key.rotation) @ bind.T
                        w, x = 1.0 + float(np.trace(r)), float(r[2, 1] - r[1, 2])
                        rolls.append(abs(math.degrees(2.0 * math.atan2(abs(x), w))))
                    with self.subTest(pilot=prefix, clip=name, side=side):
                        self.assertLess(max(rolls), 10.0, "forearm rolled against the upper arm")

    def test_right_hand_keeps_the_grip(self) -> None:
        """No clip may move the right hand or its fingers off the pistol grip."""

        def place(q, t):
            w, x, y, z = q.w, q.x, q.y, q.z
            return np.array(
                [
                    [1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y), t.x],
                    [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x), t.y],
                    [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y), t.z],
                    [0.0, 0.0, 0.0, 1.0],
                ]
            )

        def halfway(a, b):
            qa, qb = (np.array([k.rotation.w, k.rotation.x, k.rotation.y, k.rotation.z]) for k in (a, b))
            q = qa + (qb if qa @ qb >= 0.0 else -qb)
            t = (np.array([a.translation.x, a.translation.y, a.translation.z])
                 + np.array([b.translation.x, b.translation.y, b.translation.z])) / 2.0
            return place(Quaternion(*(q / np.linalg.norm(q))), Vector3(*t))

        for prefix in ("aspilo", "bspilo", "sspilo", "cspilo"):
            with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                skel = SkeletonSerializer(fh, ogre_space=True).read()
            hand = [b.name for b in skel.bones() if re.match(r"Bip01_R_(Hand|Finger)", b.name)]
            self.assertGreaterEqual(len(hand), 6, prefix)

            def on_rifle(layers):
                """Right-hand bones in the rifle's space for (clip, key) layers; key 1.5 is halfway."""
                world = {}

                def solve(bone):
                    if bone.name not in world:
                        m = place(bone.orientation, bone.position)
                        for tracks, i in layers:
                            if bone.name in tracks:
                                kfs = tracks[bone.name]
                                step = place(kfs[0].rotation, kfs[0].translation)
                                if len(kfs) > 1:
                                    a, b = kfs[math.floor(i)], kfs[math.ceil(i)]
                                    step = halfway(a, b)
                                m[:3, 3] += step[:3, 3]
                                m[:3, :3] = m[:3, :3] @ step[:3, :3]
                        world[bone.name] = solve(bone.parent) @ m if bone.parent else m
                    return world[bone.name]

                rifle = np.linalg.inv(solve(skel.get_bone_by_name(f"{prefix[:1]}sp21mg1")))
                return np.array([rifle @ solve(skel.get_bone_by_name(n)) for n in hand])

            keys = {
                n: {t.target_bone.name: t.keyframe_list for t in a.tracks()} for n, a in skel.animation_map.items()
            }
            rest = on_rifle([(keys["idle"], 0)])
            for name, tracks in keys.items():
                overlay = name.startswith("cr") or name == "inspect"
                arm = [len(k) for b, k in tracks.items() if b.startswith("Bip01_R_")]
                for i in np.arange(0.0, max(arm, default=0) - 0.5, 0.5):
                    pose = on_rifle([(keys["idle"], 0)] * overlay + [(tracks, i)])
                    # The trigger finger pulls the trigger when a shot is fired and lies straight in inspect.
                    held = [not (name.startswith(("crRecoil", "inspect")) and "Finger1" in n) for n in hand]
                    with self.subTest(pilot=prefix, clip=name, key=i):
                        self.assertLess(np.abs(pose[held, :3, 3] - rest[held, :3, 3]).max(), 0.004)
                        self.assertLess(np.abs(pose[held, :3, :3] - rest[held, :3, :3]).max(), 0.04)

    def test_pilot_motion_keys_and_sound_timing(self) -> None:
        clips = {"recoilSound2": "crRecoilSniper", "drawSound1": "crDrawPlasma",
                 "drawSound2": "crDrawSniper", "inspectSound": "inspect"}
        seen = 0
        for path in sorted((ROOT / "ODF").glob("??user*.odf")):
            text = path.read_text(encoding="latin-1")
            if "PILOT SNIPER PRESENTATION" not in text:
                continue
            seen += 1
            with self.subTest(odf=path.name):
                keys = dict(re.findall(r'^(\w+)\s*=\s*"?([^"\r\n]*)"?', text.split("[PersonClass]", 1)[1], re.M))
                self.assertEqual(keys["motionBone"], "fp_proc")
                self.assertEqual(keys["drawAnimation1"], "crDrawPlasma")
                self.assertEqual(keys["drawAnimation2"], "crDrawSniper")
                self.assertEqual(len(keys["moveOffset"].split()), 3)
                for slot in "12":
                    self.assertEqual(len(keys["kickMotion" + slot].split()), 5)
                with (MODEL_FIXES / f"{path.name[:2]}pilo_fp.skeleton").open("rb") as fh:
                    skel = SkeletonSerializer(fh, ogre_space=True).read()
                for key, clip in clips.items():
                    for cue in filter(None, keys.get(key, "").split(",")):
                        delay = float((cue.split() + ["0"])[1])
                        self.assertLess(delay, skel.animation_map[clip].duration, f"{key} starts after {clip} ends")
        self.assertEqual(seen, 10)

    def test_nsdf_custom_prototypes_shotgun_and_rifle(self) -> None:
        base_fsm = (
            "idle",
            "idleEject",
            "idleParachute",
            "landParachute",
            "jump",
            "runForward",
            "runBackward",
            "runLeft",
            "runRight",
            "walkForward",
            "walkBackward",
            "walkLeft",
            "walkRight",
            "stand2Kneel",
            "fireRecoilSniper",
            "kneel2stand",
            "death1",
            "death2",
            "Take_001",
            "crRecoilSniper",
            "crSniperEmpty",
            "inspect",
        )
        cases = (
            (
                "aspilosg",
                "asusersg.odf",
                "cr_pump",
                ("crRecoilShotgun", "crReloadShotgunShell", "crShotgunEmpty", "crDrawShotgun"),
                (
                    'recoilAnimation1 = "crRecoilShotgun"',
                    'emptyAnimation1 = "crShotgunEmpty"',
                    'reloadAnimation1 = "crReloadShotgunShell"',
                    'drawAnimation1 = "crDrawShotgun"',
                    "weaponMaxAmmo1 = 6",
                    "weaponReloadTime1 = 0.55",
                    'weaponReloadMode1 = "shell"',
                    'inspectAnimation = "inspect"',
                ),
            ),
            (
                "aspiloar",
                "asuserar.odf",
                "cr_barrel",
                ("crRecoilRifle", "crReloadRifleMag", "crRifleEmpty", "crDrawRifle"),
                (
                    'recoilAnimation1 = "crRecoilRifle"',
                    'emptyAnimation1 = "crRifleEmpty"',
                    'reloadAnimation1 = "crReloadRifleMag"',
                    'drawAnimation1 = "crDrawRifle"',
                    "weaponMaxAmmo1 = 30",
                    "weaponReloadTime1 = 1.6",
                    'weaponReloadMode1 = "magazine"',
                    'inspectAnimation = "inspect"',
                ),
            ),
        )
        for prefix, odf_name, front_bone, custom_clips, odf_needles in cases:
            with self.subTest(prototype=prefix):
                with (PROTOTYPES / f"{prefix}_fp.skeleton").open("rb") as fh:
                    skel = SkeletonSerializer(fh, ogre_space=True).read()
                with (PROTOTYPES / f"{prefix}_fp.mesh").open("rb") as fh:
                    mesh = MeshSerializer(fh, ogre_space=True).read()
                skel.verify()
                self.assertEqual(skel.blendmode, 1)
                self.assertEqual(skel.get_bone_by_name("fp_kick").parent.name, "fp_carry")
                self.assertEqual(skel.get_bone_by_name("asp21mg1").parent.name, "fp_kick")
                self.assertEqual(skel.get_bone_by_name("fp_arms_root").parent.name, "fp_kick")
                self.assertEqual(skel.get_bone_by_name(front_bone).parent.name, "asp21mg1")
                self.assertEqual(skel.get_bone_by_name("cr_bolt").parent.name, "asp21mg1")

                subs = list(mesh.submeshes())
                self.assertEqual(len(subs), 3)
                h2n = {b.handle: b.name for b in skel.bones()}
                arm_weighted = defaultdict(int)
                for ba in subs[2].bone_assignments():
                    arm_weighted[h2n[ba.bone_index]] += 1
                for side in ("L", "R"):
                    for seg in ("UpperArm", "Forearm", "Hand"):
                        self.assertGreater(arm_weighted[f"Bip01_{side}_{seg}"], 0)

                for clip in base_fsm + custom_clips:
                    self.assertIn(clip, skel.animation_map, f"{prefix}_fp missing clip {clip}")

                recoil_clip, reload_clip, empty_clip, _draw_clip = custom_clips
                # Additive recoil & empty clips must never touch fp_carry
                for add_clip in (recoil_clip, empty_clip):
                    by_b = {t.target_bone.name: t for t in skel.animation_map[add_clip].tracks()}
                    self.assertNotIn("fp_carry", by_b)
                    self.assertIn("cr_bolt", by_b)

                # Reload clip animates both fp_carry and left arm
                rel_bones = {t.target_bone.name for t in skel.animation_map[reload_clip].tracks()}
                self.assertIn("fp_carry", rel_bones)
                self.assertIn("Bip01_L_Hand", rel_bones)

                # Verify prototype ODF keys
                text = (PROTOTYPES / odf_name).read_text(encoding="utf-8", errors="replace")
                person = text.split("[PersonClass]", 1)[1]
                for needle in odf_needles:
                    self.assertIn(needle, person)


if __name__ == "__main__":
    unittest.main()
