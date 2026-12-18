#!/usr/bin/env python3
"""Record genuine non-wizard gameplay GIFs for Commodore VIC-20 (`UltiMem 8 MB`).

Outputs:
  docs/assets/moria8-vic20-gameplay-1.gif  24x24 Native Color (Title, Town, DL1 exploration & combat)
  docs/assets/moria8-vic20-gameplay-2.gif  40x24 4x8 Software Bitmap (Chargen, Character, Inv, Equip, Help)

Renders frames deterministically from live VIC-I RAM/ROM/registers inside `xvic`,
launched via `tools/isolated.sh` with unsandboxed localhost access. Zero wizard mode.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageOps

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / "build"
ASSETS = ROOT / "docs" / "assets"
WORK = Path(os.environ.get("GIFCAP_WORK", BUILD / "gifcapture")) / "vic20"

sys.path.insert(0, str(ROOT / "playtest"))

from moria_playtest import knowledge, nav  # noqa: E402
from moria_playtest.brain import Brain  # noqa: E402
from moria_playtest.game import KEY_SPACE, Mode  # noqa: E402
from moria_playtest.goals import GOALS  # noqa: E402
from moria_playtest.launch import Build  # noqa: E402
from moria_playtest.ports import VIC20  # noqa: E402
from moria_playtest.vice import write_png  # noqa: E402
from moria_playtest.view import build_view  # noqa: E402
from moria_playtest.worker import Worker  # noqa: E402

TARGET_SIZE = (384, 288)
INNER_SIZE = (320, 240)
KEY_ESC = 0x1B


class VicRenderer:
    """Renders exact VIC-I frames from live RAM/color/Char-ROM with zero raster tearing."""

    def __init__(self, game) -> None:
        self.game = game
        self.pal = game.mon.palette(vdc=False)
        self.char_rom = game.mon.mem_get(0x8800, 0x0800, game.ram)

    def grab(self) -> tuple[bool, bytes, bytes, int, int]:
        mon = self.game.mon
        cr5 = mon.mem_get(0x9005, 1, self.game.io)[0]
        nat = (cr5 & 0x0F) == 0x02
        crf = mon.mem_get(0x900F, 1, self.game.io)[0]
        bg_idx = (crf >> 4) & 0x0F
        bd_idx = crf & 0x07
        if nat:
            scr = mon.mem_get(0x1000, 24 * 24, self.game.ram)
            cols = mon.mem_get(0x9400, 24 * 24, self.game.io)
            return True, scr, cols, bg_idx, bd_idx
        bmp = mon.mem_get(0x1100, 3840, self.game.ram)
        return False, bmp, b"", bg_idx, bd_idx

    def render_png(self, snap: tuple[bool, bytes, bytes, int, int], out_path: Path) -> None:
        nat, data, cols, bg_idx, bd_idx = snap
        pal = self.pal
        bg = pal[bg_idx]
        bd = pal[bd_idx]
        raw_path = out_path.with_suffix(".raw.png")

        if nat:
            lines = []
            for row in range(24):
                for y in range(8):
                    line = bytearray(b"\x00")
                    for c in range(24):
                        at = row * 24 + c
                        ch = data[at]
                        fg = pal[cols[at] & 0x07]
                        bits = self.char_rom[(ch & 0x7F) * 8 + y]
                        if ch & 0x80:
                            bits ^= 0xFF
                        line += b"".join(fg if bits & (0x80 >> x) else bg for x in range(8))
                    lines.append(bytes(line))
            write_png(raw_path, 192, 192, b"".join(lines))
        else:
            fg = pal[1]  # white bitmap foreground
            lines = []
            for row in range(24):
                row_base = (row // 2) * 320 + (row & 1) * 8
                for y in range(8):
                    line = bytearray(b"\x00")
                    for cc in range(20):
                        bits = data[row_base + cc * 16 + y]
                        line += b"".join(fg if bits & (0x80 >> x) else bg for x in range(8))
                    lines.append(bytes(line))
            write_png(raw_path, 160, 192, b"".join(lines))

        im = Image.open(raw_path).convert("RGB")
        raw_path.unlink(missing_ok=True)
        # Scale crisp 192x192 / 160x192 active matrix to NTSC 4:3 inner box, then pad border.
        scaled = im.resize(INNER_SIZE, Image.Resampling.NEAREST)
        canvas = ImageOps.pad(scaled, TARGET_SIZE, color=tuple(bd))
        canvas.save(out_path)


def encode_gif(frame_dir: Path, out_gif: Path, fps: int = 6) -> None:
    pal = frame_dir / "palette.png"
    pattern = str(frame_dir / "f%05d.png")
    out_gif.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-hide_banner", "-loglevel", "error",
            "-framerate", str(fps), "-i", pattern,
            "-vf", "palettegen=max_colors=32:stats_mode=diff",
            "-y", str(pal),
        ],
        check=True,
    )
    subprocess.run(
        [
            "ffmpeg", "-hide_banner", "-loglevel", "error",
            "-framerate", str(fps), "-i", pattern, "-i", str(pal),
            "-lavfi", "paletteuse=dither=none:diff_mode=rectangle",
            "-loop", "0", "-y", str(out_gif),
        ],
        check=True,
    )


def capture_vic20() -> int:
    if WORK.exists():
        shutil.rmtree(WORK)
    WORK.mkdir(parents=True, exist_ok=True)

    goal = GOALS["clvl10"]
    brain = Brain(goal)
    worker = Worker(WORK / "run", worker_id=0, build=Build.shipping(VIC20))

    clip1: list[tuple[tuple[bool, bytes, bytes, int, int], int]] = []
    clip2: list[tuple[tuple[bool, bytes, bytes, int, int], int]] = []

    try:
        obs = worker.start_at_title()
        game = worker.game
        assert game is not None
        game.seed_title(1017)
        ren = VicRenderer(game)

        # Hold v2.1.0 VIC-20 title (24x24 native color)
        clip1.append((ren.grab(), 8))
        clip2.append((ren.grab(), 4))

        dl1_turns = 0
        dl1_entered = False
        town_modals_done = False

        for _step in range(420):
            tiles = nav.read_map(game) if obs.mode == Mode.COMMAND else None
            view = None
            if tiles is not None:
                rows_n = game.abi.CATALOG_DUNGEON_CREATURES if knowledge.uses_catalog() else game.abi.TIER_DUNGEON_CREATURES
                levels = game.mon.mem_get(game.abi.cr_level, rows_n + game.abi.MAX_TOWN_CREATURES, game.ram)
                view = build_view(game, obs, tiles, levels)

            if obs.mode == Mode.CHARGEN and obs.stage in ("race", "stats", "class", "sex"):
                clip2.append((ren.grab(), 5))
            elif obs.mode == Mode.COMMAND and obs.dlvl == 0 and not town_modals_done:
                town_modals_done = True
                clip1.append((ren.grab(), 4))
                clip2.append((ren.grab(), 4))
                # Showcase VIC-20 automatic 40x24 software bitmap screens from Town & return smoothly.
                for modal_key, reps in (
                    (0xC3, 8),   # SHIFT+C: Character Sheet (40x24 bitmap)
                    (0x49, 8),   # i: Inventory (40x24 bitmap)
                    (0x45, 7),   # e: Equipment (40x24 bitmap)
                    (0x3F, 7),   # ?: Help screen (40x24 bitmap)
                ):
                    obs = game.press(modal_key)
                    clip2.append((ren.grab(), reps))
                    for _ in range(6):
                        if obs.mode == Mode.COMMAND:
                            break
                        obs = game.press(KEY_ESC if obs.mode != Mode.DISMISS else KEY_SPACE)
                    clip2.append((ren.grab(), 3))
                brain.town_trip = False
                tiles = nav.read_map(game)
                rows_n = game.abi.CATALOG_DUNGEON_CREATURES if knowledge.uses_catalog() else game.abi.TIER_DUNGEON_CREATURES
                levels = game.mon.mem_get(game.abi.cr_level, rows_n + game.abi.MAX_TOWN_CREATURES, game.ram)
                view = build_view(game, obs, tiles, levels)
            elif obs.mode == Mode.COMMAND and obs.dlvl >= 1:
                if not dl1_entered:
                    dl1_entered = True
                    clip1.append((ren.grab(), 4))
                msg = (obs.rows[0] + " " + obs.rows[1]).lower()
                hold = 3 if any(k in msg for k in ("hit", "miss", "slain", "welcome", "dies", "gold")) else 1
                clip1.append((ren.grab(), hold))
                dl1_turns += 1
                if dl1_turns >= 48:
                    break

            if obs.mode == Mode.DEATH:
                break

            decision = brain.decide(obs, view)
            obs = game.press(decision.key)
            while obs.mode == Mode.DISMISS:
                if obs.dlvl >= 1:
                    clip1.append((ren.grab(), 2))
                elif obs.stage == "info":
                    clip2.append((ren.grab(), 6))
                obs = game.press(KEY_SPACE)

        if dl1_turns < 25:
            raise RuntimeError(f"VIC-20 capture recorded too few DL1 turns ({dl1_turns})")

        for idx, (snaps, out_name, fps) in enumerate(
            [
                (clip1, "moria8-vic20-gameplay-1.gif", 6),
                (clip2, "moria8-vic20-gameplay-2.gif", 5),
            ],
            start=1,
        ):
            fdir = WORK / f"frames_{idx}"
            fdir.mkdir(parents=True, exist_ok=True)
            fnum = 0
            for snap_data, reps in snaps:
                src_png = fdir / f"f{fnum:05d}.png"
                ren.render_png(snap_data, src_png)
                fnum += 1
                for _ in range(reps - 1):
                    shutil.copyfile(src_png, fdir / f"f{fnum:05d}.png")
                    fnum += 1
            out_gif = ASSETS / out_name
            encode_gif(fdir, out_gif, fps=fps)
            print(f"Wrote {out_gif} ({fnum} frames, {out_gif.stat().st_size} B)")
        return 0
    finally:
        worker.stop()


if __name__ == "__main__":
    raise SystemExit(capture_vic20())
