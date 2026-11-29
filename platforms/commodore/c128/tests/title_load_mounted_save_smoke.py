#!/usr/bin/env python3
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from vice_connector import normalize_addr, parse_vs_symbols
sys.path.insert(0, str(Path(__file__).resolve().parents[4] / "tools"))
from vice_config import vice_config  # noqa: E402  (VICE -config file with a version tag)


def run_vice(args: argparse.Namespace, moncommands: Path, monlog: Path) -> int:
    command = [
        args.vice,
        "-config",
        vice_config(args.vice),
        "-default",
        "+saveres", "-VDC16KB",
        "+autostart-delay-random",
        "-console",
        "-nativemonitor",
        "-warp",
        "-80col",
        "-autostart",
        str(args.boot_d64),
        "-drive9type",
        "1541",
        "-attach9rw",
        "-9",
        str(args.save_d64.resolve()),
        "-moncommands",
        str(moncommands),
        "-monlogname",          # before -monlog, or VICE also creates ./monitor.log
        str(monlog),
        "-monlog",
        "-limitcycles",
        str(args.limitcycles),
        "+sound",
        "-sounddev",
        "dummy",
        "+remotemonitor",
        "+binarymonitor",
    ]
    return subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode


def log_reached(log_text: str, addr: str) -> bool:
    """Match genuine VICE `#N (Stop on exec ADDR)` hits, never `UNTIL:` echoes."""
    pattern = r"^#\d+ \(STOP ON\s+EXEC\s+" + re.escape(addr.upper()) + r"\)"
    return re.search(pattern, log_text, re.IGNORECASE | re.MULTILINE) is not None


def main() -> int:
    parser = argparse.ArgumentParser(description="C128 drive-9 mounted-save title-load smoke")
    parser.add_argument("--vice", required=True)
    parser.add_argument("--boot-d64", required=True, type=Path)
    parser.add_argument("--save-d64", required=True, type=Path)
    parser.add_argument("--main-vs", required=True, type=Path)
    parser.add_argument("--keybuf", default="L3 1")
    parser.add_argument("--keybuf-delay", type=int, default=8)
    parser.add_argument("--limitcycles", type=int, default=260000000)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=6510)
    parser.add_argument("--timeout", type=float, default=40.0)
    parser.add_argument("--connect-timeout", type=float, default=12.0)
    parser.add_argument("--connect-retry-delay", type=float, default=0.1)
    parser.add_argument("--socket-timeout", type=float, default=0.5)
    parser.add_argument("--startup-delay", type=float, default=2.0)
    parser.add_argument("--attach-only", action="store_true")
    parser.add_argument("--skip-initial-stop", action="store_true")
    args = parser.parse_args()

    symbols = parse_vs_symbols(args.main_vs)
    required = {
        "load_resume_game": ".load_resume_game",
        "main_loop": ".main_loop",
        "runtime_load_failed": ".runtime_load_failed",
        "title_fallback_render": ".title_fallback_render",
        "input_key_wait_strict": ".input_key_wait_strict",
        "input_key_wait_fast": ".input_key_wait_fast",
    }
    resolved: dict[str, str] = {}
    for key, symbol in required.items():
        addr = symbols.get(symbol)
        if not addr:
            print(f"FAIL: missing symbol {symbol} in {args.main_vs}")
            return 2
        resolved[key] = normalize_addr(addr)

    moncommands_path: Path | None = None
    monlog_path: Path | None = None
    try:
        exit_pc = f"{int(resolved['input_key_wait_strict'], 16) + 2:04X}"
        with tempfile.NamedTemporaryFile("w", delete=False, suffix=".mon") as mon_file:
            mon_file.write(f"break ${resolved['input_key_wait_strict']}\n")
            mon_file.write(f"break ${resolved['input_key_wait_fast']}\n")
            for ch in args.keybuf.encode("latin-1"):
                mon_file.write("g\n")
                mon_file.write(f"r a={ch:02x}\n")
                mon_file.write(f"r pc={exit_pc}\n")
            mon_file.write("del\n")
            mon_file.write(f"until ${resolved['main_loop']}\n")
            mon_file.write("quit\n")
            moncommands_path = Path(mon_file.name)

        with tempfile.NamedTemporaryFile("w", delete=False, suffix=".log") as log_file:
            monlog_path = Path(log_file.name)

        vice_rc = run_vice(args, moncommands_path, monlog_path)
        log_text = monlog_path.read_text(errors="replace")
        if re.search(r"JAM|Invalid opcode", log_text, re.IGNORECASE):
            print(f"FAIL: CPU JAM/invalid opcode during mounted-save title load (VICE rc={vice_rc})")
            print(log_text[-2000:])
            return 2
        if log_reached(log_text, resolved["main_loop"]):
            print("PASS: boot_title_load_mounted_save_smoke")
            return 0

        if log_reached(log_text, resolved["runtime_load_failed"]):
            print(f"FAIL: reached runtime_load_failed at ${resolved['runtime_load_failed']}")
            return 2
        if log_reached(log_text, resolved["title_fallback_render"]):
            print(f"FAIL: reached title_fallback_render at ${resolved['title_fallback_render']}")
            return 2

        if log_reached(log_text, resolved["load_resume_game"]):
            print("FAIL: mounted-save title load reached load_resume_game but not resumed main_loop")
            print(log_text[-2000:])
            return 2

        print(f"FAIL: mounted-save title load did not reach resumed main_loop (VICE rc={vice_rc})")
        print(log_text[-2000:])
        return 2
    finally:
        for path in (moncommands_path, monlog_path):
            if path is None:
                continue
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass


if __name__ == "__main__":
    sys.exit(main())
