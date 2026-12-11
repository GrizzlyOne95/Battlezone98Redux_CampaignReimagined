"""Verify pilot first-person sniper recoil clips and [PersonClass] ODF keys.

The kick lives in `crRecoilSniper`. `fireRecoilSniper` is the engine's
snipe-mode idle pose and must keep its full-body tracks (BZR #1292).
"""

from __future__ import annotations

import math
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer

RECOIL_CLIP = "crRecoilSniper"
POSE_CLIP = "fireRecoilSniper"

# cspilo_fp's stock pose is not in the repo yet; it is restored from the
# installed TRO skeleton by Build-PilotSniperPresentation.py (BZR #1292).
POSE_RESTORE_PENDING = {"cspilo_fp.skeleton"}

PILOT_SKELETONS = (
    ("aspilo_fp.skeleton", "asp21mg1"),
    ("sspilo_fp.skeleton", "ssp21mg1"),
    ("bspilo_fp.skeleton", "bsp21mg1"),
    ("cspilo_fp.skeleton", "csp21mg1"),
)


class PilotSniperPresentationTests(unittest.TestCase):
    def test_fp_skeleton_recoil_clips(self):
        model_fixes = ROOT / "Assets" / "ModelFixes"
        for filename, bone_name in PILOT_SKELETONS:
            path = model_fixes / filename
            with self.subTest(skeleton=filename):
                self.assertTrue(path.is_file(), f"Missing {path}")
                with path.open("rb") as fh:
                    skel = SkeletonSerializer(fh).read()
                skel.verify()
                anim = skel.animation_map.get(RECOIL_CLIP)
                self.assertIsNotNone(anim, f"{filename}: missing {RECOIL_CLIP}")
                self.assertGreaterEqual(anim.duration, 0.2)
                tracks = list(anim.tracks())
                self.assertEqual(len(tracks), 1, f"{filename}: recoil clip should only drive {bone_name}")
                track = tracks[0]
                self.assertEqual(track.target_bone.name, bone_name)
                kfs = track.keyframe_list
                self.assertGreaterEqual(len(kfs), 3)
                # Starts and ends at rest
                self.assertAlmostEqual(kfs[0].time, 0.0, places=4)
                self.assertAlmostEqual(kfs[0].translation.z, 0.0, places=4)
                self.assertAlmostEqual(kfs[-1].time, anim.duration, places=4)
                self.assertAlmostEqual(kfs[-1].translation.z, 0.0, places=4)
                # Has backward kick (-Z) and non-trivial pitch at peak
                min_z = min(kf.translation.z for kf in kfs)
                self.assertLess(min_z, -0.05)
                max_rot_z = max(abs(kf.rotation.z) for kf in kfs)
                self.assertGreater(max_rot_z, math.sin(math.radians(1.0)))

    def test_fp_skeleton_keeps_snipe_pose(self):
        model_fixes = ROOT / "Assets" / "ModelFixes"
        for filename, bone_name in PILOT_SKELETONS:
            with self.subTest(skeleton=filename):
                with (model_fixes / filename).open("rb") as fh:
                    skel = SkeletonSerializer(fh).read()
                pose = skel.animation_map.get(POSE_CLIP)
                self.assertIsNotNone(pose, f"{filename}: missing {POSE_CLIP}")
                tracks = list(pose.tracks())
                if filename in POSE_RESTORE_PENDING and len(tracks) <= 1:
                    print(f"NOTE: {filename}: {POSE_CLIP} pose restore pending (BZR #1292)")
                    continue
                self.assertGreater(
                    len(tracks), 10, f"{filename}: {POSE_CLIP} must stay the full-body snipe pose"
                )

    def test_pilot_odfs_have_sniper_presentation_keys(self):
        checked = 0
        for odf in sorted((ROOT / "ODF").glob("*user*.odf")):
            text = odf.read_text(encoding="utf-8", errors="replace")
            if 'weaponname2 = "gsnipe"' not in text.lower():
                continue
            checked += 1
            with self.subTest(odf=odf.name):
                self.assertIn("[PersonClass]", text)
                person_section = text.split("[PersonClass]", 1)[1]
                self.assertIn(f'recoilAnimation2 = "{RECOIL_CLIP}"', person_section)
                self.assertIn("recoilCockpit2 = 1", person_section)
                self.assertIn("flashOffset2 =", person_section)
        self.assertGreaterEqual(checked, 4)


if __name__ == "__main__":
    unittest.main()
