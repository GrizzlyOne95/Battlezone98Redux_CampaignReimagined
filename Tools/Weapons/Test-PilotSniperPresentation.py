"""Verify pilot first-person sniper recoil clips and [PersonClass] ODF keys."""

from __future__ import annotations

import math
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import bzmodellibs  # noqa: E402

SkeletonSerializer = bzmodellibs.ogreskeleton_serializer.SkeletonSerializer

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
                anim = skel.animation_map.get("fireRecoilSniper")
                self.assertIsNotNone(anim, f"{filename}: missing fireRecoilSniper")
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
                self.assertIn('recoilAnimation2 = "fireRecoilSniper"', person_section)
                self.assertIn("recoilCockpit2 = 1", person_section)
                self.assertIn("flashOffset2 =", person_section)
        self.assertGreaterEqual(checked, 4)


if __name__ == "__main__":
    unittest.main()
