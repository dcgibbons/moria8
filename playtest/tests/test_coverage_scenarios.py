import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock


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

    def test_spell_case_registry_and_rogue_pre_identify_mask(self) -> None:
        from moria_playtest.coverage_scenarios import CASE_CLASSES, ROGUE_PRE_IDENTIFY_MASK

        self.assertEqual(CASE_CLASSES["spells"], ("B", "human-mage"))
        self.assertEqual(CASE_CLASSES["ranger-spells"], ("E", "human-ranger"))
        self.assertEqual(CASE_CLASSES["rogue-identify"], ("D", "human-rogue"))
        self.assertEqual(CASE_CLASSES["priest-prayers"], ("C", "human-priest"))
        self.assertEqual(CASE_CLASSES["paladin-holy-word"], ("F", "human-paladin"))
        # Mask encodes all 12 Rogue spells below Identify (bit 20) and leaves bit 20 clear.
        mask = int.from_bytes(ROGUE_PRE_IDENTIFY_MASK, "little")
        self.assertEqual(mask.bit_count(), 12)
        self.assertEqual(mask & (1 << 20), 0)

    def test_scenario_monsters_respects_catalog_cap_restores_mflag_and_reports_deadline(self) -> None:
        from moria_playtest.coverage_scenarios import Scenario
        from moria_playtest.game import Mode
        from moria_playtest.tour import TourFailed

        sess = Scenario.__new__(Scenario)
        sess._budget_s = 60.0
        sess.deadline = 0.0
        sess.steps = []
        sess._patched_mflag = None
        sess.abi = SimpleNamespace(
            CATALOG_DUNGEON_CREATURES=32,
            TIER_DUNGEON_CREATURES=57,
            MAX_MONSTERS=4,
            MONSTER_ENTRY_SIZE=12,
            EMPTY_SLOT=255,
            MX_X=0,
            MX_Y=1,
            MX_TYPE=2,
            MX_HP_LO=3,
            MX_FLAGS=5,
            MX_SLEEP_CUR=7,
            MF_VISIBLE=8,
            hal_layout_map_cols=80,
        )
        syms = {
            "monster_table": 0x1000, "cr_display": 0x2000, "cr_level": 0x2100,
            "cr_mflags": 0x2200, "cr_cdefense": 0x2300, "zp_mon_count": 0x50,
        }
        sess.sym = lambda n: syms[n]  # type: ignore[assignment]
        sess.game = mock.MagicMock()
        sess.obs = SimpleNamespace(pos=(40, 20), mode=Mode.COMMAND)
        peek_lens: dict[int, int] = {}
        pokes: list[tuple[int, bytes]] = []

        def fake_peek(addr: int, length: int) -> bytes:
            peek_lens[addr] = length
            if addr == syms["cr_display"]:
                return b"k" * length
            if addr == syms["cr_level"]:
                return bytes([1] * length)
            return bytes(length)

        sess.peek = fake_peek  # type: ignore[assignment]
        sess.poke = lambda addr, data: pokes.append((addr, bytes(data)))  # type: ignore[assignment]
        sess.map_write = lambda *_a: None  # type: ignore[assignment]
        sess._set_player_pos = lambda *_a: None  # type: ignore[assignment]

        with mock.patch("moria_playtest.coverage_scenarios.knowledge.uses_catalog", return_value=True), \
             mock.patch("moria_playtest.coverage_scenarios.read_map", return_value=bytes(80 * 48)):
            sess.monsters(required_mflags=0x02)
            self.assertEqual((peek_lens[syms["cr_level"]], peek_lens[syms["cr_mflags"]]), (32, 32))
            self.assertIn((syms["cr_mflags"], b"\x02"), pokes)
            sess._clear_monsters()
            self.assertEqual(pokes[-2], (syms["monster_table"], (bytes([0, 0, 255]) + bytes(9)) * 4))
            self.assertIn((syms["cr_mflags"], b"\x00"), pokes)

        with self.assertRaisesRegex(TourFailed, "60 second input budget"):
            sess.press(ord(" "))

    def test_enable_wizard_settles_more_and_map_write_delegates(self) -> None:
        from moria_playtest.coverage_scenarios import KEY_WIZARD, Scenario
        from moria_playtest.game import KEY_SPACE, Mode

        sess = Scenario.__new__(Scenario)
        sess.abi = SimpleNamespace(GAME_FLAG_WIZARD=0x02, MAP_BASE=0xA000, hal_layout_map_cols=80)
        sess.sym = lambda name: {"zp_game_flags": 0x12}[name]  # type: ignore[assignment]
        sess.peek = lambda _addr, _n: b"\x00"  # type: ignore[assignment]
        pressed: list[int] = []
        sess.obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""])

        def fake_press(key: int) -> None:
            pressed.append(key)
            if key == KEY_WIZARD:
                sess.obs.mode = Mode.DISMISS
                sess.obs.rows = ["You descend the", "staircase. -more-"]
            elif key == KEY_SPACE:
                sess.obs.mode = Mode.UNKNOWN
                sess.obs.rows = ["WIZARD? (Y/N)", ""]
            elif key == ord("Y"):
                sess.obs.mode = Mode.COMMAND
                sess.obs.rows = ["WIZARD ON", ""]

        sess.press = fake_press  # type: ignore[assignment]
        sess.expect = lambda _what, pred: self.assertTrue(pred())  # type: ignore[assignment]
        sess.at_command = lambda _what: self.assertEqual(sess.obs.mode, Mode.COMMAND)  # type: ignore[assignment]
        sess.enable_wizard()
        self.assertEqual(pressed, [KEY_WIZARD, KEY_SPACE, ord("Y")])

        writes: list[tuple[int, int]] = []
        sess.game = SimpleNamespace(write_map_byte=lambda off, val: writes.append((off, val)))
        sess.map_write(5, 2, 0x0C)
        self.assertEqual(writes, [(165, 0x0C)])

    def test_vic20_write_map_byte_switches_and_restores_banks(self) -> None:
        from moria_playtest.vice import CMD_MEM_SET
        from moria_playtest.vic20 import (
            P3_BANK_ACTIVE,
            P3_BANK_MAP_RUNTIME,
            P3_BANK_REG,
            ULTIMEM_BLK5_BANK_LO,
            ULTIMEM_CFG2,
            ULTIMEM_CFG2_SRAM,
            VIC_BANK_AUXDATA,
            Vic20Game,
            Vic20P3Game,
        )

        ops: list[tuple[str, int, bytes]] = []

        class FakeMon:
            def mem_get(self, _addr: int, _n: int, _bank: int) -> bytes:
                return bytes([0x7F, 5])

            def send(self, cmd: int, body: bytes) -> int:
                assert cmd == CMD_MEM_SET
                addr = int.from_bytes(body[1:3], "little")
                ops.append(("ultimem", addr, body[8:]))
                return 1

            def wait(self, _req: int, _cmd: int) -> None:
                pass

            def mem_set(self, addr: int, data: bytes, _bank: int) -> None:
                ops.append(("ram", addr, data))

        game = Vic20Game.__new__(Vic20Game)
        game.mon = FakeMon()
        game.ram = 0
        game.abi = SimpleNamespace(MAP_BASE=0xA000, vic_blk5_cfg=0x0300)
        game.write_map_byte(12, 0x0C)
        self.assertEqual(ops, [
            ("ultimem", ULTIMEM_CFG2, bytes([ULTIMEM_CFG2_SRAM])),
            ("ultimem", ULTIMEM_BLK5_BANK_LO, bytes([VIC_BANK_AUXDATA, 0])),
            ("ram", 0xA00C, b"\x0c"),
            ("ultimem", ULTIMEM_CFG2, b"\x7f"),
            ("ultimem", ULTIMEM_BLK5_BANK_LO, bytes([5, 0])),
        ])

        ops.clear()
        p3 = Vic20P3Game.__new__(Vic20P3Game)
        p3.mon = game.mon
        p3.ram = 0
        p3.abi = game.abi
        p3.write_map_byte(12, 0x10)
        self.assertEqual(ops, [
            ("ultimem", P3_BANK_REG, bytes([P3_BANK_MAP_RUNTIME])),
            ("ram", 0xA00C, b"\x10"),
            ("ultimem", P3_BANK_REG, bytes([P3_BANK_ACTIVE])),
        ])
        with self.assertRaises(ValueError):
            p3._write_blk5_sram(5, 0xA000, b"\x00")

    def test_x16_write_map_byte_switches_ram_bank_and_updates_cache(self) -> None:
        from moria_playtest.x16 import BANK_SIZE, RAM_BANK_REG, X16Game, X16Monitor

        sent: list[list[str]] = []

        class FakeProc:
            def send(self, payload: str) -> None:
                sent.append(payload.splitlines())
                self._idx = 0

            def receive(self, _timeout: float) -> str:
                cmd = sent[-1][self._idx]
                self._idx += 1
                if cmd == f"RQM {RAM_BANK_REG:04X}":
                    return "04"
                return "RDY"

        mon = X16Monitor.__new__(X16Monitor)
        mon.process = FakeProc()
        mon.response_timeout = 5.0
        mon.pending = {}
        mon.next_id = 0
        mon.map_base = 0x2000
        mon.block = False

        x16 = X16Game.__new__(X16Game)
        x16.mon = mon
        x16.abi = SimpleNamespace(MAP_BASE=0x2000)
        x16.map = bytearray(BANK_SIZE + 8)
        x16.write_map_byte(BANK_SIZE + 3, 0x7C)

        self.assertEqual(sent, [
            [f"RQM {RAM_BANK_REG:04X}"],
            ["RAM 02", "STM A003 7C", "RAM 04"],
        ])
        self.assertEqual(x16.map[BANK_SIZE + 3], 0x7C)


if __name__ == "__main__":
    unittest.main()
