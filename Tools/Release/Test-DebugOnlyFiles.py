"""The tester-only debug start cfg never ships (BZR #1321); run from repo root."""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import unittest

spec = spec_from_file_location(
    "campaign_validator", Path(__file__).resolve().parent.parent / "Validate-CampaignRepository.py"
)
validator = module_from_spec(spec)
spec.loader.exec_module(validator)
check = validator.check_debug_only_files_never_ship


class DebugOnlyFileTests(unittest.TestCase):
    def test_clean_tree_and_lock_pass(self):
        files = [(None, Path("Scripts/CRDebugStart.lua")), (None, Path("Docs/DEBUG_START_PHASE.md"))]
        self.assertEqual(check(files, [{"source": "Scripts\\CRDebugStart.lua", "runtime": "CRDebugStart.lua"}]), [])

    def test_cfg_in_the_repository_fails(self):
        for name in ("campaignReimagined_debug.cfg", "Config/CAMPAIGNREIMAGINED_DEBUG.CFG"):
            with self.subTest(name=name):
                errors = check([(None, Path(name))], [])
                self.assertEqual(len(errors), 1)
                self.assertIn("tester-only file is in the repository", errors[0])

    def test_cfg_in_the_lock_fails(self):
        for row in ({"source": "Config\\campaignReimagined_debug.cfg", "runtime": "x.cfg"},
                    {"source": "Config\\defaults.cfg", "runtime": "campaignreimagined_debug.cfg"}):
            with self.subTest(row=row):
                errors = check([], [row])
                self.assertEqual(len(errors), 1)
                self.assertIn("shipping lock ships the tester-only file", errors[0])

    def test_settings_cfg_is_not_debug_only(self):
        self.assertEqual(check([(None, Path("campaignReimagined_settings.cfg"))], []), [])

    def test_repository_is_clean(self):
        files = list(validator.project_files())
        self.assertEqual(check(files), [])


if __name__ == "__main__":
    unittest.main()
