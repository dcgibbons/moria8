"""``make playtest-disk``: disk save/load edge cases, played through the real UI.

Each scenario boots the shipping disk with its own drives and save media,
lets the bot play a character where one is needed, and then drives Disk
Setup, saving, loading and the failure paths with scripted keys. Results are
checked against the game's state and the disk images themselves. Load faults
are injected through the monitor at ``hal_asset_load_prg_header``: the next N
calls of a file get its name changed, so the drive answers FILE NOT FOUND.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import socket
import struct
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

from . import abi as abimod
from .disk_media import (
    atr_delete_file,
    atr_list,
    atr_read,
    atr_set_file_count,
    blank_atr,
    blank_po,
    blank_ssd,
    crt_parse_flash_record,
    crt_read_slot,
    parse_hiscore,
    po_files,
    po_read,
    po_set_free_blocks,
    ssd_files,
    ssd_lock_file,
    ssd_make_image,
    ssd_read,
)
from .game import Game, Mode, Observation
from .goals import GOALS
from .launch import PLAYTEST_OUT, Build, ViceProcess, allocate_port, check_disk, missing_prereqs, rom_args
from .mame import MameGame, MameProcess
from .ports import PORTS, Port
from .recorder import SessionLog
from .screen import decode_rows
from .session import Character
from .vice import CMD_MEM_GET, CMD_REGISTERS_SET, StopInfo, ViceTimeout
from .worker import Worker

D64_SIZE = 174848
SAVE_VERSION = 0x23
TOTAL_INV_SLOTS = 34
ITEM_PAGE_SIZE = 255
ITEM_PAGE_BIT = 0x40
EGO_ID_MASK = 0x3F
MARKER = "moria8.id"   # what Disk Setup's initialize writes (and the only thing)
# The disk load a trip up to town makes (or cold overlay on BBC Master where
# OVL.GEN is SWR-cached, and LEGALUI on CX16 where all overlays preload).
TOWN_LOAD = {
    "c64": ".gen",
    "plus4": ".gen",
    "c128": ".chest",
    "apple2": "ovl.gen",
    "atari8": "ovl.gen",
    "bbcmaster": "ovlhlp",
    "cx16": "legalui",
}
ATTEMPTS_BY_PORT = {"atari8": 2}
ATTEMPTS = 3   # default asset_load_retry attempts
HOF_FILES = {
    "c64": "hall.of.fame",
    "plus4": "p4.hall.fame",
    "c128": "hall.of.fame",
    "vic20": "vc.hall.fame",
    "vic20-p3": "vc.hall.fame",
    "apple2": "HALL.OF.FAME",
    "atari8": "HISCORE.DAT",
    "bbcmaster": "$.HISCORE",
    "cx16": "HALL.OF.FAME",
    "cpm": "HISCORE.DAT",
    "cpm8080": "HISCORE.DAT",
}


def decode_paged_item(slot_lo: int, ego: int) -> tuple[int | None, int]:
    """Decode a Save Format V2 9-bit Base-255 item ID and 6-bit ego ID.

    Returns ``(logical_id, ego_id)``, or ``(None, 0)`` when empty (``0xFF``).
    """
    if slot_lo == 0xFF:
        return None, 0
    logical_id = slot_lo + (ITEM_PAGE_SIZE if (ego & ITEM_PAGE_BIT) else 0)
    return logical_id, ego & EGO_ID_MASK
KERNAL_ST = 0x90   # the KERNAL's I/O status byte (C64, C128, Plus/4)
# Each port's drive-status reader, the READST it calls after the first byte,
# where that byte is then (an offset on the stack: C64, pushed under READST's
# return address; or the label it was stored at), so a lost transfer's garbage
# can stand in for it (the readers retry only when no digit came), and how
# many READSTs come before it (the C128 checks ST after CHKIN).
STATUS_READERS = {
    "c64": ("c64_storage_read_command_status", "c64_disk_readst", 3, 0),
    "plus4": ("plus4_disk_read_command_status", "plus4_kernal_readst", "disk_error_dos0", 1),
    "c128": ("c128_storage_read_command_status", "w_readst", "disk_diag_cmd_status0", 1),
    "vic20-p3": ("vic_storage_read_command_status", "vic_kernal_readst", 3, 1),
}
# The program-disk check a resume makes, which reads the drive's status, and
# where a failed check goes (C128 on two drives: a silent retry, so the
# failure itself is what shows a lost read was not asked again).
PROGRAM_MEDIA_PROBE = {"plus4": ("plus4_require_program_media", None),
                       "c128": ("c128_require_program_media", "c128_program_media_error_prompt")}
LOST_BYTE = b"\x58"   # what a JiffyDOS transfer cut short returned (commit d654ee1)
FULL_DISK_LEFT = 12   # blocks full_disk leaves free: fewer than any save
SAVE_PREFIX = "the.game"   # slot files (platforms/commodore/*/hal/storage.s)
DISK_SEED = 1003   # a seed whose Human Warrior reaches DL2 quickly (any seed works)


# core/6502/player.s player_sync_from_zp: zero-page label -> (PL_ constant, byte)
ZP_PLAYER_FIELDS = (
    ("zp_player_x", ("PL_MAP_X", 0)), ("zp_player_y", ("PL_MAP_Y", 0)),
    ("zp_player_hp_lo", ("PL_HP_LO", 0)), ("zp_player_hp_hi", ("PL_HP_LO", 1)),
    ("zp_player_mhp_lo", ("PL_MHP_LO", 0)), ("zp_player_mhp_hi", ("PL_MHP_LO", 1)),
    ("zp_player_mp", ("PL_MANA", 0)), ("zp_player_mmp", ("PL_MAX_MANA", 0)),
    ("zp_player_lvl", ("PL_LEVEL", 0)), ("zp_player_dlvl", ("PL_DLEVEL", 0)),
    ("zp_player_ac", ("PL_AC", 0)), ("zp_player_food", ("PL_FOOD_LO", 0)),
    ("zp_player_food_hi", ("PL_FOOD_LO", 1)), ("zp_light_radius", ("PL_LIGHT_RAD", 0)),
)


# Z80/8080 player_sync_from_abi: abi symbol -> (PL_ constant, byte_count)
CPM_ABI_PLAYER_FIELDS = (
    ("abi_player_x", "PL_MAP_X", 1),
    ("abi_player_y", "PL_MAP_Y", 1),
    ("abi_player_dlvl", "PL_DLEVEL", 1),
    ("abi_player_lvl", "PL_LEVEL", 1),
    ("abi_player_hp", "PL_HP_LO", 2),
    ("abi_player_mhp", "PL_MHP_LO", 2),
    ("abi_player_mp", "PL_MANA", 1),
    ("abi_player_mmp", "PL_MAX_MANA", 1),
    ("abi_light_rad", "PL_LIGHT_RAD", 1),
)


class ScenarioFail(Exception):
    """A disk scenario saw the game do the wrong thing."""


class TextMonitor:
    """VICE's text remote monitor: the binary monitor cannot attach images."""

    def __init__(self, port: int) -> None:
        self.port = port
        self.sock: socket.socket | None = None

    def command(self, line: str, settle: float = 0.5) -> str:
        self.drain()   # also notices a connection VICE dropped, to open a new one
        deadline = time.monotonic() + 10
        while self.sock is None:   # VICE may still be opening its server
            try:
                self.sock = socket.create_connection(("127.0.0.1", self.port), timeout=10)
            except ConnectionRefusedError:
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.1)
        self.sock.sendall(line.encode() + b"\n")
        time.sleep(settle)
        self.sock.settimeout(0.5)
        out = b""
        try:
            while chunk := self.sock.recv(4096):
                out += chunk
        except socket.timeout:
            pass
        return out.decode("latin1")

    def drain(self) -> None:
        """Discard the prompts VICE writes at each monitor entry (a full socket
        would block it). A connection VICE dropped is closed, so the next
        command opens a new one (2026-11-06: a C64 Balrog game's first save
        after 1.18 million steps found it reset: the prompts of every step
        since the last save had filled it)."""
        if self.sock is None:
            return
        self.sock.settimeout(0)
        try:
            while self.sock.recv(65536):
                pass
        except (BlockingIOError, socket.timeout):
            pass
        except OSError:
            self.close()

    def close(self) -> None:
        if self.sock is not None:
            self.sock.close()
            self.sock = None


@dataclass
class Rig:
    """One emulator with a scenario's drives, driven at the input stop."""

    port: Port
    build: Build
    run_dir: Path
    drive9: bool = True        # a second drive on the bus (empty unless attached)
    drive9_type: str = "1541"  # drive 9 VICE type when drive9 is enabled
    reu: bool = True           # C64: overlays come from the REU after boot
    extra_args: tuple[str, ...] = ()
    extra_env: dict[str, str] = field(default_factory=dict)
    spawn: bool = True
    worker: Worker | None = None
    text: TextMonitor | None = None
    mame_save_path: Path | None = None
    obs: Observation | None = None
    screens: list[str] = field(default_factory=list)   # every screen seen, for the report
    readonly: dict[int, bool] = field(default_factory=dict)   # device -> attached write-protected

    def __post_init__(self) -> None:
        if not self.spawn:
            return
        if self.port.backend in ("vice", "vic20", "vic20_p3"):
            text_port = allocate_port(500)   # far above the binary monitors' range
            args = ["-remotemonitor", "-remotemonitoraddress", f"127.0.0.1:{text_port}"]
            if self.drive9:
                args += ["-drive9type", self.drive9_type, "-drive9truedrive"]
            if not self.reu and "-reu" in self.port.resource_args:
                args += ["+reu"]   # the port's REU off: overlays load from disk again
            args += list(self.extra_args)
            self.worker = Worker(self.run_dir, 0, build=self.build, extra_args=tuple(args), extra_env=self.extra_env)
            self.text = TextMonitor(text_port)
        elif self.port.backend == "mame":
            args = list(self.extra_args)
            if self.drive9:
                media_dir = self.run_dir / "media"
                media_dir.mkdir(parents=True, exist_ok=True)
                self.mame_save_path = make_blank_save(self.port.name, media_dir / "save2")
                args = ["-flop2", str(self.mame_save_path), *args]
            env = dict(self.extra_env)
            if self.port.platform == "atari8":
                syms = abimod.parse_vs(self.build.vs)
                env.setdefault("MORIA8_BRIDGE_ATARI_SIO", f"{syms['ExitSio'][0]:X},{syms['sio_sector_buf'][0]:X},2")
            elif self.port.name == "bbcmaster":
                env.setdefault("MORIA8_BRIDGE_BBC_FDC", "1")
            self.worker = Worker(self.run_dir, 0, build=self.build, extra_args=tuple(args), extra_env=env)
        elif self.port.backend == "x16":
            self.worker = Worker(self.run_dir, 0, build=self.build, extra_args=self.extra_args, extra_env=self.extra_env)
        elif self.port.backend == "cpm":
            args = ("--strict-drives", *self.extra_args)
            self.worker = Worker(self.run_dir, 0, build=self.build, extra_args=args, extra_env=self.extra_env)
        else:
            raise ScenarioFail(f"unsupported backend {self.port.backend!r}")

    @property
    def fsroot(self) -> Path:
        assert self.worker is not None and self.worker.vp is not None
        fsroot = getattr(self.worker.vp, "fsroot", None)
        assert isinstance(fsroot, Path)
        return fsroot

    @property
    def cpm_dir(self) -> Path:
        assert self.worker is not None
        return Path(self.worker.disk)

    @property
    def vic20_cart_copy(self) -> Path:
        assert self.worker is not None
        return self.worker.workdir / "cartridge.crt"

    # -- keys and screens --------------------------------------------------

    @property
    def game(self):
        assert self.worker is not None and self.worker.game is not None
        return self.worker.game

    def screen(self) -> str:
        assert self.obs is not None
        return "\n".join(row.rstrip() for row in self.obs.rows)

    def press(self, key: int | str) -> Observation:
        code = ord(key) if isinstance(key, str) else key
        if self.text is not None:
            self.text.drain()
        self.obs = self.game.press(code)
        self.screens.append(self.screen())
        return self.obs

    def keys(self, sequence: str) -> Observation:
        for ch in sequence:
            self.press(ch)
        assert self.obs is not None
        return self.obs

    def expect(self, text: str) -> None:
        if text.lower() not in self.screen().lower():
            raise ScenarioFail(f"expected {text!r} on screen:\n{self.screen()}")

    def until(self, text: str, key: int | str, limit: int = 12) -> None:
        """Press ``key`` until ``text`` shows (a prompt a key or two away)."""
        for _ in range(limit):
            if text.lower() in self.screen().lower():
                return
            self.press(key)
        self.expect(text)

    # -- media -------------------------------------------------------------

    def attach(self, device: int, image: Path, *, readonly: bool = False) -> None:
        if self.port.backend == "mame":
            assert not readonly, "MAME uses FS-level write protection"
            slot = "flop1" if device == 8 else "flop2"
            self.game.mon.media_load(slot, image)
            if device == 9:
                self.mame_save_path = image
            return
        assert self.text is not None
        # File permissions cannot do it: tools/isolated.sh runs us as root in
        # a user namespace, so VICE opens a 0444 file read-write.
        self.set_readonly(device, readonly)
        # The connection stays open and is never sent "x": the binary monitor
        # holds the CPU at the input stop. Either "x" or closing the connection
        # made VICE resume the CPU at later checkpoints by itself, so the
        # harness saw stops whose CPU had run on.
        out = self.text.command(f'attach "{image}" {device}')
        if "error" in out.lower():
            raise ScenarioFail(f"attach {image.name} to {device}: {out.strip()}")

    def detach(self, device: int) -> None:
        if self.port.backend == "mame":
            slot = "flop1" if device == 8 else "flop2"
            self.game.mon.media_unload(slot)
            return
        assert self.text is not None
        out = self.text.command(f"detach {device}")
        if "error" in out.lower():
            raise ScenarioFail(f"detach device {device}: {out.strip()}")

    def set_readonly(self, device: int, readonly: bool) -> None:
        """VICE's write-protect switch for the next attach."""
        self.game.mon.resource_set(f"AttachDevice{device}d0Readonly", int(readonly))   # VICE 3.7+
        self.readonly[device] = readonly

    def flush(self, device: int, image: Path) -> Path:
        """Detach and reattach ``image`` (or flush SIO sectors on Atari 8-bit)."""
        port = getattr(self, "port", None)
        if port is not None and port.backend == "mame":
            if port.platform == "atari8" and device == 9:
                self.game.mon.atari_flush_sio(image)
            slot = "flop1" if device == 8 else "flop2"
            self.game.mon.media_unload(slot)
            self.game.mon.media_load(slot, image)
            return image
        if port is not None and port.backend in ("x16", "cpm", "vic20"):
            return image
        assert self.text is not None
        # Detach before re-attaching so VICE writes dirty GCR tracks and
        # error_info to the host file before disk_image_open reads it back.
        out = self.text.command(f"detach {device}")
        if "error" in out.lower():
            raise ScenarioFail(f"detach {image.name} from {device}: {out.strip()}")
        self.attach(device, image, readonly=self.readonly.get(device, False))
        return image

    # -- play --------------------------------------------------------------

    def _clean_save_workdir(self) -> None:
        if self.port.backend == "x16":
            for p in self.fsroot.iterdir():
                up = p.name.upper()
                if up.startswith("THE.GAME") or up in ("HALL.OF.FAME", "MORIA8.ID"):
                    if p.is_dir():
                        shutil.rmtree(p)
                    else:
                        p.unlink()
        elif self.port.backend == "cpm":
            for p in self.cpm_dir.iterdir():
                up = p.name.upper()
                if (up.startswith("SAVE") and (up.endswith(".SAV") or up.endswith(".TMP"))) or up == "HISCORE.DAT":
                    if p.is_dir():
                        shutil.rmtree(p)
                    else:
                        p.unlink()

    def boot(self, seed: int = DISK_SEED) -> Observation:
        assert self.worker is not None
        self.obs = self.worker.start_at_title()
        self._clean_save_workdir()
        self.game.seed_title(seed)
        return self.obs

    def play_to(self, goal: str, seed: int = DISK_SEED) -> Observation:
        """The bot plays a new character (from the title) to ``goal``."""
        assert self.worker is not None
        session = SessionLog(self.run_dir / "bot", {"mode": "disk", "goal": goal})
        character = Character(self.worker, GOALS[goal], seed, session)
        character.keep_worker = True
        result = character.play()
        if result.outcome != "reached":
            raise ScenarioFail(f"the bot did not reach {goal} ({result.outcome}: {result.findings})")
        self._clean_save_workdir()
        self.obs = self.game.last
        return self.obs

    def fail_loads(self, count: int, name: str = "") -> list[str]:
        """Make the next ``count`` asset loads of a file whose name contains
        ``name`` fail. Returns a list (populated live on VICE; queried via
        ``failed_loads`` on MAME)."""
        game, abi = self.game, self.game.abi
        if self.port.backend == "mame":
            syms = abi.all_symbols
            patch_addr = syms["hal_storage_program_probe_name"][0] if self.port.name == "apple2" else 0
            game.mon.arm_fail_loads(
                syms["alr_left"][0],
                syms["alr_len"][0],
                syms["alr_name_lo"][0],
                syms["alr_name_hi"][0],
                count,
                name,
                patch_addr=patch_addr,
            )
            return []
        entry = abi.all_symbols["hal_asset_load_prg_header"][0]
        code = game.mon.mem_get(entry, 8, game.ram)
        cpu = game.mon.bank("cpu")
        cp = game.mon.checkpoint_set(entry)
        failed: list[str] = []
        patched: list[tuple[int, bytes]] = []   # (address, original first character)
        ids = game.reg_ids

        def fail(stop: StopInfo) -> None:
            if game.mon.mem_get(entry, 8, cpu) != code:
                return   # a ROM over the loader's RAM runs that address too
            while patched:
                address, original = patched.pop()
                game.mon.mem_set(address, original, game.ram)
            regs = stop.registers or {}
            length, lo, hi = (regs.get(ids[r], 0) for r in ("A", "X", "Y"))
            address = lo | hi << 8
            file = game.mon.mem_get(address, max(length, 1), game.ram).decode("latin1").lower()
            if len(failed) < count and name in file:
                failed.append(file)
                patched.append((address, game.mon.mem_get(address, 1, game.ram)))
                game.mon.mem_set(address, b"!", game.ram)   # no file on any disk starts with "!"
            elif len(failed) >= count:
                game.mon.checkpoint_delete(cp)
                del game.stop_hooks[cp]

        game.stop_hooks[cp] = fail
        return failed

    def failed_loads(self, vice_failed: list[str]) -> list[str]:
        if self.port.backend == "mame":
            return self.game.mon.query_fail_loads()
        return vice_failed

    def drive_error(self, device: int) -> str:
        """The drive's own error message (the 1541's buffer at $02D5): what
        the game read, or will read, from its command channel."""
        mon = self.game.mon
        body = struct.pack("<BHHBH", 0, 0x02D5, 0x02D5 + 39, device - 7, 0)   # memspace 1 = drive 8
        raw = mon.call(CMD_MEM_GET, body).body[2:42]
        return raw.split(b"\x00")[0].decode("latin1")

    def lose_status_reads(self, count: int | None = 1, caller: str | None = None,
                          byte_at: int | str | None = None, skip: int | None = None,
                          code: bytes | None = None, within: str | None = None) -> list[int]:
        """The next ``count`` (None: every) drive status reads made after ``caller`` is
        entered (default: the port's status reader) lose their first byte, as
        a JiffyDOS transfer the drive's disk-controller IRQ cut short does: ST
        reports a read timeout ($42) and the byte is garbage. Both are patched
        at the first READST after ``caller`` is entered that is called from
        ``within`` (default: the reader; STATUS_READERS), less its ``skip``;
        ``byte_at`` and ``skip`` override the reader's for another caller;
        ``code``, the bytes ``caller`` starts with, for one in an overlay.
        Returns the list the lost reads are counted in."""
        game, abi = self.game, self.game.abi
        reader, readst_name, reader_byte_at, reader_skip = STATUS_READERS.get(
            self.port.name, STATUS_READERS[self.port.platform]
        )
        byte_at = reader_byte_at if byte_at is None else byte_at
        skip = reader_skip if skip is None else skip
        entry = abi.all_symbols[caller or reader][0]
        readst = abi.all_symbols[readst_name][0]
        code = code or game.mon.mem_get(entry, 8, game.ram)
        source = abi.all_symbols[within or reader][0]   # READSTs called from here count
        cpu = game.mon.bank("cpu")
        cp_entry = game.mon.checkpoint_set(entry)
        cp_readst = game.mon.checkpoint_set(readst)
        lost: list[int] = []
        armed = [False]

        passed = [0]

        def enter(stop: StopInfo) -> None:
            if game.mon.mem_get(entry, len(code), cpu) == code:   # not ROM or another overlay there
                armed[0] = True
                passed[0] = 0

        def lose(stop: StopInfo) -> None:
            if not armed[0]:
                return
            sp = (stop.registers or {}).get(game.reg_ids.get("SP", 4), 0xFF)
            ret = game.mon.mem_get(0x100 + ((sp + 1) & 0xFF), 2, game.ram)
            if not 0 <= (ret[0] | ret[1] << 8) + 1 - source < 0x100:
                return                      # another routine's READST (an OPEN's, say)
            if passed[0] < skip:            # a READST before the first byte
                passed[0] += 1
                return
            armed[0] = False
            game.mon.mem_set(KERNAL_ST, b"\x42", game.ram)
            if isinstance(byte_at, str):
                game.mon.mem_set(abi.all_symbols[byte_at][0], LOST_BYTE, game.ram)
            else:
                game.mon.mem_set(0x100 + ((sp + byte_at) & 0xFF), LOST_BYTE, game.ram)
            lost.append(entry)
            if count is not None and len(lost) >= count:
                for cp in (cp_entry, cp_readst):
                    game.mon.checkpoint_delete(cp)
                    del game.stop_hooks[cp]

        game.stop_hooks[cp_entry] = enter
        game.stop_hooks[cp_readst] = lose
        return lost

    def count_calls(self, label: str) -> list[int]:
        """Each time ``label`` (resident code) runs from now on: a list that
        grows by one entry per call."""
        game = self.game
        calls: list[int] = []
        cp = game.mon.checkpoint_set(game.abi.all_symbols[label][0])
        game.stop_hooks[cp] = lambda stop: calls.append(1)
        return calls

    def retries(self) -> int:
        game = self.game
        return game.mon.mem_get(game.abi.all_symbols["asset_load_retries"][0], 1, game.ram)[0]

    def character(self) -> bytes:
        """Everything a save must bring back: the player record (with live
        zero-page / ABI mirrored fields applied), the pack and equipment."""
        game, abi = self.game, self.game.abi
        record = bytearray(game.mon.mem_get(abi.player_data, abi.PL_STRUCT_SIZE, game.ram))
        if self.port.backend == "cpm":
            state_sym = abi.labels.get("i8080_state") or abi.z80_state
            state = game.mon.mem_get(state_sym, 64, game.ram)
            for label, pl_const, size in CPM_ABI_PLAYER_FIELDS:
                off = abi.all_symbols[label][0] - state_sym
                dst = getattr(abi, pl_const)
                record[dst : dst + size] = state[off : off + size]
        else:
            zp = game.mon.mem_get(0, 256, game.ram)
            for label, offset in ZP_PLAYER_FIELDS:
                record[getattr(abi, offset[0]) + offset[1]] = zp[abi.all_symbols[label][0]]
        inv = abi.all_symbols["inv_item_id"][0]
        inv_end = abi.all_symbols["inv_ego"][0] + (abi.all_symbols["inv_ego"][0] - abi.all_symbols["inv_flags"][0])
        return bytes(record) + game.mon.mem_get(inv, inv_end - inv, game.ram)

    def stop(self) -> None:
        if self.text is not None:
            self.text.close()
        if self.worker is not None:
            self.worker.stop()

    def clean_stop(self) -> None:
        """Flush writeback media via clean monitor quit before stopping the worker."""
        if self.text is not None:
            self.text.close()
            self.text = None
        if self.worker is not None:
            vp = self.worker.vp
            if isinstance(vp, ViceProcess):
                vp.quit_clean()
            self.worker.stop()


# -- disk images ----------------------------------------------------------------

def c1541(*args: str) -> None:
    subprocess.run(["c1541", *args], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def blank_d64(path: Path, name: str = "save,01") -> Path:
    path.unlink(missing_ok=True)
    c1541("-format", name, "d64", str(path))
    return path


DIR_ENTRY = re.compile(r'^\d+\s+"([^"]*)"\s+(?:del|seq|prg|usr|rel)\b', re.IGNORECASE)


def parse_listing(listing: str) -> list[str]:
    """File names in ``c1541 -list`` output, the header and free-blocks lines excluded."""
    return [m.group(1) for line in listing.splitlines() if (m := DIR_ENTRY.match(line.strip()))]


def d64_files(image: Path) -> list[str]:
    """File names in a .d64's directory."""
    return parse_listing(subprocess.run(["c1541", "-attach", str(image), "-list"], check=True,
                                        capture_output=True, text=True).stdout)


def d64_read(image: Path, name: str, out: Path) -> bytes | None:
    """A file's contents from a .d64 (None when it is not there)."""
    out.unlink(missing_ok=True)
    if name not in d64_files(image):
        return None
    c1541("-attach", str(image), "-read", f"{name},s", str(out))   # saves are SEQ files
    return out.read_bytes()


def d64_blocks_free(image: Path) -> int:
    listing = subprocess.run(["c1541", "-attach", str(image), "-list"], check=True,
                             capture_output=True, text=True).stdout
    match = re.search(r"^(\d+) blocks free", listing, re.MULTILINE)
    if not match:
        raise ScenarioFail(f"no free-block count for {image.name}")
    return int(match.group(1))


def has_save(image: Path) -> bool:
    """A Save Disk marker and at least one saved game (THE.GAME, THE.GAME2..)."""
    files = d64_files(image)
    return MARKER in files and any(name.startswith(SAVE_PREFIX) for name in files)


def make_blank_save(port_name: str, stem: Path) -> Path:
    if port_name == "apple2":
        return blank_po(stem.with_suffix(".po"))
    if port_name.startswith("atari8"):
        return blank_atr(stem.with_suffix(".atr"))
    if port_name == "bbcmaster":
        return blank_ssd(stem.with_suffix(".ssd"))
    return blank_d64(stem.with_suffix(".d64"))


def _vic20_p3_save_dev(rig: Rig, save: Path) -> int:
    return 8 if rig.worker is not None and save == Path(rig.worker.disk) else 9


def save_media_handle(rig: Rig, media: Path) -> Path:
    if rig.port.backend == "vice":
        save = blank_d64(media / "save.d64")
        rig.attach(9, save)
        return save
    if rig.port.backend == "vic20_p3":
        assert rig.worker is not None
        return Path(rig.worker.disk)
    if rig.port.backend == "vic20":
        return rig.vic20_cart_copy
    if rig.port.backend == "mame":
        assert rig.mame_save_path is not None
        return rig.mame_save_path
    if rig.port.backend == "cpm":
        return rig.cpm_dir
    return rig.fsroot


def has_save_media(rig: Rig, save: Path) -> bool:
    platform = rig.port.platform
    if rig.port.backend == "vice":
        return has_save(rig.flush(9, save))
    if rig.port.backend == "vic20_p3":
        dev = _vic20_p3_save_dev(rig, save)
        return any(n.startswith(SAVE_PREFIX) for n in d64_files(rig.flush(dev, save)))
    if rig.port.backend == "vic20":
        for slot in range(4):
            raw = rig.game.read_blk5_flash(24 + 8 * slot, 0xA000, 16)
            magic = f"M8VCS{slot}".encode("ascii") + b"\x01\x00"
            if raw[:8] == magic and struct.unpack("<H", raw[8:10])[0] > 0 and raw[10:14] == b"M8SV":
                return True
        return False
    if rig.port.backend == "cpm":
        return any(p.name.upper().startswith("SAVE") and p.name.upper().endswith(".SAV")
                   and p.stat().st_size > 0 for p in rig.cpm_dir.iterdir() if p.is_file())
    if platform == "apple2":
        files = po_files(rig.flush(9, save))
        return "MORIA8.ID" in files and any(f.startswith("THE.GAME") for f in files)
    if platform == "atari8":
        flushed = rig.flush(9, save)
        entries = atr_list(flushed)
        return "MORIA8.ID" in entries and any(
            k.startswith("SAVE") and len(atr_read(flushed, k) or b"") > 0 for k in entries
        )
    if platform == "bbcmaster":
        flushed = rig.flush(9, save)
        entries = ssd_files(flushed)
        return "$.MORIAID" in entries and any(
            k.startswith("$.SAVE") and len(ssd_read(flushed, k) or b"") > 0 for k in entries
        )
    if platform == "cx16":
        return any(p.name.upper().startswith("THE.GAME") for p in rig.fsroot.iterdir() if p.is_file())
    return False


def read_hof_media(rig: Rig, save: Path) -> list[dict[str, int | str]]:
    name = rig.port.name
    platform = rig.port.platform
    hof_name = HOF_FILES.get(name, HOF_FILES[platform])
    raw: bytes | None = None
    if rig.port.backend == "vice":
        raw = d64_read(rig.flush(9, save), hof_name, rig.run_dir / "hof.bin")
    elif rig.port.backend == "vic20_p3":
        dev = _vic20_p3_save_dev(rig, save)
        raw = d64_read(rig.flush(dev, save), hof_name, rig.run_dir / "hof.bin")
    elif rig.port.backend == "vic20":
        blk = rig.game.read_blk5_flash(56, 0xA000, 0x400)
        raw = crt_parse_flash_record(blk, b"M8VHOF\x01\x00")
    elif rig.port.backend == "cpm":
        for p in rig.cpm_dir.iterdir():
            if p.is_file() and p.name.upper() == hof_name:
                raw = p.read_bytes()
                break
    elif platform == "apple2":
        raw = po_read(rig.flush(9, save), hof_name)
    elif platform == "atari8":
        raw = atr_read(rig.flush(9, save), hof_name)
    elif platform == "bbcmaster":
        raw = ssd_read(rig.flush(9, save), hof_name)
    elif platform == "cx16":
        for p in rig.fsroot.iterdir():
            if p.is_file() and p.name.upper() == hof_name:
                raw = p.read_bytes()
                break
    if raw is None:
        raise ScenarioFail(f"Hall of Fame file {hof_name!r} missing on {name}")
    try:
        return parse_hiscore(raw)
    except ValueError as exc:
        raise ScenarioFail(f"invalid Hall of Fame on {name}: {exc}") from exc


# -- flows (the screens and keys of the C64 UI; see the explore option) ------------

KEY_SAVE = 0x18       # CTRL+X: save and quit
KEY_QUICKSAVE = 0xD3  # SHIFT+S: quick-save (save and keep playing)
KEY_QUIT = 0xD1       # SHIFT+Q: quit without saving


def _first_save_flow(rig: Rig, key: int, slot: str, end: str | Callable[[Rig], bool]) -> None:
    """Trigger save ``key`` (with initial Disk Setup where needed) and pick ``slot``."""
    rig.press(key)
    name = rig.port.name
    if rig.port.platform == "cx16" or rig.port.backend in ("vic20", "vic20_p3", "cpm"):
        answer(rig, [("Y/N", "Y"), ("Select Slot", slot), ("Press any key", " ")], end, limit=12)
        return
    if name == "apple2":
        answer(rig, [
            ("R) Rescan", "2"),
            ("Initialize this disk?", "Y"),
            ("Pick save drive", lambda r: r.press("3" if "/SAVE1" in r.screen() else "2")),
            ("Select Slot", slot),
            ("Press any key", " "),
        ], end, limit=24)
        return
    if name == "bbcmaster":
        answer(rig, [
            ("Save drive (0-3):", "1"),
            ("DISK SETUP", lambda r: r.press("3" if "Save:    :1" in r.screen() else "2")),
            ("Initialize this disk?", "Y"),
            ("Select Slot", slot),
            ("Press any key", " "),
        ], end, limit=20)
        return
    if name == "atari8-cart":
        answer(rig, [
            ("Save drive (1-4):", "2"),
            ("3) Done", lambda r: r.press("3" if "Save:    D2:" in r.screen() else "2")),
            ("Initialize this disk?", "Y"),
            ("Select Slot", slot),
            ("Press any key", " "),
        ], end, limit=20)
        return
    if name == "atari8":
        answer(rig, [
            ("DISK SETUP", "3"),
            ("Initialize this disk?", "Y"),
            ("Select Slot", slot),
            ("Press any key", " "),
        ], end, limit=20)
        return
    if name == "plus4-cart":
        answer(rig, [
            ("Save drive (8-11):", lambda r: r.keys("9\r")),
            ("3) Done", lambda r: r.press("3" if re.search(r"Save:\s+9", r.screen()) else "2")),
            ("Insert a Save Disk", " "),
            ("Initialize this disk?", "Y"),
            ("Select Slot", slot),
            ("Press any key", " "),
        ], end, limit=24)
        return
    answer(rig, [
        ("3) Done", "3"),
        ("Insert a Save Disk", " "),
        ("Initialize this disk?", "Y"),
        ("Select Slot", slot),
        ("Press any key", " "),
    ], end, limit=20)


def save_first_time(rig: Rig, slot: str = "1") -> None:
    """CTRL+X with no Disk Setup yet: initialize save media and pick ``slot``."""
    _first_save_flow(rig, KEY_SAVE, slot, at_title)


def quicksave_first_time(rig: Rig, slot: str = "1") -> None:
    """SHIFT+S with no Disk Setup yet: initialize/save to ``slot`` and stay in game."""
    _first_save_flow(rig, KEY_QUICKSAVE, slot, in_game)
    assert rig.obs is not None
    if "game saved." not in rig.obs.rows[0].lower():
        raise ScenarioFail(f"expected 'Game saved.' on Row 0 after quick-save:\n{rig.screen()}")


Action = int | str | Callable[["Rig"], None]


def answer(rig: Rig, prompts: list[tuple[str, Action]], end: str | Callable[[Rig], bool],
           limit: int = 16) -> None:
    """Answer each prompt ``(text, key or action)`` as it shows until ``end``
    (text on screen, or a test) holds; any other screen is a failure."""
    done = end if callable(end) else lambda r: end.lower() in r.screen().lower()
    for _ in range(limit):
        if done(rig):
            return
        screen = rig.screen().lower()
        for text, action in prompts:
            if text.lower() in screen:
                if callable(action):
                    action(rig)
                else:
                    rig.press(action)
                break
        else:
            raise ScenarioFail(f"unexpected screen waiting for {end!r}:\n{rig.screen()}")
    if not done(rig):
        raise ScenarioFail(f"never reached {end!r}:\n{rig.screen()}")


def swap_prompts(program: Path, save: Path) -> list[tuple[str, Action]]:
    """One drive: put in the disk each prompt asks for, then press a key. The
    Plus/4 asks for the Program Disk between initializing and the slot list
    (that list is an overlay); the C64 does not."""
    def insert(image: Path) -> Callable[[Rig], None]:
        def act(rig: Rig) -> None:
            rig.attach(8, image)
            rig.press(" ")
        return act
    return [("Insert program disk", insert(program)), ("Insert save disk", insert(save)),
            ("Insert a separate Save Disk", insert(save)), ("Initialize this disk?", "Y"),
            ("Select Slot", "1")]


def in_game(rig: Rig) -> bool:
    return rig.obs is not None and rig.obs.mode == Mode.COMMAND


def back_out(rig: Rig, want: Callable[[Rig], bool], limit: int = 6) -> None:
    """Dismiss messages and leave menus (space, then Q) until ``want`` holds."""
    for _ in range(limit):
        if want(rig):
            return
        screen = rig.screen()
        if "Q) Back" in screen or "Q Back" in screen or (rig.port.backend == "cpm" and "Select Slot" in screen):
            rig.press("Q")
        else:
            rig.press(" ")
    if not want(rig):
        raise ScenarioFail(f"could not back out of:\n{rig.screen()}")


def save_failed(rig: Rig) -> bool:
    return any(text in rig.screen() for text in ("Disk is full.", "Disk is write-protected.", "Disk error"))


def at_title(rig: Rig) -> bool:
    screen = rig.screen()
    return "N)ew  L)oad" in screen or "N)ew      L)oad" in screen


def expect_title(rig: Rig) -> None:
    if not at_title(rig):
        raise ScenarioFail(f"expected title menu on screen:\n{rig.screen()}")


def norm_screen(rig: Rig) -> str:
    return " ".join(rig.screen().split())


def expect_norm(rig: Rig, text: str) -> None:
    if text.lower() not in norm_screen(rig).lower():
        raise ScenarioFail(f"expected {text!r} on screen:\n{rig.screen()}")


def _press_quit_to_confirm(rig: Rig) -> None:
    """Press SHIFT+Q and advance past any buffered ``-more-`` to the quit prompt."""
    rig.press(KEY_QUIT)
    answer(rig, [("-more-", " ")], lambda r: "do you really want to quit? y/n" in norm_screen(r).lower(), limit=4)


def quit_to_title(rig: Rig) -> None:
    """Quit the active character without saving (SHIFT+Q -> Y) to the title menu."""
    _press_quit_to_confirm(rig)
    rig.press("Y")
    expect_title(rig)


def new_character_from_title(rig: Rig, name: str = "QSTWO") -> None:
    """Create a fresh Human Warrior from the title menu without rebooting."""
    for _ in range(32):
        assert rig.obs is not None
        if in_game(rig):
            return
        rig.press(Game.chargen_key(rig.obs, name, "A", "A"))
    raise ScenarioFail(f"chargen did not reach command prompt:\n{rig.screen()}")


def vic20_p3_select_drive9(rig: Rig) -> None:
    """Switch VIC-20 P3DCR Storage Setup from trapped unit 8 to true-drive 9."""
    rig.press("D")
    rig.expect("STORAGE SETUP")
    rig.press("1")
    rig.expect("IEC DRIVE (8-11)")
    rig.keys("9\r")
    expect_title(rig)


def _save_file_exists_code(syms: dict[str, list[int]]) -> bytes:
    """First instructions of ``save_file_exists`` (platforms/shared/save.s)."""
    name = syms["hal_storage_save_read_name"][0]
    if "save_active_read_name_len" in syms:
        # SAVE_IN_STORAGE_OVERLAY (C64, Plus/4) loads the patched length from RAM.
        active = syms["save_active_read_name_len"][0]
        return bytes([0xAD, active & 0xFF, active >> 8, 0xA2, name & 0xFF, 0xA0, name >> 8])
    return bytes([0xA9, syms["hal_storage_save_read_name_len"][0], 0xA2, name & 0xFF, 0xA0, name >> 8])


def overwrite_slot_losing_status(rig: Rig, slot: str) -> None:
    """``overwrite_slot``, where the check for the slot's file loses its status
    byte once (asked again with a fresh OPEN, so "Overwrite?" still shows)
    and so does the next status read, the drive's answer to the write."""
    rig.press(KEY_SAVE)
    rig.expect("Select Slot")
    syms = rig.game.abi.all_symbols   # the check may sit in an overlay not loaded yet:
    probe = rig.lose_status_reads(1, caller="save_file_exists", code=_save_file_exists_code(syms))
    rig.press(slot)
    rig.expect("Overwrite?")
    if len(probe) != 1:
        raise ScenarioFail(f"the check for the slot's file lost {len(probe)} status reads, not one")
    after = rig.lose_status_reads(1)
    rig.press("Y")
    for _ in range(4):
        if "error" in rig.screen().lower() or at_title(rig):
            break
        rig.press(" ")
    if len(after) != 1:
        raise ScenarioFail("the status read after the write was not lost")
    if at_title(rig):
        raise ScenarioFail("a status read lost after the write was taken as a save that worked")
    rig.expect("Disk error")


def overwrite_slot(rig: Rig, slot: str) -> None:
    """CTRL+X, a used ``slot``, Y to overwrite: the save starts."""
    rig.press(KEY_SAVE)
    rig.expect("Select Slot")
    rig.press(slot)
    rig.expect("Overwrite?")
    rig.press("Y")


def save_again(rig: Rig, slot: str = "1") -> None:
    """CTRL+X after Disk Setup: the slot (overwriting), ending at the title."""
    rig.press(KEY_SAVE)
    answer(rig, [("Y/N", "Y"), ("Select Slot", slot), ("Press any key", " ")], at_title)


def resume(rig: Rig, slot: str = "1") -> None:
    """L)oad at the title, ``slot``: back at the command prompt."""
    rig.press("L")
    rig.expect("Select Slot")
    rig.press(slot)
    if rig.obs is None or rig.obs.mode != Mode.COMMAND:
        raise ScenarioFail(f"resume did not reach the command prompt:\n{rig.screen()}")


def same_character(before: bytes, after: bytes) -> None:
    if before != after:
        diff = [i for i, (a, b) in enumerate(zip(before, after)) if a != b]
        raise ScenarioFail("resumed character differs at offsets "
                           + ", ".join(f"{i}: {before[i]:#04x}->{after[i]:#04x}" for i in diff[:12]))


# -- scenarios ----------------------------------------------------------------------

@dataclass
class Scenario:
    name: str
    run: Callable[[Rig, Path], None]   # the rig and a directory for its media
    doc: str
    drive9: bool = True
    drive9_type: str = "1541"
    reu: bool = True
    extra_args: tuple[str, ...] = ()
    expect_fail: dict[str, str] = field(default_factory=dict)   # port -> the known defect
    ports: tuple[str, ...] = ()   # where it applies (default: every port the queue runs)
    spawn: bool = True


def assert_printable_screen(rig: Rig) -> None:
    """Fail if any non-printable / raw sentinel glyph decoded as middle dot on screen."""
    screen = rig.screen()
    if "\u00b7" in screen:
        raise ScenarioFail(f"non-printable screen glyph detected:\n{screen}")


def _verify_vic20_flash_cold_restart(
    rig: Rig, media: Path, expected_char: bytes, expected_turn: int | None = None, slot: str = "1"
) -> None:
    """Clean-quit UltiMem VICE so ``-umwriteback`` flushes, inspect host CRT, and reload cold."""
    src_crt = rig.vic20_cart_copy
    rig.clean_stop()
    saved_crt = media / rig.port.cartridge
    shutil.copyfile(src_crt, saved_crt)
    slot_idx = int(slot) - 1
    if crt_read_slot(saved_crt, slot_idx) is None:
        raise ScenarioFail(f"UltiMem -umwriteback did not persist slot {slot} M8VCS{slot_idx}/M8SV to host CRT")
    cold_build = Build(disk=saved_crt, prg=rig.build.prg, vs=rig.build.vs, port=rig.port.name)
    check_rig = Rig(rig.port, cold_build, rig.run_dir / "cold_reload", drive9=False)
    try:
        check_rig.boot()
        resume(check_rig, slot=slot)
        same_character(expected_char, check_rig.character())
        if expected_turn is not None:
            assert check_rig.obs is not None
            if check_rig.obs.turn != expected_turn:
                raise ScenarioFail(
                    f"cold-restart turn mismatch: got {check_rig.obs.turn}, expected {expected_turn}"
                )
    finally:
        rig.screens.extend(check_rig.screens)
        check_rig.stop()


def s_save_resume(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save = save_media_handle(rig, media)
    before = rig.character()
    save_first_time(rig)
    if not has_save_media(rig, save):
        raise ScenarioFail(f"no saved game on the save media ({rig.port.name})")
    resume(rig)
    same_character(before, rig.character())
    if rig.port.backend == "vic20":
        _verify_vic20_flash_cold_restart(rig, media, before)


def s_save_overwrite(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save_media_handle(rig, media)
    save_first_time(rig)
    resume(rig)
    for _ in range(3):
        rig.press("5")   # rest: food and turns move on
    after_rest = rig.character()
    save_again(rig)
    resume(rig)
    same_character(after_rest, rig.character())


def _search_tag(rig: Rig) -> str:
    return "srh" if rig.port.platform == "vic20" else "search*"


def _assert_quicksave_row0(rig: Rig, before_turn: int, *, expect_in_place: bool) -> None:
    assert rig.obs is not None
    if not in_game(rig):
        raise ScenarioFail(f"quick-save left command mode:\n{rig.screen()}")
    if "game saved." not in rig.obs.rows[0].lower():
        raise ScenarioFail(f"expected 'Game saved.' on Row 0 after quick-save:\n{rig.screen()}")
    if rig.obs.turn != before_turn:
        raise ScenarioFail(f"quick-save consumed turns ({before_turn} -> {rig.obs.turn})")
    if expect_in_place:
        if "@" not in "\n".join(rig.obs.rows[1:21]):
            raise ScenarioFail(f"in-place quick-save did not preserve viewport '@':\n{rig.screen()}")
        if _search_tag(rig) in "\n".join(rig.obs.rows[21:]).lower():
            raise ScenarioFail(f"quick-save left {_search_tag(rig)} active on status bar:\n{rig.screen()}")


def s_quicksave_roundtrip(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save = save_media_handle(rig, media)
    assert rig.obs is not None
    turn1 = rig.obs.turn
    snap1 = rig.character()

    # Phase 1: first-time SHIFT+S (with Disk Setup if needed + slot choice), stays live in game.
    quicksave_first_time(rig, slot="1")
    if rig.obs.turn != turn1:
        raise ScenarioFail(f"first quick-save consumed turns ({turn1} -> {rig.obs.turn})")
    same_character(snap1, rig.character())

    # Phase 2: play on, enable Search mode, then repeat SHIFT+S (single-key fast path in place).
    for _ in range(3):
        rig.press("5")
    if rig.obs.turn <= turn1:
        raise ScenarioFail(f"turns did not advance after resting ({turn1} -> {rig.obs.turn})")
    rig.press("#")
    search_tag = _search_tag(rig)
    if search_tag not in "\n".join(rig.obs.rows[21:]).lower():
        raise ScenarioFail(f"expected {search_tag!r} on status bar after '#':\n{rig.screen()}")
    turn2 = rig.obs.turn
    rig.press(KEY_QUICKSAVE)
    _assert_quicksave_row0(rig, turn2, expect_in_place=True)
    snap2 = rig.character()

    # Phase 3: diverge with more turns, quit without saving, reload slot 1 -> matches QS #2.
    for _ in range(3):
        rig.press("5")
    if rig.obs.turn <= turn2:
        raise ScenarioFail(f"post-quicksave turns did not advance ({turn2} -> {rig.obs.turn})")
    quit_to_title(rig)
    resume(rig, slot="1")
    same_character(snap2, rig.character())
    if rig.obs.turn != turn2:
        raise ScenarioFail(f"loaded turn mismatch: got {rig.obs.turn}, expected {turn2}")

    # Phase 4: SHIFT+S immediately after L)oad uses the same fast in-place path and persists cleanly.
    rig.press("5")
    turn3 = rig.obs.turn
    snap3 = rig.character()
    rig.press(KEY_QUICKSAVE)
    _assert_quicksave_row0(rig, turn3, expect_in_place=True)
    quit_to_title(rig)
    resume(rig, slot="1")
    same_character(snap3, rig.character())
    if rig.obs.turn != turn3:
        raise ScenarioFail(f"post-reload quick-save turn mismatch: got {rig.obs.turn}, expected {turn3}")

    # Check save media after reload so rig.flush() (detach/attach) never trips 1541 disk-change mid-play.
    if not has_save_media(rig, save):
        raise ScenarioFail(f"no saved game on save media after quick-save ({rig.port.name})")

    # Phase 5: UltiMem -umwriteback persistence across cold emulator restart.
    if rig.port.backend == "vic20":
        _verify_vic20_flash_cold_restart(rig, media, snap3, expected_turn=turn3, slot="1")


def s_quicksave_decline_and_ctrlx(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save_media_handle(rig, media)
    save_first_time(rig, slot="1")

    # Start a second character in the same session so disk setup persists but active slot is $FF.
    new_character_from_title(rig)
    rig.press(KEY_QUICKSAVE)
    rig.expect("Select Slot")
    rig.press("1")
    rig.expect("Overwrite?")
    rig.press("N")
    if not in_game(rig):
        raise ScenarioFail(f"declining quick-save overwrite did not return to game:\n{rig.screen()}")
    assert rig.obs is not None
    if "game saved." in rig.obs.rows[0].lower():
        raise ScenarioFail("declined quick-save printed 'Game saved.'")

    # Active slot must still be unset: pressing SHIFT+S again must prompt Select Slot, not clobber slot 1.
    turn_before = rig.obs.turn
    rig.press(KEY_QUICKSAVE)
    rig.expect("Select Slot")
    rig.press("2")
    _assert_quicksave_row0(rig, turn_before, expect_in_place=False)

    # CTRL+X afterwards prompts Select Slot (marking active slot 2) and exits to title cleanly.
    rig.press(KEY_SAVE)
    rig.expect("Select Slot")
    rig.press("2")
    rig.expect("Overwrite?")
    rig.press("Y")
    answer(rig, [("Press any key", " "), ("-more-", " ")], at_title, limit=6)


def s_quicksave_swap(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    program = Path(rig.worker.disk)
    save = blank_d64(media / "save.d64")
    swaps = swap_prompts(program, save)

    rig.press(KEY_QUICKSAVE)
    answer(rig, [("3) Done", "1"), *swaps], in_game, limit=20)
    assert rig.obs is not None
    if "game saved." not in rig.obs.rows[0].lower():
        raise ScenarioFail(f"single-drive quick-save #1 missing Row 0 confirmation:\n{rig.screen()}")

    rig.press("5")
    turn2 = rig.obs.turn
    snap2 = rig.character()
    rig.press(KEY_QUICKSAVE)
    answer(rig, [p for p in swaps if p[0] not in ("Initialize this disk?", "Select Slot")], in_game, limit=12)
    _assert_quicksave_row0(rig, turn2, expect_in_place=True)

    quit_to_title(rig)
    rig.press("L")
    answer(rig, [("3) Done", "1"), *swaps], in_game, limit=16)
    same_character(snap2, rig.character())
    if rig.obs.turn != turn2:
        raise ScenarioFail(f"single-drive quick-save reload turn mismatch ({rig.obs.turn} != {turn2})")


def s_decline_init(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save = blank_d64(media / "save.d64")
    rig.attach(9, save)
    rig.press(KEY_SAVE)
    answer(rig, [("3) Done", "3"), ("Insert a Save Disk", " ")], "Initialize this disk?")
    rig.press("N")
    back_out(rig, in_game)
    if d64_files(rig.flush(9, save)):
        raise ScenarioFail(f"declining wrote to the disk: {d64_files(save)}")
    save_first_time(rig)
    if not has_save(rig.flush(9, save)):
        raise ScenarioFail(f"no saved game after initializing: {d64_files(save)}")


def s_foreign_disk(rig: Rig, media: Path) -> None:
    save = blank_d64(media / "other.d64", "other game,og")
    payload = media / "other.prg"
    payload.write_bytes(bytes([0x01, 0x08]) + bytes(range(256)) * 8)
    c1541("-attach", str(save), "-write", str(payload), "other game")
    rig.play_to("enter_dungeon")
    rig.attach(9, save)
    save_first_time(rig)
    files = d64_files(rig.flush(9, save))
    if "other game" not in files or not has_save(save):
        raise ScenarioFail(f"the other game's file or the save is missing: {files}")
    resume(rig)


def unformatted_d64(path: Path) -> Path:
    """A .d64 whose every sector reads as error 21 (no sync): a never-formatted disk."""
    path.write_bytes(bytes(D64_SIZE) + bytes([0x03]) * 683)
    return path


def s_unformatted_disk(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.attach(9, unformatted_d64(media / "unformatted.d64"))
    rig.press(KEY_SAVE)
    answer(rig, [("3) Done", "3"), ("Insert a Save Disk", " "), ("Initialize this disk?", "Y")],
           "Could not initialize disk.")
    save = blank_d64(media / "save.d64")
    rig.attach(9, save)
    answer(rig, [("Press any key", " "), ("3) Done", "3"), ("Insert a Save Disk", " "),
                 ("Initialize this disk?", "Y"), ("Select Slot", "1")], at_title)
    if not has_save(rig.flush(9, save)):
        raise ScenarioFail(f"no saved game after recovering: {d64_files(save)}")


def s_program_drive_as_save(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    before = Path(rig.worker.disk).read_bytes()
    rig.press(KEY_SAVE)
    answer(rig, [("3) Done", "2")], "Save drive (8-11)")
    rig.keys("8\r")
    answer(rig, [("3) Done", "3"), ("Press any key", " ")], "Program disk cannot hold saves.")
    if rig.flush(8, Path(rig.worker.disk)).read_bytes() != before:
        raise ScenarioFail("the Program Disk was written to")


def s_write_protected(rig: Rig, media: Path, lose_status: bool = False) -> None:
    rig.play_to("enter_dungeon")
    if rig.port.name == "bbcmaster":
        assert not lose_status
        save = save_media_handle(rig, media)
        save_first_time(rig)
        resume(rig)
        flushed = rig.flush(9, save)
        before = ssd_read(flushed, "$.SAVE0")
        ssd_lock_file(flushed, "$.SAVE0")
        rig.attach(9, save)
        overwrite_slot(rig, "1")
        for _ in range(8):
            if "error" in rig.screen().lower() or at_title(rig):
                break
            rig.press(" ")
        if at_title(rig):
            raise ScenarioFail("saving to a locked BBC save returned to title with no error")
        rig.expect("Disk error")
        if ssd_read(rig.flush(9, save), "$.SAVE0") != before:
            raise ScenarioFail("locked BBC save file changed")
        back_out(rig, in_game)
        return
    save = blank_d64(media / "save.d64")
    rig.attach(9, save)
    save_first_time(rig)
    resume(rig)
    image = rig.flush(9, save).read_bytes()
    rig.attach(9, save, readonly=True)
    (overwrite_slot_losing_status if lose_status else overwrite_slot)(rig, "1")
    for _ in range(6):   # until an error shows, or the save "succeeds" to the title
        if "protect" in rig.screen().lower() or "error" in rig.screen().lower() or at_title(rig):
            break
        rig.press("Y" if "Y/N" in rig.screen() and "Saving" not in rig.screen() else " ")
    changed = rig.flush(9, save).read_bytes() != image
    if at_title(rig):
        raise ScenarioFail("saving to a write-protected disk returned to the title with no error"
                           + (" (and the image changed: VICE wrote it)" if changed else
                              " (the image is unchanged: the save was lost silently)"))
    # A lost status byte cannot be asked for again: an error, not its name.
    rig.expect("Disk error" if lose_status else "Disk is write-protected.")
    if changed:
        raise ScenarioFail("the write-protected image changed")
    back_out(rig, in_game)


def s_status_lost_protected(rig: Rig, media: Path) -> None:
    # The byte lost is the first of the drive's error, not of "00, OK": the
    # save must still fail, never read as saved.
    s_write_protected(rig, media, lose_status=True)


def _verify_full_d64_slot1_intact(rig: Rig, media: Path, save: Path, *, check_drive_status: bool) -> None:
    """Fill ``save`` below save size, verify slot 2 fails cleanly, and keep slot 1 intact."""
    rig.flush(9, save)
    filler = media / "filler.seq"
    # Leave fewer free blocks than a save takes (26 on the C64, 62 on the
    # C128), so the write runs out: the drive's 72 DISK FULL. Filling to 0
    # free made the DOS search past track 35 (67 ILLEGAL TRACK OR SECTOR).
    filler.write_bytes(bytes(254 * (d64_blocks_free(save) - FULL_DISK_LEFT)))
    c1541("-attach", str(save), "-write", str(filler), "filler,s")
    rig.attach(9, save)
    resume(rig)
    first = d64_read(save, SAVE_PREFIX, media / "slot1.bin")
    rig.press(KEY_SAVE)
    answer(rig, [("Select Slot", "2"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
    if at_title(rig) or "game saved" in rig.screen().lower():
        raise ScenarioFail("full D64 save succeeded unexpectedly")
    if check_drive_status:
        # The 1541 says 72 DISK FULL, or, when its search runs past track 35,
        # 67 ILLEGAL TRACK OR SECTOR: the game names only the first.
        drive = rig.drive_error(9)
        if not drive.startswith(("72", "67")):
            raise ScenarioFail(f"the fill did not run the disk out: the drive says {drive!r}")
        rig.expect("Disk is full." if drive.startswith("72") else "Disk error")
    else:
        rig.expect("Disk is full.")
    back_out(rig, in_game)
    if check_drive_status:
        # CBM Save-With-Replace (@0:) fails when free blocks are exhausted; VIC-20 P3DCR
        # intentionally scratches the existing slot before writing so overwrite would succeed.
        overwrite_slot(rig, "1")
        for _ in range(6):
            if save_failed(rig) or at_title(rig):
                break
            rig.press(" ")
    if d64_read(rig.flush(9, save), SAVE_PREFIX, media / "slot1-after.bin") != first:
        raise ScenarioFail("a failed save on a full disk lost or changed the slot 1 save")


def s_full_disk(rig: Rig, media: Path) -> None:
    if rig.port.backend == "vic20_p3":
        rig.boot()
        save = blank_d64(media / "save.d64")
        rig.attach(9, save)
        vic20_p3_select_drive9(rig)
        new_character_from_title(rig)
        rig.press(KEY_SAVE)
        answer(rig, [("Select Slot", "1"), ("Y/N", "Y"), ("Press any key", " ")], at_title)
        _verify_full_d64_slot1_intact(rig, media, save, check_drive_status=False)
        return
    rig.play_to("enter_dungeon")
    platform = rig.port.platform
    if platform == "apple2":
        save = save_media_handle(rig, media)
        save_first_time(rig)
        resume(rig)
        first = po_read(rig.flush(9, save), "THE.GAME")
        po_set_free_blocks(save, 10)
        rig.attach(9, save)
        rig.press(KEY_SAVE)
        answer(rig, [("Select Slot", "2"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
        if at_title(rig) or "game saved" in rig.screen().lower():
            raise ScenarioFail("full ProDOS save succeeded unexpectedly")
        back_out(rig, in_game)
        if po_read(rig.flush(9, save), "THE.GAME") != first:
            raise ScenarioFail("slot 1 save changed after failed full-disk write")
        return
    if platform == "atari8":
        save = save_media_handle(rig, media)
        save_first_time(rig)
        resume(rig)
        first = atr_read(rig.flush(9, save), "SAVE0.SAV")
        rig.detach(9)
        atr_set_file_count(save, "SAVE1.SAV", 4)
        rig.attach(9, save)
        rig.press(KEY_SAVE)
        answer(rig, [("Select Slot", "2"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
        if at_title(rig) or "game saved" in rig.screen().lower():
            raise ScenarioFail("full Atari DOS 2.5 save succeeded unexpectedly")
        back_out(rig, in_game)
        if atr_read(rig.flush(9, save), "SAVE0.SAV") != first:
            raise ScenarioFail("slot 1 save changed after failed full-disk write")
        return
    if platform == "bbcmaster":
        save = save_media_handle(rig, media)
        save_first_time(rig)
        resume(rig)
        before_save0 = ssd_read(rig.flush(9, save), "$.SAVE0")
        rig.detach(9)
        save.write_bytes(ssd_make_image([(0x24, "FILLER", 780 * 256, 20, b""), (0x24, "MORIAID", 6, 2, b"M8SAVE")]))
        rig.attach(9, save)
        rig.press(KEY_SAVE)
        answer(rig, [("Select Slot", "1"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
        if at_title(rig) or "game saved" in rig.screen().lower() or before_save0 is None:
            raise ScenarioFail("full BBC DFS save succeeded unexpectedly")
        back_out(rig, in_game)
        return
    if platform == "cx16":
        save_first_time(rig)
        resume(rig)
        first = (rig.fsroot / "THE.GAME").read_bytes()
        block_dir = rig.fsroot / "THE.GAME2"
        block_dir.mkdir(exist_ok=True)
        (block_dir / "LOCK").write_bytes(b"x")
        try:
            rig.press(KEY_SAVE)
            answer(rig, [("Select Slot", "2"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
            if at_title(rig) or "game saved" in rig.screen().lower():
                raise ScenarioFail("colliding CX16 save write succeeded unexpectedly")
            back_out(rig, in_game)
            if (rig.fsroot / "THE.GAME").read_bytes() != first:
                raise ScenarioFail("slot 1 save changed after colliding HostFS write")
        finally:
            shutil.rmtree(block_dir, ignore_errors=True)
        return
    if rig.port.backend == "cpm":
        save_first_time(rig)
        resume(rig)
        first = (rig.cpm_dir / "SAVE0.SAV").read_bytes()
        block_dir = rig.cpm_dir / "SAVE1.TMP"
        block_dir.mkdir(exist_ok=True)
        (block_dir / "LOCK").write_bytes(b"x")
        try:
            rig.press(KEY_SAVE)
            answer(rig, [("Select Slot", "2"), ("Y/N", "Y"), ("-more-", " ")], save_failed)
            if at_title(rig) or "game saved" in rig.screen().lower():
                raise ScenarioFail("colliding CP/M save write succeeded unexpectedly")
            back_out(rig, in_game)
            if (rig.cpm_dir / "SAVE0.SAV").read_bytes() != first:
                raise ScenarioFail("slot 1 save changed after colliding CP/M write")
        finally:
            shutil.rmtree(block_dir, ignore_errors=True)
        return
    save = blank_d64(media / "save.d64")
    rig.attach(9, save)
    save_first_time(rig)
    _verify_full_d64_slot1_intact(rig, media, save, check_drive_status=True)


def s_load_empty_slot(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    save_media_handle(rig, media)
    save_first_time(rig)
    rig.press("L")
    rig.expect("Select Slot")
    rig.press("2")
    if in_game(rig):
        raise ScenarioFail("an empty slot started a game")
    back_out(rig, at_title)
    resume(rig)


def s_swap_save_resume(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    program = Path(rig.worker.disk)
    save = blank_d64(media / "save.d64")
    before = rig.character()
    swaps = swap_prompts(program, save)
    rig.press(KEY_SAVE)
    answer(rig, [("3) Done", "1"), *swaps], at_title)
    rig.press("L")
    answer(rig, [("3) Done", "1"), *swaps], in_game)
    same_character(before, rig.character())


def s_program_disk_as_save(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.press(KEY_SAVE)
    answer(rig, [("3) Done", "1")], "Insert a separate Save Disk")
    rig.press(" ")   # the Program Disk is still in the drive
    rig.expect("Program disk cannot hold saves.")
    save = blank_d64(media / "save.d64")
    rig.press(" ")
    answer(rig, swap_prompts(Path(rig.worker.disk), save), at_title)
    if not has_save(rig.flush(8, save)):
        raise ScenarioFail(f"no saved game after the right disk: {d64_files(save)}")


def up_to_town(rig: Rig) -> None:
    """Trigger the port's cold disk overlay load from dungeon/town."""
    if rig.port.name == "bbcmaster":
        # OVLGEN/OVLUI are SWR-cached on BBC Master; '?' loads cold OVLHLP.
        rig.press("?")
        if "commands" not in rig.screen().lower() and "movement" not in rig.screen().lower():
            raise ScenarioFail(f"help overlay did not open:\n{rig.screen()}")
        back_out(rig, in_game)
        return
    rig.press("<")
    if not in_game(rig) or rig.obs is None or rig.obs.dlvl != 0:
        raise ScenarioFail(f"not back in town after <:\n{rig.screen()}")


def s_load_retry_town(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    if rig.port.name in ("atari8", "apple2"):
        rig.press("i")
        back_out(rig, in_game)
    name = rig.character()[:16]
    armed = rig.fail_loads(1, TOWN_LOAD[rig.port.name])
    before = rig.retries()
    up_to_town(rig)
    failed = rig.failed_loads(armed)
    if len(failed) != 1 or (rig.retries() - before) % 256 != 1:
        raise ScenarioFail(f"expected one failed and one repeated load: {failed}, "
                           f"{(rig.retries() - before) % 256} repeated")
    if rig.character()[:16] != name:
        raise ScenarioFail("a different character after the trip to town")


def s_load_retry_resume(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.attach(9, blank_d64(media / "save.d64"))
    before = rig.character()
    save_first_time(rig)
    failed = rig.fail_loads(1)
    retries = rig.retries()
    resume(rig)
    if len(failed) != 1 or (rig.retries() - retries) % 256 != 1:
        raise ScenarioFail(f"expected one failed and one repeated load: {failed}, "
                           f"{(rig.retries() - retries) % 256} repeated")
    same_character(before, rig.character())


def s_status_retry_resume(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.attach(9, blank_d64(media / "save.d64"))
    before = rig.character()
    save_first_time(rig)
    probe, failed = PROGRAM_MEDIA_PROBE[rig.port.name]
    lost = rig.lose_status_reads(1, caller=probe)
    failures = rig.count_calls(failed) if failed else []
    resume(rig)
    if len(lost) != 1:
        raise ScenarioFail(f"expected one lost status read, saw {len(lost)}")
    if failures:
        raise ScenarioFail(f"the program disk check failed {len(failures)} time(s) on a lost status read")
    same_character(before, rig.character())


def s_status_lost_save(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.attach(9, blank_d64(media / "save.d64"))
    save_first_time(rig)
    resume(rig)
    for _ in range(3):
        rig.press("5")
    after_rest = rig.character()
    # The status after the write cannot be asked again (a reread goes on
    # mid-message), so the save must report an error rather than guess "saved".
    overwrite_slot_losing_status(rig, "1")
    back_out(rig, in_game)
    quit_to_title(rig)
    resume(rig)                             # the file itself was written
    same_character(after_rest, rig.character())


def s_status_retry_slot(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    rig.attach(9, blank_d64(media / "save.d64"))
    before = rig.character()
    save_first_time(rig)
    # Each slot's probe reads the drive's status before its file: the first
    # read of each of the four is cut short (the byte it pushed for READST),
    # and then the hooks go (on the Plus/4 the probe's address is KERNAL ROM
    # code the load runs for every byte). The probe is in an overlay: it is
    # known by its first instruction.
    tries = rig.game.abi.all_symbols["save_slot_probe_tries"][0]
    probe = bytes([0xA9, 3, 0x8D, tries & 0xFF, tries >> 8])   # lda #3 / sta save_slot_probe_tries
    lost = rig.lose_status_reads(4, caller="save_slot_read_name", byte_at=3, skip=0, code=probe,
                                 within="save_slot_read_name")
    rig.press("L")
    rig.expect("Select Slot")
    if len(lost) != 4:
        raise ScenarioFail(f"expected each of the four slot probes to lose a status read, saw {len(lost)}")
    if re.search(r"1\)\s+Empty", rig.screen()):
        raise ScenarioFail(f"the saved game's slot read as empty:\n{rig.screen()}")
    rig.press("1")
    if rig.obs is None or rig.obs.mode != Mode.COMMAND:
        raise ScenarioFail(f"resume did not reach the command prompt:\n{rig.screen()}")
    same_character(before, rig.character())


def s_load_fail_town(rig: Rig, media: Path) -> None:
    if rig.port.name == "cx16":
        rig.boot()
        legal = rig.fsroot / "LEGALUI"
        backup = rig.fsroot / "LEGALUI.BAK"
        legal.rename(backup)
        try:
            rig.press("A")
            screen = rig.screen()
            if "missing program file" not in screen.lower() or "LEGALUI" not in screen:
                raise ScenarioFail(f"missing LEGALUI prompt incorrect:\n{screen}")
            backup.rename(legal)
            rig.press(" ")
            if "license" not in rig.screen().lower() and "source" not in rig.screen().lower():
                raise ScenarioFail(f"LEGALUI did not open after restore:\n{rig.screen()}")
            back_out(rig, at_title)
        finally:
            if backup.exists() and not legal.exists():
                backup.rename(legal)
        return
    rig.play_to("enter_dungeon")
    if rig.port.name in ("atari8", "apple2"):
        rig.press("i")
        back_out(rig, in_game)
    name = rig.character()[:16]
    attempts = ATTEMPTS_BY_PORT.get(rig.port.name, ATTEMPTS)
    armed = rig.fail_loads(attempts, TOWN_LOAD[rig.port.name])
    trigger = "?" if rig.port.name == "bbcmaster" else "<"
    try:
        rig.press(trigger)
    except Exception as exc:   # a restart or a crash
        raise ScenarioFail(f"a load that never succeeds lost the game: {type(exc).__name__}: "
                           f"{str(exc).splitlines()[0]}") from None
    screen = rig.screen()
    if "Insert program disk" not in screen or TOWN_LOAD[rig.port.name].upper() not in screen.upper():
        raise ScenarioFail(f"a load that never succeeds did not ask for the disk by name:\n{screen}")
    if rig.port.name == "bbcmaster":
        rig.press(" ")
        back_out(rig, in_game)
    else:
        up_to_town_after_key(rig)
    failed = rig.failed_loads(armed)
    if len(failed) != attempts:
        raise ScenarioFail(f"expected {attempts} failed loads: {failed}")
    if rig.character()[:16] != name:
        raise ScenarioFail("a load that never succeeds lost the game (a new character)")


def up_to_town_after_key(rig: Rig) -> None:
    """A key at the program-disk prompt: the load is tried again, into town."""
    rig.press(" ")
    if not in_game(rig) or rig.obs is None or rig.obs.dlvl != 0:
        raise ScenarioFail(f"not in town after the key at the prompt:\n{rig.screen()}")


def s_quit_confirm(rig: Rig, media: Path) -> None:
    rig.play_to("enter_dungeon")
    before = rig.character()
    _press_quit_to_confirm(rig)
    rig.press("N")
    if not in_game(rig):
        raise ScenarioFail(f"N did not return to the game:\n{rig.screen()}")
    if "really want to quit" in norm_screen(rig):
        raise ScenarioFail("the answered question stayed on the message line")
    same_character(before, rig.character())   # no turn taken
    quit_to_title(rig)


def _pick_save_device(rig: Rig, device_text: str) -> None:
    rig.expect("Disk Setup")
    rig.press("2")
    rig.expect("Save drive (8-11)")
    rig.keys(device_text + "\r")


def s_absent_save_drive(rig: Rig, media: Path) -> None:
    rig.boot()
    rig.press("D")
    if rig.port.backend == "vic20_p3":
        rig.expect("STORAGE SETUP")
        rig.press("1")
        rig.expect("IEC DRIVE (8-11)")
        rig.keys("10\r")
        expect_norm(rig, "NO DRIVE ON DEVICE #10")
        assert_printable_screen(rig)
        save_dev = rig.game.mon.mem_get(rig.game.abi.all_symbols["save_device"][0], 1, rig.game.ram)[0]
        if save_dev == 10:
            raise ScenarioFail("absent unit 10 was accepted into save_device")
        rig.press(" ")
        rig.expect("STORAGE SETUP")
        return
    if rig.port.backend == "cpm":
        rig.expect("Disk Setup")
        rig.press("2")
        rig.expect("Save drive (A-P)")
        rig.press("P")
        rig.expect("Drive is not ready.")
        assert_printable_screen(rig)
        save_drv = rig.game.mon.mem_get(rig.game.abi.all_symbols["abi_save_drive"][0], 1, rig.game.ram)[0]
        if save_drv != 0:
            raise ScenarioFail(f"absent CP/M drive P: was accepted into abi_save_drive={save_drv}")
        rig.press(" ")
        rig.expect("3) Done")
        return
    _pick_save_device(rig, "10")
    rig.expect("Drive not found.")
    assert_printable_screen(rig)
    save_dev = rig.game.mon.mem_get(rig.game.abi.all_symbols["save_device"][0], 1, rig.game.ram)[0]
    if save_dev == 10:
        raise ScenarioFail("absent unit 10 was accepted into save_device")
    rig.press(" ")
    rig.expect("3) Done")


def s_empty_drive(rig: Rig, media: Path) -> None:
    rig.boot()
    rig.press("D")
    if rig.port.backend == "vic20_p3":
        rig.expect("STORAGE SETUP")
        rig.press("1")
        rig.expect("IEC DRIVE (8-11)")
        rig.keys("9\r")
        rig.expect("DRIVE NOT READY")
        assert_printable_screen(rig)
        rig.press(" ")
        rig.expect("STORAGE SETUP")
        save_dev = rig.game.mon.mem_get(rig.game.abi.all_symbols["save_device"][0], 1, rig.game.ram)[0]
        if save_dev == 9:
            raise ScenarioFail(f"empty drive 9 was accepted into save_device={save_dev}")
        return
    if rig.port.name == "plus4-cart":
        _pick_save_device(rig, "9")
    answer(rig, [("3) Done", "3"), ("Insert a Save Disk", " "), ("Insert a separate Save Disk", " "),
                 ("Initialize this disk?", "Y")], "Could not initialize disk.")
    rig.expect("Drive is not ready." if rig.port.platform == "plus4" else "Check the disk and try again.")
    assert_printable_screen(rig)
    setup_done = rig.game.mon.mem_get(rig.game.abi.all_symbols["disk_setup_done"][0], 1, rig.game.ram)[0]
    if setup_done != 0:
        raise ScenarioFail(f"empty drive was accepted into disk_setup_done={setup_done}")
    rig.press(" ")
    rig.expect("3) Done")


def s_plus4_1551_absent_10(rig: Rig, media: Path) -> None:
    rig.boot()
    rig.press("D")
    _pick_save_device(rig, "10")
    rig.expect("Drive not found.")
    assert_printable_screen(rig)
    save_dev = rig.game.mon.mem_get(rig.game.abi.all_symbols["save_device"][0], 1, rig.game.ram)[0]
    if save_dev == 10:
        raise ScenarioFail("absent 1551 unit 10 was accepted into save_device")
    rig.press(" ")
    rig.expect("3) Done")
    save1551 = blank_d64(media / "save1551.d64")
    rig.attach(9, save1551)
    answer(rig, [("3) Done", "3"), ("Insert a Save Disk", " "), ("Insert a separate Save Disk", " "),
                 ("Initialize this disk?", "Y")], at_title)
    if MARKER not in d64_files(rig.flush(9, save1551)):
        raise ScenarioFail(f"1551 unit 9 did not initialize marker: {d64_files(save1551)}")


def _hof_setup_and_play(rig: Rig, media: Path) -> tuple[Path, bytes]:
    rig.play_to("enter_dungeon")
    save = save_media_handle(rig, media)
    save_first_time(rig)
    resume(rig)
    abi = rig.game.abi
    raw_name = rig.game.mon.mem_get(abi.player_data, 16, rig.game.ram)
    expected_raw = raw_name.split(b"\x00", 1)[0].rstrip(b" ")
    return save, expected_raw


def _dismiss_to_title_verifying_hof(rig: Rig) -> None:
    saw_high_scores = False
    for _ in range(18):
        scr = rig.screen()
        if "high scores" in scr.lower():
            saw_high_scores = True
        if at_title(rig):
            break
        rig.press(" ")
    if not at_title(rig):
        raise ScenarioFail(f"did not return to title after HoF screen:\n{rig.screen()}")
    if not saw_high_scores:
        raise ScenarioFail("Hall of Fame display did not appear before returning to title")


def _verify_hof_entry(rig: Rig, save: Path, expected_raw: bytes) -> None:
    entries = read_hof_media(rig, save)
    if len(entries) != 1:
        raise ScenarioFail(f"expected 1 Hall of Fame entry, got {len(entries)}: {entries!r}")
    got_raw = bytes(entries[0]["raw_name"]).split(b"\x00", 1)[0].rstrip(b" ")  # type: ignore[arg-type]
    if got_raw != expected_raw:
        raise ScenarioFail(f"Hall of Fame name mismatch: got {got_raw!r}, expected {expected_raw!r}")
    if int(entries[0]["score"]) <= 0 or int(entries[0]["max_dlvl"]) < 1:
        raise ScenarioFail(f"unexpected Hall of Fame entry values: {entries[0]!r}")


def s_hof_death(rig: Rig, media: Path) -> None:
    save, expected_raw = _hof_setup_and_play(rig, media)
    abi, syms = rig.game.abi, rig.game.abi.all_symbols
    mon, ram = rig.game.mon, rig.game.ram
    # Force guaranteed 4-HP/turn poison kill on the next single wait ('5').
    if rig.port.backend == "cpm":
        mon.mem_set(abi.player_data + abi.PL_HP_LO, b"\x01\x00", ram)
        mon.mem_set(syms["abi_player_hp"][0], b"\x01\x00", ram)
    else:
        mon.mem_set(abi.zp_player_hp_lo, b"\x01\x00", ram)
    mon.mem_set(syms["zp_eff_poison"][0], b"\x0a", ram)
    mon.mem_set(abi.player_data + abi.PL_CON_CUR, b"\x03", ram)
    rig.press("5")
    scr_low = rig.screen().lower()
    if "slain" not in scr_low and "died" not in scr_low:
        raise ScenarioFail(f"expected death prompt after lethal poison tick:\n{rig.screen()}")
    _dismiss_to_title_verifying_hof(rig)
    _verify_hof_entry(rig, save, expected_raw)


def s_hof_retire(rig: Rig, media: Path) -> None:
    save, expected_raw = _hof_setup_and_play(rig, media)
    abi = rig.game.abi
    mon, ram = rig.game.mon, rig.game.ram
    if rig.port.backend == "cpm":
        flag_addr = abi.all_symbols["abi_game_flags"][0]
        flags = mon.mem_get(flag_addr, 1, ram)[0]
        flags = (flags | abi.GAME_FLAG_WINNER) & (~abi.GAME_FLAG_WIZARD & 0xFF)
        mon.mem_set(flag_addr, bytes([flags]), ram)
        mon.mem_set(abi.all_symbols["zp_state"][0] + 3, bytes([flags]), ram)
    else:
        flags = mon.mem_get(abi.zp_game_flags, 1, ram)[0]
        flags = (flags | abi.GAME_FLAG_WINNER) & (~abi.GAME_FLAG_WIZARD & 0xFF)
        mon.mem_set(abi.zp_game_flags, bytes([flags]), ram)
    rig.press(KEY_QUIT)
    _dismiss_to_title_verifying_hof(rig)
    _verify_hof_entry(rig, save, expected_raw)


def _boot_c128_missing(rig: Rig, media: Path, fname: str) -> None:
    port = rig.port
    build = Build.shipping(port)
    broken = media / f"missing_{fname}.d71"
    shutil.copyfile(build.disk, broken)
    c1541("-attach", str(broken), "-delete", fname)

    sub_dir = rig.run_dir / f"boot_{fname}"
    sub_dir.mkdir(parents=True, exist_ok=True)
    text_port = allocate_port(520)
    vp = ViceProcess(0, sub_dir, broken, allocate_port(20), port.emulator, port,
                     extra_args=("-remotemonitor", "-remotemonitoraddress", f"127.0.0.1:{text_port}",
                                 "-drive9type", "1541", "-drive9truedrive"))
    text = TextMonitor(text_port)
    try:
        abi = abimod.load(build.vs, port=port)
        mon = vp.start(autostart=False)
        game = Game(mon, abi, sub_dir, hang_emulated_seconds=120.0, port=port)
        dismiss_addr = abi.all_symbols["asset_load_dismiss_key"][0]
        prg = build.prg.read_bytes()
        prg_load = prg[0] | (prg[1] << 8)
        off = 2 + (dismiss_addr - prg_load)
        dismiss_code = prg[off : off + 6]
        cpu = mon.bank("cpu")
        seen: list[str] = []

        game.arm(crash=True)
        cp = mon.checkpoint_set(dismiss_addr)

        def on_dismiss(stop: StopInfo) -> None:
            if mon.mem_get(dismiss_addr, len(dismiss_code), cpu) != dismiss_code:
                return
            vdc_bytes = mon.mem_get(abi.VDC_SCREEN_BASE, 80 * 24, mon.bank("vdc"))
            txt = "\n".join(row.rstrip() for row in decode_rows(vdc_bytes, 80))
            rig.screens.append(txt)
            if "insert program disk" not in txt.lower() or fname.lower() not in txt.lower() or "press any key" not in txt.lower():
                raise ScenarioFail(f"C128 missing-file prompt bad for {fname}:\n{txt}")
            out = text.command(f'attach "{build.disk}" 8')
            if "error" in out.lower():
                raise ScenarioFail(f"reattach full .d71 failed: {out}")
            sp = (stop.registers or {}).get(game.reg_ids["SP"], 0xFF)
            ret = mon.mem_get(0x100 + ((sp + 1) & 0xFF), 2, game.ram)
            ret_addr = ((ret[0] | (ret[1] << 8)) + 1) & 0xFFFF
            req_id = mon.send_registers_set({
                game.reg_ids["A"]: 0x20,
                game.reg_ids["PC"]: ret_addr,
                game.reg_ids["SP"]: (sp + 2) & 0xFF,
            })
            mon.wait(req_id, CMD_REGISTERS_SET)
            seen.append(fname)
            mon.checkpoint_delete(cp)
            del game.stop_hooks[cp]

        game.stop_hooks[cp] = on_dismiss
        mon.resume()
        wall0 = time.monotonic()
        obs = game._run_to_input(wall0)
        while not game.game_loaded():
            game.step -= 1
            mon.resume()
            obs = game._run_to_input(wall0)
        if seen != [fname]:
            raise ScenarioFail(f"C128 did not hit asset_load_dismiss_key for {fname}")
        title = "\n".join(row.rstrip() for row in obs.rows)
        rig.screens.append(title)
        if "N)ew  L)oad" not in title:
            raise ScenarioFail(f"C128 did not reach title after restoring {fname}:\n{title}")
    finally:
        text.close()
        vp.kill()


def s_boot_load_fail(rig: Rig, media: Path) -> None:
    port = rig.port
    build = Build.shipping(port)
    if port.name == "c128":
        for fname in ("128.runtime", "item.cat", "128.huff", "128.cat"):
            _boot_c128_missing(rig, media, fname)
        return
    if port.name == "atari8":
        broken = media / "missing_atari_bnk.atr"
        shutil.copyfile(build.disk, broken)
        atr_delete_file(broken, "ATARI.BNK")
        sub_dir = rig.run_dir / "boot_atari_bnk"
        sub_dir.mkdir(parents=True, exist_ok=True)
        abi = abimod.load(build.vs, port=port)
        proc = MameProcess(0, sub_dir, broken, port, 120.0)
        proc.start(rom_args(port=port), MameGame.tap_spec(abi, port))
        game = MameGame(proc, abi, sub_dir, port=port, hang_emulated_seconds=120.0)
        try:
            obs = game.boot()
            txt = "\n".join(row.rstrip() for row in obs.rows)
            rig.screens.append(txt)
            if "insert program disk" not in txt.lower() or "ATARI.BNK" not in txt or "press any key" not in txt.lower():
                raise ScenarioFail(f"Atari missing ATARI.BNK prompt invalid:\n{txt}")
            game.mon.media_load("flop1", build.disk)
            obs = game.press(0x20)
            txt2 = "\n".join(row.rstrip() for row in obs.rows)
            rig.screens.append(txt2)
            if "N)ew  L)oad" not in txt2:
                raise ScenarioFail(f"Atari did not reach title after restoring ATARI.BNK:\n{txt2}")
        finally:
            proc.kill()
        return
    if port.name == "apple2":
        abi = abimod.load(build.vs, port=port)
        syms = abi.all_symbols
        sub_dir = rig.run_dir / "boot_ovl_title"
        sub_dir.mkdir(parents=True, exist_ok=True)
        probe = syms["hal_storage_program_probe_name"][0]
        fault = (
            f"{syms['alr_left'][0]:X} {syms['alr_len'][0]:X} "
            f"{syms['alr_name_lo'][0]:X} {syms['alr_name_hi'][0]:X} 3 {probe:X} OVL.TITLE"
        )
        proc = MameProcess(0, sub_dir, build.disk, port, 120.0, extra_env={"MORIA8_BRIDGE_FAULT": fault})
        proc.start(rom_args(port=port), MameGame.tap_spec(abi, port))
        game = MameGame(proc, abi, sub_dir, port=port, hang_emulated_seconds=120.0)
        try:
            obs = game.boot()
            txt = "\n".join(row.rstrip() for row in obs.rows)
            rig.screens.append(txt)
            if "insert program disk" not in txt.lower() or "OVL.TITLE" not in txt or "press any key" not in txt.lower():
                raise ScenarioFail(f"Apple IIe missing OVL.TITLE prompt invalid:\n{txt}")
            obs = game.press(0x20)
            txt2 = "\n".join(row.rstrip() for row in obs.rows)
            rig.screens.append(txt2)
            if "N)ew  L)oad" not in txt2:
                raise ScenarioFail(f"Apple IIe did not reach title after dismissing OVL.TITLE prompt:\n{txt2}")
        finally:
            proc.kill()
        return
    if port.name == "bbcmaster":
        sub_rig = Rig(port, build, rig.run_dir / "boot_bbcm", drive9=False)
        try:
            sub_rig.boot()
            sub_rig.fail_loads(3, "OVLSTA")
            sub_rig.press("N")
            scr = sub_rig.screen()
            rig.screens.extend(sub_rig.screens)
            if "insert program disk" not in scr.lower() or "OVLSTA" not in scr or "press any key" not in scr.lower():
                raise ScenarioFail(f"BBC Master missing OVLSTA prompt invalid:\n{scr}")
            sub_rig.press(" ")
            scr2 = sub_rig.screen()
            rig.screens.append(scr2)
            if "N)ew  L)oad" in scr2:
                raise ScenarioFail(f"BBC Master stayed on title after dismissing OVLSTA prompt:\n{scr2}")
        finally:
            sub_rig.stop()
        return
    if port.name == "cx16":
        sub_rig = Rig(port, build, rig.run_dir / "boot_cx16", drive9=False)
        try:
            sub_rig.boot()
            legal = sub_rig.fsroot / "LEGALUI"
            backup = sub_rig.fsroot / "LEGALUI.BAK"
            legal.rename(backup)
            try:
                sub_rig.press("A")
                scr = sub_rig.screen()
                rig.screens.extend(sub_rig.screens)
                if "missing program file" not in scr.lower() or "LEGALUI" not in scr or "press any key" not in scr.lower():
                    raise ScenarioFail(f"CX16 missing LEGALUI prompt invalid:\n{scr}")
                backup.rename(legal)
                sub_rig.press(" ")
                rig.screens.append(sub_rig.screen())
                if "license" not in sub_rig.screen().lower() and "source" not in sub_rig.screen().lower():
                    raise ScenarioFail(f"CX16 did not open LEGALUI after restore:\n{sub_rig.screen()}")
            finally:
                if backup.exists() and not legal.exists():
                    backup.rename(legal)
        finally:
            sub_rig.stop()
        return
    raise ScenarioFail(f"boot_load_fail not implemented for {port.name}")


ALL_DISK_PORTS = ("c64", "plus4", "c128", "apple2", "atari8", "bbcmaster", "cx16")
VICE_PORTS = ("c64", "plus4", "c128")
CART_SAVE_PORTS = ("plus4-cart", "atari8-cart", "cx16-cart")
VIC20_PORTS = ("vic20", "vic20-p3")
CPM_PORTS = ("cpm", "cpm8080")
ALL_SAVE_PORTS = ALL_DISK_PORTS + CART_SAVE_PORTS + VIC20_PORTS + CPM_PORTS


SCENARIOS = [
    Scenario("save_resume", s_save_resume,
             "first save to a blank disk/fsroot/Flash (initialize it), resume from the title",
             ports=ALL_SAVE_PORTS),
    Scenario("save_overwrite", s_save_overwrite,
             "save over slot 1 after playing on; the newer game loads",
             ports=ALL_SAVE_PORTS),
    Scenario("quicksave_roundtrip", s_quicksave_roundtrip,
             "SHIFT+S quick-saves in place (0 turns, clears Search*), continues play, and reloads",
             ports=ALL_SAVE_PORTS),
    Scenario("quicksave_decline_and_ctrlx", s_quicksave_decline_and_ctrlx,
             "declining quick-save overwrite keeps active slot unset; CTRL+X still prompts slot list",
             ports=ALL_SAVE_PORTS),
    Scenario("quicksave_swap", s_quicksave_swap,
             "one drive: SHIFT+S first save and in-place repeat save both handle disk swaps and reload",
             drive9=False, ports=VICE_PORTS),
    Scenario("decline_init", s_decline_init,
             "a blank save disk, initialize declined: nothing written, then accepted",
             ports=VICE_PORTS),
    Scenario("foreign_disk", s_foreign_disk,
             "another program's disk as the save disk: its files survive",
             ports=VICE_PORTS),
    Scenario("unformatted_disk", s_unformatted_disk,
             "a never-formatted save disk fails cleanly; a good one then works",
             ports=VICE_PORTS),
    Scenario("program_drive_as_save", s_program_drive_as_save,
             "drive 8 (the Program Disk) picked as the save drive: refused, nothing written",
             ports=VICE_PORTS),
    Scenario("write_protected", s_write_protected,
             "saving to a write-protected/locked save disk: reported, image unchanged",
             ports=("c64", "plus4", "plus4-cart", "c128", "bbcmaster")),
    Scenario("full_disk", s_full_disk,
             "a new save on a full/colliding save target: reported, slot 1 intact",
             ports=ALL_DISK_PORTS + CART_SAVE_PORTS + ("vic20-p3",) + CPM_PORTS),
    Scenario("load_empty_slot", s_load_empty_slot,
             "loading an empty slot does not start a game",
             ports=ALL_SAVE_PORTS),
    Scenario("swap_save_resume", s_swap_save_resume,
             "one drive: swap to a blank save disk, save, swap back; resume the same way",
             drive9=False, ports=VICE_PORTS),
    Scenario("program_disk_as_save", s_program_disk_as_save,
             "one drive: the Program Disk left in when asked for the save disk is refused",
             drive9=False, ports=VICE_PORTS),
    Scenario("quit_confirm", s_quit_confirm,
             "SHIFT+Q asks first: N plays on (no turn taken), Y quits",
             drive9=False, ports=ALL_SAVE_PORTS),
    Scenario("load_retry_town", s_load_retry_town,
             "one failed load on a cold overlay/town transition is repeated: play goes on",
             reu=False, ports=("c64", "plus4", "c128", "apple2", "atari8", "bbcmaster")),
    Scenario("load_retry_resume", s_load_retry_resume,
             "one failed load while resuming from the title is repeated", reu=False,
             ports=("c64", "plus4")),   # the C128 resumes through its own runtime loader
    Scenario("status_retry_resume", s_status_retry_resume,
             "a drive status read cut short while resuming is asked again", ports=("plus4", "c128")),
    Scenario("status_lost_save", s_status_lost_save,
             "saving over a slot, the file check's status read and the one after the write cut short:"
             " the check asks again, the save reports an error, and the game it wrote loads",
             ports=VICE_PORTS),
    Scenario("status_lost_protected", s_status_lost_protected,
             "saving to a write-protected disk with the status after the write cut short:"
             " still a failure", ports=VICE_PORTS),
    Scenario("status_retry_slot", s_status_retry_slot,
             "the slot list's drive status read cut short: asked again, the saved game loads",
             ports=VICE_PORTS),
    Scenario("load_fail_town", s_load_fail_town,
             "a cold load that keeps failing asks for the program disk/file by name;"
             " a key tries again and the game goes on", reu=False, ports=ALL_DISK_PORTS),
    Scenario("absent_save_drive", s_absent_save_drive,
             "picking an unattached save unit shows not-found/not-ready with clean screen output",
             drive9=False, ports=VICE_PORTS + ("plus4-cart", "vic20-p3") + CPM_PORTS),
    Scenario("empty_drive", s_empty_drive,
             "initializing with no disk in drive 9 fails cleanly with zero garbage bytes",
             ports=VICE_PORTS + ("plus4-cart", "vic20-p3")),
    Scenario("plus4_1551_absent_10", s_plus4_1551_absent_10,
             "Plus/4 with 1551 drives: unit 10 is rejected cleanly and unit 9 initializes without hanging",
             drive9=True, drive9_type="1551",
             extra_args=("-busdevice9", "-drive10type", "1551", "-drive10truedrive"),
             ports=("plus4",)),
    Scenario("hof_death", s_hof_death,
             "death on poisoned player updates on-disk Hall of Fame MH\\x01 record",
             ports=ALL_SAVE_PORTS),
    Scenario("hof_retire", s_hof_retire,
             "winner retirement via SHIFT+Q updates on-disk Hall of Fame MH\\x01 record",
             ports=ALL_SAVE_PORTS),
    Scenario("boot_load_fail", s_boot_load_fail,
             "early-boot/cold required-load failure shows prompt with missing filename and recovers",
             drive9=False, spawn=False, ports=("c128", "apple2", "atari8", "bbcmaster", "cx16")),
]


class RunSummary:
    """``summary.json`` in the run directory, rewritten as each scenario
    starts and ends, so the dashboard shows a run in progress."""

    def __init__(self, out: Path, port: Port, scenarios: list[Scenario]) -> None:
        self.path = out / "summary.json"
        self.data: dict[str, object] = {
            "port": port.name, "started": time.strftime("%Y-%m-%dT%H:%M:%S"), "finished": None,
            "scenarios": [{"name": sc.name, "doc": sc.doc, "outcome": "pending", "seconds": None,
                           "detail": "", "known": sc.expect_fail.get(port.name, "")} for sc in scenarios]}
        self.write()

    def update(self, name: str, **fields: object) -> None:
        for row in self.data["scenarios"]:   # type: ignore[union-attr]
            if row["name"] == name:
                row.update(fields)
        self.write()

    def finish(self) -> None:
        self.data["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S")
        self.write()

    def write(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.data, indent=1))
        tmp.replace(self.path)


def run_scenario(port: Port, scenario: Scenario, out: Path) -> tuple[str, str]:
    run_dir = out / scenario.name
    media = run_dir / "media"
    media.mkdir(parents=True, exist_ok=True)
    rig = Rig(port, Build.shipping(port), run_dir, drive9=scenario.drive9,
              drive9_type=scenario.drive9_type, reu=scenario.reu, extra_args=scenario.extra_args,
              spawn=scenario.spawn)
    started = time.monotonic()
    outcome, detail = "error", "interrupted"   # what the finally records if run() never returns
    try:
        scenario.run(rig, media)
        outcome, detail = "pass", ""
    except ScenarioFail as exc:
        outcome, detail = "fail", str(exc)
    except Exception as exc:   # an emulator or harness error is a failure too, with its cause
        outcome, detail = "error", f"{type(exc).__name__}: {exc}"
    finally:
        (run_dir / "screens.txt").write_text("\n=====\n".join(rig.screens))
        (run_dir / "result.txt").write_text(f"{outcome}\n{detail}\n")
        rig.stop()
    if port.name in scenario.expect_fail:
        outcome = {"pass": "xpass", "fail": "xfail"}.get(outcome, outcome)
    print(f"  {scenario.name:24s} {outcome:6s} {time.monotonic() - started:6.1f}s  {detail.splitlines()[0] if detail else ''}",
          flush=True)
    return outcome, detail


def explore(port: Port, keys: str, drive9: bool, reu: bool, play: str | None, blank9: bool) -> int:
    """Print the screen after each key, from the title or after the bot has
    played to ``play`` (finding a flow's prompts)."""
    run_dir = PLAYTEST_OUT / "disk" / f"explore-{port.name}"
    rig = Rig(port, Build.shipping(port), run_dir, drive9=drive9, reu=reu)
    try:
        if play:
            rig.play_to(play)
        else:
            rig.boot()
        if blank9:
            rig.attach(9, make_blank_save(port.name, run_dir / "blank9"))
        print(rig.screen())
        for ch in keys.encode().decode("unicode_escape"):
            rig.press(ch)
            print(f"--- after {ch!r}")
            print(rig.screen())
    finally:
        rig.stop()
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", default="c64", choices=sorted(PORTS))
    parser.add_argument("--explore", help="keys to press from the title, printing each screen")
    parser.add_argument("--no-drive9", action="store_true")
    parser.add_argument("--no-reu", action="store_true")
    parser.add_argument("--play", help="explore: let the bot play to this goal first")
    parser.add_argument("--blank9", action="store_true", help="explore: a blank disk in drive 9")
    parser.add_argument("--scenarios", help="comma-separated scenario names (default: all)")
    args = parser.parse_args(argv)
    port = PORTS[args.port]
    if port.backend not in ("vice", "vic20", "vic20_p3", "mame", "x16", "cpm"):
        print(f"playtest-disk: {port.name} backend ({port.backend}) is not covered yet "
              "(docs/AI_PLAYTEST_DESIGN.md)", file=sys.stderr)
        return 2
    missing = missing_prereqs(port)
    if missing:
        print(f"playtest-disk: {port.name} prerequisite missing: {'; '.join(missing)}", file=sys.stderr)
        return 2
    check_disk(Build.shipping(port))
    if args.explore is not None:
        return explore(port, args.explore, not args.no_drive9, not args.no_reu, args.play, args.blank9)
    chosen = [sc for sc in SCENARIOS if (not args.scenarios or sc.name in args.scenarios.split(","))
              and (not sc.ports or port.name in sc.ports)]
    out = PLAYTEST_OUT / "disk" / f"{time.strftime('%Y%m%d-%H%M%S')}-{port.name}"
    print(f"disk scenarios on {port.name}: {out}", flush=True)
    summary = RunSummary(out, port, chosen)
    outcomes = []
    for sc in chosen:
        summary.update(sc.name, outcome="running")
        started = time.monotonic()
        outcome, detail = run_scenario(port, sc, out)
        summary.update(sc.name, outcome=outcome, seconds=round(time.monotonic() - started, 1),
                       detail=detail.splitlines()[0][:300] if detail else "")
        outcomes.append(outcome)
    summary.finish()
    bad = [o for o in outcomes if o in ("fail", "error", "xpass")]
    print(f"{len(outcomes) - len(bad)}/{len(outcomes)} as expected", flush=True)
    return 1 if bad or not outcomes else 0


if __name__ == "__main__":
    sys.exit(main())
