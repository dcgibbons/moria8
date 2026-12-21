#!/usr/bin/env python3
"""Headless 11-scenario xvic hardware & gameplay smoke suite for Moria8 VIC-20 (UltiMem 8 MB).

Every launched xvic process is bounded to 30 seconds; monitor operations share
that deadline and use ephemeral loopback ports and scratch logs under --output.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import errno
import json
import os
from pathlib import Path
import pty
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[3]
TOOLS_DIR = ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))
from vice_config import vice_busdevice_flag, vice_config  # noqa: E402
from vice_connector import PROMPT_RE, VICEConnector, allocate_free_port  # noqa: E402

MONITOR_ERROR_RE = re.compile(
    r"(?im)^\s*(?:ERROR\b|Unknown command|Syntax error|Invalid argument|Unknown resource)"
)
SC_TO_ASCII = {i: chr(0x60 + i) for i in range(1, 27)}
SC_TO_ASCII[0x00] = "@"
SC_TO_ASCII[0x1C] = "#"

CRT_HEADER_SIZE = 64
CRT_CHIP_PACKET_SIZE = 16 + 0x2000
EXPECTED_SAVE_V3_BYTES = 7858


def load_symbols(path: Path) -> dict[str, int]:
    return {
        name: int(value, 16)
        for name, value in re.findall(r"^\.label\s+([A-Za-z0-9_]+)=\$([0-9a-fA-F]+)", path.read_text(), re.M)
    }


def load_player_consts() -> tuple[int, int]:
    player_txt = (ROOT / "core" / "6502" / "player.s").read_text()
    item_txt = (ROOT / "core" / "6502" / "item_defs.s").read_text()
    pl_m = re.search(r"^\.const\s+PL_STRUCT_SIZE\s*=\s*(\d+)", player_txt, re.M)
    inv_m = re.search(r"^\.const\s+TOTAL_INV_SLOTS\s*=\s*(\d+)", item_txt, re.M)
    assert pl_m and inv_m, "Missing PL_STRUCT_SIZE / TOTAL_INV_SLOTS"
    return int(pl_m.group(1)), int(inv_m.group(1))


def sc(text: str) -> bytes:
    """Encode ASCII string into KickAssembler screencode_mixed bytes."""
    out = bytearray()
    for ch in text:
        if ch == "@":
            out.append(0x00)
        elif "a" <= ch <= "z":
            out.append(ord(ch) - 0x60)
        else:
            out.append(ord(ch))
    return bytes(out)


def decode_screen(raw: bytes) -> str:
    """Decode 960 bytes of vic_char_shadow to printable 40x24 lines for diagnostics."""
    lines: list[str] = []
    for row in range(24):
        chars: list[str] = []
        for b in raw[row * 40 : (row + 1) * 40]:
            b7 = b & 0x7F
            if b7 in SC_TO_ASCII:
                chars.append(SC_TO_ASCII[b7])
            elif 0x20 <= b7 <= 0x5F:
                chars.append(chr(b7))
            else:
                chars.append(".")
        lines.append("".join(chars).rstrip())
    return "\n".join(lines)


def prepare_run(output_base: Path) -> Path:
    base = output_base.resolve()
    base.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    run_dir = Path(tempfile.mkdtemp(prefix=f"run-{stamp}-", dir=base))
    print(f"Evidence: {run_dir}", flush=True)
    return run_dir


def blank_d64(c1541: str, path: Path) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [c1541, "-format", "moria8save,08", "d64", str(path)],
        check=True,
        capture_output=True,
        timeout=10,
    )
    return path


def unformatted_d64(path: Path) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(bytes(174848) + bytes([0x03]) * 683)
    return path


def marked_d64(c1541: str, path: Path, filler_bytes: int = 0) -> Path:
    blank_d64(c1541, path)
    marker_src = path.parent / f"{path.stem}.marker.bin"
    marker_src.write_bytes(b"M8SAVE")
    try:
        subprocess.run(
            [c1541, "-attach", str(path), "-write", str(marker_src), "moria8.id,s"],
            check=True,
            capture_output=True,
            timeout=10,
        )
    finally:
        marker_src.unlink(missing_ok=True)
    if filler_bytes > 0:
        filler_src = path.parent / f"{path.stem}.filler.bin"
        filler_src.write_bytes(b"\x00" * filler_bytes)
        try:
            subprocess.run(
                [c1541, "-attach", str(path), "-write", str(filler_src), "filler,s"],
                check=True,
                capture_output=True,
                timeout=10,
            )
        finally:
            filler_src.unlink(missing_ok=True)
    return path


def read_crt_bank(crt_path: Path, bank: int) -> bytes:
    data = crt_path.read_bytes()
    off = CRT_HEADER_SIZE + bank * CRT_CHIP_PACKET_SIZE + 16
    return data[off : off + 0x2000]


class VicExperiment:
    def __init__(
        self,
        *,
        name: str,
        run_dir: Path,
        vice: str,
        crt: Path,
        sym: dict[str, int],
        ntsc: bool = True,
        umwriteback: bool = False,
        d64_drive8: Path | None = None,
        d64_drive8_ro: bool = False,
        enable_iec_drive8: bool = False,
    ) -> None:
        self.name = name
        self.sym = sym
        self.out = run_dir / name / "attempt-1"
        self.out.mkdir(parents=True, exist_ok=False)
        self.started = time.monotonic()
        self.deadline = self.started + 30.0
        self.phase = "launch"
        self.checks = 0
        self.watchdog_fired = False
        self.termination_action: str | None = None
        self.closed = False
        self.forbidden: set[tuple[int, int | None]] = set()
        self.event_lock = threading.Lock()
        self.proc: subprocess.Popen[bytes] | None = None
        self.timer: threading.Timer | None = None

        self.crt_copy = self.out / crt.name
        shutil.copyfile(crt, self.crt_copy)

        media_args: list[str] = ["-cartcrt", str(self.crt_copy)]
        if umwriteback:
            media_args.append("-umwriteback")
        if d64_drive8 is not None or enable_iec_drive8:
            media_args += [
                "-drive8truedrive",
                vice_busdevice_flag(vice, 8, enable=False),
                "-drive8type", "1541",
                "-drive9type", "0",
            ]
            if d64_drive8 is not None:
                if d64_drive8_ro:
                    media_args.append("-attach8ro")
                media_args += ["-8", str(d64_drive8.resolve())]
        else:
            media_args += ["-drive8type", "0", "-drive9type", "0"]

        port = allocate_free_port()
        self.mon = VICEConnector(port=port, timeout=0.2)
        self.log = (self.out / "console.log").open("wb", buffering=0)
        self.console_master, console_slave = pty.openpty()
        os.set_blocking(self.console_master, False)
        self.console_stop = threading.Event()
        self.console_thread: threading.Thread | None = None

        command = [
            vice,
            "-console",
            "-config", vice_config(vice),
            "-default", "+saveres", "+autostart-delay-random",
            "-nativemonitor", "-warp",
            "+sound", "-sounddev", "dummy", "+confirmonexit",
            "-ntsc" if ntsc else "-pal",
            *media_args,
            "-remotemonitor", "-remotemonitoraddress", f"127.0.0.1:{port}",
        ]
        self.event("launch", command=command, ntsc=ntsc, port=port)
        try:
            env = dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
            try:
                self.proc = subprocess.Popen(
                    command,
                    stdout=console_slave,
                    stderr=subprocess.STDOUT,
                    env=env,
                    cwd=ROOT,
                )
            finally:
                os.close(console_slave)
            self.console_thread = threading.Thread(target=self._capture_console, daemon=True)
            self.console_thread.start()
            self.timer = threading.Timer(max(0.1, self.deadline - time.monotonic()), self._watchdog)
            self.timer.start()
            self.phase = "connect"
            self.mon.connect()
            self.phase = "running"
            self.cmd("bank cpu")
            title_pc = self.sym["title_menu_loop"]
            self.batch(["del", f"break ${title_pc:04x}"])
            self.cmd("reset 1")
            if not re.search(rf"(?im)^\s*\.;{title_pc:04x}\b", self.cmd("r")):
                self.until(title_pc, blk3_bank=3)
        except Exception as exc:
            self.event("startup_error", error=repr(exc))
            self.close()
            raise

    def event(self, kind: str, **details: object) -> dict[str, object]:
        with self.event_lock:
            record: dict[str, object] = {
                "event": kind,
                "phase": self.phase,
                "elapsed": round(time.monotonic() - self.started, 3),
                "pid": self.proc.pid if self.proc else None,
                "returncode": self.proc.poll() if self.proc else None,
                "checks": self.checks,
                "watchdog_fired": self.watchdog_fired,
                "termination_action": self.termination_action,
                **details,
            }
            with (self.out / "events.jsonl").open("a", encoding="utf-8") as log:
                log.write(json.dumps(record) + "\n")
            return record

    def _capture_console(self) -> None:
        stopping = False
        while True:
            try:
                data = os.read(self.console_master, 65536)
            except BlockingIOError:
                if stopping:
                    return
                stopping = self.console_stop.wait(0.01)
                continue
            except OSError as exc:
                if exc.errno != errno.EIO:
                    self.event("console_error", error=repr(exc))
                return
            if not data:
                return
            self.log.write(data)

    def _watchdog(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.watchdog_fired = True
            self.termination_action = "watchdog_kill"
            try:
                self.proc.kill()
            except ProcessLookupError:
                pass
            self.event("watchdog")

    def _more_response(self) -> str:
        resp = self.mon.read_until_prompt(deadline=self.deadline)
        with (self.out / "monitor.log").open("a", encoding="utf-8") as log:
            log.write(resp + "\n")
        return resp

    def cmd(self, command: str, expect_prompt: bool = True) -> str:
        with (self.out / "monitor.log").open("a", encoding="utf-8") as log:
            log.write(command + "\n")
        resp = self.mon.send_command(command, expect_prompt=expect_prompt, deadline=self.deadline)
        with (self.out / "monitor.log").open("a", encoding="utf-8") as log:
            log.write(resp + "\n")
        while expect_prompt and not PROMPT_RE.search(resp.encode()):
            resp += self._more_response()
        if MONITOR_ERROR_RE.search(resp):
            raise AssertionError(f"VICE monitor error on {command!r}: {resp}")
        return resp

    def batch(self, commands: list[str]) -> str:
        script = self.out / "commands.mon"
        script.write_text("\n".join([*commands, "r"]) + "\n", encoding="utf-8")
        resp = self.cmd(f'pb "{script}"')
        while (
            "STOPWATCH" not in resp
            or not re.search(r"(?m)^\s*\.;[0-9a-fA-F]+", resp)
            or not PROMPT_RE.search(resp.encode())
        ):
            resp += self._more_response()
        if MONITOR_ERROR_RE.search(resp):
            raise AssertionError(f"VICE batch error: {resp}")
        return resp

    def memory(self, address: int, size: int) -> bytes:
        target = self.out / "memory.bin"
        target.unlink(missing_ok=True)
        self.batch(["bank cpu", f'bsave "{target}" 0 ${address:04x} ${address + size - 1:04x}'])
        data = target.read_bytes()
        assert len(data) == size, f"bsave ${address:04x} returned {len(data)} != {size}"
        return data

    def write(self, address: int, data: bytes) -> None:
        target = self.out / "patch.prg"
        target.write_bytes(address.to_bytes(2, "little") + bytes(data))
        self.cmd(f'load "{target}" 0')

    def until(
        self,
        address: int,
        *,
        start: int | None = None,
        alternatives: tuple[int, ...] = (),
        blk3_bank: int | None = None,
        blk5_bank: int | None = None,
    ) -> int:
        targets = (address, *alternatives)
        if blk3_bank is None and any(0x6000 <= t < 0x8000 for t in targets):
            raise ValueError(
                f"BLK3 target(s) {[hex(t) for t in targets if 0x6000 <= t < 0x8000]} require explicit blk3_bank="
            )
        if blk5_bank is None and any(0xA000 <= t < 0xC000 for t in targets):
            raise ValueError(
                f"BLK5 target(s) {[hex(t) for t in targets if 0xA000 <= t < 0xC000]} require explicit blk5_bank="
            )
        commands = ["del"]
        for bad_addr, bad_bank in self.forbidden:
            if 0x6000 <= bad_addr < 0x8000:
                if bad_bank is None:
                    raise ValueError(f"BLK3 forbidden target ${bad_addr:04x} requires explicit bank")
                commands.append(
                    f"break ${bad_addr:04x} if @cpu:${self.sym['vic_blk3_bank']:04x} == ${bad_bank:02x}"
                )
            elif 0xA000 <= bad_addr < 0xC000:
                if bad_bank is None:
                    raise ValueError(f"BLK5 forbidden target ${bad_addr:04x} requires explicit bank")
                commands.append(
                    f"break ${bad_addr:04x} if @cpu:${self.sym['vic_blk5_bank']:04x} == ${bad_bank:02x}"
                )
            else:
                commands.append(f"break ${bad_addr:04x}")
        for target in targets:
            if 0x6000 <= target < 0x8000 and blk3_bank is not None:
                commands.append(
                    f"break ${target:04x} if @cpu:${self.sym['vic_blk3_bank']:04x} == ${blk3_bank:02x}"
                )
            elif 0xA000 <= target < 0xC000 and blk5_bank is not None:
                commands.append(
                    f"break ${target:04x} if @cpu:${self.sym['vic_blk5_bank']:04x} == ${blk5_bank:02x}"
                )
            else:
                commands.append(f"break ${target:04x}")
        self.batch(commands)
        resp = self.cmd("g" if start is None else f"g ${start:04x}")
        while True:
            hit = None
            for target in targets:
                if re.search(rf"(?:C:|PC:|PC=)\$?{target:04x}\b", resp, re.I) or re.search(
                    rf"(?m)^\s*\.;{target:04x}\b", resp, re.I
                ):
                    hit = target
                    break
            if hit is None:
                raise AssertionError(f"Did not reach ${address:04x}: {resp}")
            if 0x6000 <= hit < 0x8000 and blk3_bank is not None:
                if self.memory(self.sym["vic_blk3_bank"], 1)[0] != blk3_bank:
                    resp = self.cmd("g")
                    continue
            if 0xA000 <= hit < 0xC000 and blk5_bank is not None:
                if self.memory(self.sym["vic_blk5_bank"], 1)[0] != blk5_bank:
                    resp = self.cmd("g")
                    continue
            return hit

    def _inject_return(self, byte_val: int) -> None:
        regs = self.cmd("r")
        row = next(line for line in regs.splitlines() if line.strip().startswith(".;"))
        sp = int(row.split()[4], 16)
        ret = int.from_bytes(self.memory(0x0100 + sp + 1, 2), "little") + 1
        self.batch([
            f"r a=${byte_val:02x}",
            f"r sp=${(sp + 2) & 255:02x}",
            f"r pc=${ret:04x}",
        ])

    def key_at_input(self, key_val: str | bytes, wait: bool = True, raw: bool = False) -> None:
        byte_val = ord(key_val) if isinstance(key_val, str) else key_val[0]
        if wait:
            if raw:
                self.until(self.sym["vic_input_get_key_raw_rt"], blk5_bank=5)
            else:
                self.until(
                    self.sym["hal_input_get_key"],
                    alternatives=(self.sym["hal_input_get_text_char"],),
                )
        self._inject_return(byte_val)

    def keys(self, text: str | bytes) -> None:
        raw = text.encode("ascii") if isinstance(text, str) else bytes(text)
        for b in raw:
            self.key_at_input(bytes([b]))

    def screen_shadow(self) -> bytes:
        return self.memory(0x0600, 960)

    def hw_color_ram(self) -> bytes:
        return self.memory(0x9400, 240)

    def write_blk5_sram(self, bank: int, addr: int, data: bytes) -> None:
        saved_cfg, saved_bank = self.memory(self.sym["vic_blk5_cfg"], 2)
        try:
            self.batch([
                "bank cpu",
                "> $9ff2 $ff",
                f"> $9ffe ${bank:02x}",
                "> $9fff $00",
            ])
            self.write(addr, data)
        finally:
            self.batch([
                "bank cpu",
                f"> $9ff2 ${saved_cfg:02x}",
                f"> $9ffe ${saved_bank:02x}",
                "> $9fff $00",
            ])

    def vic_regs(self) -> bytes:
        return self.memory(0x9000, 16)

    def snapshot_state(self) -> dict[str, bytes]:
        pl_size, inv_slots = load_player_consts()
        snap = {
            "player_data": self.memory(self.sym["player_data"], pl_size),
            "zp_player": self.memory(self.sym["zp_player_x"], 2),
            "zp_dlvl": self.memory(self.sym["zp_player_dlvl"], 1),
            "zp_hp": self.memory(self.sym["zp_player_hp_lo"], 2),
            "zp_food": self.memory(self.sym["zp_player_food"], 2),
            "zp_turn": self.memory(self.sym["zp_turn_lo"], 2),
        }
        for name in (
            "inv_item_id",
            "inv_qty",
            "inv_p1",
            "inv_to_hit",
            "inv_to_dam",
            "inv_to_ac",
            "inv_flags",
            "inv_ego",
        ):
            snap[name] = self.memory(self.sym[name], inv_slots)
        return snap

    def create_character(self, *, name: str = "VICTEST", cls_key: str = "A") -> None:
        self.key_at_input("N")
        self.until(self.sym["create_select_race"], blk5_bank=6)
        self.key_at_input("A")  # Human
        self.until(self.sym["create_roll_stats"], blk5_bank=6)
        self.key_at_input("\r")
        self.until(self.sym["create_select_class"], blk5_bank=6)
        self.key_at_input(cls_key)
        self.until(self.sym["create_enter_name"], blk5_bank=6)
        self.keys(name + "\r")
        self.until(self.sym["create_select_gender"], blk5_bank=6)
        self.key_at_input("A")
        self.until(self.sym["input_get_modal_dismiss_key"])
        self.key_at_input(" ")
        self.until(self.sym["main_loop"], blk3_bank=3)

    def save_slot(self, slot_key: str) -> None:
        self.key_at_input(bytes([0x18]))  # CTRL+X
        self.key_at_input(slot_key)
        self.until(self.sym["save_game"], blk3_bank=3)
        self.forbidden.add((self.sym["save_return_fail"], 17))
        try:
            hit = self.until(
                self.sym["save_write_block"],
                alternatives=(self.sym["hal_input_get_key"],),
                blk5_bank=17,
            )
            if hit == self.sym["hal_input_get_key"]:
                self.key_at_input("Y", wait=False)
                self.until(self.sym["save_write_block"], blk5_bank=17)
            for _ in range(4):
                hit = self.until(
                    self.sym["title_menu_loop"],
                    alternatives=(self.sym["msg_show_more"],),
                    blk3_bank=3,
                )
                if hit == self.sym["title_menu_loop"]:
                    return
                self.key_at_input(" ")
            raise AssertionError("Too many --more-- prompts during save")
        finally:
            self.forbidden.discard((self.sym["save_return_fail"], 17))

    def save_slot1(self) -> None:
        self.save_slot("1")

    def load_slot1(self) -> None:
        self.key_at_input("L")
        self.until(self.sym["title_load_game"], blk3_bank=3)
        self.key_at_input("1")
        self.until(self.sym["load_game"], blk3_bank=3)
        for _ in range(4):
            hit = self.until(
                self.sym["main_loop"],
                alternatives=(self.sym["msg_show_more"], self.sym["title_menu_loop"]),
                blk3_bank=3,
            )
            if hit == self.sym["title_menu_loop"]:
                raise AssertionError("load_game returned to title menu")
            if hit == self.sym["main_loop"]:
                return
            self.key_at_input(" ")
        raise AssertionError("Did not reach main_loop after load")

    def die_to_hiscore_screen(self, death_source: int = 0xFE) -> None:
        self.write(self.sym["zp_death_source"], bytes([death_source]))
        hit = self.until(
            self.sym["input_get_modal_dismiss_key"],
            alternatives=(self.sym["hal_input_get_key"],),
            start=self.sym["player_died"],
        )
        for _ in range(3):
            if hit == self.sym["input_get_modal_dismiss_key"]:
                return
            self.key_at_input(" ", wait=False)
            hit = self.until(
                self.sym["input_get_modal_dismiss_key"],
                alternatives=(self.sym["hal_input_get_key"],),
            )
        raise AssertionError("Too many -more- prompts before score_death_screen")

    def pass_check(self, msg: str) -> None:
        self.checks += 1
        self.event("check", message=msg)
        print(f"PASS [{self.name}] {msg}", flush=True)

    def close(self) -> None:
        if self.closed:
            return
        self.closed = True
        if self.timer:
            self.timer.cancel()
        if self.proc and self.proc.poll() is None:
            self.termination_action = "monitor_quit"
            try:
                self.cmd("quit", expect_prompt=False)
            except (OSError, RuntimeError, TimeoutError, AssertionError):
                pass
            try:
                self.proc.wait(timeout=5.0)
            except subprocess.TimeoutExpired:
                self.termination_action = "cleanup_kill"
                self.proc.kill()
                self.proc.wait()
        self.mon.close()
        self.console_stop.set()
        if self.console_thread:
            self.console_thread.join(timeout=1.0)
        os.close(self.console_master)
        self.log.close()
        (self.out / "result.json").write_text(json.dumps(self.event("closed"), indent=2) + "\n", encoding="utf-8")


# ============================================================
# 11 Smoke Scenarios
# ============================================================

def scenario_boot_title_ntsc(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="boot_title_ntsc", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        assert exp.memory(0x9FF3, 1) == b"\x11", "Expected retail 8 MB UltiMem ($9FF3=$11)"
        assert exp.memory(sym["vic_flash_ready"], 1) == b"\x02", "S29GL064N JEDEC probe failed"
        assert exp.memory(sym["vic_save_backend"], 1) == b"\x00", "Expected default Flash backend"
        assert exp.memory(sym["disk_setup_done"], 1) == b"\x02", "Expected diskless setup_done=2"
        assert exp.memory(sym["save_device"], 1) == b"\x08"
        regs = exp.vic_regs()
        assert (regs[0], regs[1], regs[2], regs[3] & 0x7F, regs[5], regs[15]) == (3, 20, 0x18, 0x30, 0xC2, 0x08), (
            f"Unexpected NTSC native VIC-I regs: {[hex(x) for x in regs]}"
        )
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x80", "Expected vic_native_mode=$80 at title"
        cram = exp.memory(0x9400, 24 * 24)
        assert any((b & 0x07) != 0x01 for b in cram), "Expected multi-color native Color RAM at title"
        scr = exp.screen_shadow()
        assert sc("N)ew      L)oad") in scr and sc("D)isk Setup   A)bout") in scr, decode_screen(scr)
        exp.pass_check("NTSC cold boot renders 24x24 UltiMem native title and passes JEDEC probe")
        return exp.checks
    finally:
        exp.close()


def scenario_boot_title_pal(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="boot_title_pal", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=False)
    try:
        regs = exp.vic_regs()
        assert (regs[0], regs[1], regs[2], regs[3] & 0x7F, regs[5]) == (10, 32, 0x18, 0x30, 0xC2), (
            f"Unexpected PAL native VIC-I regs: {[hex(x) for x in regs]}"
        )
        scr = exp.screen_shadow()
        assert sc("Commodore VIC-20 Edition") in scr, decode_screen(scr)
        assert sc("N)ew      L)oad") in scr and sc("D)isk Setup   A)bout") in scr
        exp.pass_check("PAL cold boot detects PAL timing ($9000=10/$9001=32) and renders native title")
        return exp.checks
    finally:
        exp.close()


def scenario_monochrome_display(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="monochrome_display", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x80"
        assert (exp.vic_regs()[2], exp.vic_regs()[3] & 0x7F, exp.vic_regs()[5]) == (0x18, 0x30, 0xC2)

        # '=' is no longer intercepted; it loops back cleanly at title_menu_loop without disturbing native mode
        exp.key_at_input("=")
        exp.until(sym["title_menu_loop"], blk3_bank=3)
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x80"

        # Enter DLvl 1 and verify hybrid transitions (native $C2 gameplay <-> $CC mono bitmap Inventory modal)
        exp.create_character(name="MONOTST")
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x80"
        assert (exp.vic_regs()[2], exp.vic_regs()[3] & 0x7F, exp.vic_regs()[5]) == (0x18, 0x30, 0xC2)
        exp.write(sym["zp_player_x"], bytes([32, 18]))
        exp.key_at_input(">")
        exp.until(sym["main_loop"], blk3_bank=3)
        assert exp.memory(sym["zp_player_dlvl"], 1) == b"\x01", "Failed to descend to DLvl 1"

        vx, vy = exp.memory(sym["zp_view_x"], 2)
        _, py = exp.memory(sym["zp_player_x"], 2)
        vp_row = 0 if (py - vy) >= 6 else 17
        map_y = vy + vp_row
        # Seed [lit floor ($0C), unlit remembered floor ($04), unlit remembered wall ($14)]
        exp.write_blk5_sram(20, 0xA000 + map_y * 80 + vx + 2, b"\x0c\x04\x14")
        exp.key_at_input("I")
        exp.until(sym["hal_input_get_key"])
        bmp_regs = exp.vic_regs()
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x00", "Inventory modal did not enter bitmap mode"
        assert (bmp_regs[2], bmp_regs[3] & 0x7F, bmp_regs[5]) == (0x14, 0x19, 0xCC)
        assert exp.memory(0x1000, 240) == bytes(range(0x10, 0x100)), "Matrix $1000-$10EF corrupt in bitmap modal"
        assert all((b & 0x07) == 0x01 for b in exp.hw_color_ram()), "Bitmap modal Color RAM not monochrome white ($01)"

        exp.key_at_input(" ", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)
        nat_regs = exp.vic_regs()
        assert exp.memory(sym["vic_native_mode"], 1) == b"\x80", "Exiting modal did not restore native mode"
        assert (nat_regs[2], nat_regs[3] & 0x7F, nat_regs[5]) == (0x18, 0x30, 0xC2)

        srow = 2 + vp_row
        scr = exp.screen_shadow()
        got = scr[srow * 40 + 2 : srow * 40 + 5]
        assert got == b"\x2e\x20\x23", (
            f"Expected native LOS [. ' ' #] ($2e $20 $23) at row {srow}, got {got.hex()}"
        )
        cram = [b & 0x07 for b in exp.memory(0x9400 + srow * 24 + 2, 3)]
        assert cram == [0x03, 0x06, 0x06], f"Expected native LOS colors [Cyan, Blue, Blue], got {cram}"
        exp.pass_check("Hybrid native 24x24 ($C2) <-> monochrome bitmap 40x24 ($CC) and LOS color/dimming verified")
        return exp.checks
    finally:
        exp.close()


def scenario_legal_about_and_help(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="legal_about_and_help", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        exp.key_at_input("A")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("1")
        exp.until(sym["legal_page_wait"], blk5_bank=19)
        assert sc("MORIA8 LICENSE NOTICE") in exp.screen_shadow()
        exp.key_at_input("Q")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("2")
        exp.until(sym["legal_page_wait"], blk5_bank=19)
        assert sc("MORIA8 SOURCE OFFER") in exp.screen_shadow()
        exp.key_at_input("Q")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("3")
        exp.until(sym["legal_sysinfo_wait"], blk5_bank=19)
        sys_scr = exp.screen_shadow()
        assert sc("Moria 8 - System Info") in sys_scr, decode_screen(sys_scr)
        assert sc("Save V3 ($23)") in sys_scr, decode_screen(sys_scr)
        exp.key_at_input(" ")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("Q")
        exp.until(sym["title_menu_loop"], blk3_bank=3)
        exp.pass_check("Title About -> LICENSE, SOURCE-OFFER, System Info")

        # Verify read-only Flash UX when JEDEC probe fails (vic_flash_ready == 0)
        orig_flash = exp.memory(sym["vic_flash_ready"], 1)
        exp.write(sym["vic_flash_ready"], b"\x00")
        exp.key_at_input("A")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("3")
        exp.until(sym["legal_sysinfo_wait"], blk5_bank=19)
        assert sc("UltiMem Flash (read-only)") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
        exp.key_at_input(" ")
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("Q")
        exp.until(sym["title_menu_loop"], blk3_bank=3)

        exp.key_at_input("D")
        exp.until(sym["tramp_disk_setup"], blk3_bank=3)
        exp.until(sym["hal_input_get_key"])
        assert sc("ULTIMEM FLASH") in exp.screen_shadow() and sc("(READ-ONLY)") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
        exp.key_at_input("1", wait=False)
        exp.until(sym["input_get_modal_dismiss_key"])
        assert sc("FLASH READ-ONLY /") in exp.screen_shadow() and sc("UNSUPPORTED") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
        exp.key_at_input(" ", wait=False)
        exp.until(sym["hal_input_get_key"])
        exp.key_at_input("Q", wait=False)
        exp.until(sym["title_menu_loop"], blk3_bank=3)
        exp.write(sym["vic_flash_ready"], orig_flash)
        exp.pass_check("Read-only Flash UX (System Info + Disk Setup rejection) verified")

        exp.create_character(name="LEGTST")
        before = exp.snapshot_state()
        exp.key_at_input("?")
        exp.until(sym["hal_input_get_key"])
        assert sc("L:License") in exp.screen_shadow()[:40], decode_screen(exp.screen_shadow())
        exp.key_at_input("L", wait=False)
        exp.until(sym["legal_menu_wait"], blk5_bank=19)
        exp.key_at_input("Q")
        exp.until(sym["hal_input_get_key"])
        exp.key_at_input("Q", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)
        assert exp.snapshot_state() == before, "Help/Legal modal mutated gameplay state"
        exp.pass_check("Gameplay Help -> L:License modal returns with state intact")

        # Verify read-only Flash save attempts fail cleanly without writing Flash
        ro_forbidden = (
            (sym["save_write_block"], 17),
            (sym["vic_flash_erase_sector_body"], 18),
            (sym["vic_flash_prog_page_body"], 18),
        )
        exp.forbidden.update(ro_forbidden)
        try:
            exp.write(sym["vic_flash_ready"], b"\x00")
            exp.key_at_input(bytes([0x18]))  # CTRL+X
            exp.key_at_input("1")
            exp.until(sym["input_get_modal_dismiss_key"])
            assert sc("Disk is write-protected.") in exp.screen_shadow()[:80], decode_screen(exp.screen_shadow())
            exp.key_at_input(" ", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)
            assert exp.snapshot_state() == before, "Read-only Flash save attempt mutated state"

            exp.write(sym["disk_setup_done"], b"\x00")
            exp.key_at_input(bytes([0x18]))  # CTRL+X
            exp.until(sym["tramp_disk_setup"], blk3_bank=3)
            exp.until(sym["hal_input_get_key"])
            assert sc("ULTIMEM FLASH") in exp.screen_shadow() and sc("(READ-ONLY)") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
            exp.key_at_input("Q", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)
            assert exp.memory(sym["disk_setup_done"], 1) == b"\x00"
            assert exp.snapshot_state() == before, "Cold read-only Flash save attempt mutated state"
            exp.pass_check("Read-only Flash Save attempts fail cleanly (write-protected / Disk Setup gate) without writing Flash")
        finally:
            exp.forbidden.difference_update(ro_forbidden)

        return exp.checks
    finally:
        exp.close()


def scenario_town_and_stores(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="town_and_stores", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        exp.create_character(name="TOWNTST")
        assert exp.memory(sym["zp_player_dlvl"], 1) == b"\x00"
        scr = exp.screen_shadow()
        assert sc("LV:1") in scr[21 * 40 :] and sc("DL:0") in scr[21 * 40 :], decode_screen(scr)
        assert sc("H:") in scr[23 * 40 :], decode_screen(scr)
        assert b"\x00" in scr[2 * 40 : 20 * 40], "Player '@' not visible in viewport"
        assert (exp.vic_regs()[5] == 0xC2), f"Expected native $9005=$C2 in Town, got {hex(exp.vic_regs()[5])}"

        # Step onto General Store door at (15, 6) from (15, 7) via 'K' (north)
        exp.write(sym["zp_player_x"], bytes([15, 7]))
        exp.key_at_input("K")
        exp.until(sym["store_enter"], blk5_bank=7)
        exp.until(sym["hal_input_get_key"])
        assert (exp.vic_regs()[5] == 0xCC), f"Expected bitmap $9005=$CC inside Store, got {hex(exp.vic_regs()[5])}"
        exp.key_at_input("\x1b", wait=False)  # Exit store cleanly
        exp.until(sym["main_loop"], blk3_bank=3)
        exp.until(sym["hal_input_get_key"])
        assert (exp.vic_regs()[5] == 0xC2), f"Expected native $9005=$C2 after Store exit, got {hex(exp.vic_regs()[5])}"

        # Shift-Run East (SHIFT+L) along open Town street row 9 without BASIC crash
        exp.write(sym["zp_player_x"], bytes([15, 9]))
        exp.key_at_input(bytes([0xCC]), wait=False)
        hit = exp.until(sym["hal_input_get_key"], alternatives=(sym["msg_show_more"],))
        if hit == sym["msg_show_more"]:
            exp.key_at_input(" ", wait=False)
            exp.until(sym["hal_input_get_key"])
        assert exp.memory(sym["zp_player_dlvl"], 1) == b"\x00"
        run_x = exp.memory(sym["zp_player_x"], 1)[0]
        assert run_x > 15, f"Expected Shift-Run East from x=15 to advance, got x={run_x}"
        # Verify Row 21 status tag remains visible past 10,000,000 AU (9999K vs 10M)
        gold_addr = sym["player_data"] + 43
        orig_gold = exp.memory(gold_addr, 3)
        orig_hunger = exp.memory(sym["zp_hunger_state"], 1)
        try:
            exp.write(sym["zp_hunger_state"], b"\x01")  # HUNGER_HUNGRY -> Hng
            exp.write(gold_addr, (9_999_999).to_bytes(3, "little"))
            exp.key_at_input("#", wait=False)
            exp.until(sym["hal_input_get_key"])
            row21_k = exp.screen_shadow()[21 * 40 : 22 * 40]
            assert sc("AU:9999K") in row21_k and sc("Hng") in row21_k, decode_screen(row21_k)
            exp.write(gold_addr, (10_002_000).to_bytes(3, "little"))
            exp.key_at_input("#", wait=False)  # Also toggles search mode back off
            exp.until(sym["hal_input_get_key"])
            row21_m = exp.screen_shadow()[21 * 40 : 22 * 40]
            assert sc("AU:10M") in row21_m and sc("Hng") in row21_m, decode_screen(row21_m)
        finally:
            exp.write(gold_addr, orig_gold)
            exp.write(sym["zp_hunger_state"], orig_hunger)

        exp.pass_check(f"Town HUD/viewport uniform color, Store 0 exit, 10M+ gold HUD tag, and Shift-Run (SHIFT+L -> x={run_x}) succeed")
        return exp.checks
    finally:
        exp.close()


def scenario_modals_inventory_char_look(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="modals_inventory_char_look", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        exp.create_character(name="MODTST")
        before = exp.snapshot_state()

        exp.key_at_input("I")
        exp.until(sym["hal_input_get_key"])
        norm_rows = decode_screen(exp.screen_shadow()).splitlines()
        assert norm_rows[0].lstrip().startswith("Inventory") and "Burden:" not in norm_rows[0], norm_rows[:4]
        assert "Burden:" in norm_rows[1] and norm_rows[2].startswith(" a) "), norm_rows[:4]
        exp.key_at_input(" ", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)

        exp.key_at_input("E")
        exp.until(sym["hal_input_get_key"])
        assert sc("Equipment") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
        exp.key_at_input(" ", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)

        exp.key_at_input(bytes([0xC3]))  # SHIFT+C
        exp.until(sym["hal_input_get_key"])
        assert sc("modtst") in exp.screen_shadow(), decode_screen(exp.screen_shadow())
        exp.key_at_input(" ", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)

        exp.key_at_input("X")  # Look east toward Town stairs at (32, 18)
        exp.key_at_input("L")
        exp.until(sym["main_loop"], blk3_bank=3)
        assert sc("You see") in exp.screen_shadow()[:80], decode_screen(exp.screen_shadow())

        exp.key_at_input("T")  # 26-col wrapped "Take off which item (a-b)?" cancel without spurious -more-
        exp.key_at_input("\x1b")
        exp.until(sym["main_loop"], blk3_bank=3)
        assert sc("Never mind.") in exp.screen_shadow()[:80], decode_screen(exp.screen_shadow())

        assert exp.snapshot_state() == before, "Modals/Look unexpectedly changed game state"

        # Issue #107: full 22-item pack (a-v) on 40x24 must compact Title+Burden onto row 0
        # so rows 1..22 hold a)..v) intact and row 23 holds the footer without overwriting v).
        inv_arrays = (
            "inv_item_id",
            "inv_qty",
            "inv_p1",
            "inv_to_hit",
            "inv_to_dam",
            "inv_to_ac",
            "inv_flags",
            "inv_ego",
        )
        orig_wt_lo = exp.memory(sym["inven_weight_lo"], 1)
        orig_wt_hi = exp.memory(sym["inven_weight_hi"], 1)
        try:
            for name in inv_arrays:
                fill_val = 1 if name == "inv_qty" else before[name][0]
                exp.write(sym[name], bytes([fill_val]) * 22)
            # Exercise worst-case uint16 weight ("6553.5/300.0 lb") to catch row-0 right-edge clipping.
            exp.write(sym["inven_weight_lo"], b"\xff")
            exp.write(sym["inven_weight_hi"], b"\xff")

            def check_full_pack(expected_footer: str) -> None:
                rows = decode_screen(exp.screen_shadow()).splitlines()
                assert rows[0].startswith(" Inventory"), rows[0]
                assert "Burden:" in rows[0] and "6553.5/" in rows[0], rows[0]
                assert rows[0].rstrip().endswith(" lb"), rows[0]
                assert rows[0].index("Burden:") >= len(" Inventory") + 1, rows[0]
                assert rows[1].startswith(" a) "), rows[1]
                assert rows[22].startswith(" v) "), rows[22]
                assert rows[22][4:] == rows[1][4:] and rows[22][4:].strip(), (rows[1], rows[22])
                assert "Select item" not in rows[22] and "Press any key" not in rows[22], rows[22]
                assert expected_footer in rows[23] and "v)" not in rows[23], rows[23]

            exp.key_at_input("I")
            exp.until(sym["hal_input_get_key"])
            check_full_pack("Press any key")
            exp.key_at_input(" ", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)

            exp.key_at_input("D")
            exp.key_at_input("?")
            exp.until(sym["hal_input_get_key"])
            check_full_pack("Select item")
            exp.key_at_input("\x1b", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)

            # 21-item boundary (slot 21 empty via FI_EMPTY = $FF) must keep the normal non-compact layout.
            exp.write(sym["inv_item_id"] + 21, b"\xff")
            exp.write(sym["inv_qty"] + 21, b"\x00")
            exp.key_at_input("I")
            exp.until(sym["hal_input_get_key"])
            b21 = decode_screen(exp.screen_shadow()).splitlines()
            assert b21[0].lstrip().startswith("Inventory") and "Burden:" not in b21[0], b21[:4]
            assert "Burden:" in b21[1] and b21[2].startswith(" a) "), b21[:4]
            assert b21[22].startswith(" u) "), b21[21:24]
            assert "Press any key" in b21[23], b21[23]
            exp.key_at_input(" ", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)
        finally:
            for name in inv_arrays:
                exp.write(sym[name], before[name][:22])
            exp.write(sym["inven_weight_lo"], orig_wt_lo)
            exp.write(sym["inven_weight_hi"], orig_wt_hi)

        assert exp.snapshot_state() == before, "Full-pack test did not restore game state"
        assert exp.memory(sym["inven_weight_lo"], 1) == orig_wt_lo
        assert exp.memory(sym["inven_weight_hi"], 1) == orig_wt_hi
        exp.pass_check("Inventory (normal, 21-item boundary, full 22-item a-v for i and d ? at 6553.5 lb), Equipment, Character Info, and Look modals all round-trip cleanly")
        return exp.checks
    finally:
        exp.close()


def scenario_dungeon_combat_and_magic(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp = VicExperiment(name="dungeon_combat_and_magic", run_dir=run_dir, vice=args.vice, crt=args.crt, sym=sym, ntsc=True)
    try:
        exp.create_character(name="MAGETST", cls_key="B")  # B = Mage
        regs_before = exp.vic_regs()

        # Drop & pick up non-gold item in Town (exercises tramp_inv_add_carried from ItemActionsOverlay)
        _, inv_slots = load_player_consts()
        ids_before = exp.memory(sym["inv_item_id"], inv_slots)
        qtys_before = exp.memory(sym["inv_qty"], inv_slots)
        inv_before = sorted((item_id, qty) for item_id, qty in zip(ids_before, qtys_before) if qty)
        drop_idx = next(i for i, q in enumerate(qtys_before) if q == 1)
        exp.key_at_input("D")
        exp.key_at_input(chr(ord("A") + drop_idx))
        exp.until(sym["main_loop"], blk3_bank=3)
        exp.key_at_input("G")
        exp.until(sym["main_loop"], blk3_bank=3)
        ids_after = exp.memory(sym["inv_item_id"], inv_slots)
        qtys_after = exp.memory(sym["inv_qty"], inv_slots)
        inv_after = sorted((item_id, qty) for item_id, qty in zip(ids_after, qtys_after) if qty)
        assert inv_after == inv_before, f"Drop+pickup altered inventory: {inv_before} != {inv_after}"

        # Exercise Monster Recall ('/' cancel via vp_render_status_loop & lookup via VicBlk3Aux)
        sp_before = exp.memory(sym["main_loop_sp"], 1)
        exp.key_at_input("/")
        exp.until(sym["hal_input_get_key"])
        exp.key_at_input("\x1b", wait=False)
        exp.until(sym["main_loop"], blk3_bank=3)
        exp.key_at_input("/")
        exp.until(sym["hal_input_get_key"])
        exp.key_at_input("P", wait=False)
        hit = exp.until(sym["main_loop"], alternatives=(sym["hal_input_get_key"],), blk3_bank=3)
        if hit == sym["hal_input_get_key"]:
            exp.key_at_input(" ", wait=False)
            exp.until(sym["main_loop"], blk3_bank=3)
        assert exp.memory(sym["main_loop_sp"], 1) == sp_before, "Monster Recall '/' leaked 6502 stack bytes"

        # Step onto Town stairs at (32, 18) and descend to DLvl 3 (exercises tramp_spawn_nest_gold)
        exp.key_at_input("L")
        exp.until(sym["main_loop"], blk3_bank=3)
        exp.write(sym["zp_player_dlvl"], b"\x02")
        exp.key_at_input(">")
        exp.until(sym["cmd_stairs_dn"], blk3_bank=3)
        exp.until(sym["main_loop"], blk3_bank=3)
        assert exp.memory(sym["zp_player_dlvl"], 1) == b"\x03", "Failed to descend to DLvl 3"
        assert exp.memory(sym["eff_detect_timer"], 1) == b"\x00", "eff_detect_timer unexpectedly nonzero"

        # Verify active monsters are not falsely MF_DETECTED ($10) when eff_detect_timer == 0
        mtab = exp.memory(sym["monster_table"], 32 * 12)
        active_flags = [mtab[i * 12 + 5] for i in range(32) if mtab[i * 12] != 0]
        if active_flags:
            assert any((f & 0x10) == 0 for f in active_flags), (
                f"All active monsters falsely marked MF_DETECTED: {[hex(f) for f in active_flags]}"
            )

        # Stage a monster drop (chest_fulfill_loot -> turn_post_action overlay restore) + rest turn
        px, py = exp.memory(sym["zp_player_x"], 2)
        exp.write(sym["md_count"], bytes([1]))
        exp.write(sym["md_x"], bytes([px]))
        exp.write(sym["md_y"], bytes([py]))
        exp.write(sym["md_flags"], bytes([1]))
        exp.key_at_input("5")
        exp.until(sym["main_loop"], blk3_bank=3)
        assert exp.memory(sym["md_count"], 1) == b"\x00", "chest_fulfill_loot did not drain staged drop"
        turn_lo = exp.memory(sym["zp_turn_lo"], 1)[0]
        assert turn_lo >= 3, f"Expected turn counter >= 3, got {turn_lo}"

        # Exercise SpellOverlay study ('F'), '?' spell list, and Magic Missile cast
        # PL_MANA = 37, PL_MAX_MANA = 38, PL_NEW_SPELLS = 73 (core/6502/player.s)
        if exp.memory(sym["player_data"] + 73, 1)[0] == 0:
            exp.write(sym["player_data"] + 73, b"\x01")
        mp_cur = max(exp.memory(sym["zp_player_mp"], 1)[0], 5)
        exp.write(sym["zp_player_mp"], bytes([mp_cur]))
        exp.write(sym["player_data"] + 37, bytes([mp_cur]))
        max_mp = max(exp.memory(sym["player_data"] + 38, 1)[0], mp_cur)
        exp.write(sym["player_data"] + 38, bytes([max_mp]))

        # Study Magic Missile ('F' -> book 'A' -> spell 'A')
        exp.key_at_input("F")
        exp.key_at_input("A")
        exp.key_at_input("A")
        exp.until(sym["main_loop"], blk3_bank=3)

        # Open spell list ('M' -> book 'A' -> '?') and cancel back to main_loop
        exp.key_at_input("M")
        exp.key_at_input("A")
        exp.key_at_input("?")
        exp.key_at_input("\x1b")
        exp.until(sym["main_loop"], blk3_bank=3)

        # Cast Magic Missile ('M' -> book 'A' -> spell 'A' -> dir '6' East)
        mp_before = exp.memory(sym["zp_player_mp"], 1)[0]
        exp.key_at_input("M")
        exp.key_at_input("A")
        exp.key_at_input("A")
        for i in range(4):
            hit = exp.until(sym["main_loop"], alternatives=(sym["hal_input_get_key"],), blk3_bank=3)
            if hit == sym["main_loop"]:
                break
            exp.key_at_input("6" if i == 0 else " ", wait=False)
        else:
            raise AssertionError("Magic Missile cast did not return to main_loop")
        assert exp.memory(sym["zp_player_mp"], 1)[0] < mp_before, "Spell cast did not consume MP"

        regs_after = exp.vic_regs()
        assert (regs_after[2], regs_after[3] & 0x7F, regs_after[5]) == (0x18, 0x30, 0xC2)
        assert (regs_after[14] & 0xF0) == (regs_before[14] & 0xF0), "$900E aux nibble corrupted by SFX"
        exp.pass_check("Item pickup, Recall '/', DLvl 3 nest gen, chest_fulfill_loot, and SpellOverlay all pass")
        return exp.checks
    finally:
        exp.close()


def with_zp_synced(snap: dict[str, bytes]) -> dict[str, bytes]:
    pl = bytearray(snap["player_data"])
    pl[49:51] = snap["zp_player"]
    pl[51:53] = snap["zp_food"]
    return {**snap, "player_data": bytes(pl)}


def scenario_flash_save_load_roundtrip(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp1 = VicExperiment(
        name="flash_save_write",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        umwriteback=True,
    )
    saved_crt = exp1.crt_copy
    before: dict[str, bytes]
    try:
        exp1.create_character(name="FLSAVE")
        exp1.key_at_input("L")
        exp1.until(sym["main_loop"], blk3_bank=3)
        exp1.key_at_input(">")
        exp1.until(sym["main_loop"], blk3_bank=3)
        assert exp1.memory(sym["zp_player_dlvl"], 1) == b"\x01"
        exp1.key_at_input("5")
        exp1.until(sym["main_loop"], blk3_bank=3)
        before = exp1.snapshot_state()
        exp1.save_slot1()
        exp1.pass_check("Flash Slot 1 Save V3 completed without error")
    finally:
        exp1.close()

    # Verify -umwriteback persisted M8VCS0 + 7858 B Save V3 into CRT Bank 24 (Sector 3)
    bank24 = read_crt_bank(saved_crt, 24)
    assert bank24[:8] == b"M8VCS0\x01\x00", f"Bad Bank 24 magic: {bank24[:8]!r}"
    payload_len = struct.unpack_from("<H", bank24, 8)[0]
    assert payload_len == EXPECTED_SAVE_V3_BYTES, f"Save len {payload_len} != {EXPECTED_SAVE_V3_BYTES}"
    assert bank24[10:18] == b"M8SV\x0a\x01\x20\x23", f"Bad Save V3 header: {bank24[10:18].hex()}"

    # Cold-boot second xvic instance using the persisted CRT and reload Slot 1
    exp2 = VicExperiment(
        name="flash_save_reload",
        run_dir=run_dir,
        vice=args.vice,
        crt=saved_crt,
        sym=sym,
        ntsc=True,
        umwriteback=True,
    )
    try:
        exp2.load_slot1()
        after = exp2.snapshot_state()
        assert after == with_zp_synced(before), "Reloaded Flash save state differs from pre-save snapshot"
        exp2.pass_check("Cold restart reloaded Save V3 (7858 B) from UltiMem Flash Sector 3 intact")
        exp2.save_slot("2")
        exp2.pass_check("Flash Slot 2 Save V3 (Sector 4) completed without error")
    finally:
        exp2.close()

    bank32 = read_crt_bank(exp2.crt_copy, 32)
    assert bank32[:8] == b"M8VCS1\x01\x00", f"Bad Bank 32 magic: {bank32[:8]!r}"
    slot2_len = struct.unpack_from("<H", bank32, 8)[0]
    assert slot2_len == EXPECTED_SAVE_V3_BYTES, f"Slot 2 len {slot2_len} != {EXPECTED_SAVE_V3_BYTES}"
    assert bank32[10:18] == b"M8SV\x0a\x01\x20\x23", f"Bad Slot 2 Save V3 header: {bank32[10:18].hex()}"
    return exp1.checks + exp2.checks


def scenario_flash_death_hiscore(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    exp1 = VicExperiment(
        name="flash_death_hiscore_write",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        umwriteback=True,
    )
    saved_crt = exp1.crt_copy
    try:
        exp1.create_character(name="HOFTST")
        exp1.key_at_input("L")
        exp1.until(sym["main_loop"], blk3_bank=3)
        exp1.key_at_input(">")
        exp1.until(sym["main_loop"], blk3_bank=3)
        exp1.die_to_hiscore_screen()
        assert sc("High Scores") in exp1.screen_shadow(), decode_screen(exp1.screen_shadow())
        exp1.key_at_input(" ", wait=False)
        exp1.until(sym["title_menu_loop"], blk3_bank=3)
        exp1.pass_check("Death/Quit persisted Hall of Fame to UltiMem Flash")
    finally:
        exp1.close()

    bank56 = read_crt_bank(saved_crt, 56)
    assert bank56[:8] == b"M8VHOF\x01\x00", f"Bad Bank 56 magic: {bank56[:8]!r}"
    hof_len = struct.unpack_from("<H", bank56, 8)[0]
    assert hof_len >= 4 + 23, f"Unexpected HOF length: {hof_len}"
    assert bank56[10:14] == b"MH\x01\x01", f"Unexpected HOF header: {bank56[10:16]!r}"
    assert sc("hoftst") in bank56[14 : 10 + hof_len], "HOFTST entry missing in Bank 56 HOF"

    exp2 = VicExperiment(
        name="flash_death_hiscore_reload",
        run_dir=run_dir,
        vice=args.vice,
        crt=saved_crt,
        sym=sym,
        ntsc=True,
        umwriteback=True,
    )
    try:
        exp2.create_character(name="HOFTW2")
        exp2.die_to_hiscore_screen()
        scr = exp2.screen_shadow()
        assert sc("hoftst") in scr and sc("hoftw2") in scr, decode_screen(scr)
        exp2.key_at_input(" ", wait=False)
        exp2.until(sym["title_menu_loop"], blk3_bank=3)
        exp2.pass_check("Cold restart loaded & merged persisted Hall of Fame from Flash Sector 7")
        return exp1.checks + exp2.checks
    finally:
        exp2.close()


def scenario_iec_d64_save_load_and_absent_drive(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    d64_path = blank_d64(args.c1541, run_dir / "iec_d64_save_load_and_absent_drive" / "save.d64")
    exp = VicExperiment(
        name="iec_d64_save_write",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=d64_path,
        enable_iec_drive8=True,
    )
    before: dict[str, bytes]
    try:
        exp.key_at_input("D")
        exp.until(sym["tramp_disk_setup"], blk3_bank=3)

        # Absent IEC drive 9 probe must fail cleanly without hanging or printing $FF
        exp.key_at_input("2")
        exp.keys("9\r")
        exp.until(sym["input_get_modal_dismiss_key"])
        absent_scr = exp.screen_shadow()
        assert sc("NO DRIVE ON DEVICE #9") in absent_scr, decode_screen(absent_scr)
        assert b"\xff" not in absent_scr, "Leaked raw $FF sentinel to screen"
        exp.key_at_input(" ", wait=False)

        # Select Drive 8 blank disk -> initialize MORIA8.ID marker
        exp.key_at_input("2")
        exp.keys("8\r")
        exp.until(sym["input_get_modal_dismiss_key"])
        init_scr = exp.screen_shadow()
        assert sc("INIT SAVE DISK? (Y/N)") in init_scr, decode_screen(init_scr)
        exp.key_at_input("Y", wait=False)
        exp.until(sym["title_menu_loop"], blk3_bank=3)
        assert exp.memory(sym["vic_save_backend"], 1) == b"\x01"
        assert exp.memory(sym["save_device"], 1) == b"\x08"
        assert exp.memory(sym["disk_setup_done"], 1) == b"\x02"
        exp.pass_check("Absent Drive 9 error path + Drive 8 MORIA8.ID initialization passed")

        # Save V3 onto IEC .d64 cleanly
        exp.create_character(name="IECSAV")
        exp.key_at_input("L")
        exp.until(sym["main_loop"], blk3_bank=3)
        exp.key_at_input(">")
        exp.until(sym["main_loop"], blk3_bank=3)
        before = exp.snapshot_state()
        exp.save_slot1()
        exp.pass_check("IEC .d64 Save V3 write completed")
    finally:
        exp.close()

    # Inspect flushed .d64 on host via c1541
    listing = subprocess.run(
        [args.c1541, str(d64_path), "-list"],
        check=True,
        capture_output=True,
        text=True,
        timeout=10,
    ).stdout.lower()
    assert "moria8.id" in listing and "the.game" in listing, listing

    extracted = run_dir / "iec_d64_save_load_and_absent_drive" / "the.game"
    subprocess.run(
        [args.c1541, "-attach", str(d64_path), "-read", "the.game,s", str(extracted)],
        check=True,
        capture_output=True,
        timeout=10,
    )
    raw_save = extracted.read_bytes()
    assert len(raw_save) == EXPECTED_SAVE_V3_BYTES, f"IEC save len {len(raw_save)} != {EXPECTED_SAVE_V3_BYTES}"
    assert raw_save[:8] == b"M8SV\x0a\x01\x20\x23", f"Bad IEC Save V3 header: {raw_save[:8].hex()}"

    # Cold-boot second xvic instance, select already-initialized Drive 8 (no init prompt), and reload Slot 1
    exp2 = VicExperiment(
        name="iec_d64_save_reload",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=d64_path,
        enable_iec_drive8=True,
    )
    try:
        exp2.key_at_input("D")
        exp2.until(sym["tramp_disk_setup"], blk3_bank=3)
        exp2.key_at_input("2")
        exp2.keys("8\r")
        exp2.until(sym["title_menu_loop"], blk3_bank=3)
        assert exp2.memory(sym["vic_save_backend"], 1) == b"\x01"
        assert exp2.memory(sym["save_device"], 1) == b"\x08"
        assert exp2.memory(sym["disk_setup_done"], 1) == b"\x02"

        exp2.load_slot1()
        assert exp2.snapshot_state() == with_zp_synced(before), "Reloaded IEC Save V3 differs from pre-save snapshot"
        exp2.pass_check("IEC .d64 Save V3 (7858 B) extracted & round-tripped identically across cold boot")

        # Advance 1 turn and overwrite Slot 1 on IEC .d64 (exercises scratch-before-overwrite)
        exp2.key_at_input("5")
        exp2.until(sym["main_loop"], blk3_bank=3)
        before2 = exp2.snapshot_state()
        exp2.save_slot1()
        exp2.pass_check("IEC .d64 Slot 1 overwrite (scratch-before-write) completed")
    finally:
        exp2.close()

    exp3 = VicExperiment(
        name="iec_d64_overwrite_reload",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=d64_path,
        enable_iec_drive8=True,
    )
    try:
        exp3.key_at_input("D")
        exp3.until(sym["tramp_disk_setup"], blk3_bank=3)
        exp3.key_at_input("2")
        exp3.keys("8\r")
        exp3.until(sym["title_menu_loop"], blk3_bank=3)
        exp3.load_slot1()
        assert exp3.snapshot_state() == with_zp_synced(before2), "Overwritten IEC Save V3 differs from snapshot"
        exp3.pass_check("IEC .d64 overwritten Save V3 reloaded identically across cold boot")
        return exp.checks + exp2.checks + exp3.checks
    finally:
        exp3.close()


def _select_iec_drive8(exp: VicExperiment, sym: dict[str, int]) -> None:
    exp.key_at_input("D")
    exp.until(sym["tramp_disk_setup"], blk3_bank=3)
    exp.key_at_input("2")
    exp.keys("8\r")
    exp.until(sym["title_menu_loop"], blk3_bank=3)
    assert exp.memory(sym["vic_save_backend"], 1) == b"\x01"
    assert exp.memory(sym["save_device"], 1) == b"\x08"
    assert exp.memory(sym["disk_setup_done"], 1) == b"\x02"


def scenario_iec_fault_recovery_and_hiscore(args: argparse.Namespace, run_dir: Path, sym: dict[str, int]) -> int:
    scen_dir = run_dir / "iec_fault_recovery_and_hiscore"
    total_checks = 0

    # 1. Unformatted disk (1541 error 21 NO SYNC) fails cleanly without leaking $FF
    unfmt_path = unformatted_d64(scen_dir / "unformatted.d64")
    exp_unfmt = VicExperiment(
        name="iec_unformatted_disk",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=unfmt_path,
        enable_iec_drive8=True,
    )
    try:
        exp_unfmt.key_at_input("D")
        exp_unfmt.until(sym["tramp_disk_setup"], blk3_bank=3)
        exp_unfmt.key_at_input("2")
        exp_unfmt.keys("8\r")
        exp_unfmt.until(sym["input_get_modal_dismiss_key"])
        scr = exp_unfmt.screen_shadow()
        assert sc("DRIVE NOT READY") in scr, decode_screen(scr)
        assert sc("STATUS: 21") in scr, decode_screen(scr)
        assert b"\xff" not in scr, "Leaked raw $FF sentinel to screen on unformatted disk"
        exp_unfmt.key_at_input(" ", wait=False)
        exp_unfmt.key_at_input("Q")
        exp_unfmt.until(sym["title_menu_loop"], blk3_bank=3)
        exp_unfmt.pass_check("Unformatted .d64 (DOS 21) fails cleanly in Disk Setup without hanging or $FF leak")
        total_checks += exp_unfmt.checks
    finally:
        exp_unfmt.close()

    # 2. IEC write-protected disk (DOS 26) refuses save without modifying image
    ro_d64 = marked_d64(args.c1541, scen_dir / "ro_save.d64")
    ro_bytes = ro_d64.read_bytes()
    os.chmod(ro_d64, 0o444)
    exp_ro = VicExperiment(
        name="iec_write_protected",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=ro_d64,
        d64_drive8_ro=True,
        enable_iec_drive8=True,
    )
    try:
        _select_iec_drive8(exp_ro, sym)
        exp_ro.create_character(name="IECWP")
        before = exp_ro.snapshot_state()
        exp_ro.key_at_input(bytes([0x18]))  # CTRL+X
        exp_ro.key_at_input("1")
        exp_ro.until(sym["input_get_modal_dismiss_key"])
        assert sc("Disk is write-protected.") in exp_ro.screen_shadow()[:80], decode_screen(exp_ro.screen_shadow())
        exp_ro.key_at_input(" ", wait=False)
        exp_ro.until(sym["main_loop"], blk3_bank=3)
        assert exp_ro.snapshot_state() == before
        exp_ro.pass_check("IEC write-protected .d64 (DOS 26) prints write-protected and leaves state intact")
        total_checks += exp_ro.checks
    finally:
        exp_ro.close()
        os.chmod(ro_d64, 0o644)
    assert ro_d64.read_bytes() == ro_bytes, "Write-protected IEC .d64 image was modified on host"

    # 3. IEC full disk (DOS 72) reports Disk is full. and returns cleanly
    full_d64 = marked_d64(args.c1541, scen_dir / "full_save.d64", filler_bytes=650 * 254)
    exp_full = VicExperiment(
        name="iec_full_disk",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=full_d64,
        enable_iec_drive8=True,
    )
    try:
        _select_iec_drive8(exp_full, sym)
        exp_full.create_character(name="IECFUL")
        before = exp_full.snapshot_state()
        exp_full.key_at_input(bytes([0x18]))  # CTRL+X
        exp_full.key_at_input("1")
        exp_full.until(sym["input_get_modal_dismiss_key"])
        assert sc("Disk is full.") in exp_full.screen_shadow()[:80], decode_screen(exp_full.screen_shadow())
        exp_full.key_at_input(" ", wait=False)
        exp_full.until(sym["main_loop"], blk3_bank=3)
        assert exp_full.snapshot_state() == before
        exp_full.pass_check("IEC full .d64 (DOS 72) reports Disk is full. and returns cleanly to gameplay")
        total_checks += exp_full.checks
    finally:
        exp_full.close()

    # 4. JiffyDOS lost-byte retry (vic_cdrs_lost) + IEC Hall of Fame (VC.HALL.FAME) persistence/merge
    hof_d64 = marked_d64(args.c1541, scen_dir / "hof_save.d64")
    exp_hof1 = VicExperiment(
        name="iec_lost_status_and_hof1",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=hof_d64,
        enable_iec_drive8=True,
    )
    try:
        _select_iec_drive8(exp_hof1, sym)
        exp_hof1.create_character(name="IECHOF")
        exp_hof1.key_at_input(bytes([0x18]))  # CTRL+X
        exp_hof1.key_at_input("1")
        exp_hof1.until(sym["save_file_exists"], blk3_bank=3)
        exp_hof1.until(sym["vic_iec_close_cmd_channel_body"], blk3_bank=18)
        exp_hof1.write(sym["vic_cdrs_lost"], b"\x02")
        exp_hof1.until(sym["vic_iec_close_cmd_channel_body"], blk3_bank=18)
        exp_hof1.until(sym["save_write_block"], blk5_bank=17)
        hit = exp_hof1.until(sym["title_menu_loop"], alternatives=(sym["msg_show_more"],), blk3_bank=3)
        if hit == sym["msg_show_more"]:
            exp_hof1.key_at_input(" ")
            exp_hof1.until(sym["title_menu_loop"], blk3_bank=3)
        exp_hof1.pass_check("JiffyDOS lost-byte status probe (vic_cdrs_lost) retried and saved Slot 1 cleanly")

        exp_hof1.load_slot1()
        exp_hof1.die_to_hiscore_screen()
        assert sc("High Scores") in exp_hof1.screen_shadow(), decode_screen(exp_hof1.screen_shadow())
        exp_hof1.key_at_input(" ", wait=False)
        exp_hof1.until(sym["title_menu_loop"], blk3_bank=3)
        exp_hof1.pass_check("IEC death persisted VC.HALL.FAME on Drive 8 .d64")
        total_checks += exp_hof1.checks
    finally:
        exp_hof1.close()

    listing = subprocess.run(
        [args.c1541, str(hof_d64), "-list"],
        check=True,
        capture_output=True,
        text=True,
        timeout=10,
    ).stdout.lower()
    assert "vc.hall.fame" in listing, listing

    exp_hof2 = VicExperiment(
        name="iec_hof_reload_merge",
        run_dir=run_dir,
        vice=args.vice,
        crt=args.crt,
        sym=sym,
        ntsc=True,
        d64_drive8=hof_d64,
        enable_iec_drive8=True,
    )
    try:
        _select_iec_drive8(exp_hof2, sym)
        exp_hof2.create_character(name="IECHF2")
        exp_hof2.die_to_hiscore_screen()
        scr = exp_hof2.screen_shadow()
        assert sc("iechof") in scr and sc("iechf2") in scr, decode_screen(scr)
        exp_hof2.key_at_input(" ", wait=False)
        exp_hof2.until(sym["title_menu_loop"], blk3_bank=3)
        exp_hof2.pass_check("Cold restart loaded & merged persisted VC.HALL.FAME from IEC .d64")
        total_checks += exp_hof2.checks
        return total_checks
    finally:
        exp_hof2.close()


SCENARIOS = {
    "boot_title_ntsc": scenario_boot_title_ntsc,
    "boot_title_pal": scenario_boot_title_pal,
    "monochrome_display": scenario_monochrome_display,
    "legal_about_and_help": scenario_legal_about_and_help,
    "town_and_stores": scenario_town_and_stores,
    "modals_inventory_char_look": scenario_modals_inventory_char_look,
    "dungeon_combat_and_magic": scenario_dungeon_combat_and_magic,
    "flash_save_load_roundtrip": scenario_flash_save_load_roundtrip,
    "flash_death_hiscore": scenario_flash_death_hiscore,
    "iec_d64_save_load_and_absent_drive": scenario_iec_d64_save_load_and_absent_drive,
    "iec_fault_recovery_and_hiscore": scenario_iec_fault_recovery_and_hiscore,
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--crt", type=Path, required=True, help="Path to build/moria8-vic20.crt")
    parser.add_argument("--symbols", type=Path, required=True, help="Path to build/vic20/main.sym")
    parser.add_argument("--vice", default="xvic", help="Path/name of xvic binary")
    parser.add_argument("--c1541", default="c1541", help="Path/name of c1541 binary")
    parser.add_argument("--output", type=Path, required=True, help="Scratch/log directory under build/")
    parser.add_argument(
        "--scenario",
        action="append",
        default=[],
        help="Run only named scenario(s); repeatable or comma-separated",
    )
    args = parser.parse_args()

    selected: list[str] = []
    for item in args.scenario:
        selected.extend(part.strip() for part in item.split(",") if part.strip())
    if not selected:
        selected = list(SCENARIOS.keys())
    unknown = [name for name in selected if name not in SCENARIOS]
    if unknown:
        raise SystemExit(f"Unknown scenario(s): {', '.join(unknown)}. Valid: {', '.join(SCENARIOS)}")

    sym = load_symbols(args.symbols)
    run_dir = prepare_run(args.output)
    total_checks = 0
    for name in selected:
        total_checks += SCENARIOS[name](args, run_dir, sym)

    print(f"RESULT {len(selected)} scenarios {total_checks} checks 0 failures", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
