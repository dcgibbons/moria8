#!/usr/bin/env python3
"""Unit selftests for the shared Commodore disk-matrix runner."""
from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest

THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

import disk_matrix_runner as r  # noqa: E402
from disk_test_catalog import PLATFORMS, SCENARIOS  # noqa: E402

SCENARIOS_BY_ID = r.SCENARIOS_BY_ID


class FakeConnector:
    """In-memory fake VICE monitor transport for unit-testing MonitorSession helpers."""

    def __init__(self, responses: list[str]) -> None:
        self._responses = list(responses)
        self.commands: list[tuple[str, bool]] = []
        self.sock = object()

    def send_command(
        self,
        command: str = "",
        *,
        debug: bool = False,
        expect_prompt: bool = True,
        deadline: float | None = None,
    ) -> str:
        del debug, deadline
        self.commands.append((command, expect_prompt))
        if not expect_prompt:
            return ""
        if not self._responses:
            raise AssertionError(f"Unexpected monitor command: {command!r}")
        return self._responses.pop(0)

    def go(self) -> str:
        return self.send_command("g", expect_prompt=False)

    def read_until_prompt(self, deadline: float | None = None) -> str:
        del deadline
        if not self._responses:
            raise AssertionError("Unexpected read_until_prompt with empty queue")
        return self._responses.pop(0)

    def close(self) -> None:
        self.sock = None


def _encode_screen_text(text: str, cols: int, rows: int, *, reverse: bool = False) -> bytes:
    buf = bytearray([0x20] * (cols * rows))
    for r_idx, line in enumerate(text.splitlines()[:rows]):
        for c_idx, ch in enumerate(line[:cols]):
            if "a" <= ch <= "z":
                code = ord(ch) - 0x60
            else:
                code = ord(ch)
            if reverse and c_idx == 0:
                code |= 0x80
            buf[r_idx * cols + c_idx] = code
    return bytes(buf)


class TestDiskMatrixRunner(unittest.TestCase):
    def test_adapters_and_breakpoint_guards(self) -> None:
        syms = {
            "current_overlay": 0x4F89,
            "c128_modal_slot_state": 0x3A47,
        }
        self.assertEqual(
            r.ADAPTERS["c64"].breakpoint_guard("save_write_block_table", 0xE3A5, syms, storage_overlay=True),
            " if ((@cpu:$0001 & $02) == $00) && (@cpu:$4f89 == $0c)",
        )
        self.assertEqual(
            r.ADAPTERS["c64"].breakpoint_guard("main_loop", 0xAE28, syms),
            " if (@cpu:$0001 & $03) != $03",
        )
        self.assertEqual(
            r.ADAPTERS["plus4"].breakpoint_guard("save_write_block_table", 0xE443, syms, storage_overlay=True),
            " if ((@io:$ff13 & $01) == $00) && (@cpu:$4f89 == $0c)",
        )
        self.assertEqual(
            r.ADAPTERS["plus4"].breakpoint_guard("disk_setup_commit_ready", 0xFA37, syms),
            " if (@io:$ff13 & $01) == $00",
        )
        self.assertEqual(
            r.ADAPTERS["c128"].breakpoint_guard("save_game", 0xB0CE, syms),
            " if (@cpu:$3a47 == $02) && ((@cpu:$ff00 & $cc) == $0c)",
        )
        self.assertEqual(
            r.ADAPTERS["c128"].breakpoint_guard("main_loop", 0xC3B7, syms),
            " if (@cpu:$3a47 == $01) && ((@cpu:$ff00 & $f0) == $30)",
        )
        self.assertEqual(
            r.ADAPTERS["c128"].breakpoint_guard("ovl_fn", 0xE100, syms, storage_overlay=True),
            " if (@cpu:$4f89 == $0c) && ((@cpu:$ff00 & $ff) == $3e)",
        )

    def test_screen_decoding_shared_font_and_reverse(self) -> None:
        raw40 = _encode_screen_text("N)ew  L)oad  D)isk Setup\nTurn 1", 40, 25, reverse=True)
        lines40 = r.decode_screen_bytes(raw40, 40, 25)
        self.assertEqual(lines40[0], "N)ew  L)oad  D)isk Setup")
        self.assertEqual(lines40[1], "Turn 1")

        raw80 = _encode_screen_text("Initialize this disk? (Y/N)", 80, 25)
        lines80 = r.decode_screen_bytes(raw80, 80, 25)
        self.assertEqual(lines80[0], "Initialize this disk? (Y/N)")
        with self.assertRaises(ValueError):
            r.decode_screen_bytes(b"short", 40, 25)

    def test_v3_save_fixture_and_secondary_check(self) -> None:
        for plat in PLATFORMS:
            adapter = r.ADAPTERS[plat]
            blob = r.build_v3_save_fixture(adapter.save_geometry)
            ok, msg = r.validate_v3_save_blob(blob, plat)
            self.assertTrue(ok, f"{plat}: {msg}")

            # Corrupt checksum -> rejected
            bad_ck = bytearray(blob)
            bad_ck[-1] ^= 0x01
            ok_bad, _ = r.validate_v3_save_blob(bytes(bad_ck), plat)
            self.assertFalse(ok_bad)

            # Seed secondary Dagger (+3,+4) into blob and verify check_secondary_weapon_blob
            patched = bytearray(blob)
            inv_off = r.check_save_schema.INV_STREAM_OFFSET
            for k in range(8):
                patched[inv_off + k * r.TOTAL_INV_SLOTS + 32] = r.CLOAK_EMPTY[k]
                patched[inv_off + k * r.TOTAL_INV_SLOTS + 33] = r.SECONDARY_SEED[k]
            ck = sum(patched[:-2]) & 0xFFFF
            patched[-2] = ck & 0xFF
            patched[-1] = ck >> 8
            sec_ok, sec_msg = r.check_secondary_weapon_blob(bytes(patched), adapter)
            self.assertTrue(sec_ok, f"{plat}: {sec_msg}")

            patched_bad = bytearray(patched)
            patched_bad[inv_off + 33] = 0xFF
            ck2 = sum(patched_bad[:-2]) & 0xFFFF
            patched_bad[-2] = ck2 & 0xFF
            patched_bad[-1] = ck2 >> 8
            sec_fail, _ = r.check_secondary_weapon_blob(bytes(patched_bad), adapter)
            self.assertFalse(sec_fail)

    def test_contract_recorder_and_verify_contract(self) -> None:
        scenario = SCENARIOS_BY_ID["single_drive_save_program_disk_rejected"]
        rec = r.ContractRecorder()
        rec.record("save_disk_prompt", "Insert a separate Save Disk")
        rec.record("program_disk_rejected_for_save", "Program disk cannot hold saves.\nPress any key")
        rec.record("save_disk_prompt", "Insert a separate Save Disk")
        self.assertEqual(r.verify_contract(scenario, rec, [("returned to prompt", True)]), [])

        # Missing second occurrence of save_disk_prompt
        rec_short = r.ContractRecorder()
        rec_short.record("save_disk_prompt", "Insert a separate Save Disk")
        rec_short.record("program_disk_rejected_for_save", "Program disk cannot hold saves.\nPress any key")
        errs_order = r.verify_contract(scenario, rec_short, [("returned to prompt", True)])
        self.assertTrue(any("missing ordered event 'save_disk_prompt'" in e for e in errs_order), errs_order)

        # Forbidden event triggers failure
        rec_forbid = r.ContractRecorder()
        rec_forbid.record("save_disk_prompt", "Insert a separate Save Disk")
        rec_forbid.record("program_disk_rejected_for_save", "Program disk cannot hold saves.\nPress any key")
        rec_forbid.record("save_disk_prompt", "Insert a separate Save Disk")
        rec_forbid.record("save_success", "Game saved.")
        errs_forbid = r.verify_contract(scenario, rec_forbid, [("returned to prompt", True)])
        self.assertTrue(any("forbidden event 'save_success'" in e for e in errs_forbid), errs_forbid)

        # Missing screen assertion triggers failure
        rec_noscr = r.ContractRecorder()
        rec_noscr.record("save_disk_prompt", "unrelated")
        rec_noscr.record("program_disk_rejected_for_save", "unrelated")
        rec_noscr.record("save_disk_prompt", "unrelated")
        errs_scr = r.verify_contract(scenario, rec_noscr, [("returned to prompt", True)])
        self.assertTrue(any("missing screen assertion" in e for e in errs_scr), errs_scr)

        # Failed final proof triggers failure
        errs_final = r.verify_contract(scenario, rec, [("returned to prompt", False)])
        self.assertTrue(any("final proof failed" in e for e in errs_final), errs_final)

    def test_scenario_coverage_and_alias_resolution(self) -> None:
        all_ids = tuple(s.scenario_id for s in SCENARIOS)
        self.assertEqual(len(all_ids), 24)
        for plat in PLATFORMS:
            self.assertEqual(r.supported_scenarios(plat), all_ids)
            self.assertEqual(r.resolve_requested_scenarios(plat, None), list(all_ids))

        self.assertEqual(
            r.resolve_requested_scenarios("c128", ["boot_title_save_write_product_smoke"]),
            ["save_existing_overwrite", "dual_drive_load_then_save_no_program_prompt"],
        )
        self.assertEqual(
            r.resolve_requested_scenarios("plus4", ["load_wrong_media_product_plus4|load_resume_product_plus4"]),
            ["wrong_media_detection_selected_devices", "load_initialized_save"],
        )
        with self.assertRaises(KeyError):
            r.resolve_requested_scenarios("c64", ["no_such_scenario"])

    def test_m_dump_parser_and_mock_session_flow(self) -> None:
        adapter = r.ADAPTERS["plus4"]
        with tempfile.TemporaryDirectory() as td:
            sess = r.MonitorSession.__new__(r.MonitorSession)
            sess.adapter = adapter
            sess.work_dir = Path(td)
            sess.syms = {
                "hal_input_get_key": 0x1759,
                "input_get_modal_dismiss_key": 0x3BC2,
                "save_game": 0xC54F,
                "save_write_block_table": 0xE443,
                "save_io_error": 0xB401,
                "current_overlay": 0x5544,
            }
            sess.deadline = 1e12
            sess.timeout = 10.0
            sess._bp_ids = {
                "hal_input_get_key": 1,
                "save_game": 2,
                "save_write_block_table": 3,
            }
            sess._bp_addrs = {1: "hal_input_get_key", 2: "save_game", 3: "save_write_block_table"}
            sess._disabled_bps = set()
            sess._dump_seq = 0
            sess.trace_lines = []

            slot_scr = _encode_screen_text("Save Slots:\n1)  Empty\nSelect Slot 1-4", 40, 25)
            hex_rows = []
            for row_off in range(0, 1000, 16):
                chunk = slot_scr[row_off : row_off + 16]
                hex_part = " ".join(f"{b:02x}" for b in chunk)
                # Include hex-like ASCII chars after 3+ spaces to ensure parser ignores ASCII column.
                hex_rows.append(f">C:{0x0C00 + row_off:04x}  {hex_part:<48}   aa ff 00")
            m_screen_dump = "\n".join(hex_rows) + "\n(C:$0fe8) "

            saved_scr = _encode_screen_text("Game saved.", 40, 25)
            saved_rows = [
                f">C:{0x0C00 + row_off:04x}  {' '.join(f'{b:02x}' for b in saved_scr[row_off:row_off+16]):<48}   .."
                for row_off in range(0, 1000, 16)
            ]
            m_saved_dump = "\n".join(saved_rows) + "\n(C:$0fe8) "

            fake = FakeConnector([
                # 1. Stop at hal_input_get_key ("Save Slots:")
                "#1 (Stop on  exec 1759)\n(C:$1759) ",
                m_screen_dump,
                # inject_key('1'): r, m stack, r a, r sp, r pc
                ".;1759 00 00 00 f4 00 00\n(C:$1759) ",
                ">C:01f5  20 a0                                                   ..\n(C:$01f7) ",
                "(C:$1759) ",
                "(C:$1759) ",
                "(C:$1759) ",
                # 2. Stop at save_game -> arm_return_breakpoint -> _read_stack_return
                "#2 (Stop on  exec c54f)\n(C:$c54f) ",
                "(C:$c54f) ",  # dis 2
                ".;c54f 00 00 00 f2 00 00\n(C:$c54f) ",
                ">C:01f3  80 b8                                                   ..\n(C:$01f5) ",
                "BREAK: 9  C:$b881  (Stop on exec)\n(C:$c54f) ",
                # 3. Stop at __save_ret__ (#9) -> remove_breakpoint -> read_screen_text -> save_io_error
                "#9 (Stop on  exec b881)\n(C:$b881) ",
                "(C:$b881) ",  # dis 9
                "(C:$b881) ",  # del 9
                m_saved_dump,
                "(C:$b881) ",  # bank ram for save_io_error (0xB401 >= 0xA000)
                ">C:b401  00                                                      .\n(C:$b402) ",
                "(C:$b881) ",  # bank cpu
            ])
            sess.mon = fake
            rec = r.ContractRecorder()
            st = {"saved": False}

            def handler(s: r.MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
                if r._handle_save_milestone(s, sym, rec, st):
                    if st["saved"]:
                        raise StopIteration
                    return None
                low = screen.lower()
                if r._is_slot_prompt(low):
                    return "1"
                raise AssertionError(f"Unexpected mock screen: {screen!r}")

            sess.step_loop(handler)
            self.assertTrue(st["saved"])
            self.assertEqual(rec.count("save_success"), 1)
            self.assertTrue(rec.has_screen_match("Game Saved"))
            self.assertIn(("r a=31", True), fake.commands)
            self.assertIn(("r pc=a021", True), fake.commands)

    def test_c128_breakpoint_guard_ownership(self) -> None:
        ad = r.ADAPTERS["c128"]
        syms = {
            "c128_resident_play_start": 0xAF00,
            "c128_modal_slot_state": 0x0A10,
            "current_overlay": 0x0A11,
        }
        # Bank 0 Default (< $AF00) has no modal-slot guard even above $AC00.
        self.assertEqual(ad.breakpoint_guard("disk_setup_commit_ready", 0xAD08, syms), "")
        # $AF00..$CFFF distinguishes 128.persist ($02) from 128.play ($01), even across $C000.
        self.assertEqual(
            ad.breakpoint_guard("save_game", 0xC080, syms),
            " if (@cpu:$0a10 == $02) && ((@cpu:$ff00 & $cc) == $0c)",
        )
        self.assertEqual(
            ad.breakpoint_guard("__load_ret__", 0xB200, syms),
            " if (@cpu:$0a10 == $02) && ((@cpu:$ff00 & $cc) == $0c)",
        )
        self.assertEqual(
            ad.breakpoint_guard("main_loop", 0xC3B7, syms),
            " if (@cpu:$0a10 == $01) && ((@cpu:$ff00 & $f0) == $30)",
        )
        # Overlay ($E000+) checks OVL_STORAGE and MMU $3E.
        self.assertEqual(
            ad.breakpoint_guard("save_write_block_table", 0xE200, syms),
            " if (@cpu:$0a11 == $0c) && ((@cpu:$ff00 & $ff) == $3e)",
        )
        with self.assertRaises(ValueError):
            ad.breakpoint_guard("unknown_modal_sym", 0xB800, syms)


if __name__ == "__main__":
    unittest.main()
