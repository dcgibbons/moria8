#!/usr/bin/env python3
"""Exercise production royal-retirement & wizard-winner hiscore suppression in VICE (C64, C128, Plus/4).

Boots unmodified shipping disk images into town with a populated save disk
mounted in drive 9 (containing MORIA8.ID and a 1-entry Hall of Fame fixture
"HERO" @ 1000 pts), sets GAME_FLAG_WIZARD | GAME_FLAG_WINNER ($06) and a
high-scoring character in main_loop, triggers SHIFT+Q ($D1 -> player_retired),
and verifies:
  1. Royal retirement bonus (+40 level) and royal_screen ("Veni, Vidi, Vici!",
     "All Hail the Mighty") execute cleanly.
  2. Real death/retirement score I/O (c64_death_score_io / tramp_game_over_run)
     loads the existing Hall of Fame, skips hiscore_insert and hiscore_save
     because GAME_FLAG_WIZARD is set even with GAME_FLAG_WINNER set, and
     reaches score_death_screen.
  3. On score_death_screen: hiscore_count remains 1, hiscore_table[0] remains
     "HERO" (wizard winner rejected), and the Hall of Fame file on drive 9 is
     byte-for-byte unchanged; across C64, C128 VDC, and Plus/4 screen RAM,
     "* Total Winner *", "Ripe Old Age", "WIZARD RUN - NO RANK", and
     "1. 1000 HERO" are verified.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from catalog_disk import consts  # noqa: E402
from vice_config import vice_busdevice_flag, vice_config  # noqa: E402
from vice_connector import VICEConnector, allocate_free_port  # noqa: E402


def to_screencode_mixed(text: str) -> bytes:
    out = bytearray()
    for ch in text:
        if "a" <= ch <= "z":
            out.append(ord(ch) - ord("a") + 1)
        else:
            out.append(ord(ch))
    return bytes(out)


def build_seed_hiscore_entry() -> bytes:
    # 16-byte space-padded name + 3-byte score (1000) + level (10) + max_dlvl (5) + race (0) + class (1)
    name = b"HERO".ljust(16, b" ")
    return name + bytes([0xE8, 0x03, 0x00, 10, 5, 0, 1])


def create_save_d64(c1541: str, work_dir: Path, port: str) -> tuple[Path, str, bytes]:
    save_d64 = work_dir / "save.d64"
    marker_path = work_dir / "moria8.id"
    marker_path.write_bytes(b"M8SAVE")

    entry = build_seed_hiscore_entry()
    hall_bytes = b"MH\x01\x01" + entry
    hall_name = "p4.hall.fame" if port == "plus4" else "hall.of.fame"
    hall_path = work_dir / hall_name
    hall_path.write_bytes(hall_bytes)

    res = subprocess.run(
        [
            c1541,
            "-format", "moria8 save,m8", "d64", str(save_d64),
            "-attach", str(save_d64),
            "-write", str(marker_path), "moria8.id,s",
            "-write", str(hall_path), f"{hall_name},s",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise RuntimeError(f"c1541 failed building save disk: {res.stdout}\n{res.stderr}")
    return save_d64, hall_name, hall_bytes


def read_d64_seq_file(c1541: str, disk_path: Path, cbm_name: str, out_dir: Path) -> bytes:
    out_file = out_dir / "readback.bin"
    out_file.unlink(missing_ok=True)
    res = subprocess.run(
        [c1541, "-attach", str(disk_path), "-read", f"{cbm_name},s", str(out_file)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0 or not out_file.is_file():
        raise RuntimeError(f"c1541 -read {cbm_name} failed: {res.stdout}\n{res.stderr}")
    return out_file.read_bytes()


def run_port(args: argparse.Namespace, output: Path) -> None:
    port = args.port
    output.mkdir(parents=True, exist_ok=True)
    sym = {
        name: int(value, 16)
        for name, value in re.findall(
            r"\.label (\w+)=\$([0-9a-fA-F]+)",
            args.symbols.read_text(),
        )
    }
    pl = consts(ROOT / "core/6502/player.s")
    PL_NAME = pl["PL_NAME"]
    PL_LEVEL = pl["PL_LEVEL"]
    PL_GOLD_0 = pl["PL_GOLD_0"]
    PL_XP_0 = pl["PL_XP_0"]
    PL_MAX_DLVL = pl["PL_MAX_DLVL"]

    boot_d64 = output / args.disk_image.name
    shutil.copy2(args.disk_image, boot_d64)
    save_d64, hall_name, expected_hall = create_save_d64(args.c1541, output, port)
    seed_entry = build_seed_hiscore_entry()

    endpoint = allocate_free_port()
    mon = VICEConnector(port=endpoint, timeout=0.2)
    deadline = time.monotonic() + 30
    command = [
        args.vice, "-console", "-config", vice_config(args.vice), "-default", "+saveres",
        "+autostart-delay-random", "-nativemonitor", "-warp",
        "+sound", "-sounddev", "dummy", "+confirmonexit",
    ]
    if port == "c128":
        command += ["-80col", "-VDC16KB"]
    elif port == "c64":
        command += ["-autostartprgmode", "1"]
    command += [
        "-drive8truedrive", "-drive8type", "1571" if port == "c128" else "1541",
        "-attach8rw", "-8", str(boot_d64),
        "-drive9truedrive", "-drive9type", "1541",
    ]
    if port == "plus4":
        command.append(vice_busdevice_flag(args.vice, 9, enable=True))
    command += [
        "-attach9rw", "-9", str(save_d64),
        "-remotemonitor", "-remotemonitoraddress", f"127.0.0.1:{endpoint}",
    ]

    with (output / "vice.log").open("wb", buffering=0) as log:
        proc = subprocess.Popen(
            command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
            env=dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy"),
        )
        timer = threading.Timer(max(0, deadline - time.monotonic()), proc.kill)
        timer.start()

        def cmd(text: str) -> str:
            with (output / "monitor.log").open("a") as trace:
                trace.write(text + "\n")
                resp = mon.send_command(text, deadline=deadline)
                trace.write(resp + "\n")
            assert not re.search(
                r"(?im)^\s*(ERROR|Unknown command|Unknown bank name|Syntax error)\b",
                resp,
            ), resp
            return resp

        def guard_for(addr: int) -> str:
            if port == "c64" and addr >= 0xE000:
                return " if (@cpu:$0001 & $02) == $00"
            if port == "c64" and 0xA000 <= addr < 0xC000:
                return " if (@cpu:$0001 & $03) != $03"
            if port == "c128" and addr >= 0xC000:
                return " if @cpu:$ff00 == $3e"
            return ""

        def until(label: str) -> None:
            addr = sym[label]
            if re.search(rf"(?im)^\s*\.;{addr:04x}\s", cmd("r")):
                return
            cmd("del")
            cmd(f"break ${addr:04x}{guard_for(addr)}")
            resp = cmd("g")
            assert re.search(rf"(?:C:|PC:|PC=)\$?{addr:04x}", resp, re.I), resp

        def read_ram(addr: int, count: int, switch_bank: bool = True) -> bytes:
            target = output / "memory.bin"
            target.unlink(missing_ok=True)
            if switch_bank:
                cmd("bank ram")
            cmd(f'bsave "{target}" 0 ${addr:04x} ${addr + count - 1:04x}')
            if switch_bank:
                cmd("bank cpu")
            data = target.read_bytes()
            assert len(data) == count
            return data

        def write_ram(addr: int, values: list[int], switch_bank: bool = True) -> None:
            if switch_bank:
                cmd("bank ram")
            cmd(f"> {addr:04x} " + " ".join(f"{b & 0xFF:02x}" for b in values))
            if switch_bank:
                cmd("bank cpu")

        def wait_key_entry() -> str:
            if port == "c128":
                labels = ("hal_input_get_key", "input_get_key_fast")
                regs = cmd("r")
                if not any(re.search(rf"(?im)^\s*\.;{sym[lbl]:04x}\s", regs) for lbl in labels):
                    cmd("del")
                    for lbl in labels:
                        cmd(f"break ${sym[lbl]:04x}")
                    cmd("g")
                    return cmd("r")
                return regs
            until("hal_input_get_key")
            return cmd("r")

        def return_key_byte(val: int, regs: str) -> None:
            row = next(ln for ln in regs.splitlines() if ln.strip().startswith(".;"))
            sp = int(row.split()[4], 16)
            if sp <= 0xFD:
                lo, hi = read_ram(0x100 + sp + 1, 2)
            else:
                cmd("bank ram")
                lo = read_ram(0x100 + ((sp + 1) & 0xFF), 1, switch_bank=False)[0]
                hi = read_ram(0x100 + ((sp + 2) & 0xFF), 1, switch_bank=False)[0]
                cmd("bank cpu")
            ret = (((hi << 8) | lo) + 1) & 0xFFFF
            cmd(f"r a={val & 0xFF:02x}")
            cmd(f"r sp={(sp + 2) & 0xFF:02x}")
            cmd(f"r pc={ret:04x}")

        def key(ch: str) -> None:
            return_key_byte(ord(ch), wait_key_entry())

        def read_screen_rows() -> list[bytes]:
            if port == "c128":
                target = output / "vdc_screen.bin"
                target.unlink(missing_ok=True)
                cmd("bank vdc")
                try:
                    cmd(f'bsave "{target}" 0 $0000 ${80 * 25 - 1:04x}')
                finally:
                    cmd("bank cpu")
                raw = target.read_bytes()
                assert len(raw) == 80 * 25
                return [raw[r * 80 : (r + 1) * 80] for r in range(25)]
            base = 0x0400 if port == "c64" else 0x0C00
            raw = read_ram(base, 40 * 25)
            return [raw[r * 40 : (r + 1) * 40] for r in range(25)]

        try:
            mon.connect()
            cmd("del")
            initial = sym["title_menu_loop"] if port == "c128" else sym["entry"]
            cmd(f"break ${initial:04x}")
            program = args.program if port == "c64" and args.program is not None else boot_d64
            cmd(f'autostart "{program}"')
            if port == "c64" and args.program is not None:
                until("entry")
                cmd("> ba 08")
            until("title_menu_loop")

            for ch in ("N", "A", "\r", "A", "G", "\r", "A", " "):
                key(ch)
            until("main_loop")

            # Seed dual-drive save config (drive 9 = pre-populated HALL.OF.FAME),
            # high-scoring wizard+winner character, and trigger SHIFT+Q ($D1).
            cmd("bank ram")
            write_ram(sym["program_device"], [8], switch_bank=False)
            write_ram(sym["save_device"], [9], switch_bank=False)
            write_ram(sym["disk_mode"], [2], switch_bank=False)
            write_ram(sym["disk_setup_done"], [1], switch_bank=False)
            write_ram(sym["player_data"] + PL_NAME, list(to_screencode_mixed("WIZWIN")) + [0], switch_bank=False)
            write_ram(sym["player_data"] + PL_LEVEL, [5], switch_bank=False)
            write_ram(sym["zp_player_lvl"], [5], switch_bank=False)
            write_ram(sym["player_data"] + PL_MAX_DLVL, [100], switch_bank=False)
            write_ram(sym["zp_player_dlvl"], [0], switch_bank=False)
            write_ram(sym["player_data"] + PL_XP_0, [0x20, 0xA1, 0x07], switch_bank=False)
            write_ram(sym["player_data"] + PL_GOLD_0, [0x90, 0xD0, 0x03], switch_bank=False)
            write_ram(sym["zp_game_flags"], [0x06], switch_bank=False)  # GAME_FLAG_WIZARD | GAME_FLAG_WINNER
            cmd("bank cpu")

            # Send SHIFT+Q ($D1 -> CMD_QUIT) in main_loop -> player_retired -> royal_screen
            regs = wait_key_entry()
            return_key_byte(0xD1, regs)

            # Wait for royal_screen to execute, then stop at its modal dismiss key wait.
            until("royal_screen")
            royal_regs = wait_key_entry()

            # Verify retirement bonus applied (+40 -> level 45)
            lvl = read_ram(sym["player_data"] + PL_LEVEL, 1)[0]
            assert lvl == 45, f"{port}: expected post-retirement level 45, got {lvl}"
            rows = read_screen_rows()
            assert to_screencode_mixed("Veni, Vidi, Vici!") in rows[12], f"{port}: missing royal Veni, Vidi, Vici!"
            assert to_screencode_mixed("All Hail the Mighty") in rows[16], f"{port}: missing All Hail the Mighty"
            assert to_screencode_mixed("WIZWIN") in rows[17], f"{port}: missing player name on royal_screen"

            # Dismiss royal_screen -> runs real game_over_save_and_show (hiscore_load ->
            # GAME_FLAG_WIZARD suppression -> score_death_screen)
            return_key_byte(0x20, royal_regs)
            until("score_death_screen")
            wait_key_entry()

            # Verify high-score insertion was suppressed in RAM (count=1, entry 0 still "HERO")
            cmd("bank ram")
            hi_count = read_ram(sym["hiscore_count"], 1, switch_bank=False)[0]
            hi_entry0 = read_ram(sym["hiscore_table"], len(seed_entry), switch_bank=False)
            gflags = read_ram(sym["zp_game_flags"], 1, switch_bank=False)[0]
            cmd("bank cpu")
            assert gflags == 0x06, f"{port}: zp_game_flags changed to ${gflags:02x}"
            assert hi_count == 1, f"{port}: wizard+winner inserted into hiscore_table! count={hi_count}"
            assert hi_entry0 == seed_entry, f"{port}: hiscore_table[0] mutated: {hi_entry0.hex()} != {seed_entry.hex()}"

            rows = read_screen_rows()
            assert to_screencode_mixed("* Total Winner *") in rows[1], f"{port}: missing '* Total Winner *' on row 1"
            assert to_screencode_mixed("* You have died *") not in rows[1], f"{port}: unexpected '* You have died *' on row 1"
            assert to_screencode_mixed("Ripe Old Age") in rows[7], f"{port}: missing 'Ripe Old Age' on row 7"
            assert to_screencode_mixed("Killed by") not in rows[7], f"{port}: unexpected 'Killed by' on row 7"
            assert to_screencode_mixed("WIZARD RUN - NO RANK") in rows[13], f"{port}: missing 'WIZARD RUN - NO RANK' on row 13"
            assert to_screencode_mixed(" 1. 1000 HERO") in rows[15], f"{port}: missing existing HERO row 15"
            assert to_screencode_mixed("WIZWIN") not in rows[15] and to_screencode_mixed("WIZWIN") not in rows[16], (
                f"{port}: wizard+winner name leaked into high score display"
            )
        finally:
            timer.cancel()
            mon.close()
            if proc.poll() is None:
                proc.terminate()
            try:
                proc.wait(timeout=1)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=1)
            (output / "exit.txt").write_text(f"{proc.returncode}\n")

    # Verify save disk HALL.OF.FAME / P4.HALL.FAME remained untouched on disk
    actual_hall = read_d64_seq_file(args.c1541, save_d64, hall_name, output)
    assert actual_hall == expected_hall, (
        f"{port}: {hall_name} on save disk changed ({len(actual_hall)}B != {len(expected_hall)}B)"
    )
    print(f"PASS {port}: production royal-retirement + wizard-winner hiscore suppression", flush=True)


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", choices=("c64", "c128", "plus4"))
    parser.add_argument("--symbols", type=Path, required=True)
    parser.add_argument("--disk-image", type=Path, required=True)
    parser.add_argument("--program", type=Path, help="C64 product PRG to inject")
    parser.add_argument("--vice", required=True)
    parser.add_argument("--c1541", default="c1541")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)
    if args.port == "c64" and args.program is None:
        parser.error("--program is required for c64")
    for name in ("symbols", "disk_image", "program"):
        path = getattr(args, name)
        if path is not None:
            path = path.resolve()
            if not path.is_file():
                parser.error(f"{name}: file not found: {path}")
            setattr(args, name, path)
    for exe_name in ("vice", "c1541"):
        val = getattr(args, exe_name)
        tool = shutil.which(val)
        if tool is None:
            parser.error(f"{exe_name}: executable not found: {val}")
        setattr(args, exe_name, str(Path(tool).resolve()))
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    output = Path(tempfile.mkdtemp(prefix="run-", dir=args.output))
    run_port(args, output)


if __name__ == "__main__":
    main()
