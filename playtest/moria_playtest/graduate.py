"""Balrog starts as a saved game, for ports whose mid-game snapshots do not
restore (``Port.graduate_save``, §23.9).

VICE 3.10's C128 snapshot leaves out the VDC: restored, it replays every
raster line from the new emulator's power-on clock to the snapshot's before
the CPU runs, about 50 s of wall time per 2.5 emulated hours, without
answering the monitor (2026-11-02: every C128 Balrog run from a DL28 start
timed out). Non-snapshot ports (MAME, X16, CP/M, VIC-20, Plus/4 cart) have
no mid-game emulator snapshots either. A graduate or checkpoint saves its
game through the real UI to the port's save media instead; a Balrog run
boots, loads that save from the title, and goes on with the saved brain.
"""

from __future__ import annotations

import json
import re
import shutil
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from . import abi as abimod
from .disk import TextMonitor, blank_d64, make_blank_save
from .disk_media import (
    VIC20_FLASH_BANK_SIZE,
    VIC20_FLASH_SLOT0_BANK,
    crt_parse_flash_record,
    crt_write_banks,
)
from .game import Mode, Observation
from .launch import Build, allocate_port
from .ports import Port

KEY_SAVE = 0x18   # CTRL+X: save and quit
SAVE_DISK = "save.d64"
SAVE_BIN = "save.bin"
SAVE_FILES_DIR = "save_files"
SAVE_FILENAMES = (SAVE_DISK, "save.po", "save.atr", "save.ssd", SAVE_BIN)
BRAIN = "graduate.vsf"   # the name the brain files hang off (session.brain_pickle_path)
TEXT_MONITOR_WORKER = 500   # launch.allocate_port range far above the binary monitors'

_MAME_SAVE_FILES = {
    "apple2": "save.po",
    "atari8": "save.atr",
    "bbcmaster": "save.ssd",
}
_TITLE_RE = re.compile(r"n\)ew\s+l\)oad", re.I)


class GraduateError(Exception):
    """The save or the load did not go through the screens it should."""


@dataclass
class SaveSession:
    """Per-run save media, monitor/env hooks, and optional resume cartridge."""

    port: Port
    extra_args: tuple[str, ...] = ()
    extra_env: dict[str, str] = field(default_factory=dict)
    cartridge: Path | None = None
    text: TextMonitor | None = None
    save_path: Path | None = None
    start_dir: Path | None = None

    def stage_worker(self, worker: Any) -> None:
        """Copy host-directory save files into a newly prepared worker before boot."""
        if self.start_dir is None or self.port.backend not in ("x16", "cpm"):
            return
        src = self.start_dir / SAVE_FILES_DIR
        if not src.is_dir():
            raise GraduateError(f"missing {SAVE_FILES_DIR} in {self.start_dir}")
        files = [p for p in src.iterdir() if p.is_file()]
        if not files:
            raise GraduateError(f"no save files found in {src}")
        target = _host_save_dir(worker, self.port, create=True)
        for item in files:
            shutil.copy2(item, target / item.name)

    def close(self) -> None:
        if self.text is not None:
            self.text.close()

    def cleanup(self) -> None:
        """Remove temporary patched resume cartridge after emulator shutdown."""
        if self.cartridge is not None and self.start_dir is not None and self.cartridge.parent == self.start_dir:
            self.cartridge.unlink(missing_ok=True)


def _host_save_dir(worker: Any, port: Port, *, create: bool = False) -> Path:
    if port.backend == "x16":
        if port.cartridge:
            vp = getattr(worker, "vp", None)
            fsroot = getattr(vp, "fsroot", None)
            target = fsroot if isinstance(fsroot, Path) else (worker.workdir / "fsroot")
        else:
            target = Path(worker.disk)
    else:
        target = Path(worker.disk)
    if create:
        target.mkdir(parents=True, exist_ok=True)
    return target


def drive9_args(image: Path, text_port: int) -> tuple[str, ...]:
    """VICE options: drive 9 with ``image`` in it, and the text monitor that
    flushes it (the binary monitor cannot attach images)."""
    return ("-remotemonitor", "-remotemonitoraddress", f"127.0.0.1:{text_port}",
            "-drive9type", "1541", "-drive9truedrive", "-9", str(image))


def fresh_disk(run_dir: Path) -> Path:
    return blank_d64(run_dir / SAVE_DISK)


def prepare_media(
    port: Port,
    build: Build,
    run_dir: Path,
    slot: int = 0,
    start_dir: str | Path | None = None,
) -> SaveSession:
    """Prepare save media, emulator args/env, and resume artifacts for ``port``."""
    copied_start: Path | None = None
    if start_dir:
        copied_start = run_dir / "start"
        shutil.copytree(start_dir, copied_start, dirs_exist_ok=True)

    backend = port.backend
    if backend in ("vice", "vic20_p3"):
        save_disk = copied_start / SAVE_DISK if copied_start is not None else fresh_disk(run_dir)
        text_port = allocate_port(TEXT_MONITOR_WORKER + slot)
        text = TextMonitor(text_port)
        return SaveSession(
            port=port,
            extra_args=drive9_args(save_disk, text_port),
            text=text,
            save_path=save_disk,
            start_dir=copied_start,
        )

    if backend == "vic20":
        save_bin = run_dir / SAVE_BIN
        cartridge: Path | None = None
        if copied_start is not None:
            src_bin = copied_start / SAVE_BIN
            if not src_bin.is_file():
                raise GraduateError(f"missing {SAVE_BIN} in {copied_start}")
            src_cart = build.disk.parent / port.cartridge
            patched = copied_start / "cartridge.crt"
            try:
                shutil.copyfile(src_cart, patched)
                crt_write_banks(patched, VIC20_FLASH_SLOT0_BANK, src_bin.read_bytes())
            except Exception:
                patched.unlink(missing_ok=True)
                raise
            cartridge = patched
        return SaveSession(
            port=port,
            cartridge=cartridge,
            save_path=save_bin,
            start_dir=copied_start,
        )

    if backend == "mame":
        fname = _MAME_SAVE_FILES.get(port.platform)
        if fname is None:
            raise GraduateError(f"unsupported MAME save platform {port.platform!r}")
        if copied_start is not None:
            save_path = copied_start / fname
            if not save_path.is_file():
                raise GraduateError(f"missing {fname} in {copied_start}")
        else:
            save_path = make_blank_save(port.name, run_dir / "save")
        extra_env: dict[str, str] = {}
        if port.platform == "atari8":
            syms = abimod.parse_vs(build.vs)
            extra_env["MORIA8_BRIDGE_ATARI_SIO"] = f"{syms['ExitSio'][0]:X},{syms['sio_sector_buf'][0]:X},2"
        elif port.platform == "bbcmaster":
            extra_env["MORIA8_BRIDGE_BBC_FDC"] = "1"
        return SaveSession(
            port=port,
            extra_args=("-flop2", str(save_path)),
            extra_env=extra_env,
            save_path=save_path,
            start_dir=copied_start,
        )

    if backend in ("x16", "cpm"):
        return SaveSession(port=port, start_dir=copied_start)

    raise GraduateError(f"unsupported graduate_save backend {backend!r} for port {port.name!r}")


def at_title(screen: str) -> bool:
    """True on 40-column or 80-column title menu screens."""
    return bool(_TITLE_RE.search(screen))


def _screen(obs: Observation) -> str:
    return "\n".join(obs.rows)


def _press(game: Any, text: TextMonitor | None, key: int | str) -> Observation:
    if text is not None:
        text.drain()   # the text monitor writes a prompt at each stop: a full socket blocks VICE
    return game.press(ord(key) if isinstance(key, str) else key)


def _expect(obs: Observation, want: str) -> None:
    if want.lower() not in _screen(obs).lower():
        raise GraduateError(f"expected {want!r} on screen:\n{_screen(obs)}")


def prepare_title(game: Any, session: SaveSession) -> Observation:
    """Switch VIC-20 P3DCR Storage Setup from unit 8 to true-drive 9 at the title."""
    obs = game.last
    if session.port.backend != "vic20_p3":
        return obs
    if not at_title(_screen(obs)):
        raise GraduateError(f"expected title menu before Storage Setup:\n{_screen(obs)}")
    obs = _press(game, session.text, "D")
    _expect(obs, "STORAGE SETUP")
    obs = _press(game, session.text, "1")
    _expect(obs, "IEC DRIVE (8-11)")
    obs = _press(game, session.text, "9")
    obs = _press(game, session.text, "\r")
    if not at_title(_screen(obs)):
        raise GraduateError(f"expected title menu after Storage Setup:\n{_screen(obs)}")
    return obs


# The save's screens and their keys: a first save goes through Disk Setup
# (Done with the shown save drive), takes the disk and initializes it; a
# game loaded from the save disk goes straight to the slots and overwrites
# slot 1 (a Balrog checkpoint, 2026-11-05).
SAVE_SCREENS = (("Disk Setup", "3"), ("Insert a Save Disk", " "), ("Initialize this disk?", "Y"),
                ("Init save disk?", "Y"), ("Select Slot", "1"), ("Overwrite?", "Y"),
                ("-more-", " "), ("Press any key", " "))


def _disk_setup_key(screen: str, port_name: str = "") -> str | None:
    """Handle Disk Setup drive selection across VICE and MAME ports."""
    low = screen.lower()
    if port_name == "apple2":
        if "r) rescan" in low:
            return "2"
        if "pick save drive" in low:
            return "3" if "/save1" in low else "2"
        return None
    if port_name == "bbcmaster":
        if "save drive (0-3):" in low:
            return "1"
        if "disk setup" in low and "3) done" in low:
            return "3" if re.search(r"save:\s*:1\b", low) else "2"
        return None
    if port_name == "atari8-cart":
        if "save drive (1-4):" in low:
            return "2"
        if "3) done" in low:
            return "3" if re.search(r"save:\s*d2:", low) else "2"
        return None
    if port_name == "atari8":
        if "disk setup" in low:
            return "3"
        return None
    # VICE ports (C64, C128, Plus/4 cart): save drive is 9.
    if "save drive (8-11):" in low:
        if re.search(r"save drive \(8-11\):\s*9\b", low):
            return "\r"
        return "9"
    if "use drive 9?" in low:
        return "Y"
    if "disk setup" in low and "3) done" in low:
        match = re.search(r"save:\s*(\d+)", low)
        if match is not None and int(match.group(1)) != 9:
            return "2"
        return "3"
    return None


def _prompt_key(raw_screen: str, port_name: str = "", *, loading: bool = False) -> str | None:
    """Choose the next key for save/load prompts, or None if unrecognized."""
    low = raw_screen.lower()
    setup_key = _disk_setup_key(raw_screen, port_name)
    # On save, "Initialize this disk?" can appear below "Disk Setup" header.
    if setup_key is not None and "initialize this disk?" not in low:
        return setup_key
    if loading:
        if "select slot" in low:
            return "1"
        if "3) done" in low:
            return "3"
        if "press any key" in low or "insert" in low or "-more-" in low:
            return " "
        return None
    # The last match: "Overwrite?" and "-more-" show below the slot list.
    keys = [(low.rfind(want.lower()), key) for want, key in SAVE_SCREENS if want.lower() in low]
    return max(keys)[1] if keys else None


def _flush_save(game: Any, backend: str, port_platform: str, text: TextMonitor | None,
                save_path: Path | None) -> None:
    if backend in ("vice", "vic20_p3"):
        assert text is not None and save_path is not None
        # VICE 3.10 attach opens the new image before detaching the dirty one, so
        # detach explicitly first to flush dirty GCR tracks and error_info to disk.
        out = text.command("detach 9")
        if "error" in out.lower():
            raise GraduateError(f"detach of {save_path.name}: {out.strip()}")
        out = text.command(f'attach "{save_path}" 9')
        if "error" in out.lower():
            raise GraduateError(f"flush of {save_path.name}: {out.strip()}")
        return
    if backend == "vic20":
        assert save_path is not None
        # Slot 0 fits strictly inside bank 24 (VIC_FLASH_MAX_PAYLOAD = 8,182 B).
        bank_data = game.read_blk5_flash(VIC20_FLASH_SLOT0_BANK, 0xA000, VIC20_FLASH_BANK_SIZE)
        payload = crt_parse_flash_record(bank_data, b"M8VCS0\x01\x00")
        if payload is None or not payload.startswith(b"M8SV"):
            raise GraduateError("UltiMem slot 0 Flash does not contain a valid M8SV save after CTRL+X")
        tmp = save_path.with_suffix(save_path.suffix + ".tmp")
        tmp.write_bytes(bank_data)
        tmp.replace(save_path)
        return
    if backend == "mame":
        assert save_path is not None
        if port_platform == "atari8":
            game.mon.atari_flush_sio(save_path)
        game.mon.media_unload("flop2")
        game.mon.media_load("flop2", save_path)
        return
    # x16 and cpm write directly to host directories.


def save(game: Any, session_or_text: SaveSession | TextMonitor, image: Path | None = None) -> None:
    """At the command prompt, CTRL+X, then slot 1 through the port's save
    screens; the save ends at the title, then flush or snapshot the save media."""
    if isinstance(session_or_text, SaveSession):
        session = session_or_text
        text = session.text
        backend = session.port.backend
        port_name = session.port.name
        port_platform = session.port.platform
        save_path = session.save_path
    else:
        text = session_or_text
        backend = "vice"
        port_name = ""
        port_platform = ""
        save_path = image

    obs = _press(game, text, KEY_SAVE)
    for _ in range(24):
        raw_screen = _screen(obs)
        if at_title(raw_screen):
            break
        key = _prompt_key(raw_screen, port_name, loading=False)
        if key is None:
            raise GraduateError(f"unexpected screen saving the game:\n{raw_screen}")
        obs = _press(game, text, key)
    if not at_title(_screen(obs)):
        raise GraduateError(f"expected 'N)ew  L)oad' on screen:\n{_screen(obs)}")
    _flush_save(game, backend, port_platform, text, save_path)


def load(game: Any, session_or_text: SaveSession | TextMonitor) -> Observation:
    """From the title: L)oad, any Disk Setup prompts, slot 1, back at command prompt."""
    if isinstance(session_or_text, SaveSession):
        session = session_or_text
        text = session.text
        port_name = session.port.name
        if session.port.backend == "vic20_p3":
            prepare_title(game, session)
    else:
        text = session_or_text
        port_name = ""

    obs = _press(game, text, "L")
    for _ in range(24):
        if obs.mode == Mode.COMMAND:
            if hasattr(game, "invalidate_map"):
                game.invalidate_map()
            return obs
        screen = _screen(obs)
        key = _prompt_key(screen, port_name, loading=True)
        if key is None:
            raise GraduateError(f"unexpected screen loading the save:\n{screen}")
        obs = _press(game, text, key)
    raise GraduateError(f"the load never reached the command prompt:\n{_screen(obs)}")


def is_primary_save_file(name: str, backend: str | None = None) -> bool:
    """True for primary host-directory save files (CX16 ``THE.GAME*``, CP/M ``SAVE*.SAV``)."""
    up = name.upper()
    if backend == "x16":
        return up.startswith("THE.GAME")
    if backend == "cpm":
        return up.startswith("SAVE") and up.endswith(".SAV")
    return up.startswith("THE.GAME") or (up.startswith("SAVE") and up.endswith(".SAV"))


def _copy_host_save_files(worker: Any, port: Port, dest: Path) -> None:
    src_dir = _host_save_dir(worker, port)
    out = dest / SAVE_FILES_DIR
    out.mkdir(parents=True, exist_ok=True)
    if port.backend == "x16":
        matches = [p for p in src_dir.iterdir()
                   if p.is_file() and (is_primary_save_file(p.name, "x16") or p.name.upper() == "MORIA8.ID")]
        primary = [p for p in matches if is_primary_save_file(p.name, "x16") and p.stat().st_size > 0]
    else:
        matches = [p for p in src_dir.iterdir()
                   if p.is_file() and is_primary_save_file(p.name, "cpm")]
        primary = [p for p in matches if p.stat().st_size > 0]
    if not primary:
        raise GraduateError(f"no saved game files found in {src_dir}")
    for item in matches:
        shutil.copy2(item, out / item.name)


def keep(
    run_dir: Path,
    session: SaveSession,
    state: dict[str, Any],
    brain: Any,
    name: str = "graduate",
    *,
    worker: Any = None,
) -> Path:
    """A start: the save media, brain and state, in run_dir/``name`` (the
    graduate's, or a Balrog run's checkpoint)."""
    from .session import save_brain
    dest = run_dir / name
    dest.mkdir(parents=True, exist_ok=True)
    if session.port.backend in ("x16", "cpm"):
        if worker is None:
            raise GraduateError(f"keep() requires worker for host-dir port {session.port.name!r}")
        _copy_host_save_files(worker, session.port, dest)
    else:
        if session.save_path is None or not session.save_path.is_file() or session.save_path.stat().st_size == 0:
            raise GraduateError(f"save media missing or empty: {session.save_path}")
        shutil.copy2(session.save_path, dest / session.save_path.name)
    (dest / BRAIN).with_suffix(".brain.json").write_text(json.dumps(state, indent=1))
    if not save_brain(brain, dest / BRAIN):
        raise GraduateError("the brain could not be saved")
    return dest
