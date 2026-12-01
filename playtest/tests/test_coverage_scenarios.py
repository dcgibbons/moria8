import json
import tempfile
import unittest
from pathlib import Path


class CoverageScenarioTest(unittest.TestCase):
    def test_monster_keys_preserve_case_on_petscii_and_cpm(self) -> None:
        from moria_playtest.coverage_scenarios import monster_key
        from moria_playtest.cpm import cpm_keys
        self.assertEqual(monster_key(1, "c64"), ord("A"))
        self.assertEqual(monster_key(65, "c128"), 0xC1)
        self.assertEqual(cpm_keys(monster_key(ord("a"), "cpm")), b"a")
        self.assertEqual(cpm_keys(monster_key(ord("A"), "cpm")), b"A")

    def test_failed_scenario_cannot_publish_a_verified_effect_or_balrog_win(self) -> None:
        from moria_playtest.coverage_scenarios import record_evidence
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            result = {"passed": False, "build": "b", "platform": "c64", "character": "human-mage"}
            record_evidence(out, result, {"285": {"attempted": 1, "effect_verified": 1}},
                            {"Genocide": {"cast": 1, "effect": 1}})
            stored = json.loads((out / "result.json").read_text())
            self.assertEqual(stored["goal"], "coverage")
            self.assertEqual(stored["queue"], "scenario")
            self.assertEqual(stored["features"]["casts"]["Genocide"]["effect"], 0)
            self.assertEqual(json.loads((out / "item-coverage.json").read_text())["items"]["285"]["effect_verified"], 0)


if __name__ == "__main__":
    unittest.main()
