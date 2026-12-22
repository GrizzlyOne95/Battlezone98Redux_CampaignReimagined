"""Verify the NSDF pilot true-FPS rig (`aspilo_fp.mesh`, `aspilo_fp.skeleton`, `asuser*.odf`)."""

from __future__ import annotations

import math
import sys
import unittest
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

MeshSerializer = bzmodellibs.ogremesh_serializer.MeshSerializer
SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer

MODEL_FIXES = ROOT / "Assets" / "ModelFixes"
ASPILO_FP_MESH = MODEL_FIXES / "aspilo_fp.mesh"
ASPILO_FP_SKEL = MODEL_FIXES / "aspilo_fp.skeleton"

EXPECTED_GUN_BONES = (
    "asp21mg1",
    "cr_barrel",
    "cr_bolt",
    "fa_aspLever",
    "cr_dial",
    "cr_trigger",
    "cr_scope",
)

EXPECTED_CLIPS = (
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
    "crRecoilPlasma",
    "crRecoilSniper",
    "crSniperEmpty",
    "inspect",
)


def max_translation_delta(track) -> float:
    kfs = track.keyframe_list
    if not kfs:
        return 0.0
    t0 = kfs[0].translation
    return max(
        math.sqrt(
            (kf.translation.x - t0.x) ** 2
            + (kf.translation.y - t0.y) ** 2
            + (kf.translation.z - t0.z) ** 2
        )
        for kf in kfs
    )


def max_rotation_angle_deg(track) -> float:
    kfs = track.keyframe_list
    if not kfs:
        return 0.0
    return max(
        math.degrees(2.0 * math.acos(max(-1.0, min(1.0, abs(kf.rotation.w)))))
        for kf in kfs
    )


class ASPiloFPRigTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        with ASPILO_FP_SKEL.open("rb") as fh:
            cls.skel = SkeletonSerializer(fh, ogre_space=True).read()
        with ASPILO_FP_MESH.open("rb") as fh:
            cls.mesh = MeshSerializer(fh, ogre_space=True).read()
        cls.handle_to_name = {b.handle: b.name for b in cls.skel.bones()}

    def test_skeleton_hierarchy_and_blendmode(self) -> None:
        self.skel.verify()
        self.assertEqual(self.skel.blendmode, 1, "aspilo_fp.skeleton must use ANIMBLEND_CUMULATIVE")

        fp_carry = self.skel.get_bone_by_name("fp_carry")
        fp_kick = self.skel.get_bone_by_name("fp_kick")
        gun = self.skel.get_bone_by_name("asp21mg1")
        arms_root = self.skel.get_bone_by_name("fp_arms_root")

        self.assertIsNotNone(fp_carry)
        self.assertIsNotNone(fp_kick)
        self.assertIsNotNone(gun)
        self.assertIsNotNone(arms_root)

        self.assertEqual(fp_kick.parent.name, "fp_proc")
        self.assertEqual(gun.parent.name, "fp_kick")
        self.assertEqual(arms_root.parent.name, "fp_kick")

        for part in EXPECTED_GUN_BONES[1:]:
            b = self.skel.get_bone_by_name(part)
            self.assertIsNotNone(b, f"Missing gun part bone: {part}")
            self.assertEqual(b.parent.name, "asp21mg1", f"{part} must parent under asp21mg1")

    def test_mesh_submeshes_and_weights(self) -> None:
        self.assertEqual(self.mesh.skeleton_name, "aspilo_fp.skeleton")
        subs = list(self.mesh.submeshes())
        self.assertEqual(len(subs), 3, "aspilo_fp.mesh must have 3 submeshes (gun, scope, arms)")
        self.assertEqual(subs[0].material_name, "aspilo2")
        self.assertEqual(subs[1].material_name, "scope")
        self.assertEqual(subs[2].material_name, "fa_aspilo_arm_fp")

        gun_weighted: dict[str, int] = defaultdict(int)
        for sm in subs[:2]:
            for ba in sm.bone_assignments():
                gun_weighted[self.handle_to_name[ba.bone_index]] += 1
        for bone_name in EXPECTED_GUN_BONES:
            self.assertGreater(
                gun_weighted[bone_name],
                0,
                f"Gun bone {bone_name} has no weighted vertices",
            )

        arm_weighted: dict[str, int] = defaultdict(int)
        for ba in subs[2].bone_assignments():
            arm_weighted[self.handle_to_name[ba.bone_index]] += 1
        for side in ("L", "R"):
            for seg in ("UpperArm", "Forearm", "Hand"):
                bname = f"Bip01_{side}_{seg}"
                self.assertGreater(
                    arm_weighted[bname],
                    0,
                    f"Arm bone {bname} has no weighted vertices",
                )

    def test_all_expected_clips_present(self) -> None:
        for clip in EXPECTED_CLIPS:
            self.assertIn(clip, self.skel.animation_map, f"Missing animation clip: {clip}")

    def test_additive_recoil_clips(self) -> None:
        for clip_name, required_parts, allow_l_arm, lever_dir in (
            (
                "crRecoilPlasma",
                ("fp_kick", "cr_barrel", "cr_bolt", "fa_aspLever", "cr_trigger", "Bip01_R_Finger11"),
                False,
                -1,
            ),
            (
                "crRecoilSniper",
                ("fp_kick", "cr_barrel", "cr_bolt", "fa_aspLever", "cr_trigger", "cr_scope", "Bip01_R_Finger11"),
                True,
                +1,
            ),
        ):
            with self.subTest(clip=clip_name):
                anim = self.skel.animation_map[clip_name]
                by_bone = {t.target_bone.name: t for t in anim.tracks()}
                # Additive clips must never override fp_carry or right IK arm chain
                self.assertNotIn("fp_carry", by_bone)
                self.assertNotIn("Bip01_R_UpperArm", by_bone)
                if not allow_l_arm:
                    self.assertNotIn("Bip01_L_UpperArm", by_bone)
                else:
                    self.assertIn("Bip01_L_UpperArm", by_bone)
                    for bname, tr in by_bone.items():
                        if bname.startswith("Bip01_L_"):
                            kfs = tr.keyframe_list
                            self.assertAlmostEqual(kfs[0].time, 0.0, places=4)
                            self.assertAlmostEqual(kfs[-1].time, anim.duration, places=4)
                            for kf in (kfs[0], kfs[-1]):
                                self.assertAlmostEqual(kf.translation.x, 0.0, places=4)
                                self.assertAlmostEqual(kf.translation.y, 0.0, places=4)
                                self.assertAlmostEqual(kf.translation.z, 0.0, places=4)
                                self.assertAlmostEqual(abs(kf.rotation.w), 1.0, places=4)
                for part in required_parts:
                    self.assertIn(part, by_bone, f"{clip_name}: missing track for {part}")
                    kfs = by_bone[part].keyframe_list
                    self.assertAlmostEqual(kfs[0].time, 0.0, places=4)
                    self.assertAlmostEqual(kfs[-1].time, anim.duration, places=4)
                    self.assertAlmostEqual(kfs[0].translation.x, 0.0, places=4)
                    self.assertAlmostEqual(kfs[0].translation.z, 0.0, places=4)
                    self.assertAlmostEqual(kfs[-1].translation.x, 0.0, places=4)
                    self.assertAlmostEqual(kfs[-1].translation.z, 0.0, places=4)
                # Kick backward (-Z in fp_carry world space) and pitch up (-X)
                kick_kfs = by_bone["fp_kick"].keyframe_list
                self.assertLess(min(kf.translation.z for kf in kick_kfs), -0.010)  # KICK_SHARE of the full kick
                self.assertGreater(max_rotation_angle_deg(by_bone["fp_kick"]), 0.7)
                # Moving gun parts are children of asp21mg1 (-90 deg Y), so rearward
                # along -Z_world is -X in parent space and sideways Z must stay 0.
                self.assertLess(min(kf.translation.x for kf in by_bone["cr_barrel"].keyframe_list), -0.02)
                self.assertLess(min(kf.translation.x for kf in by_bone["cr_bolt"].keyframe_list), -0.04)
                lever_kfs = by_bone["fa_aspLever"].keyframe_list
                self.assertLess(
                    max_rotation_angle_deg(by_bone["fa_aspLever"]),
                    1e-2,
                    f"{clip_name}/fa_aspLever must slide linearly with zero rotation",
                )
                if lever_dir < 0:
                    self.assertLess(min(kf.translation.x for kf in lever_kfs), -0.04)
                else:
                    self.assertGreater(max(kf.translation.x for kf in lever_kfs), 0.06)
                for gun_part in ("cr_barrel", "cr_bolt", "fa_aspLever", "cr_scope"):
                    if gun_part in by_bone:
                        max_sideways = max(
                            abs(kf.translation.z) for kf in by_bone[gun_part].keyframe_list
                        )
                        self.assertLess(
                            max_sideways,
                            1e-4,
                            f"{clip_name}/{gun_part}: sideways parent-Z translation {max_sideways:.5f}m causes barrel/part separation",
                        )

    def test_sniper_empty_clip(self) -> None:
        anim = self.skel.animation_map["crSniperEmpty"]
        by_bone = {t.target_bone.name: t for t in anim.tracks()}
        self.assertEqual(set(by_bone.keys()), {"fa_aspLever"})
        tr = by_bone["fa_aspLever"]
        self.assertLess(max_rotation_angle_deg(tr), 1e-2)
        for kf in tr.keyframe_list:
            self.assertGreater(kf.translation.x, 0.06)
            self.assertLess(abs(kf.translation.z), 1e-4)

    def test_non_sniper_carry_is_lower_than_sniper(self) -> None:
        idle_carry = {
            t.target_bone.name: t for t in self.skel.animation_map["idle"].tracks()
        }["fp_carry"]
        snipe_carry = {
            t.target_bone.name: t for t in self.skel.animation_map["fireRecoilSniper"].tracks()
        }["fp_carry"]
        idle_y = max(kf.translation.y for kf in idle_carry.keyframe_list)
        snipe_y = min(kf.translation.y for kf in snipe_carry.keyframe_list)
        self.assertLess(idle_y, 0.08, "idle carry must stay low so center view is unobstructed")
        self.assertGreater(
            snipe_y - idle_y,
            0.10,
            "sniper aim should raise the rifle noticeably above non-sniper carry",
        )

    def test_sniper_transition_and_hold_motion(self) -> None:
        for clip_name in ("stand2Kneel", "kneel2stand"):
            with self.subTest(clip=clip_name):
                by_bone = {t.target_bone.name: t for t in self.skel.animation_map[clip_name].tracks()}
                self.assertIn("fa_aspLever", by_bone)
                self.assertIn("cr_dial", by_bone)
                self.assertIn("cr_scope", by_bone)
                self.assertLess(
                    max_rotation_angle_deg(by_bone["fa_aspLever"]),
                    1e-2,
                    f"{clip_name}/fa_aspLever must translate linearly (telescope + slot slide) with zero rotation",
                )
                lever_kfs = by_bone["fa_aspLever"].keyframe_list
                dx_span = max(kf.translation.x for kf in lever_kfs) - min(kf.translation.x for kf in lever_kfs)
                dz_span = max(kf.translation.z for kf in lever_kfs) - min(kf.translation.z for kf in lever_kfs)
                self.assertGreater(dx_span, 0.06, f"{clip_name}/fa_aspLever must slide along carved slot (parent X)")
                self.assertGreater(dz_span, 0.04, f"{clip_name}/fa_aspLever must telescope in/out (parent Z)")
                self.assertGreater(max_rotation_angle_deg(by_bone["cr_dial"]), 20.0)
                self.assertGreater(max_translation_delta(by_bone["cr_scope"]), 0.005)

        hold_by_bone = {
            t.target_bone.name: t for t in self.skel.animation_map["fireRecoilSniper"].tracks()
        }
        self.assertGreater(len(hold_by_bone), 10)
        self.assertIn("fa_aspLever", hold_by_bone)
        self.assertIn("cr_dial", hold_by_bone)

    def test_nsdf_pilot_odfs_have_plasma_and_sniper_recoil(self) -> None:
        for odf_name in ("asuser.odf", "asusera.odf"):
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


if __name__ == "__main__":
    unittest.main()
