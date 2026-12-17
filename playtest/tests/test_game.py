import os
import struct
import tempfile
import unittest
from pathlib import Path

from moria_playtest import abi as abimod
from moria_playtest import launch
from moria_playtest import nav
from moria_playtest.game import (Mode, Observation, classify, derive_rng, find_jsr,
                                 snapshot_cpu_clock)
from moria_playtest.ports import (APPLE2, ATARI8, ATARI8_CART, BBCMASTER, C64, C64_CART, C64_NOREU, C128, C128_256K, C128_CART,
                                   CX16, CX16_CART, PLUS4, PLUS4_CART, PORTS, VIC20_P3)
from moria_playtest.screen import decode_rows, screen_code_to_char

ABI = abimod.Abi(labels={"zp_player_x": 0x2B, "zp_player_y": 0x2C, "zp_player_hp_lo": 0x2D,
                         "zp_player_mhp_lo": 0x2F, "zp_player_lvl": 0x33,
                         "zp_player_dlvl": 0x34, "zp_game_flags": 0x43, "zp_rng_0": 0x1A},
                 consts={**{name: value for name, (_, value) in abimod.tables()[1].items()},
                         **abimod.C64.kernal},
                 all_symbols={})
COMMAND_RET = 0x1181


def screen_bytes(rows: dict[int, str]) -> bytes:
    data = bytearray(b" " * 1000)
    for row, text in rows.items():
        for col, ch in enumerate(text):
            code = ord(ch)
            if "a" <= ch <= "z":
                code = ord(ch) - ord("a") + 1
            elif ch == "@":
                code = 0x00
            data[row * 40 + col] = code
    return bytes(data)


def obs(rows: dict[int, str], ret: int = 0, flags: int = 0, hp: int = 21) -> Observation:
    zp = bytearray(256)
    zp[0x43] = flags
    zp[0x2D:0x2F] = struct.pack("<h", hp)
    screen = screen_bytes(rows)
    return Observation(1, 0x10B9, 0xF2, 0x36, ret, 0, bytes(zp), bytes(ABI.PL_STRUCT_SIZE), bytes(384),
                       screen, decode_rows(screen), abi=ABI)


STATUS = {21: "bot Half-Troll              LV:1  DL:0"}


class ClassifyTest(unittest.TestCase):
    def mode(self, o: Observation, prompts=None) -> tuple[Mode, str]:
        return classify(o, ABI, COMMAND_RET, prompts)

    def test_command_needs_resident_return_and_status(self) -> None:
        self.assertEqual(self.mode(obs(STATUS, ret=COMMAND_RET)), (Mode.COMMAND, "command"))
        self.assertEqual(self.mode(obs({}, ret=COMMAND_RET)), (Mode.UNKNOWN, ""))

    def test_shifted_status_row_at_command_loop_triggers_game_finding(self) -> None:
        from moria_playtest.auditor import Auditor, Finding

        for row in (20, 22, 23):
            with self.subTest(row=row):
                shifted = obs({row: STATUS[21]}, ret=COMMAND_RET)
                shifted.mode, shifted.stage = self.mode(shifted)
                self.assertEqual((shifted.mode, shifted.stage), (Mode.UNKNOWN, "status_row_shifted"))
                self.assertEqual(Auditor().check(shifted, None),
                                 [Finding("status_row_shifted", "game",
                                          f"status line on row {row}, expected row 21")])
        elsewhere = obs({22: STATUS[21]}, ret=COMMAND_RET + 3)
        self.assertNotEqual(self.mode(elsewhere), (Mode.UNKNOWN, "status_row_shifted"))

    def test_genocides_type_prompt(self) -> None:
        """eff_genocide's "Type?" is answered with a creature letter, not
        cancelled as an unknown prompt (2026-11-05)."""
        self.assertEqual(self.mode(obs({0: "Type?"})), (Mode.GENOCIDE, "type"))   # no eff_genocide symbol
        lore = abimod.Abi(ABI.labels, ABI.consts, {"eff_genocide": [0xEE59]})
        c128 = obs({0: "Read which scroll (a-a)?", 1: "Type?"}, ret=0xEE63)   # the C128's screen, live
        c128.abi = lore
        self.assertEqual(classify(c128, lore, COMMAND_RET), (Mode.GENOCIDE, "type"))
        stale = obs({0: "Read which scroll (a-c)?", 1: "Type?"}, ret=0xE31E)   # the next read, not Genocide
        stale.abi = lore
        self.assertEqual(classify(stale, lore, COMMAND_RET), (Mode.ITEM, "which"))

    def test_spell_list_prompt_is_on_the_last_screen_row(self) -> None:
        """player_magic_select_overlay.s draws the list's prompt on
        SCREEN_ROWS - 1: row 24 on the C64, row 23 on the 24-row ports (the
        Apple IIe looped book, list, cancel until its budget ran out, M6)."""
        list_rows = {0: "Mage Book", 24: "Cast which? (a-d, ESC)"}
        self.assertEqual(self.mode(obs(list_rows)), (Mode.SPELL, "list"))
        rows24 = abimod.Abi(ABI.labels, {**ABI.consts, "hal_layout_screen_rows": 24}, {})
        apple = obs({0: "Mage Book", 23: "Cast which? (a-d, ESC)"})
        apple.abi = rows24
        self.assertEqual(classify(apple, rows24, COMMAND_RET), (Mode.SPELL, "list"))

    def test_more_and_any_key(self) -> None:
        self.assertEqual(self.mode(obs({0: "The Jackal hits you. -more-", **STATUS}, ret=0x2070)),
                         (Mode.DISMISS, "more"))
        self.assertEqual(self.mode(obs({18: "         Press any key"})), (Mode.DISMISS, "anykey"))

    def test_store_stages(self) -> None:
        menu = {0: " General Store", 5: " c) Ration of Food             3 GP", 19: " B)uy  S)ell  Q)uit"}
        self.assertEqual(self.mode(obs(menu)), (Mode.STORE, "menu"))
        self.assertEqual(self.mode(obs({**menu, 20: " Buy which item? (a-l)"})), (Mode.STORE, "buy_which"))
        self.assertEqual(self.mode(obs({**menu, 21: " Price: 3 gp. Buy? (Y/N)"})), (Mode.STORE, "buy_confirm"))
        self.assertEqual(self.mode(obs({**menu, 22: " Your pack is full."})), (Mode.STORE, "message"))
        self.assertEqual(self.mode(obs({**menu, 23: " You can't carry that much weight."})), (Mode.STORE, "message"))
        self.assertEqual(self.mode(obs({**menu, 21: " Your offer? (Q=cancel)"})), (Mode.STORE, "haggle"))

    def test_chargen_stages(self) -> None:
        self.assertEqual(self.mode(obs({18: " !     N)ew  L)oad  D)isk Setup       !"})),
                         (Mode.CHARGEN, "title"))
        self.assertEqual(self.mode(obs({18: "    N)ew      L)oad                     "})),
                         (Mode.CHARGEN, "title"))
        self.assertEqual(self.mode(obs({0: "   Choose your race"})), (Mode.CHARGEN, "race"))
        self.assertEqual(self.mode(obs({0: "   Character Info", 18: "Press any key"})),
                         (Mode.DISMISS, "info"))

    def test_death_flow(self) -> None:
        self.assertEqual(self.mode(obs({5: "* You have died *"})), (Mode.DEATH, "tombstone"))
        self.assertEqual(self.mode(obs({0: "    Disk Setup"}, flags=0x01)), (Mode.DEATH, "disk_setup"))
        self.assertEqual(self.mode(obs({0: "    Disk Setup"})), (Mode.UNKNOWN, ""))
        self.assertEqual(self.mode(obs({}, flags=0x01)), (Mode.DEATH, "other"))

    def test_item_prompt_and_its_list(self) -> None:
        self.assertEqual(self.mode(obs({0: "Wear which item (a-c)?"})), (Mode.ITEM, "which"))
        self.assertEqual(self.mode(obs({0: "Quaff which potion (a-a)?"})), (Mode.ITEM, "which"))   # M4 round 40
        self.assertEqual(self.mode(obs({0: "               Inventory", 2: " a) Brass Lantern"})),
                         (Mode.ITEM, "list"))
        self.assertEqual(self.mode(obs({0: "               Inventory", 18: "Press any key"})),
                         (Mode.DISMISS, "anykey"))
        self.assertEqual(self.mode(obs({0: "               Equipment", 2: " a) Weapon: Bastard Sword"})),
                         (Mode.ITEM, "list"))                       # Take off's "?" list
        self.assertEqual(self.mode(obs({0: "               Equipment", 18: "Press any key"})),
                         (Mode.DISMISS, "anykey"))                  # the 'e' display

    def test_unknown_gets_resident_label(self) -> None:
        self.assertEqual(self.mode(obs({0: "Direction?"}, ret=0x39F7), {0x39F7: "direction"}),
                         (Mode.DIRECTION, "direction"))
        self.assertEqual(self.mode(obs({}, ret=0x1195), {0x1195: "run_direction"}),
                         (Mode.UNKNOWN, "run_direction"))

    def test_hp_is_signed(self) -> None:
        self.assertEqual(obs({}, hp=-3).hp, -3)


class RoyalCrownTest(unittest.TestCase):
    def test_every_row_of_the_winners_crown_shares_one_center(self) -> None:
        """Maintainer, 2026-11-14: the victory crown's bottom row
        (*#######*#######*) sat a column left of the rest. Every row of
        core/6502/royal.s's crown is centered on the same column, as VMS
        death.inc's crown is, and keeps the rows' common width."""
        import re
        text = (launch.ROOT / "core" / "6502" / "royal.s").read_text()
        rows = re.findall(r'^royal_crown_\d+: \.text "([^"]*)"', text, re.M)
        self.assertEqual(len(rows), 7)
        self.assertEqual({len(row) for row in rows}, {len(rows[0])})
        centers = {(len(row) - len(row.lstrip()) + len(row.rstrip()) - 1) / 2 for row in rows}
        self.assertEqual(centers, {17.0}, rows)


class HelpersTest(unittest.TestCase):
    def test_derive_rng_is_deterministic_and_nonzero(self) -> None:
        self.assertEqual(derive_rng(5, 0), derive_rng(5, 0))
        self.assertNotEqual(derive_rng(5, 0), derive_rng(5, 1))
        self.assertTrue(any(derive_rng(5, 0)))

    def test_find_jsr(self) -> None:
        code = bytes([0xA9, 0x01, 0x20, 0xB9, 0x10, 0x60])
        self.assertEqual(find_jsr(code, 0x1178, 0x10B9), 0x1178 + 5)
        with self.assertRaises(RuntimeError):
            find_jsr(code, 0x1178, 0x1241)

    def test_find_jsr_to_any_of_several_targets_finds_the_first(self) -> None:
        code = bytes([0x20, 0x00, 0x30, 0x20, 0xB9, 0x10, 0x60])
        self.assertEqual(find_jsr(code, 0x1178, (0x10B9, 0x3000)), 0x1178 + 3)
        self.assertEqual(find_jsr(code, 0x1178, (0x10B9, 0x4000)), 0x1178 + 6)

    def test_c128_stops_inside_the_wait_loop(self) -> None:
        """The C128's key routines restore the MMU mode and common-RAM map
        helpers on entry: the driver stops at the wait loop's BEQ, after
        that, and returns through the loop's ``sta igk_key`` (M6 round m6d)."""
        from moria_playtest.game import Game

        igk_key = 0x270B
        body = bytes([0xEA, 0x20, 0x00, 0x30, 0x8A, 0x48, 0x98, 0x48,          # restore; push X, Y
                      0x20, 0x8C, 0x27, 0xF0, 0xFB,                              # jsr scan; beq poll
                      0x8D, igk_key & 0xFF, igk_key >> 8, 0x68, 0xA8, 0x68, 0xAA, 0x60])

        class Mon:
            def mem_get(self, start: int, length: int, bank: int = 0) -> bytes:
                return (body + bytes(128))[:length] if start in (0x26EC, 0x2990) else bytes(length)

        abi = abimod.Abi(labels={**ABI.labels, "igk_key": igk_key, "input_get_key": 0x26EC,
                                 "input_get_key_fast": 0x2990}, consts=ABI.consts, all_symbols={})
        game = Game(Mon(), abi, Path("."), port=C128)   # type: ignore[arg-type]
        self.assertEqual(game.key_stops(), (0x26EC + 11, 0x2990 + 11))
        self.assertEqual(game.key_exits, {0x26EC + 11: 0x26EC + 13, 0x2990 + 11: 0x2990 + 13})
        Mon.mem_get = lambda self, start, length, bank=0: bytes(length)   # not loaded: a cold boot
        self.assertEqual(Game(Mon(), abi, Path("."), port=C128).key_stops(), (0x26EC, 0x2990))   # type: ignore[arg-type]

    def test_a_boot_loader_stop_at_a_key_entry_is_not_the_title(self) -> None:
        """2026-11-13: every C128 boot of build d528b8f stopped in bootart128
        ($2800-$5930), one of whose instructions began at input_get_key_fast's
        $2975, and failed in resolve_sites (31 runs). boot() waits for the
        game's own code: its command reader calling a key routine."""
        from moria_playtest.game import Game

        art = bytes.fromhex("d0f3e607c608d0eb60860 8a21f205229".replace(" ", "")) + bytes(64)
        real = bytes.fromhex("a901854920752920 8e29".replace(" ", "")) + bytes(64)
        class Mon:
            loaded = False
            resumes = 0
            def resume(self) -> None:
                Mon.resumes += 1
                Mon.loaded = Mon.resumes >= 2       # the main program lands after the first stop
            def mem_get(self, start: int, length: int, bank: int = 0) -> bytes:
                return ((real if Mon.loaded else art) if start == 0x2930 else bytes(64))[:length]
            def registers(self) -> dict[str, int]:
                return {}

        abi = abimod.Abi(labels={**ABI.labels, "input_get_command": 0x2930, "input_get_key": 0x26B2,
                                 "input_get_key_fast": 0x2975}, consts=ABI.consts, all_symbols={})
        game = Game(Mon(), abi, Path("."), port=C128)   # type: ignore[arg-type]
        game.arm = lambda crash=True: None                                 # type: ignore[method-assign]
        game.arm_crash = lambda: None                                      # type: ignore[method-assign]
        game.key_exits = {0x2975: 0x2977}                                  # the loops found: no re-arm
        stops: list[int] = []
        def run(wall0: float) -> Observation:
            game.step += 1
            stops.append(Mon.resumes)
            return Observation(game.step, 0x2975, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
        game._run_to_input = run                                            # type: ignore[method-assign]
        resolved: list[bool] = []
        game.resolve_sites = lambda: resolved.append(Mon.loaded)           # type: ignore[method-assign]
        game.observe = lambda stop: "title"                                # type: ignore[method-assign]
        self.assertEqual(game.boot(), "title")
        self.assertEqual((stops, resolved, game.step), ([1, 2], [True], 1))   # the loader's stop passed over

    def test_a_cartridge_boots_from_reset_with_its_key_checkpoint_set(self) -> None:
        """2026-11-13, plus4-cart: VICE runs from launch, and the cartridge
        reached the title's key wait before the monitor had set its
        checkpoint; the title waited for a key forever (a step-0 hang, PC
        $DC02). boot() resets the machine once the key checkpoint is set
        (VICE's reset runs it, so no resume follows) and arms the KERNAL crash
        entries, which a cold boot runs through, at the title. A disk port
        loads for emulated seconds and boots as before."""
        from moria_playtest.game import Game

        abi = abimod.Abi(labels={**ABI.labels, "input_get_command": 0x19DB, "input_get_key": 0x1933},
                         consts=ABI.consts, all_symbols={})
        for port, expected in (
                (PLUS4_CART, ["cp $1933", "reset", "stop", "cp $FFF6"]),
                (PLUS4, ["cp $1933", "cp $FFF6", "resume", "stop"])):
            calls: list[str] = []
            class Mon:
                def bank(self, name: str) -> int:
                    return 0
                def load_register_ids(self) -> dict[str, int]:
                    return {}
                def checkpoint_list(self) -> list[object]:
                    return []
                def checkpoint_set(self, start: int, *args: object, **kwargs: object) -> int:
                    calls.append(f"cp ${start:04X}")
                    return len(calls)
                def reset(self) -> None:
                    calls.append("reset")
                def resume(self) -> None:
                    calls.append("resume")
                def mem_get(self, start: int, length: int, bank: int = 0) -> bytes:
                    return (bytes([0x20, 0x33, 0x19]) + bytes(length))[:length]
                def registers(self) -> dict[str, int]:
                    return {}

            game = Game(Mon(), abi, Path("."), port=port)   # type: ignore[arg-type]
            def run(wall0: float) -> Observation:
                calls.append("stop")
                return Observation(1, 0x1933, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
            game._run_to_input = run                                        # type: ignore[method-assign]
            game.resolve_sites = lambda: None                              # type: ignore[method-assign]
            game.observe = lambda stop: "title"                            # type: ignore[method-assign]
            self.assertEqual(game.boot(), "title")
            self.assertEqual(calls, expected, port.name)

    def test_c128_key_returns_through_the_routine_it_stopped_in(self) -> None:
        """The C128 scans the keyboard matrix itself (no KERNAL buffer): a key
        is returned from the routine stopped in, through its own exit."""
        from moria_playtest.game import Game
        from moria_playtest.vice import CMD_MEM_SET, CMD_REGISTERS_SET

        class Mon:
            def __init__(self) -> None:
                self.sent: list[tuple[str, object]] = []
            def send_mem_set(self, start: int, data: bytes, bank: int = 0) -> int:
                self.sent.append(("mem", (start, data)))
                return len(self.sent)
            def send_registers_set(self, values: dict[int, int]) -> int:
                self.sent.append(("regs", values))
                return len(self.sent)
            def send_resume(self) -> int:
                return 99
            def wait(self, request_id: int, command: int) -> None:
                assert command == (CMD_MEM_SET, CMD_REGISTERS_SET)[request_id - 1]
            def finish_resume(self, request_id: int) -> None:
                pass

        abi = abimod.Abi(labels={**ABI.labels, "igk_key": 0x270B}, consts=ABI.consts, all_symbols={})
        mon = Mon()
        game = Game(mon, abi, Path("."), port=C128)   # type: ignore[arg-type]
        game.reg_ids = {"A": 0, "PC": 3}
        game.key_exits = {0x26EC: 0x2707, 0x2990: 0x29C0}
        game._run_to_input = lambda wall0: "next"   # type: ignore[method-assign]
        game.last = Observation(1, 0x2990, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
        self.assertEqual(game.press(0x4E), "next")
        self.assertEqual(mon.sent, [("mem", (0x270B, b"\x4e")), ("regs", {0: 0x4E, 3: 0x29C0})])
        self.assertEqual(game.keylog, [0x4E])

    def test_the_first_press_after_a_c128_undump_waits_for_the_vdc(self) -> None:
        """x128's VDC replays every raster line up to a restored snapshot's
        clock on the first resume (2026-11-07: 256 s for 49.6e9 cycles): that
        press alone gets the time, by the snapshot's clock."""
        from moria_playtest.game import Game

        class Mon:
            response_timeout = 60.0
            def send_mem_set(self, start: int, data: bytes, bank: int = 0) -> int:
                return 1
            def send_registers_set(self, values: dict[int, int]) -> int:
                return 2
            def send_resume(self) -> int:
                return 3
            def wait(self, request_id: int, command: int) -> None:
                pass
            def finish_resume(self, request_id: int) -> None:
                pass

        abi = abimod.Abi(labels={**ABI.labels, "igk_key": 0x270B}, consts=ABI.consts, all_symbols={})
        mon = Mon()
        game = Game(mon, abi, Path("."), port=C128)   # type: ignore[arg-type]
        game.reg_ids = {"A": 0, "PC": 3}
        game.key_exits = {0x2990: 0x29C0}
        game.last = Observation(1, 0x2990, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
        budgets: list[tuple[float, float]] = []
        game._run_to_input = lambda wall0: budgets.append((mon.response_timeout, game.resume_budget))   # type: ignore
        game.catch_up = 50e9 / 1e9 * C128.undump_catch_up
        game.press(0x4E)
        game.press(0x4E)
        self.assertEqual(budgets, [(60.0 + 400.0, 60.0 + 400.0), (60.0, 60.0)])
        self.assertEqual(C64.undump_catch_up, 0.0)

    def test_c64_reu_cold_boot_uses_boot_emulated_seconds_then_restores_turn_limit(self) -> None:
        """The C64's 512 KB REU cold boot preloads the monster catalog, 13
        overlays and ITEM.CAT over stock 1541 IEC (~380 s emulated after
        Phase 4): boot() uses Port.boot_emulated_seconds (600 s) across its
        _run_to_input stops and restores the 300 s turn limit before the title."""
        from moria_playtest.game import Game

        self.assertEqual(C64.boot_emulated_seconds, 600.0)
        self.assertEqual(C64_NOREU.boot_emulated_seconds, 0.0)
        self.assertEqual(C64_CART.boot_emulated_seconds, 0.0)
        self.assertEqual(PLUS4.boot_emulated_seconds, 0.0)
        self.assertEqual(C128.boot_emulated_seconds, 0.0)

        abi = abimod.Abi(labels={**ABI.labels, "input_get_command": 0x19DB, "input_get_key": 0x1933},
                         consts=ABI.consts, all_symbols={})

        class Mon:
            def bank(self, name: str) -> int:
                return 0
            def load_register_ids(self) -> dict[str, int]:
                return {}
            def checkpoint_list(self) -> list[object]:
                return []
            def checkpoint_set(self, start: int, *args: object, **kwargs: object) -> int:
                return 1
            def resume(self) -> None:
                pass
            def mem_get(self, start: int, length: int, bank: int = 0) -> bytes:
                return (bytes([0x20, 0x33, 0x19]) + bytes(length))[:length]
            def registers(self) -> dict[str, int]:
                return {}

        seen: list[float] = []
        game = Game(Mon(), abi, Path("."), port=C64)   # type: ignore[arg-type]
        def run(wall0: float) -> Observation:
            seen.append(game.hang_emulated_seconds)
            return Observation(1, 0x1933, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
        game._run_to_input = run                                        # type: ignore[method-assign]
        game.resolve_sites = lambda: seen.append(game.hang_emulated_seconds)   # type: ignore[method-assign]
        game.observe = lambda stop: "title"                            # type: ignore[method-assign]
        self.assertEqual(game.boot(), "title")
        self.assertEqual(seen, [600.0, 300.0])
        self.assertEqual(game.hang_emulated_seconds, 300.0)

        def fail(wall0: float) -> Observation:
            seen.append(game.hang_emulated_seconds)
            raise RuntimeError("boom")
        game._run_to_input = fail                                       # type: ignore[method-assign]
        with self.assertRaises(RuntimeError):
            game.boot()
        self.assertEqual(game.hang_emulated_seconds, 300.0)

        custom = Game(Mon(), abi, Path("."), port=C64, hang_emulated_seconds=900.0)   # type: ignore[arg-type]
        custom_seen: list[float] = []
        def run_custom(wall0: float) -> Observation:
            custom_seen.append(custom.hang_emulated_seconds)
            return Observation(1, 0x1933, 0xF0, 0, 0, 0, bytes(256), b"", b"", b"", [])
        custom._run_to_input = run_custom                               # type: ignore[method-assign]
        custom.resolve_sites = lambda: None                            # type: ignore[method-assign]
        custom.observe = lambda stop: "title"                          # type: ignore[method-assign]
        self.assertEqual(custom.boot(), "title")
        self.assertEqual(custom_seen, [900.0])
        self.assertEqual(custom.hang_emulated_seconds, 900.0)

    def test_snapshot_cpu_clock(self) -> None:
        hdr = b"VICE Snapshot File\x1a" + bytes([3, 1]) + b"VIC20".ljust(16, b"\x00")
        ver = b"VICE Version\x1a" + bytes(8)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "s.vsf"
            for prefix in (hdr + ver, hdr):
                for name, clk in ((b"MAINCPU", 286899223), (b"MAINVIC20CPU", 40006252261)):
                    module = name.ljust(16, b"\x00") + bytes([1, 4]) + struct.pack("<I", 125) + struct.pack("<Q", clk) + bytes(125 - 30)
                    path.write_bytes(prefix + module + bytes(16))
                    self.assertEqual(snapshot_cpu_clock(path), clk)
            # Preceding memory module payload containing fake MAINCPU bytes must be skipped, not matched.
            bogus_payload = b"MAINCPU".ljust(16, b"\x00") + bytes([1, 4]) + struct.pack("<I", 64) + struct.pack("<Q", 999)
            mem_mod = b"VIC20MEM".ljust(16, b"\x00") + bytes([1, 1]) + struct.pack("<I", 22 + len(bogus_payload)) + bogus_payload
            vic_mod = b"MAINVIC20CPU".ljust(16, b"\x00") + bytes([1, 5]) + struct.pack("<I", 105) + struct.pack("<Q", 40006252261) + bytes(75)
            path.write_bytes(hdr + ver + mem_mod + vic_mod)
            self.assertEqual(snapshot_cpu_clock(path), 40006252261)
            for bad in (
                b"NOT A VSF HEADER",
                hdr + ver,
                hdr + ver + b"MAINVIC20CPU".ljust(16, b"\x00") + bytes([1, 5]) + struct.pack("<I", 105) + bytes(8),
                hdr + ver + b"MAINVIC20CPU".ljust(16, b"\x00") + bytes([1, 5]) + struct.pack("<I", 29) + bytes(7),
            ):
                path.write_bytes(bad)
                with self.assertRaises(RuntimeError):
                    snapshot_cpu_clock(path)

    def test_screen_codes(self) -> None:
        self.assertEqual("".join(screen_code_to_char(c) for c in (0x00, 0x01, 0x41, 0x3E, 0x81)), "@aA>a")

    def test_first_step_avoids_town_store_doors(self) -> None:
        cols, rows = 5, 3
        tiles = bytearray([0x10] * 15)
        for x in range(5):
            tiles[1 * cols + x] = 0x00
        tiles[1 * cols + 2] = 0x70   # open door: a store entrance in town
        tiles[0 * cols + 2] = 0x00
        tiles[0 * cols + 1] = 0x00
        tiles[0 * cols + 3] = 0x00
        tiles[1 * cols + 4] = 0x90
        def walk(in_town: bool) -> list[tuple[int, int]]:
            pos, path = (0, 1), []
            while pos != (4, 1) and len(path) < 10:
                step = nav.first_step(bytes(tiles), cols, rows, pos, {(4, 1)}, in_town=in_town)
                assert step is not None
                pos = (pos[0] + step[0], pos[1] + step[1])
                path.append(pos)
            return path

        town = walk(True)
        self.assertEqual(town[-1], (4, 1))
        self.assertNotIn((2, 1), town)
        self.assertEqual(len(walk(False)), 4)


class AbiTableTest(unittest.TestCase):
    def test_const_parsing(self) -> None:
        self.assertEqual(abimod.parse_value("$c000"), 0xC000)
        self.assertEqual(abimod.parse_value("%101"), 5)
        self.assertEqual(abimod.parse_value("56"), 56)

    @unittest.skipUnless(abimod.C64_VS.exists(), "C64 build symbols not present")
    def test_table_matches_build_and_sources(self) -> None:
        self.assertEqual(abimod.check(), [])

    def test_the_key_wait_window_ends_past_input_get_key(self) -> None:
        # 708f3df moved the Apple's igk_key, the window's end, from the byte
        # after input_get_key to $0339: every Apple IIe run's boot an error.
        for port in (APPLE2, ATARI8, BBCMASTER):
            with self.subTest(port=port.name):
                source = abimod.ROOT / port.labels["input_get_key"]
                self.assertEqual(port.labels.get(port.key_wait_end), port.labels["input_get_key"])
                lines = source.read_text(encoding="utf-8").splitlines()
                start = lines.index("input_get_key:")
                end = next((n for n, line in enumerate(lines) if line.split(":", 1)[0] == port.key_wait_end
                            and ":" in line), None)
                self.assertIsNotNone(end, f"{port.key_wait_end}: not a label in {source.name}")
                self.assertGreater(end, start)

    def test_a_window_ending_before_it_begins_is_refused(self) -> None:
        from moria_playtest import mame
        abi = abimod.Abi({"input_get_key": 0x1000, "input_wait_release": 0x1020}, {}, {})
        self.assertEqual(mame.MameGame.tap_spec(abi, APPLE2), "latch,C000,1000,101F")
        abi = abimod.Abi({"input_get_key": 0x1000, "input_wait_release": 0x0339}, {}, {})
        with self.assertRaises(ValueError):
            mame.MameGame.tap_spec(abi, APPLE2)


def d64_image(files: dict[str, bytes]) -> bytes:
    """A 35-track D64 holding ``files`` as closed PRGs: the directory on 18/1
    (one entry per file, a second directory sector after eight), each file's
    data on consecutive sectors of tracks 1-17."""
    image = bytearray(174848)
    free = ((track, sector) for track in range(1, 18) for sector in range(21))
    entries = []
    for name, data in files.items():
        chunks = [data[i:i + 254] for i in range(0, len(data), 254)] or [b""]
        sectors = [next(free) for _ in chunks]
        for index, (chunk, (track, sector)) in enumerate(zip(chunks, sectors)):
            link = sectors[index + 1] if index + 1 < len(chunks) else (0, len(chunk) + 1)
            at = launch.d64_offset(track, sector)
            image[at:at + 2 + len(chunk)] = bytes(link) + chunk
        entries.append(bytes([0x82, *sectors[0]]) + name.upper().encode().ljust(16, b"\xa0"))
    for page, start in enumerate(range(0, len(entries), 8)):
        at = launch.d64_offset(18, 1 + page)
        more = start + 8 < len(entries)
        image[at:at + 2] = bytes([18, 2 + page] if more else [0, 0xFF])
        for slot, entry in enumerate(entries[start:start + 8]):
            image[at + slot * 32 + 2:at + slot * 32 + 2 + len(entry)] = entry
    return bytes(image)


class CreatureFlagTest(unittest.TestCase):
    """The shipped tier data carries Umoria's flags (tools/parse_creatures.py
    map_mflags): CD_ANIMAL and CD_DRAGON for the slays, CM_MULTIPLY for
    breeding. Until 2026-10-25 animal came from CD_FROST, dragon from
    CD_ANIMAL, and nothing bred."""

    CF_ANIMAL, CF_DRAGON, CF_GROUP, CF_BREEDER = 0x08, 0x10, 0x20, 0x40   # core/6502/monster.s

    def flags(self) -> dict[str, int]:
        from moria_playtest import knowledge
        return {name: f for names, tables in knowledge._tiers() for name, f in zip(names, tables["mflags"])}

    def test_breeders_animals_and_dragons(self) -> None:
        flags = self.flags()
        self.assertTrue(flags["White Worm mass"] & self.CF_BREEDER)   # Umoria cmove 0x00200022
        self.assertTrue(flags["Jackal"] & self.CF_ANIMAL)
        self.assertFalse(flags["Jackal"] & self.CF_DRAGON)
        self.assertTrue(flags["Young Blue Dragon"] & self.CF_DRAGON)
        self.assertFalse(flags["Kobold"] & (self.CF_ANIMAL | self.CF_BREEDER))

    def test_no_packs_upstream_has_none(self) -> None:
        self.assertFalse(any(f & self.CF_GROUP for f in self.flags().values()))


class EarlyCreatureTest(unittest.TestCase):
    """Thirty DL 1-5 creatures added to tier 1 (2026-10-25; Umoria
    data_creatures.cpp): Moria8 had shipped only Kobold, White Worm mass and
    Floating Eye there. They come after tier 1's original 24, so the
    tier-local indices that saves and tests use did not move."""

    ADDED = ("Giant White Centipede", "Giant Yellow Centipede", "White Icky-Thing",
             "Large White Snake", "Giant White Mouse",
             # the second batch, the same day (25 DL 1-5 creatures)
             "Large Brown Snake", "Grey Mushroom patch", "Blubbering Icky-Thing", "Metallic Green Centipede",
             "Novice Warrior", "Novice Rogue", "Giant Green Frog", "Blue Yeek", "Large Black Snake",
             "White Harpy", "Yellow Mushroom patch", "Metallic Blue Centipede", "Scruffy-Looking Hobbit",
             "Huge Brown Bat", "Giant White Ant", "Metallic Red Centipede", "Large Green Snake",
             "Drooling Harpy", "Radiation Eye", "Giant Black Centipede", "Giant Blue Centipede",
             "Large Grey Snake", "Black Yeek", "Grey Icky-Thing", "Giant Black Frog")

    def tier1(self):
        from moria_playtest import knowledge
        names, tables = knowledge._tiers()[1]      # tier0.s is the town
        return list(names), tables

    def test_added_after_the_original_members(self) -> None:
        names, tables = self.tier1()
        self.assertEqual(len(names), 54)
        self.assertEqual(tuple(names[24:]), self.ADDED)
        self.assertEqual(names[:3], ["Kobold", "White Worm mass", "Floating Eye"])   # unmoved
        self.assertTrue(all(1 <= tables["level"][i] <= 5 for i in range(24, 54)))

    def test_tier_2_keeps_its_original_order(self) -> None:
        from moria_playtest import knowledge
        names, _ = knowledge._tiers()[2]
        self.assertEqual(len(names), 35)
        self.assertEqual(tuple(names[32:]), ("Black Yeek", "Grey Icky-Thing", "Giant Black Frog"))   # DL 5 joins tier 2

    def test_upstream_stats(self) -> None:
        names, tables = self.tier1()
        mouse, snake = names.index("Giant White Mouse"), names.index("Large White Snake")
        self.assertEqual((tables["hd_num"][mouse], tables["hd_sides"][mouse], tables["ac"][mouse]), (1, 3, 4))
        self.assertTrue(tables["mflags"][mouse] & CreatureFlagTest.CF_BREEDER)        # Umoria 0x0020000A
        self.assertEqual((tables["hd_num"][snake], tables["hd_sides"][snake], tables["ac"][snake]), (3, 6, 30))


class C64VariantTest(unittest.TestCase):
    """Maintainer, 2026-11-12: the C64 with an REU, without one and as the
    EasyFlash cartridge are separate build-queue platforms with their own
    stats; the cartridge reads and writes saves on the disk in drive 8 as
    the disk build does, and VICE needs only -cartcrt to boot it."""

    def test_the_three_machines(self) -> None:
        self.assertIn("-reu", C64.resource_args)
        for port in (C64_NOREU, C64_CART):
            self.assertNotIn("-reu", port.resource_args)
            self.assertNotIn("-reusize", port.resource_args)
            self.assertEqual(port.platform, "c64")              # the C64's sources and policies
            self.assertIn(port.name, PORTS)
        self.assertIn("+easyflashcrtwrite", C64_CART.resource_args)
        self.assertEqual(C64.platform, "c64")
        self.assertEqual((C64_NOREU.out, C64_NOREU.disk, C64_NOREU.cartridge), (C64.out, C64.disk, ""))
        self.assertEqual((C64_CART.out, C64_CART.disk, C64_CART.cartridge), ("c64-cart", C64.disk, "moria8-c64.crt"))
        self.assertEqual(C64_CART.disk_target.split(), ["disk64", "cartridge64"])

    def test_the_cartridge_boots_with_the_disk_in_drive_8(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            w0, w1 = root / "w0", root / "w1"
            w0.mkdir()
            w1.mkdir()
            disk, cart = root / "moria8-c64.d64", root / "moria8-c64.crt"
            disk.write_bytes(b"d"), cart.write_bytes(b"c")
            launched: list[list[str]] = []

            def popen(args, **kw):
                launched.append(list(args))
                return mock.Mock(poll=lambda: None)
            with mock.patch.object(launch, "find_vice", return_value="x64sc"), \
                    mock.patch.object(launch, "write_vice_config", return_value=root / "vicerc"), \
                    mock.patch.object(launch.subprocess, "Popen", side_effect=popen), \
                    mock.patch.object(launch, "ViceMonitor"):
                launch.ViceProcess(0, w0, disk, 6600, target=C64_CART, cartridge=cart).start(autostart=True)
                launch.ViceProcess(1, w1, disk, 6601, target=C64_NOREU).start(autostart=True)
            ef, noreu = launched
            scratch_cart = w0 / "cartridge.crt"
            self.assertIn("+easyflashcrtwrite", ef)
            self.assertEqual(ef.count("+easyflashcrtwrite"), 1)
            self.assertEqual(ef[-4:], ["-cartcrt", str(scratch_cart), "-8", str(disk)])
            self.assertNotEqual(ef[ef.index("-cartcrt") + 1], str(cart))
            self.assertEqual(scratch_cart.read_bytes(), b"c")
            self.assertNotIn("-autostart", ef)                       # the cartridge boots, the disk waits in drive 8
            self.assertNotIn("-reu", ef)
            self.assertEqual(noreu[-2:], ["-autostart", str(disk)])
            self.assertNotIn("-reu", noreu)

    def test_c64_cart_guard_adds_easyflashcrtwrite_and_isolates_crt(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            w0, w1, w2 = root / "w0", root / "w1", root / "w2"
            for d in (w0, w1, w2):
                d.mkdir()
            disk, cart = root / "moria8-c64.d64", root / "moria8-c64.crt"
            disk.write_bytes(b"d"), cart.write_bytes(b"c")
            self_cart = w2 / "cartridge.crt"
            self_cart.write_bytes(b"c2")
            launched: list[list[str]] = []

            def popen(args, **kw):
                launched.append(list(args))
                return mock.Mock(poll=lambda: None)
            with mock.patch.object(launch, "find_vice", return_value="vice"), \
                    mock.patch.object(launch, "write_vice_config", return_value=root / "vicerc"), \
                    mock.patch.object(launch.subprocess, "Popen", side_effect=popen), \
                    mock.patch.object(launch, "ViceMonitor"):
                # Even without C64_CART resource_args, a C64 cartridge launch gets +easyflashcrtwrite and a scratch copy.
                launch.ViceProcess(0, w0, disk, 6600, target=C64, cartridge=cart).start(autostart=True)
                # Non-C64 cartridges get a scratch copy without C64-only +easyflashcrtwrite.
                launch.ViceProcess(1, w1, disk, 6601, emulator="x128", target=C128_CART, cartridge=cart).start(autostart=True)
                # Reusing an existing scratch copy in workdir does not raise SameFileError.
                launch.ViceProcess(2, w2, disk, 6602, target=C64_CART, cartridge=self_cart).start(autostart=True)
            c64_args, c128_args, same_args = launched
            self.assertIn("+easyflashcrtwrite", c64_args)
            self.assertEqual(c64_args[-4:], ["-cartcrt", str(w0 / "cartridge.crt"), "-8", str(disk)])
            self.assertNotIn("+easyflashcrtwrite", c128_args)
            self.assertEqual(c128_args[-4:], ["-cartcrt", str(w1 / "cartridge.crt"), "-8", str(disk)])
            self.assertIn("+easyflashcrtwrite", same_args)
            self.assertEqual(same_args[-4:], ["-cartcrt", str(self_cart), "-8", str(disk)])
            self.assertEqual(self_cart.read_bytes(), b"c2")

    def test_a_stale_cartridge_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            out = root / "c64-cart"
            out.mkdir()
            prg = out / "moria8.prg"
            prg.write_bytes(b"p")
            build = launch.Build(root / "moria8-c64.d64", prg, out / "main.vs", "c64-cart")
            (root / "moria8-c64.d64").write_bytes(b"d")
            with self.assertRaisesRegex(launch.StaleDisk, "moria8-c64.crt is missing"):
                launch.check_disk(build)
            cart = root / "moria8-c64.crt"
            cart.write_bytes(b"c")
            launch.check_disk(build)                                 # newer than the program: fine
            mtime = prg.stat().st_mtime
            os.utime(cart, (mtime - 10, mtime - 10))
            with self.assertRaisesRegex(launch.StaleDisk, "moria8-c64.crt is missing or older"):
                launch.check_disk(build)
            os.utime(cart, (mtime + 1, mtime + 1))
            (root / "moria8-c64.d64").unlink()
            with self.assertRaisesRegex(launch.StaleDisk, r"moria8-c64\.d64 is missing.*make disk64 cartridge64"):
                launch.check_disk(build)

    def test_variants_use_the_c64_save_versions(self) -> None:
        from moria_playtest import queue
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            hal = home / "builds" / "b" / "platforms" / "commodore" / "c64" / "hal"
            hal.mkdir(parents=True)
            (hal / "storage_policy.s").write_text(".const hal_storage_save_version = $22\n")
            self.assertEqual(queue.save_versions("b", "c64-cart", home), (0x22, 0x22))
            self.assertEqual(queue.save_versions("b", "c64-cart", home), queue.save_versions("b", "c64", home))


class CommodoreAndX16CartridgeTest(unittest.TestCase):
    """Maintainer, 2026-11-13: the Plus/4 and the C128 play disk and
    cartridge, the X16 only its cartridge. The Plus/4's c264 magic cart and
    the C128's Magic Desk 128 boot as the C64's EasyFlash; xplus4 exits
    restoring a snapshot taken with its cartridge, so that port boots each
    character. The X16 cartridge boots under the testbench as
    platforms/cx16/test_cartridge.py does it."""

    def test_the_ports(self) -> None:
        for port, base, cart, target in ((PLUS4_CART, PLUS4, "moria8-plus4.crt", "diskplus4 cartridgeplus4"),
                                         (C128_CART, C128, "moria8-c128.crt", "disk128 cartridge128")):
            self.assertIn(port.name, PORTS)
            self.assertEqual(port.platform, base.name)
            self.assertEqual((port.out, port.disk, port.cartridge), (f"{base.name}-cart", base.disk, cart))
            self.assertEqual(port.disk_target, target)
        self.assertFalse(PLUS4_CART.snapshots)
        self.assertIn("-reu", C128.resource_args)
        self.assertNotIn("-reu", C128_CART.resource_args)                 # the cartridge holds the overlays
        self.assertIn(C128_256K.name, PORTS)
        self.assertEqual(C128_256K.platform, C128.name)
        self.assertEqual((C128_256K.out, C128_256K.disk, C128_256K.disk_target, C128_256K.cartridge),
                         ("c128", C128.disk, "disk128", ""))
        self.assertIn("-c128fullbanks", C128_256K.resource_args)
        self.assertGreater(C128_256K.resource_args.index("-c128fullbanks"),
                           C128_256K.resource_args.index("-default"))
        self.assertNotIn("-reu", C128_256K.resource_args)
        self.assertEqual((CX16_CART.platform, CX16_CART.backend, CX16_CART.cartridge), ("cx16", "x16", "moria8-cx16.crt"))
        self.assertIn("cx16_preload_banks", CX16_CART.labels)

    def test_x16emu_boots_a_signature_less_copy_with_an_empty_fsroot(self) -> None:
        from unittest import mock
        from moria_playtest import x16
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cart = root / "moria8-cx16.crt"
            cart.write_bytes(bytes(x16.CART_SIGNATURE) + b"CX16" + bytes(16))
            launched: list[list[str]] = []

            def popen(args, **kw):
                launched.append(list(args))
                return mock.Mock(stdin=None, stdout=mock.Mock(fileno=lambda: 0))
            with mock.patch.object(x16.subprocess, "Popen", side_effect=popen), \
                    mock.patch.object(x16.os, "set_blocking"), mock.patch.object(x16.X16Process, "ready"):
                x16.X16Process(0, root, root / "cx16-cart", CX16_CART, cartridge=cart).start_x16("x16emu", "rom.bin")
                x16.X16Process(1, root, root / "cx16", CX16).start_x16("x16emu", "rom.bin")
            booted, disk = launched
            media = root / "testbench.crt"
            self.assertEqual(booted[booted.index("-cart") + 1], str(media))
            self.assertEqual(media.read_bytes()[x16.CART_SIGNATURE], 0)            # the ROM stops at the testbench
            self.assertEqual(cart.read_bytes()[x16.CART_SIGNATURE], ord("C"))      # the build's own untouched
            self.assertEqual(list((root / "fsroot").iterdir()), [])               # saves only: no program files
            self.assertEqual(disk[disk.index("-fsroot") + 1], str(root / "cx16"))  # the disk build as before
            self.assertNotIn("-cart", disk)

    def test_cx16_cartridge_check_disk_validates_crt_freshness(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            out = root / "cx16-cart"
            out.mkdir()
            prg = out / "MORIA8.PRG"
            prg.write_bytes(b"p")
            build = launch.Build.from_out(root, CX16_CART)
            self.assertTrue(build.disk.is_dir())
            with self.assertRaisesRegex(launch.StaleDisk, r"moria8-cx16\.crt is missing"):
                launch.check_disk(build)
            cart = root / "moria8-cx16.crt"
            cart.write_bytes(b"c")
            mtime = prg.stat().st_mtime
            os.utime(cart, (mtime - 10, mtime - 10))
            with self.assertRaisesRegex(launch.StaleDisk, r"moria8-cx16\.crt is missing or older"):
                launch.check_disk(build)
            os.utime(cart, (mtime + 1, mtime + 1))
            launch.check_disk(build)


class Atari8CartridgeTest(unittest.TestCase):
    """Maintainer, 2026-11-12: the Atari 8-bit MaxFlash cartridge is its own
    build-queue platform, as the C64's EasyFlash is: MAME boots the .car
    (-cart1) with the disk build's disk in drive 1 for saves."""

    def test_the_port(self) -> None:
        self.assertIn(ATARI8_CART.name, PORTS)
        self.assertEqual(ATARI8_CART.platform, "atari8")
        self.assertEqual((ATARI8_CART.out, ATARI8_CART.disk, ATARI8_CART.cartridge),
                         ("atari8-cart", ATARI8.disk, "moria8-atari8.car"))
        self.assertEqual(ATARI8_CART.disk_target.split(), ["diskatari8", "cartridgeatari8"])
        self.assertEqual((ATARI8_CART.backend, ATARI8_CART.mame_machine), (ATARI8.backend, ATARI8.mame_machine))

    def test_mame_boots_the_cartridge_with_the_disk_in_drive_1(self) -> None:
        from unittest import mock
        from moria_playtest import mame
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            disk, cart = root / "moria8-atari8.atr", root / "moria8-atari8.car"
            launched: list[list[str]] = []

            def popen(args, **kw):
                launched.append(list(args))
                return mock.Mock(poll=lambda: None)
            with mock.patch.object(mame.subprocess, "Popen", side_effect=popen), \
                    mock.patch.object(mame.MameProcess, "_open", return_value=None):
                mame.MameProcess(0, root, disk, ATARI8_CART, cartridge=cart).start([], "")
                mame.MameProcess(1, root, disk, ATARI8).start([], "")
            car, plain = launched
            at = car.index("-cart1")
            self.assertEqual(car[at:at + 4], ["-cart1", str(cart), "-flop1", str(disk)])
            self.assertNotIn("-cart1", plain)
            self.assertIn("-flop1", plain)

    def test_it_uses_the_atari_save_versions(self) -> None:
        from moria_playtest import queue
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            hal = home / "builds" / "b" / "platforms" / "atari8" / "hal"
            hal.mkdir(parents=True)
            (hal / "storage_policy.s").write_text(".const hal_storage_save_version = $22\n")
            self.assertEqual(queue.save_versions("b", "atari8-cart", home), (0x22, 0x22))
            self.assertEqual(queue.save_versions("b", "atari8-cart", home), queue.save_versions("b", "atari8", home))


class DiskCheckTest(unittest.TestCase):
    """The harness refuses a disk not written from the program and symbols it
    reads (a stale disk after `make test` failed every worker at boot)."""

    def test_reads_every_file_across_directory_sectors(self) -> None:
        files = {f"f{n}": bytes(range(n % 256)) * (n + 1) for n in range(10)}
        files["big"] = bytes(range(256)) * 3   # several sectors, last one partly used
        self.assertEqual(launch.d64_files(d64_image(files)), files)

    def build(self, tmp: Path, disk_files: dict[str, bytes]) -> launch.Build:
        out = tmp / "c64"
        out.mkdir()
        for source in launch.C64_DISK_FILES.values():
            (out / source).write_bytes(source.encode() * 40)
        (tmp / "moria8-c64.d64").write_bytes(d64_image(disk_files))
        return launch.Build(tmp / "moria8-c64.d64", out / "moria8.prg", out / "main.vs")

    def test_matching_disk_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            disk = {name: source.encode() * 40 for name, source in launch.C64_DISK_FILES.items()}
            launch.check_disk(self.build(Path(tmp), disk))

    def test_stale_or_missing_file_names_it(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            disk = {name: source.encode() * 40 for name, source in launch.C64_DISK_FILES.items()}
            disk["moria64"] = b"old program"
            del disk["64.town"]
            with self.assertRaisesRegex(launch.StaleDisk, r"\(64\.town, moria64\); rebuild"):
                launch.check_disk(self.build(Path(tmp), disk))

    @unittest.skipUnless(launch.C64_DISK.exists(), "C64 disk not present")
    def test_shipping_disk_reads_every_file(self) -> None:
        self.assertEqual(set(launch.d64_files(launch.C64_DISK.read_bytes())), set(launch.C64_DISK_FILES))

    def test_crash_entry_needs_the_rom_visible(self) -> None:
        """A KERNAL crash entry is a crash only with the ROM banked in: the
        C64 reads $01 bit 1, the Plus/4 TED $FF13 bit 0."""
        from moria_playtest.game import Game
        from moria_playtest.ports import C64
        from moria_playtest.vice import StopInfo

        class Mon:
            ff13 = 0xD4
            def mem_get(self, start: int, length: int, bank: int = 0) -> bytes:
                assert (start, length, bank) == (0xFF13, 1, 6)
                return bytes([self.ff13])

        mon = Mon()
        plus4 = Game(mon, ABI, Path("."), port=PLUS4)   # type: ignore[arg-type]
        plus4.io = 6
        stop = StopInfo(pc=0xFFF6, registers={})
        self.assertIsNone(plus4._rom_status(stop))
        mon.ff13 = 0xD5
        self.assertEqual(plus4._rom_status(stop), "$FF13=$D5")
        c64 = Game(mon, ABI, Path("."), port=C64)   # type: ignore[arg-type]
        c64.reg_ids = {"01": 56}
        self.assertIsNone(c64._rom_status(StopInfo(pc=0xFCE2, registers={56: 0x35})))
        self.assertEqual(c64._rom_status(StopInfo(pc=0xFCE2, registers={56: 0x37})), "$01=$37")

    def test_plus4_shipping_disk_reads_every_file(self) -> None:
        build = launch.Build.shipping(PLUS4)
        if not build.disk.exists():
            self.skipTest("Plus/4 disk not present")
        self.assertEqual(set(launch.d64_files(build.disk.read_bytes())), set(PLUS4.disk_files))

    def test_d71_second_side_follows_the_first(self) -> None:
        self.assertEqual(launch.d64_offset(36, 0), launch.D64_SIZE)
        self.assertEqual(launch.d64_offset(53, 2), launch.D64_SIZE + launch.d64_offset(18, 2))

    def test_c128_shipping_disk_reads_every_file(self) -> None:
        build = launch.Build.shipping(C128)
        if not build.disk.exists():
            self.skipTest("C128 disk not present")
        self.assertEqual(set(launch.d64_files(build.disk.read_bytes())), set(C128.disk_files))
        launch.check_disk(build)

    def test_plus4_stale_disk_names_its_make_target(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "plus4"
            out.mkdir()
            for source in PLUS4.disk_files.values():
                (out / source).write_bytes(source.encode() * 40)
            disk = {name: source.encode() * 40 for name, source in PLUS4.disk_files.items()}
            disk["4.bank"] = b"old"
            (Path(tmp) / PLUS4.disk).write_bytes(d64_image(disk))
            build = launch.Build.from_out(Path(tmp), PLUS4)
            with self.assertRaisesRegex(launch.StaleDisk, r"\(4\.bank\); rebuild it with `make diskplus4`"):
                launch.check_disk(build)



class Apple2Test(unittest.TestCase):
    """The Apple IIe's 80-column text page and keyboard (mame.py)."""

    def test_text_page_decodes_through_the_game_character_map(self) -> None:
        from moria_playtest.mame import a2_char_map, apple2_text
        main, aux = bytearray(b"\xa0" * 0x400), bytearray(b"\xa0" * 0x400)
        text = [0x14, 0x08, 0x05, 0x20, 0x00, 0x3E, 0x44, 0x4C, 0x3A]   # "the @>DL:" in screen codes
        row = 21   # (21 & 7) * $80 + (21 >> 3) * $28
        for col, code in enumerate(text):
            (aux if col % 2 == 0 else main)[(row & 7) * 0x80 + (row >> 3) * 0x28 + col // 2] = a2_char_map(code)
        rows = decode_rows(apple2_text(bytes(main), bytes(aux)), 80)
        self.assertEqual(len(rows), 25)
        self.assertEqual(rows[21][:9], "the @>DL:")
        self.assertEqual(rows[24].strip(), "")

    def test_keys_are_the_ones_input_translate_maps_back(self) -> None:
        from moria_playtest.mame import apple2_keys
        self.assertEqual(apple2_keys(0x4E), ord("n"))     # unshifted letter
        self.assertEqual(apple2_keys(0xCE), ord("N"))     # shifted letter
        self.assertEqual(apple2_keys(0x9D), 0x08)         # cursor left
        self.assertEqual(apple2_keys(0x3E), ord(">"))
        self.assertEqual(apple2_keys(0x0D), 0x0D)



class X16MapTest(unittest.TestCase):
    """The X16 keeps its own copy of the map and rereads what can have
    changed: a byte a testbench command made the whole map cost each
    driver a core (M6)."""

    def game(self):
        from types import SimpleNamespace
        from moria_playtest.x16 import X16Game
        cols, rows, base = 198, 66, 0xA000
        tiles = bytearray(cols * rows)
        zp = {0x60: 60, 0x61: 20, 0x2B: 100, 0x2C: 30, 0x34: 1}   # view x/y, player x/y, dlvl

        class Mon:
            read = 0

            def _run(self, commands):
                return [zp[int(c.split()[1], 16)] for c in commands]

            def mem_get(self, start, length, bank):
                assert bank == ("map", 0)
                Mon.read += length
                return bytes(tiles[start - base:start - base + length])

        game = X16Game.__new__(X16Game)
        game.abi = SimpleNamespace(hal_layout_map_cols=cols, hal_layout_map_rows=rows, MAP_BASE=base,
                                   hal_layout_viewport_w=78, hal_layout_viewport_h=18,
                                   zp_view_x=0x60, zp_view_y=0x61, zp_player_x=0x2B, zp_player_y=0x2C,
                                   zp_player_dlvl=0x34)
        game.mon, game.keylog, game.step = Mon(), [], 1
        game.map, game.map_dlvl, game.map_step, game.map_keys = None, 0, 0, 0
        return game, tiles, zp, Mon, cols

    def test_rereads_what_can_have_changed(self) -> None:
        game, tiles, zp, mon, cols = self.game()
        self.assertEqual(len(game.read_map()), cols * 66)
        self.assertEqual(mon.read, cols * 66)                           # first: the whole map
        near, room, far = 30 * cols + 100, 30 * cols + 124, 60 * cols + 5
        tiles[near] = tiles[room] = tiles[far] = 0x0C
        game.keylog += [ord("L")]
        game.step += 1
        mon.read = 0
        tiles_seen = game.read_map()
        self.assertEqual((tiles_seen[near], tiles_seen[room], tiles_seen[far]), (0x0C, 0x0C, 0))
        self.assertLess(mon.read, cols * 66 // 4)                        # a move: the view and the room
        game.keylog += [ord("R"), ord("a")]                              # read a scroll: anything may change
        game.step += 1
        self.assertEqual(game.read_map()[far], 0x0C)
        tiles[far] = 0
        zp[0x34] = 2                                                     # a new level
        game.keylog += [ord("L")]
        game.step += 1
        self.assertEqual(game.read_map()[far], 0)


class X16SeedTest(unittest.TestCase):
    """seed_title also sets VIA1's timers: rng_seed mixes them into the RNG
    when 'N' starts a game, and a stock x16emu leaves them host-timing
    dependent at the title."""

    def test_seed_title_sets_the_entropy_timers(self) -> None:
        from types import SimpleNamespace
        from moria_playtest.game import derive_rng
        from moria_playtest.x16 import X16Game
        writes = []

        class Mon:
            def mem_set(self, start, data, bank=("cpu", 0)):
                writes.append((start, bytes(data)))

        game = X16Game.__new__(X16Game)
        game.abi, game.mon, game.ram = SimpleNamespace(zp_rng_0=0x1A), Mon(), ("cpu", 0)
        game.seed_title(1003)
        self.assertEqual(writes, [(0x1A, derive_rng(1003, 0)), (0x9F04, b"\xff" * 6)])


class X16BlockReadTest(unittest.TestCase):
    """Byte reads by default: the block reads (RQB, RQV, STB; docs/BACKLOG.md)
    are not in a released x16emu. PLAYTEST_X16_BLOCK=1 asks for them, and a
    stock build, which answers the probe "ERR", is then an error."""

    def monitor(self, patched: bool, block: bool = True):
        import os
        from unittest import mock
        from moria_playtest.x16 import X16Monitor
        ram = bytearray(range(256)) * 256

        class Process:
            sent: list[str] = []
            replies: list[str] = []

            def send(self, text):
                for command in text.split("\n"):
                    Process.sent.append(command)
                    op, *args = command.split()
                    if op == "RQB" and patched:
                        start, length = int(args[0], 16), int(args[1], 16)
                        Process.replies.append(ram[start:start + length].hex())
                    elif op in ("RQB", "RQV", "STB"):
                        Process.replies.append("ERR Unknown command")
                    elif op == "RQM":
                        Process.replies.append(f"{ram[int(args[0], 16)]:02x}")
                    else:
                        Process.replies.append("RDY")

            def receive(self, timeout):
                return Process.replies.pop(0)

        with mock.patch.dict(os.environ, {"PLAYTEST_X16_BLOCK": "1" if block else ""}):
            return X16Monitor(Process()), Process

    def test_patched_reads_a_block_a_command(self) -> None:
        mon, process = self.monitor(True)
        self.assertTrue(mon.block)
        process.sent.clear()
        self.assertEqual(mon.mem_get(0x0410, 32), bytes(range(0x10, 0x30)))
        self.assertEqual(process.sent, ["RQB 0410 20"])

    def test_byte_reads_unless_asked(self) -> None:
        mon, process = self.monitor(True, block=False)
        self.assertFalse(mon.block)
        self.assertEqual(process.sent, [])                                  # no probe
        self.assertEqual(mon.mem_get(0x0410, 4), bytes(range(0x10, 0x14)))
        self.assertEqual(process.sent, ["RQM 0410", "RQM 0411", "RQM 0412", "RQM 0413"])

    def test_asked_for_on_a_stock_build_is_an_error(self) -> None:
        from moria_playtest.mame import BridgeClosed
        with self.assertRaises(BridgeClosed):
            self.monitor(False)

    def test_stock_reads_a_byte_a_command(self) -> None:
        mon, process = self.monitor(False, block=False)
        self.assertFalse(mon.block)
        process.sent.clear()
        self.assertEqual(mon.mem_get(0x0410, 4), bytes(range(0x10, 0x14)))
        self.assertEqual(process.sent, ["RQM 0410", "RQM 0411", "RQM 0412", "RQM 0413"])


class Vic20P3PortTest(unittest.TestCase):
    def test_port_definition_and_env_overrides(self) -> None:
        from unittest import mock
        self.assertIn(VIC20_P3.name, PORTS)
        self.assertEqual(VIC20_P3.platform, "vic20")
        self.assertEqual(VIC20_P3.backend, "vic20_p3")
        self.assertEqual(VIC20_P3.required_flags, ("-penultimate280k",))
        self.assertEqual(VIC20_P3.cartridge, "")
        self.assertFalse(VIC20_P3.snapshots)
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(launch.emulator_executable(VIC20_P3), "xvic")
            self.assertEqual(launch.emulator_extra_args(VIC20_P3), ())
        with mock.patch.dict(os.environ, {"VICEVIC20_P3": "patched-xvic",
                                          "VICEVIC20_P3_FLAGS": "-directory /opt/vice/vic20 -ntsc"}, clear=True):
            self.assertEqual(launch.emulator_executable(VIC20_P3), "patched-xvic")
            self.assertEqual(launch.emulator_extra_args(VIC20_P3), ("-directory", "/opt/vice/vic20", "-ntsc"))

    def test_launch_requires_flag_and_places_env_flags_after_default(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            w0 = root / "w0"
            w0.mkdir()
            disk = root / "moria8-vic20-p3.d64"
            disk.write_bytes(b"d")
            with mock.patch.dict(os.environ, {"VICEVIC20_P3": "stock-xvic"}, clear=True), \
                    mock.patch.object(launch, "find_vice", return_value="stock-xvic"), \
                    mock.patch.object(launch, "vice_supports_flag", return_value=False):
                with self.assertRaisesRegex(RuntimeError, "VICEVIC20_P3"):
                    launch.ViceProcess(0, w0, disk, 6600, emulator="stock-xvic", target=VIC20_P3).start(autostart=True)

            launched: list[list[str]] = []

            def popen(args, **kw):
                launched.append(list(args))
                return mock.Mock(poll=lambda: None)

            with mock.patch.dict(os.environ, {"VICEVIC20_P3": "patched-xvic",
                                              "VICEVIC20_P3_FLAGS": "-directory custom"}, clear=True), \
                    mock.patch.object(launch, "find_vice", return_value="patched-xvic"), \
                    mock.patch.object(launch, "vice_version", return_value="3.10"), \
                    mock.patch.object(launch, "vice_supports_flag", return_value=True), \
                    mock.patch.object(launch, "write_vice_config", return_value=root / "vicerc"), \
                    mock.patch.object(launch.subprocess, "Popen", side_effect=popen), \
                    mock.patch.object(launch, "ViceMonitor"):
                launch.ViceProcess(0, w0, disk, 6600, emulator="patched-xvic", target=VIC20_P3).start(autostart=True)
            args = launched[0]
            self.assertEqual(args[1:3], ["-config", str(root / "vicerc")])
            self.assertIn("-console", args)
            self.assertNotIn("-default", args)
            self.assertGreater(args.index("-directory"), args.index("-config"))
            self.assertIn("-penultimate280k", args)
            self.assertEqual(args[-2:], ["-autostart", str(disk)])
            self.assertNotIn("-cartcrt", args)
            self.assertNotIn("-umwriteback", args)

    def test_p3_game_reads_and_restores_bank0(self) -> None:
        from unittest import mock
        from moria_playtest.vic20 import (P3_BANK_ACTIVE, P3_BANK_BLK3, P3_BANK_MAP_RUNTIME, P3_BANK_REG,
                                          VIC_BANK_AUXDATA, VIC_BANK_BLK3_MAIN, VIC_BANK_RUNTIME, Vic20P3Game)

        writes: list[tuple[int, bytes]] = []
        reads: list[tuple[int, int, int]] = []
        mon = mock.Mock()
        mon.send.side_effect = lambda cmd, body: writes.append((cmd, body)) or 1
        mon.mem_get.side_effect = lambda addr, length, bank: reads.append((addr, length, bank)) or (b"\xaa" * length)
        game = Vic20P3Game(mon, ABI, Path("."), port=VIC20_P3)
        game.ram = 7

        self.assertEqual(game._read_blk5_sram(VIC_BANK_RUNTIME, 0xA027, 4), b"\xaa" * 4)
        self.assertEqual(game._read_blk5_sram(VIC_BANK_AUXDATA, 0xA000, 3), b"\xaa" * 3)
        self.assertEqual(game._read_blk3_sram(VIC_BANK_BLK3_MAIN, 0x71CA, 2), b"\xaa" * 2)
        self.assertEqual(reads, [(0x2027, 4, 7), (0xA000, 3, 7), (0x31CA, 2, 7)])
        bank_seq = [body[-1] for _cmd, body in writes]
        self.assertEqual(bank_seq, [P3_BANK_MAP_RUNTIME, P3_BANK_ACTIVE,
                                    P3_BANK_MAP_RUNTIME, P3_BANK_ACTIVE,
                                    P3_BANK_BLK3, P3_BANK_ACTIVE])
        for _cmd, body in writes:
            addr = struct.unpack_from("<H", body, 1)[0]
            self.assertEqual(addr, P3_BANK_REG)

        writes.clear()
        mon.mem_get.side_effect = RuntimeError("boom")
        with self.assertRaisesRegex(RuntimeError, "boom"):
            game._read_blk5_sram(VIC_BANK_RUNTIME, 0xA027, 4)
        self.assertEqual([body[-1] for _cmd, body in writes], [P3_BANK_MAP_RUNTIME, P3_BANK_ACTIVE])


class Vic20NativeHudAndPromptTest(unittest.TestCase):
    @staticmethod
    def _obs(rows: dict[int, str], *, ret: int = 0x1000) -> Observation:
        screen = [" " * 40 for _ in range(25)]
        for r, text in rows.items():
            screen[r] = text.ljust(40)[:40]
        return Observation(
            step=1, pc=0x2928, sp=0xFF, port01=0, ret=ret, overlay=0,
            zp=bytes(256), player=bytes(120), monsters=b"", screen=bytes(1000),
            rows=screen, abi=ABI,
        )

    def test_vic20_native_status_and_compact_tags(self) -> None:
        from moria_playtest import auditor, brain, dashboard
        obs = self._obs({
            21: "LV:1  DL:0  AU:123K Hng",
            22: "S15 I12 W10 D14 C13 H9 ",
            23: "H:18/18 M:5/5 A:-3     ",
        }, ret=0x1000)
        self.assertEqual(auditor.status_numbers(obs), {"clvl": 1, "dlvl": 0, "hp": 18, "mhp": 18})
        self.assertEqual(brain.Brain.gold(obs), 123000)
        self.assertEqual(brain.Brain.gold(self._obs({21: "LV:1  DL:0  AU:45   Wk "})), 45)
        self.assertEqual(brain.Brain.gold(self._obs({21: "LV:39 DL:38 AU:10M   Hng"})), 10_000_000)
        self.assertIn("Hungry", brain.status_states(self._obs({21: "LV:39 DL:38 AU:10M   Hng"})))
        self.assertEqual(brain.Brain.gold(self._obs({21: "LV:39 DL:38 AU:16M   Fnt"})), 16_000_000)
        self.assertTrue(brain.Brain.gold_capped(self._obs({21: "LV:39 DL:38 AU:16M   Fnt"})))
        self.assertFalse(brain.Brain.gold_capped(self._obs({21: "LV:39 DL:38 AU:15M   Fnt"})))
        self.assertIn("Faint", brain.status_states(self._obs({21: "LV:39 DL:38 AU:16M   Fnt"})))
        self.assertEqual(int(brain.STATUS_AC.search(obs.rows[23]).group(1)), -3)
        self.assertIn("Hungry", brain.status_states(obs))
        for tag, word in (("Wk ", "Weak"), ("Fnt", "Faint"), ("Psn", "Poisoned"), ("Srh", "Search*"), ("Rst", "Rest*")):
            self.assertIn(word, brain.status_states(self._obs({21: f"LV:1  DL:0  AU:0    {tag}"})))
        self.assertTrue(brain.Brain.searching(self._obs({21: "LV:1  DL:0  AU:0    Srh"})))
        m = dashboard.STATUS.search("H:18/18 M:5/5 A:12")
        self.assertIsNotNone(m)
        self.assertEqual((m.group(1), m.group(2), m.group(3), m.group(4)), ("18", "18", "5", "5"))

    def test_vic20_24col_wrapped_prompts_classify(self) -> None:
        self.assertEqual(
            classify(self._obs({0: "Quaff which potion", 1: "(a-c)?"}), ABI, 0xFFFF),
            (Mode.ITEM, "which"),
        )
        self.assertEqual(
            classify(self._obs({0: "Take off which item", 1: "(a-b)?"}), ABI, 0xFFFF),
            (Mode.ITEM, "which"),
        )
        self.assertEqual(
            classify(self._obs({0: "Cast which spell", 1: "(a-d, ?=list)?"}), ABI, 0xFFFF),
            (Mode.SPELL, "which"),
        )
        self.assertEqual(
            classify(self._obs({0: "Use which spell book?", 1: "(a-b, ?=list)?"}), ABI, 0xFFFF),
            (Mode.SPELL, "book"),
        )

    def test_vic20_24col_wrapped_messages_and_40col_hardwrap(self) -> None:
        from moria_playtest import brain
        from moria_playtest.game import message_text
        self.assertIn(
            brain.TOO_HEAVY,
            message_text(self._obs({0: "You can't carry that", 1: "much weight."})),
        )
        self.assertEqual(
            message_text(self._obs({0: "You don't know that", 1: "spell."})),
            "You don't know that spell.",
        )
        picked = message_text(self._obs({0: "You picked up a Flask", 1: "of Oil."}))
        self.assertEqual(brain.PICKED_ITEM.search(picked).group(1), "Flask of Oil")
        slain = message_text(self._obs({0: "You have slain the", 1: "Kobold."}))
        self.assertEqual(brain.SLAIN.search(slain).group(1), "Kobold")
        hardwrap = "You picked up a Small Shield (Resist Acid) [5,+1]."
        self.assertEqual(
            message_text(self._obs({0: hardwrap[:40], 1: hardwrap[40:]})),
            hardwrap,
        )


if __name__ == "__main__":
    unittest.main()
