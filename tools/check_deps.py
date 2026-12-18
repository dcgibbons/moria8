#!/usr/bin/env python3
"""Check host build and test dependencies for Moria8.

Modes:
  --mode build  Verify tools required for `make build` and `make disk`.
  --mode test   Verify build tools plus all port emulators (x64sc/x128/xplus4/mame/x16emu).
  --mode all    Verify build tools + core Commodore emulators, and report optional
                emulators (mame/x16emu), auto-downloaded toolchains, and ROM env vars.
"""

from __future__ import annotations

import argparse
import importlib.util
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

PKG_HINTS: dict[str, dict[str, str]] = {
    "make": {
        "arch": "pacman -S make",
        "debian": "sudo apt install make",
        "macos": "brew install make  # Homebrew gmake 4.3+ (Xcode make 3.81 lacks &: grouped targets)",
    },
    "python3": {
        "arch": "pacman -S python",
        "debian": "sudo apt install python3",
        "macos": "brew install python@3.12",
    },
    "pillow": {
        "arch": "pacman -S python-pillow",
        "debian": "sudo apt install python3-pil",
        "macos": "python3 -m pip install pillow  # optional on macOS (sips fallback built-in)",
    },
    "java": {
        "arch": "pacman -S jdk21-openjdk",
        "debian": "sudo apt install default-jre-headless",
        "macos": "brew install openjdk@21",
    },
    "vice": {
        "arch": "pacman -S vice",
        "debian": "sudo apt install vice",
        "macos": "brew install vice",
    },
    "vice_roms": {
        "arch": "pacman -S vice  # ensure /usr/share/vice or ~/.local/share/vice has ROMs",
        "debian": "Copy VICE C64/C128/PLUS4/VIC20/DRIVES ROMs to ~/.local/share/vice (or /usr/share/vice); see docs/BUILDING.md",
        "macos": "brew reinstall vice  # ensure VICE ROMs exist under ~/.local/share/vice or Homebrew share/vice",
    },
    "git": {
        "arch": "pacman -S git",
        "debian": "sudo apt install git",
        "macos": "xcode-select --install",
    },
    "iproute2": {
        "arch": "pacman -S iproute2 util-linux",
        "debian": "sudo apt install iproute2 util-linux",
        "macos": "",
    },
    "cc": {
        "arch": "pacman -S gcc",
        "debian": "sudo apt install gcc",
        "macos": "xcode-select --install",
    },
    "cxx": {
        "arch": "pacman -S gcc",
        "debian": "sudo apt install g++",
        "macos": "xcode-select --install",
    },
    "curl": {
        "arch": "pacman -S curl",
        "debian": "sudo apt install curl",
        "macos": "xcode-select --install",
    },
    "unzip": {
        "arch": "pacman -S unzip",
        "debian": "sudo apt install unzip",
        "macos": "xcode-select --install",
    },
    "zip": {
        "arch": "pacman -S zip",
        "debian": "sudo apt install zip",
        "macos": "xcode-select --install",
    },
    "sha256": {
        "arch": "pacman -S coreutils",
        "debian": "sudo apt install coreutils",
        "macos": "xcode-select --install  # provides shasum",
    },
    "mame": {
        "arch": "pacman -S mame",
        "debian": "sudo apt install mame",
        "macos": "brew install mame",
    },
    "x16emu": {
        "arch": "AUR: x16emu-git (or set X16EMU=/path/to/x16emu)",
        "debian": "Build/download commanderx16 x16emu (or set X16EMU=/path/to/x16emu)",
        "macos": "Build/download X16Community x16emu (or set X16EMU=/path/to/x16emu)",
    },
}


@dataclass(frozen=True)
class CheckResult:
    name: str
    status: str  # "OK", "WARN", "MISSING"
    detail: str
    hint: str = ""


def detect_os_family(
    override: str = "auto",
    system_name: str | None = None,
    os_release_text: str | None = None,
) -> str:
    if override != "auto":
        return override
    sys_name = (system_name or platform.system()).lower()
    if sys_name == "darwin":
        return "macos"
    if sys_name != "linux":
        return "linux"
    if os_release_text is None:
        os_release = Path("/etc/os-release")
        os_release_text = os_release.read_text(encoding="utf-8", errors="ignore") if os_release.is_file() else ""
    fields: dict[str, str] = {}
    for line in os_release_text.splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.split("=", 1)
            fields[k.strip().lower()] = v.strip().strip('"').strip("'").lower()
    tokens = set((fields.get("id", "") + " " + fields.get("id_like", "")).split())
    if tokens & {"arch", "cachyos", "endeavouros", "manjaro", "garuda"}:
        return "arch"
    if tokens & {"debian", "ubuntu", "linuxmint", "pop"}:
        return "debian"
    return "linux"


def hint_for(key: str, os_family: str) -> str:
    table = PKG_HINTS.get(key, {})
    if os_family in table:
        return table[os_family]
    return f"Arch: {table.get('arch', '')} | Debian/Ubuntu: {table.get('debian', '')}"


def parse_java_major(version_output: str) -> int | None:
    match = re.search(r'version\s+"(\d+)(?:\.(\d+))?', version_output)
    if not match:
        return None
    major = int(match.group(1))
    if major == 1 and match.group(2) is not None:
        return int(match.group(2))
    return major


def parse_vice_version(version_output: str) -> tuple[int, int] | None:
    match = re.search(r"VICE\s+(\d+)\.(\d+)", version_output, re.IGNORECASE)
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)))


def parse_mame_version(version_output: str) -> tuple[int, int] | None:
    match = re.search(r"(?m)^(?:MAME\s+v?)?(\d+)\.(\d+)\b", version_output, re.IGNORECASE)
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)))


def parse_gnu_make_version(version_output: str) -> tuple[int, int] | None:
    match = re.search(r"GNU Make\s+(\d+)\.(\d+)", version_output, re.IGNORECASE)
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)))


def evaluate_make_probe(returncode: int, version_output: str) -> tuple[bool, str]:
    if returncode != 0:
        detail = version_output.splitlines()[0] if version_output else f"exited with code {returncode}"
        return False, detail
    first_line = version_output.splitlines()[0] if version_output else ""
    ver = parse_gnu_make_version(version_output)
    if ver is None:
        return False, f"{first_line} (GNU Make 4.3+ required)" if first_line else "GNU Make 4.3+ required"
    if ver < (4, 3):
        return False, f"GNU Make {ver[0]}.{ver[1]} (< 4.3 required for &: grouped targets)"
    return True, first_line


def has_module(name: str) -> bool:
    try:
        return importlib.util.find_spec(name) is not None
    except ModuleNotFoundError:
        return False


def _run_version(cmd: list[str], extra_env: dict[str, str] | None = None) -> tuple[int, str]:
    try:
        env = None
        if extra_env:
            env = dict(os.environ)
            env.update(extra_env)
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=5, env=env)
        return proc.returncode, (proc.stdout + "\n" + proc.stderr).strip()
    except (OSError, subprocess.TimeoutExpired):
        return -1, ""


def evaluate_java_probe(returncode: int, version_output: str) -> tuple[bool, str]:
    """Require exit 0 and an explicit >= 11 major so macOS /usr/bin/java stubs fail."""
    if returncode != 0:
        detail = version_output.splitlines()[0] if version_output else f"exited with code {returncode}"
        return False, detail
    major = parse_java_major(version_output)
    if major is None:
        return False, version_output.splitlines()[0] if version_output else "unable to parse Java version"
    if major < 11:
        return False, f"Java {major} (< 11)"
    return True, version_output.splitlines()[0]


def _resolve_tool(env_var: str | None, default_cmd: str) -> str | None:
    if env_var:
        val = os.environ.get(env_var, "").strip()
        if val:
            tokens = shlex.split(val)
            if not tokens:
                return None
            head = tokens[0]
            if Path(head).is_file():
                return head if os.access(head, os.X_OK) else None
            return shutil.which(head)
    return shutil.which(default_cmd)


def _resolve_first_tool(candidates: tuple[tuple[str | None, str], ...]) -> str | None:
    for env_var, default_cmd in candidates:
        if env_var and os.environ.get(env_var, "").strip():
            return _resolve_tool(env_var, default_cmd)
    for env_var, default_cmd in candidates:
        resolved = _resolve_tool(env_var, default_cmd)
        if resolved:
            return resolved
    return None


def _check_compiler(
    env_var: str,
    default_cmd: str,
    alt_cmd: str,
    label: str,
    hint_key: str,
    os_family: str,
) -> CheckResult:
    resolved = _resolve_tool(env_var, default_cmd)
    if resolved:
        return CheckResult(label, "OK", resolved)
    if os.environ.get(env_var, "").strip():
        return CheckResult(label, "MISSING", f"${env_var} not executable/found", hint_for(hint_key, os_family))
    alt = shutil.which(alt_cmd)
    if alt:
        return CheckResult(
            label,
            "MISSING",
            f"{default_cmd} not found (found {alt}; set {env_var}={alt_cmd} to use it)",
            f"{hint_for(hint_key, os_family)}  # or export {env_var}={alt_cmd}",
        )
    return CheckResult(label, "MISSING", f"{default_cmd}/{alt_cmd} not found", hint_for(hint_key, os_family))


_GAMES_MAME_PATH = Path("/usr/games/mame")


def _resolve_mame(is_macos: bool) -> str | None:
    resolved = _resolve_tool("MAME", "mame")
    if resolved:
        return resolved
    if not is_macos and not os.environ.get("MAME", "").strip():
        if _GAMES_MAME_PATH.is_file() and os.access(_GAMES_MAME_PATH, os.X_OK):
            return str(_GAMES_MAME_PATH)
    return None


def _vice_data_candidates(vice_paths: list[str]) -> list[Path]:
    xdg_data = os.environ.get("XDG_DATA_HOME", "").strip()
    local_share = Path(xdg_data) if xdg_data else (Path.home() / ".local" / "share")
    raw: list[Path] = [local_share / "vice"]
    for vp in vice_paths:
        p = Path(vp)
        raw.append(p.parent.parent / "share" / "vice")
        try:
            raw.append(p.resolve().parent.parent / "share" / "vice")
        except OSError:
            pass
    raw.extend((Path("/usr/share/vice"), Path("/usr/local/share/vice"), Path("/opt/homebrew/share/vice")))
    seen: set[Path] = set()
    existing: list[Path] = []
    for cand in raw:
        if cand not in seen and cand.is_dir():
            seen.add(cand)
            existing.append(cand)
    return existing


def _check_vice_roms(vice_paths: list[str], os_family: str) -> CheckResult:
    dirs = _vice_data_candidates(vice_paths)
    if not dirs:
        return CheckResult(
            "VICE ROMs",
            "MISSING",
            "no VICE ROM directory found (see docs/BUILDING.md)",
            hint_for("vice_roms", os_family),
        )
    required = (("C64", "kernal*"), ("C128", "kernal*"), ("PLUS4", "kernal*"), ("VIC20", "kernal*"), ("DRIVES", "dos1541*"))
    missing: list[str] = []
    matched_dirs: list[str] = []
    for subdir, pattern in required:
        hit_dir: Path | None = None
        for d in dirs:
            sub = d / subdir
            if sub.is_dir() and any(sub.glob(pattern)):
                hit_dir = d
                break
        if hit_dir is None:
            missing.append(f"{subdir}/{pattern}")
        elif str(hit_dir) not in matched_dirs:
            matched_dirs.append(str(hit_dir))
    if missing:
        return CheckResult(
            "VICE ROMs",
            "MISSING",
            f"missing {', '.join(missing)} (see docs/BUILDING.md)",
            hint_for("vice_roms", os_family),
        )
    return CheckResult("VICE ROMs", "OK", ", ".join(matched_dirs))


def _check_gnu_make(os_family: str) -> CheckResult:
    if os.environ.get("MAKE", "").strip():
        make_path = _resolve_tool("MAKE", "make")
        if not make_path:
            return CheckResult("make", "MISSING", "$MAKE not executable/found", hint_for("make", os_family))
        rc, out = _run_version([make_path, "--version"])
        ok, detail = evaluate_make_probe(rc, out)
        if ok:
            return CheckResult("make", "OK", detail)
        gmake_path = shutil.which("gmake")
        if gmake_path:
            grc, gout = _run_version([gmake_path, "--version"])
            gok, gdetail = evaluate_make_probe(grc, gout)
            if gok:
                return CheckResult(
                    "make",
                    "MISSING",
                    f"{detail} (found {gdetail} at {gmake_path}; run `gmake` instead of `make`)",
                    "Use `gmake` (for example: gmake check-deps / gmake -j8 build)",
                )
        return CheckResult("make", "MISSING", detail, hint_for("make", os_family))

    make_path = shutil.which("make")
    make_detail = "not found"
    if make_path:
        rc, out = _run_version([make_path, "--version"])
        ok, make_detail = evaluate_make_probe(rc, out)
        if ok:
            return CheckResult("make", "OK", make_detail)

    gmake_path = shutil.which("gmake")
    if gmake_path:
        rc, out = _run_version([gmake_path, "--version"])
        ok, gmake_detail = evaluate_make_probe(rc, out)
        if ok:
            note = f"{gmake_detail} (use `gmake`)" if make_path else gmake_detail
            return CheckResult("make", "OK", note)

    return CheckResult("make", "MISSING", make_detail, hint_for("make", os_family))


def check_dependencies(mode: str, os_family: str) -> list[CheckResult]:
    results: list[CheckResult] = []
    is_macos = os_family == "macos"

    # Python >= 3.10
    py_ver = sys.version_info[:3]
    if py_ver >= (3, 10):
        results.append(CheckResult("python3", "OK", f"{py_ver[0]}.{py_ver[1]}.{py_ver[2]}"))
    else:
        results.append(CheckResult("python3", "MISSING", f"{py_ver[0]}.{py_ver[1]}.{py_ver[2]} (< 3.10)", hint_for("python3", os_family)))

    # GNU make >= 4.3 (for &: grouped targets; falls back to Homebrew `gmake` on macOS)
    results.append(_check_gnu_make(os_family))

    # Java >= 11 (for KickAssembler)
    java_path = _resolve_tool("JAVA", "java")
    if java_path:
        java_rc, java_out = _run_version([java_path, "-version"])
        java_ok, java_detail = evaluate_java_probe(java_rc, java_out)
        if java_ok:
            results.append(CheckResult("java", "OK", java_detail))
        else:
            results.append(CheckResult("java", "MISSING", java_detail, hint_for("java", os_family)))
    else:
        results.append(CheckResult("java", "MISSING", "not found", hint_for("java", os_family)))

    # Pillow (required on Linux; optional on macOS due to sips fallback)
    has_pil = has_module("PIL.Image")
    sips_path = shutil.which("sips") if is_macos else None
    if has_pil:
        results.append(CheckResult("Pillow (PIL)", "OK", "installed"))
    elif is_macos and sips_path:
        results.append(CheckResult("Pillow (PIL)", "WARN", f"not installed (using macOS {sips_path} fallback)", hint_for("pillow", os_family)))
    elif is_macos:
        results.append(CheckResult("Pillow (PIL)", "MISSING", "not installed (and `sips` not found on PATH)", hint_for("pillow", os_family)))
    else:
        results.append(CheckResult("Pillow (PIL)", "MISSING", "required on Linux for boot art conversion", hint_for("pillow", os_family)))

    # C and C++ compilers (for tools/cpm_runner, RunCPM, sjasmplus, ctools)
    results.append(_check_compiler("CC", "gcc", "clang", "C compiler", "cc", os_family))
    results.append(_check_compiler("CXX", "g++", "clang++", "C++ compiler", "cxx", os_family))

    # Archive / fetch tools
    for tool_name in ("curl", "unzip", "zip"):
        path = shutil.which(tool_name)
        results.append(
            CheckResult(tool_name, "OK", path)
            if path
            else CheckResult(tool_name, "MISSING", "not found", hint_for(tool_name, os_family))
        )

    sha_tool = _resolve_first_tool((("SHA256", "sha256sum"), ("SHASUM", "shasum")))
    results.append(
        CheckResult("sha256sum/shasum", "OK", sha_tool)
        if sha_tool
        else CheckResult("sha256sum/shasum", "MISSING", "not found", hint_for("sha256", os_family))
    )

    # VICE packaging tools
    c1541_path = _resolve_tool("C1541", "c1541")
    results.append(
        CheckResult("c1541", "OK", c1541_path)
        if c1541_path
        else CheckResult("c1541", "MISSING", "VICE disk tool not found", hint_for("vice", os_family))
    )
    cartconv_path = shutil.which("cartconv")
    results.append(
        CheckResult("cartconv", "OK", cartconv_path)
        if cartconv_path
        else CheckResult(
            "cartconv",
            "MISSING",
            "VICE cartridge tool not found (needed for buildvic20 UltiMem .crt and test*-cartridge)",
            hint_for("vice", os_family),
        )
    )

    if mode in ("test", "all"):
        git_path = shutil.which("git")
        results.append(
            CheckResult("git", "OK", git_path)
            if git_path
            else CheckResult("git", "MISSING", "not found (needed by playtest-check in `make test`)", hint_for("git", os_family))
        )
        if not is_macos:
            ip_path = shutil.which("ip")
            unshare_path = shutil.which("unshare")
            if ip_path and unshare_path:
                results.append(CheckResult("isolated.sh (netns)", "OK", f"{unshare_path}, {ip_path}"))
            else:
                missing_ns = [name for name, found in (("unshare", unshare_path), ("ip", ip_path)) if not found]
                results.append(
                    CheckResult(
                        "isolated.sh (netns)",
                        "WARN",
                        f"missing {', '.join(missing_ns)} (needed by tools/isolated.sh for parallel `make -j8 -O test`)",
                        hint_for("iproute2", os_family),
                    )
                )

        vice_env = {"x64sc": "VICE64", "x128": "VICE128", "xplus4": "VICEPLUS4", "xvic": "VICEVIC20"}
        found_vice_paths: list[str] = []
        for vice_emu in ("x64sc", "x128", "xplus4", "xvic"):
            path = _resolve_tool(vice_env[vice_emu], vice_emu)
            if path:
                found_vice_paths.append(path)
                ver_rc, ver_text = _run_version([path, "--version"])
                ver = parse_vice_version(ver_text)
                if ver_rc != 0:
                    results.append(CheckResult(vice_emu, "WARN", f"{path} (--version exited {ver_rc})", hint_for("vice", os_family)))
                elif not ver:
                    results.append(CheckResult(vice_emu, "WARN", f"{path} (unable to parse version)", hint_for("vice", os_family)))
                elif ver < (3, 8):
                    results.append(CheckResult(vice_emu, "MISSING", f"VICE {ver[0]}.{ver[1]} (< 3.8 required)", hint_for("vice", os_family)))
                elif ver < (3, 10):
                    results.append(CheckResult(vice_emu, "WARN", f"VICE {ver[0]}.{ver[1]} (3.10+ recommended)", hint_for("vice", os_family)))
                else:
                    results.append(CheckResult(vice_emu, "OK", f"VICE {ver[0]}.{ver[1]}"))
            else:
                results.append(CheckResult(vice_emu, "MISSING", "VICE emulator not found", hint_for("vice", os_family)))
        if found_vice_paths:
            results.append(_check_vice_roms(found_vice_paths, os_family))

        mame_path = _resolve_mame(is_macos)
        if mame_path:
            # Isolate HOME so MAME wrapper scripts neither create ~/.mame nor fail in read-only sandboxes.
            with tempfile.TemporaryDirectory() as tmp_home:
                mame_rc, mame_ver_text = _run_version([mame_path, "-version"], extra_env={"HOME": tmp_home})
            mame_ver = parse_mame_version(mame_ver_text)
            suffix = f" ({mame_path})" if mame_path == str(_GAMES_MAME_PATH) else ""
            if mame_rc != 0:
                results.append(CheckResult("mame", "WARN", f"{mame_path} (-version exited {mame_rc})", hint_for("mame", os_family)))
            elif not mame_ver:
                results.append(CheckResult("mame", "WARN", f"{mame_path} (unable to parse version)", hint_for("mame", os_family)))
            elif mame_ver < (0, 260):
                results.append(CheckResult("mame", "WARN", f"MAME {mame_ver[0]}.{mame_ver[1]}{suffix} (0.260+ recommended)", hint_for("mame", os_family)))
            else:
                results.append(CheckResult("mame", "OK", f"MAME {mame_ver[0]}.{mame_ver[1]}{suffix}"))
        else:
            status = "MISSING" if mode == "test" else "WARN"
            results.append(CheckResult("mame", status, "not found (needed for Apple IIe / Atari 8-bit / BBC Master runtime tests)", hint_for("mame", os_family)))

        x16_path = _resolve_tool("X16EMU", "x16emu")
        if x16_path:
            results.append(CheckResult("x16emu", "OK", x16_path))
        else:
            status = "MISSING" if mode == "test" else "WARN"
            results.append(CheckResult("x16emu", status, "not found (needed for Commander X16 runtime tests)", hint_for("x16emu", os_family)))

    # Informational auto-downloaded toolchains & optional ROM env vars
    auto_tools = (
        ("KickAss.jar", "KICKASS", str(ROOT / "tools" / "kickass" / "KickAss.jar"), "make ensure-kickass"),
        ("AppleCommander (ac)", "AC_BIN", str(ROOT / "tools" / "applecommander" / "ac"), "make tools-ready-apple2"),
        ("ProDOS image", "PRODOS", str(ROOT / "tools" / "prodos" / "PRODOS"), "make tools-ready-apple2"),
        ("sjasmplus", "SJASMPLUS", str(ROOT / "tools" / "sjasmplus" / "sjasmplus"), "make tools-ready-cpm"),
        ("RunCPM", "RUNCPM", str(ROOT / "tools" / "runcpm" / "RunCPM"), "make tools-ready-cpm"),
        ("ctools", "CTOOLS", str(ROOT / "tools" / "ctools" / "ctools"), "make tools-ready-cpm"),
        ("z80pack (cpmsim)", "Z80PACK_CPMSIM", str(ROOT / "tools" / "z80pack" / "cpmsim"), "make tools-ready-cpm8080"),
    )
    for label, env_var, default_path, target in auto_tools:
        override = os.environ.get(env_var, "").strip()
        if override:
            if Path(override).exists() or shutil.which(override):
                results.append(CheckResult(label, "OK", f"override ({override})"))
            else:
                results.append(CheckResult(label, "MISSING", f"${env_var} not found ({override})"))
        elif Path(default_path).exists():
            results.append(CheckResult(label, "OK", f"cached ({default_path})"))
        else:
            results.append(CheckResult(label, "INFO", f"not yet downloaded (auto-fetched by `{target}`)"))

    if mode in ("test", "all"):
        for var, desc in (
            ("A2ROMS", "Apple IIe MAME ROM directory"),
            ("ATARI8ROMS", "Atari 800XL / 130XE MAME ROM directory"),
            ("BBCMROMS", "Acorn BBC Master 128 MAME ROM directory"),
            ("X16ROM", "Commander X16 ROM path (optional override)"),
        ):
            val = os.environ.get(var, "").strip()
            if val:
                if Path(val).exists():
                    results.append(CheckResult(f"${var}", "OK", val))
                else:
                    results.append(CheckResult(f"${var}", "WARN", f"{val} (path not found)"))
            elif var == "X16ROM":
                results.append(CheckResult(f"${var}", "INFO", f"unset ({desc})"))
            else:
                results.append(CheckResult(f"${var}", "INFO", f"unset ({desc}; matching MAME runtime tests skip)"))

    return results


def format_report(results: list[CheckResult], os_family: str, mode: str) -> str:
    lines = [f"Moria8 dependency check (mode={mode}, host={os_family}):"]
    for item in results:
        lines.append(f"  [{item.status:7s}] {item.name:<22s} {item.detail}")
        if item.hint and item.status in ("MISSING", "WARN"):
            lines.append(f"            install: {item.hint}")
    return "\n".join(lines)


def run_selftest() -> int:
    assert detect_os_family(system_name="Darwin") == "macos"
    assert detect_os_family(system_name="Linux", os_release_text='ID=cachyos\nID_LIKE="arch"\n') == "arch"
    assert detect_os_family(system_name="Linux", os_release_text='ID=ubuntu\nID_LIKE=debian\n') == "debian"
    assert detect_os_family(system_name="Linux", os_release_text="ID=unknown\n") == "linux"
    assert parse_java_major('openjdk version "27" 2026-09-15') == 27
    assert parse_java_major('openjdk version "11.0.24" 2024-07-16') == 11
    assert parse_java_major('java version "1.8.0_402"') == 8
    assert not evaluate_java_probe(1, "Unable to locate a Java Runtime.")[0]
    assert not evaluate_java_probe(0, "unknown output")[0]
    assert evaluate_java_probe(0, 'openjdk version "11.0.24"')[0]
    assert not has_module("nonexistent_moria8_pkg.Image")
    env_keys = (
        "MAKE", "JAVA", "CC", "CXX", "SHA256", "SHASUM", "C1541",
        "VICE64", "VICE128", "VICEPLUS4", "VICEVIC20", "MAME", "X16EMU",
        "KICKASS", "AC_BIN", "PRODOS", "SJASMPLUS", "RUNCPM", "CTOOLS",
        "Z80PACK_CPMSIM", "A2ROMS", "ATARI8ROMS", "BBCMROMS", "X16ROM",
    )
    saved_env = {var: os.environ.get(var) for var in env_keys}
    real_find_spec = importlib.util.find_spec
    real_which = shutil.which
    real_run_version = _run_version
    real_vice_data_candidates = _vice_data_candidates
    real_games_mame_path = _GAMES_MAME_PATH

    def fake_which(cmd: str, *a: object, **kw: object) -> str | None:
        return None if os.sep in cmd or "/" in cmd else f"/fake/bin/{cmd}"

    def fake_run_version(cmd: list[str], extra_env: dict[str, str] | None = None) -> tuple[int, str]:
        name = Path(cmd[0]).name
        if name == "make":
            return (0, "GNU Make 4.4.1\nBuilt for x86_64-pc-linux-gnu")
        if name == "gmake":
            return (0, "GNU Make 4.4.1")
        if name == "java":
            return (0, 'openjdk version "21.0.4"')
        if name in ("x64sc", "x128", "xplus4", "xvic"):
            return (0, f"{name} (VICE 3.10)")
        if name == "mame":
            return (0, "0.289 (mame0289)")
        return (0, "")

    try:
        for var in env_keys:
            os.environ.pop(var, None)

        os.environ["SHA256"] = f"{sys.executable} -B"
        assert _resolve_first_tool((("SHA256", "sha256sum"), ("SHASUM", "shasum"))) == sys.executable
        os.environ["SHA256"] = "/nonexistent/moria8_sha256"
        assert _resolve_first_tool((("SHA256", "sha256sum"), ("SHASUM", "shasum"))) is None
        os.environ["CC"] = "/nonexistent/moria8_cc"
        assert _check_compiler("CC", "gcc", "clang", "C compiler", "cc", "arch").status == "MISSING"
        os.environ["CXX"] = "/nonexistent/moria8_cxx"
        assert _check_compiler("CXX", "g++", "clang++", "C++ compiler", "cxx", "arch").status == "MISSING"
        os.environ["CXX"] = str(ROOT / "README.md")
        assert _resolve_tool("CXX", "g++") is None
        os.environ["JAVA"] = sys.executable
        assert _resolve_tool("JAVA", "java") == sys.executable
        os.environ["VICE128"] = sys.executable
        assert _resolve_tool("VICE128", "x128") == sys.executable
        for var in ("SHA256", "CC", "CXX", "JAVA", "VICE128"):
            os.environ.pop(var, None)

        assert parse_vice_version("x64sc (VICE 3.10)") == (3, 10)
        assert parse_vice_version("VICE 3.9") == (3, 9)
        assert parse_mame_version("0.289 (mame0289)") == (0, 289)
        assert parse_mame_version("Running MAME...\n0.259 (mame0259)") == (0, 259)
        assert not evaluate_make_probe(0, "BSD Make 20240101")[0]
        assert not evaluate_make_probe(0, "GNU Make 3.81")[0]
        assert not evaluate_make_probe(0, "GNU Make 4.2.1")[0]
        assert evaluate_make_probe(0, "GNU Make 4.3")[0]
        assert evaluate_make_probe(0, "GNU Make 4.4.1\nBuilt for x86_64-pc-linux-gnu")[0]

        globals()["_run_version"] = fake_run_version
        shutil.which = fake_which  # type: ignore[assignment]

        with tempfile.TemporaryDirectory() as vice_rom_tmp:
            vice_rom_dir = Path(vice_rom_tmp) / "vice_with_roms"
            for sub, fname in (
                ("C64", "kernal-901227-03.bin"),
                ("C128", "kernal-318020-05.bin"),
                ("PLUS4", "kernal-318004-05.bin"),
                ("VIC20", "kernal-901486-07.bin"),
                ("DRIVES", "dos1541-325302-01.bin"),
            ):
                (vice_rom_dir / sub).mkdir(parents=True, exist_ok=True)
                (vice_rom_dir / sub / fname).write_bytes(b"\x00")
            vice_empty_dir = Path(vice_rom_tmp) / "vice_empty"
            (vice_empty_dir / "C64").mkdir(parents=True, exist_ok=True)
            fake_games_mame = Path(vice_rom_tmp) / "mame"
            fake_games_mame.write_text("#!/bin/sh\n", encoding="utf-8")
            fake_games_mame.chmod(0o755)

            globals()["_vice_data_candidates"] = lambda _vp: [vice_rom_dir]
            globals()["_GAMES_MAME_PATH"] = fake_games_mame

            os.environ["A2ROMS"] = "/nonexistent/moria8_a2roms"
            os.environ["KICKASS"] = "/nonexistent/moria8_KickAss.jar"
            res_bad = {r.name: r for r in check_dependencies("test", "arch")}
            assert res_bad["$A2ROMS"].status == "WARN"
            assert res_bad["KickAss.jar"].status == "MISSING"
            assert res_bad["VICE ROMs"].status == "OK"
            assert res_bad["xvic"].status == "OK"
            assert res_bad["git"].status == "OK"
            assert res_bad["isolated.sh (netns)"].status == "OK"
            os.environ["A2ROMS"] = str(ROOT)
            os.environ.pop("KICKASS", None)
            assert {r.name: r for r in check_dependencies("test", "arch")}["$A2ROMS"].status == "OK"
            os.environ.pop("A2ROMS", None)

            # Debian/Ubuntu edge cases: missing git, missing ip, /usr/games/mame fallback, +dfsg empty VICE dir.
            globals()["_vice_data_candidates"] = lambda _vp: [vice_empty_dir]
            shutil.which = lambda cmd, *a, **kw: None if cmd in ("git", "ip", "mame") else fake_which(cmd)
            deb_res = {r.name: r for r in check_dependencies("test", "debian")}
            assert deb_res["git"].status == "MISSING"
            assert deb_res["isolated.sh (netns)"].status == "WARN" and "iproute2" in deb_res["isolated.sh (netns)"].hint
            assert deb_res["mame"].status == "OK" and str(fake_games_mame) in deb_res["mame"].detail
            assert deb_res["VICE ROMs"].status == "MISSING" and "C64/kernal*" in deb_res["VICE ROMs"].detail

            globals()["_vice_data_candidates"] = lambda _vp: []
            no_dir_res = {r.name: r for r in check_dependencies("test", "debian")}
            assert no_dir_res["VICE ROMs"].status == "MISSING" and "no VICE ROM directory" in no_dir_res["VICE ROMs"].detail

            globals()["_vice_data_candidates"] = lambda _vp: [vice_rom_dir]
            shutil.which = fake_which  # type: ignore[assignment]

            importlib.util.find_spec = lambda name, *a, **kw: None if name == "PIL.Image" else real_find_spec(name, *a, **kw)
            linux_res = {r.name: r for r in check_dependencies("build", "arch")}
            assert linux_res["Pillow (PIL)"].status == "MISSING"
            assert "python-pillow" in linux_res["Pillow (PIL)"].hint

            shutil.which = lambda cmd, *a, **kw: None if cmd == "cartconv" else fake_which(cmd)
            assert {r.name: r for r in check_dependencies("build", "arch")}["cartconv"].status == "MISSING"
            assert {r.name: r for r in check_dependencies("test", "arch")}["cartconv"].status == "MISSING"

            shutil.which = lambda cmd, *a, **kw: None if cmd in ("gcc", "g++") else fake_which(cmd)
            clang_only = {r.name: r for r in check_dependencies("build", "arch")}
            assert clang_only["C compiler"].status == "MISSING" and "CC=clang" in clang_only["C compiler"].detail
            assert clang_only["C++ compiler"].status == "MISSING" and "CXX=clang++" in clang_only["C++ compiler"].detail
            os.environ["CC"] = sys.executable
            os.environ["CXX"] = sys.executable
            clang_set = {r.name: r for r in check_dependencies("build", "arch")}
            assert clang_set["C compiler"].status == "OK" and clang_set["C++ compiler"].status == "OK"
            os.environ.pop("CC", None)
            os.environ.pop("CXX", None)

            globals()["_run_version"] = lambda cmd, extra_env=None: (
                (0, "GNU Make 3.81") if cmd[0] == "/usr/bin/make"
                else (0, "GNU Make 4.4.1") if cmd[0] in ("/opt/homebrew/bin/gmake", sys.executable)
                else (0, "x64sc (VICE 3.7)") if Path(cmd[0]).name == "x64sc"
                else (0, "x128 (VICE 3.8)") if Path(cmd[0]).name == "x128"
                else (1, "mame probe error") if Path(cmd[0]).name == "mame"
                else fake_run_version(cmd, extra_env=extra_env)
            )
            shutil.which = lambda cmd, *a, **kw: (
                "/usr/bin/make" if cmd == "make"
                else "/opt/homebrew/bin/gmake" if cmd == "gmake"
                else "/usr/bin/sips" if cmd == "sips"
                else fake_which(cmd)
            )
            mac_gmake = {r.name: r for r in check_dependencies("build", "macos")}
            assert mac_gmake["make"].status == "OK" and "gmake" in mac_gmake["make"].detail
            assert mac_gmake["Pillow (PIL)"].status == "WARN"

            os.environ["MAKE"] = "make"
            mac_make_with_gmake = _check_gnu_make("macos")
            assert mac_make_with_gmake.status == "MISSING"
            assert "found GNU Make 4.4.1" in mac_make_with_gmake.detail
            assert "gmake check-deps" in mac_make_with_gmake.hint

            os.environ["MAKE"] = sys.executable
            assert _check_gnu_make("macos").status == "OK"
            os.environ.pop("MAKE", None)

            shutil.which = lambda cmd, *a, **kw: (
                "/usr/bin/make" if cmd == "make"
                else None if cmd in ("gmake", "sips")
                else fake_which(cmd)
            )
            assert _check_gnu_make("macos").status == "MISSING"
            mac_no_sips = {r.name: r for r in check_dependencies("test", "macos")}
            assert mac_no_sips["Pillow (PIL)"].status == "MISSING"
            assert "sips" in mac_no_sips["Pillow (PIL)"].detail
            assert mac_no_sips["mame"].status == "WARN" and "exited 1" in mac_no_sips["mame"].detail
            assert mac_no_sips["x64sc"].status == "MISSING" and "3.8 required" in mac_no_sips["x64sc"].detail
            assert mac_no_sips["x128"].status == "WARN" and "3.10+ recommended" in mac_no_sips["x128"].detail
    finally:
        for var, prev in saved_env.items():
            if prev is None:
                os.environ.pop(var, None)
            else:
                os.environ[var] = prev
        globals()["_run_version"] = real_run_version
        globals()["_vice_data_candidates"] = real_vice_data_candidates
        globals()["_GAMES_MAME_PATH"] = real_games_mame_path
        importlib.util.find_spec = real_find_spec
        shutil.which = real_which

    print("check_deps.py --selftest: PASS")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mode", choices=("build", "test", "all"), default="all")
    parser.add_argument("--os", dest="os_override", choices=("auto", "arch", "debian", "macos"), default="auto")
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args(argv)

    if args.selftest:
        return run_selftest()

    os_family = detect_os_family(args.os_override)
    results = check_dependencies(args.mode, os_family)
    print(format_report(results, os_family, args.mode))
    missing = [r for r in results if r.status == "MISSING"]
    return 1 if missing else 0


if __name__ == "__main__":
    raise SystemExit(main())
