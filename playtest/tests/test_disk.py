import os
import struct
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from moria_playtest import cpm as cpmmod, disk, disk_media, launch as launchmod, mame as mamemod, ports as portsmod
from moria_playtest.game import Mode
from moria_playtest.session import Character

# c1541 -list of a save disk with another program's file (VICE 3.10).
LISTING = """D64 disk image recognised: save.d64, 35 tracks.
0 "save            " 01 2a
1    "moria8.id"        seq
26   "the.game"         seq
3    "other game"       prg
634 blocks free.
"""


class ListingTest(unittest.TestCase):
    def test_files_without_header_or_free_blocks(self) -> None:
        self.assertEqual(disk.parse_listing(LISTING), ["moria8.id", "the.game", "other game"])

    def test_a_disk_named_save_is_not_a_save(self) -> None:
        listing = '0 "save            " 01 2a\n1    "moria8.id"        seq\n'
        self.assertEqual(disk.parse_listing(listing), ["moria8.id"])


class LoadRetryFindingTest(unittest.TestCase):
    """Character.check_load_retries files a repeated disk load once per change."""

    def character(self, counts: list[int]) -> tuple[Character, list[tuple[str, str]]]:
        memory = iter(counts)
        game = SimpleNamespace(abi=SimpleNamespace(all_symbols={"asset_load_retries": [0x4BB2]}),
                               mon=SimpleNamespace(mem_get=lambda addr, n, bank: bytes([next(memory)])),
                               ram=0)
        character = Character.__new__(Character)
        character.worker = SimpleNamespace(game=game)
        character.load_retries = None
        character.result = SimpleNamespace(steps=7)
        filed: list[tuple[str, str]] = []
        character.file_finding = lambda kind, cls, detail, obs, pc=None: filed.append((kind, cls))
        return character, filed

    def test_a_change_between_level_entries_is_filed(self) -> None:
        character, filed = self.character([0, 0, 1, 1])
        for _ in range(4):
            character.check_load_retries(None)
        self.assertEqual(filed, [("load_retry", "game")])

    def test_the_first_reading_is_the_baseline(self) -> None:
        character, filed = self.character([5])
        character.check_load_retries(None)
        self.assertEqual(filed, [])



class AssetLoadFindingTest(unittest.TestCase):
    """2026-11-09: eight Plus/4 build-queue games sat on "Insert program disk"
    to their step budgets; the stuck load is a finding with its file name."""

    def test_the_finding_names_the_file_and_ends_the_character(self) -> None:
        memory = {0x1000: 4, 0x1001: 0x00, 0x1002: 0x20, 0x1003: 7, 0x1004: 3, 0x2000: b"4.ui"}
        symbols = {"alr_len": [0x1000], "alr_name_lo": [0x1001], "alr_name_hi": [0x1002],
                   "current_overlay": [0x1003], "asset_load_retries": [0x1004]}

        def mem_get(addr: int, n: int, bank: int) -> bytes:
            value = memory[addr]
            return value if isinstance(value, bytes) else bytes([value])

        game = SimpleNamespace(abi=SimpleNamespace(all_symbols=symbols), mon=SimpleNamespace(mem_get=mem_get), ram=0)
        character = Character.__new__(Character)
        character.worker = SimpleNamespace(game=game, snapshot=lambda name, state: None)
        character.goal = SimpleNamespace(name="clvl10")
        character.seed, character.snapshot = 1, None
        character.brain = SimpleNamespace(state=lambda: {})
        character.auditor = SimpleNamespace(command_sp=0xF0)
        character.result = SimpleNamespace(steps=2330, outcome="budget")
        filed: list[tuple[str, str, str]] = []
        character.file_finding = lambda kind, cls, detail, obs, pc=None: filed.append((kind, cls, detail))
        character.file_asset_load(SimpleNamespace(dlvl=1))
        self.assertEqual(character.result.outcome, "finding")
        self.assertEqual(filed[0][:2], ("asset_load", "game"))
        self.assertIn("b'4.ui'", filed[0][2])
        self.assertIn("overlay 7", filed[0][2])


class RigFlushTest(unittest.TestCase):
    """Rig.flush detaches before reattaching so VICE flushes dirty GCR tracks
    and error_info before opening the image again."""

    def test_flush_detaches_before_attaching(self) -> None:
        from pathlib import Path
        rig = disk.Rig.__new__(disk.Rig)
        rig.readonly = {9: True}
        calls: list[str] = []

        class Text:
            def command(self, cmd: str) -> str:
                calls.append(cmd)
                return ""

        rig.text = Text()  # type: ignore[assignment]
        rig.attach = lambda dev, img, *, readonly=False: calls.append(f"attach:{dev}:{img}:{readonly}")  # type: ignore[method-assign]
        out = rig.flush(9, Path("save.d64"))
        self.assertEqual(out, Path("save.d64"))
        self.assertEqual(calls, ["detach 9", "attach:9:save.d64:True"])

    def test_flush_raises_on_detach_error(self) -> None:
        from pathlib import Path
        rig = disk.Rig.__new__(disk.Rig)
        rig.readonly = {}
        attached: list[int] = []

        class Text:
            def command(self, cmd: str) -> str:
                return "ERROR: cannot detach"

        rig.text = Text()  # type: ignore[assignment]
        rig.attach = lambda dev, img, *, readonly=False: attached.append(dev)  # type: ignore[method-assign]
        with self.assertRaises(disk.ScenarioFail):
            rig.flush(9, Path("save.d64"))
        self.assertEqual(attached, [])


class SaveFileExistsCodeTest(unittest.TestCase):
    """_save_file_exists_code matches both SAVE_IN_STORAGE_OVERLAY and resident builds."""

    def test_with_save_active_read_name_len(self) -> None:
        syms = {
            "hal_storage_save_read_name": [0xB714],
            "hal_storage_save_read_name_len": [10],
            "save_active_read_name_len": [0x9188],
        }
        self.assertEqual(disk._save_file_exists_code(syms), bytes([0xAD, 0x88, 0x91, 0xA2, 0x14, 0xA0, 0xB7]))

    def test_without_save_active_read_name_len(self) -> None:
        syms = {
            "hal_storage_save_read_name": [0xB714],
            "hal_storage_save_read_name_len": [10],
        }
        self.assertEqual(disk._save_file_exists_code(syms), bytes([0xA9, 10, 0xA2, 0x14, 0xA0, 0xB7]))


class TextMonitorTest(unittest.TestCase):
    """2026-11-06: a C64 Balrog save after 1.18 million steps found the text
    monitor's connection reset; the next command opens a new one."""

    def test_a_dropped_connection_is_reopened(self) -> None:
        import socket
        server = socket.socket()
        server.bind(("127.0.0.1", 0))
        server.listen(2)
        monitor = disk.TextMonitor(server.getsockname()[1])
        try:
            monitor.command("first", settle=0.05)
            peer, _ = server.accept()
            peer.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\x01\x00\x00\x00\x00\x00\x00\x00")
            peer.close()   # a reset, as VICE's was
            monitor.drain()
            self.assertIsNone(monitor.sock)
            monitor.command("again", settle=0.05)
            second, _ = server.accept()
            self.assertEqual(second.recv(16), b"again\n")
            second.close()
        finally:
            monitor.close()
            server.close()


class DiskMediaTest(unittest.TestCase):
    def test_parse_hiscore_valid_and_invalid(self) -> None:
        entry = b"hero".ljust(16, b" ") + bytes([0x39, 0x05, 0x00, 3, 2, 1, 0])
        blob = b"MH\x01\x01" + entry
        parsed = disk_media.parse_hiscore(blob)
        self.assertEqual(len(parsed), 1)
        self.assertEqual(parsed[0]["raw_name"][:4], b"hero")
        self.assertEqual(parsed[0]["score"], 0x0539)
        self.assertEqual((parsed[0]["level"], parsed[0]["max_dlvl"], parsed[0]["race"], parsed[0]["cls"]), (3, 2, 1, 0))
        with self.assertRaises(ValueError):
            disk_media.parse_hiscore(b"BAD!")
        with self.assertRaises(ValueError):
            disk_media.parse_hiscore(b"MH\x01\x02" + entry)

    def test_atari_dos25_atr_helpers(self) -> None:
        import sys
        tools_dir = str(Path(__file__).resolve().parents[2] / "tools")
        if tools_dir not in sys.path:
            sys.path.insert(0, tools_dir)
        from make_atr import AtrBuilder

        with tempfile.TemporaryDirectory() as tmp:
            atr = Path(tmp) / "test.atr"
            builder = AtrBuilder()
            payload = bytes(range(140))
            builder.add_file("HISCORE.DAT", payload)
            builder.add_preallocated_empty_slot("SAVE0.SAV", 4)
            atr.write_bytes(builder.to_bytes())

            entries = disk_media.atr_list(atr)
            self.assertIn("HISCORE.DAT", entries)
            self.assertEqual(disk_media.atr_read(atr, "HISCORE.DAT"), payload)
            self.assertEqual(disk_media.atr_read(atr, "SAVE0.SAV"), b"")

            old_cnt = disk_media.atr_set_file_count(atr, "SAVE0.SAV", 2)
            self.assertEqual(old_cnt, 4)
            self.assertEqual(disk_media.atr_list(atr)["SAVE0.SAV"][1], 2)

            disk_media.atr_delete_file(atr, "HISCORE.DAT")
            self.assertNotIn("HISCORE.DAT", disk_media.atr_list(atr))

    def test_bbc_dfs_ssd_helpers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ssd = Path(tmp) / "test.ssd"
            payload = b"MH\x01\x00"
            ssd.write_bytes(disk_media.ssd_make_image([
                (0x24, "MORIAID", 6, 2, b"M8SAVE"),
                (0x24, "HISCORE", len(payload), 4, payload),
            ]))
            files = disk_media.ssd_files(ssd)
            self.assertIn("$.MORIAID", files)
            self.assertEqual(disk_media.ssd_read(ssd, "$.HISCORE"), payload)
            disk_media.ssd_lock_file(ssd, "$.HISCORE")
            raw = ssd.read_bytes()
            idx = files["$.HISCORE"][3]
            self.assertEqual(raw[8 + idx * 8 + 7] & 0x80, 0x80)

    def test_crt_flash_helpers(self) -> None:
        slot_payload = b"M8SV" + b"\x01\x02\x03\x04"
        hof_payload = b"MH\x01\x00"
        bank24 = (b"M8VCS0\x01\x00" + struct.pack("<H", len(slot_payload)) + slot_payload).ljust(0x2000, b"\xFF")
        bank56 = (b"M8VHOF\x01\x00" + struct.pack("<H", len(hof_payload)) + hof_payload).ljust(0x2000, b"\xFF")
        crt_buf = bytearray(b"VIC20 CARTRIDGE ".ljust(disk_media.VIC20_CRT_HDR_SIZE, b"\x00"))
        for bank_id, data in ((24, bank24), (56, bank56)):
            crt_buf.extend(b"CHIP" + struct.pack(">IHHHH", 16 + len(data), 0, bank_id, 0xA000, len(data)))
            crt_buf.extend(data)
        with tempfile.TemporaryDirectory() as tmp:
            crt = Path(tmp) / "test.crt"
            crt.write_bytes(crt_buf)
            self.assertEqual(disk_media.crt_read_slot(crt, 0), slot_payload)
            self.assertIsNone(disk_media.crt_read_slot(crt, 1))
            self.assertEqual(
                disk_media.crt_parse_flash_record(disk_media.crt_read_bank(crt, 56) or b"", b"M8VHOF\x01\x00"),
                hof_payload,
            )
            with self.assertRaises(ValueError):
                disk_media.crt_read_slot(crt, 4)


class QuickSaveAndPortMatrixTest(unittest.TestCase):
    def test_key_constants_and_apple2_translation(self) -> None:
        self.assertEqual(disk.KEY_QUICKSAVE, 0xD3)
        self.assertEqual(disk.KEY_SAVE, 0x18)
        self.assertEqual(mamemod.apple2_keys(disk.KEY_QUICKSAVE), ord("S"))
        self.assertEqual(mamemod.apple2_keys(disk.KEY_SAVE), 0x18)

    def test_title_and_wrapped_prompt_helpers(self) -> None:
        fake = SimpleNamespace(_scr="N)ew      L)oad\nD)isk Setup   A)bout", screen=lambda: fake._scr)
        self.assertTrue(disk.at_title(fake))  # type: ignore[arg-type]
        fake._scr = "N)ew  L)oad"
        self.assertTrue(disk.at_title(fake))  # type: ignore[arg-type]
        fake._scr = "Do you really want to\nquit? Y/N"
        disk.expect_norm(fake, "Do you really want to quit? Y/N")  # type: ignore[arg-type]

    def test_quicksave_first_time_flows(self) -> None:
        flows = {
            "c64": (["Adventurer", "Disk Setup\n3) Done", "Insert a Save Disk", "Initialize this disk?", "Select Slot", "Game saved."],
                    [disk.KEY_QUICKSAVE, "3", " ", "Y", "1"]),
            "plus4-cart": (["Adventurer", "3) Done\nSave:     8", "Save drive (8-11):", "Save drive (8-11): 9", "3) Done\nSave:     9", "Insert a Save Disk", "Initialize this disk?", "Select Slot", "Game saved."],
                           [disk.KEY_QUICKSAVE, "2", "9", "\r", "3", " ", "Y", "1"]),
            "atari8-cart": (["Adventurer", "3) Done\nDISK SETUP\nSave:    D1:", "Save drive (1-4):", "3) Done\nDISK SETUP\nSave:    D2:", "Initialize this disk?", "Select Slot", "Press any key", "Game saved."],
                            [disk.KEY_QUICKSAVE, "2", "2", "3", "Y", "1", " "]),
            "vic20": (["Adventurer", "Select Slot", "Game saved."],
                      [disk.KEY_QUICKSAVE, "1"]),
            "vic20-p3": (["Adventurer", "Select Slot", "Game saved."],
                         [disk.KEY_QUICKSAVE, "1"]),
            "cpm": (["Adventurer", "Select Slot", "Game saved."],
                    [disk.KEY_QUICKSAVE, "1"]),
        }
        for port_name, (screens, want_keys) in flows.items():
            idx = [0]
            sent: list[object] = []

            class FakeRig:
                port = portsmod.PORTS[port_name]
                obs = SimpleNamespace(mode=Mode.COMMAND, rows=["", ""])

                def screen(self) -> str:
                    return screens[idx[0]]

                def press(self, k: int | str) -> SimpleNamespace:
                    sent.append(k)
                    idx[0] += 1
                    row0 = screens[idx[0]].splitlines()[0]
                    mode = Mode.COMMAND if idx[0] == len(screens) - 1 else Mode.DISMISS
                    self.obs = SimpleNamespace(mode=mode, rows=[row0])
                    return self.obs

                def keys(self, sequence: str) -> SimpleNamespace:
                    for ch in sequence:
                        self.press(ch)
                    return self.obs

            rig = FakeRig()
            disk.quicksave_first_time(rig, slot="1")  # type: ignore[arg-type]
            self.assertEqual(sent, want_keys, port_name)

    def test_rig_character_cpm_overlays_abi_fields(self) -> None:
        rig = disk.Rig.__new__(disk.Rig)
        rig.port = portsmod.PORTS["cpm"]
        player_buf = bytearray(114)
        state_buf = bytearray(64)
        state_buf[0x15] = 17                  # abi_player_x -> PL_MAP_X (49)
        state_buf[0x16] = 22                  # abi_player_y -> PL_MAP_Y (50)
        state_buf[0x17] = 3                   # abi_player_dlvl -> PL_DLEVEL (20)
        state_buf[0x18] = 5                   # abi_player_lvl -> PL_LEVEL (19)
        state_buf[0x19:0x1B] = b"\x2c\x01"    # abi_player_hp -> PL_HP_LO (33)
        state_buf[0x27] = 2                   # abi_light_rad -> PL_LIGHT_RAD (55)
        inv_buf = bytes(range(256)) + bytes(16)
        abi = SimpleNamespace(
            player_data=0x7000, PL_STRUCT_SIZE=114,
            labels={"z80_state": 0x6A00}, z80_state=0x6A00,
            PL_MAP_X=49, PL_MAP_Y=50, PL_DLEVEL=20, PL_LEVEL=19,
            PL_HP_LO=33, PL_MHP_LO=35, PL_MANA=37, PL_MAX_MANA=38, PL_LIGHT_RAD=55,
            all_symbols={
                "abi_player_x": [0x6A15], "abi_player_y": [0x6A16], "abi_player_dlvl": [0x6A17],
                "abi_player_lvl": [0x6A18], "abi_player_hp": [0x6A19], "abi_player_mhp": [0x6A1B],
                "abi_player_mp": [0x6A1D], "abi_player_mmp": [0x6A1E], "abi_light_rad": [0x6A27],
                "inv_item_id": [0x8000], "inv_flags": [0x80CC], "inv_ego": [0x80EE],
            },
        )

        def mem_get(addr: int, n: int, bank: object) -> bytes:
            if addr == 0:
                raise AssertionError("CPM character() must not read 6502 ZP $0000")
            if addr == 0x7000:
                return bytes(player_buf)
            if addr == 0x6A00:
                return bytes(state_buf)
            if addr == 0x8000:
                return inv_buf
            raise AssertionError(f"unexpected read {addr:#x}")

        rig.worker = SimpleNamespace(game=SimpleNamespace(abi=abi, mon=SimpleNamespace(mem_get=mem_get), ram=0))
        out = rig.character()
        self.assertEqual(out[49], 17)
        self.assertEqual(out[50], 22)
        self.assertEqual(out[20], 3)
        self.assertEqual(out[19], 5)
        self.assertEqual(out[33:35], b"\x2c\x01")
        self.assertEqual(out[55], 2)

    def test_scenario_matrix_covers_all_save_ports(self) -> None:
        core_required = {"save_resume", "save_overwrite", "quicksave_roundtrip",
                         "quicksave_decline_and_ctrlx", "quit_confirm", "hof_death", "hof_retire"}
        for port_name in disk.ALL_SAVE_PORTS:
            chosen = {sc.name for sc in disk.SCENARIOS if not sc.ports or port_name in sc.ports}
            self.assertTrue(core_required.issubset(chosen), f"{port_name} missing {core_required - chosen}")
            if port_name in ("plus4-cart", "atari8-cart", "cx16-cart", "vic20", "vic20-p3", "cpm", "cpm8080"):
                self.assertNotIn("swap_save_resume", chosen, port_name)
                self.assertNotIn("load_retry_town", chosen, port_name)
        swap_ports = {sc.name: sc.ports for sc in disk.SCENARIOS}.get("quicksave_swap", ())
        self.assertEqual(set(swap_ports), set(disk.VICE_PORTS))


class ViceQuitCleanTest(unittest.TestCase):
    def test_quit_clean_calls_monitor_quit_and_waits(self) -> None:
        vp = launchmod.ViceProcess.__new__(launchmod.ViceProcess)
        calls: list[str] = []
        vp.monitor = SimpleNamespace(quit=lambda: calls.append("quit"), close=lambda: calls.append("close"))  # type: ignore[assignment]
        vp.proc = SimpleNamespace(poll=lambda: None, wait=lambda timeout=None: calls.append(f"wait:{timeout}"))  # type: ignore[assignment]
        vp.quit_clean(grace=3.5)
        self.assertEqual(calls, ["quit", "close", "wait:3.5"])
        self.assertIsNone(vp.monitor)
        self.assertIsNone(vp.proc)


class EmulatorResolutionTest(unittest.TestCase):
    def test_find_mame_prefers_env_then_path_then_usr_games(self) -> None:
        with mock.patch.dict(os.environ, {"MAME": "/custom/mame"}, clear=False):
            self.assertEqual(mamemod.find_mame(), "/custom/mame")
        with mock.patch.dict(os.environ, {"MAME": ""}, clear=False), \
             mock.patch.object(mamemod.shutil, "which", return_value="/usr/bin/mame"):
            self.assertEqual(mamemod.find_mame(), "/usr/bin/mame")
        with tempfile.TemporaryDirectory() as tmp:
            fake_games = Path(tmp) / "mame"
            fake_games.write_text("#!/bin/sh\n", encoding="utf-8")
            fake_games.chmod(0o755)
            with mock.patch.dict(os.environ, {"MAME": ""}, clear=False), \
                 mock.patch.object(mamemod.shutil, "which", return_value=None), \
                 mock.patch.object(mamemod, "_GAMES_MAME", fake_games):
                self.assertEqual(mamemod.find_mame(), str(fake_games))

    def test_normalize_vice_arg_rewrites_busdevice_below_3_10(self) -> None:
        with mock.patch.object(launchmod, "vice_version", return_value="3.9.1"):
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "-busdevice9"), "-virtualdev9")
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "+busdevice8"), "+virtualdev8")
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "-warp"), "-warp")
        with mock.patch.object(launchmod, "vice_version", return_value="3.10"):
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "-busdevice9"), "-busdevice9")
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "+busdevice8"), "+busdevice8")
        with mock.patch.object(launchmod, "vice_version", return_value=""):
            self.assertEqual(launchmod.normalize_vice_arg("xplus4", "-busdevice9"), "-busdevice9")

    def test_cpm_rig_passes_strict_drives_and_cpm_process_forwards_extra_args(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runner = root / "cpm_runner"
            runner.write_bytes(b"")
            com = root / "MORIA8.COM"
            com.write_bytes(b"")
            proc = cpmmod.CpmProcess(
                worker=0,
                workdir=root / "work",
                disk=root,
                target=portsmod.PORTS["cpm"],
                extra_args=("--strict-drives", "--custom"),
            )
            (root / "work").mkdir()
            fake_popen = SimpleNamespace(stdin=object(), stdout=SimpleNamespace(fileno=lambda: 99))
            with mock.patch.object(cpmmod.subprocess, "Popen", return_value=fake_popen), \
                 mock.patch.object(cpmmod.os, "set_blocking"):
                proc.start_cpm()
            self.assertIn("--strict-drives", proc.args)
            self.assertIn("--custom", proc.args)
            self.assertLess(proc.args.index("--strict-drives"), proc.args.index("--control"))

        captured: dict[str, object] = {}

        def fake_worker(run_dir: Path, worker: int, *, build: object, extra_args: tuple[str, ...],
                        extra_env: dict[str, str]) -> SimpleNamespace:
            captured["extra_args"] = extra_args
            return SimpleNamespace(disk=Path("."), workdir=run_dir)

        with mock.patch.object(disk, "Worker", side_effect=fake_worker):
            disk.Rig(portsmod.PORTS["cpm"], SimpleNamespace(), Path("unused"), extra_args=("--extra",))  # type: ignore[arg-type]
        self.assertEqual(captured["extra_args"], ("--strict-drives", "--extra"))

    def test_vice_version_returns_empty_on_subprocess_error(self) -> None:
        launchmod.vice_version.cache_clear()
        try:
            with mock.patch.object(launchmod.subprocess, "run", side_effect=OSError("no such binary")):
                self.assertEqual(launchmod.vice_version("missing-xplus4"), "")
        finally:
            launchmod.vice_version.cache_clear()

    def test_vice_version_uses_console_flag_and_falls_back(self) -> None:
        launchmod.vice_version.cache_clear()
        try:
            calls: list[list[str]] = []

            def console_ok(cmd: list[str], **kwargs: object) -> SimpleNamespace:
                calls.append(cmd)
                return SimpleNamespace(stdout="xvic (VICE 3.10)\n", stderr="")

            with mock.patch.object(launchmod.subprocess, "run", side_effect=console_ok):
                self.assertEqual(launchmod.vice_version("headless-xvic"), "3.10")
            self.assertEqual(calls, [["headless-xvic", "-console", "--version"]])

            launchmod.vice_version.cache_clear()
            calls.clear()

            def fallback_ok(cmd: list[str], **kwargs: object) -> SimpleNamespace:
                calls.append(cmd)
                if "-console" in cmd:
                    return SimpleNamespace(stdout="", stderr="")
                return SimpleNamespace(stdout="", stderr="xvic (VICE 3.9)\n")

            with mock.patch.object(launchmod.subprocess, "run", side_effect=fallback_ok):
                self.assertEqual(launchmod.vice_version("legacy-xvic"), "3.9")
            self.assertEqual(calls, [
                ["legacy-xvic", "-console", "--version"],
                ["legacy-xvic", "--version"],
            ])
        finally:
            launchmod.vice_version.cache_clear()


if __name__ == "__main__":
    unittest.main()
