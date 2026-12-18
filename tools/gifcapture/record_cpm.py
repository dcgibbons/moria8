#!/usr/bin/env python3
"""Record genuine non-wizard gameplay GIFs for CP/M 2.2 Z80 (`cpm`).

Outputs:
  docs/assets/moria8-cpm-gameplay-1.gif  ANSI 16-Color (/V): title + town + DL1 action
  docs/assets/moria8-cpm-gameplay-2.gif  ADM-3A Green-Phosphor (/A): monochrome DL1 action

Runs completely offline over stdio (`tools/cpm_runner`, zero sockets, zero Ctrl+W).
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / "build"
ASSETS = ROOT / "docs" / "assets"
WORK = Path(os.environ.get("GIFCAP_WORK", BUILD / "gifcapture")) / "cpm"

sys.path.insert(0, str(ROOT / "playtest"))

from moria_playtest import knowledge, nav  # noqa: E402
from moria_playtest.brain import Brain  # noqa: E402
from moria_playtest.game import KEY_SPACE, Mode  # noqa: E402
from moria_playtest.goals import GOALS  # noqa: E402
from moria_playtest.launch import Build  # noqa: E402
from moria_playtest.ports import CPM  # noqa: E402
from moria_playtest.view import build_view  # noqa: E402
from moria_playtest.worker import Worker  # noqa: E402

CANVAS_W, CANVAS_H = 640, 480
COLS, ROWS = 80, 24
CELL_W, CELL_H = 8, 18
OFFSET_X = (CANVAS_W - COLS * CELL_W) // 2
OFFSET_Y = (CANVAS_H - ROWS * CELL_H) // 2

# Exact SGR mapping from core/z80/huffman.asm (sgr_lut)
SGR_LUT = (30, 97, 31, 96, 35, 32, 34, 93, 33, 33, 91, 90, 37, 92, 94, 37)
ANSI_RGB = {
    30: (56, 62, 76),
    31: (204, 62, 62),
    32: (72, 188, 92),
    33: (212, 146, 54),
    34: (88, 128, 232),
    35: (192, 96, 212),
    36: (76, 198, 208),
    37: (204, 208, 220),
    90: (116, 122, 140),
    91: (255, 96, 96),
    92: (116, 240, 136),
    93: (255, 217, 61),
    94: (124, 168, 255),
    96: (116, 238, 248),
    97: (246, 248, 252),
}

BG_ANSI = (8, 10, 14)
BG_GREEN = (5, 13, 8)
FG_GREEN = (56, 248, 108)
FG_GREEN_HI = (170, 255, 190)

FONT_REG_PATH = Path("/usr/share/fonts/liberation/LiberationMono-Regular.ttf")
FONT_BOLD_PATH = Path("/usr/share/fonts/liberation/LiberationMono-Bold.ttf")


def load_fonts() -> tuple[ImageFont.FreeTypeFont, ImageFont.FreeTypeFont]:
    if not FONT_REG_PATH.is_file():
        raise FileNotFoundError(f"Monospace font not found: {FONT_REG_PATH}")
    reg = ImageFont.truetype(str(FONT_REG_PATH), 13)
    bold = ImageFont.truetype(str(FONT_BOLD_PATH if FONT_BOLD_PATH.is_file() else FONT_REG_PATH), 13)
    return reg, bold


def render_cpm_frame(
    rows: list[str],
    colors: bytes,
    out_path: Path,
    *,
    monochrome_green: bool,
    fonts: tuple[ImageFont.FreeTypeFont, ImageFont.FreeTypeFont],
) -> None:
    reg, bold = fonts
    bg = BG_GREEN if monochrome_green else BG_ANSI
    im = Image.new("RGB", (CANVAS_W, CANVAS_H), bg)
    draw = ImageDraw.Draw(im)

    for r in range(ROWS):
        line = rows[r] if r < len(rows) else ""
        y = OFFSET_Y + r * CELL_H
        for c in range(COLS):
            ch = line[c] if c < len(line) else " "
            if ch == " " or ch == "\0":
                continue
            attr = colors[r * COLS + c] if r * COLS + c < len(colors) else 1
            idx = attr & 0x0F
            if monochrome_green:
                fg = FG_GREEN_HI if idx in (1, 7, 13, 14) else FG_GREEN
                font = bold if idx in (1, 7, 14) else reg
            else:
                fg = ANSI_RGB[SGR_LUT[idx]]
                font = bold if idx in (1, 7, 9, 10) else reg
            draw.text((OFFSET_X + c * CELL_W, y + 1), ch, font=font, fill=fg)

    im.save(out_path)


def encode_gif(frame_dir: Path, out_gif: Path, fps: int = 6) -> None:
    pal = frame_dir / "palette.png"
    pattern = str(frame_dir / "f%05d.png")
    out_gif.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg", "-hide_banner", "-loglevel", "error",
            "-framerate", str(fps), "-i", pattern,
            "-vf", "palettegen=max_colors=64:stats_mode=diff",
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


def capture_cpm() -> int:
    if WORK.exists():
        shutil.rmtree(WORK)
    WORK.mkdir(parents=True, exist_ok=True)

    fonts = load_fonts()
    goal = GOALS["clvl10"]
    brain = Brain(goal)
    worker = Worker(WORK / "run", worker_id=0, build=Build.shipping(CPM), extra_args=("--tail", "/V"))

    clip1_snaps: list[tuple[list[str], bytes, int]] = []  # (rows, colors, repeats)
    clip2_snaps: list[tuple[list[str], bytes, int]] = []

    try:
        obs = worker.start_at_title()
        game = worker.game
        assert game is not None
        game.seed_title(1017)

        # Hold v2.1.0 title screen cleanly at start of Clip 1
        clip1_snaps.append((obs.rows[:ROWS], game.colors(), 8))

        def snap_obs(target: list[tuple[list[str], bytes, int]], reps: int = 1) -> None:
            target.append((obs.rows[:ROWS], game.colors(), reps))

        dl1_turns = 0
        dl1_entered = False
        town_saved = False
        max_steps = 450

        for _step in range(max_steps):
            tiles = nav.read_map(game) if obs.mode == Mode.COMMAND else None
            view = None
            if tiles is not None:
                rows_n = game.abi.CATALOG_DUNGEON_CREATURES if knowledge.uses_catalog() else game.abi.TIER_DUNGEON_CREATURES
                levels = game.mon.mem_get(game.abi.cr_level, rows_n + game.abi.MAX_TOWN_CREATURES, game.ram)
                view = build_view(game, obs, tiles, levels)

            if obs.mode == Mode.CHARGEN and obs.stage in ("race", "class", "stats"):
                snap_obs(clip1_snaps, 2)
            elif obs.mode == Mode.COMMAND and obs.dlvl == 0 and not town_saved:
                snap_obs(clip1_snaps, 4)
                town_saved = True
                # Skip shopping so the capture goes straight into the dungeon cleanly.
                brain.town_trip = False
            elif obs.mode == Mode.COMMAND and obs.dlvl >= 1:
                if not dl1_entered:
                    dl1_entered = True
                    snap_obs(clip1_snaps, 4)
                msg = (obs.rows[0] + " " + obs.rows[1]).lower()
                hold = 3 if any(k in msg for k in ("hit", "miss", "slain", "welcome", "dies", "gold")) else 1
                if dl1_turns < 42:
                    snap_obs(clip1_snaps, hold)
                elif dl1_turns < 102:
                    snap_obs(clip2_snaps, hold)
                dl1_turns += 1
                if dl1_turns >= 102:
                    break

            if obs.mode == Mode.DEATH:
                break

            decision = brain.decide(obs, view)
            obs = game.press(decision.key)
            while obs.mode == Mode.DISMISS:
                if obs.dlvl >= 1:
                    target = clip1_snaps if dl1_turns < 42 else clip2_snaps
                    snap_obs(target, 2)
                obs = game.press(KEY_SPACE)

        if dl1_turns < 60:
            raise RuntimeError(f"CP/M capture captured too few DL1 turns ({dl1_turns})")

        for idx, (snaps, mono, out_name) in enumerate(
            [
                (clip1_snaps, False, "moria8-cpm-gameplay-1.gif"),
                (clip2_snaps, True, "moria8-cpm-gameplay-2.gif"),
            ],
            start=1,
        ):
            fdir = WORK / f"frames_{idx}"
            fdir.mkdir(parents=True, exist_ok=True)
            fnum = 0
            for rows, cols_bytes, reps in snaps:
                for _ in range(reps):
                    render_cpm_frame(rows, cols_bytes, fdir / f"f{fnum:05d}.png", monochrome_green=mono, fonts=fonts)
                    fnum += 1
            out_gif = ASSETS / out_name
            encode_gif(fdir, out_gif, fps=6)
            print(f"Wrote {out_gif} ({fnum} frames, {out_gif.stat().st_size} B)")
        return 0
    finally:
        worker.stop()


if __name__ == "__main__":
    raise SystemExit(capture_cpm())
