"""Verify the Black Dog, CCA (Soviet), and CRA (Chinese) pilot FP rigs
(`bspilo_fp`, `sspilo_fp`, `cspilo_fp`) and their user ODF presentation keys."""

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
        self.assertEqual(skel.get_bone_by_name("fp_kick").parent.name, "fp_carry")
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
            self.assertLess(min(kf.translation.z for kf in by_b["fp_kick"].keyframe_list), -0.02)
            self.assertGreater(max_rotation_angle_deg(by_b["fp_kick"]), 1.8)
            for req in ("cr_barrel", "cr_bolt", "fa_bspLever", "cr_trigger", "Bip01_R_Finger11"):
                self.assertIn(req, by_b, f"bspilo_fp {clip} missing {req}")
        self.assertIn("Bip01_L_Hand", {t.target_bone.name for t in skel.animation_map["crRecoilSniper"].tracks()})

        empty_by_b = {t.target_bone.name: t for t in skel.animation_map["crSniperEmpty"].tracks()}
        self.assertIn("fa_bspLever", empty_by_b)
        self.assertIn("cr_bolt", empty_by_b)

        # 4. Unique two-handed tactical inspect: laser test-pulse (off at start/end, on mid-clip),
        #    dial check, bolt/lever press-check, and clean return to zero
        insp = {t.target_bone.name: t for t in skel.animation_map["inspect"].tracks()}
        for req in ("fp_carry", "cr_laser", "cr_dial", "fa_bspLever", "cr_bolt", "Bip01_L_Hand", "Bip01_R_Finger1"):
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
        self.assertGreater(max_rotation_angle_deg(insp["cr_dial"]), 30.0)

    def test_sspilo_and_cspilo_hierarchy_arms_and_clips(self) -> None:
        for prefix, expected_subs, expected_mats in (
            ("sspilo", 4, ["sspilo2", "scope", "sspilo2", "sspilo2"]),
            ("cspilo", 3, ["cspilo2", "scope", "cspilo2"]),
        ):
            with self.subTest(pilot=prefix):
                skel, mesh, h2n = self.rigs[prefix]
                skel.verify()
                self.assertEqual(skel.blendmode, 1)
                gun_root = f"{prefix[:3]}21mg1"
                self.assertEqual(skel.get_bone_by_name("fp_kick").parent.name, "fp_carry")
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
                    self.assertLess(min(kf.translation.z for kf in kick.keyframe_list), -0.02)
                    self.assertGreater(max_rotation_angle_deg(kick), 2.0)

                # sspilo preserves its 16 custom animated scope shroud tracks in stand2Kneel
                if prefix == "sspilo":
                    s2k_bones = {t.target_bone.name for t in skel.animation_map["stand2Kneel"].tracks()}
                    self.assertIn("fa_sspCapRear", s2k_bones)
                    self.assertIn("fa_sspCapFront", s2k_bones)
                    self.assertIn("fa_sspFin00", s2k_bones)
                    self.assertIn("fa_sspObjective", s2k_bones)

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
                with (MODEL_FIXES / f"{prefix}_fp.skeleton").open("rb") as fh:
                    skel = SkeletonSerializer(fh, ogre_space=True).read()
                with (MODEL_FIXES / f"{prefix}_fp.mesh").open("rb") as fh:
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
                text = (ROOT / "ODF" / odf_name).read_text(encoding="utf-8", errors="replace")
                person = text.split("[PersonClass]", 1)[1]
                for needle in odf_needles:
                    self.assertIn(needle, person)


if __name__ == "__main__":
    unittest.main()
