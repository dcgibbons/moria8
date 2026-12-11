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
import shutil
import subprocess
import sys
import tempfile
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


@lru_cache(maxsize=None)
def vice_supports_flag(exe: str, flag: str, extra_flags: tuple[str, ...] = ()) -> bool:
    """Return True if VICE executable ``exe`` documents ``flag`` in ``-help`` output."""
    resolved = shutil.which(exe)
    if resolved is None:
        return False
    pattern = re.compile(rf"(?m)^\s*{re.escape(flag)}(?:\s|$)")
    with tempfile.TemporaryDirectory() as td:
        env = dict(
            os.environ,
            HOME=td,
            XDG_CONFIG_HOME=td,
            XDG_STATE_HOME=td,
            XDG_CACHE_HOME=td,
            XDG_DATA_HOME=td,
        )
        attempts = (
            [resolved, "-console", *extra_flags, "-help"],
            [resolved, *extra_flags, "-help"],
        )
        for index, cmd in enumerate(attempts):
            try:
                res = subprocess.run(
                    cmd,
                    env=env,
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    timeout=15,
                )
            except (OSError, subprocess.SubprocessError):
                return False
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if pattern.search(out):
                return True
            if index == 0 and res.returncode == 0:
                return False
    return False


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

    real_which = shutil.which
    real_run = subprocess.run
    try:
        shutil.which = lambda exe: None if exe == "missing-xvic" else f"/usr/bin/{exe}"  # type: ignore[assignment]
        calls: list[list[str]] = []

        def fake_run(cmd: list[str], **kwargs: object) -> subprocess.CompletedProcess[str]:
            calls.append(cmd)
            exe = cmd[0]
            if exe.endswith("patched-xvic"):
                return subprocess.CompletedProcess(cmd, 0, "Options:\n  -penultimate280k   Enable 280K RAM\n", "")
            if exe.endswith("stock-xvic"):
                return subprocess.CompletedProcess(cmd, 0, "Options:\n  -ntsc   Use NTSC\n", "")
            if exe.endswith("err-xvic"):
                return subprocess.CompletedProcess(cmd, 1, "", "Unknown option '-penultimate280k'\n")
            if exe.endswith("fallback-xvic"):
                if "-console" in cmd:
                    return subprocess.CompletedProcess(cmd, 1, "", "Unknown option '-console'\n")
                return subprocess.CompletedProcess(cmd, 0, "Options:\n  -penultimate280k\n", "")
            return subprocess.CompletedProcess(cmd, 1, "", "")

        subprocess.run = fake_run  # type: ignore[assignment]
        vice_supports_flag.cache_clear()
        assert vice_supports_flag("patched-xvic", "-penultimate280k") is True
        assert vice_supports_flag("stock-xvic", "-penultimate280k") is False
        assert vice_supports_flag("missing-xvic", "-penultimate280k") is False
        assert vice_supports_flag("err-xvic", "-penultimate280k") is False
        assert vice_supports_flag("fallback-xvic", "-penultimate280k") is True
        assert any("-console" in c for c in calls)
        assert any("-console" not in c for c in calls if c[0].endswith("fallback-xvic"))
    finally:
        vice_supports_flag.cache_clear()
        shutil.which = real_which
        subprocess.run = real_run
    print("PASS vice_config.py --selftest")
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--selftest":
        sys.exit(run_selftest())
    elif len(sys.argv) >= 4 and sys.argv[1] == "--has-flag":
        sys.exit(0 if vice_supports_flag(sys.argv[2], sys.argv[3], tuple(sys.argv[4:])) else 1)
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
        sys.exit(
            "usage: vice_config.py --selftest | <vice executable> | "
            "--busdevice <vice executable> <unit> [on|off] | "
            "--has-flag <vice executable> <flag> [extra_flags...]"
        )
