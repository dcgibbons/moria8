"""Unit tests for generalized graduate_save checkpointing across all Balrog ports."""

from __future__ import annotations

import json
import struct
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from moria_playtest import graduate, queue, worker_api
from moria_playtest.disk_media import (
    VIC20_FLASH_BANK_SIZE,
    VIC20_FLASH_BANK_STEP,
    VIC20_FLASH_SLOT0_BANK,
    crt_read_bank,
    crt_read_slot,
    crt_write_banks,
)
from moria_playtest.game import Mode
from moria_playtest.ports import PORTS


def _make_vic20_crt(path: Path, bank_count: int = 34) -> None:
    hdr = b"VIC20 CARTRIDGE".ljust(16, b"\x00") + struct.pack(">IH", 64, 0x0100) + b"\x00" * (64 - 22)
    chunks = [hdr]
    for bank in range(bank_count):
        payload = bytes([bank & 0xFF]) * VIC20_FLASH_BANK_SIZE
        chip = struct.pack(">4sIHHHH", b"CHIP", 16 + VIC20_FLASH_BANK_SIZE, 0, bank, 0xA000, VIC20_FLASH_BANK_SIZE)
        chunks.append(chip + payload)
    path.write_bytes(b"".join(chunks))


class _ScriptedGame:
    def __init__(self, screens: list[tuple[str, str, Mode]]) -> None:
        self.screens = list(screens)
        self.keys: list[str] = []
        self.mon = mock.Mock()
        self.last = mock.Mock(rows=["N)ew  L)oad"], mode=Mode.CHARGEN)

    def press(self, key: int):  # type: ignore[no-untyped-def]
        want, screen, mode = self.screens.pop(0)
        ch = chr(key)
        self.keys.append(ch)
        assert ch == want, f"got {ch!r}, expected {want!r} (history={self.keys})"
        obs = mock.Mock(rows=screen.split("\n"), mode=mode)
        self.last = obs
        return obs


class GraduatePortsTest(unittest.TestCase):
    def test_all_18_balrog_ports_checkpointable(self) -> None:
        ports = (
            "c64", "c64-noreu", "c64-cart",
            "plus4", "plus4-cart",
            "c128", "c128-vdc64k", "c128-256k", "c128-cart",
            "vic20", "vic20-p3",
            "apple2", "atari8", "atari8-cart", "bbcmaster",
            "cx16-cart", "cpm", "cpm8080",
        )
        for name in ports:
            self.assertTrue(queue.can_checkpoint(name), name)
            if name != "plus4":
                self.assertTrue(PORTS[name].graduate_save, name)
        self.assertFalse(PORTS["plus4"].graduate_save)
        self.assertFalse(PORTS["cx16"].graduate_save)
        self.assertFalse(PORTS["cpm-c128"].graduate_save)

    def test_at_title_40_and_80_col(self) -> None:
        self.assertTrue(graduate.at_title("N)ew  L)oad  A)bout"))
        self.assertTrue(graduate.at_title("N)ew      L)oad      A)bout"))
        self.assertFalse(graduate.at_title("HP: 100/100"))

    def test_crt_write_banks_and_read_slot_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            crt = Path(tmp) / "test.crt"
            _make_vic20_crt(crt)
            save_payload = b"M8SV\x01\x02\x30\x23" + b"XYZ" * 10
            rec = b"M8VCS0\x01\x00" + struct.pack("<H", len(save_payload)) + save_payload
            slot_data = bytearray(VIC20_FLASH_BANK_STEP * VIC20_FLASH_BANK_SIZE)
            slot_data[:len(rec)] = rec
            slot_data[-1] = 0x5A
            crt_write_banks(crt, VIC20_FLASH_SLOT0_BANK, bytes(slot_data))
            self.assertEqual(crt_read_slot(crt, 0), save_payload)
            bank31 = crt_read_bank(crt, VIC20_FLASH_SLOT0_BANK + VIC20_FLASH_BANK_STEP - 1)
            assert bank31 is not None
            self.assertEqual(bank31[-1], 0x5A)
            # Adjacent banks untouched.
            self.assertEqual(crt_read_bank(crt, VIC20_FLASH_SLOT0_BANK - 1), bytes([23]) * VIC20_FLASH_BANK_SIZE)
            self.assertEqual(crt_read_bank(crt, VIC20_FLASH_SLOT0_BANK + VIC20_FLASH_BANK_STEP),
                             bytes([32]) * VIC20_FLASH_BANK_SIZE)
            # Bad payload sizes and truncated CRT images fail loudly.
            with self.assertRaises(ValueError):
                crt_write_banks(crt, VIC20_FLASH_SLOT0_BANK, b"short")
            with self.assertRaises(ValueError):
                crt_write_banks(crt, 99, bytes(VIC20_FLASH_BANK_SIZE))
            # Truncated CRT image fails loudly without extending file.
            trunc = Path(tmp) / "trunc.crt"
            trunc.write_bytes(crt.read_bytes()[:-100])
            size_before = trunc.stat().st_size
            with self.assertRaises(ValueError):
                crt_write_banks(trunc, VIC20_FLASH_SLOT0_BANK + VIC20_FLASH_BANK_STEP + 1,
                                bytes(VIC20_FLASH_BANK_SIZE))
            self.assertEqual(trunc.stat().st_size, size_before)

            # 1-bank (8 KB) VIC-20 prepare_media resume patches bank 24 only and cleanup deletes copy.
            start_dir = Path(tmp) / "ckpt"
            start_dir.mkdir()
            (start_dir / graduate.SAVE_BIN).write_bytes(bytes(slot_data[:VIC20_FLASH_BANK_SIZE]))
            src_crt = Path(tmp) / PORTS["vic20"].cartridge
            _make_vic20_crt(src_crt)
            build = mock.Mock(disk=Path(tmp) / "unused.d64")
            sess = graduate.prepare_media(PORTS["vic20"], build, Path(tmp) / "run_vic", start_dir=start_dir)
            assert sess.cartridge is not None and sess.cartridge.is_file()
            self.assertEqual(crt_read_slot(sess.cartridge, 0), save_payload)
            self.assertEqual(crt_read_bank(sess.cartridge, 23), bytes([23]) * VIC20_FLASH_BANK_SIZE)
            self.assertEqual(crt_read_bank(sess.cartridge, 25), bytes([25]) * VIC20_FLASH_BANK_SIZE)
            sess.cleanup()
            self.assertFalse(sess.cartridge.exists())

    def test_save_versions_all_18_ports(self) -> None:
        repo_root = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            builds = home / "builds" / "b1"
            builds.mkdir(parents=True)
            (builds / "platforms").symlink_to(repo_root / "platforms")
            for name in (
                "c64", "c64-noreu", "c64-cart",
                "plus4", "plus4-cart",
                "c128", "c128-vdc64k", "c128-256k", "c128-cart",
                "vic20", "vic20-p3",
                "apple2", "atari8", "atari8-cart", "bbcmaster",
                "cx16-cart", "cpm", "cpm8080",
            ):
                ver = queue.save_versions("b1", name, home)
                self.assertIsNotNone(ver, name)
                assert ver is not None
                self.assertEqual(ver[1], 0x23, name)

    def test_apple2_save_and_load_prompts(self) -> None:
        sess = graduate.SaveSession(port=PORTS["apple2"], save_path=Path("save.po"))
        game = _ScriptedGame([
            ("\x18", "Disk Setup\n1) Same\n2) Pick save drive\nR) Rescan", Mode.UNKNOWN),
            ("2", "Pick save drive\n2) /MORIA8\n3) /SAVE1", Mode.UNKNOWN),
            ("3", "Initialize this disk? Y/N", Mode.UNKNOWN),
            ("Y", "Select Slot 1-4\n1) Empty", Mode.UNKNOWN),
            ("1", "Game saved. Press any key", Mode.DISMISS),
            (" ", "N)ew      L)oad", Mode.CHARGEN),
        ])
        graduate.save(game, sess)
        self.assertEqual(game.keys, ["\x18", "2", "3", "Y", "1", " "])
        game.mon.media_unload.assert_called_once_with("flop2")
        game.mon.media_load.assert_called_once_with("flop2", Path("save.po"))
        game.mon.atari_flush_sio.assert_not_called()

        load_game = _ScriptedGame([
            ("L", "Select Slot 1-4\n1) *BOT", Mode.UNKNOWN),
            ("1", "HP:100/100", Mode.COMMAND),
        ])
        self.assertEqual(graduate.load(load_game, sess).mode, Mode.COMMAND)

    def test_bbcmaster_and_atari8_cart_save_prompts(self) -> None:
        bbc_sess = graduate.SaveSession(port=PORTS["bbcmaster"], save_path=Path("save.ssd"))
        bbc = _ScriptedGame([
            ("\x18", "DISK SETUP\nSave:    :0\n2) Drive\n3) Done", Mode.UNKNOWN),
            ("2", "Save drive (0-3):", Mode.UNKNOWN),
            ("1", "DISK SETUP\nSave:    :1\n2) Drive\n3) Done", Mode.UNKNOWN),
            ("3", "Initialize this disk? Y/N", Mode.UNKNOWN),
            ("Y", "Select Slot 1-4\n1) Empty", Mode.UNKNOWN),
            ("1", "N)ew      L)oad", Mode.CHARGEN),
        ])
        graduate.save(bbc, bbc_sess)
        self.assertEqual(bbc.keys, ["\x18", "2", "1", "3", "Y", "1"])

        a8_sess = graduate.SaveSession(port=PORTS["atari8-cart"], save_path=Path("save.atr"))
        a8 = _ScriptedGame([
            ("\x18", "Disk Setup\nSave:    D1:\n3) Done", Mode.UNKNOWN),
            ("2", "Save drive (1-4):", Mode.UNKNOWN),
            ("2", "Disk Setup\nSave:    D2:\n3) Done", Mode.UNKNOWN),
            ("3", "Initialize this disk? Y/N", Mode.UNKNOWN),
            ("Y", "Select Slot 1-4\n1) Empty", Mode.UNKNOWN),
            ("1", "Overwrite? Y/N", Mode.UNKNOWN),
            ("Y", "Saving... -more-", Mode.DISMISS),
            (" ", "N)ew  L)oad", Mode.CHARGEN),
        ])
        graduate.save(a8, a8_sess)
        self.assertEqual(a8.keys, ["\x18", "2", "2", "3", "Y", "1", "Y", " "])
        a8.mon.atari_flush_sio.assert_called_once_with(Path("save.atr"))

    def test_host_dir_and_vic20_save_flush(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            save_bin = root / "save.bin"
            vic_sess = graduate.SaveSession(port=PORTS["vic20"], save_path=save_bin)
            payload = b"M8SV\x01\x02\x30\x23DATA"
            rec = b"M8VCS0\x01\x00" + struct.pack("<H", len(payload)) + payload
            bank0 = rec.ljust(VIC20_FLASH_BANK_SIZE, b"\xff")

            class _VicGame(_ScriptedGame):
                def read_blk5_flash(self, bank: int, addr: int, length: int) -> bytes:
                    return bank0 if bank == VIC20_FLASH_SLOT0_BANK else bytes([0xFF]) * length

            vic = _VicGame([
                ("\x18", "INIT SAVE DISK? (Y/N)", Mode.UNKNOWN),
                ("Y", "Select Slot 1-4", Mode.UNKNOWN),
                ("1", "N)ew  L)oad", Mode.CHARGEN),
            ])
            graduate.save(vic, vic_sess)
            self.assertEqual(save_bin.stat().st_size, VIC20_FLASH_BANK_SIZE)
            # Unexpected generic Y/N prompt must fail loudly instead of auto-answering Y.
            bad_vic = _VicGame([("\x18", "Quit without saving? (Y/N)", Mode.UNKNOWN)])
            with self.assertRaises(graduate.GraduateError):
                graduate.save(bad_vic, vic_sess)

            # Host-dir stage/keep for CP/M.
            cpm_dir = root / "cpm_disk"
            cpm_dir.mkdir()
            (cpm_dir / "SAVE0.SAV").write_bytes(b"SAVED")
            worker = mock.Mock(disk=cpm_dir, workdir=root / "w0")
            cpm_sess = graduate.SaveSession(port=PORTS["cpm"])
            with mock.patch("moria_playtest.session.save_brain", return_value=True):
                dest = graduate.keep(root / "run1", cpm_sess, {"clvl": 5}, object(), "ckpt", worker=worker)
            self.assertTrue((dest / "save_files" / "SAVE0.SAV").is_file())

            fresh_disk = root / "cpm_disk2"
            fresh_disk.mkdir()
            resume_sess = graduate.SaveSession(port=PORTS["cpm"], start_dir=dest)
            resume_sess.stage_worker(mock.Mock(disk=fresh_disk, workdir=root / "w1"))
            self.assertEqual((fresh_disk / "SAVE0.SAV").read_bytes(), b"SAVED")

            # Host-dir stage/keep for CX16 cartridge (vp.fsroot).
            x16_root = root / "x16_fs"
            x16_root.mkdir()
            (x16_root / "THE.GAME").write_bytes(b"X16SAVE")
            (x16_root / "MORIA8.ID").write_bytes(b"ID")
            x16_worker = mock.Mock(disk=root / "unused", workdir=root / "wx0", vp=mock.Mock(fsroot=x16_root))
            x16_sess = graduate.SaveSession(port=PORTS["cx16-cart"])
            with mock.patch("moria_playtest.session.save_brain", return_value=True):
                x16_dest = graduate.keep(root / "runx", x16_sess, {"clvl": 5}, object(), "ckpt", worker=x16_worker)
            self.assertTrue((x16_dest / "save_files" / "THE.GAME").is_file())
            self.assertTrue((x16_dest / "save_files" / "MORIA8.ID").is_file())
            x16_root2 = root / "x16_fs2"
            x16_root2.mkdir()
            graduate.SaveSession(port=PORTS["cx16-cart"], start_dir=x16_dest).stage_worker(
                mock.Mock(disk=root / "unused", workdir=root / "wx1", vp=mock.Mock(fsroot=x16_root2))
            )
            self.assertEqual((x16_root2 / "THE.GAME").read_bytes(), b"X16SAVE")

            # VIC-20 P3DCR prepare_title selects drive 9 through Storage Setup.
            p3_game = _ScriptedGame([
                ("D", "STORAGE SETUP", Mode.UNKNOWN),
                ("1", "IEC DRIVE (8-11):", Mode.UNKNOWN),
                ("9", "IEC DRIVE (8-11): 9", Mode.UNKNOWN),
                ("\r", "N)ew  L)oad", Mode.CHARGEN),
            ])
            p3_sess = graduate.SaveSession(port=PORTS["vic20-p3"])
            graduate.prepare_title(p3_game, p3_sess)
            self.assertEqual(p3_game.keys, ["D", "1", "9", "\r"])

    def test_validate_checkpoint_dir_accepts_all_save_artifacts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Empty non-snapshot checkpoint rejected.
            empty = root / "empty"
            empty.mkdir()
            (empty / "checkpoint.json").write_text(json.dumps({"clvl": 10}))
            (empty / "graduate.brain.pickle").write_bytes(b"PKL")
            self.assertFalse(worker_api.validate_checkpoint_dir(empty))

            # Each recognized save filename accepted when non-empty.
            for fname in graduate.SAVE_FILENAMES:
                d = root / f"ok-{fname}"
                d.mkdir()
                (d / "checkpoint.json").write_text(json.dumps({"clvl": 10}))
                (d / "graduate.brain.pickle").write_bytes(b"PKL")
                (d / fname).write_bytes(b"X")
                self.assertTrue(worker_api.validate_checkpoint_dir(d), fname)

            # Non-empty save_files dir accepted only with primary save file.
            hd = root / "ok-dir"
            (hd / graduate.SAVE_FILES_DIR).mkdir(parents=True)
            (hd / "checkpoint.json").write_text(json.dumps({"clvl": 10}))
            (hd / "graduate.brain.pickle").write_bytes(b"PKL")
            (hd / graduate.SAVE_FILES_DIR / "MORIA8.ID").write_bytes(b"ID")
            self.assertFalse(worker_api.validate_checkpoint_dir(hd))
            (hd / graduate.SAVE_FILES_DIR / "SAVE0.SAV").write_bytes(b"X")
            self.assertTrue(worker_api.validate_checkpoint_dir(hd))
            # Empty save_files dir rejected.
            (hd / graduate.SAVE_FILES_DIR / "SAVE0.SAV").unlink()
            (hd / graduate.SAVE_FILES_DIR / "MORIA8.ID").unlink()
            self.assertFalse(worker_api.validate_checkpoint_dir(hd))


if __name__ == "__main__":
    unittest.main()
