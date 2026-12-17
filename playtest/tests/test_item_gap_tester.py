import io
import json
import signal
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from moria_playtest import dashboard, knowledge
from moria_playtest.coverage_scenarios import record_evidence
from moria_playtest.game import Mode
from moria_playtest.item_coverage import ItemCoverage, summarize
from moria_playtest.item_gap_tester import (
    BRASS_LANTERN_ID,
    CHEST_OPEN_WORDS,
    DAGGER_ID,
    EQUIP_ARMOR_SLOT,
    EQUIP_WEAPON_SLOT,
    FLASK_OIL_ID,
    KEY_CANCEL,
    KEY_EAT,
    LEATHER_ARMOR_ID,
    MAGE_BOOK_IDS,
    POTION_LOSE_MEMORIES_ID,
    POTION_SALT_WATER_ID,
    RATION_FOOD_ID,
    RING_WOE_ID,
    SCROLL_IDENTIFY_ID,
    SCROLL_RECHARGING_ID,
    STAFF_REMOVE_CURSE_ID,
    TUNNEL_OK_WORDS,
    WAND_LIGHT_ID,
    ItemGapSession,
    _unique_scenario_dir,
    find_untested_items,
    main,
    resolve_default_build,
    resolve_source_dir,
    run_port_gaps,
)
from moria_playtest.knowledge import ItemKind
from moria_playtest.recorder import SessionLog


class ItemGapTesterUnitTest(unittest.TestCase):
    def test_find_untested_items_ignores_failed_scenarios_and_scopes_platform_build(self) -> None:
        sig = knowledge.item_catalog_signature()
        cat = knowledge.item_catalog()
        usable = [it for it in cat.values() if it.category not in dashboard.NOT_USED]
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            # Foreign catalog signature must be ignored.
            (home / "runs" / "r-foreign").mkdir(parents=True)
            (home / "runs" / "r-foreign" / "item-coverage.json").write_text(json.dumps({
                "catalog": "deadbeef",
                "platform": "c64",
                "build": "b1",
                "items": {"197": {"attempted": 5}},
            }))
            # Natural c64 run with attempted=5, effect_verified=0 MUST still leave 197 untested.
            (home / "runs" / "r-natural").mkdir(parents=True)
            (home / "runs" / "r-natural" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "c64",
                "build": "b1",
                "items": {"197": {"attempted": 5, "effect_verified": 0}},
            }))
            self.assertIn(197, {it.id for it in find_untested_items(home, ids={197})})
            # Natural run with effect_verified=1 closes 197; passed cpm scenario closes 74; failed scenario must NOT hide 75.
            (home / "runs" / "r-match").mkdir(parents=True)
            (home / "runs" / "r-match" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "c64",
                "build": "b1",
                "items": {"197": {"attempted": 1, "effect_verified": 1}},
            }))
            (home / "scenarios" / "s-pass").mkdir(parents=True)
            (home / "scenarios" / "s-pass" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "cpm",
                "build": "b1",
                "queue": "scenario",
                "passed": True,
                "items": {"74": {"attempted": 1, "effect_verified": 1}},
            }))
            (home / "scenarios" / "s-fail").mkdir(parents=True)
            (home / "scenarios" / "s-fail" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "cpm",
                "build": "b1",
                "queue": "scenario",
                "passed": False,
                "items": {"75": {"attempted": 1, "effect_verified": 1}},
            }))

            gaps = find_untested_items(home)
            gap_ids = {it.id for it in gaps}
            self.assertEqual(len(gaps), len(usable) - 2)
            self.assertNotIn(197, gap_ids)
            self.assertNotIn(74, gap_ids)
            self.assertIn(75, gap_ids)
            self.assertEqual([it.id for it in find_untested_items(home, platform="cpm", ids={197, 74})], [197])
            self.assertEqual([it.id for it in find_untested_items(home, build="b2", ids={197, 74})], [74, 197])
            self.assertEqual([it.id for it in find_untested_items(home, build="", ids={197})], [197])
            (home / "runs" / "r-wt").mkdir(parents=True)
            (home / "runs" / "r-wt" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "c64",
                "build": "working-tree",
                "items": {"198": {"attempted": 1, "effect_verified": 1}},
            }))
            self.assertEqual([it.id for it in find_untested_items(home, build="", ids={197, 198})], [197])
            self.assertEqual([it.id for it in find_untested_items(home, natural_only=True, ids={74, 75})], [74, 75])
            self.assertEqual([it.id for it in find_untested_items(home, include_all=True, ids={74, 75})], [74, 75])
            potions = find_untested_items(home, categories={"potion"})
            self.assertTrue(potions and all(it.category == "ICAT_POTION" for it in potions))
            self.assertNotIn(74, {it.id for it in potions})

    def test_scroll_target_gear_constants_match_catalog_categories(self) -> None:
        cat = knowledge.item_catalog()
        self.assertEqual(EQUIP_ARMOR_SLOT, 23)
        self.assertEqual(cat[DAGGER_ID].category, "ICAT_WEAPON")
        self.assertEqual(cat[LEATHER_ARMOR_ID].category, "ICAT_ARMOR")
        self.assertEqual(cat[BRASS_LANTERN_ID].category, "ICAT_LIGHT")
        self.assertEqual(cat[FLASK_OIL_ID].category, "ICAT_LIGHT")

    def test_resolve_default_build_and_source_dir_respect_custom_home(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            self.assertEqual(resolve_default_build(home), "")
            (home / "qualification.json").write_text(json.dumps({"active": "32136496eb0c"}))
            (home / "bot.json").write_text(json.dumps({"id": "8f4176d06a"}))
            build_dir = home / "builds" / "32136496eb0c-bot-8f4176d06a"
            build_dir.mkdir(parents=True)
            self.assertEqual(resolve_default_build(home), "32136496eb0c-bot-8f4176d06a")
            self.assertEqual(resolve_source_dir(home, "32136496eb0c-bot-8f4176d06a"), build_dir)

    def test_controlled_evidence_isolates_natural_coverage_in_dashboard(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            out = home / "scenarios" / "20261216-item-gaps-c64"
            out.mkdir(parents=True)
            log = SessionLog(out, {"mode": "controlled item-gap coverage"})
            log.event("item_attempt", step=10, id=197, ego=0, verb="Jam", attempt_step=10)
            log.event("item_result", step=11, id=197, ego=0, verb="Jam", attempt_step=10,
                      outcome="consumed", quantity_delta=1, charge_delta=0, effect_verified=False)
            log.event("item_effect", step=11, id=197, effect_verified=True, oracle="door_state_count incremented")
            result = {
                "id": out.name,
                "platform": "c64",
                "build": "32136496eb0c-bot-8f4176d06a",
                "character": "human-priest",
                "case": "item-gaps",
                "catalog": knowledge.item_catalog_signature(),
                "passed": True,
            }
            record_evidence(out, result, summarize(out / "events.jsonl"), {})

            cov = dashboard.coverage(home, platform="c64", build="32136496eb0c-bot-8f4176d06a")
            spike = cov["items_by_id"]["197"]
            self.assertEqual(spike["attempted"], 1)
            self.assertEqual(spike["consumed"], 1)
            self.assertEqual(spike["effect_verified"], 1)
            self.assertEqual(spike["controlled"]["effect_verified"], 1)
            self.assertEqual(spike["natural"]["effect_verified"], 0)
            self.assertEqual(find_untested_items(home, ids={197}), [])

    def test_oracle_word_lists_and_wrapped_40col_message_joining(self) -> None:
        self.assertFalse(any(w in "the chest holds firm." for w in CHEST_OPEN_WORDS))
        self.assertFalse(any(w in "you drop a small wooden chest." for w in CHEST_OPEN_WORDS))
        self.assertFalse(any(w in "you have discovered a trap on the chest!" for w in CHEST_OPEN_WORDS))
        self.assertFalse(any(w in "there is nothing to tunnel here." for w in TUNNEL_OK_WORDS))
        self.assertTrue(any(w in "you dig in the granite wall." for w in TUNNEL_OK_WORDS))

        sess = ItemGapSession.__new__(ItemGapSession)
        sess.obs = SimpleNamespace(rows=["You drop a Small Wooden Chest.", ""], mode=Mode.COMMAND)
        sess._step_messages = ["old message"]
        sess.reset_messages()
        self.assertEqual(sess._step_messages, [])
        # Full 40-col row 0 wrapping mid-phrase (len == 40) joins without breaking multi-word matches.
        sess.obs = SimpleNamespace(rows=["You strike the granite wall; you have fi", "nished the tunnel."], mode=Mode.COMMAND)
        self.assertEqual(len(sess.obs.rows[0]), 40)
        sess._record_row_messages()
        self.assertTrue(any(w in sess.messages_text() for w in TUNNEL_OK_WORDS))

    def test_clear_pack_compaction_and_setup_pick_reason_not_logged(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        inv_states = [
            [(20, 0, 1, 0, 0), (20, 0, 1, 0, 1)],
            [(20, 0, 1, 0, 0)],
            [],
        ]
        dropped: list[int] = []
        sess.inv_rows = lambda: inv_states.pop(0)  # type: ignore[assignment]
        sess.drop_pack_slot = lambda slot: dropped.append(slot)  # type: ignore[assignment]
        sess.clear_pack()
        self.assertEqual(dropped, [0, 0])

        # Setup reason ("setup") must never trigger ItemCoverage item_attempt events.
        cov = ItemCoverage()
        fake_game = SimpleNamespace(abi=SimpleNamespace(all_symbols={}), mon=None, ram=0)
        obs = SimpleNamespace(rows=["Quaff which potion (a-a)?", ""], mode=Mode.ITEM, step=1)
        events = cov.observe(fake_game, obs, {"key": ord("A"), "reason": "setup"})
        self.assertEqual(events, {})

    def test_select_item_slot_guards_empty_visible_count_with_key_cancel(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.steps = []
        sess.obs = SimpleNamespace(rows=["Aim which wand?", ""], mode=Mode.COMMAND, step=1)
        sess.sym = lambda name: 0x3000 if name == "piw_visible_count" else 0x3001  # type: ignore[assignment]
        peek_lengths: list[int] = []

        def fake_peek(_addr: int, length: int) -> bytes:
            peek_lengths.append(length)
            return b"\x00"

        pressed: list[int] = []

        def fake_press(key: int, decision=None) -> None:
            pressed.append(key)
            sess.obs = SimpleNamespace(
                rows=["Aim which wand?", ""] if key != KEY_CANCEL else ["", ""],
                mode=Mode.ITEM if key != KEY_CANCEL else Mode.COMMAND,
                step=2,
            )

        sess.peek = fake_peek  # type: ignore[assignment]
        sess.press = fake_press  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "not in visible slots"):
            sess.select_item_slot(ord("A"), 0)
        self.assertEqual(peek_lengths, [1])
        self.assertEqual(pressed, [ord("A"), KEY_CANCEL])

    def test_run_item_catches_unsupported_category_propagates_recovery_error_and_batches_floor(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.obs = SimpleNamespace(mode=Mode.DEATH, rows=["* You have died *"])
        sess.item_results = []
        bad = ItemKind(999, "Bogus Corpse", "ICAT_CORPSE", 0, 1, 1)
        res = sess.run_item(bad)
        self.assertFalse(res["passed"])
        self.assertIn("unsupported item category", res["error"])
        self.assertEqual(len(sess.item_results), 1)

        # If UI recovery itself fails, run_item must propagate instead of silently cascading wedged state.
        sess2 = ItemGapSession.__new__(ItemGapSession)
        sess2.obs = SimpleNamespace(mode=Mode.ITEM, rows=["Stuck modal", ""])
        sess2.item_results = []
        sess2.settle = lambda: (_ for _ in ()).throw(RuntimeError("wedged"))  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "wedged"):
            sess2.run_item(bad)
        self.assertIn("recovery_error", sess2.item_results[0])

        # Batched floor_items() reads contiguous block once and decodes Page-1 bit (0x40).
        mem = bytearray(42 * 5)
        mem[0] = 5               # slot 0 low_id=5, meta_hi=0x40 -> 260
        mem[42] = 12             # fi_x
        mem[84] = 9              # fi_y
        mem[126] = 0x80          # fi_p1 (CHEST_P1_OPENED)
        mem[168] = 0x40          # fi_meta_hi
        for idx in range(1, 42):
            mem[idx] = 255
        addrs = {"fi_item_id": 0x4000, "fi_x": 0x4000 + 42, "fi_y": 0x4000 + 84,
                 "fi_p1": 0x4000 + 126, "fi_meta_hi": 0x4000 + 168}
        sess.sym = lambda name: addrs[name]  # type: ignore[assignment]
        calls: list[tuple[int, int]] = []

        def fake_peek(addr: int, length: int) -> bytes:
            calls.append((addr, length))
            return bytes(mem[addr - 0x4000:addr - 0x4000 + length])

        sess.peek = fake_peek  # type: ignore[assignment]
        self.assertEqual(sess.floor_items(), [(0, 260, 12, 9, 0x80)])
        self.assertEqual(calls, [(0x4000, 210)])

        # Split 6502 layout (fi_item_id..fi_p1 contiguous at 0x8000, fi_meta_hi far away at 0x1000) coalesces into 2 peeks.
        split_addrs = {"fi_meta_hi": 0x1000, "fi_item_id": 0x8000, "fi_x": 0x802A, "fi_y": 0x8054, "fi_p1": 0x807E}
        sess.sym = lambda name: split_addrs[name]  # type: ignore[assignment]
        split_calls: list[tuple[int, int]] = []

        def fake_split_peek(addr: int, length: int) -> bytes:
            split_calls.append((addr, length))
            if addr == 0x1000:
                return bytes([0x40]) + bytes(41)
            blk = bytearray(168)
            blk[0] = 5
            blk[42] = 12
            blk[84] = 9
            blk[126] = 0x80
            for idx in range(1, 42):
                blk[idx] = 255
            return bytes(blk[addr - 0x8000:addr - 0x8000 + length])

        sess.peek = fake_split_peek  # type: ignore[assignment]
        self.assertEqual(sess.floor_items(), [(0, 260, 12, 9, 0x80)])
        self.assertEqual(split_calls, [(0x1000, 42), (0x8000, 168)])

        # gear_signature coalesces contiguous inv_to_hit..inv_flags into 1 peek, and drop_pack_slot reads floor once.
        gear_addrs = {"inv_to_hit": 0x2000, "inv_to_dam": 0x2022, "inv_to_ac": 0x2044, "inv_flags": 0x2066}
        sess.sym = lambda name: gear_addrs[name]  # type: ignore[assignment]
        gear_calls: list[tuple[int, int]] = []

        def fake_gear_peek(addr: int, length: int) -> bytes:
            gear_calls.append((addr, length))
            buf = bytearray(length)
            buf[0] = 1
            buf[34] = 2
            buf[68] = 3
            buf[102] = 4
            return bytes(buf)

        sess.peek = fake_gear_peek  # type: ignore[assignment]
        self.assertEqual(sess.gear_signature(22), b"\x01\x02\x03\x04")
        self.assertEqual(gear_calls, [(0x2016, 103)])

        floor_reads = [0]
        sess.floor_items = lambda: (floor_reads.__setitem__(0, floor_reads[0] + 1) or [])  # type: ignore[assignment]
        sess.obs = SimpleNamespace(pos=(5, 5), mode=Mode.COMMAND)
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]
        sess.at_command = lambda _w: None  # type: ignore[assignment]
        sess.drop_pack_slot(0)
        self.assertEqual(floor_reads[0], 1)

    def test_walk_to_adjacent_avoids_double_jump_and_rechecks_predicate_on_arrival(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.game = mock.MagicMock()
        sess.steps = []
        cols, rows = 6, 4
        sess.abi = SimpleNamespace(hal_layout_map_cols=cols, hal_layout_map_rows=rows)
        jumps = [0]

        def fake_jump(_dlvl: int) -> None:
            jumps[0] += 1
            sess.obs.dlvl = 1
            sess.obs.pos = (1, 1)

        # Attempt 0: player at (1,1), corridor (2,1), door at (3,1) initially unoccupied (0x80).
        # Player steps (1,1) -> (2,1) adjacent to (3,1); read_map after the step sees monster (0x81) on (3,1),
        # so the arrival re-check rejects the stale door and jumps once (max_jumps=2 exhausts after jump 1).
        t0 = bytearray([0x10] * (cols * rows))
        t0[1 * cols + 1] = 0x00   # (1,1) floor
        t0[1 * cols + 2] = 0x00   # (2,1) floor (adjacent to door at 3,1)
        t0[1 * cols + 3] = 0x80   # (3,1) unoccupied closed door
        t1 = bytearray(t0)
        t1[1 * cols + 3] = 0x81   # (3,1) occupied closed door when arriving at (2,1)
        t2 = bytes([0x10] * (cols * rows))  # after jump 1: empty wall map -> no goals -> returns None

        tiles_seq = [bytes(t0), bytes(t1), t2]
        read_idx = [0]

        def fake_read_map(_g) -> bytes:
            idx = min(read_idx[0], len(tiles_seq) - 1)
            read_idx[0] += 1
            return tiles_seq[idx]

        moves: list[int] = []

        def fake_press(key: int, decision=None) -> None:
            moves.append(key)
            sess.obs.pos = (2, 1)

        sess.obs = SimpleNamespace(dlvl=1, pos=(1, 1), mode=Mode.COMMAND, rows=["", ""])
        sess.wizard_jump = fake_jump  # type: ignore[assignment]
        sess.press = fake_press  # type: ignore[assignment]
        sess.at_command = lambda _w: None  # type: ignore[assignment]
        with mock.patch("moria_playtest.item_gap_tester.read_map", side_effect=fake_read_map):
            res = sess._walk_to_adjacent(lambda _x, _y, t: (t >> 4) == 0x8 and not (t & 1), max_jumps=2)
        self.assertIsNone(res)
        self.assertEqual(len(moves), 1)
        self.assertEqual(read_idx[0], 3)
        self.assertEqual(jumps[0], 1)

    def test_verify_scroll_checks_enchant_and_recharging_state_oracles(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.log = mock.MagicMock()
        sess.steps = []
        sess._step_messages = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10))
        sess.clear_equipment = lambda: None  # type: ignore[assignment]
        sess.wizard_heal = lambda: None  # type: ignore[assignment]
        sess.wizard_jump = lambda _d: None  # type: ignore[assignment]
        sess.wizard_generate_item = lambda _i: None  # type: ignore[assignment]
        sess.find_pack_slot = lambda _i: 0  # type: ignore[assignment]
        sess.find_equip_slot = lambda gid: EQUIP_WEAPON_SLOT if gid == DAGGER_ID else EQUIP_ARMOR_SLOT  # type: ignore[assignment]
        sigs = [b"\x00\x00\x00\x00", b"\x00\x00\x00\x00", b"\x01\x00\x00\x00", b"\x00\x00\x00\x00"]
        sess.gear_signature = lambda _s: sigs.pop(0)  # type: ignore[assignment]
        qtys = [1, 0]
        sess.pack_item_count = lambda _i: qtys.pop(0)  # type: ignore[assignment]
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]
        detail = sess._verify_scroll(ItemKind(95, "Scroll of Enchant Weapon To-Hit", "ICAT_SCROLL", 1, 1, 1))
        self.assertIn("consumed via Read", detail)

        # Scroll of Enchant Armor accepts "The enchantment fails." when spawned +1..+3 gear misses roll.
        sigs2 = [b"\x00\x00\x00\x00", b"\x00\x00\x01\x00", b"\x00\x00\x00\x00", b"\x00\x00\x01\x00"]
        sess.gear_signature = lambda _s: sigs2.pop(0)  # type: ignore[assignment]
        qtys_ea = [1, 0]
        sess.pack_item_count = lambda _i: qtys_ea.pop(0)  # type: ignore[assignment]
        sess.messages_text = lambda: "the enchantment fails."  # type: ignore[assignment]
        detail_ea = sess._verify_scroll(ItemKind(97, "Scroll of Enchant Armor", "ICAT_SCROLL", 1, 1, 1))
        self.assertIn("consumed via Read", detail_ea)
        sess.messages_text = lambda: ""  # type: ignore[assignment]

        # Recharging scroll must fail if wand charges fail to increase.
        qtys2 = [1, 0]
        sess.pack_item_count = lambda _i: qtys2.pop(0)  # type: ignore[assignment]
        wand_slots = [1, 0]
        sess.find_pack_slot = lambda iid: (wand_slots.pop(0) if iid == WAND_LIGHT_ID else 0)  # type: ignore[assignment]
        p1s = [3, 3]
        sess.slot_p1 = lambda _s: p1s.pop(0)  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "did not increase charges"):
            sess._verify_scroll(ItemKind(SCROLL_RECHARGING_ID, "Scroll of Recharging", "ICAT_SCROLL", 1, 1, 1))

        # Recharging scroll must fail if wand vanishes without bright-flash message, and pass with it.
        qtys3 = [1, 0]
        sess.pack_item_count = lambda _i: qtys3.pop(0)  # type: ignore[assignment]
        wand_slots2 = [0, None]
        sess.find_pack_slot = lambda iid: (wand_slots2.pop(0) if iid == WAND_LIGHT_ID else 1)  # type: ignore[assignment]
        sess.slot_p1 = lambda _s: 12  # type: ignore[assignment]
        sess._step_messages = []
        sess.messages_text = lambda: ""  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "without bright flash"):
            sess._verify_scroll(ItemKind(SCROLL_RECHARGING_ID, "Scroll of Recharging", "ICAT_SCROLL", 1, 1, 1))

        qtys4 = [1, 0]
        sess.pack_item_count = lambda _i: qtys4.pop(0)  # type: ignore[assignment]
        wand_slots3 = [0, None]
        sess.find_pack_slot = lambda iid: (wand_slots3.pop(0) if iid == WAND_LIGHT_ID else 1)  # type: ignore[assignment]
        sess.messages_text = lambda: "there is a bright flash of light."  # type: ignore[assignment]
        detail2 = sess._verify_scroll(ItemKind(SCROLL_RECHARGING_ID, "Scroll of Recharging", "ICAT_SCROLL", 1, 1, 1))
        self.assertIn("consumed via Read", detail2)

        # Identify scroll stages Dagger, clears IF_IDENTIFIED before reading, and requires IF_IDENTIFIED afterward.
        id_sess = ItemGapSession.__new__(ItemGapSession)
        id_sess.log = mock.MagicMock()
        id_sess.steps = []
        id_sess._step_messages = []
        id_sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10))
        id_sess.clear_equipment = lambda: None  # type: ignore[assignment]
        id_sess.wizard_heal = lambda: None  # type: ignore[assignment]
        id_sess.wizard_jump = lambda _d: None  # type: ignore[assignment]
        id_sess.wizard_generate_item = lambda _i: None  # type: ignore[assignment]
        id_sess.sym = lambda name: 0x3100 if name == "inv_flags" else 0x3200  # type: ignore[assignment]
        id_flags = bytearray([0x02])
        id_sess.poke = lambda _a, data: id_flags.__setitem__(0, data[0])  # type: ignore[assignment]
        id_sess.peek = lambda _a, _n: bytes(id_flags)  # type: ignore[assignment]
        id_sess.find_pack_slot = lambda iid: (0 if iid == DAGGER_ID else 1)  # type: ignore[assignment]
        qtys_id = [1, 0]
        id_sess.pack_item_count = lambda _i: qtys_id.pop(0)  # type: ignore[assignment]
        def fake_select_id(_cmd, _slot, **_kw):
            id_flags[0] = 0x02
        id_sess.select_item_slot = fake_select_id  # type: ignore[assignment]
        detail_id = id_sess._verify_scroll(ItemKind(SCROLL_IDENTIFY_ID, "Scroll of Identify", "ICAT_SCROLL", 1, 1, 1))
        self.assertIn("consumed via Read", detail_id)

    def test_verify_potion_handles_lose_memories_and_salt_water_recovery(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.log = mock.MagicMock()
        sess.steps = []
        sess._step_messages = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10), clvl=34)
        sess.clear_pack = lambda: None  # type: ignore[assignment]
        sess.wizard_generate_item = lambda _i: None  # type: ignore[assignment]
        sess.find_pack_slot = lambda _i: 0  # type: ignore[assignment]
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]
        sess.at_command = lambda _w: None  # type: ignore[assignment]
        leveled: list[int] = []
        sess.wizard_level_to = lambda target: leveled.append(target)  # type: ignore[assignment]
        qtys = [1, 0]
        sess.pack_item_count = lambda _i: qtys.pop(0)  # type: ignore[assignment]
        sess._verify_potion(ItemKind(POTION_LOSE_MEMORIES_ID, "Potion of Lose Memories", "ICAT_POTION", 1, 1, 1))
        self.assertEqual(leveled, [35])

        eaten: list[tuple[int, dict]] = []
        healed = [0]
        qtys2 = [1, 0]
        sess.pack_item_count = lambda _i: qtys2.pop(0)  # type: ignore[assignment]
        sess.wizard_heal = lambda: healed.__setitem__(0, healed[0] + 1)  # type: ignore[assignment]
        sess.press = lambda key, decision=None: eaten.append((key, decision or {}))  # type: ignore[assignment]
        sess._verify_potion(ItemKind(POTION_SALT_WATER_ID, "Potion of Salt Water", "ICAT_POTION", 1, 1, 1))
        self.assertEqual(healed[0], 1)
        self.assertEqual(eaten, [(KEY_EAT, {"key": KEY_EAT, "reason": "setup"})])

    def test_verify_wearable_book_oil_and_staff_uncurse(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.log = mock.MagicMock()
        sess.steps = []
        sess._step_messages = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10), player=bytes(80))
        sess.abi = SimpleNamespace(PL_SPELLS_LEARNT_0=61)
        sess.clear_equipment = lambda: None  # type: ignore[assignment]
        sess.clear_pack = lambda: None  # type: ignore[assignment]
        sess.wizard_generate_item = lambda _i: None  # type: ignore[assignment]
        sess.wizard_summon = lambda: True  # type: ignore[assignment]
        sess.wizard_heal = lambda: None  # type: ignore[assignment]
        sess.wizard_jump = lambda _d: None  # type: ignore[assignment]
        sess.floor_items = lambda: []  # type: ignore[assignment]
        sess.drop_pack_slot = lambda _s: None  # type: ignore[assignment]
        sess.find_pack_slot = lambda _i: 0  # type: ignore[assignment]
        sess.find_equip_slot = lambda _i: 26  # type: ignore[assignment]
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]

        # _verify_wearable must not emit item_effect if takeoff raises.
        sess.takeoff_equip_slot = lambda _s: (_ for _ in ()).throw(RuntimeError("cursed"))  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "cursed"):
            sess._verify_wearable(ItemKind(314, "Ring", "ICAT_RING", 1, 1, 1))
        sess.log.event.assert_not_called()

        # _verify_book checks learnt spell bitmask delta and rejects unchanged bitmask.
        book_kind = ItemKind(190, "Prayer Book", "ICAT_BOOK", 1, 1, 1)
        sess.obs.player = bytearray(80)
        with self.assertRaisesRegex(RuntimeError, "did not learn"):
            sess._verify_book(book_kind)

        def fake_study(_cmd, _slot, **_kw):
            sess.obs.player[61] = 0x01

        sess.select_item_slot = fake_study  # type: ignore[assignment]
        bdetail = sess._verify_book(book_kind)
        self.assertIn("learnt", bdetail)
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]

        # _verify_oil refuels Brass Lantern via KEY_REFUEL and records item_effect on consumption.
        oil_qtys = [1, 0]
        sess.pack_item_count = lambda _i: oil_qtys.pop(0)  # type: ignore[assignment]
        sess.press = lambda _k, decision=None: None  # type: ignore[assignment]
        sess.at_command = lambda _w: None  # type: ignore[assignment]
        odetail = sess._verify_oil(ItemKind(FLASK_OIL_ID, "Flask of Oil", "ICAT_LIGHT", 1, 1, 1))
        self.assertIn("refueled Brass Lantern", odetail)

        # Staff of Remove Curse must fail loudly if Ring of WOE fails to generate/equip, or stays cursed.
        p1s = [2, 1]
        sess.slot_p1 = lambda _s: p1s.pop(0)  # type: ignore[assignment]
        sess._ensure_charged = lambda _k: 0  # type: ignore[assignment]
        sess.find_pack_slot = lambda _i: None  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "Ring of WOE missing"):
            sess._verify_staff(ItemKind(STAFF_REMOVE_CURSE_ID, "Staff of Remove Curse", "ICAT_STAFF", 1, 1, 1))

        sess.find_pack_slot = lambda _i: 0  # type: ignore[assignment]
        sess.find_equip_slot = lambda _i: 26  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "did not uncurse Ring of WOE"):
            sess._verify_staff(ItemKind(STAFF_REMOVE_CURSE_ID, "Staff of Remove Curse", "ICAT_STAFF", 1, 1, 1))

        # _ensure_chest_dex stops once PL_DEX_CUR >= 18 and raises if 16 potions leave DEX < 18.
        sess.abi.PL_DEX_CUR = 30
        quaffs = [0]
        sess.obs.player = bytearray(80)
        sess.obs.player[30] = 17

        def fake_quaff(_cmd, _slot, **_kw):
            quaffs[0] += 1
            sess.obs.player[30] = 18

        sess.select_item_slot = fake_quaff  # type: ignore[assignment]
        sess._ensure_chest_dex()
        self.assertEqual(quaffs[0], 1)
        sess._ensure_chest_dex()
        self.assertEqual(quaffs[0], 1)

        sess.obs.player[30] = 12
        sess.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]
        with self.assertRaisesRegex(RuntimeError, "boost DEX"):
            sess._ensure_chest_dex()

        # _verify_chest ensures DEX >= 18 and wears a light source before opening, then clears equipment.
        order: list[str] = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["the lock clicks open!", ""], step=10, pos=(5, 5), player=bytearray(80))
        sess._ensure_chest_dex = lambda: order.append("dex")  # type: ignore[assignment]
        sess._equip_light_source = lambda: order.append("light")  # type: ignore[assignment]
        sess.clear_equipment = lambda: order.append("clear")  # type: ignore[assignment]
        sess.step_to_empty_floor = lambda: True  # type: ignore[assignment]
        sess.floor_items = lambda: [(0, 204, 5, 5, 0x80)]  # type: ignore[assignment]
        sess._adjacent_open_direction = lambda: (1, 0)  # type: ignore[assignment]

        def chest_press(key, decision=None):
            if key == ord("L"):
                sess.obs.pos = (6, 5)

        sess.press = chest_press  # type: ignore[assignment]
        cdetail = sess._verify_chest(ItemKind(204, "Small Wooden Chest", "ICAT_CHEST", 1, 1, 1))
        self.assertIn("Small Wooden Chest", cdetail)
        self.assertEqual(order, ["dex", "light", "clear"])

    def test_verify_wand_handles_row1_direction_prompt_and_run_port_gaps_mage_metadata_and_sigterm(self) -> None:
        sess = ItemGapSession.__new__(ItemGapSession)
        sess.log = mock.MagicMock()
        sess.steps = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10))
        sess._step_messages = []
        sess._adjacent_monster_direction = lambda: (1, 0)  # type: ignore[assignment]
        sess._ensure_charged = lambda _k: 0  # type: ignore[assignment]
        p1_vals = [5, 4]
        sess.slot_p1 = lambda _s: p1_vals.pop(0)  # type: ignore[assignment]
        sess.wizard_heal = lambda: None  # type: ignore[assignment]
        sess.wizard_jump = lambda _d: None  # type: ignore[assignment]
        sess.floor_items = lambda: []  # type: ignore[assignment]
        sess.find_pack_slot = lambda _i: 0  # type: ignore[assignment]
        cleared = [0]
        sess.clear_pack = lambda: cleared.__setitem__(0, cleared[0] + 1)  # type: ignore[assignment]
        sess.drop_pack_slot = lambda _s: (_ for _ in ()).throw(AssertionError("drop_pack_slot must not run"))  # type: ignore[assignment]
        sent: list[int] = []

        def fake_select(_cmd, _slot, **_kw):
            sess.obs = SimpleNamespace(mode=Mode.ITEM, rows=["Aim which wand (a-a)?", "Direction?"], step=11, pos=(10, 10))

        def fake_press(key, decision=None):
            sent.append(key)
            sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=12, pos=(10, 10))

        sess.select_item_slot = fake_select  # type: ignore[assignment]
        sess.press = fake_press  # type: ignore[assignment]
        detail = sess._verify_wand(ItemKind(142, "Wand of Polymorph", "ICAT_WAND", 10, 5, 1))
        self.assertEqual(sent, [ord("L")])
        self.assertEqual(cleared[0], 1)
        self.assertIn("Wand of Polymorph", detail)

        # If a staff vanishes from pack after an attempt (e.g., stolen/burned on enemy turn),
        # _verify_staff retries via _ensure_charged and cleans up via clear_pack() without drop_pack_slot().
        staff_slots = [0, None, None, 0]
        staff_p1s = [5, 4, 3]
        ensure_calls = [0]
        cleared2 = [0]
        sess2 = ItemGapSession.__new__(ItemGapSession)
        sess2.log = mock.MagicMock()
        sess2.steps = []
        sess2._step_messages = []
        sess2.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""], step=10, pos=(10, 10))
        sess2.wizard_summon = lambda: True  # type: ignore[assignment]
        sess2._ensure_charged = lambda _k: (ensure_calls.__setitem__(0, ensure_calls[0] + 1) or 0)  # type: ignore[assignment]
        sess2.find_pack_slot = lambda _i: staff_slots.pop(0)  # type: ignore[assignment]
        sess2.slot_p1 = lambda _s: staff_p1s.pop(0)  # type: ignore[assignment]
        sess2.select_item_slot = lambda _c, _s, **_kw: None  # type: ignore[assignment]
        sess2.wizard_heal = lambda: None  # type: ignore[assignment]
        sess2.wizard_jump = lambda _d: None  # type: ignore[assignment]
        sess2.floor_items = lambda: []  # type: ignore[assignment]
        sess2.clear_pack = lambda: cleared2.__setitem__(0, cleared2[0] + 1)  # type: ignore[assignment]
        sess2.drop_pack_slot = lambda _s: (_ for _ in ()).throw(AssertionError("drop_pack_slot must not run"))  # type: ignore[assignment]
        sdetail = sess2._verify_staff(ItemKind(179, "Staff of Mass Polymorph", "ICAT_STAFF", 10, 5, 1))
        self.assertIn("Staff of Mass Polymorph", sdetail)
        self.assertEqual(ensure_calls[0], 2)
        self.assertEqual(cleared2[0], 1)

        # run_port_gaps targeting only Mage spellbooks writes character="human-mage" and restores SIGTERM.
        prev_sigterm = signal.getsignal(signal.SIGTERM)
        with tempfile.TemporaryDirectory() as tmp:
            out_dir = Path(tmp) / "scen"
            mage_book = ItemKind(min(MAGE_BOOK_IDS), "Spellbook Beginners-Magick", "ICAT_BOOK", 1, 1, 1)
            priest_item = ItemKind(197, "Iron Spike", "ICAT_SPIKE", 1, 1, 1)
            with mock.patch("moria_playtest.item_gap_tester._run_batch", return_value=(
                [{"id": mage_book.id, "name": mage_book.name, "category": "ICAT_BOOK", "passed": True}],
                ["ok"],
                None,
                None,
            )) as run_mock:
                rec = run_port_gaps("cpm", [mage_book], out_dir)
            self.assertEqual(rec["character"], "human-mage")
            self.assertTrue(rec["passed"])
            self.assertEqual(run_mock.call_args.args[1], "B")

            # Existing -mage sibling must fail fast before creating Priest scenario dir, and _unique_scenario_dir avoids it.
            existing = Path(tmp) / "20261216-item-gaps-cpm"
            existing.with_name(f"{existing.name}-mage").mkdir()
            with self.assertRaises(FileExistsError):
                run_port_gaps("cpm", [priest_item, mage_book], existing)
            self.assertFalse(existing.exists())
            uniq = _unique_scenario_dir(Path(tmp), "20261216-item-gaps-cpm", require_mage_sibling=True)
            self.assertEqual(uniq.name, "20261216-item-gaps-cpm-2")
        self.assertIs(signal.getsignal(signal.SIGTERM), prev_sigterm)

    def test_cli_dry_run_filters_and_reports(self) -> None:
        sig = knowledge.item_catalog_signature()
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = main(["--home", tmp, "--ids", "197", "--dry-run"])
            self.assertEqual(rc, 0)
            self.assertIn("197:Iron Spike", buf.getvalue())
            self.assertIn("items=1", buf.getvalue())

            # Active qualification build must NOT be masked by older-build runs.
            (home / "qualification.json").write_text(json.dumps({"active": "newbld"}))
            (home / "builds" / "newbld").mkdir(parents=True)
            (home / "builds" / "newbld" / "platforms/shared/item_catalog").mkdir(parents=True)
            (home / "builds" / "newbld" / "platforms/shared/item_catalog/item_catalog_spec.json").write_text(
                (Path(__file__).resolve().parents[2] / "platforms/shared/item_catalog/item_catalog_spec.json").read_text()
            )
            (home / "runs" / "r-old").mkdir(parents=True)
            (home / "runs" / "r-old" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "cpm",
                "build": "oldbld",
                "items": {"197": {"attempted": 2}},
            }))
            buf2 = io.StringIO()
            with redirect_stdout(buf2):
                rc2 = main(["--home", tmp, "--ids", "197", "--dry-run"])
            self.assertEqual(rc2, 0)
            self.assertIn("build=newbld items=1", buf2.getvalue())

            # Explicit --build "" filters to working-tree instead of skipping build filtering.
            buf3 = io.StringIO()
            with redirect_stdout(buf3):
                rc3 = main(["--home", tmp, "--build", "", "--ids", "197", "--dry-run"])
            self.assertEqual(rc3, 0)
            self.assertIn("build=working-tree items=1", buf3.getvalue())

            (home / "runs" / "r-wt").mkdir(parents=True)
            (home / "runs" / "r-wt" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "cpm",
                "build": "working-tree",
                "items": {"197": {"attempted": 1, "effect_verified": 0}},
            }))
            buf4 = io.StringIO()
            with redirect_stdout(buf4):
                rc4 = main(["--home", tmp, "--build", "", "--ids", "197", "--dry-run"])
            self.assertEqual(rc4, 0)
            self.assertIn("build=working-tree items=1", buf4.getvalue())

            (home / "scenarios" / "s-wt").mkdir(parents=True)
            (home / "scenarios" / "s-wt" / "item-coverage.json").write_text(json.dumps({
                "catalog": sig,
                "platform": "cpm",
                "build": "working-tree",
                "queue": "scenario",
                "passed": True,
                "items": {"197": {"attempted": 1, "effect_verified": 1}},
            }))
            buf5 = io.StringIO()
            with redirect_stdout(buf5):
                rc5 = main(["--home", tmp, "--build", "", "--ids", "197", "--dry-run"])
            self.assertEqual(rc5, 0)
            self.assertIn("build=working-tree items=0", buf5.getvalue())
