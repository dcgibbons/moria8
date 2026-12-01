#!/usr/bin/env python3
"""vice_config.py — the VICE config file the test runners and harnesses pass.

VICE reads the file given with ``-config`` instead of the user's vicerc;
``-default +saveres`` then start from defaults and save nothing back. An
empty file (/dev/null) made VICE pop up "No version tag found in config
file" on the desktop for every instance, so the file names the installed
VICE's version, the only thing VICE requires of it.

The file lives under the repository's build directory, one per VICE version:
build/vice/vicerc-<version>. Parallel runs share it; it is written once,
atomically.

Usage as a module: ``vice_config(exe)`` returns the path.
Usage from a shell: ``python3 tools/vice_config.py <exe>`` prints the path.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import threading
from functools import lru_cache
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
CONFIG_DIR = REPO_ROOT / "build" / "vice"
_CONFIG_LOCK = threading.Lock()


@lru_cache(maxsize=None)
def vice_version(exe: str) -> str:
    """The installed VICE's version, as its config files must name it."""
    try:
        out = subprocess.run([exe, "--version"], capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        return ""
    match = re.search(r"VICE (\d+(?:\.\d+)+)", out)
    return match.group(1) if match else ""


@lru_cache(maxsize=None)
def vice_config(exe: str) -> str:
    version = vice_version(exe) or "unknown"
    path = CONFIG_DIR / f"vicerc-{version}"
    text = f"[Version]\nConfigVersion={version}\n" if version != "unknown" else "[Version]\n"
    with _CONFIG_LOCK:
        if not path.is_file() or path.read_text() != text:
            CONFIG_DIR.mkdir(parents=True, exist_ok=True)
            tmp = path.with_name(f"{path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
            tmp.write_text(text)
            os.replace(tmp, path)
    return str(path)


def vice_busdevice_flag(exe: str, unit: int, *, enable: bool = False) -> str:
    """Return the VICE bus/virtual device CLI flag for `unit` (e.g. 8..11).

    VICE 3.10 renamed `-virtualdev<N>`/`+virtualdev<N>` to `-busdevice<N>`/`+busdevice<N>`.
    """
    prefix = "-" if enable else "+"
    parts = [int(p) for p in vice_version(exe).split(".")[:2] if p.isdigit()]
    ver = tuple(parts)
    name = "busdevice" if (not ver or ver >= (3, 10)) else "virtualdev"
    return f"{prefix}{name}{unit}"


def run_selftest() -> int:
    real_vice_version = vice_version
    try:
        mock_versions = {
            "vice38": "3.8",
            "vice39": "3.9.1",
            "vice310": "3.10",
            "vice311": "3.11",
            "viceunk": "",
        }
        globals()["vice_version"] = lambda exe: mock_versions[exe]  # type: ignore[assignment]
        assert vice_busdevice_flag("vice38", 8) == "+virtualdev8"
        assert vice_busdevice_flag("vice38", 9, enable=True) == "-virtualdev9"
        assert vice_busdevice_flag("vice39", 10) == "+virtualdev10"
        assert vice_busdevice_flag("vice310", 8) == "+busdevice8"
        assert vice_busdevice_flag("vice310", 9, enable=True) == "-busdevice9"
        assert vice_busdevice_flag("vice311", 8) == "+busdevice8"
        assert vice_busdevice_flag("viceunk", 8) == "+busdevice8"
    finally:
        globals()["vice_version"] = real_vice_version
    print("PASS vice_config.py --selftest")
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--selftest":
        sys.exit(run_selftest())
    elif len(sys.argv) == 2:
        print(vice_config(sys.argv[1]))
    elif len(sys.argv) in (4, 5) and sys.argv[1] == "--busdevice":
        try:
            unit = int(sys.argv[3])
        except ValueError:
            sys.exit(f"invalid unit {sys.argv[3]!r}: expected integer (e.g. 8..11)")
        mode = sys.argv[4] if len(sys.argv) == 5 else "off"
        if mode not in ("on", "off"):
            sys.exit("usage: vice_config.py --busdevice <vice executable> <unit> [on|off]")
        print(vice_busdevice_flag(sys.argv[2], unit, enable=(mode == "on")))
    else:
        sys.exit("usage: vice_config.py --selftest | <vice executable> | --busdevice <vice executable> <unit> [on|off]")
