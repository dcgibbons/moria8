import unittest
from types import SimpleNamespace

from moria_playtest.game import Mode


class ItemCoverageTest(unittest.TestCase):
    def setUp(self) -> None:
        self.memory = bytearray(320)
        self.memory[:34] = bytes([255] * 34)
        self.symbols = {name: [offset * 34] for offset, name in enumerate(
            ("inv_item_id", "inv_qty", "inv_p1", "inv_to_hit", "inv_to_dam", "inv_to_ac", "inv_flags", "inv_ego"))}
        self.symbols.update(piw_visible_count=[272], piw_visible_slots=[273])
        self.memory[272] = 22
        self.memory[273:295] = bytes(range(22))
        self.game = SimpleNamespace(abi=SimpleNamespace(all_symbols=self.symbols), ram=0,
                                    mon=SimpleNamespace(mem_get=lambda at, n, ram: bytes(self.memory[at:at+n])))

    def slot(self, slot: int, item_id: int, *, ego: int = 0, qty: int = 1, charges: int = 0) -> None:
        page, low = divmod(item_id, 255)
        for name, value in (("inv_item_id", low), ("inv_qty", qty), ("inv_p1", charges),
                            ("inv_ego", ego | (0x40 if page else 0))):
            self.memory[self.symbols[name][0] + slot] = value

    @staticmethod
    def obs(step: int, mode=Mode.COMMAND, message=""):
        return SimpleNamespace(step=step, mode=mode, rows=[message] + [""] * 24)

    def choose(self, tracker, verb="Quaff", slot=0):
        tracker.observe(self.game, self.obs(10, Mode.ITEM, f"{verb} which item (a-v)?"),
                        {"layer": "prompt", "reason": "list the items", "key": ord("?")})
        return tracker.observe(self.game, self.obs(11, Mode.ITEM, "Inventory"),
                               {"layer": "prompt", "reason": "pick the item", "key": ord("A") + slot})

    def test_attempt_and_consumption_preserve_catalog_page_and_ego(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 285, ego=7, qty=2)
        event = self.choose(tracker)
        self.assertEqual((event["item_attempt"]["id"], event["item_attempt"]["ego"]), (285, 7))
        self.slot(0, 285, ego=7, qty=1)
        result = tracker.observe(self.game, self.obs(12), {"layer": "explore", "key": ord("K")})
        self.assertEqual(result["item_result"]["outcome"], "consumed")
        self.assertEqual(result["item_result"]["quantity_delta"], 1)
        self.assertFalse(result["item_result"]["effect_verified"])

    def test_spending_a_wand_charge_does_not_claim_its_effect(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 170, charges=2)
        self.choose(tracker, "Aim")
        self.slot(0, 170, charges=1)
        result = tracker.observe(self.game, self.obs(13), {"layer": "explore", "key": ord("K")})
        self.assertEqual(result["item_result"]["outcome"], "charge_spent")
        self.assertFalse(result["item_result"]["effect_verified"])

    def test_cancelled_target_and_empty_device_are_not_successes(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 170)
        self.choose(tracker, "Aim")
        tracker.observe(self.game, self.obs(12, Mode.DIRECTION, "Direction?"),
                        {"layer": "prompt", "key": 27})
        result = tracker.observe(self.game, self.obs(13, message="Never mind."), {"layer": "explore", "key": 75})
        self.assertEqual(result["item_result"]["outcome"], "cancelled")
        self.choose(tracker, "Aim")
        result = tracker.observe(self.game, self.obs(14, message="The wand has no charges."),
                                 {"layer": "explore", "key": 75})
        self.assertEqual(result["item_result"]["outcome"], "failed")

    def test_eating_without_an_item_prompt_is_attributed_to_the_consumed_id(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(2, 42, qty=2)
        tracker.observe(self.game, self.obs(10), {"layer": "eat", "reason": "hungry: eat", "key": ord("E")})
        self.slot(2, 42, qty=1)
        result = tracker.observe(self.game, self.obs(11, message="You eat the Ration of Food."),
                                 {"layer": "explore", "key": 75})
        self.assertEqual((result["item_attempt"]["id"], result["item_result"]["outcome"]), (42, "consumed"))

    def test_wearing_is_distinguished_from_consuming_an_item(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 100)
        self.choose(tracker, "Wear")
        self.memory[0] = 255
        self.slot(22, 100)
        result = tracker.observe(self.game, self.obs(12), {"layer": "explore", "key": 75})
        self.assertEqual(result["item_result"]["outcome"], "equipped")
        self.assertEqual(result["item_result"]["quantity_delta"], 0)

    def test_missing_inventory_symbols_do_not_guess_an_identity_from_a_name(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        self.game.abi.all_symbols = {}
        tracker = ItemCoverage()
        self.assertEqual(self.choose(tracker), {})

    def test_filtered_picker_letters_resolve_to_the_actual_pack_slot(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 42)
        self.slot(5, 285)
        self.memory[272] = 1
        self.memory[273] = 5
        event = self.choose(tracker)
        self.assertEqual(event["item_attempt"]["id"], 285)

    def test_missing_picker_map_does_not_fall_back_to_raw_pack_letters(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        self.slot(0, 285)
        self.game.abi.all_symbols = {k: v for k, v in self.symbols.items() if not k.startswith("piw_")}
        self.assertEqual(self.choose(ItemCoverage()), {})

    def test_an_already_worn_copy_does_not_prove_a_new_wear_succeeded(self) -> None:
        from moria_playtest.item_coverage import ItemCoverage
        tracker = ItemCoverage()
        self.slot(0, 100)
        self.slot(22, 100)
        self.choose(tracker, "Wear")
        result = tracker.observe(self.game, self.obs(12), {"layer": "explore", "key": 75})
        self.assertEqual(result["item_result"]["outcome"], "unverified")

    def test_character_records_item_identity_and_outcome_as_durable_events(self) -> None:
        import json
        import tempfile
        from pathlib import Path
        from moria_playtest.item_coverage import ItemCoverage
        from moria_playtest.recorder import SessionLog
        from moria_playtest.session import Character
        with tempfile.TemporaryDirectory() as tmp:
            character = Character.__new__(Character)
            character.worker = SimpleNamespace(game=self.game)
            character.session = SessionLog(Path(tmp), {})
            character.seed = 7
            character.item_coverage = ItemCoverage()
            self.slot(0, 285, qty=2)
            character.record_item_coverage(self.obs(10, Mode.ITEM, "Quaff which potion (a-v)?"),
                                           {"key": "$3F", "layer": "prompt", "reason": "list the items"})
            character.record_item_coverage(self.obs(11, Mode.ITEM, "Inventory"),
                                           {"key": "$41", "layer": "prompt", "reason": "pick Potion"})
            self.slot(0, 285, qty=1)
            character.record_item_coverage(self.obs(12))
            rows = [json.loads(x) for x in (Path(tmp) / "events.jsonl").read_text().splitlines()]
            self.assertEqual([r["kind"] for r in rows], ["item_attempt", "item_result"])
            self.assertEqual(rows[1]["id"], 285)
            self.assertEqual(rows[1]["outcome"], "consumed")
            self.assertFalse(rows[1]["effect_verified"])

    def test_summary_keeps_attempts_cancellations_and_verified_effects_separate(self) -> None:
        import json
        import tempfile
        from pathlib import Path
        from moria_playtest.item_coverage import summarize
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "events.jsonl"
            rows = [{"kind": "item_attempt", "id": 285, "ego": 0, "verb": "Quaff"},
                    {"kind": "item_result", "id": 285, "ego": 0, "verb": "Quaff", "outcome": "consumed",
                     "quantity_delta": 1, "charge_delta": 0, "effect_verified": False},
                    {"kind": "item_attempt", "id": 285, "ego": 1, "verb": "Quaff"},
                    {"kind": "item_result", "id": 285, "ego": 1, "verb": "Quaff", "outcome": "cancelled",
                     "quantity_delta": 0, "charge_delta": 0, "effect_verified": False},
                    {"kind": "item_result", "id": 30, "ego": 0, "verb": "Quaff", "outcome": "consumed",
                     "quantity_delta": 1, "charge_delta": 0, "effect_verified": False},
                    {"kind": "item_effect", "id": 30, "effect_verified": True}]
            path.write_text("".join(json.dumps(r) + "\n" for r in rows))
            got = summarize(path)
            self.assertEqual(got["285"]["attempted"], 2)
            self.assertEqual(got["285"]["consumed"], 1)
            self.assertEqual(got["285"]["cancelled"], 1)
            self.assertEqual(got["285"]["effect_verified"], 0)
            self.assertEqual(got["285"]["egos"], {"0": 1, "1": 1})
            self.assertEqual(got["30"]["effect_verified"], 1)
            self.assertEqual(got["30"]["consumed"], 1)


if __name__ == "__main__":
    unittest.main()
