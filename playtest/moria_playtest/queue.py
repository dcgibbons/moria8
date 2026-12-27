"""``make playtest-queue`` (§23.4): the continuous playtest queue.

A long-running service keeps every active platform's race/class items
cycling through the queue's goal, one character per run, on a fixed worker
budget, and runs subqueues (§23.5) beside them. Everything lives under
``var/moria8/`` (outside ``build/``, which ``make clean`` removes,
because run records are kept for good):

- ``state-<goal>.json``: the main queue for that goal: each platform's order,
  every item's streak, struggling mark, best result and first success; the
  runs in flight; the build being played.
- ``runs.jsonl``: one compact record per finished run, kept for good.
- ``queue.db``: the same records in SQLite, for the dashboard's queries
  (``records.py``); rebuilt from ``runs.jsonl`` when behind it.
- ``runs/<id>/``: a run's ``job.json``, trace, snapshots, findings, live
  status and ``result.json``; deleted ``retention_days`` after it ends.
- ``builds/<id>/``: a snapshot of the sources (``git archive`` of a commit,
  or the working tree for a subqueue) with its own ``build/``. A run plays
  its build's game with its build's bot, so editing this tree never changes
  a run in flight or the main queue's build.
- ``subqueues/<name>.json``: a submitted subqueue, its items and results;
  ``<name>.cancel`` cancels it, or, holding a JSON list of characters,
  only their runs (in flight and pending).
- ``state-balrog.json``: the Balrog queue (§23.9): every combination past
  the M7 bar, its turn order, runs, wins and best run.
- ``balrog/<run>/``: a Balrog start, an M7 success's clvl-25 snapshot with
  its whole brain; ``balrog/<run>-clvl<N>/``, a Balrog run's checkpoint at
  the new character level N.
- ``service.json``: the service's heartbeat and what it is doing.

The config is ``playtest/queue.json``, read every tick.
"""

from __future__ import annotations

import collections
import argparse
import dataclasses
import filecmp
import gzip
import hashlib
import json
import os
import random
import re
import secrets
import shutil
import statistics
import signal
import sqlite3
import subprocess
import sys
import tarfile
import threading
import time
import traceback
from collections.abc import Collection
from pathlib import Path
from typing import Any

from . import records
from . import worker_api
from .goals import (CHARACTERS, DEFAULT_TACTICS, GOALS, QUALIFICATION_SEEDS, apply_variant, for_character, for_port,
                    parse_variant, required)
from .launch import ROOT
from .ports import PORTS

HOME = ROOT / "var" / "moria8"
CONFIG = ROOT / "playtest" / "queue.json"
SUITES = ROOT / "playtest" / "suites"
TICK_SECONDS = 5.0
TEXT_DRAIN_STEPS = 100     # a graduate_save run empties the text monitor this often
PAUSE_POLL_STEPS = 20       # a run looks for its pause file this often
# Past the M7 goal's clvl 25, for the Balrog queue's deep game.
CLVL_MILESTONES = (5, 10, 15, 20, 25, 30, 35, 40)
DLVL_MILESTONES = (5, 8, 10, 15, 20, 25, 30, 35, 40, 45, 50, 60, 70, 80, 90, 100)
RECALL_TEXT = "yanked"      # "You feel yourself yanked away!" (Word of Recall)
COUNTED = ("reached", "died", "budget", "finding", "error")   # outcomes that move an item
# Balrog checkpoints (§23.9, maintainer 2026-11-05): a run saves a start at
# each new character level, at its next arrival in town: a start in the
# dungeon put every later game on the level that had killed the last, clvl
# 31 Warriors on DL37 and DL39 dying as soon as 84 steps in (maintainer,
# 2026-11-11: checkpoints in town only).
# A combination never steps back from its highest (maintainer, 2026-11-06).
M7_CLVL = 25             # the deep goal's level: an M7 success's start
# ... and at the same level, at a level entry with this much more AC than the
# last start: a town visit's armour (Enchant Armor, the Black Market) kept
# for the retries (2026-11-07).
ARMOUR_CHECKPOINT_AC = 5
# ... and at the same level with this much more experience: a run that ended
# on its step budget at clvl 39 went back 2,000,000 experience to its clvl 39
# checkpoint, and all 17 of the queue's runs were about to (2026-11-10).
# A share of the start's experience, not a flat amount: a flat 250,000 was
# more than a 3-hour run earns at clvl 30-36, and nine characters replayed
# the same checkpoint for 10-36 hours, every run's gain thrown away (C64
# Balrog, 2026-11-21: a clvl 36 Half-Orc Priest reached 890,535 from its
# 729,169 start and began again from 729,169).
CHECKPOINT_XP_SHARE = 20     # 1/20 (5%) of the start's experience
CHECKPOINT_XP_FLOOR = 10_000
CHECKPOINT_XP_CAP = 25_000   # late training must survive deaths before another 5% is earned
CHECKPOINT_INTERVAL_STEPS = 100_000
CHECKPOINT_INTERVAL_S = 1800.0
DEFAULT_PORT_STEPS_PER_S = 40.0
PORT_BASELINE_STEPS_PER_S: dict[str, float] = {
    "c64-noreu": 5.2, "bbcmaster": 10.2, "plus4": 11.2, "atari8": 17.3,
    "c64": 30.2, "c64-cart": 30.9, "c128": 37.4, "apple2": 41.4,
    "c128-cart": 44.1, "c128-vdc64k": 44.3, "c128-256k": 49.6,
    "vic20-p3": 57.4, "atari8-cart": 76.8, "cx16-cart": 80.6,
    "vic20": 81.1, "plus4-cart": 123.0, "cpm": 125.0, "cpm8080": 135.0,
}


def checkpoint_xp(last_xp: int) -> int:
    """The experience a checkpoint at the start's level must add."""
    return max(CHECKPOINT_XP_FLOOR, min(CHECKPOINT_XP_CAP, last_xp // CHECKPOINT_XP_SHARE))
# A checkpoint waits for a character out of danger: not poisoned, at least
# half its HP. The C64 Human Warrior's clvl 10 checkpoint was taken on its
# arrival in town poisoned, short of the Temple, and all 1,722 of its
# restores died 14 steps in (2026-11-15).
CHECKPOINT_HP_FRACTION = 0.5
# A start whose restores die this many times in a row, each within
# DOOMED_STEPS of it, cannot go on: the combination plays from level 1, as
# for a save that does not load (start_balrog).
DOOMED_DEATHS = 10
DOOMED_STEPS = 200
FINAL_CHECKPOINT_STEPS = 2_000   # in its last this many steps a run keeps one if it gained experience
ROTATE_POLL_STEPS = 500   # a Balrog run looks for a newer build this often (newer_build)
# A combination waiting this long for a slot has the longest-playing Balrog
# run yield at its next town visit, as for a newer build (Service.balrog_yield):
# with 25 C64 graduates for 18 slots, 20M-step games (about 40 hours) and two
# deaths in 2.5 hours, seven waited on (2026-11-15).
BALROG_SLICE_S = 3 * 3600
DRAIN_RESTART = 0.10   # a Balrog run this far below the checkpoint it started from restarts from it (drained_restart)
DRAIN_RESTARTS_PER_HOUR = 2   # then it plays on drained: Warriors drained again within 7 minutes restarted 4 times an hour
FOCUS_WAIT_S = 30           # a focus character waiting this long is short of a slot, not between two of its games
FOCUS_YIELD_MIN_S = 15 * 60  # a game outside the focus plays this long before it yields for it
QUALIFICATION_FINISH_CLVL = 35  # in qualification mode, CL35+ contenders finish without yielding
# The build queue's runs play the default tactics, as the Balrog queue's do
# (maintainer, 2026-11-16): its goal (clvl10, the pre-commit gate's too)
# has none, so its success rates measured a bot the Balrog queue never plays.
BUILD_VARIANT = "tactics=" + " ".join(sorted(DEFAULT_TACTICS))
YIELD = "yield"           # in a run's directory: hand the slot over in town (yield_due)
CHECKPOINTS = "checkpoints"   # in a run's directory: clvl<N>/ each
ENCOUNTERS = "encounters"     # in the queue home: <run>-s<step>/, a snapshot each Balrog sighting
BALROG = ("B", 100)          # its glyph and native level (knowledge.kinds_by_name)
PARALLEL_CAP = 3         # runs at once of a combination without a success (``parallel_cap``)
DEFAULTS: dict[str, Any] = {
    "workers": 24, "min_per_platform": 1, "platforms": ["c64"], "goal": "deep", "retry_cap": 3,
    "start_budget": 2_000_000, "budget_factor": 3, "budget_floor": 750_000, "retention_days": 14, "fetch_every_s": 600,
    "remote": "origin", "branch": "main", "fetch_url": "", "paused": False, "epoch": "",
    "balrog_workers": 0, "balrog_budget": 20_000_000,
    "main_characters": [],   # non-empty: the main queue plays only these (2026-11-05: the Balrog starts it lacks)
    # The build queue (BuildQueue): one run per port, of HEAD's commit
    "build_platforms": [], "build_goal": "clvl10",
    # Runs of each port at once, each a different combination (maintainer,
    # 2026-11-18: idle cores; 1 until then)
    "build_per_port": 1,
    # Above 0: this many build-queue runs in all instead, each free one to the
    # port with the most combinations left per run it plays, so the slow disk
    # ports take the slots the fast ones are done with (maintainer, 2026-11-18)
    "build_workers": 0,
    "qualification_enabled": False,
    "qualification_platforms": [],
    "qualification_workers": 26,
    "qualification_after_commit": "",
    # Non-empty: the Balrog queue plays every combination of these ports,
    # from level 1 when it has no start, and takes no other port's
    # graduates (maintainer, 2026-11-06: the C64)
    "balrog_platforms": [],
    # Focus (maintainer, 2026-11-07: "hyperfocus on this half-troll priest,
    # run multiple copies of it"): non-empty, the Balrog queue plays only
    # these characters, ``balrog_copies`` games of each at once (each with
    # its own dice), and the service stops every other run but the build
    # queue's (maintainer, 2026-11-08: the build queue "ready to test each
    # platform" beside the Balrog games). ``balrog_focus_workers`` above 0:
    # that many of the ``balrog_workers`` play the focus, the rest every
    # other combination, taking turns (maintainer, 2026-11-11: "half the
    # workers for this priest character, and the other half for everyone
    # else"), and no other character's game is stopped.
    "balrog_characters": [], "balrog_copies": 1, "balrog_focus_workers": 0,
    # Above 0: every character whose start is at this level or higher joins
    # the focus on its own, one shared slot each (maintainer, 2026-11-21:
    # "putting the higher level games at the head of the queue is important
    # for forward progress with limited machine resources").
    "balrog_focus_min_clvl": 0,
    # The dashboard's statistics (monsters, Balrog kills, build history, run
    # counts) count runs from this run id prefix on ("YYYYMMDD-HHMMSS"); the
    # earlier runs stay on disk (maintainer, 2026-11-15: a fresh start).
    "stats_since": "",
}


def checkpoint_wanted(clvl: int, ac: int | None, last_clvl: int | None, last_ac: int | None,
                      xp: int = 0, last_xp: int | None = None, *, dlvl: int,
                      handed_over: bool = False, steps_since: int = 0,
                      wall_since_s: float = 0.0) -> bool:
    """A Balrog run's arrival in town (``dlvl`` 0) is a checkpoint past its
    latest start's character level, or at it with ARMOUR_CHECKPOINT_AC more
    AC, ``checkpoint_xp`` more experience, or after CHECKPOINT_INTERVAL_STEPS
    / CHECKPOINT_INTERVAL_S with non-regressing experience. A handover also
    keeps shopping progress at unchanged experience."""
    if dlvl != 0 or last_clvl is None or clvl < last_clvl:
        return False
    if handed_over:
        return last_xp is not None and xp >= last_xp
    if clvl > last_clvl:
        return True
    if last_xp is not None and xp >= last_xp + checkpoint_xp(last_xp):
        return True
    if last_xp is not None and xp >= last_xp and (
        steps_since >= CHECKPOINT_INTERVAL_STEPS or wall_since_s >= CHECKPOINT_INTERVAL_S
    ) and (last_ac is None or (ac is not None and ac >= last_ac)):
        return True
    return ac is not None and last_ac is not None and ac >= last_ac + ARMOUR_CHECKPOINT_AC


def checkpoint_safe(hp: int, mhp: int, poisoned: bool) -> bool:
    """A character a checkpoint may keep: not poisoned, at least
    CHECKPOINT_HP_FRACTION of its HP."""
    return not poisoned and hp >= mhp * CHECKPOINT_HP_FRACTION


def checkpoint_name(clvl: int, last_clvl: int | None, ac: int | None, xp: int = 0,
                    *, last_xp: int | None = None, step: int | None = None) -> str:
    """A checkpoint's directory: ``clvl<N>`` at a new level,
    ``clvl<N>-ac<AC>-xp<XP>`` for better armour or more experience at the
    same one (with ``-s<STEP>`` when XP is unchanged so periodic checkpoints
    never overwrite each other)."""
    if last_clvl is not None and clvl <= last_clvl:
        if step is not None and last_xp is not None and xp <= last_xp:
            return f"clvl{clvl:02d}-ac{(ac or 0):03d}-xp{xp:08d}-s{step:08d}"
        if ac is not None:
            return f"clvl{clvl:02d}-ac{ac:03d}-xp{xp:08d}"
    return f"clvl{clvl:02d}"


def keep_victory(run_dir: Path, home: Path, record: dict[str, Any]) -> Path | None:
    """A won run's crown screen ("Veni, Vidi, Vici!", core/6502/royal.s:
    session.capture_victory, in the worker's victory directory) kept in
    ``home``/victories as <date>-<platform>-<character>.png, where the wins
    are looked for: the captures stayed in each run's directory, and the
    folder held only the first two, copied by hand (maintainer, 2026-11-14:
    the crown is "really the one i want captured"). None when there is none
    to keep."""
    if record.get("outcome") != "reached":
        return None
    for text in sorted(run_dir.glob("w*/victory/*.txt")):
        picture = text.with_suffix(".png")
        if "Veni, Vidi, Vici!" in text.read_text(errors="replace") and picture.exists():
            stamp = time.strftime("%Y%m%d-%H%M", time.localtime(picture.stat().st_mtime))
            kept = home / "victories" / f"{stamp}-{record.get('platform')}-{record.get('character')}.png"
            kept.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(picture, kept)
            return kept
    return None


FIGHT_FRAME_MS = 350      # each decision of a Balrog battle in its GIF (keep_fight)
FIGHT_LAST_MS = 4000      # ... and its last screen (or appended victory screens)
FIGHT_VICTORY_MARKERS = ("Veni, Vidi, Vici!", "* Total Winner *")


def keep_fight(run_dir: Path, home: Path, record: dict[str, Any]) -> Path | None:
    """A run's Balrog battle (session.record_fight's pictures, every screen
    while it was in view and the run's last), plus captured crown / summary
    victory screens when reached, as an animated GIF in ``home``/balrog-fights,
    <date>-<platform>-<character>-<outcome>.gif
    (maintainer, 2026-11-24: "fun to replay as an animated gif"). None with
    no battle, or no PIL to draw it with (the pictures stay in the run)."""
    frames = sorted(run_dir.glob("w*/balrog_fight/*.png"))
    if not frames:
        return None
    try:
        from PIL import Image
    except ImportError:
        return None
    victory: list[Path] = []
    if record.get("outcome") == "reached":
        for text in sorted(run_dir.glob("w*/victory/*.txt")):
            picture = text.with_suffix(".png")
            body = text.read_text(errors="replace")
            if picture.exists() and any(m in body for m in FIGHT_VICTORY_MARKERS):
                victory.append(picture)
    stamp = time.strftime("%Y%m%d-%H%M", time.localtime(frames[-1].stat().st_mtime))
    kept = home / "balrog-fights" / f"{stamp}-{record.get('platform')}-{record.get('character')}-{record.get('outcome')}.gif"
    kept.parent.mkdir(parents=True, exist_ok=True)
    images = [Image.open(p).convert("RGB") for p in frames + victory]
    durations = ([FIGHT_FRAME_MS] * len(frames) + [FIGHT_LAST_MS] * len(victory)
                 if victory else [FIGHT_FRAME_MS] * (len(images) - 1) + [FIGHT_LAST_MS])
    images[0].save(kept, save_all=True, append_images=images[1:], duration=durations, loop=0, optimize=True)
    return kept


def now() -> float:
    return round(time.time(), 1)


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return None


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".tmp{os.getpid()}.{threading.get_ident()}")
    tmp.write_text(json.dumps(data, indent=1, default=str))
    tmp.replace(path)


def load_config(path: Path = CONFIG) -> dict[str, Any]:
    config = dict(DEFAULTS)
    config.update(read_json(path) or {})
    return config


def combos(platform: str) -> list[str]:
    """The race/class items of one platform, in race then class table order."""
    del platform   # every platform allows every combination (core/6502/tables.s)
    return list(CHARACTERS)


# -- builds -----------------------------------------------------------------------

def git(*args: str, check: bool = True, timeout: float = 120) -> str:
    done = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    if check and done.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr.strip()}")
    return done.stdout.strip()


# Paths that are not the game: a commit changing only these keeps the build
# queue on its build (maintainer, 2026-11-19: "commiting playtest bot changes
# should NOT restart the build queue. the build queue is for the game itself.")
NOT_GAME = ("playtest/", "docs/")


def game_changed(old: str, new: str) -> bool:
    """Whether ``new`` changes the game since ``old``: any path but playtest/,
    docs/ and top-level Markdown. True when git cannot tell."""
    if old == new:
        return False
    try:
        names = git("diff", "--name-only", old, new).splitlines()
    except (RuntimeError, OSError, subprocess.SubprocessError):
        return True
    return any(n and not n.startswith(NOT_GAME) and not ("/" not in n and n.endswith(".md")) for n in names)


def fast_forward(upstream: str) -> str | None:
    """Fast-forward HEAD to ``upstream``; None when it did, else git's reason.
    The working tree's own changes stay: the bot comes from them (maintainer,
    2026-11-23: "have the playtesting logic come from the working branch"),
    and git refuses only when an incoming commit would overwrite one. A
    clean tree was required until then, the bot's changes and the local
    queue.json kept it dirty, and the build queue stayed on v2.0.0 when
    c93302c came (C64 Balrog, 2026-11-23)."""
    done = subprocess.run(["git", "merge", "--ff-only", "--quiet", upstream], cwd=ROOT,
                          capture_output=True, text=True, timeout=120)
    return None if done.returncode == 0 else (done.stderr.strip().splitlines() or ["refused"])[-1]


def tree_state() -> dict[str, Any]:
    """This working tree's commit and whether it differs from it."""
    return {"commit": git("rev-parse", "HEAD"), "dirty": bool(git("status", "--porcelain"))}


def link_kickass(src: Path) -> None:
    """The tree's external toolchains in a snapshot (downloads stay here), where
    every port's Makefile finds them by default. Not by KICKASS: commits
    before 2026-11-06 have Atari and BBC Makefiles that read it as a
    command, not the jar, and their Atari build tried to download it."""
    for name, marker in (
        ("kickass", "KickAss.jar"),
        ("sjasmplus", "sjasmplus"),
        ("runcpm", "RunCPM"),
        ("ctools", "ctools"),
        ("z80pack", "cpmsim"),
    ):
        tools = ROOT / "tools" / name
        dest = src / "tools" / name
        if (tools / marker).exists() and not dest.exists():
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.symlink_to(tools, target_is_directory=True)


def snapshot_build(platforms: list[str], source: str = "commit", home: Path = HOME, *, commit: str | None = None) -> str:
    """Snapshot the sources and build ``platforms`` there; returns the build id.

    ``commit`` takes HEAD's tracked files (``git archive``); ``tree`` takes
    the working tree as it stands, edits and new files included (a subqueue
    testing a change). A build that exists already is reused."""
    state = tree_state()
    if commit is not None:
        if source != "commit":
            raise ValueError("an explicit commit requires a committed source snapshot")
        state = {**state, "commit": commit, "dirty": False}
    if source == "commit":
        build_id = state["commit"][:12]
    else:
        files = git("ls-files", "-co", "--exclude-standard", "-z").split("\0")
        digest = hashlib.sha256()
        for name in sorted(f for f in files if f):
            path = ROOT / name
            if path.is_file():
                digest.update(name.encode() + b"\0" + path.read_bytes())
        build_id = f"{state['commit'][:12]}-tree-{digest.hexdigest()[:8]}"
    out = home / "builds" / build_id
    meta = read_json(out / "build.json") or {}
    if set(platforms) <= set(meta.get("platforms", [])):
        return build_id
    src = out.with_name(build_id + f".partial{os.getpid()}")
    if not meta:
        shutil.rmtree(src, ignore_errors=True)
        src.mkdir(parents=True)
        if source == "commit":
            archive = subprocess.run(["git", "archive", "--format=tar", state["commit"]], cwd=ROOT,
                                     capture_output=True, check=True, timeout=300).stdout
            tar_path = src.with_suffix(".tar")
            tar_path.write_bytes(archive)
            with tarfile.open(tar_path) as tar:
                tar.extractall(src, filter="data")
            tar_path.unlink()
        else:
            for name in (f for f in files if f):
                path = ROOT / name
                if path.is_file():
                    (src / name).parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(path, src / name)
    else:
        src = out
    link_kickass(src)
    for platform in platforms:
        if platform in meta.get("platforms", []):
            continue
        target = PORTS[platform].disk_target
        made = subprocess.run(["make", "-s", *target.split()], cwd=src, capture_output=True,
                              text=True, timeout=1800)
        if made.returncode:
            raise RuntimeError(f"make {target} failed in build {build_id}: "
                               f"{(made.stderr or made.stdout).strip()[-2000:]}")
    meta = {"id": build_id, "commit": state["commit"], "dirty": source == "tree" and state["dirty"],
            "source": source, "platforms": sorted(set(meta.get("platforms", [])) | set(platforms)),
            "built": meta.get("built") or now()}
    write_json(src / "build.json", meta)
    if src != out:
        src.replace(out)
    return build_id


BOT_MARK = "-bot-"   # a build id's bot part: <game build>-bot-<bot snapshot>


def snapshot_bot(home: Path = HOME) -> str:
    """The working tree's playtest/ as it stands, edits and new files
    included, copied to ``home``/bots/<hash> and made the bot every new run
    plays (bot.json; ``python -m moria_playtest.queue bot``). The bot comes
    from the working branch, the game from commits alone (maintainer,
    2026-11-23: "have the playtesting logic come from the working branch,
    and you can self-manage that. ONLY the build queue etc should come off
    of game commits")."""
    try:
        listed = git("ls-files", "-co", "--exclude-standard", "-z", "playtest").split("\0")
    except RuntimeError:
        skip = {"__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"}
        listed = [
            p.relative_to(ROOT).as_posix()
            for p in (ROOT / "playtest").rglob("*")
            if p.is_file()
            and not any(part in skip or part.startswith(".") for part in p.relative_to(ROOT).parts)
            and p.suffix not in (".pyc", ".pyo")
        ]
    files = sorted(f for f in listed if f and "__pycache__" not in f and (ROOT / f).is_file())
    digest = hashlib.sha256()
    for name in files:
        digest.update(name.encode() + b"\0" + (ROOT / name).read_bytes())
    bot_id = digest.hexdigest()[:10]
    out = home / "bots" / bot_id
    if not out.is_dir():
        part = out.with_name(bot_id + f".partial{os.getpid()}")
        shutil.rmtree(part, ignore_errors=True)
        for name in files:
            (part / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, part / name)
        part.replace(out)
    write_json(home / "bot.json", {"id": bot_id, "made": now(), "files": len(files)})
    return bot_id


def with_bot(build_id: str | None, home: Path = HOME) -> str | None:
    """``build_id``'s game with the current bot (bot.json): a build of its
    own, ``<game>-bot-<bot>``, its game files linked from the game build and
    playtest/ the bot snapshot's, so a run, a Balrog start and its brain
    check take it as any build. The game build itself with no bot made."""
    bot = (read_json(home / "bot.json") or {}).get("id")
    if not build_id or not bot:
        return build_id
    game = build_id.split(BOT_MARK)[0]
    combined = f"{game}{BOT_MARK}{bot}"
    out = home / "builds" / combined
    if (out / "build.json").is_file():
        meta = build_meta(game, home)
        cached = build_meta(combined, home)
        if meta and cached.get("platforms") != meta.get("platforms"):
            write_json(out / "build.json", {**cached, "platforms": meta.get("platforms", [])})
        return combined
    source, bots = home / "builds" / game, home / "bots" / bot / "playtest"
    meta = build_meta(game, home)
    if not meta or not bots.is_dir():
        return build_id
    part = out.with_name(combined + f".partial{os.getpid()}")
    shutil.rmtree(part, ignore_errors=True)
    part.mkdir(parents=True)
    for entry in source.iterdir():
        if entry.name == "playtest":
            shutil.copytree(bots, part / "playtest", copy_function=os.link)
        elif entry.name != "build.json":
            (part / entry.name).symlink_to(entry.resolve())
    made = (read_json(home / "bot.json") or {}).get("made") or 0
    # "built" stays the game's: builds order by game, then bot (build_order).
    write_json(part / "build.json", {**meta, "id": combined, "game": game, "bot": bot, "bot_made": made})
    part.replace(out)
    return combined


BRAIN_MODULES = ("brain.py", "magic.py", "view.py")   # the modules a saved brain's pickle names


def build_meta(build_id: str, home: Path = HOME) -> dict[str, Any]:
    return read_json(home / "builds" / build_id / "build.json") or {}


def build_order(meta: dict[str, Any]) -> tuple[float, float]:
    """How new a build is: its game's build time, then its bot's. A bot
    build's own time once lifted a November 19 main-queue game, with the
    new bot, over the build queue's (C64 Balrog, 2026-11-23)."""
    return (meta.get("built") or 0, meta.get("bot_made") or 0)


def newer_build(build: str, platform: str, home: Path = HOME) -> str | None:
    """A build made after ``build`` that has ``platform``: the service's
    main-queue snapshot or the build queue's, as ``Service.newest_build``
    picks a Balrog run's. None when ``build`` is the newest."""
    service = read_json(home / "service.json") or {}
    mine = build_order(build_meta(build, home))
    found = [(build_order(meta), b) for b in (service.get("build"), service.get("build_queue_build"))
             if b and b != build and platform in (meta := build_meta(b, home)).get("platforms", [])]
    later = [f for f in found if f[0] > mine]
    return max(later)[1] if later else None


def can_checkpoint(platform: str) -> bool:
    """Whether Balrog runs on ``platform`` can save a resumable checkpoint
    in town (either an emulator snapshot or a graduate save disk)."""
    port = PORTS.get(platform)
    return bool(port and (port.snapshots or port.graduate_save))


def rotate_due(goal: str, dlvl: int, steps: int, build: str, platform: str, home: Path = HOME,
               *, campaign: str | None = None) -> str | None:
    """The newer build a Balrog run in town hands over to (QueueCharacter.
    rotate), looked for every ROTATE_POLL_STEPS; None to play on."""
    if goal != "balrog" or dlvl != 0 or steps % ROTATE_POLL_STEPS or not can_checkpoint(platform):
        return None
    if campaign:
        qualified = (read_json(home / "service.json") or {}).get("qualification") or {}
        candidate = qualified.get("build")
        if (qualified.get("active") == campaign and candidate and candidate != build
                and candidate.split(BOT_MARK)[0] == build.split(BOT_MARK)[0]):
            return candidate
        return None
    return newer_build(build, platform, home)


def yield_due(run_dir: Path, goal: str, dlvl: int, steps: int) -> str | None:
    """"yield" when the service asked a Balrog run in town to hand its slot
    over (Service.balrog_yield), looked for every ROTATE_POLL_STEPS; None to
    play on."""
    if goal != "balrog" or dlvl != 0 or steps % ROTATE_POLL_STEPS:
        return None
    return YIELD if (run_dir / YIELD).exists() else None


def brain_shape(root: Path) -> dict[str, set[str]] | None:
    """Each class in the modules a saved brain is made of, with the
    attributes its code gives an instance: annotated fields and every
    ``self.<name> =``. None when a module is missing. A field with a plain
    default is left out: an instance pickled before it was added reads the
    class's default. Creature's ``name`` (2026-11-10) retired a level-25
    half-orc-rogue start, whose brain holds Creatures, to level 1."""
    import ast

    def defaulted(value: ast.expr | None) -> bool:
        # ``x: T = v`` and ``field(default=v)`` leave v on the class;
        # ``field(default_factory=f)`` leaves nothing there.
        if value is None:
            return False
        return not (isinstance(value, ast.Call) and getattr(value.func, "id", None) == "field"
                    and not any(k.arg == "default" for k in value.keywords))
    shape: dict[str, set[str]] = {}
    for name in BRAIN_MODULES:
        path = root / "playtest" / "moria_playtest" / name
        if not path.is_file():
            return None
        for node in ast.walk(ast.parse(path.read_text())):
            if not isinstance(node, ast.ClassDef):
                continue
            attrs = shape.setdefault(f"{name}:{node.name}", set())
            for item in node.body:
                if isinstance(item, ast.AnnAssign) and isinstance(item.target, ast.Name) and not defaulted(item.value):
                    attrs.add(item.target.id)
            for sub in ast.walk(node):
                targets = sub.targets if isinstance(sub, ast.Assign) else [sub.target] if isinstance(
                    sub, (ast.AnnAssign, ast.AugAssign)) else []
                for target in targets:
                    for t in ast.walk(target):
                        if isinstance(t, ast.Attribute) and isinstance(t.value, ast.Name) and t.value.id == "self":
                            attrs.add(t.attr)
    return shape


def same_game_and_brain(a: str, b: str, home: Path = HOME, named: set[str] | None = None) -> bool:
    """A brain saved under build ``a`` loads into build ``b``'s bot, for the
    same game: the disks are the same, and every class the pickle can name
    (brain.py, magic.py, view.py; the goal is left out, session.save_brain)
    is still there with no attribute ``a``'s code never gave it, but for
    those session.load_brain completes from a fresh brain. A Balrog
    start then plays the current goals and bot (maintainer, 2026-11-02: the
    graduates of the build before the level-40 goal still dove to DL30)."""
    def same(x: Path, y: Path) -> bool:
        if not (x.is_dir() and y.is_dir()):
            return False
        cmp = filecmp.dircmp(x, y, ignore=["__pycache__"])
        if cmp.left_only or cmp.right_only or cmp.funny_files:
            return False
        _, differ, errors = filecmp.cmpfiles(x, y, cmp.common_files, shallow=False)
        return not (differ or errors) and all(same(x / d, y / d) for d in cmp.common_dirs)
    root_a, root_b = home / "builds" / a, home / "builds" / b
    return same(root_a / "build", root_b / "build") and same_brain(a, b, home, named)


def same_brain(a: str, b: str, home: Path = HOME, named: set[str] | None = None) -> bool:
    """A brain saved under build ``a`` loads into build ``b``'s bot (above):
    of the classes its pickle names (``pickled_classes``), when known."""
    from .session import FILLED_ON_LOAD
    old, new = brain_shape(home / "builds" / a), brain_shape(home / "builds" / b)
    return old is not None and new is not None and all(
        cls in old and (attrs <= old[cls] or cls.split(":")[1] in FILLED_ON_LOAD)
        for cls, attrs in new.items() if named is None or cls in named)


def pickled_classes(path: Path) -> set[str] | None:
    """The classes a saved brain's pickle names, as ``brain_shape`` keys
    ("view.py:Creature"); None when it cannot be read. A View is built
    anew each step and never saved: a field added to it left every Balrog
    start unloadable, and nine level-17-24 characters began again from
    level 1 (2026-11-06)."""
    import pickletools
    try:
        ops = list(pickletools.genops(path.read_bytes()))
    except (OSError, ValueError):
        return None
    memo: list[Any] = []
    pushed: list[Any] = []   # the values pushed, a string's or None, for STACK_GLOBAL's two
    names: set[str] = set()
    for op, arg, _ in ops:
        if op.name == "MEMOIZE":
            memo.append(pushed[-1] if pushed else None)
            continue
        if op.name in ("GLOBAL", "STACK_GLOBAL"):
            module, cls = arg.split(" ", 1) if op.name == "GLOBAL" else pushed[-2:]
            if isinstance(module, str) and isinstance(cls, str) and module.startswith("moria_playtest."):
                names.add(f"{module.split('.', 1)[1]}.py:{cls}")
        pushed.append(arg if isinstance(arg, str) and op.name.endswith("UNICODE") else
                      memo[arg] if op.name in ("BINGET", "LONG_BINGET", "GET") and arg < len(memo) else None)
    return names


def start_pickle(start: dict[str, Any]) -> Path | None:
    """The brain pickle beside a Balrog start's saved game or snapshot."""
    from .graduate import BRAIN
    from .session import brain_pickle_path
    if start.get("save"):
        return brain_pickle_path(Path(start["save"]) / BRAIN)
    return brain_pickle_path(Path(start["snapshot"])) if start.get("snapshot") else None


def save_versions(build_id: str, platform: str, home: Path = HOME) -> tuple[int, int] | None:
    """(oldest loadable, current) save versions of ``platform`` in a build,
    from its storage policy or CP/M ``memory.inc``; current Save Format V3
    builds define ``hal_storage_save_version`` / ``SAVE_VERSION``."""
    base = home / "builds" / build_id / "platforms"
    platform = PORTS[platform].platform if platform in PORTS else platform   # a variant: its source's
    if platform in ("cpm", "cpm8080"):
        sub = "z80" if platform == "cpm" else "8080"
        try:
            text = (base / sub / "cpm" / "memory.inc").read_text()
        except OSError:
            return None
        cur = re.search(r"^SAVE_VERSION\s+EQU\s+(?:0x|\$)([0-9A-Fa-f]+)", text, re.M)
        if not cur:
            return None
        current = int(cur.group(1), 16)
        old = re.search(r"^SAVE_VERSION_V2\s+EQU\s+(?:0x|\$)([0-9A-Fa-f]+)", text, re.M)
        return (int(old.group(1), 16) if old else current, current)
    root = base / "commodore" / platform if platform in ("c64", "c128", "plus4", "vic20") else base / platform
    try:
        text = (root / "hal" / "storage_policy.s").read_text()
    except OSError:
        return None
    cur = re.search(r"^\.const hal_storage_save_version\s*=\s*\$([0-9A-Fa-f]+)", text, re.M)
    if not cur:
        return None
    current = int(cur.group(1), 16)
    old = re.search(r"^\.const hal_storage_save_v1_version\s*=\s*\$([0-9A-Fa-f]+)", text, re.M)
    return (int(old.group(1), 16) if old else current, current)


def start_loads(start: dict[str, Any], build_id: str, platform: str, home: Path = HOME) -> bool:
    """Whether a Balrog start goes on in build ``build_id`` (maintainer,
    2026-11-06: the newest build, else a new character from level 1): a
    saved game whose version that build's loader takes, with a brain its
    bot loads; a snapshot only into the same game, and never on a
    ``graduate_save`` port (graduate.py)."""
    if not build_meta(start.get("build") or "", home):
        return False
    pickle = start_pickle(start)
    named = None if pickle is None else pickled_classes(pickle)
    if not start.get("save"):
        return not PORTS[platform].graduate_save and (
            start["build"] == build_id or same_game_and_brain(start["build"], build_id, home, named))
    if start["build"] == build_id:
        return True
    saved, loads = save_versions(start["build"], platform, home), save_versions(build_id, platform, home)
    return bool(saved and loads and loads[0] <= saved[1] <= loads[1]
                and same_brain(start["build"], build_id, home, named))


# -- one run ------------------------------------------------------------------------

def balrog_in_view(view) -> bool:   # type: ignore[no-untyped-def]
    """The Balrog seen or detected (view.creatures: what the screen shows)."""
    return any((c.glyph, c.level) == BALROG for c in view.creatures.values())


def keep_encounter(home: Path, run_id: str, snapshot: Path, info: dict[str, Any]) -> Path:
    """A Balrog sighting's snapshot, with its brain and the facts beside it,
    copied to ``home/encounters/<run>-s<step>/`` for fight rehearsal: each
    visit is a fresh level (the catalog places a Balrog or Evil Iggy on
    every level from DL50, the tiers spawn it about once in 57 from DL100),
    so a snapshot is the only way back to the same fight (maintainer,
    2026-11-10)."""
    dest = home / ENCOUNTERS / f"{run_id}-s{info['step']}"
    dest.mkdir(parents=True, exist_ok=True)
    for side in snapshot.parent.glob(f"{snapshot.stem}.*"):
        shutil.copy2(side, dest / side.name)
    write_json(dest / "encounter.json", {**info, "snapshot": snapshot.name})
    return dest


def run_home(run_dir: Path) -> Path:
    """The queue home a run's directory (``<home>/runs/<id>``) is in. A
    worker's ``HOME`` is its build snapshot's (``ROOT``, where no
    ``service.json`` is), so rotate_due never found a newer build and no
    Balrog run rotated, from 2026-11-11 to 2026-11-15."""
    return run_dir.resolve().parent.parent


def run_one(run_dir: Path) -> int:
    """Play one job (``job.json``) in this process, from the build snapshot
    whose code this is; write ``result.json``. Runs under tools/isolated.sh."""
    from .dashboard import death
    from .game import Mode, derive_rng
    from .brain import STATUS_AC

    def status_ac(obs) -> int | None:   # type: ignore[no-untyped-def]
        match = STATUS_AC.search(obs.rows[23])
        return int(match.group(1)) if match else None
    from .launch import Build, StaleDisk, build_identity, check_disk
    from .recorder import SessionLog
    from .item_coverage import summarize as item_coverage
    from . import graduate, knowledge
    from .launch import allocate_port
    from .session import Character, Result, load_brain, save_brain
    from .worker import Snapshot, Worker

    job = read_json(run_dir / "job.json")
    port = PORTS[job["platform"]]
    goal = dataclasses.replace(for_port(for_character(GOALS[job["goal"]], job["character"]), port),
                               step_budget=job["step_budget"])
    goal = apply_variant(goal, job.get("variant"))   # a subqueue arm's changes (§23.10)

    class QueueCharacter(Character):
        """Records milestones, counts a depth stood on earlier toward the
        goal, and holds while the service pauses it (§23.5)."""

        def __init__(self, *args, **kwargs) -> None:   # type: ignore[no-untyped-def]
            super().__init__(*args, **kwargs)
            self.milestones: dict[str, int] = {}
            self.checkpoint_clvl: int | None = None   # a Balrog run's latest start level (start())
            self.checkpoint_due = False               # a saved-game checkpoint at the next command
            self.checkpoint_ac: int | None = None     # the AC at the latest start or checkpoint
            self.start_ac: int | None = None          # ... at this run's start
            self.balrog_levels: set[int] = set()     # levels the Balrog was seen on (noticed)
            self.checkpoint_xp: int | None = None     # the experience at the latest start or checkpoint
            self.checkpoint_step: int = 0
            self.checkpoint_wall: float = time.monotonic()
            self.checkpoint_periodic = False
            self.paused_s: float = 0.0
            self.final_checkpoint = False             # the one kept near the step budget's end (observe)
            self.rotating = False                     # in town with a newer build waiting: ending (rotate)
            self.checkpoint_waiting = False           # one wanted in town, waiting out danger (checkpoint_safe)

        def mark_start(self, obs) -> None:   # type: ignore[no-untyped-def]
            self.checkpoint_clvl = max(obs.clvl, 1)   # chargen's screen reads level 0
            self.checkpoint_ac = self.start_ac = status_ac(obs)
            self.checkpoint_xp = obs.xp
            self.checkpoint_step = self.result.steps
            self.checkpoint_wall = time.monotonic()
            self.checkpoint_periodic = False

        # -- Balrog checkpoints (§23.9)

        def take_snapshot(self, obs) -> None:   # type: ignore[no-untyped-def]
            """Each arrival in town: past the start's character level, or at
            it with ARMOUR_CHECKPOINT_AC more AC, ``checkpoint_xp`` more
            experience, or past CHECKPOINT_INTERVAL_STEPS / CHECKPOINT_INTERVAL_S,
            a Balrog run keeps a checkpoint, the level-entry
            snapshot itself or, on a ``graduate_save`` port, a saved game at
            the next command (press). A character in danger
            (checkpoint_safe) is kept on a ``graduate_save`` port once safe
            in town, else at the next arrival."""
            super().take_snapshot(obs)
            ac = status_ac(obs)
            steps_since = self.result.steps - self.checkpoint_step
            wall_since_s = time.monotonic() - self.checkpoint_wall
            if not checkpoint_wanted(obs.clvl, ac, self.checkpoint_clvl, self.checkpoint_ac,
                                     obs.xp, self.checkpoint_xp, dlvl=obs.dlvl,
                                     steps_since=steps_since, wall_since_s=wall_since_s):
                return
            if not checkpoint_safe(obs.hp, obs.mhp, self.brain.poisoned):
                self.checkpoint_waiting = port.graduate_save
                return
            self.keep_checkpoint(obs)

        def keep_checkpoint(self, obs, *, allow_periodic: bool = True) -> None:   # type: ignore[no-untyped-def]
            """This command stop's checkpoint: a saved game at the next command
            on a ``graduate_save`` port, else the level-entry snapshot."""
            ac = status_ac(obs)
            self.checkpoint_periodic = allow_periodic and not checkpoint_wanted(
                obs.clvl, ac, self.checkpoint_clvl, self.checkpoint_ac,
                obs.xp, self.checkpoint_xp, dlvl=obs.dlvl,
            )
            if port.graduate_save:
                self.checkpoint_due = True
                return
            if self.snapshot is None:
                return
            dest = run_dir / CHECKPOINTS / checkpoint_name(
                obs.clvl, self.checkpoint_clvl, ac, obs.xp,
                last_xp=self.checkpoint_xp, step=self.result.steps,
            )
            dest.mkdir(parents=True, exist_ok=True)
            for side in self.snapshot.path.parent.glob(f"{self.snapshot.path.stem}.*"):
                shutil.copy2(side, dest / side.name)
            meta = {"clvl": obs.clvl, "step": self.result.steps, "dlvl": obs.dlvl,
                    "ac": ac, "base_ac": self.start_ac, "xp": obs.xp,
                    "snapshot": self.snapshot.path.name}
            if self.checkpoint_periodic:
                meta["periodic"] = True
            write_json(dest / "checkpoint.json", meta)
            self.checkpoint_clvl = obs.clvl
            if ac is not None:
                self.checkpoint_ac = ac
            self.checkpoint_xp = obs.xp
            self.checkpoint_step = self.result.steps
            self.checkpoint_wall = time.monotonic()
            self.checkpoint_periodic = False
            self.session.event("checkpoint", seed=self.seed, step=self.result.steps, clvl=obs.clvl, dlvl=obs.dlvl)

        def press(self, key: int):   # type: ignore[no-untyped-def]
            game = self.worker.game
            last = game.last if game is not None else None
            if self.checkpoint_waiting and last is not None and last.mode == Mode.COMMAND:
                if last.dlvl != 0:
                    self.checkpoint_waiting = False   # left town in danger: the next arrival
                    self.checkpoint_periodic = False
                elif checkpoint_safe(last.hp, last.mhp, self.brain.poisoned):
                    self.checkpoint_waiting = False
                    if checkpoint_wanted(
                        last.clvl, status_ac(last), self.checkpoint_clvl, self.checkpoint_ac,
                        last.xp, self.checkpoint_xp, dlvl=last.dlvl,
                        steps_since=self.result.steps - self.checkpoint_step,
                        wall_since_s=time.monotonic() - self.checkpoint_wall,
                    ):
                        self.keep_checkpoint(last)
            if self.checkpoint_due and game is not None and game.last is not None and game.last.mode == Mode.COMMAND:
                self.checkpoint_due = False
                self.save_checkpoint()
                if self.rotating:
                    self.end_now()
            if save_session is not None and save_session.text is not None and self.result.steps % TEXT_DRAIN_STEPS == 0:
                save_session.text.drain()   # VICE's prompt at every stop: unread, it filled the socket between saves
            return super().press(key)

        def save_checkpoint(self) -> None:
            """Save the game to slot 1 (it ends at the title), keep the save
            media and brain as a checkpoint, load it back and go on."""
            game = self.worker.game
            assert game is not None and save_session is not None
            obs = game.last
            clvl, ac = obs.clvl, status_ac(obs)
            state = {"seed": self.seed, "step": self.result.steps, "dlvl": obs.dlvl, "clvl": clvl,
                     "ac": ac, "base_ac": self.start_ac, "xp": obs.xp, "auditor_command_sp": self.auditor.command_sp}
            if self.checkpoint_periodic:
                state["periodic"] = True
            name = checkpoint_name(clvl, self.checkpoint_clvl, ac, obs.xp,
                                   last_xp=self.checkpoint_xp, step=self.result.steps)
            self.checkpoint_clvl = clvl
            if ac is not None:
                self.checkpoint_ac = ac
            self.checkpoint_xp = obs.xp
            self.checkpoint_step = self.result.steps
            self.checkpoint_wall = time.monotonic()
            self.checkpoint_periodic = False
            try:
                graduate.save(game, save_session)
                dest = graduate.keep(run_dir, save_session, state, self.brain, f"{CHECKPOINTS}/{name}", worker=self.worker)
                write_json(dest / "checkpoint.json", state)
                self.session.event("checkpoint", seed=self.seed, step=self.result.steps, clvl=clvl, dlvl=obs.dlvl)
            except graduate.GraduateError as exc:
                self.session.event("checkpoint_failed", seed=self.seed, step=self.result.steps, error=repr(exc))
                if not graduate.at_title("\n".join(game.last.rows)):
                    raise   # somewhere in the save's screens: the run cannot go on
            obs = graduate.load(game, save_session)
            self.take_snapshot(obs)   # the hang-recovery replay starts after the save and load

        def noticed(self, obs, view) -> None:   # type: ignore[no-untyped-def]
            """The Balrog in view, the first time on a level: a snapshot of
            the moment, kept for fight rehearsal (keep_encounter); the run
            goes on as it was."""
            if obs.dlvl in self.balrog_levels or not balrog_in_view(view):
                return
            self.balrog_levels.add(obs.dlvl)
            info = {"seed": self.seed, "step": self.result.steps, "dlvl": obs.dlvl, "clvl": obs.clvl,
                    "hp": obs.hp, "mhp": obs.mhp, "build": job.get("build"), "platform": job["platform"],
                    "character": job["character"], "pos": list(view.pos),
                    "balrog": [list(p) for p, c in view.creatures.items() if (c.glyph, c.level) == BALROG]}
            self.session.event("balrog_seen", **info)
            snapshot = self.worker.snapshot(f"encounter-{self.seed}-s{self.result.steps}-dl{obs.dlvl}",
                                            {"seed": self.seed, "step": self.result.steps, "dlvl": obs.dlvl,
                                             "brain": self.brain.state(),
                                             "auditor_command_sp": self.auditor.command_sp})
            if snapshot is None:   # a port without snapshots (MAME)
                return
            save_brain(self.brain, snapshot.path)
            dest = keep_encounter(run_dir.parent.parent, run_dir.name, snapshot.path, info)
            snapshot.delete()
            self.session.event("encounter", seed=self.seed, step=self.result.steps, path=str(dest))

        def rotate(self, obs) -> None:   # type: ignore[no-untyped-def]
            """In town with a newer build waiting: keep a checkpoint (if
            experience has not gone backward) and end the run, so the
            next one plays the new code from here. Replaces ending on a short
            step budget, which cut runs off on their way back down to the
            Balrog (maintainer, 2026-11-11). A saved-game port ends after
            the save (press)."""
            newer = None if (self.rotating or not can_checkpoint(job["platform"])) else (
                rotate_due(goal.name, obs.dlvl, self.result.steps, job["build"], job["platform"],
                           run_home(run_dir), campaign=job.get("campaign"))
                or yield_due(run_dir, goal.name, obs.dlvl, self.result.steps))
            if newer is None or not checkpoint_safe(obs.hp, obs.mhp, self.brain.poisoned):
                return   # in danger: the next poll (checkpoint_safe)
            self.rotating = True
            self.session.event("rotate", seed=self.seed, step=self.result.steps, build=newer)
            if checkpoint_wanted(obs.clvl, status_ac(obs), self.checkpoint_clvl, self.checkpoint_ac,
                                 obs.xp, self.checkpoint_xp, dlvl=obs.dlvl, handed_over=True):
                self.keep_checkpoint(obs, allow_periodic=False)
            if not self.checkpoint_due:
                self.end_now()

        def end_now(self) -> None:
            """The session loop ends after this step (its budget, reached)."""
            self.goal = dataclasses.replace(self.goal, step_budget=self.result.steps)

        def observe(self, obs) -> None:   # type: ignore[no-untyped-def]
            self.rotate(obs)
            if (goal.name == "balrog" and not self.final_checkpoint and obs.dlvl == 0
                    and self.goal.step_budget - self.result.steps <= FINAL_CHECKPOINT_STEPS
                    and self.checkpoint_xp is not None and obs.xp > self.checkpoint_xp):
                # A run's last steps keep what it gained: a budget's end lost
                # every experience point since the latest checkpoint.
                self.final_checkpoint = True
                self.keep_checkpoint(obs, allow_periodic=False)
            found = []
            for level in CLVL_MILESTONES:
                if obs.clvl >= level and f"clvl{level}" not in self.milestones:
                    found.append(f"clvl{level}")
            for level in DLVL_MILESTONES:
                if self.result.max_dlvl >= level and f"dl{level}" not in self.milestones:
                    found.append(f"dl{level}")
            if "recall" not in self.milestones and any(RECALL_TEXT in row for row in obs.rows[:2]):
                found.append("recall")
            for name in found:
                self.milestones[name] = self.result.steps
                self.session.event("milestone", seed=self.seed, step=self.result.steps, milestone=name)
            if found:
                write_json(run_dir / "progress.json", {"milestones": self.milestones,
                                                       "clvl": obs.clvl, "max_dlvl": self.result.max_dlvl,
                                                       "steps": self.result.steps, "t": now()})
            if self.result.steps % PAUSE_POLL_STEPS == 0 and (run_dir / "pause").exists():
                pause_t = time.monotonic()
                write_json(run_dir / "paused.json", {"since": now(), "steps": self.result.steps})
                while (run_dir / "pause").exists():
                    time.sleep(2)
                (run_dir / "paused.json").unlink(missing_ok=True)
                paused_delta = time.monotonic() - pause_t
                self.paused_s += paused_delta
                self.checkpoint_wall += paused_delta

        def reached(self, obs) -> bool:   # type: ignore[no-untyped-def]
            return self.goal.reached(obs)

        def start(self):   # type: ignore[no-untyped-def]
            """A Balrog run with a start (§23.9) goes on from the graduate's
            snapshot, with its whole brain, and new dice: the game's RNG is
            reseeded from this run's seed, so each run goes its own way."""
            resume = job.get("resume")
            if job.get("campaign") and resume and resume.get("build", "").split(BOT_MARK)[0] != job["build"].split(BOT_MARK)[0]:
                raise ValueError("qualification cannot restore a checkpoint from another game build")
            if not resume:
                obs = super().start()
                if save_session is not None and self.worker.game is not None:
                    obs = graduate.prepare_title(self.worker.game, save_session)
                if job["queue"] == "balrog":   # a new character: a checkpoint at each level past 1
                    self.mark_start(obs)
                return obs
            if resume.get("save"):
                return self.start_from_save(resume)
            source = Path(resume["snapshot"])
            local = run_dir / "start" / source.name   # take_snapshot deletes it later: a copy
            local.parent.mkdir(parents=True, exist_ok=True)
            for side in source.parent.glob(f"{source.stem}.*"):
                shutil.copy2(side, local.parent / side.name)
            snapshot = Snapshot.load(local)
            obs = self.worker.restore(snapshot)
            game = self.worker.game
            assert game is not None
            game.seed = self.seed
            rng_addr = game.rng_addr() if hasattr(game, "rng_addr") else game.abi.zp_rng_0
            game.mon.mem_set(rng_addr, derive_rng(self.seed, 1), game.ram)
            self.brain = load_brain(local, self.goal)
            self.auditor.command_sp = snapshot.brain.get("auditor_command_sp")
            self.result.steps = int(resume["step"])
            self.result.max_dlvl = int(resume["dlvl"])
            self.snapshot = snapshot
            self.mark_start(obs)
            self.session.event("character_start", seed=self.seed, worker=self.worker.worker_id,
                               goal=self.goal.name, resumed_from=resume["run"], step=resume["step"])
            return obs

        def start_from_save(self, resume):   # type: ignore[no-untyped-def]
            """A graduate's saved game (graduate.py): boot, load slot 1 from
            the title, then the graduate's brain and new dice, as above."""
            assert save_session is not None
            self.worker.start_at_title()
            game = self.worker.game
            assert game is not None
            game.step = int(resume["step"])   # the brain's timers go on from the graduate's steps
            obs = graduate.load(game, save_session)
            game.seed = self.seed
            rng_addr = game.rng_addr() if hasattr(game, "rng_addr") else game.abi.zp_rng_0
            game.mon.mem_set(rng_addr, derive_rng(self.seed, 1), game.ram)
            entropy_sym = game.abi.all_symbols.get("abi_entropy_poll")
            if entropy_sym is not None:
                game.mon.mem_set(entropy_sym[0], b"\x00\x00\x00\x00", game.ram)
            start = run_dir / "start" / graduate.BRAIN
            self.brain = load_brain(start, self.goal)
            saved = read_json(start.with_suffix(".brain.json")) or {}
            self.auditor.command_sp = saved.get("auditor_command_sp")
            self.result.steps = int(resume["step"])
            self.result.max_dlvl = int(resume["dlvl"])
            self.mark_start(obs)
            self.session.event("character_start", seed=self.seed, worker=self.worker.worker_id,
                               goal=self.goal.name, resumed_from=resume["run"], step=resume["step"])
            return obs

    started = time.time()
    record: dict[str, Any] = {"id": job["id"], "queue": job["queue"], "platform": job["platform"],
                              "character": job["character"], "goal": job["goal"], "seed": job["seed"],
                              "step_budget": job["step_budget"], "build": job["build"],
                              "commit": job["commit"], "dirty": job["dirty"], "started": job["started"],
                              "epoch": job.get("epoch", "")}
    if job.get("campaign"):
        record["campaign"] = job["campaign"]
    if job.get("variant") or job.get("arm"):
        record.update({"variant": job.get("variant") or "", "arm": job.get("arm"),
                       "tactics": sorted(goal.tactics)})
    if job.get("resume"):
        record["resumed_from"] = {k: job["resume"][k] for k in ("run", "step", "dlvl", "clvl", "graduate", "restores")
                                  if k in job["resume"]}
    build = Build.shipping(port)
    try:
        check_disk(build)
    except (StaleDisk, OSError) as exc:
        write_json(run_dir / "result.json", {**record, "outcome": "stale", "detail": str(exc), "ended": now()})
        return 2
    session = SessionLog(run_dir, {"mode": "queue", "goal": goal.name, "character": job["character"],
                                   "port": port.name, "build": build_identity(build), "job": job,
                                   "started": time.strftime("%Y-%m-%dT%H:%M:%S")})
    character: QueueCharacter | None = None
    save_session: graduate.SaveSession | None = None
    worker: Worker | None = None
    try:
        if port.graduate_save:
            start = (job.get("resume") or {}).get("save")
            save_session = graduate.prepare_media(
                port, build, run_dir, int(job.get("slot") or 0), start_dir=start
            )
        worker = Worker(
            run_dir,
            job.get("slot", 0),
            build=build,
            extra_args=save_session.extra_args if save_session is not None else (),
            extra_env=save_session.extra_env if save_session is not None else None,
            cartridge=save_session.cartridge if save_session is not None else None,
        )
        if save_session is not None:
            save_session.stage_worker(worker)
        character = QueueCharacter(worker, goal, job["seed"], session)
        character.keep_worker = port.graduate_save
        result = character.play()
        if port.graduate_save and result.outcome == "reached" and goal.name == "deep" and save_session is not None:
            try:
                game = worker.game
                assert game is not None
                state = {"seed": job["seed"], "step": result.steps, "dlvl": game.last.dlvl,
                         "auditor_command_sp": character.auditor.command_sp}
                graduate.save(game, save_session)
                graduate.keep(run_dir, save_session, state, character.brain, worker=worker)
                session.event("graduate_saved", seed=job["seed"], step=result.steps)
            except Exception as exc:   # the success stands; the Balrog queue has no start from it
                session.event("graduate_save_failed", seed=job["seed"], error=repr(exc))
    except Exception as exc:   # anything but a GameFault: a harness error
        session.event("worker_error", seed=job["seed"], error=repr(exc), traceback=traceback.format_exc())
        result = Result(job["seed"], outcome="error", findings=[f"error: {exc!r}"])
    finally:
        try:
            if save_session is not None:
                save_session.close()
        finally:
            if worker is not None:
                worker.stop()
            if save_session is not None:
                save_session.cleanup()
            items_by_id = item_coverage(run_dir / "events.jsonl")
            write_json(run_dir / "item-coverage.json", {"version": 1, "build": job["build"],
                       "platform": job["platform"], "character": job["character"], "queue": job["queue"],
                       "catalog": knowledge.item_catalog_signature(),
                       "items": items_by_id})
    session.character(result.__dict__)
    traces = sorted(run_dir.glob("w*/*/*/trace.jsonl.gz"))
    wall_s = round(time.time() - started, 1)
    record.update({"outcome": result.outcome, "steps": result.steps, "clvl": result.clvl,
                   "dlvl": result.dlvl, "max_dlvl": result.max_dlvl, "restarts": result.restarts,
                   "findings": result.findings, "wall_s": wall_s,
                   **({"active_wall_s": round(max(0.0, wall_s - character.paused_s), 1)}
                      if character and character.paused_s > 0 else {}),
                   "milestones": character.milestones if character else {},
                   "features": {**(features(traces[0]) if traces else {}),
                                "items_by_id": items_by_id,
                                "activity": character.log.activity.summary() if character else {},
                                "casts": character.casts_this_run() if character else {}, "casts_scope": "run",
                                "missiles": character.brain.missiles if character else {},
                                "kit": kit(character.brain) if character else {}},
                   "ended": now()})
    if result.outcome == "died" and traces:
        detail = death(traces[0])
        record["death"] = {k: detail.get(k) for k in ("cause", "killer", "clw", "oil", "mp", "mmp", "last")}
    session.summary["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    session.save_summary()
    write_json(run_dir / "result.json", record)
    return 0


def kit(brain: Any) -> dict[str, Any]:
    """What the character carried at the end, for the strategy heuristics
    (§23.7): weapon, armour, launcher, potions, oil, books, spells known."""
    return {"weapon": list(brain.weapon), "armour": dict(brain.armour), "launcher": brain.launcher,
            "ammo": brain.ammo, "clw": brain.clw, "strong": dict(brain.strong), "oil": brain.oil,
            "books": list(brain.magic.books or []), "spells": sorted(brain.magic.known)}


USE_PROMPT = re.compile(r"^(\w+) which ")   # "Quaff which potion (a-i)?": the game's item prompt
USE_VERBS = frozenset({"Wear", "Read", "Aim", "Quaff", "Throw", "Use", "Study", "Recharge", "Fire", "Eat"})   # not Drop, Identify
BOOK_PROMPTS = {"Spell book": ("Spellbook ", "Cast"), "Prayer book": ("Holy Book of Prayers ", "Pray")}   # book: "the book X"
FIRED = (("Crossbow", "Bolt"), ("Bow", "Arrow"), ("Sling", "Rock"))   # a launcher's ammunition: the game picks it, no prompt
FIRED_SHOT = re.compile(r"\b(Iron Shot|Rock|Bolt|Arrow)")   # named in the messages the shot brings
ITEM_DETAIL = re.compile(r"\s*(?:\((?:[+-]?\d+(?:,[+-]?\d+)?|\d+ (?:turns|charges))\)|\[[^\]]*\])")


def item_name(text: str) -> str:
    """An item as picked, its bonuses, charges, light and armour class left
    off: "Heavy Crossbow (+4,+7)" is "Heavy Crossbow"."""
    return ITEM_DETAIL.sub("", text).strip()


def features(trace: Path) -> dict[str, Any]:
    """Counts for the feature grid (§23.6) from a run's trace: decisions by
    brain layer, and each item picked at a use prompt by its verb (``uses``:
    the coverage panel's items, maintainer 2026-11-23: "every spell/prayer
    has been used, every item, and every monster has been encountered")."""
    layers: dict[str, int] = {}
    uses: dict[str, dict[str, int]] = {}
    verb = None
    fired: str | None = None
    try:
        with gzip.open(trace, "rt") as handle:
            for line in handle:
                try:
                    decision = json.loads(line)
                except ValueError:
                    break
                layer = decision.get("layer") or "?"
                layers[layer] = layers.get(layer, 0) + 1
                msg = decision.get("msg") or ""
                prompt = USE_PROMPT.match(msg)
                book = next((kind for kind in BOOK_PROMPTS if msg.startswith(kind)), None)
                if prompt:
                    verb = prompt.group(1)
                elif book:
                    verb = book
                elif layer != "prompt":
                    verb = None
                reason = decision.get("reason") or ""
                if fired is not None:
                    # The shot's ammunition, as the messages after it name it,
                    # else the launcher's kind (a sling's Rock or Iron Shot).
                    named = FIRED_SHOT.search(msg)
                    ammo = named.group(1) if named and (named.group(1) in ("Rock", "Iron Shot")) == (fired == "Rock") \
                        else fired
                    counts = uses.setdefault(ammo, {})
                    counts["Fire"] = counts.get("Fire", 0) + 1
                    fired = None
                if layer == "shoot" and reason.startswith("fire the "):
                    launcher = reason[len("fire the "):].split(" at ")[0]
                    fired = next((ammo for kind, ammo in FIRED if kind in launcher), None)
                if layer == "prompt" and verb in BOOK_PROMPTS and reason.startswith("the book "):
                    # Cast or prayed from: the book's pick ("Spell book (a-c)?").
                    prefix, use = BOOK_PROMPTS[verb]
                    counts = uses.setdefault(prefix + reason[len("the book "):].strip(), {})
                    counts[use] = counts.get(use, 0) + 1
                    verb = None
                    continue
                if layer == "prompt" and reason.startswith("pick ") and verb in USE_VERBS:
                    counts = uses.setdefault(item_name(reason[5:]), {})
                    counts[verb] = counts.get(verb, 0) + 1
                    verb = None
    except (OSError, EOFError):
        pass
    return {"layers": layers, "uses": uses}


# -- the queue's state ---------------------------------------------------------------

def new_item() -> dict[str, Any]:
    return {"runs": 0, "successes": 0, "streak": 0, "fails_in_row": 0, "struggling": False,
            "in_flight": None, "last": None, "best": None, "success": None}


def deepest(record: dict[str, Any]) -> str | None:
    """The deepest milestone a run reached, by order of the M7 goal."""
    order = [f"dl{d}" for d in DLVL_MILESTONES] + [f"clvl{c}" for c in CLVL_MILESTONES]
    reached = record.get("milestones") or {}
    best = None
    for kind in ("clvl", "dl"):
        names = [n for n in order if n.startswith(kind) and n in reached]
        if names:
            best = (best + " " if best else "") + names[-1]
    return best


def state_path(home: Path, goal: str, epoch: str = "") -> Path:
    """The main queue's state for ``goal`` in ``epoch`` (config "epoch"): a new
    epoch starts its items, streaks and successes afresh, the earlier state
    file kept beside it (maintainer, 2026-11-01: reset the statistics once
    the game fixes change what a run means; run records are never deleted)."""
    return home / (f"state-{goal}-{epoch}.json" if epoch else f"state-{goal}.json")


class Queue:
    """The main queue for one goal and epoch: each platform's order and every item."""

    def __init__(self, goal: str, home: Path = HOME, epoch: str = "") -> None:
        self.goal = goal
        self.epoch = epoch
        self.path = state_path(home, goal, epoch)
        self.state: dict[str, Any] = read_json(self.path) or {"goal": goal, "created": now(), "platforms": {},
                                                               "budget": None, "slowest_success": None}

    def save(self) -> None:
        write_json(self.path, self.state)

    def platform(self, name: str) -> dict[str, Any]:
        entry = self.state["platforms"].setdefault(name, {"order": [], "items": {}, "cycle": 1, "cycle_done": []})
        for combo in combos(name):
            if combo not in entry["items"]:
                entry["items"][combo] = new_item()
                entry["order"].append(combo)
        return entry

    def budget(self, config: dict[str, Any]) -> int:
        """2,000,000 steps until a success; then 3x the slowest success (§23.3),
        never below ``budget_floor`` (the maintainer, 2026-10-31: 3x the first
        success, 502,428, cut off slow characters still surviving on DL17-19)."""
        slowest = self.state.get("slowest_success")
        if not slowest:
            return int(config["start_budget"])
        return max(int(slowest * config["budget_factor"]), int(config["budget_floor"]))

    def head(self, platform: str, only: Collection[str] = ()) -> str | None:
        """The first item in the order; with ``only`` (``main_characters``),
        the first of those."""
        entry = self.platform(platform)
        return next((c for c in entry["order"] if not only or c in only), None)

    def take(self, platform: str, run_id: str, combo: str | None = None) -> str:
        entry = self.platform(platform)
        combo = combo or entry["order"][0]
        entry["order"].remove(combo)
        entry["items"][combo]["in_flight"] = run_id
        return combo

    def parallel_pick(self, platform: str, playing: collections.Counter[str], cap: int,
                      only: Collection[str] = ()) -> str | None:
        """When the head of the queue has succeeded, every item without a
        success is in flight already: another run for the one of them with the
        fewest runs playing, up to ``cap`` each (M7 needs each combination
        once; workers otherwise replayed successes, 2026-11-04: 14 of 24)."""
        entry = self.platform(platform)
        head = self.head(platform, only)
        if head is not None and entry["items"][head]["success"] is None:
            return None
        open_ = [c for c, item in entry["items"].items()
                 if item["success"] is None and playing[c] < cap and (not only or c in only)]
        return min(open_, key=lambda c: (playing[c], c)) if open_ else None

    def give_back(self, platform: str, combo: str) -> None:
        """A run that did not count (stale build, service restart, cancel):
        the item goes back to the head, its streak untouched."""
        entry = self.platform(platform)
        entry["items"][combo]["in_flight"] = None
        if combo not in entry["order"]:
            entry["order"].insert(0, combo)

    def finish(self, record: dict[str, Any], retry_cap: int, parallel: bool = False) -> None:
        """Move an item by its run's outcome (§23.4): a success to the back; a
        failure to the head, up to ``retry_cap`` in a row, then marked
        struggling behind the other items without a success. A ``parallel``
        run (``parallel_pick``) counts, but its item's place and in-flight
        run are the item's own run's."""
        platform, combo = record["platform"], record["character"]
        if record["outcome"] not in COUNTED:
            if not parallel:
                self.give_back(platform, combo)
            return
        entry = self.platform(platform)
        item = entry["items"][combo]
        if not parallel:
            item["in_flight"] = None
        item["runs"] += 1
        item["last"] = {k: record.get(k) for k in ("id", "outcome", "steps", "clvl", "max_dlvl", "ended",
                                                   "commit", "seed")}
        item["last"]["deepest"] = deepest(record)
        item["last"]["cause"] = (record.get("death") or {}).get("cause")
        progress = (record.get("max_dlvl", 0), record.get("clvl", 0))
        best = item["best"]
        if best is None or progress > (best.get("max_dlvl", 0), best.get("clvl", 0)):
            item["best"] = {"max_dlvl": progress[0], "clvl": progress[1], "run": record["id"],
                            "deepest": deepest(record), "commit": record.get("commit")}
        if record["outcome"] == "reached":
            item["successes"] += 1
            item["streak"] = max(item["streak"], 0) + 1
            item["fails_in_row"] = 0
            item["struggling"] = False
            if item["success"] is None:
                item["success"] = {"run": record["id"], "commit": record.get("commit"), "ended": record.get("ended"),
                                   "steps": record.get("steps")}
            slowest = self.state.get("slowest_success") or 0
            self.state["slowest_success"] = max(slowest, record.get("steps", 0))
            if not parallel:
                entry["order"].append(combo)
        elif parallel:
            item["streak"] = min(item["streak"], 0) - 1
        else:
            item["streak"] = min(item["streak"], 0) - 1
            item["fails_in_row"] += 1
            if item["fails_in_row"] > retry_cap:
                item["struggling"] = True
                item["fails_in_row"] = 0
                # Behind the other combinations still without a success, ahead
                # of those with one: M7 needs each once, and a struggling one
                # behind nine successes waited on their replays (2026-11-04).
                done = [i for i, c in enumerate(entry["order"]) if entry["items"][c]["success"] is not None]
                entry["order"].insert(done[0] if done else len(entry["order"]), combo)
            else:
                entry["order"].insert(0, combo)
        if combo not in entry["cycle_done"]:
            entry["cycle_done"].append(combo)
        if len(entry["cycle_done"]) >= len(entry["items"]):
            entry["cycle"] += 1
            entry["cycle_done"] = []


class Balrog:
    """The Balrog queue (M8, §23.9; maintainer 2026-11-01): a combination
    that meets the M7 bar joins it for good, whatever the epoch, and up to
    ``balrog_workers`` runs play the balrog goal, taking turns across the
    graduates with a new seed each run. It gathers data on the deep game; a
    win is unlikely until the bot is much better."""

    def __init__(self, home: Path = HOME) -> None:
        self.path = home / "state-balrog.json"
        self.state: dict[str, Any] = read_json(self.path) or {"created": now(), "items": {}, "order": []}

    def save(self) -> None:
        self.rank()   # a new start's level shows in the order at once (the dashboard's "next")
        write_json(self.path, self.state)

    def join(self, platform: str) -> int:
        """Every combination of ``platform`` joins, to play from level 1
        until it has a start. Returns how many joined."""
        return sum(self.graduate(platform, combo, {"ended": now(), "level1": True}) for combo in combos(platform))

    def graduate(self, platform: str, combo: str, success: dict[str, Any]) -> bool:
        """Add a combination; False if it is in already."""
        key = f"{platform}/{combo}"
        if key in self.state["items"]:
            return False
        self.state["items"][key] = {"platform": platform, "character": combo, "graduated": success,
                                    "runs": 0, "won": 0, "last": None, "best": None}
        self.state["order"].append(key)
        return True

    def set_start(self, record: dict[str, Any], start: dict[str, Any]) -> None:
        """An M7 success's snapshot becomes its combination's start, the
        newest replacing the one before (graduating it if need be). A chain
        of checkpoints past it stays: the success becomes the chain's base,
        the start its last step back reaches."""
        self.graduate(record["platform"], record["character"],
                      {"run": record["id"], "commit": record.get("commit"), "ended": record.get("ended"),
                       "steps": record.get("steps"), "epoch": record.get("epoch", "")})
        item = self.state["items"][f"{record['platform']}/{record['character']}"]
        current = item.get("start") or {}
        if current.get("checkpoint") and current.get("clvl", 0) < M7_CLVL:
            # A chain from level 1 still below the M7 level: the success leads.
            item.setdefault("start_history", []).append(current)
            item["start"] = start
            return
        if current.get("checkpoint"):
            history = item.setdefault("start_history", [])
            if history and not history[0].get("checkpoint"):
                history[0] = start
            else:
                history.insert(0, start)
            return
        item["start"] = start

    def checkpoint(self, record: dict[str, Any], job: dict[str, Any], start: dict[str, Any],
                   handed_over: bool = False) -> bool:
        """A Balrog run's checkpoint becomes its combination's start when its
        character level is past the start's, or at it with
        ARMOUR_CHECKPOINT_AC more AC (§23.9): the start before it goes on the
        history. ``restores``: the runs of the chain that ended before this
        start. ``handed_over``: the run ended in town for a newer build or a
        waiting character (rotate, yield), cut short, and its supplies and any
        experience gained are kept: six builds on 2026-11-22 ended runs an hour in, and a
        clvl 39 Elf Priest's 184,000 since its 5,764,000 start, short of 5%,
        was thrown away."""
        item = self.state["items"].get(f"{record['platform']}/{record['character']}")
        if item is None:
            return False
        current = item.get("start") or {}
        if start["clvl"] < current.get("clvl", 0):
            return False
        if start["clvl"] == current.get("clvl", 0):
            base = current.get("ac")
            if base is None and (job.get("resume") or {}).get("run") == current.get("run"):
                base = start.get("base_ac")   # a start from before 2026-11-07: the run's own AC at it
            more_ac = base is not None and start.get("ac") is not None and start["ac"] >= base + ARMOUR_CHECKPOINT_AC \
                and start.get("xp", 0) >= current.get("xp", 0)   # better armour, never for less experience
            more_xp = start.get("xp", 0) >= current.get("xp", 0) + (0 if handed_over else checkpoint_xp(current.get("xp", 0)))
            cur_ac = current.get("ac")
            ac_ok = cur_ac is None or (start.get("ac") is not None and start["ac"] >= cur_ac)
            periodic_progress = (
                start.get("xp", 0) >= current.get("xp", 0)
                and ac_ok
                and start.get("step", 0) > current.get("step", 0)
                and (bool(start.get("periodic")) or start.get("step", 0) >= current.get("step", 0) + CHECKPOINT_INTERVAL_STEPS)
            )
            if not (more_ac or more_xp or periodic_progress):
                return False
        resume = job.get("resume") or {}
        start.update(checkpoint=True, graduate=resume.get("graduate") or resume.get("run"),
                     restores=current.get("restores", 0) + current.get("fails", 0) + 1)
        coalesce_periodic = (
            bool(current.get("periodic"))
            and (start.get("clvl"), start.get("xp"), start.get("ac"))
            == (current.get("clvl"), current.get("xp"), current.get("ac"))
        )
        if current and not coalesce_periodic:
            item.setdefault("start_history", []).append(current)
        item["start"] = start
        return True

    def fell_short(self, record: dict[str, Any], job: dict[str, Any]) -> None:
        """A run from the current start ended without a new level: counted on
        the start, which stays. Stepping back to the start before it after
        three (until 2026-11-06) took a dwarf-priest from level 30 to 16 and
        a human-paladin from 28 to 22; the maintainer: never step back, the
        highest save first."""
        item = self.state["items"].get(f"{record['platform']}/{record['character']}")
        current = (item or {}).get("start")
        if (not current or record["outcome"] not in COUNTED or record["outcome"] == "reached"
                or (job.get("resume") or {}).get("run") != current.get("run")):
            return
        current["fails"] = current.get("fails", 0) + 1
        current["restores"] = current.get("restores", 0) + 1
        quick = record["outcome"] == "died" and record.get("steps", 0) - current.get("step", 0) < DOOMED_STEPS
        current["quick_deaths"] = current.get("quick_deaths", 0) + 1 if quick else 0

    @staticmethod
    def doomed(start: dict[str, Any]) -> bool:
        """A start whose last DOOMED_DEATHS restores each died within
        DOOMED_STEPS of it (fell_short)."""
        return start.get("quick_deaths", 0) >= DOOMED_DEATHS

    def take(self, busy: Collection[str] = (), only: Collection[str] = (),
             exclude: Collection[str] = (), full: Collection[str] = (),
             platforms: Collection[str] = (), highest_first: bool = False) -> dict[str, Any] | None:
        """The next graduate, the longest waiting first (``rank``), which goes
        to the back; None when there is none. One not playing already
        (``busy``) first: a long game was
        lapped by the rotation, and two games of one combination played from
        one start while others waited (2026-11-06). One whose start cannot
        go on plays a new character (Service.start_balrog). ``only``
        (characters, focus): those alone, and None when all are busy;
        ``exclude`` (the focus, beside it): any but those. ``full``: those
        playing ``balrog_copies`` games already, which play no more: the first
        graduate took all eight workers at balrog_copies 1, and its 20M-step
        runs kept them from every later one (2026-11-15)."""
        # A combination that has won is done: its slots go to the others
        # (maintainer, 2026-11-12, after the C64 Human Priest's two wins).
        def eligible() -> list[str]:
            return [k for k in self.state["order"] if (not only or k.split("/", 1)[-1] in only)
                    and k.split("/", 1)[-1] not in exclude and not self.state["items"][k].get("won")
                    and not self.state["items"][k].get("blocked")
                    and (not platforms or self.state["items"][k]["platform"] in platforms)]
        if not eligible():
            return None
        self.rank()
        order = eligible()
        if highest_first:
            order.sort(key=lambda k: (-self.start_level(k), self.waiting_since(k)))
        key = next((k for k in order if k not in busy), None)
        if key is None and not only:
            key = next((k for k in order if k not in full), None)
        if key is None:
            return None
        self.state["order"].remove(key)
        self.state["order"].append(key)
        self.rank()   # to the back of its level: equal levels take turns
        return self.state["items"][key]

    def start_level(self, key: str) -> int:
        """The character level a combination's next game starts at: its
        start's (an M7 success's is M7_CLVL), else 1."""
        item = self.state["items"][key]
        start = item.get("start") or {}
        base = int(start.get("clvl") or (M7_CLVL if start else 1))
        handover = max((int(h.get("clvl") or 0) for h in (item.get("handover_starts") or ())), default=0)
        return max(base, handover)

    def waiting_since(self, key: str) -> float:
        """When a combination's last counted game ended, else when it joined."""
        item = self.state["items"][key]
        return float((item.get("last") or {}).get("ended") or (item.get("graduated") or {}).get("ended") or 0)

    def rank(self) -> None:
        """Longest waiting since its last game first, the highest start among
        equals (maintainer, 2026-11-15: 25 C64 graduates for 18 slots, and
        highest-first, 2026-11-06, kept seven from ever playing: the top
        starts took each slot back the moment they ended)."""
        self.state["order"].sort(key=lambda k: (self.waiting_since(k), -self.start_level(k)))

    def ready(self) -> bool:
        return bool(self.state["order"])

    def retire_start(self, item: dict[str, Any]) -> None:
        """A start the newest build cannot go on from, with its chain, is
        kept for the record only; the combination plays from level 1."""
        item.setdefault("retired_starts", []).extend(
            s for s in [item.get("start"), *item.get("start_history", [])] if s)
        item["start"], item["start_history"] = None, []

    def finish(self, record: dict[str, Any]) -> None:
        item = self.state["items"].get(f"{record['platform']}/{record['character']}")
        if item is None or record["outcome"] not in COUNTED:
            return
        item["runs"] += 1
        item["won"] += record["outcome"] == "reached"
        item["last"] = {k: record.get(k) for k in ("id", "outcome", "steps", "clvl", "max_dlvl", "ended", "seed")}
        restores = (record.get("resumed_from") or {}).get("restores", 0)
        item["last"].update(deepest=deepest(record), cause=(record.get("death") or {}).get("cause"), restores=restores)
        if record["outcome"] == "reached":   # a win through checkpoints counts (maintainer, 2026-11-05)
            item.pop("handover_starts", None)
            item.setdefault("wins", []).append({"id": record["id"], "restores": restores, "ended": record.get("ended")})
        # Best by character level, then depth (maintainer: clvl over depth;
        # 2026-11-06: an L27 game ranked below an L24 one that went deeper).
        best = item["best"]
        progress = (record.get("clvl") or 0, record.get("max_dlvl") or 0)
        if best is None or progress > (best["clvl"], best["max_dlvl"]):
            item["best"] = {"clvl": progress[0], "max_dlvl": progress[1], "run": record["id"],
                            "deepest": deepest(record)}


class BuildQueue:
    """The continuous build queue (§23.4; maintainer 2026-11-05): one run at
    a time on each port in ``build_platforms``, of the branch's newest
    commit, through every race/class combination in table order whatever
    each run's outcome, at ``build_goal``: once each per build, then the
    port waits for the next build (maintainer, 2026-11-08: "it should just
    be after coverage is complete, until the next build"). It shows each
    port playing as it changes; it moves nothing in the main or Balrog
    queues."""

    def __init__(self, home: Path = HOME) -> None:
        self.path = home / "state-build.json"
        self.state: dict[str, Any] = read_json(self.path) or {"created": now(), "platforms": {}}

    def save(self) -> None:
        write_json(self.path, self.state)

    def platform(self, name: str) -> dict[str, Any]:
        entry = self.state["platforms"].setdefault(name, {"next": 0, "cycle": 1, "retry": None, "items": {}})
        for combo in combos(name):
            entry["items"].setdefault(combo, {"runs": 0, "reached": 0, "last": None, "best": None})
        return entry

    def take(self, name: str, build: str | None = None) -> str | None:
        """The next combination of ``build``'s coverage: one whose run did
        not count (stale, abandoned, cancelled) first, else the next not yet
        played; None once every one has played on ``build``. A new build
        starts again from the first (``cycle`` counts the builds covered)."""
        entry = self.coverage(name, build)
        retries = self.retries(entry)
        if retries:
            combo = retries.pop(0)
            entry["retry"] = retries
            return combo
        order = combos(name)
        if entry["next"] >= len(order):
            return None
        combo = order[entry["next"]]
        entry["next"] += 1
        return combo

    def pending(self, name: str, build: str | None) -> bool:
        """``take`` has a combination for ``build`` on port ``name``."""
        return self.remaining(name, build) > 0

    def remaining(self, name: str, build: str | None) -> int:
        """How many combinations ``take`` has left for ``build`` on ``name``."""
        entry = self.platform(name)
        if entry.get("build") != build:
            return len(combos(name))
        return len(self.retries(entry)) + max(0, len(combos(name)) - entry["next"])

    @staticmethod
    def retries(entry: dict[str, Any]) -> list[str]:
        """The combinations to play again: a list since several runs of a
        port play at once (build_per_port); one name or None before."""
        retry = entry.get("retry")
        return [] if not retry else [retry] if isinstance(retry, str) else list(retry)

    @staticmethod
    def _entry_matches_build(entry: dict[str, Any], build: str | None) -> bool:
        return build is not None and (build == entry.get("build") or build in (entry.get("carried") or ()))

    def carry(self, old: str | None, new: str) -> None:
        """Every port covering ``old`` goes on covering as ``new``: a build of
        the same game (``game_changed``), its coverage not started again."""
        if old is None or old == new:
            return
        for entry in self.state["platforms"].values():
            if entry.get("build") == old:
                carried = list(entry.get("carried") or ())
                if old not in carried:
                    carried.append(old)
                entry["carried"] = carried
                entry["build"] = new
                entry["smoke_retries"] = 0
                entry["smoke_exhausted"] = False

    def coverage(self, name: str, build: str | None) -> dict[str, Any]:
        """Port ``name``'s entry, its coverage started again for a new ``build``."""
        entry = self.platform(name)
        if entry.get("build") != build:
            if entry.get("build") is not None:
                entry["cycle"] += 1
            entry.update(build=build, carried=[], next=0, retry=[], smoke={}, smoke_retries=0, smoke_exhausted=False)
        return entry

    def finish(self, record: dict[str, Any]) -> None:
        entry = self.platform(record["platform"])
        rec_build = record.get("build")
        same_build = self._entry_matches_build(entry, rec_build)
        if same_build and record["outcome"] in COUNTED:
            smoke = entry.setdefault("smoke", {})
            combo = record["character"]
            prev = smoke.get(combo)
            if (rec_build == entry.get("build") or prev is None
                    or prev.get("outcome") == "retrying"
                    or record["outcome"] in ("finding", "error")
                    or (record["outcome"] == "reached" and prev.get("outcome") not in ("finding", "error"))):
                smoke[combo] = {"run": record["id"], "outcome": record["outcome"], "build": rec_build}
        if record["outcome"] not in COUNTED:
            if rec_build is None or same_build:   # not an older build's run
                entry["retry"] = [*self.retries(entry), record["character"]]
            return
        item = entry["items"][record["character"]]
        item["runs"] += 1
        item["reached"] += record["outcome"] == "reached"
        item["last"] = {k: record.get(k) for k in ("id", "outcome", "steps", "clvl", "max_dlvl", "ended", "seed",
                                                   "commit")}
        item["last"]["cause"] = (record.get("death") or {}).get("cause")
        best = item["best"]
        progress = (record.get("clvl") or 0, record.get("max_dlvl") or 0)
        if best is None or progress > (best["clvl"], best["max_dlvl"]):
            item["best"] = {"clvl": progress[0], "max_dlvl": progress[1], "run": record["id"],
                            "commit": record.get("commit")}

    def smoke_status(self, build: str, platforms: list[str]) -> dict[str, Any]:
        targets = {}
        for platform in platforms:
            entry = self.state["platforms"].get(platform, {})
            receipts = entry.get("smoke", {}) if entry.get("build") == build else {}
            failures = [r for r in receipts.values() if r["outcome"] in ("finding", "error", "retrying")]
            passed = sum(r["outcome"] == "reached" for r in receipts.values())
            targets[platform] = {"ready": bool(passed) and not failures, "reached": passed,
                                 "attempted": len(receipts), "failures": failures,
                                 "exhausted": bool(entry.get("build") == build and entry.get("smoke_exhausted"))}
        return {"ready": bool(targets) and all(t["ready"] for t in targets.values()), "targets": targets}

    def retry_smoke(self, platform: str, build: str) -> None:
        entry = self.platform(platform)
        if entry.get("build") != build:
            return
        entry["smoke_retries"] = 0
        entry["smoke_exhausted"] = False
        retry = self.retries(entry)
        for character, receipt in entry.get("smoke", {}).items():
            if receipt["outcome"] in ("finding", "error", "retrying"):
                receipt["outcome"] = "retrying"
                if character not in retry:
                    retry.append(character)
        if not retry and self.remaining(platform, build) == 0:
            receipts = entry.get("smoke", {}).values()
            if not any(r["outcome"] == "reached" for r in receipts):
                order = combos(platform)
                if order:
                    retry.append(order[0])
        entry["retry"] = retry

    UNREACHED_SMOKE_RETRY_CAP = 3

    def requeue_unreached_smoke(self, name: str, build: str) -> str:
        """Re-queue up to UNREACHED_SMOKE_RETRY_CAP runs if coverage ends with 0 smoke passes."""
        entry = self.platform(name)
        if entry.get("build") != build or self.remaining(name, build) > 0:
            return "skip"
        receipts = entry.get("smoke", {}).values()
        if any(r["outcome"] in ("reached", "finding", "error", "retrying") for r in receipts):
            return "skip"
        retries = int(entry.get("smoke_retries", 0))
        if retries >= self.UNREACHED_SMOKE_RETRY_CAP:
            if entry.get("smoke_exhausted"):
                return "skip"
            entry["smoke_exhausted"] = True
            return "exhausted"
        order = combos(name)
        if not order:
            return "skip"
        entry["smoke_retries"] = retries + 1
        entry["retry"] = [*self.retries(entry), order[retries % len(order)]]
        return "requeued"


class QualificationCampaigns:
    """Qualify only the newest game; archive older campaigns and their evidence."""

    def __init__(self, home: Path = HOME) -> None:
        self.home = home
        self.path = home / "qualification.json"
        self.state = read_json(self.path) or {"active": None, "candidate": None, "campaigns": {}}

    def save(self) -> None:
        write_json(self.path, self.state)

    def balrog(self) -> Balrog | None:
        active = self.state["active"]
        return Balrog(self.home / "campaigns" / active) if active else None

    def refresh(self, build: str, platforms: list[str], smoke: dict[str, Any],
                after_commit: str = "", inflight: bool = False) -> bool:
        game = build.split(BOT_MARK)[0]
        meta = build_meta(build, self.home) or build_meta(game, self.home)
        candidate = {"game": game, "build": build, "commit": meta.get("commit"),
                     "platforms": platforms, "smoke": smoke, "status": "waiting for smoke"}
        self.state["candidate"] = candidate
        active = self.state["active"]
        current = self.balrog()
        complete = current is not None and bool(current.state["items"]) and all(
            item.get("won") for item in current.state["items"].values())
        if complete and not inflight:
            self.state["campaigns"][active].setdefault("completed", now())
        eligible = bool(platforms) and set(platforms) <= set(meta.get("platforms", []))
        if not meta.get("commit"):
            eligible = False
        elif after_commit and not self.state["campaigns"] and not game_changed(after_commit, meta["commit"]):
            eligible = False
            candidate["status"] = "armed for the next game-changing merge"
        superseded = self.state.get("superseded_game")
        if superseded and meta.get("commit") and not game_changed(
                self.state["campaigns"][superseded]["commit"], meta["commit"]):
            eligible = False
            candidate["status"] = "waiting for a replacement game build"
        if active:
            old = self.state["campaigns"][active]
            if game == old["game"] or not game_changed(old["commit"], meta.get("commit", "")):
                eligible = False
                candidate["status"] = "same game as pinned campaign"
            elif eligible:
                self.supersede()
        switched = eligible and smoke["ready"] and not inflight
        if switched:
            # No old wins, starts or save-compatibility shortcuts cross this boundary.
            root = self.home / "campaigns" / game
            root.mkdir(parents=True, exist_ok=True)
            if game not in self.state["campaigns"]:
                balrog = Balrog(root)
                for platform in platforms:
                    balrog.join(platform)
                balrog.save()
                self.state["campaigns"][game] = {"game": game, "commit": meta["commit"],
                    "platforms": list(platforms), "created": now(), "smoke_build": build, "blocked": {}}
            self.state["active"] = game
            candidate["status"] = "pinned"
        self.save()
        return bool(switched)

    def block(self, platform: str, run: str, reason: str) -> None:
        active = self.state["active"]
        if not active:
            return
        blocked = {"run": run, "reason": reason, "at": now()}
        self.state["campaigns"][active]["blocked"][platform] = blocked
        balrog = self.balrog()
        assert balrog is not None
        for item in balrog.state["items"].values():
            if item["platform"] == platform:
                item["blocked"] = blocked
        balrog.save()
        self.save()

    def retry_target(self, platform: str) -> None:
        active = self.state["active"]
        if not active:
            return
        meta = self.state["campaigns"][active]
        old = meta["blocked"].pop(platform, None)
        if old:
            meta.setdefault("attention_history", []).append({**old, "platform": platform, "retried": now()})
        balrog = self.balrog()
        for item in balrog.state["items"].values():
            if item["platform"] == platform:
                item.pop("blocked", None)
        balrog.save()
        self.save()

    def supersede(self) -> None:
        active = self.state["active"]
        if active:
            meta = self.state["campaigns"][active]
            meta.update(superseded=now(), archived=now())
            archive = self.home / "archive" / "qualification" / active
            shutil.copytree(self.home / "campaigns" / active, archive, dirs_exist_ok=True)
            write_json(archive / "campaign.json", meta)
            self.state["superseded_game"] = active
            self.state["active"] = None
            self.save()

    def view(self) -> dict[str, Any]:
        active = self.state["active"]
        meta = self.state["campaigns"].get(active, {})
        balrog = self.balrog()
        items = list(balrog.state["items"].values()) if balrog else []
        return {**meta, "active": active, "candidate": self.state["candidate"],
                "total": len(items), "passed": sum(bool(i.get("won")) for i in items),
                "completed_campaigns": sum(bool(c.get("completed")) for c in self.state["campaigns"].values())}


# -- subqueues ---------------------------------------------------------------------

def parse_seeds(text: str) -> list[int]:
    seeds: list[int] = []
    for part in text.split(","):
        if "-" in part:
            lo, hi = part.split("-")
            seeds += list(range(int(lo), int(hi) + 1))
        elif part:
            seeds.append(int(part))
    return seeds


def regress_items(platform: str, character: str | None) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Every frozen suite of ``platform`` (one character's, if given) as items."""
    items, suites = [], {}
    for path in sorted(SUITES.glob("*.json")):
        suite = json.loads(path.read_text())
        who = suite.get("character", "half-troll-warrior")
        if suite.get("port", "c64") != platform or character not in (None, who):
            continue
        goal = for_character(GOALS[suite["goal"]], who)
        suites[path.stem] = {"required": suite.get("required", required(goal, len(suite["seeds"]))),
                             "seeds": len(suite["seeds"])}
        items += [{"suite": path.stem, "goal": suite["goal"], "character": who, "platform": platform,
                   "seed": seed, "step_budget": suite["step_budget"]} for seed in suite["seeds"]]
    return items, suites


def submit(name: str, items: list[dict[str, Any]], *, build: str, suites: dict[str, Any] | None = None,
           home: Path = HOME, note: str = "", **extra: Any) -> Path:
    """Write a subqueue; ``extra`` holds its ``variant`` or its A/B arms (``ab``)."""
    path = home / "subqueues" / f"{name}.json"
    if path.exists():
        raise FileExistsError(f"subqueue {name} exists: {path}")
    write_json(path, {"name": name, "created": now(), "build": build, "note": note, "items": items,
                      "next": 0, "results": [], "suites": suites or {}, "done": False, "cancelled": False,
                      **extra})
    return path


def group_key(item: dict[str, Any]) -> str:
    """A subqueue item's report group: its frozen suite, or goal, character
    and platform, and its A/B arm or variant (§23.10)."""
    key = item.get("suite") or f"{item['goal']} {item['character']} {item['platform']}"
    label = item.get("arm") or item.get("variant")
    return f"{key} [{label}]" if label else key


def subqueue_report(sub: dict[str, Any]) -> dict[str, Any]:
    """Per goal and character (or frozen suite, or arm): reached of finished, and the bar."""
    groups: dict[str, dict[str, Any]] = {}
    for item in sub["items"]:
        key = group_key(item)
        groups.setdefault(key, {"reached": 0, "done": 0, "total": 0})["total"] += 1
    for result in sub["results"]:
        key = group_key(result)
        group = groups.setdefault(key, {"reached": 0, "done": 0, "total": 0})
        group["done"] += 1
        group["reached"] += result["outcome"] == "reached"
    for key, group in groups.items():
        if key in sub.get("suites", {}):
            group["required"] = sub["suites"][key]["required"]
            group["passed"] = group["reached"] >= group["required"] if group["done"] == group["total"] else None
    return groups


ARMS = ("A", "B")


def ab_items(goal: str, characters: list[str], platforms: list[str], seeds: dict[tuple[str, str], list[int]],
             variants: dict[str, str], step_budget: int | None = None) -> list[dict[str, Any]]:
    """An A/B subqueue's items (§23.10): every character and platform on the
    same seeds under both arms, so each arm plays the same maps, interleaved
    seed by seed (A then B) so both arms progress together. ``seeds`` maps
    (platform, character) to that pair's seeds. A variant's ``step_budget``
    is its arm's budget; else ``step_budget``, else the goal's for the port."""
    items = []
    depth = max((len(s) for s in seeds.values()), default=0)
    for n in range(depth):
        for platform in platforms:
            for name in characters:
                pair = seeds[(platform, name)]
                if n >= len(pair):
                    continue
                for arm in ARMS:
                    played = apply_variant(for_port(for_character(GOALS[goal], name), PORTS[platform]),
                                           variants[arm])
                    own = any(field == "step_budget" for field, _ in parse_variant(variants[arm]))
                    budget = played.step_budget if own else step_budget or played.step_budget
                    items.append({"goal": goal, "character": name, "platform": platform, "seed": pair[n],
                                  "step_budget": budget, "arm": arm, "variant": variants[arm]})
    return items


def median(values: list[float]) -> float | None:
    return statistics.median(values) if values else None


def ab_summary(results: list[dict[str, Any]], total: int) -> dict[str, Any]:
    deaths: dict[str, int] = {}
    for r in results:
        if r["outcome"] == "died":
            cause = r.get("cause") or "unknown"
            deaths[cause] = deaths.get(cause, 0) + 1
    outcomes: dict[str, int] = {}
    for r in results:
        outcomes[r["outcome"]] = outcomes.get(r["outcome"], 0) + 1
    return {"reached": sum(r["outcome"] == "reached" for r in results), "done": len(results), "total": total,
            "median_max_dlvl": median([r.get("max_dlvl") or 0 for r in results]),
            "median_clvl": median([r.get("clvl") or 0 for r in results]),
            "outcomes": dict(sorted(outcomes.items())),
            "deaths": dict(sorted(deaths.items(), key=lambda kv: (-kv[1], kv[0])))}


def ab_report(sub: dict[str, Any]) -> dict[str, Any]:
    """An A/B subqueue's comparison (§23.10): per arm and per character, the
    runs that reached the goal, median deepest level and character level,
    and deaths by cause; then the seeds both arms finished, paired: where
    only one reached the goal, and where one went deeper (deepest level,
    then character level)."""
    by_arm: dict[str, list[dict[str, Any]]] = {arm: [] for arm in ARMS}
    for r in sub["results"]:
        if r.get("arm") in by_arm:
            by_arm[r["arm"]].append(r)
    totals = {arm: sum(i.get("arm") == arm for i in sub["items"]) for arm in ARMS}
    arms = {arm: {"variant": (sub.get("ab") or {}).get(arm, ""), **ab_summary(by_arm[arm], totals[arm])}
            for arm in ARMS}
    characters: dict[str, dict[str, Any]] = {}
    for name in sorted({i["character"] for i in sub["items"]}):
        characters[name] = {}
        for arm in ARMS:
            mine = [r for r in by_arm[arm] if r["character"] == name]
            total = sum(i.get("arm") == arm and i["character"] == name for i in sub["items"])
            summary = ab_summary(mine, total)
            characters[name][arm] = {k: summary[k] for k in ("reached", "done", "total", "median_max_dlvl",
                                                             "median_clvl")}
    keyed = {arm: {(r["platform"], r["character"], r["seed"]): r for r in by_arm[arm]} for arm in ARMS}
    paired = {"pairs": 0, "only_a_reached": [], "only_b_reached": [], "a_deeper": [], "b_deeper": [],
              "same_depth": 0}
    for key in sorted(set(keyed["A"]) & set(keyed["B"])):
        a, b = keyed["A"][key], keyed["B"][key]
        label = f"{key[1]} {key[2]}" + (f" {key[0]}" if len({k[0] for k in keyed["A"]}) > 1 else "")
        paired["pairs"] += 1
        a_won, b_won = a["outcome"] == "reached", b["outcome"] == "reached"
        if a_won != b_won:
            paired["only_a_reached" if a_won else "only_b_reached"].append(label)
        depth_a = (a.get("max_dlvl") or 0, a.get("clvl") or 0)
        depth_b = (b.get("max_dlvl") or 0, b.get("clvl") or 0)
        if depth_a == depth_b:
            paired["same_depth"] += 1
        else:
            paired["a_deeper" if depth_a > depth_b else "b_deeper"].append(label)
    return {"arms": arms, "characters": characters, "paired": paired}


def format_ab(report: dict[str, Any]) -> str:
    """``ab_report`` as text for the terminal."""
    def num(value: float | None) -> str:
        return "-" if value is None else f"{value:g}"
    lines = []
    for arm, a in report["arms"].items():
        deaths = ", ".join(f"{cause} {n}" for cause, n in a["deaths"].items()) or "none"
        total = f" of {a['total']}" if a["total"] != a["done"] else ""
        lines.append(f"arm {arm} [{a['variant'] or 'as defined'}]: reached {a['reached']}/{a['done']}{total}"
                     f", median max DL {num(a['median_max_dlvl'])}, median clvl {num(a['median_clvl'])}; "
                     f"deaths: {deaths}")
    for name, arms in report["characters"].items():
        lines.append(f"  {name:22} " + "   ".join(
            f"{arm} {c['reached']}/{c['done']} DL {num(c['median_max_dlvl'])} clvl {num(c['median_clvl'])}"
            for arm, c in arms.items()))
    p = report["paired"]
    lines.append(f"paired seeds: {p['pairs']}; only A reached {len(p['only_a_reached'])}, only B reached "
                 f"{len(p['only_b_reached'])}; A deeper {len(p['a_deeper'])}, B deeper {len(p['b_deeper'])}, "
                 f"same {p['same_depth']}")
    for field, title in (("only_a_reached", "only A reached"), ("only_b_reached", "only B reached"),
                         ("a_deeper", "A deeper"), ("b_deeper", "B deeper")):
        if p[field]:
            lines.append(f"  {title}: {', '.join(p[field])}")
    return "\n".join(lines)


# -- the service --------------------------------------------------------------------

def proc_alive(pid: int, run_dir: str) -> bool:
    """``pid`` is still the run process for ``run_dir`` (not a reused pid).
    By the run id, which is unique: a run started before ``HOME`` moved
    (2026-11-01, var/playtest-queue to var/moria8) has the old path."""
    try:
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes().decode(errors="replace")
    except OSError:
        return False
    return f"/{Path(run_dir).name}\0" in cmdline + "\0"


class Service:
    def __init__(self, home: Path = HOME, config_path: Path = CONFIG) -> None:
        self.home = home
        self.config_path = config_path
        self.config = load_config(config_path)
        self.running_path = home / "running.json"
        # Runs in flight, across service restarts: run id -> job (with pid).
        self.running: dict[str, dict[str, Any]] = read_json(self.running_path) or {}
        # The build played before a restart, kept: a restart while the tree is
        # mid-edit must not snapshot that edit (2026-10-31: a service restart
        # played another agent's unfinished game change for an hour).
        previous = (read_json(home / "service.json") or {}).get("build")
        self.build_id: str | None = previous if previous and build_meta(previous, home) else None
        self.build_state: dict[str, Any] = {}
        self.last_fetch = 0.0
        self.last_sweep = 0.0
        self.drain_restarts: dict[str, list[float]] = {}   # character -> when drained_restart ended its runs
        self.stopping = False
        self.log_lines: list[str] = []
        self.backoff: dict[str, float] = {}   # platform (build/<platform>) -> time a stale build may be retried
        self.balrog = Balrog(home)
        self.campaigns = QualificationCampaigns(home)
        if self.config.get("qualification_enabled") and self.campaigns.state["active"]:
            self.balrog = self.campaigns.balrog()
        self.buildq = BuildQueue(home)
        built = (read_json(home / "service.json") or {}).get("build_queue_build")
        self.ci_build: str | None = built if built and build_meta(built, home) else None
        self.ci_state: dict[str, Any] = {}
        self.last_ci = 0.0
        self._lock = threading.RLock()
        self._wake = threading.Event()
        self.queue: Queue | None = None
        self.subs: dict[str, dict[str, Any]] = {}
        self.emu_fp: dict[str, Any] = worker_api.emu_fingerprints()
        self.remote_nodes: dict[str, dict[str, Any]] = {}
        self.expired_leases: dict[str, str] = {}
        self._last_progress: dict[str, dict[str, Any]] = {}
        self._last_running_flush = 0.0
        self.port_rates: dict[str, float] = {}
        self.worker_server: worker_api.WorkerAPIServer | None = None

    def port_rate(self, platform: str) -> float:
        """Estimated steps/s for ``platform`` (observed EWMA, else baseline)."""
        return max(1.0, self.port_rates.get(platform, PORT_BASELINE_STEPS_PER_S.get(platform, DEFAULT_PORT_STEPS_PER_S)))

    def note_port_rate(self, record: dict[str, Any]) -> None:
        """Update EWMA throughput for ``record['platform']`` from normal runs >= 30 s."""
        if record.get("outcome") not in ("reached", "died", "budget"):
            return
        platform = record.get("platform")
        wall_raw = record.get("active_wall_s")
        wall_s = float((record.get("wall_s") if wall_raw is None else wall_raw) or 0.0)
        if not platform or wall_s < 30.0:
            return
        resumed = record.get("resumed_from") or {}
        delta_steps = max(0, int(record.get("steps") or 0) - int(resumed.get("step") or 0))
        if delta_steps <= 0:
            return
        base = PORT_BASELINE_STEPS_PER_S.get(platform, DEFAULT_PORT_STEPS_PER_S)
        sample = max(max(1.0, 0.25 * base), min(min(500.0, 4.0 * base), delta_steps / wall_s))
        prev = self.port_rates.get(platform, base)
        self.port_rates[platform] = round(0.75 * prev + 0.25 * sample, 2)

    # -- bookkeeping

    def log(self, text: str) -> None:
        line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} {text}"
        print(line, flush=True)
        with self._lock:
            self.log_lines = (self.log_lines + [line])[-40:]

    def save_running(self) -> None:
        write_json(self.running_path, self.running)
        self._last_running_flush = time.time()

    def heartbeat(self) -> None:
        cutoff = time.time() - 300
        with self._lock:
            active_nodes = {(j.get("remote") or {}).get("node") for j in self.running.values()}
            self.remote_nodes = {
                name: info for name, info in self.remote_nodes.items()
                if info.get("last_seen", 0) >= cutoff or name in active_nodes
            }
            nodes = {
                name: {**info, "active": sum(1 for j in self.running.values()
                                             if (j.get("remote") or {}).get("node") == name)}
                for name, info in self.remote_nodes.items()
            }
        write_json(self.home / "service.json", {
            "pid": os.getpid(), "updated": now(), "config": self.config, "build": self.build_id,
            "build_state": self.build_state, "build_queue_build": self.ci_build, "build_queue_state": self.ci_state,
            "qualification": self.qualification_status(), "remote_workers": nodes, "log": self.log_lines})

    def qualification_status(self) -> dict[str, Any]:
        if not self.config.get("qualification_enabled"):
            return {}
        view = self.campaigns.view()
        if view.get("game"):
            view["build"] = with_bot(view["game"], self.home)
        view["enabled"] = True
        return view

    def refresh_qualification(self) -> None:
        if not self.config.get("qualification_enabled") or not self.ci_build:
            return
        ports = list(self.config.get("qualification_platforms") or self.config.get("build_platforms") or [])
        old = self.campaigns.state["active"]
        switched = self.campaigns.refresh(self.ci_build, ports, self.buildq.smoke_status(self.ci_build, ports),
            self.config.get("qualification_after_commit", ""),
            any(j["queue"] == "balrog" for j in self.running.values()))
        active = self.campaigns.state["active"]
        for run_id, job in list(self.running.items()):
            if (job["queue"] == "balrog" and (not active or job.get("campaign") != active)
                    and not job.get("cancelled")):
                self.stop_run(run_id)
        self.balrog = self.campaigns.balrog() or Balrog(self.home / "campaigns" / "pending")
        if old and old != active:
            self.log(f"qualification: archived {old}; only {self.ci_build} is eligible")
        if switched:
            self.log(f"qualification: pinned {self.campaigns.state['active']} for {len(ports) * len(CHARACTERS)} cells")

    def qualification_request(self) -> None:
        path = self.home / "qualification-request.json"
        request = read_json(path)
        if not request or not self.config.get("qualification_enabled"):
            return
        if request.get("supersede"):
            old = self.campaigns.state["active"]
            for run_id, job in list(self.running.items()):
                if old and job.get("campaign") == old:
                    self.stop_run(run_id)
            self.campaigns.supersede()
            self.balrog = Balrog(self.home / "campaigns" / "pending")
            self.log(f"qualification: superseded {old}; history retained")
        elif request.get("retry_target") in PORTS:
            if self.ci_build:
                self.buildq.retry_smoke(request["retry_target"], self.ci_build)
                self.buildq.save()
            self.campaigns.retry_target(request["retry_target"])
            if self.campaigns.state["active"]:
                self.balrog = self.campaigns.balrog()
        path.unlink()

    def block_qualification_target(self, platform: str, run_id: str, reason: str) -> None:
        self.campaigns.block(platform, run_id, reason)
        self.balrog = self.campaigns.balrog()
        for other_id, job in list(self.running.items()):
            if job.get("campaign") == self.campaigns.state["active"] and job["platform"] == platform:
                self.stop_run(other_id)
        self.log(f"Needs you: qualification {platform}: {reason}; inspect runs/{run_id}")

    # -- builds and origin

    def refresh_build(self, force: bool = False) -> None:
        """Fetch ``origin``; fast-forward and rebuild when the tree is clean and
        its commit is contained in ``origin/main`` (§23.4). Otherwise keep
        playing the current build and record that it is behind. A rebuild
        flag (``make playtest-queue-rebuild``) snapshots the tree as it stands."""
        if not force and time.time() - self.last_fetch < self.config["fetch_every_s"] \
                and not (self.home / "rebuild").exists():
            return
        self.last_fetch = time.time()
        remote, branch = self.config["remote"], self.config["branch"]
        upstream = f"{remote}/{branch}" if remote else branch
        state: dict[str, Any] = {"checked": now(), "upstream": upstream}
        # Paused while qualifying v2.1.0; uncomment to resume auto-fetching origin/main.
        # try:
        #     # A URL fetches without the user's SSH agent (a systemd unit has none)
        #     # into the same remote-tracking branch.
        #     source = self.config["fetch_url"] or remote
        #     git("fetch", "--quiet", source, f"+refs/heads/{branch}:refs/remotes/{upstream}", timeout=300)
        # except (RuntimeError, subprocess.TimeoutExpired) as exc:
        #     state["fetch_error"] = str(exc)
        if self.config.get("qualification_enabled"):
            # Committed upstream code is built separately; the working branch
            # may contain uncommitted bot tuning and is never fast-forwarded.
            try:
                state["head"] = git("rev-parse", upstream)
            except RuntimeError as exc:
                state["error"] = str(exc)
            state["playing"] = build_meta(self.ci_build, self.home) if self.ci_build else {}
            self.build_state = state
            return
        try:
            tree = tree_state()
            contained = subprocess.run(["git", "merge-base", "--is-ancestor", "HEAD", upstream],
                                       cwd=ROOT).returncode == 0
            behind = int(git("rev-list", "--count", f"HEAD..{upstream}"))
            ahead = int(git("rev-list", "--count", f"{upstream}..HEAD"))
            state.update({"head": tree["commit"], "dirty": tree["dirty"], "contained": contained,
                          "behind": behind, "ahead": ahead})
            if behind and contained:
                refused = fast_forward(upstream)
                if refused is None:
                    self.log(f"fast-forwarded to {upstream} ({behind} commits)")
                    state.update({"head": git("rev-parse", "HEAD"), "behind": 0})
                    tree = tree_state()
                elif state.get("ff_refused") != refused:
                    self.log(f"fast-forward to {upstream} refused: {refused}")
                state["ff_refused"] = refused
            current = build_meta(self.build_id, self.home) if self.build_id else {}
            # The Balrog queue's ports too: it plays this build when newest.
            ports = sorted(set(self.config["platforms"]) | set(self.config.get("balrog_platforms") or []))
            wanted = current.get("commit") != tree["commit"] or not set(ports) <= set(current.get("platforms", []))
            rebuild = (self.home / "rebuild").exists()   # make playtest-queue-rebuild
            if self.build_id is None or rebuild or (wanted and contained and not tree["dirty"]):
                source = "tree" if tree["dirty"] or rebuild else "commit"
                (self.home / "rebuild").unlink(missing_ok=True)
                self.log(f"building {tree['commit'][:12]} ({source}) for {', '.join(ports)}")
                self.build_id = with_bot(snapshot_build(ports, source, self.home), self.home)
                self.log(f"playing build {self.build_id}")
        except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
            state["error"] = str(exc)[-2000:]
            self.log(f"build check failed: {str(exc)[:300]}")
        meta = build_meta(self.build_id, self.home) if self.build_id else {}
        state["playing"] = meta
        state["stale_build"] = bool(meta) and meta.get("commit") != state.get("head")
        self.build_state = state

    def refresh_bot(self) -> None:
        """A new bot snapshot (``snapshot_bot``): the main and build queues'
        builds become their games with it, the build queue's coverage going
        on (the same game), and Balrog runs hand over at their next town
        visit as for a newer build (``newer_build``)."""
        with self._lock:
            build, ci = with_bot(self.build_id, self.home), with_bot(self.ci_build, self.home)
            if build != self.build_id:
                self.log(f"bot: main build {build}")
                self.build_id = build
            if ci != self.ci_build:
                self.log(f"bot: build queue plays {ci}, coverage goes on")
                self.buildq.carry(self.ci_build, ci)
                self.buildq.save()
                self.ci_build = ci

    def refresh_ci(self) -> None:
        """The build queue's build: HEAD's commit for every port in
        ``build_platforms``, snapshotted when HEAD moves the game (checked
        every ``fetch_every_s``; ``game_changed``: a commit of the bot or
        docs alone keeps the build and its coverage). The main queue's fetch
        and fast-forward, if any, move HEAD first. A failed build keeps the
        one before."""
        platforms = list(self.config.get("build_platforms") or [])
        if not platforms or time.time() - self.last_ci < self.config["fetch_every_s"]:
            return
        self.last_ci = time.time()
        state: dict[str, Any] = {"checked": now()}
        try:
            remote, branch = self.config["remote"], self.config["branch"]
            upstream = f"{remote}/{branch}" if remote else branch
            head = git("rev-parse", upstream if self.config.get("qualification_enabled") else "HEAD")
            def snapshot() -> str:
                if self.config.get("qualification_enabled"):
                    return snapshot_build(platforms, "commit", self.home, commit=head)
                return snapshot_build(platforms, "commit", self.home)
            state["head"] = head
            current = build_meta(self.ci_build, self.home) if self.ci_build else {}
            ported = set(platforms) <= set(current.get("platforms", []))
            if ported and current.get("commit") not in (None, head) and not game_changed(current["commit"], head):
                # The bot or docs alone: built, for the Balrog queue's newest
                # bot, while each port's coverage of the game goes on.
                self.log(f"build queue: {head[:12]} changes no game file: building it, coverage goes on")
                built = with_bot(snapshot(), self.home)
                with self._lock:
                    old = self.ci_build
                    self.ci_build = built
                    self.buildq.carry(old, self.ci_build)
                    self.buildq.save()
                state["game_unchanged"] = head
                self.log(f"build queue: playing build {self.ci_build}")
            elif current.get("commit") != head or not ported:
                self.log(f"build queue: building {head[:12]} for {', '.join(platforms)}")
                built = with_bot(snapshot(), self.home)
                with self._lock:
                    old = self.ci_build
                    self.ci_build = built
                    if current.get("commit") and not game_changed(current["commit"], head):
                        self.buildq.carry(old, self.ci_build)
                        self.buildq.save()
                self.log(f"build queue: playing build {self.ci_build}")
        except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
            state["error"] = str(exc)[-2000:]
            self.log(f"build queue: build failed: {str(exc)[:300]}")
        state["playing"] = build_meta(self.ci_build, self.home) if self.ci_build else {}
        self.ci_state = state

    # -- runs

    def free_slot(self) -> int:
        used = {job["slot"] for job in self.running.values() if not job.get("remote")}
        return next(n for n in range(len(used) + 1) if n not in used)

    def start(self, job: dict[str, Any]) -> None:
        """Start one run as its own process from its build snapshot."""
        build = self.home / "builds" / job["build"]
        run_dir = self.home / "runs" / job["id"]
        run_dir.mkdir(parents=True, exist_ok=True)
        job["slot"] = self.free_slot()
        write_json(run_dir / "job.json", job)
        env = dict(os.environ, PYTHONPATH=str(build / "playtest"), PYTHONDONTWRITEBYTECODE="1")
        env.pop("MORIA8_ISOLATED", None)
        log = (run_dir / "run.log").open("a")
        proc = subprocess.Popen([str(build / "tools" / "isolated.sh"), sys.executable, "-m", "moria_playtest.queue",
                                 "run", str(run_dir)], cwd=build, env=env, stdout=log, stderr=subprocess.STDOUT,
                                stdin=subprocess.DEVNULL, start_new_session=True)
        log.close()
        job["pid"] = proc.pid
        job["paused"] = False
        self.running[job["id"]] = job
        self.save_running()
        self.log(f"start {job['id']} ({job['queue']}, slot {job['slot']}, budget {job['step_budget']})")

    def new_job(self, queue: str, platform: str, character: str, goal: str, seed: int, budget: int,
                build_id: str, **extra: Any) -> dict[str, Any]:
        meta = build_meta(build_id, self.home)
        stamp = time.strftime("%Y%m%d-%H%M%S")
        # The arm too, and a suffix if still taken: an A/B pair shares its
        # character and seed, and both arms starting in the same second shared
        # one run directory and overwrote each other (ab1, 2026-11-01).
        arm = extra.get("arm")
        base = f"{stamp}-{queue}-{platform}-{character}-{seed}" + (f"-{arm}" if arm else "")
        run_id, n = base, 1
        while run_id in self.running or (self.home / "runs" / run_id).exists():
            n += 1
            run_id = f"{base}-{n}"
        return {"id": run_id, "queue": queue, "platform": platform, "character": character, "goal": goal,
                "seed": seed, "step_budget": budget, "build": build_id, "commit": meta.get("commit"),
                "dirty": meta.get("dirty", False), "started": now(), "epoch": self.config.get("epoch", ""), **extra}

    def reap(self, queue: Queue, subs: dict[str, dict[str, Any]], adopting: bool = False) -> None:
        """Collect finished runs. A run whose process is gone without a
        result died under the service (an error), or before this service
        started (abandoned: not counted)."""
        for run_id, job in list(self.running.items()):
            run_dir = self.home / "runs" / run_id
            record = read_json(run_dir / "result.json")
            remote = job.get("remote")
            if remote is not None:
                if record is None:
                    if adopting:
                        lease_s = int(remote.get("lease_s") or worker_api.DEFAULT_LEASE_S)
                        remote["lease_until"] = max(float(remote.get("lease_until") or 0), time.time() + max(180, lease_s))
                        self.save_running()
                        continue
                    if not remote.get("finished") and time.time() < float(remote.get("lease_until") or 0):
                        continue
                    if remote.get("lease_id"):
                        self.expired_leases[run_id] = str(remote["lease_id"])
                        if len(self.expired_leases) > 500:
                            del self.expired_leases[next(iter(self.expired_leases))]
                    if job.get("cancelled"):
                        outcome = "cancelled"
                        findings = []
                    elif remote.get("error"):
                        outcome = "error"
                        findings = [f"error: {remote['error']}"]
                    elif remote.get("released"):
                        outcome = "abandoned"
                        findings = []
                    elif remote.get("finished"):
                        outcome = "error"
                        findings = [f"error: remote run finished without a result (see {run_dir.name}/run.log)"]
                    else:
                        outcome = "abandoned"
                        findings = []
                    record = {**{k: job.get(k) for k in ("id", "queue", "platform", "character", "goal", "seed",
                                                         "step_budget", "build", "commit", "dirty", "started", "campaign")},
                              "outcome": outcome, "findings": findings, "ended": now(), "node": remote.get("node")}
                    write_json(run_dir / "result.json", record)
                elif remote.get("lease_id"):
                    self.expired_leases[run_id] = str(remote["lease_id"])
                    if len(self.expired_leases) > 500:
                        del self.expired_leases[next(iter(self.expired_leases))]
            elif record is None:
                if proc_alive(job["pid"], str(run_dir)):
                    continue
                time.sleep(0.2)
                record = read_json(run_dir / "result.json")
            if record is None:
                outcome = "cancelled" if job.get("cancelled") else "abandoned" if adopting else "error"
                findings = ([f"error: run process exited without a result (see {run_dir.name}/run.log)"]
                            if outcome == "error" else [])
                record = {**{k: job.get(k) for k in ("id", "queue", "platform", "character", "goal", "seed",
                                                     "step_budget", "build", "commit", "dirty", "started", "campaign")},
                          "outcome": outcome, "findings": findings, "ended": now()}
                write_json(run_dir / "result.json", record)
            if remote is not None and remote.get("node"):
                record.setdefault("node", remote["node"])
            self._last_progress.pop(run_id, None)
            del self.running[run_id]
            self.save_running()
            if job.get("campaign"):
                record["campaign"] = job["campaign"]
            if record["outcome"] == "stale":
                self.backoff[("build/" if job["queue"] == "build" else "") + job["platform"]] = time.time() + 60
            if job.get("suite"):
                record["suite"] = job["suite"]
            with (self.home / "runs.jsonl").open("a") as fh:
                fh.write(json.dumps(record, default=str) + "\n")
            try:
                records.insert(record, self.home)
            except (sqlite3.Error, OSError) as exc:   # runs.jsonl has it; the next start imports it
                self.log(f"queue.db insert failed for {run_id}: {exc}")
            self.log(f"end {run_id}: {record['outcome']} clvl {record.get('clvl')} "
                     f"max DL {record.get('max_dlvl')} steps {record.get('steps')}")
            try:
                kept = keep_victory(run_dir, self.home, record)
                if kept is not None:
                    self.log(f"victory screen kept: {kept.name}")
            except OSError as exc:   # the win stands without its picture
                self.log(f"victory screen not kept for {run_id}: {exc}")
            try:
                fight = keep_fight(run_dir, self.home, record)
                if fight is not None:
                    self.log(f"Balrog battle kept: {fight.name}")
            except Exception as exc:   # noqa: BLE001 - the run stands without its replay
                self.log(f"Balrog battle not kept for {run_id}: {exc}")
            if job["queue"] == "main":
                if job["goal"] == queue.goal and job.get("epoch", "") == queue.epoch:
                    queue.finish(record, self.config["retry_cap"], parallel=bool(job.get("parallel")))
                    queue.save()
                if job["goal"] == "deep" and record["outcome"] == "reached":
                    self.balrog_start(record)
                continue
            if job["queue"] == "build":
                self.buildq.finish(record)
                self.buildq.save()
                self.build_graduate(record)
                if self.config.get("qualification_enabled") and record["outcome"] in ("finding", "error"):
                    active = self.campaigns.state["active"]
                    job_build = job.get("build") or ""
                    job_game = job_build.split(BOT_MARK)[0]
                    same_game_active = bool(active and job_game == active)
                    if active and not same_game_active and job_build:
                        cand = self.campaigns.state.get("candidate") or {}
                        camp_commit = (self.campaigns.state.get("campaigns", {}).get(active) or {}).get("commit", "")
                        job_meta = build_meta(job_build, self.home) if camp_commit else {}
                        same_game_active = bool(
                            (cand.get("build") == job_build and cand.get("status") in ("pinned", "same game as pinned campaign"))
                            or (camp_commit and job_meta.get("commit") and not game_changed(camp_commit, job_meta["commit"]))
                        )
                    if active and same_game_active:
                        self.block_qualification_target(job["platform"], run_id, f"smoke {record['outcome']}")
                    else:
                        self.log(f"Needs you: smoke {job['platform']}: {record['outcome']}; inspect runs/{run_id}")
                continue
            if job["queue"] == "balrog":
                self.note_port_rate(record)
                if self.config.get("qualification_enabled"):
                    active = self.campaigns.state["active"]
                    if job.get("campaign") != active or job["build"].split(BOT_MARK)[0] != active:
                        self.log(f"qualification: retained old campaign result {run_id} without current credit")
                        continue
                if not self.balrog_checkpoint(record, job):
                    self.balrog.fell_short(record, job)
                self.balrog.finish(record)
                self.balrog.save()
                if self.config.get("qualification_enabled") and record["outcome"] in ("finding", "error"):
                    self.block_qualification_target(job["platform"], run_id, record["outcome"])
                continue
            sub = subs.get(job["queue"])
            if sub is None:
                continue
            if record["outcome"] in ("stale", "abandoned"):
                sub["requeue"] = sub.get("requeue", []) + [job["item"]]
            elif record["outcome"] != "cancelled":   # a cancelled run is no result
                sub["results"].append({**sub["items"][job["item"]],
                                       **{k: record.get(k) for k in ("id", "outcome", "steps", "clvl", "max_dlvl")},
                                       "cause": (record.get("death") or {}).get("cause"),
                                       "loops": sum(f.startswith("loop:") for f in record.get("findings") or [])})
            self.save_sub(sub)

    def sync_records(self) -> None:
        """Import runs.jsonl into queue.db when the database is missing or
        behind it (a first start, a lost database, failed inserts)."""
        log = self.home / "runs.jsonl"
        try:
            with log.open() as fh:
                lines = sum(1 for _ in fh)
        except OSError:
            return
        try:
            if records.count(self.home) < lines:
                self.log(f"queue.db: imported {records.import_jsonl(log, self.home)} records from runs.jsonl")
        except (sqlite3.Error, OSError) as exc:
            self.log(f"queue.db import failed: {exc}")

    def pause(self, run_id: str, paused: bool) -> None:
        job = self.running[run_id]
        flag = self.home / "runs" / run_id / "pause"
        if paused:
            flag.touch()
        else:
            flag.unlink(missing_ok=True)
        job["paused"] = paused
        self.save_running()
        self.log(f"{'pause' if paused else 'resume'} {run_id}")

    def restart_balrog(self) -> None:
        """``make playtest-queue-rebuild RESTART_BALROG=1``: once the new
        snapshot plays, every Balrog run on an older build ends (cancelled:
        no result, no fail on its start) and its combination goes on from
        its start in the new build. A stuck old bot otherwise played out its
        budget, and stopping runs a few at a time by hand cost the
        maintainer an evening (2026-11-09)."""
        flag = self.home / "restart-balrog"
        if not flag.exists() or (self.home / "rebuild").exists() or not self.build_id:
            return
        flag.unlink()
        old = [r for r, j in self.running.items()
               if j["queue"] == "balrog" and j["build"] != self.build_id and not j.get("cancelled")]
        self.log(f"balrog queue: restart {len(old)} runs on older builds in {self.build_id}")
        for run_id in old:
            self.stop_run(run_id)

    def enroll_balrog(self) -> None:
        """Apply an explicit enrollment request without rewriting live queue state from the CLI."""
        if self.config.get("qualification_enabled"):
            return   # enrollment is the pinned campaign's complete legal matrix
        path = self.home / "enroll-balrog"
        request = read_json(path)
        if request is None:
            return
        platforms, characters = request.get("platforms", []), request.get("characters", [])
        if (not platforms or not characters or any(p not in PORTS for p in platforms)
                or any(c not in CHARACTERS for c in characters)):
            self.log("balrog queue: invalid enrollment request")
            path.unlink()
            return
        added = sum(self.balrog.graduate(p, c, {"ended": now(), "level1": True, "manual": True})
                    for p in platforms for c in characters)
        self.balrog.save()
        path.unlink()
        self.log(f"balrog queue: explicitly enrolled {added} combinations")

    def stop_balrog(self) -> None:
        """``make playtest-queue-stop-balrog CHARACTERS=...``: end the named
        characters' live Balrog runs now (cancelled: no result). The
        maintainer freed the slots of a combination that had won twice while
        six of its games played on (2026-11-13). Names are "character" or
        "platform/character"."""
        flag = self.home / "stop-balrog"
        if not flag.exists():
            return
        names = set(read_json(flag) or [])
        flag.unlink()
        hit = [r for r, j in self.running.items()
               if j["queue"] == "balrog" and not j.get("cancelled")
               and ({j.get("character"), f"{j.get('platform')}/{j.get('character')}"} & names)]
        self.log(f"balrog queue: stop {len(hit)} runs of {', '.join(sorted(names))}")
        for run_id in hit:
            self.stop_run(run_id)

    def stop_stale_build(self) -> None:
        """End build-queue runs for disabled ports or superseded game builds.
        Otherwise a slow port's runs from an earlier commit hold every build
        worker and block newer builds from starting (2026-11-28: 14 cpm-c128
        runs from older commits held all 14 build slots for 30+ hours)."""
        active_ports = set(self.config.get("build_platforms") or [])
        ci_game = self.ci_build.split(BOT_MARK)[0] if self.ci_build else None
        ci_commit = (self.ci_state.get("playing") or {}).get("commit") or (
            build_meta(self.ci_build, self.home).get("commit") if self.ci_build else None
        )
        for run_id, job in list(self.running.items()):
            if job["queue"] != "build" or job.get("cancelled"):
                continue
            if job["platform"] not in active_ports:
                self.log(f"build queue: stop {run_id} ({job['platform']} disabled)")
                self.stop_run(run_id)
                continue
            if not ci_game or job["build"].split(BOT_MARK)[0] == ci_game:
                continue
            job_commit = job.get("commit") or build_meta(job["build"], self.home).get("commit")
            if job_commit and ci_commit and (job_commit == ci_commit or not game_changed(job_commit, ci_commit)):
                continue
            self.log(f"build queue: stop {run_id} (superseded by {self.ci_build})")
            self.stop_run(run_id)

    def drained_restart(self) -> None:
        """A Balrog run drained DRAIN_RESTART below the checkpoint it started
        from ends, and the character starts again from that checkpoint, its
        experience whole: restoring it costs hours of town trips and Restore
        Life Levels (maintainer, 2026-11-23: "just kill it and reload from
        snapshot so we aren't wasting time with it"; a clvl 40 Half-Elf
        Priest at 5.24M of its checkpoint's 6.63M). Only from a status the run
        wrote itself, and from the experience it first showed: a checkpoint's
        record is its maximum, and one saved drained (an Elf Ranger's 710,154
        of 800,130) restarted three times in ten minutes (same day)."""
        for run_id, job in list(self.running.items()):
            if job["queue"] != "balrog" or job.get("cancelled") or not (job.get("resume") or {}).get("xp"):
                continue
            status = next((read_json(p) for p in sorted((self.home / "runs" / run_id).glob("status-w*.json"))), None)
            if not status or (status.get("updated") or 0) <= (job.get("started") or 0) or status.get("xp") is None:
                continue
            xp = status["xp"]
            if job.get("first_xp") is None:
                job["first_xp"] = xp
                self.save_running()
                continue
            start = job["first_xp"]
            # Finish a live Balrog battle before judging lost training XP.
            if status.get("balrog_fight") and (status.get("dlvl") or 0) >= 50 and (status.get("hp") or 0) > 0:
                continue
            recent = [t for t in self.drain_restarts.get(job["character"], []) if t > time.time() - 3600]
            if xp < start * (1 - DRAIN_RESTART) and len(recent) < DRAIN_RESTARTS_PER_HOUR:
                self.drain_restarts[job["character"]] = [*recent, time.time()]
                self.log(f"balrog queue: {run_id} drained to {xp:,} of its checkpoint's {start:,}: "
                         f"it starts again from the checkpoint")
                self.stop_run(run_id)

    def balrog_focus(self) -> tuple[tuple[str, ...], int]:
        """(characters, shared slots) of the Balrog focus: those named
        (``balrog_characters``, ``balrog_focus_workers``) and, with
        ``balrog_focus_min_clvl``, every character not yet won whose start
        is at that level or higher, a shared slot each."""
        if self.config.get("qualification_enabled"):
            return (), 0
        named = tuple(self.config.get("balrog_characters") or ())
        share = int(self.config.get("balrog_focus_workers") or 0)
        least = int(self.config.get("balrog_focus_min_clvl") or 0)
        if not least:
            return named, share
        auto = tuple(sorted({item["character"] for item in self.balrog.state["items"].values()
                             if (item.get("start") or {}).get("clvl", 0) >= least and not item.get("won")}
                            - set(named)))
        return named + auto, share + len(auto)

    def balrog_yield(self) -> None:
        """One Balrog run per combination waiting over BALROG_SLICE_S for a
        slot, the longest playing first, yields at its next town visit
        (yield_due): it keeps a checkpoint and ends, as for a newer build,
        and the longest waiting plays next (Balrog.rank)."""
        if not self.balrog.ready():
            return
        t = time.time()
        balrog = {r: j for r, j in self.running.items() if j["queue"] == "balrog" and not j.get("cancelled")}
        for r, j in balrog.items():
            if not can_checkpoint(j["platform"]):
                (self.home / "runs" / r / YIELD).unlink(missing_ok=True)
        playing = {f"{j['platform']}/{j['character']}" for j in balrog.values()}
        if self.config.get("qualification_enabled"):
            def live_clvl(run_id: str, job: dict[str, Any]) -> int:
                base = int((job.get("resume") or {}).get("clvl") or 1)
                status = next((read_json(p) for p in sorted((self.home / "runs" / run_id).glob("status-w*.json"))), None)
                if status and (status.get("updated") or 0) > (job.get("started") or 0) and status.get("clvl"):
                    return max(base, int(status["clvl"]))
                return base

            by_platform: dict[str, list[tuple[int, float, str]]] = collections.defaultdict(list)
            flagged_by_platform: collections.Counter[str] = collections.Counter()
            for r, j in balrog.items():
                if not can_checkpoint(j["platform"]):
                    continue
                clvl = live_clvl(r, j)
                yield_path = self.home / "runs" / r / YIELD
                if clvl >= QUALIFICATION_FINISH_CLVL:
                    yield_path.unlink(missing_ok=True)
                    continue
                if yield_path.exists():
                    flagged_by_platform[j["platform"]] += 1
                elif t - j["started"] > FOCUS_YIELD_MIN_S:
                    by_platform[j["platform"]].append((clvl, j["started"], r))
            for platform, candidates in by_platform.items():
                wait_levels = sorted(
                    (self.balrog.start_level(k) for k in self.balrog.state["order"]
                     if k not in playing
                     and self.balrog.state["items"][k]["platform"] == platform
                     and not self.balrog.state["items"][k].get("won")
                     and not self.balrog.state["items"][k].get("blocked")),
                    reverse=True,
                )
                wait_levels = wait_levels[flagged_by_platform[platform]:]
                candidates.sort()
                for (run_clvl, _, run_id), wait_clvl in zip(candidates, wait_levels):
                    if wait_clvl <= run_clvl:
                        break
                    (self.home / "runs" / run_id).mkdir(parents=True, exist_ok=True)
                    (self.home / "runs" / run_id / YIELD).touch()
                    self.log(f"balrog queue: {run_id} (clvl {run_clvl}) yields in town "
                             f"for waiting clvl {wait_clvl} on {platform}")
            return
        waiting = [k for k in self.balrog.state["order"] if k not in playing
                   and not self.balrog.state["items"][k].get("won")
                   and not self.balrog.state["items"][k].get("blocked")
                   and t - self.balrog.waiting_since(k) > BALROG_SLICE_S]
        flagged = [r for r in balrog if (self.home / "runs" / r / YIELD).exists()]
        due = sorted((j["started"], r) for r, j in balrog.items()
                     if r not in flagged and can_checkpoint(j["platform"])
                     and t - j["started"] > BALROG_SLICE_S)
        # A shared focus short of its slots does not wait out the slice: the
        # longest-playing other games yield for it at once (maintainer,
        # 2026-11-21: "give the higher level characters priority"; the focus
        # set at 15:57 found every slot taken by games 20 minutes old).
        focus, share = self.balrog_focus()
        if focus and share:
            focused = sum(1 for j in balrog.values() if j["character"] in focus)
            # Not between two of a focus character's own games, and not a
            # game just begun: a clvl 32 Half-Elf Warrior's games ended in
            # town 7 seconds after each start, as focus games ended and
            # restarted around it, and its checkpoint stood 28 hours (C64
            # Balrog, 2026-11-23).
            short = [k for k in self.balrog.state["order"] if k not in playing
                     and self.balrog.state["items"][k]["character"] in focus
                     and not self.balrog.state["items"][k].get("won")
                     and t - self.balrog.waiting_since(k) > FOCUS_WAIT_S][:max(0, share - focused)]
            if short:
                waiting = sorted(set(waiting) | set(short))
                due = sorted((j["started"], r) for r, j in balrog.items()
                             if r not in flagged and j["character"] not in focus
                             and can_checkpoint(j["platform"])
                             and t - j["started"] > FOCUS_YIELD_MIN_S)
        for _, run_id in due[:max(0, len(waiting) - len(flagged))]:
            (self.home / "runs" / run_id).mkdir(parents=True, exist_ok=True)
            (self.home / "runs" / run_id / YIELD).touch()
            self.log(f"balrog queue: {run_id} yields in town ({len(waiting)} waiting over "
                     f"{BALROG_SLICE_S // 3600} hours)")

    def stop_run(self, run_id: str) -> None:
        """End a run now (a cancelled subqueue): its whole process group."""
        job = self.running[run_id]
        job["cancelled"] = True   # reap records "cancelled", not an error
        self.save_running()
        (self.home / "runs" / run_id / "pause").unlink(missing_ok=True)
        if job.get("remote"):
            return   # delivered to the remote worker on its next heartbeat
        try:
            os.killpg(job["pid"], signal.SIGTERM)
        except OSError:
            pass

    # -- subqueues

    def load_subs(self) -> dict[str, dict[str, Any]]:
        subs = {}
        for path in sorted((self.home / "subqueues").glob("*.json")):
            sub = read_json(path)
            if not sub or sub.get("done"):
                continue
            cancel = path.with_suffix(".cancel")
            characters = (read_json(cancel) or []) if cancel.exists() else []
            if characters and not sub.get("cancelled"):
                sub["dropped"] = sorted(set(sub.get("dropped", [])) | set(characters))
                for run_id, job in self.running.items():
                    if job["queue"] == sub["name"] and job["character"] in characters:
                        self.stop_run(run_id)
                self.save_sub(sub)
                cancel.unlink()
                self.log(f"cancel subqueue {sub['name']} for {', '.join(characters)}")
            elif cancel.exists() and not sub.get("cancelled"):
                sub["cancelled"] = True
                for run_id, job in self.running.items():
                    if job["queue"] == sub["name"]:
                        self.stop_run(run_id)
                self.log(f"cancel subqueue {sub['name']}")
            subs[sub["name"]] = sub
        return subs

    def save_sub(self, sub: dict[str, Any]) -> None:
        write_json(self.home / "subqueues" / f"{sub['name']}.json", sub)

    def sub_pending(self, sub: dict[str, Any]) -> int:
        if sub.get("cancelled"):
            return 0
        dropped = set(sub.get("dropped", []))
        indices = list(range(sub["next"], len(sub["items"]))) + sub.get("requeue", [])
        return sum(sub["items"][i]["character"] not in dropped for i in indices)

    def next_sub_item(self, sub: dict[str, Any]) -> int:
        """The next item to play, skipping characters a partial cancel dropped
        (only called while ``sub_pending``)."""
        dropped = set(sub.get("dropped", []))
        while sub.get("requeue"):
            index = sub["requeue"].pop(0)
            if sub["items"][index]["character"] not in dropped:
                return index
        while sub["items"][sub["next"]]["character"] in dropped:
            sub["next"] += 1
        sub["next"] += 1
        return sub["next"] - 1

    def finish_subs(self, subs: dict[str, dict[str, Any]]) -> None:
        for sub in subs.values():
            in_flight = any(job["queue"] == sub["name"] for job in self.running.values())
            if not in_flight and (sub.get("cancelled") or self.sub_pending(sub) == 0):
                sub["done"] = True
                sub["finished"] = now()
                sub["report"] = subqueue_report(sub)
                if sub.get("ab"):
                    sub["ab_report"] = ab_report(sub)
                self.save_sub(sub)
                self.log(f"subqueue {sub['name']} {'cancelled' if sub.get('cancelled') else 'drained'}: "
                         f"{json.dumps(sub['report'])}")

    def balrog_start(self, record: dict[str, Any]) -> None:
        """Keep an M7 success's last snapshot, taken at clvl 25 with the whole
        brain beside it, as its combination's Balrog start (§23.9). Runs
        keep snapshots for ``retention_days``; a start is kept while used."""
        if self.config.get("qualification_enabled"):
            return
        from .session import brain_pickle_path
        from .graduate import BRAIN
        if not self.balrog_takes(record["platform"]):
            return
        saved_game = self.home / "runs" / record["id"] / "graduate"
        if (saved_game / BRAIN).with_suffix(".brain.pickle").exists():
            dest = self.home / "balrog" / record["id"]
            shutil.copytree(saved_game, dest, dirs_exist_ok=True)
            saved = read_json((dest / BRAIN).with_suffix(".brain.json")) or {}
            self.balrog.set_start(record, {"run": record["id"], "build": record["build"], "save": str(dest),
                                           "step": saved.get("step", 0), "dlvl": saved.get("dlvl", 0),
                                           "set": now()})
            self.balrog.save()
            self.log(f"balrog queue: {record['character']} starts from its saved game (run {record['id']})")
            return
        if PORTS[record["platform"]].graduate_save:
            self.log(f"balrog queue: {record['character']} left no saved game (run {record['id']}): no start")
            return
        snaps = [p for p in (self.home / "runs" / record["id"]).glob("w*/snapshots/*.vsf")
                 if brain_pickle_path(p).exists()]
        if not snaps:
            return   # a build from before brains were saved: it plays from the start
        source = max(snaps, key=lambda p: p.stat().st_mtime)
        dest = self.home / "balrog" / record["id"]
        dest.mkdir(parents=True, exist_ok=True)
        for side in source.parent.glob(f"{source.stem}.*"):
            shutil.copy2(side, dest / side.name)
        saved = read_json(source.with_suffix(".brain.json")) or {}
        self.balrog.set_start(record, {"run": record["id"], "build": record["build"],
                                       "snapshot": str(dest / source.name), "step": saved.get("step", 0),
                                       "dlvl": saved.get("dlvl", 0), "set": now()})
        self.balrog.save()
        self.log(f"balrog queue: {record['character']} starts from {source.name} (run {record['id']})")

    def balrog_checkpoint(self, record: dict[str, Any], job: dict[str, Any]) -> bool:
        """Promote a recovery checkpoint, or retain a rotating copy's own town
        checkpoint without replacing a better global start. Each retained
        handover is consumed once by start_balrog, including after a restart."""
        root = self.home / "runs" / record["id"] / CHECKPOINTS
        events = self.home / "runs" / record["id"] / "events.jsonl"
        event_text = events.read_text(errors="replace") if events.exists() else ""
        handed_over = '"kind": "rotate"' in event_text
        rotate_step = None
        for line in event_text.splitlines() if handed_over else ():
            try:
                event = json.loads(line)
            except json.JSONDecodeError:
                continue
            if event.get("kind") == "rotate" and isinstance(event.get("step"), int):
                rotate_step = max(rotate_step or 0, event["step"])
        found = []
        for ckpt in root.glob("clvl*"):
            state = read_json(ckpt / "checkpoint.json") or {}
            if state.get("clvl") and list(ckpt.glob("*.brain.pickle")):
                found.append((int(state["clvl"]), state.get("xp") or 0, state.get("ac") or 0, ckpt, state))
        if not found:
            return False
        clvl, _, _, ckpt, state = max(
            found,
            key=lambda f: (f[0], f[1], f[4].get("step", 0), f[2])
            if handed_over
            else (f[0], f[1], f[2], f[4].get("step", 0)),
        )
        name = f"{record['id']}-{ckpt.name}"
        dest = self.home / "balrog" / name
        start: dict[str, Any] = {"run": name, "build": job["build"], "step": state.get("step", 0),
                                 "dlvl": state.get("dlvl", 0), "clvl": clvl, "set": now()}
        for key in ("ac", "base_ac", "xp", "periodic"):
            if state.get(key) is not None:
                start[key] = state[key]
        if state.get("snapshot"):
            start["snapshot"] = str(dest / state["snapshot"])
        else:
            start["save"] = str(dest)
        item = self.balrog.state["items"].get(f"{record['platform']}/{record['character']}")
        resume = job.get("resume") or {}
        resume_level = resume.get("clvl") or 0
        own_handover = (item is not None and not item.get("won")
                        and record["outcome"] == "budget" and rotate_step is not None
                        and state.get("dlvl") == 0 and start["step"] >= rotate_step
                        and clvl >= ((item.get("start") or {}).get("clvl") or 0)
                        and (clvl > resume_level or (clvl == resume_level
                             and (start.get("xp") or 0) >= (resume.get("xp") or 0))))
        promoted = self.balrog.checkpoint(record, job, start, handed_over)
        if not promoted and not own_handover:
            return False
        shutil.copytree(ckpt, dest, dirs_exist_ok=True)
        if own_handover:
            assert item is not None
            item.setdefault("handover_starts", []).append({
                **start, "checkpoint": True, "graduate": resume.get("graduate") or resume.get("run"),
                "restores": (resume.get("restores") or 0) + (resume.get("fails") or 0) + 1})
            self.log(f"balrog queue: {record['character']} keeps its own town handover from {record['id']}")
        if promoted:
            self.log(f"balrog queue: {record['character']} goes on from its {ckpt.name} checkpoint (run {record['id']}, "
                     f"{start['restores']} restores)")
        return True

    def balrog_takes(self, platform: str) -> bool:
        ports = self.config.get("balrog_platforms") or []
        return not ports or platform in ports

    def graduate(self, queue: Queue) -> None:
        """Every combination with an M7 success joins the Balrog queue (on
        ``balrog_platforms`` alone, when set); the build queue's clvl 10
        runs join theirs as they reach it (``build_graduate``)."""
        if self.config.get("qualification_enabled") or queue.goal != "deep":
            return
        for platform, entry in queue.state["platforms"].items():
            if not self.balrog_takes(platform):
                continue
            for combo, item in entry["items"].items():
                if item["success"] and self.balrog.graduate(platform, combo, {**item["success"],
                                                                              "epoch": queue.epoch}):
                    self.balrog.save()
                    self.log(f"balrog queue: {combo} on {platform} joins (M7 run {item['success']['run']})")

    def build_graduate(self, record: dict[str, Any]) -> None:
        """A build-queue run that reached its goal (clvl 10): its combination
        joins the Balrog queue from level 1, on ``balrog_platforms`` when set,
        unless it is in already (maintainer, 2026-11-15: the Balrog queue is
        filled by the build queue as each platform/race/class reaches the
        level 10 bar, not every combination at once)."""
        if self.config.get("qualification_enabled"):
            return
        platform, combo = record.get("platform"), record.get("character")
        if record.get("outcome") != "reached" or not platform or not combo or not self.balrog_takes(platform):
            return
        if self.balrog.graduate(platform, combo, {"run": record.get("id"), "ended": now(), "level1": True,
                                                  "build": record.get("build")}):
            self.balrog.save()
            self.log(f"balrog queue: {combo} on {platform} joins, from level 1 (build-queue run {record.get('id')})")

    # -- scheduling

    def schedule(self, queue: Queue, subs: dict[str, dict[str, Any]]) -> None:
        """Workers (§23.4, §23.5): subqueues borrow from the main queue's
        budget; the main queue shrinks toward one worker per active platform
        by pausing its newest runs, and resumes them as subqueues drain."""
        config = self.config
        platforms = list(config["platforms"])
        total = int(config["workers"])
        minimum = int(config["min_per_platform"]) * len(platforms)
        if config.get("paused"):
            for run_id, job in self.running.items():
                if not job["paused"]:
                    self.pause(run_id, True)
            return
        for run_id, job in list(self.running.items()):
            if job["queue"] != "main" and job["paused"]:
                self.pause(run_id, False)
        focus, share = self.balrog_focus()
        shared = share > 0
        if focus:
            # The main queue's runs and other characters' Balrog games end
            # (theirs play beside the focus when it has a share):
            # their workers are the focus's. The build queue and subqueues
            # play beside it: an A/B subqueue's 64 games were all stopped
            # within five seconds of starting (2026-11-10).
            for run_id, job in list(self.running.items()):
                if not job.get("cancelled") and (job["queue"] == "main" or (
                        job["queue"] == "balrog" and job["character"] not in focus and not shared)):
                    self.log(f"focus on {', '.join(focus)}: stop {run_id}")
                    self.stop_run(run_id)
            platforms, minimum = [], 0
        # Remote leased runs supply their own compute; keep ``workers`` for local slots.
        local = {r: j for r, j in self.running.items() if not j.get("remote")}
        main = [r for r, j in local.items() if j["queue"] == "main"]
        main_active = [r for r in main if not local[r]["paused"]]
        main_paused = sorted((r for r in main if local[r]["paused"]),
                             key=lambda r: local[r]["started"])
        sub_running = sum(1 for j in local.values() if j["queue"] != "main")
        # The Balrog queue's workers come out of the total, as a subqueue's do.
        balrog_running = sum(1 for j in local.values() if j["queue"] == "balrog")
        balrog_pending = 0
        main_backoff = max((t for p, t in self.backoff.items() if not p.startswith("build/")), default=0)
        qualified = self.config.get("qualification_enabled")
        if qualified:
            main_backoff = 0   # stale targets back off independently in start_balrog
        if self.balrog.ready() and (self.build_id or (qualified and self.campaigns.state["active"])) and main_backoff < time.time():
            pool = config["qualification_workers"] if qualified else config["balrog_workers"]
            balrog_pending = max(0, int(pool) - balrog_running)
        # The build queue: build_per_port runs of each port, out of the total as
        # the Balrog queue's are, never more than its coverage has left.
        build_ready = self.build_ready(config)
        pending = sum(self.sub_pending(sub) for sub in subs.values()) + balrog_pending + len(build_ready)
        target = max(minimum, total - sub_running - pending)
        if len(main_active) > target:
            for run_id in sorted(main_active, key=lambda r: local[r]["started"])[target:]:
                self.pause(run_id, True)
            main_active = main_active[:target]
        while len(main_active) < target and main_paused:
            run_id = main_paused.pop(0)
            self.pause(run_id, False)
            main_active.append(run_id)
        active = sum(1 for j in local.values() if not j["paused"])
        while active < total:
            per_platform = {p: sum(1 for r in main_active if self.running[r]["platform"] == p) for p in platforms}
            only = config.get("main_characters") or ()
            ready = [p for p in platforms if queue.head(p, only) is not None and self.backoff.get(p, 0) < time.time()]
            ready.sort(key=lambda p: per_platform[p])
            if ready and len(main_active) < minimum and self.build_id:
                run_id = self.start_main(queue, ready[0])
            elif build_ready:
                self.start_build(build_ready.pop(0))
                pending -= 1
                active += 1
                continue
            elif balrog_pending:
                if not self.start_balrog():   # no graduate can play: the main queue keeps the workers
                    pending -= balrog_pending
                    balrog_pending = 0
                    continue
                balrog_pending -= 1
                pending -= 1
                active += 1
                continue
            elif pending:
                sub = next(s for s in subs.values() if self.sub_pending(s))
                index = self.next_sub_item(sub)
                item = sub["items"][index]
                job = self.new_job(sub["name"], item["platform"], item["character"], item["goal"], item["seed"],
                                   item["step_budget"], sub["build"], item=index, suite=item.get("suite"),
                                   **{k: item[k] for k in ("variant", "arm") if item.get(k) is not None})
                self.save_sub(sub)
                self.start(job)
                pending -= 1
                active += 1
                continue
            elif ready and len(main_active) < target and self.build_id:
                run_id = self.start_main(queue, ready[0])
            else:
                break
            main_active.append(run_id)
            active += 1

    def newest_build(self, platform: str) -> str | None:
        """The newest build with ``platform``: the main queue's or the build
        queue's (HEAD's commit), by when it was made."""
        builds = [(build_meta(b, self.home), b) for b in (self.build_id, self.ci_build) if b]
        made = [(build_order(meta), b) for meta, b in builds if platform in meta.get("platforms", [])]
        return max(made)[1] if made else None

    def register_remote(self, job: dict[str, Any], remote: dict[str, Any]) -> dict[str, Any]:
        """Record a leased remote job in ``running.json`` without spawning locally."""
        run_dir = self.home / "runs" / job["id"]
        run_dir.mkdir(parents=True, exist_ok=True)
        job["slot"] = int(remote.get("slot", 0))
        job["paused"] = False
        job["remote"] = dict(remote)
        write_json(run_dir / "job.json", job)
        self.running[job["id"]] = job
        self.save_running()
        self.log(f"lease {job['id']} -> {remote.get('node')} ({job['queue']}, slot {job['slot']}, budget {job['step_budget']})")
        return job

    def start_balrog(self, *, allowed_platforms: Collection[str] | None = None,
                     worker_fp: dict[str, Any] | None = None,
                     remote: dict[str, Any] | None = None) -> dict[str, Any] | None:
        """The next graduate plays the newest build (maintainer, 2026-11-06):
        from its start when that start's save loads there, else a new
        character from level 1, the start retired. Its checkpoints at each
        new level become its starts (§23.9). None when nothing can play."""
        playing = collections.Counter(f"{job['platform']}/{job['character']}" for job in self.running.values()
                                      if job["queue"] == "balrog")
        copies = max(1, int(self.config.get("balrog_copies") or 1))
        campaign = self.campaigns.state["active"] if self.config.get("qualification_enabled") else None
        if self.config.get("qualification_enabled") and campaign is None:
            return None
        focus, share = self.balrog_focus()
        focused = sum(1 for job in self.running.values() if job["queue"] == "balrog" and job["character"] in focus)
        item = None
        full = {k for k, n in playing.items() if n >= copies}
        allowed = set(allowed_platforms) if allowed_platforms is not None else None

        def remote_compat(key: str) -> bool:
            if allowed is None:
                return True
            entry = self.balrog.state["items"][key]
            plat = entry["platform"]
            if plat not in allowed:
                return False
            if (entry.get("start") or entry.get("handover_starts")) and not worker_api.checkpoint_compatible(plat, self.emu_fp, worker_fp):
                return False
            return True

        busy = set(full)
        if allowed is not None:
            busy |= {k for k in self.balrog.state["items"] if not remote_compat(k)}
        if campaign:
            per_target = collections.Counter(j["platform"] for j in self.running.values() if j["queue"] == "balrog")
            unwon: collections.Counter[str] = collections.Counter()
            oldest: dict[str, float] = {}
            now_t = time.time()
            for k, i in self.balrog.state["items"].items():
                if i.get("won") or i.get("blocked"):
                    continue
                p = i["platform"]
                unwon[p] += 1
                if k not in busy and self.backoff.get(p, 0) < now_t:
                    ws = self.balrog.waiting_since(k)
                    if p not in oldest or ws < oldest[p]:
                        oldest[p] = ws
            if not oldest:
                return None
            target = min(oldest, key=lambda p: (
                0 if per_target[p] == 0 else 1,
                (per_target[p] + 1) / (max(unwon[p], 1) / self.port_rate(p)),
                oldest[p],
                p,
            ))
            item = self.balrog.take(busy, full=busy, platforms=[target], highest_first=True)
        elif not (focus and share and focused >= share):
            item = self.balrog.take(busy, focus, full=busy,
                                    platforms=allowed if allowed is not None else ())
        if item is None and focus and share:
            # The focus has its share (or every copy plays): everyone else's
            # turn, one game each before a second.
            item = self.balrog.take(set(playing) | busy, exclude=focus, full=busy,
                                    platforms=allowed if allowed is not None else ())
        if item is None:
            return None
        build = with_bot(campaign, self.home) if campaign else self.newest_build(item["platform"])
        if build is None:
            return None
        start = item.get("start")
        if campaign and start and start.get("build", "").split(BOT_MARK)[0] != campaign:
            self.balrog.retire_start(item)
            start = None
        for_level = (start or {}).get("clvl") or 0
        while item.get("handover_starts"):
            candidate = item["handover_starts"].pop(0)
            if campaign and candidate.get("build", "").split(BOT_MARK)[0] != campaign:
                continue
            if ((candidate.get("clvl") or 0) >= for_level and not self.balrog.doomed(candidate)
                    and start_loads(candidate, build, item["platform"], self.home)):
                start = candidate
                break
        if start and not start_loads(start, build, item["platform"], self.home):
            self.log(f"balrog queue: {item['character']}'s start (run {start.get('run')}, build "
                     f"{start.get('build')}) does not load in {build}: a new character from level 1")
            self.balrog.retire_start(item)
            start = None
        if start and self.balrog.doomed(start):
            self.log(f"balrog queue: {item['character']}'s start (run {start.get('run')}) died within "
                     f"{DOOMED_STEPS} steps {start['quick_deaths']} times in a row: a new character from level 1")
            self.balrog.retire_start(item)
            start = None
        seed = random.SystemRandom().randrange(1, 2**31)
        budget = int(self.config["balrog_budget"])
        if start and start.get("checkpoint"):
            budget += int(start.get("step", 0))   # a checkpoint's run: counted from its start
        job = self.new_job("balrog", item["platform"], item["character"], "balrog", seed, budget, build,
                           **({"resume": {**start, "build": build}} if start else {}),
                           **({"campaign": campaign} if campaign else {}))
        self.balrog.save()
        if remote is not None:
            return self.register_remote(job, remote)
        self.start(job)
        return job

    def build_ready(self, config: dict[str, Any]) -> list[str]:
        """The build queue's runs to start now, a port once per run: up to
        ``build_per_port`` of each, or with ``build_workers`` the free slots
        of that pool: one to each port with coverage left and none playing,
        then each to the port with the most combinations left per run it
        plays (the slow ports are the ones left); never more than a port's
        coverage has left. Qualification candidates prioritize targets still
        missing a smoke pass."""
        ports = config.get("build_platforms") or []
        playing = collections.Counter(j["platform"] for j in self.running.values() if j["queue"] == "build")
        if not self.ci_build:
            return []
        left = {p: self.buildq.remaining(p, self.ci_build) for p in ports
                if self.backoff.get(f"build/{p}", 0) < time.time()}
        qual_ports = list(config.get("qualification_platforms") or ports)
        smoke = self.buildq.smoke_status(self.ci_build, qual_ports)["targets"] if config.get("qualification_enabled") else {}
        if smoke:
            dirty = False
            for p in list(left):
                if (left[p] == 0 and playing[p] == 0 and p in smoke
                        and not smoke[p]["ready"] and not smoke[p]["failures"]):
                    action = self.buildq.requeue_unreached_smoke(p, self.ci_build)
                    if action == "requeued":
                        left[p] = self.buildq.remaining(p, self.ci_build)
                        dirty = True
                    elif action == "exhausted":
                        self.log(f"Needs you: smoke {p}: 0 reached after {self.buildq.UNREACHED_SMOKE_RETRY_CAP} retries")
                        dirty = True
            if dirty:
                self.buildq.save()
        pool = int(config.get("build_workers") or 0)
        if pool <= 0:
            per_port = max(1, int(config.get("build_per_port", 1)))
            return [p for p, n in left.items() for _ in range(min(per_port - playing[p], n))]
        ready: list[str] = []
        for _ in range(pool - sum(playing[p] for p in ports)):
            open_ports = [p for p in left if left[p] > 0]
            if not open_ports:
                break
            port = max(open_ports, key=lambda p: (p in smoke and not smoke[p]["ready"] and not smoke[p]["failures"],
                                                  playing[p] == 0, left[p] / (playing[p] + 1)))
            ready.append(port)
            left[port] -= 1
            playing[port] += 1
        return ready

    def start_build(self, platform: str) -> None:
        """The build queue's next combination on ``platform``, at the goal's
        own budget for the port."""
        assert self.ci_build is not None
        goal = str(self.config.get("build_goal") or "clvl10")
        combo = self.buildq.take(platform, self.ci_build)
        assert combo is not None   # build_ready asked pending
        self.buildq.save()
        seed = random.SystemRandom().randrange(1, 2**31)
        budget = for_port(GOALS[goal], PORTS[platform]).step_budget
        self.start(self.new_job("build", platform, combo, goal, seed, budget, self.ci_build, variant=BUILD_VARIANT))

    def start_main(self, queue: Queue, platform: str) -> str:
        assert self.build_id is not None
        playing = collections.Counter(job["character"] for job in self.running.values()
                                      if job["queue"] == "main" and job["platform"] == platform)
        only = self.config.get("main_characters") or ()
        parallel = queue.parallel_pick(platform, playing, int(self.config.get("parallel_cap", PARALLEL_CAP)), only)
        combo = parallel or queue.head(platform, only)
        assert combo is not None
        seed = random.SystemRandom().randrange(1, 2**31)
        job = self.new_job("main", platform, combo, queue.goal, seed, queue.budget(self.config), self.build_id,
                           **({"parallel": True} if parallel else {}))
        if not parallel:
            queue.take(platform, job["id"], combo)
        queue.save()
        self.start(job)
        return job["id"]

    # -- remote worker leases

    def _remote_lease(self, job: dict[str, Any], node: str, slot: int, lease_id: str, lease_s: int) -> dict[str, Any]:
        sanitized, ckpt_id, ckpt_snap = worker_api.sanitize_job_for_remote(job)
        meta_path = self.home / "builds" / job["build"] / "build.json"
        try:
            build_mtime = meta_path.stat().st_mtime if meta_path.is_file() else 0.0
        except OSError:
            build_mtime = 0.0
        return {
            "run_id": job["id"],
            "lease_id": lease_id,
            "lease_s": lease_s,
            "job": sanitized,
            "build_id": job["build"],
            "build_mtime": build_mtime,
            "checkpoint_id": ckpt_id,
            "checkpoint_snapshot": ckpt_snap,
            "node": node,
            "slot": slot,
        }

    def claim_remote(self, node: str, slot: int, ports: list[str], fingerprints: dict[str, Any],
                     lease_s: int = worker_api.DEFAULT_LEASE_S) -> dict[str, Any] | None:
        """Lease one eligible job to a transient remote worker node."""
        with self._lock:
            now_t = time.time()
            self.remote_nodes[node] = {"last_seen": now_t, "ports": list(ports), "fingerprints": dict(fingerprints)}
            if self.stopping or self.config.get("paused") or not ports:
                return None
            allowed = set(ports)
            lease_id = secrets.token_hex(16)
            remote_meta = {
                "node": node,
                "slot": slot,
                "lease_id": lease_id,
                "lease_s": lease_s,
                "lease_until": now_t + lease_s,
                "last_seen": now_t,
                "finished": False,
            }
            # 1. Pending subqueues matching the worker's ports.
            for sub in self.subs.values():
                if not self.sub_pending(sub):
                    continue
                dropped = set(sub.get("dropped", []))
                candidate = None
                for pos, idx in enumerate(sub.get("requeue", [])):
                    item = sub["items"][idx]
                    if item["character"] not in dropped and item["platform"] in allowed:
                        candidate = ("requeue", pos, idx)
                        break
                if candidate is None:
                    for idx in range(sub["next"], len(sub["items"])):
                        item = sub["items"][idx]
                        if item["character"] not in dropped and item["platform"] in allowed:
                            candidate = ("next", idx, idx)
                            break
                if candidate is None:
                    continue
                kind, pos, idx = candidate
                if kind == "requeue":
                    sub["requeue"].pop(pos)
                elif idx == sub["next"]:
                    sub["next"] += 1
                else:
                    # Preserve skipped items via requeue so order is not lost.
                    sub.setdefault("requeue", []).extend(
                        i for i in range(sub["next"], idx) if sub["items"][i]["character"] not in dropped
                    )
                    sub["next"] = idx + 1
                item = sub["items"][idx]
                job = self.new_job(sub["name"], item["platform"], item["character"], item["goal"], item["seed"],
                                   item["step_budget"], sub["build"], item=idx, suite=item.get("suite"),
                                   **{k: item[k] for k in ("variant", "arm") if item.get(k) is not None})
                self.save_sub(sub)
                self.register_remote(job, remote_meta)
                return self._remote_lease(job, node, slot, lease_id, lease_s)

            # 2. Build queue runs for ports with remaining coverage.
            build_ports = [p for p in (self.config.get("build_platforms") or []) if p in allowed]
            if self.ci_build and build_ports:
                left = {p: self.buildq.remaining(p, self.ci_build) for p in build_ports
                        if self.backoff.get(f"build/{p}", 0) < now_t}
                open_ports = [p for p, n in left.items() if n > 0]
                if open_ports:
                    playing = collections.Counter(j["platform"] for j in self.running.values() if j["queue"] == "build")
                    qual_ports = list(self.config.get("qualification_platforms") or build_ports)
                    smoke = (self.buildq.smoke_status(self.ci_build, qual_ports)["targets"]
                             if self.config.get("qualification_enabled") else {})
                    port = max(open_ports, key=lambda p: (
                        p in smoke and not smoke[p]["ready"] and not smoke[p]["failures"],
                        playing[p] == 0, left[p] / (playing[p] + 1)))
                    goal = str(self.config.get("build_goal") or "clvl10")
                    combo = self.buildq.take(port, self.ci_build)
                    if combo is not None:
                        self.buildq.save()
                        seed = random.SystemRandom().randrange(1, 2**31)
                        budget = for_port(GOALS[goal], PORTS[port]).step_budget
                        job = self.new_job("build", port, combo, goal, seed, budget, self.ci_build, variant=BUILD_VARIANT)
                        self.register_remote(job, remote_meta)
                        return self._remote_lease(job, node, slot, lease_id, lease_s)

            # 3. Balrog queue runs (remote workers add capacity above local balrog/qualification cap).
            qualified = self.config.get("qualification_enabled")
            main_backoff = 0 if qualified else max(
                (t for p, t in self.backoff.items() if not p.startswith("build/")), default=0)
            if self.balrog.ready() and (self.build_id or (qualified and self.campaigns.state["active"])) and main_backoff < now_t:
                job = self.start_balrog(allowed_platforms=allowed, worker_fp=fingerprints, remote=remote_meta)
                if job is not None:
                    return self._remote_lease(job, node, slot, lease_id, lease_s)

            # 4. Main queue runs.
            if self.queue is not None and self.build_id and not self.balrog_focus()[0]:
                platforms = [p for p in self.config["platforms"] if p in allowed]
                only = self.config.get("main_characters") or ()
                ready = [p for p in platforms if self.queue.head(p, only) is not None and self.backoff.get(p, 0) < now_t]
                if ready:
                    per_platform = {p: sum(1 for j in self.running.values()
                                           if j["queue"] == "main" and j["platform"] == p) for p in ready}
                    platform = min(ready, key=lambda p: per_platform[p])
                    playing = collections.Counter(j["character"] for j in self.running.values()
                                                  if j["queue"] == "main" and j["platform"] == platform)
                    parallel = self.queue.parallel_pick(platform, playing, int(self.config.get("parallel_cap", PARALLEL_CAP)), only)
                    combo = parallel or self.queue.head(platform, only)
                    if combo is not None:
                        seed = random.SystemRandom().randrange(1, 2**31)
                        job = self.new_job("main", platform, combo, self.queue.goal, seed,
                                           self.queue.budget(self.config), self.build_id,
                                           **({"parallel": True} if parallel else {}))
                        if not parallel:
                            self.queue.take(platform, job["id"], combo)
                        self.queue.save()
                        self.register_remote(job, remote_meta)
                        return self._remote_lease(job, node, slot, lease_id, lease_s)
            return None

    def remote_lease_state(self, run_id: str, lease_id: str) -> str:
        with self._lock:
            job = self.running.get(run_id)
            remote = (job or {}).get("remote")
            if remote and lease_id and secrets.compare_digest(str(remote.get("lease_id", "")), lease_id):
                return "active"
            expired = self.expired_leases.get(run_id)
            if expired and lease_id and secrets.compare_digest(expired, lease_id):
                return "expired"
            return "invalid"

    def verify_remote_lease(self, run_id: str, lease_id: str) -> bool:
        return self.remote_lease_state(run_id, lease_id) == "active"

    def release_remote(self, run_id: str, lease_id: str, *, error: str = "") -> bool:
        """Immediately release a leased remote run (records ``error`` when permanently rejected)."""
        with self._lock:
            job = self.running.get(run_id)
            remote = (job or {}).get("remote")
            if not remote or not lease_id or not secrets.compare_digest(str(remote.get("lease_id", "")), lease_id):
                return False
            if error:
                remote["error"] = error
            else:
                remote["released"] = True
            remote["finished"] = True
            self.save_running()
            self._wake.set()
            return True

    def heartbeat_remote(self, run_id: str, lease_id: str, *,
                         status: dict[str, Any] | None = None,
                         progress: dict[str, Any] | None = None) -> dict[str, Any] | None:
        with self._lock:
            job = self.running.get(run_id)
            remote = (job or {}).get("remote")
            if not remote or not lease_id or not secrets.compare_digest(str(remote.get("lease_id", "")), lease_id):
                return None
            now_t = time.time()
            lease_s = int(remote.get("lease_s") or worker_api.DEFAULT_LEASE_S)
            remote["last_seen"] = now_t
            remote["lease_until"] = now_t + lease_s
            node = remote.get("node")
            if node:
                entry = self.remote_nodes.setdefault(node, {"last_seen": now_t, "ports": [], "fingerprints": {}})
                entry["last_seen"] = now_t
            if now_t - self._last_running_flush >= 30.0:
                self.save_running()
            run_dir = self.home / "runs" / run_id
            run_dir.mkdir(parents=True, exist_ok=True)
            if status is not None:
                # Stamp with controller clock so skew cannot break drained_restart() or live_clvl().
                stamped = dict(status, updated=now_t)
                write_json(run_dir / "status-w0.json", stamped)
            if progress is not None and progress != self._last_progress.get(run_id):
                self._last_progress[run_id] = progress
                write_json(run_dir / "progress.json", progress)
            return {
                "ok": True,
                "lease_until": remote["lease_until"],
                "pause": bool(job.get("paused")),
                "yield": (run_dir / YIELD).exists(),
                "cancel": bool(job.get("cancelled")),
            }

    def install_and_commit_remote_finish(
        self,
        run_id: str,
        lease_id: str,
        stage: Path,
        staged_ckpts: list[tuple[Path, Path]],
        result_data: dict[str, Any] | None,
    ) -> bool | None:
        """Merge non-result artifacts outside ``_lock``; swap checkpoints and commit ``result.json`` under ``_lock``."""
        with self._lock:
            state = self.remote_lease_state(run_id, lease_id)
            if state != "active":
                for tmp_dir, _ in staged_ckpts:
                    shutil.rmtree(tmp_dir, ignore_errors=True)
                if state == "expired":
                    self.log(f"late finish received for already-reaped remote run {run_id}")
                    return True
                return None
            # Extend lease slightly during non-result merge so reap() cannot expire mid-install.
            remote = self.running[run_id]["remote"]
            remote["lease_until"] = max(float(remote.get("lease_until") or 0), time.time() + 60.0)
        try:
            worker_api.install_finish_files(self.home, run_id, stage)
        except Exception:
            for tmp_dir, _ in staged_ckpts:
                shutil.rmtree(tmp_dir, ignore_errors=True)
            raise
        with self._lock:
            state = self.remote_lease_state(run_id, lease_id)
            if state != "active":
                for tmp_dir, _ in staged_ckpts:
                    shutil.rmtree(tmp_dir, ignore_errors=True)
                if state == "expired":
                    self.log(f"late finish received for already-reaped remote run {run_id}")
                    return True
                return None
            worker_api.swap_staged_checkpoints(staged_ckpts)
            job = self.running[run_id]
            remote = job["remote"]
            worker_api.write_finish_result(self.home, run_id, result_data)
            remote["finished"] = True
            remote["last_seen"] = time.time()
            self.save_running()
            self._wake.set()
            return False

    # -- retention

    def sweep(self) -> None:
        """Delete run directories ``retention_days`` after they ended, and
        builds no kept run or the current build uses."""
        if time.time() - self.last_sweep < 3600:
            return
        self.last_sweep = time.time()
        cutoff = time.time() - float(self.config["retention_days"]) * 86400
        with self._lock:
            running_ids = set(self.running)
            kept_builds = {self.build_id, self.ci_build} | {job["build"] for job in self.running.values()}
            kept_running_starts = {
                job["resume"]["run"] for job in self.running.values() if job.get("resume")
            }
            campaign_games = dict(self.campaigns.state["campaigns"])
        protected_runs = set()
        campaign_starts = []
        for game in campaign_games:
            kept_builds.add(game)
            campaign = Balrog(self.home / "campaigns" / game)
            for item in campaign.state["items"].values():
                protected_runs.update(w["id"] for w in item.get("wins", []))
                campaign_starts.extend(s for s in [item.get("start"), *item.get("start_history", [])] if s)
        for run_dir in (self.home / "runs").glob("*"):
            if run_dir.name in running_ids:
                continue
            result = read_json(run_dir / "result.json")
            ended = (result or {}).get("ended") or run_dir.stat().st_mtime
            if (ended < cutoff and run_dir.name not in protected_runs
                    and (result or {}).get("campaign") not in campaign_games):
                shutil.rmtree(run_dir, ignore_errors=True)
                self.log(f"retention: removed {run_dir.name}")
            elif result:
                kept_builds.add(result.get("build"))
        for sub in (self.home / "subqueues").glob("*.json"):
            data = read_json(sub) or {}
            if not data.get("done"):
                kept_builds.add(data.get("build"))
        with self._lock:
            starts = [start for item in self.balrog.state["items"].values()
                      for start in [item.get("start"), *item.get("start_history", [])] if start]
            kept_builds |= {job["build"] for job in self.running.values()}
            kept_running_starts |= {
                job["resume"]["run"] for job in self.running.values() if job.get("resume")
            }
        starts += campaign_starts
        kept_builds |= {start["build"] for start in starts}
        kept_starts = {start["run"] for start in starts} | kept_running_starts
        for start_dir in (self.home / "balrog").glob("*"):
            if start_dir.name not in kept_starts:
                if self.worker_server is not None:
                    with self.worker_server.archive_lock(f"ckpt:{start_dir.name}"):
                        shutil.rmtree(start_dir, ignore_errors=True)
                        for fmt in ("zst", "gz"):
                            (self.home / "worker-cache" / "checkpoints" / f"{start_dir.name}.tar.{fmt}").unlink(missing_ok=True)
                else:
                    shutil.rmtree(start_dir, ignore_errors=True)
                self.log(f"retention: removed Balrog start {start_dir.name}")
        kept_builds |= {b.split(BOT_MARK)[0] for b in kept_builds if b}   # a bot build's game files are links
        for build in (self.home / "builds").glob("*"):
            if build.is_dir() and build.name not in kept_builds and ".partial" not in build.name:
                if self.worker_server is not None:
                    with self.worker_server.archive_lock(f"build:{build.name}"):
                        shutil.rmtree(build, ignore_errors=True)
                        for fmt in ("zst", "gz"):
                            (self.home / "worker-cache" / f"{build.name}.tar.{fmt}").unlink(missing_ok=True)
                else:
                    shutil.rmtree(build, ignore_errors=True)
                self.log(f"retention: removed build {build.name}")
        for archive in (self.home / "worker-cache").glob("*.tar.*"):
            name = archive.name
            bid = name[:-8] if name.endswith(".tar.zst") else name[:-7] if name.endswith(".tar.gz") else ""
            if bid and bid not in kept_builds:
                if self.worker_server is not None:
                    with self.worker_server.archive_lock(f"build:{bid}"):
                        archive.unlink(missing_ok=True)
                else:
                    archive.unlink(missing_ok=True)
                self.log(f"retention: removed worker cache {name}")
        for archive in (self.home / "worker-cache" / "checkpoints").glob("*.tar.*"):
            name = archive.name
            cid = name[:-8] if name.endswith(".tar.zst") else name[:-7] if name.endswith(".tar.gz") else ""
            if cid and cid not in kept_starts:
                if self.worker_server is not None:
                    with self.worker_server.archive_lock(f"ckpt:{cid}"):
                        archive.unlink(missing_ok=True)
                else:
                    archive.unlink(missing_ok=True)
                self.log(f"retention: removed checkpoint cache {name}")
        tmp_cutoff = time.time() - 3600
        for cache_sub in (self.home / "worker-cache", self.home / "worker-cache" / "checkpoints", self.home / "worker-cache" / "tmp"):
            pattern = "*" if cache_sub.name == "tmp" else ".*.tmp"
            for leftover in cache_sub.glob(pattern):
                try:
                    if leftover.stat().st_mtime < tmp_cutoff:
                        if leftover.is_dir():
                            shutil.rmtree(leftover, ignore_errors=True)
                        else:
                            leftover.unlink(missing_ok=True)
                except OSError:
                    pass

    # -- main loop

    def tick(self, queue: Queue) -> Queue:
        with self._lock:
            config = load_config(self.config_path)
            if config != self.config:
                self.log(f"config: {json.dumps(config)}")
                self.config = config
                self.last_fetch = self.last_ci = 0.0
            if config["goal"] != queue.goal or config.get("epoch", "") != queue.epoch:
                queue = Queue(config["goal"], self.home, config.get("epoch", ""))
            self.queue = queue
            for platform in config["platforms"]:
                queue.platform(platform)
            subs = self.load_subs()
            self.subs = subs
            self.reap(queue, subs)
            self.graduate(queue)
        self.refresh_build()
        with self._lock:
            self.restart_balrog()
            self.enroll_balrog()
            self.stop_balrog()
            self.drained_restart()
            self.balrog_yield()
        self.refresh_ci()
        self.refresh_bot()
        with self._lock:
            self.qualification_request()
            self.refresh_qualification()
            self.stop_stale_build()
            self.finish_subs(subs)
            subs = {name: sub for name, sub in subs.items() if not sub.get("done")}
            self.subs = subs
            if not self.stopping:
                self.schedule(queue, subs)
        self.sweep()
        with self._lock:
            queue.save()
            self.heartbeat()
        return queue

    def serve(self) -> int:
        (self.home / "runs").mkdir(parents=True, exist_ok=True)
        (self.home / "subqueues").mkdir(parents=True, exist_ok=True)
        signal.signal(signal.SIGTERM, lambda *_: (setattr(self, "stopping", True), self._wake.set()))
        self.sync_records()
        queue = Queue(self.config["goal"], self.home, self.config.get("epoch", ""))
        self.queue = queue
        # Runs from before a restart: keep those still playing, mark the rest.
        self.subs = self.load_subs()
        self.reap(queue, self.subs, adopting=True)
        for job in self.running.values():
            if job["queue"] == "main" and job["goal"] == queue.goal and job.get("epoch", "") == queue.epoch \
                    and not job.get("parallel"):
                entry = queue.platform(job["platform"])
                entry["items"][job["character"]]["in_flight"] = job["id"]
                if job["character"] in entry["order"]:
                    entry["order"].remove(job["character"])
        # An item in flight with no run behind it goes back to the head.
        for name, entry in queue.state["platforms"].items():
            for combo, item in entry["items"].items():
                if item["in_flight"] and item["in_flight"] not in self.running:
                    queue.give_back(name, combo)
        queue.save()
        listen = os.environ.get("PLAYTEST_WORKER_LISTEN", "").strip() or str(self.config.get("worker_listen") or "").strip()
        if listen:
            self.worker_server = worker_api.WorkerAPIServer(self, listen)
            self.worker_server.start()
            self.log(f"worker API listening on {listen} (token file: {self.home / worker_api.TOKEN_FILE})")
        self.log(f"service up: {len(self.running)} runs in flight, goal {queue.goal}")
        self.refresh_build(force=True)
        try:
            while not self.stopping:
                try:
                    queue = self.tick(queue)
                except Exception:   # the service outlives any one bad tick
                    self.log(f"tick failed: {traceback.format_exc()[-1500:]}")
                self._wake.wait(TICK_SECONDS)
                self._wake.clear()
        finally:
            if self.worker_server is not None:
                self.worker_server.stop()
                self.worker_server = None
        # Runs keep playing (each in its own session): a restarted service adopts them.
        self.log(f"service stopping; {len(self.running)} runs left in flight")
        self.heartbeat()
        return 0


# -- command line ------------------------------------------------------------------

def add_subqueue_args(parser: argparse.ArgumentParser) -> None:
    """Options a plain subqueue and an A/B subqueue share."""
    parser.add_argument("--name", required=True)
    parser.add_argument("--characters", default="all", help="comma list of race-class names, or all")
    parser.add_argument("--platforms", default="c64")
    parser.add_argument("--seeds", help="e.g. 1001-1020 (default: the qualification seeds)")
    parser.add_argument("--random-seeds", type=int, help="this many new seeds per character instead")
    parser.add_argument("--step-budget", type=int, help="default: the goal's, scaled to the platform")
    parser.add_argument("--build", default="tree", choices=("tree", "commit", "main"),
                        help="tree: this working tree as it stands (default); commit: HEAD; main: the "
                             "main queue's current build")
    parser.add_argument("--note", default="")


def check_variant(parser: argparse.ArgumentParser, goal: str, spec: str) -> str:
    """``spec`` stripped, or a usage error if the goal cannot take it."""
    try:
        apply_variant(GOALS[goal], spec)
    except ValueError as exc:
        parser.error(str(exc))
    return spec.strip()


def draw_seeds(args: argparse.Namespace) -> list[int]:
    """One character's seeds: drawn now from the system's random source, or given."""
    if args.random_seeds:
        return [random.SystemRandom().randrange(1, 2**31) for _ in range(args.random_seeds)]
    return parse_seeds(args.seeds) if args.seeds else QUALIFICATION_SEEDS


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="playtest-queue")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("serve", help="run the queue service (the systemd unit's command)")
    run = sub.add_parser("run", help="internal: play one run")
    run.add_argument("run_dir", type=Path)
    add = sub.add_parser("submit", help="submit a subqueue (§23.5)")
    add_subqueue_args(add)
    add.add_argument("--goal", choices=sorted(GOALS))
    add.add_argument("--regress", action="store_true", help="the frozen suites (one character's with "
                                                            "--characters NAME)")
    add.add_argument("--variant", default="", help="goal fields changed for every run, e.g. "
                                                   "tactics=-dangerous,-summoner,ready_margin=2 (§23.10)")
    ab = sub.add_parser("ab", help="submit an A/B subqueue: the same seeds under two variants (§23.10)")
    add_subqueue_args(ab)
    ab.add_argument("--goal", default="deep", choices=sorted(GOALS))
    ab.add_argument("--variant-a", default="", help="arm A's variant (empty: the goal as defined)")
    ab.add_argument("--variant-b", default="", help="arm B's variant")
    cancel = sub.add_parser("cancel", help="cancel a subqueue, or only some characters' runs")
    cancel.add_argument("--name", required=True)
    cancel.add_argument("--characters", default="", help="comma-separated: cancel only these characters' runs")
    report = sub.add_parser("report", help="print a subqueue's report (an A/B subqueue's comparison)")
    report.add_argument("--name", required=True)
    sub.add_parser("status", help="print the main queue and subqueues")
    sub.add_parser("bot", help="snapshot the working tree's playtest/ as the bot new runs play")
    stop = sub.add_parser("stop-balrog", help="end these characters' live Balrog runs now")
    stop.add_argument("--characters", required=True, help='comma-separated "character" or "platform/character"')
    enroll = sub.add_parser("enroll-balrog", help="explicitly enroll characters from level 1")
    enroll.add_argument("--platforms", required=True, help="comma-separated target names")
    enroll.add_argument("--characters", required=True, help='comma-separated character names, or "all"')
    qualification = sub.add_parser("qualification", help="show the pinned campaign or request recovery")
    recovery = qualification.add_mutually_exclusive_group()
    recovery.add_argument("--retry-target", choices=sorted(PORTS), help="retry a blocked target after inspection")
    recovery.add_argument("--supersede", action="store_true", help="retain this campaign as incomplete and wait for a replacement game")
    rebuild = sub.add_parser("rebuild", help="play this working tree as it stands from the next run on")
    rebuild.add_argument("--restart-balrog", action="store_true",
                         help="then end every Balrog run on an older build: each goes on from its start")
    args = parser.parse_args(argv)

    if args.command == "serve":
        return Service().serve()
    if args.command == "run":
        # Unwind Character.play's finally block, including its gzip trace
        # and emulator, when the service cancels this worker.
        signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(128 + signum))
        return run_one(args.run_dir)
    if args.command == "cancel":
        path = HOME / "subqueues" / f"{args.name}.json"
        if not path.exists():
            parser.error(f"no subqueue {args.name}")
        characters = [c for c in args.characters.split(",") if c]
        if characters:
            write_json(path.with_suffix(".cancel"), characters)
            print(f"cancelled {', '.join(characters)} in {args.name}")
        else:
            path.with_suffix(".cancel").touch()
            print(f"cancelled {args.name}")
        return 0
    if args.command == "report":
        data = read_json(HOME / "subqueues" / f"{args.name}.json")
        if data is None:
            parser.error(f"no subqueue {args.name}")
        print(report_text(data))
        return 0
    if args.command == "status":
        return status()
    if args.command == "qualification":
        if args.retry_target or args.supersede:
            write_json(HOME / "qualification-request.json", {"retry_target": args.retry_target, "supersede": args.supersede})
            print("the service applies the qualification request on its next tick")
        else:
            print(json.dumps(QualificationCampaigns(HOME).view(), indent=2))
        return 0
    if args.command == "stop-balrog":
        names = [c.strip() for c in args.characters.split(",") if c.strip()]
        write_json(HOME / "stop-balrog", names)
        print(f"the queue service ends the live Balrog runs of {', '.join(names)} on its next tick")
        return 0
    if args.command == "enroll-balrog":
        platforms = list(dict.fromkeys(p.strip() for p in args.platforms.split(",") if p.strip()))
        characters = list(CHARACTERS) if args.characters == "all" else list(dict.fromkeys(
            c.strip() for c in args.characters.split(",") if c.strip()))
        if not platforms or any(p not in PORTS for p in platforms):
            parser.error("--platforms must name known targets")
        if not characters or any(c not in CHARACTERS for c in characters):
            parser.error("--characters must name legal race/class combinations")
        write_json(HOME / "enroll-balrog", {"platforms": platforms, "characters": characters})
        print(f"the queue service enrolls {len(platforms) * len(characters)} requested combinations on its next tick")
        return 0
    if args.command == "bot":
        bot_id = snapshot_bot()
        print(f"bot {bot_id}: new runs play it; Balrog runs hand over at their next town visit")
        return 0
    if args.command == "rebuild":
        HOME.mkdir(parents=True, exist_ok=True)
        (HOME / "rebuild").touch()
        if args.restart_balrog:
            (HOME / "restart-balrog").touch()
        print("the service snapshots this working tree on its next tick"
              + (", then restarts the Balrog runs on older builds" if args.restart_balrog else ""))
        return 0
    platforms = args.platforms.split(",")
    for platform in platforms:
        if platform not in PORTS:
            parser.error(f"unknown platform {platform}")
    extra: dict[str, Any] = {}
    variant = ""
    if args.command == "submit" and args.regress:
        if args.variant:
            parser.error("--regress plays the frozen suites as frozen: no --variant")
        if args.characters not in ("all", None) and args.characters not in CHARACTERS:
            parser.error("--regress takes one character or all")
        items, suites = [], {}
        for platform in platforms:
            more, more_suites = regress_items(platform, None if args.characters == "all" else args.characters)
            items += more
            suites.update(more_suites)
    else:
        if not args.goal:
            parser.error("--goal is required unless --regress")
        names = list(CHARACTERS) if args.characters == "all" else args.characters.split(",")
        for name in names:
            if name not in CHARACTERS:
                parser.error(f"unknown character {name}")
        items, suites = [], {}
        if args.command == "ab":
            variants = {"A": check_variant(parser, args.goal, args.variant_a),
                        "B": check_variant(parser, args.goal, args.variant_b)}
            # Drawn once per character and shared by both arms: the same maps.
            seeds = {(platform, name): draw_seeds(args) for platform in platforms for name in names}
            items = ab_items(args.goal, names, platforms, seeds, variants, args.step_budget)
            extra["ab"] = variants
            variant = " | ".join(f"{arm}: {spec or 'as defined'}" for arm, spec in variants.items())
        else:
            variant = check_variant(parser, args.goal, args.variant)
            for platform in platforms:
                for name in names:
                    goal = apply_variant(for_port(for_character(GOALS[args.goal], name), PORTS[platform]), variant)
                    own = any(field == "step_budget" for field, _ in parse_variant(variant))
                    items += [{"goal": args.goal, "character": name, "platform": platform, "seed": seed,
                               "step_budget": goal.step_budget if own else args.step_budget or goal.step_budget,
                               **({"variant": variant} if variant else {})} for seed in draw_seeds(args)]
            if variant:
                extra["variant"] = variant
    if not items:
        parser.error("no items")
    if args.build == "main":
        service = read_json(HOME / "service.json") or {}
        build_id = service.get("build")
        if not build_id:
            parser.error("the service has no build yet")
        goals_py = HOME / "builds" / build_id / "playtest" / "moria_playtest" / "goals.py"
        if variant and "def apply_variant" not in (goals_py.read_text(errors="replace") if goals_py.exists() else ""):
            parser.error(f"build {build_id} predates variants: its runs would ignore them")
    else:
        print(f"building {args.build} snapshot for {', '.join(platforms)} ...", flush=True)
        build_id = snapshot_build(platforms, args.build)
    path = submit(args.name, items, build=build_id, suites=suites, home=HOME, note=args.note, **extra)
    print(f"submitted {args.name}: {len(items)} runs on build {build_id} ({path})"
          f"{f'; variant {variant}' if variant else ''}")
    return 0


def report_text(sub: dict[str, Any]) -> str:
    """A subqueue's groups, and an A/B subqueue's comparison, as text."""
    state = "done" if sub.get("done") else "cancelled" if sub.get("cancelled") else "running"
    lines = [f"subqueue {sub.get('name')}: {state}, {len(sub.get('results', []))}/{len(sub.get('items', []))} run"
             + (f", variant {sub['variant']}" if sub.get("variant") else "")]
    for key, group in (sub.get("report") or subqueue_report(sub)).items():
        bar = f" (bar {group['required']})" if "required" in group else ""
        lines.append(f"  {key}: {group['reached']}/{group['done']} of {group['total']}{bar}")
    if sub.get("ab"):
        lines.append(format_ab(sub.get("ab_report") or ab_report(sub)))
    return "\n".join(lines)


def status() -> int:
    config = load_config()
    service = read_json(HOME / "service.json") or {}
    age = time.time() - service.get("updated", 0)
    print(f"service: {'up' if age < 60 else 'DOWN'} (heartbeat {age:.0f}s ago), build {service.get('build')}")
    queue = Queue(config["goal"], epoch=config.get("epoch", ""))
    for name, entry in queue.state["platforms"].items():
        items = entry["items"]
        done = sum(1 for i in items.values() if i["success"])
        print(f"{name}: goal {queue.goal}, cycle {entry['cycle']} ({len(entry['cycle_done'])}/{len(items)}), "
              f"{done}/{len(items)} succeeded, budget {queue.budget(config)}")
        for combo, item in sorted(items.items()):
            last = item["last"] or {}
            print(f"  {combo:22} runs {item['runs']:3} ok {item['successes']:2} streak {item['streak']:+3}"
                  f"{' STRUGGLING' if item['struggling'] else ''}{' (playing)' if item['in_flight'] else ''}"
                  f"  last {last.get('outcome', '-')} clvl {last.get('clvl', '-')} DL {last.get('max_dlvl', '-')}")
    if config.get("build_platforms"):
        ci = service.get("build_queue_state") or {}
        print(f"smoke queue: goal {config['build_goal']}, build {service.get('build_queue_build')}"
              f"{' (build failed: ' + ci['error'][:200] + ')' if ci.get('error') else ''}")
        buildq = BuildQueue()
        for name in config["build_platforms"]:
            entry = buildq.platform(name)
            items = entry["items"]
            runs = sum(i["runs"] for i in items.values())
            covered = " covered" if entry["next"] >= len(items) and not entry["retry"] else ""
            print(f"  {name}: build {str(entry.get('build') or '-')[:12]} {entry['next']}/{len(items)}{covered}, "
                  f"{runs} runs, {sum(i['reached'] for i in items.values())} reached")
    if config.get("qualification_enabled"):
        view = QualificationCampaigns(HOME).view()
        candidate = view.get("candidate") or {}
        total = view["total"] or len(config.get("qualification_platforms") or config.get("build_platforms") or []) * len(CHARACTERS)
        print(f"qualification: pinned {view.get('game') or 'waiting for next merge'}, {view['passed']}/{total} wins")
        print(f"  latest candidate {candidate.get('commit') or '-'}: {candidate.get('status') or 'waiting for build'}")
        for target, problem in view.get("blocked", {}).items():
            print(f"  Needs you: {target}: {problem['reason']} (runs/{problem['run']})")
    for path in sorted((HOME / "subqueues").glob("*.json")):
        sub = read_json(path) or {}
        state = "done" if sub.get("done") else "cancelled" if sub.get("cancelled") else "running"
        print(f"subqueue {sub.get('name')}: {state}, {len(sub.get('results', []))}/{len(sub.get('items', []))}"
              f"{' ' + json.dumps(sub['report']) if sub.get('report') else ''}")
        if sub.get("variant"):
            print(f"  variant {sub['variant']}")
        if sub.get("ab"):
            print("  " + format_ab(sub.get("ab_report") or ab_report(sub)).replace("\n", "\n  "))
    return 0


if __name__ == "__main__":
    sys.exit(main())
