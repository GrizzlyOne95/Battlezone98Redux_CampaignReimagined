"""Preview tags follow the co-op docs (BZR #1315); run from repo root."""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import tempfile
import unittest

spec = spec_from_file_location(
    "campaign_validator", Path(__file__).resolve().parent.parent / "Validate-CampaignRepository.py"
)
validator = module_from_spec(spec)
spec.loader.exec_module(validator)

UNTESTED = "# BD 01\n\nStatus:\n**host-tested only**; nothing here has run in the game.\n"
TESTED = "# CCA 05\n\nPlayed through live.\n"


def campaign(*entries):
    text = '[DESCRIPTION]\nmissionName = "Campaign Reimagined: Test"\n\n[WORKSHOP]\nmapType = "campaign"\n'
    for i, (name, bzn) in enumerate(entries, 1):
        text += f'\n[MISSION{i}]\n; comment\nmissionName = "{name}"\nmissionBZN = "{bzn}"\n'
    return text


def listing(name):
    return f'[DESCRIPTION]\nmissionName = "{name}"\n\n[WORKSHOP]\nmapType = "multiplayer"\n'


class PreviewMarkingTests(unittest.TestCase):
    def run_check(self, docs, inis):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Docs").mkdir()
            (root / "Config").mkdir()
            for name, text in docs.items():
                (root / "Docs" / name).write_text(text, encoding="utf-8")
            for name, text in inis.items():
                (root / "Config" / name).write_text(text, encoding="utf-8")
            return validator.check_preview_marking(root)

    def test_doc_names_map_to_missions(self):
        self.assertEqual(validator.coop_doc_mission("BDMISN01"), "bd01cr")
        self.assertEqual(validator.coop_doc_mission("CHMISN08"), "ch08cr")
        self.assertEqual(validator.coop_doc_mission("MISNS6"), "misns6cr")
        self.assertEqual(validator.coop_doc_mission("MISN18"), "misn18cr")
        self.assertEqual(validator.coop_doc_mission("EVOLVE"), "evolvecr")

    def test_tagged_listings_pass(self):
        errors = self.run_check(
            {"BDMISN01_COOP.md": UNTESTED, "MISNS5_COOP.md": TESTED},
            {"crbd.ini": campaign(("Close Target (Preview)", "bd01cr.bzn"), ("High Ground", "misns5cr.bzn")),
             "bd01cr.ini": listing("BD 01: Close Target Coop (Preview)"),
             "misns5cr.ini": listing("CCA 05: High Ground Coop")})
        self.assertEqual(errors, [])

    def test_untested_mission_needs_the_tag_everywhere(self):
        errors = self.run_check(
            {"BDMISN01_COOP.md": UNTESTED},
            {"crbd.ini": campaign(("Close Target", "bd01cr.bzn")),
             "bd01cr.ini": listing("BD 01: Close Target Coop")})
        self.assertEqual(len(errors), 2)
        self.assertTrue(all("needs the" in e for e in errors))
        self.assertIn("Config/crbd.ini [MISSION1]", errors[0] + errors[1])
        self.assertIn("Config/bd01cr.ini [DESCRIPTION]", errors[0] + errors[1])

    def test_tag_goes_when_the_doc_changes(self):
        errors = self.run_check(
            {"BDMISN01_COOP.md": TESTED},
            {"crbd.ini": campaign(("Close Target (Preview)", "bd01cr.bzn"))})
        self.assertEqual(len(errors), 1)
        self.assertIn("drop the tag", errors[0])

    def test_untested_doc_with_no_listing_is_reported(self):
        errors = self.run_check({"MISNS9_COOP.md": UNTESTED}, {})
        self.assertEqual(errors, ["Docs/MISNS9_COOP.md says host-tested only, but no Config INI lists misns9cr."])

    def test_campaign_title_is_not_a_mission(self):
        errors = self.run_check({}, {"crbd.ini": campaign()})
        self.assertEqual(errors, [])

    def test_repository_is_consistent(self):
        self.assertEqual(validator.check_preview_marking(), [])


if __name__ == "__main__":
    unittest.main()
