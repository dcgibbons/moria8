"""``make playtest-session``: play a goal (§7).

Modes:
- default: keep starting characters on successive seeds until one reaches the
  goal (no time limit; plateau alerts never stop it);
- ``--qualify``: the goal's fixed seeds, first character each, within the
  step budget; ``--freeze`` writes the passing seeds as the goal's regression
  suite under playtest/suites/;
- ``--regress``: every frozen suite must still pass.
"""

from __future__ import annotations

import argparse
import collections
import dataclasses
import io
import json
import multiprocessing
import multiprocessing.connection
import pickle
import signal
import sys
import time
import traceback
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from . import knowledge, nav
from .abi import CONSTS
from .auditor import Auditor
from .brain import ASSET_PROMPT, ASSET_PROMPTS, Brain
from .game import KEY_SPACE, EmulatorUnresponsive, GameFault, Mode, Observation
from .item_coverage import ItemCoverage
from .goals import (CHARACTERS, DEFAULT_CHARACTER, GOALS, QUALIFICATION_SEEDS, Goal, for_character,
                    for_port, required)
from .launch import PLAYTEST_OUT, ROOT, Build, StaleDisk, build_identity, check_disk
from .ports import C64, PORTS
from .recorder import CharacterLog, SessionLog, write_json
from .vice import ViceError
from .view import View, build_view
from .worker import Snapshot, Worker

SUITES = ROOT / "playtest" / "suites"
PLATEAU_CHARACTERS = 10
WIND_DOWN_SECONDS = 5   # a failed run waits this long per worker before SIGTERM
MAX_RESTARTS_PER_STEP = 2
KEY_CLAIM_VICTORY = 0xD1   # Shift+Q: a winner retires (game_loop CMD_QUIT, player_retired)
VICTORY_SCREENS = 8        # screens kept from the win to the title (capture_victory)
FIGHT_FRAMES = 4000        # Balrog battle pictures kept a run (record_fight)
ASSET_PROMPT_LIMIT = 20  # that prompt this many steps running: the game is stuck under it (Plus/4, 2026-11-09)


LOOP_STAY = 300         # one square entered this often in one stay on a level is a loop ...
LOOP_RECENT = 100       # ... or this often within the last LOOP_WINDOW steps (65 of 186 A/B games)
LOOP_WINDOW = 1000
LOOP_REASONS = 200      # decisions whose reasons the loop finding names


class LevelWatch:
    """A game that stopped gaining character levels ends at once, not at the
    step budget (maintainer, 2026-11-04: "i need a faster computer"): run K's
    six budget-outs played 170,000-760,000 steps after their last level, while
    no game that reached clvl 25 went more than 97,318 steps between two."""

    def __init__(self) -> None:
        self.clvl: int | None = None
        self.since = 0
        self.place: tuple[int, int] | None = None
        self.place_since = 0

    def stuck(self, step: int, xp: int, dlvl: int, limit: int) -> str | None:
        """The finding's text once ``limit`` steps pass with neither the
        experience nor the dungeon level changed, else None (the goal's
        ``stuck_steps``)."""
        if (xp, dlvl) != self.place:
            self.place, self.place_since = (xp, dlvl), step
        elif limit and step - self.place_since >= limit:
            return f"no experience and no new dungeon level for {step - self.place_since} steps: {xp} XP on DL{dlvl}"
        return None

    def note(self, step: int, clvl: int, dlvl: int, limit: int) -> str | None:
        """The finding's text once ``limit`` steps pass without a level, else None."""
        if clvl != self.clvl:
            self.clvl, self.since = clvl, step
        elif limit and step - self.since >= limit:
            return f"no character level for {step - self.since} steps: clvl {clvl} on DL{dlvl}"
        return None


class LoopWatch:
    """Loops made obvious (maintainer, 2026-11-03: "we keep finding these
    stupid game loop bugs ... it should be obvious"): counts how often the
    player steps onto each square during one stay on a dungeon level, and
    names the first square entered LOOP_STAY times in the stay, or
    LOOP_RECENT times within LOOP_WINDOW steps, with the decisions that kept
    coming back. Ten characters of the 2026-11-03 A/B spent their whole
    1,000,000-step budget so, one square entered up to 148,599 times."""

    def __init__(self) -> None:
        self.reset(None, 0)

    def reset(self, dlvl: int | None, step: int) -> None:
        self.dlvl, self.start, self.prev, self.reported = dlvl, step, None, False
        self.arrivals: collections.Counter[tuple[int, int]] = collections.Counter()
        self.recent: collections.deque[tuple[int, tuple[int, int]]] = collections.deque()
        self.recent_count: collections.Counter[tuple[int, int]] = collections.Counter()
        self.reasons: collections.deque[str] = collections.deque(maxlen=LOOP_REASONS)

    def note(self, step: int, dlvl: int, pos: tuple[int, int], layer: str, reason: str) -> str | None:
        """The loop's description the first time this stay looks like one, else None."""
        if dlvl != self.dlvl:
            self.reset(dlvl, step)
        self.reasons.append(f"{layer}: {reason}")
        if pos != self.prev:
            self.arrivals[pos] += 1
            self.recent.append((step, pos))
            self.recent_count[pos] += 1
        self.prev = pos
        while self.recent and self.recent[0][0] <= step - LOOP_WINDOW:
            self.recent_count[self.recent.popleft()[1]] -= 1
        if self.reported or not dlvl:
            return None
        total, recent = self.arrivals[pos], self.recent_count[pos]
        if total < LOOP_STAY and recent < LOOP_RECENT:
            return None
        self.reported = True
        top = "; ".join(f"{r} x{n}" for r, n in collections.Counter(self.reasons).most_common(3))
        return (f"square {pos} entered {total} times ({recent} in the last {LOOP_WINDOW} steps) "
                f"in {step - self.start} steps on DL{dlvl}: {top}")


class _BrainPickler(pickle.Pickler):
    """The goal (its predicate is a lambda) is left out, wherever the brain
    holds it; loading puts the goal given back in its place."""

    def persistent_id(self, obj: Any) -> str | None:
        return "goal" if isinstance(obj, Goal) else None


class _BrainUnpickler(pickle.Unpickler):
    def __init__(self, data: bytes, goal: Goal) -> None:
        super().__init__(io.BytesIO(data))
        self.goal = goal

    def persistent_load(self, pid: Any) -> Goal:
        assert pid == "goal"
        return self.goal


def brain_pickle_path(snapshot: Path) -> Path:
    """The whole brain beside a snapshot, so a game can go on from it (the
    Balrog queue's clvl-25 start, §23.9); the JSON beside it holds only the
    replay state. Loadable only by the same bot code: the build's."""
    return snapshot.with_suffix(".brain.pickle")


def save_brain(brain: Brain, snapshot: Path) -> bool:
    buf = io.BytesIO()
    try:
        _BrainPickler(buf).dump(brain)
    except (pickle.PicklingError, TypeError, AttributeError):
        return False
    brain_pickle_path(snapshot).write_bytes(buf.getvalue())
    return True


FILLED_ON_LOAD = ("Brain", "Magic", "LevelMemory", "MotionLore")   # classes load_brain completes from a fresh brain


def load_brain(snapshot: Path, goal: Goal) -> Brain:
    """The saved brain, with any attribute newer bot code gives a brain,
    its Magic or its LevelMemory and the save lacks taken from a fresh one:
    a Balrog start then plays the current bot (queue.same_game_and_brain)."""
    brain = _BrainUnpickler(brain_pickle_path(snapshot).read_bytes(), goal).load()
    fresh = Brain(goal)

    def _fill(obj: object, new: object) -> None:
        assert type(obj).__name__ in FILLED_ON_LOAD
        for name, value in vars(new).items():
            if name not in vars(obj):
                setattr(obj, name, value)
            elif isinstance(value, dict) and isinstance(getattr(obj, name), dict):
                # A key newer code starts a count with, as a new attribute:
                # brain.strong gained Potion of Healing, and every resume of
                # two Balrog characters ended in a KeyError at the Black
                # Market, 400 runs each (2026-11-13).
                saved = getattr(obj, name)
                for key, default in value.items():
                    saved.setdefault(key, default)

    # Backfill Brain before dereferencing sub-objects added in newer bot versions.
    _fill(brain, fresh)
    for attr in ("magic", "level", "motion"):
        _fill(getattr(brain, attr), getattr(fresh, attr))
    # The book list is listed again before the first cast: a save's can be
    # wrong for the books carried. A clvl 19 Elf Ranger's held
    # ["Beginners-Magick"] with only Magick I carried, one book either way,
    # and every restore fainted first (C64 Balrog, 2026-11-18).
    brain.magic.ever_books |= brain.magic.listed_books
    brain.magic.books = None
    # Disk saves can resume on a newer build with different creature speeds.
    brain._moves_steps = None
    brain._moves_version = -1
    return brain


@dataclass
class Result:
    seed: int
    outcome: str = "budget"   # reached | died | budget | finding | error
    steps: int = 0
    dlvl: int = 0
    clvl: int = 0
    max_dlvl: int = 0
    findings: list[str] = field(default_factory=list)
    restarts: int = 0
    wall_s: float = 0.0
    max_resume_wall_s: float = 0.0   # longest single resume-to-input-stop wait


class Character:
    """One character played by one worker toward one goal."""

    def __init__(self, worker: Worker, goal: Goal, seed: int, session: SessionLog) -> None:
        self.worker = worker
        self.goal = goal
        self.seed = seed
        self.session = session
        self.log = CharacterLog(session, worker.worker_id, seed, goal.name)
        self.brain = Brain(goal)
        self.auditor = Auditor()
        self.result = Result(seed)
        self.snapshot: Snapshot | None = None
        self.keys: list[int] = []      # keys fed since self.snapshot
        self.cited: set[Path] = set()  # snapshots a finding cites: kept for replay
        self.reported: set[tuple[str, str]] = set()
        self.keep_worker = False   # leave the emulator running after play() (disk.py)
        self.load_retries: int | None = None   # asset_load_retries at the last level entry
        self.loops = LoopWatch()
        self.met: set[str] = set()   # creatures this run has logged a met event for
        self.fight_frames = 0        # Balrog battle pictures taken this run (record_fight)
        self.item_coverage = ItemCoverage()
        self.cast_baseline: dict[str, dict[str, Any]] = {}
        self.inherited_cast = None

    # -- snapshots and findings ------------------------------------------------

    def take_snapshot(self, obs: Observation) -> None:
        self.auditor.learn(obs)
        state = {"seed": self.seed, "step": self.result.steps, "dlvl": obs.dlvl,
                 "brain": self.brain.state(), "auditor_command_sp": self.auditor.command_sp}
        previous = self.snapshot
        snapshot = self.worker.snapshot(f"{self.goal.name}-{self.seed}-s{self.result.steps}-dl{obs.dlvl}", state)
        if snapshot is None:   # a port without snapshots (MAME, mame.py)
            self.session.event("level_entry", seed=self.seed, step=self.result.steps, dlvl=obs.dlvl,
                               snapshot=None)
            return
        self.snapshot = snapshot
        if not save_brain(self.brain, snapshot.path):
            self.session.event("brain_not_saved", seed=self.seed, step=self.result.steps)
        if previous is not None and previous.path not in self.cited:
            # Only the restart point and the snapshots findings cite are kept:
            # one per level entry filled the disk (M4 round 55: a stair-bouncing
            # bot wrote ~4,000 snapshots per character, 2.4 TB across rounds).
            previous.delete()
        self.keys = []
        self.session.event("level_entry", seed=self.seed, step=self.result.steps, dlvl=obs.dlvl,
                           snapshot=str(self.snapshot.path))

    def file_finding(self, kind: str, cls: str, detail: str, obs: Observation | None,
                     pc: int | None = None) -> None:
        if (kind, detail) in self.reported:
            return
        self.reported.add((kind, detail))
        self.result.findings.append(f"{kind}: {detail}")
        if self.snapshot is not None:
            self.cited.add(self.snapshot.path)
        self.session.finding({
            "kind": kind, "cls": cls, "detail": detail, "pc": pc, "seed": self.seed,
            "goal": self.goal.name, "step": self.result.steps, "build": self.worker.build.__dict__,
            "snapshot": str(self.snapshot.path) if self.snapshot else None,
            "keys": list(self.keys), "screen": obs.rows if obs else None,
            "observation": obs.summary() if obs else None})

    def file_asset_load(self, obs: Observation, prompt: str = ASSET_PROMPT) -> None:
        """File a required load that keeps failing (``asset_load_required``):
        the file name it asks for, read from memory, and a snapshot of the
        machine stuck at the prompt."""
        game = self.worker.game
        assert game is not None
        symbols = game.abi.all_symbols

        def byte(name: str) -> int | None:
            symbol = symbols.get(name)
            return None if symbol is None else game.mon.mem_get(symbol[0], 1, game.ram)[0]

        length, lo, hi = byte("alr_len"), byte("alr_name_lo"), byte("alr_name_hi")
        name = b""
        if length and lo is not None and hi is not None:
            name = game.mon.mem_get(hi << 8 | lo, length, game.ram)
        stuck = self.worker.snapshot(f"{self.goal.name}-{self.seed}-s{self.result.steps}-asset",
                                     {"seed": self.seed, "step": self.result.steps, "dlvl": obs.dlvl,
                                      "brain": self.brain.state(), "auditor_command_sp": self.auditor.command_sp})
        if stuck is not None:
            self.snapshot = stuck
        where = f"${hi:02X}{lo:02X}" if lo is not None and hi is not None else "?"
        self.file_finding("asset_load", "game",
                          f"\"{prompt}\" stayed {ASSET_PROMPT_LIMIT} steps: last asset {name!r} "
                          f"(length {length}, at {where}), overlay {byte('current_overlay')}, "
                          f"asset_load_retries {byte('asset_load_retries')} (0: the program-media "
                          f"probe's prompt, not a failed load)", obs)
        self.result.outcome = "finding"

    def check_load_retries(self, obs: Observation) -> None:
        """A repeated disk load (asset_load_retry) is a load the drive failed
        once: filed so it shows, without ending the character."""
        game = self.worker.game
        assert game is not None
        symbol = game.abi.all_symbols.get("asset_load_retries")
        if symbol is None:
            return
        count = game.mon.mem_get(symbol[0], 1, game.ram)[0]
        if self.load_retries is not None and count != self.load_retries:
            self.file_finding("load_retry", "game", f"a disk load was repeated by step {self.result.steps} "
                              f"(asset_load_retries {self.load_retries} -> {count})", obs)
        self.load_retries = count

    def audit(self, obs: Observation, tiles: bytes | None) -> None:
        """File the auditor's findings for this observation (a game finding
        ends the character) and any item prompt the brain did not ask for."""
        for finding in self.auditor.check(obs, tiles):
            self.file_finding(finding.kind, finding.cls, finding.detail, obs)
            if finding.cls == "game":
                self.result.outcome = "finding"
        if obs.mode == Mode.ITEM and not self.brain.expects_item_prompt():
            # Mode.ITEM is only "known" when the brain asked for it.
            self.file_finding("unknown_prompt", "bot", obs.rows[0].strip()[:40] or obs.stage, obs)

    # -- play -------------------------------------------------------------------

    def observe(self, obs: Observation) -> None:
        """Each command stop, before the goal is checked (queue.QueueCharacter)."""

    def noticed(self, obs: Observation, view: View) -> None:
        """Each command stop's view, before the brain decides (queue.QueueCharacter)."""

    def reached(self, obs: Observation) -> bool:
        return self.goal.reached(obs)

    def start(self) -> Observation:
        obs = self.worker.start_at_title()
        game = self.worker.game
        assert game is not None
        game.seed_title(self.seed)
        self.session.event("character_start", seed=self.seed, worker=self.worker.worker_id,
                           goal=self.goal.name)
        return obs

    def press(self, key: int) -> Observation:
        """Feed one key; on an unresponsive emulator, restart from the snapshot and replay."""
        for attempt in range(MAX_RESTARTS_PER_STEP + 1):
            try:
                game = self.worker.game
                assert game is not None
                obs = game.press(key)
                self.keys.append(key)
                return obs
            except GameFault:
                # The finding's keys end with the one that faulted: without
                # it no replay reached the fault (2026-11-07: BBC hangs
                # replayed 50,640 keys from boot without one).
                self.keys.append(key)
                raise
            except (EmulatorUnresponsive, ViceError) as exc:
                self.result.restarts += 1
                self.session.event("emulator_restart", seed=self.seed, step=self.result.steps,
                                   attempt=attempt, error=str(exc))
                if self.snapshot is None or attempt == MAX_RESTARTS_PER_STEP:
                    self.keys.append(key)
                    raise GameFault("hang", f"emulator unresponsive at the same step after "
                                    f"{attempt + 1} attempts: {exc}") from exc
                self.worker.restore(self.snapshot)
                assert self.worker.game is not None
                for replay_key in self.keys:
                    self.worker.game.press(replay_key)
        raise AssertionError("unreachable")

    def reached_kills(self, obs: Observation) -> None:
        """The goal's screen never reaches the brain: its kills, the Balrog's
        on the -more- before "You have won!", are logged here (the first two
        wins left none, so the Monsters panel showed no Balrog slain,
        2026-11-12)."""
        self.brain.note_kills(self.brain.prompt_messages + " " + " ".join(obs.rows[:2]))
        self.log_kills(obs)

    def log_kills(self, obs: Observation) -> None:
        """The brain's kills since the last command screen, as kill events."""
        for name in self.brain.kills:
            self.session.event("kill", seed=self.seed, step=self.result.steps, name=name,
                               dlvl=obs.dlvl, clvl=obs.clvl)
        self.brain.kills.clear()

    def capture_victory(self, obs: Observation) -> None:
        """The win kept as it looks (maintainer, 2026-11-12: the first two
        Balrog kills were seen only as a status line): the winning screen,
        then Shift+Q (claim victory, player_retired) and each screen after it
        to the title, as text and, on the VICE ports, a PNG, in the worker's
        ``victory`` directory. A screen that cannot be taken costs the win
        nothing."""
        out = self.worker.workdir / "victory"
        game = self.worker.game
        try:
            out.mkdir(parents=True, exist_ok=True)
            key, shots = KEY_CLAIM_VICTORY, 0
            for n in range(VICTORY_SCREENS):
                (out / f"{n:02d}.txt").write_text("\n".join(obs.rows) + "\n")
                shots += bool(game and game.screenshot(out / f"{n:02d}.png"))
                if n and obs.mode == Mode.CHARGEN:
                    break   # the title again
                assert game is not None
                obs = game.press(key)
                key = KEY_SPACE
            self.session.event("victory_captured", seed=self.seed, dir=str(out), screens=n + 1, pictures=shots)
        except Exception as exc:   # noqa: BLE001 - never at the win's cost
            self.session.event("victory_capture_failed", seed=self.seed, error=f"{type(exc).__name__}: {exc}")

    def record_fight(self, obs: Observation, final: bool = False) -> None:
        """Each screen of a Balrog battle (Brain.balrog_fight_on) as a PNG in
        the worker's ``balrog_fight`` directory, and the run's last screen
        once there is one, for the queue's animated GIF (queue.keep_fight;
        maintainer, 2026-11-24: "record the screenshots / steps of the entire
        Balrog battle"). A picture that cannot be taken costs the run
        nothing and ends the recording."""
        if self.fight_frames >= FIGHT_FRAMES or not (self.fight_frames if final else self.brain.balrog_fight_on(obs)):
            return
        game = self.worker.game
        try:
            out = self.worker.workdir / "balrog_fight"
            out.mkdir(parents=True, exist_ok=True)
            if game is None or not game.screenshot(out / f"{self.fight_frames:05d}.png"):
                self.fight_frames = FIGHT_FRAMES   # a port with no pictures
                return
            self.fight_frames += 1
        except Exception as exc:   # noqa: BLE001 - never at the run's cost
            self.fight_frames = FIGHT_FRAMES
            self.session.event("fight_frame_failed", seed=self.seed, error=f"{type(exc).__name__}: {exc}")

    def record_item_coverage(self, obs: Observation, decision: dict[str, Any] | None = None) -> None:
        game = self.worker.game
        if game is not None:
            for kind, facts in self.item_coverage.observe(game, obs, decision or {}).items():
                self.session.event(kind, seed=self.seed, step=obs.step, **facts)

    def begin_cast_coverage(self) -> None:
        self.cast_baseline = {name: dict(stats) for name, stats in self.brain.magic.ledger.items()}
        self.inherited_cast = self.brain.magic.casting

    def record_cast_progress(self) -> None:
        # A restored pending cast belongs to the previous run. Its first
        # effect/failure is resolved by decide(), possibly just before a new
        # cast is selected. Preserve that new cast's counter and exclude only
        # the inherited completion.
        if self.inherited_cast is not None and self.brain.magic.casting is not self.inherited_cast:
            name = str(self.inherited_cast["name"])
            stats = self.brain.magic.ledger[name]
            baseline = self.cast_baseline.setdefault(name, {})
            for key in ("effect", "failed", "evidence"):
                baseline[key] = stats.get(key, "" if key == "evidence" else 0)
            self.inherited_cast = None

    def casts_this_run(self) -> dict[str, dict[str, Any]]:
        casts = {}
        for name, stats in self.brain.magic.ledger.items():
            before = self.cast_baseline.get(name, {})
            delta = {key: max(0, stats.get(key, 0) - before.get(key, 0)) for key in ("cast", "failed", "effect")}
            if any(delta.values()):
                if delta["effect"] and not before.get("effect") and stats.get("evidence"):
                    delta["evidence"] = stats["evidence"]
                casts[name] = delta
        return casts

    def play(self) -> Result:
        started = time.monotonic()
        try:
            obs = self.start()
            self.log.start_step = self.result.steps
            self.begin_cast_coverage()
            dlvl_seen: int | None = None
            levels_seen = LevelWatch()
            asset_prompts = 0
            while self.result.steps < self.goal.step_budget:
                game = self.worker.game
                assert game is not None
                self.record_item_coverage(obs)
                tiles = nav.read_map(game) if obs.mode == Mode.COMMAND else None
                if obs.mode == Mode.COMMAND and obs.dlvl != dlvl_seen:
                    dlvl_seen = obs.dlvl
                    self.result.max_dlvl = max(self.result.max_dlvl, obs.dlvl)
                    self.take_snapshot(obs)
                    self.check_load_retries(obs)
                self.audit(obs, tiles)
                if self.result.outcome == "finding":
                    break
                if obs.mode == Mode.COMMAND:
                    self.observe(obs)
                if obs.mode == Mode.COMMAND and self.reached(obs):
                    self.result.outcome = "reached"
                    self.reached_kills(obs)
                    if obs.game_flags & CONSTS["GAME_FLAG_WINNER"][1]:
                        self.record_fight(obs, final=True)
                        self.capture_victory(obs)
                    break
                if obs.mode == Mode.DEATH:
                    self.result.outcome = "died"
                    self.record_fight(obs, final=True)
                    break
                matched_prompt = next(
                    (p for row in obs.rows for p in ASSET_PROMPTS if p in row), None
                ) if obs.mode == Mode.DISMISS else None
                asset_prompts = asset_prompts + 1 if matched_prompt is not None else 0
                if asset_prompts >= ASSET_PROMPT_LIMIT:
                    assert matched_prompt is not None
                    # A required load failing forever: eight Plus/4 build-queue
                    # games sat on "Insert program disk" to their step budgets,
                    # filed as budget-outs (2026-11-07..09). A finding instead,
                    # with what was being loaded and the machine as it stands.
                    self.file_asset_load(obs, prompt=matched_prompt)
                    break
                if obs.mode == Mode.COMMAND:
                    stuck = levels_seen.note(self.result.steps, obs.clvl, obs.dlvl, self.goal.level_steps)
                    if stuck is not None:
                        self.file_finding("no_level", "bot", stuck, obs)
                        break   # a budget-out, as the step budget would have ended it
                    stuck = levels_seen.stuck(self.result.steps, obs.xp, obs.dlvl, self.goal.stuck_steps)
                    if stuck is not None:
                        self.file_finding("stuck", "bot", stuck, obs)
                        break   # a budget-out too: the queue resumes it from its checkpoint
                view = None
                if tiles is not None:
                    # Catalog builds keep 32 dungeon rows, tier builds 57 (core/6502/monster.s).
                    rows = (game.abi.CATALOG_DUNGEON_CREATURES if knowledge.uses_catalog()
                            else game.abi.TIER_DUNGEON_CREATURES)
                    levels = game.mon.mem_get(game.abi.cr_level, rows + game.abi.MAX_TOWN_CREATURES, game.ram)
                    view = build_view(game, obs, tiles, levels)
                    self.noticed(obs, view)
                decision = self.brain.decide(obs, view)
                self.record_cast_progress()
                self.record_item_coverage(obs, decision.as_dict())
                for event in self.brain.events:
                    self.file_finding("stall", "bot", event, obs)
                self.brain.events.clear()
                self.log_kills(obs)
                # The first time this run names or looks at each creature,
                # for the Monsters panel's met column (an invisible Evil Iggy
                # fought for hours left no kill and no death, 2026-11-12).
                for name in self.brain.met:
                    if name not in self.met:
                        self.met.add(name)
                        self.session.event("met", seed=self.seed, step=self.result.steps, name=name,
                                           dlvl=obs.dlvl, clvl=obs.clvl)
                self.brain.met.clear()
                if obs.mode == Mode.COMMAND:
                    loop = self.loops.note(self.result.steps, obs.dlvl, obs.pos, decision.layer, decision.reason)
                    if loop is not None:
                        self.file_finding("loop", "bot", loop, obs)
                # The brain's kit beside each decision: whether a death came
                # with potions or oil left (M5f).
                self.log.decision(obs, {**decision.as_dict(), "clw": self.brain.clw, "oil": self.brain.oil,
                                       "mana": list(self.brain.magic.mana(obs)),
                                       "store": self.brain.at_store if obs.mode == Mode.STORE else None})
                self.record_fight(obs)
                if self.result.steps % CharacterLog.STATUS_EVERY == 0:
                    self.log.status(game, obs, self.result.steps,
                                    {"character_seed": self.seed, "balrog_fight": self.brain.balrog_fight_on(obs)})
                obs = self.press(decision.key)
                self.result.steps += 1
            self.result.dlvl, self.result.clvl = obs.dlvl, obs.clvl
            if self.worker.game is not None:
                self.result.max_resume_wall_s = round(self.worker.game.stats["max_resume_wall"], 3)
                self.log.status(self.worker.game, obs, self.result.steps,
                                {"outcome": self.result.outcome, "balrog_fight": self.brain.balrog_fight_on(obs)})
        except GameFault as fault:
            self.result.outcome = "finding"
            self.file_finding(fault.kind, "game", fault.detail, None, fault.pc)
        finally:
            self.log.close()
            if not self.keep_worker:
                self.worker.stop()
        self.result.wall_s = round(time.monotonic() - started, 2)
        self.session.event("character_end", seed=self.seed, outcome=self.result.outcome,
                           steps=self.result.steps, dlvl=self.result.dlvl)
        return self.result


# -- modes ------------------------------------------------------------------------

def _worker_process(worker_id: int, goal: Goal, session_dir: Path, build: Build,
                    pending: "multiprocessing.Queue[int]", done: "multiprocessing.connection.Connection",
                    stop: Any, stop_on_reach: bool) -> None:
    """One worker in its own process: the brain and the emulator protocol are
    CPU-bound Python, so threads would share one core under the GIL."""
    # SIGTERM (the parent winding down) unwinds like an exception, so the
    # emulator is stopped: VICE runs in its own session and outlives us.
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(1))
    session = SessionLog.attach(session_dir)
    worker: Worker | None = None
    try:
        while True:
            seed = pending.get()
            if seed is None or stop.is_set():
                return
            try:
                worker = worker or Worker(session_dir, worker_id, build=build)
                result = Character(worker, goal, seed, session).play()
            except Exception as exc:   # anything but a GameFault: record it, never drop the seed
                session.event("worker_error", seed=seed, worker=worker_id, error=repr(exc),
                              traceback=traceback.format_exc())
                result = Result(seed, outcome="error", findings=[f"error: {exc!r}"])
                if worker is not None:
                    worker.stop()   # no emulator left holding the worker's port
                worker = None   # a fresh worker for the next seed
            done.send(result.__dict__)
            if result.outcome == "reached" and stop_on_reach:
                stop.set()
    finally:
        if worker is not None:
            worker.stop()


def run_seeds(goal: Goal, seeds: list[int], workers: int, session: SessionLog, build: Build,
              stop_on_reach: bool) -> list[Result]:
    """Play one character per seed on ``workers`` parallel worker processes.

    Every seed gets a result: a character that raised, or whose worker
    process died, is recorded as ``error`` (unless an earlier character
    reached the goal and ``stop_on_reach`` ended the batch).
    """
    context = multiprocessing.get_context("fork")   # inherits goals registered by callers
    pending, stop = context.Queue(), context.Event()
    count = min(workers, len(seeds))
    # One pipe per worker for results. A Queue's put hands the result to a
    # feeder thread, so a worker that died right after a put lost it; a
    # pipe's send is written before it returns.
    pipes = [context.Pipe(duplex=False) for _ in range(count)]
    procs = [context.Process(target=_worker_process, args=(worker_id, goal, session.dir, build,
                                                           pending, pipes[worker_id][1], stop,
                                                           stop_on_reach))
             for worker_id in range(count)]
    for proc in procs:   # fork before the queue's feeder thread starts
        proc.start()
    for _, writer in pipes:
        writer.close()   # only the workers write: a reader sees EOF once they have exited
    readers = [reader for reader, _ in pipes]
    results: list[Result] = []
    try:
        for seed in seeds:
            pending.put(seed)
        for _ in procs:
            pending.put(None)   # one sentinel per worker
        while readers:
            for reader in multiprocessing.connection.wait(readers):
                try:
                    result = Result(**reader.recv())
                except EOFError:
                    readers.remove(reader)
                    continue
                session.character(result.__dict__)
                results.append(result)
    except BaseException:
        stop.set()   # the parent failed: no worker keeps playing on its own
        for proc in procs:
            proc.join(timeout=WIND_DOWN_SECONDS)   # finish the current character
        for proc in procs:
            if proc.is_alive():
                proc.terminate()   # SIGTERM: the worker stops its emulator, then exits
        raise
    finally:
        for proc in procs:
            proc.join()
        for reader, _ in pipes:
            reader.close()
    if not stop.is_set():
        played = {r.seed for r in results}
        dead = [p.exitcode for p in procs if p.exitcode]
        for seed in seeds:
            if seed not in played:   # its worker died without reporting
                result = Result(seed, outcome="error", findings=[f"error: worker exit codes {dead}"])
                session.character(result.__dict__)
                results.append(result)
    return sorted(results, key=lambda r: r.seed)


def session_until_reached(goal: Goal, seed_start: int, workers: int, session: SessionLog,
                          build: Build) -> list[Result]:
    """Unbounded: new characters until one reaches the goal; plateau alerts only notify."""
    results: list[Result] = []
    best, since_best, seed = -1, 0, seed_start
    while True:
        batch = run_seeds(goal, list(range(seed, seed + workers)), workers, session, build, True)
        seed += workers
        results += batch
        for result in batch:
            progress = result.max_dlvl * 100 + result.clvl
            if progress > best:
                best, since_best = progress, 0
            else:
                since_best += 1
                if since_best == PLATEAU_CHARACTERS:
                    session.event("plateau", characters=since_best, best_progress=best)
        if any(r.outcome == "reached" for r in batch):
            return results


def suite_path(goal: str, character: str = DEFAULT_CHARACTER, port: str = C64.name) -> Path:
    """The Half-Troll Warrior's suites are named by goal alone (M0-M4); other
    characters' add the character (§16.4 item 1), and other ports' the port
    (§21.2)."""
    parts = [goal, *([character] if character != DEFAULT_CHARACTER else []),
             *([port] if port != C64.name else [])]
    return SUITES / f"{'-'.join(parts)}.json"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="playtest-session")
    parser.add_argument("--goal", default="enter_dungeon", choices=sorted(GOALS))
    parser.add_argument("--character", choices=sorted(CHARACTERS),
                        help=f"race and class (default {DEFAULT_CHARACTER}); with --regress, "
                             "only that character's suites")
    parser.add_argument("--seeds", help="e.g. 1001-1020 or 5,9,12 (default: qualification seeds)")
    parser.add_argument("--seed-start", type=int, default=1)
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--qualify", action="store_true")
    parser.add_argument("--freeze", action="store_true")
    parser.add_argument("--regress", action="store_true")
    parser.add_argument("--port", default=C64.name, choices=sorted(PORTS),
                        help="the port to play (§21); with --regress, only that port's suites")
    parser.add_argument("--build-out", type=Path, help="alternate build OUT directory")
    parser.add_argument("--name", help="session directory name")
    parser.add_argument("--step-budget", type=int,
                        help="qualify only: cap each character at this many steps instead of "
                             "the goal's budget (quicker iteration rounds; not with --freeze)")
    args = parser.parse_args(argv)

    port = PORTS[args.port]
    build = Build.from_out(args.build_out, port) if args.build_out else Build.shipping(port)
    try:
        check_disk(build)   # once, before any worker: not one boot error per seed
    except StaleDisk as exc:
        print(f"playtest-session: {exc}", file=sys.stderr)
        return 2
    mode = "regress" if args.regress else "qualify" if args.qualify else "session"
    character = args.character or DEFAULT_CHARACTER
    tag = suite_path(args.goal, character, port.name).stem
    name = args.name or f"{time.strftime('%Y%m%d-%H%M%S')}-{mode}-{tag}"
    session = SessionLog(PLAYTEST_OUT / "sessions" / name,
                         {"mode": mode, "goal": args.goal, "character": character, "port": port.name,
                          "build": build_identity(build),
                          "started": time.strftime("%Y-%m-%dT%H:%M:%S")})
    print(f"session: {session.dir}", flush=True)

    ok = True
    if mode == "regress":
        suites = [path for path in sorted(SUITES.glob("*.json"))
                  for suite in (json.loads(path.read_text()),)
                  if args.character in (None, suite.get("character", DEFAULT_CHARACTER))
                  and suite.get("port", C64.name) == port.name]
        report = {}
        ok = bool(suites)   # no frozen suite is no evidence
        for path in suites:
            suite = json.loads(path.read_text())
            goal = dataclasses.replace(for_character(GOALS[suite["goal"]],
                                                     suite.get("character", DEFAULT_CHARACTER)),
                                       step_budget=suite["step_budget"])
            results = run_seeds(goal, suite["seeds"], args.workers, session, build, False)
            passed = sum(r.outcome == "reached" for r in results)
            report[path.stem] = f"{passed}/{len(suite['seeds'])}"
            ok &= passed >= suite.get("required", required(goal, len(suite["seeds"])))
        session.summary["regress"] = report
        print(json.dumps(report))
    elif mode == "qualify":
        goal = for_port(for_character(GOALS[args.goal], character), port)
        if args.step_budget:
            if args.freeze:
                parser.error("--step-budget is for iteration rounds; freeze with the goal's budget")
            goal = dataclasses.replace(goal, step_budget=args.step_budget)
        seeds = parse_seeds(args.seeds) if args.seeds else QUALIFICATION_SEEDS
        results = run_seeds(goal, seeds, args.workers, session, build, False)
        passed = [r.seed for r in results if r.outcome == "reached"]
        need = required(goal, len(seeds))
        ok = len(passed) >= need
        session.summary["qualification"] = {"passed": f"{len(passed)}/{len(seeds)}", "required": need,
                                            "works": ok,
                                            "failed": [r.__dict__ for r in results
                                                       if r.outcome != "reached"]}
        print(f"qualification {goal.name}: {len(passed)}/{len(seeds)} (needs {need})", flush=True)
        if ok and args.freeze and seeds != QUALIFICATION_SEEDS:
            print("not frozen: a suite is the goal's full qualification seed list", flush=True)
        elif ok and args.freeze:
            SUITES.mkdir(parents=True, exist_ok=True)
            suite = {"goal": goal.name, "seeds": seeds, "required": need,
                     "step_budget": goal.step_budget}
            if character != DEFAULT_CHARACTER:
                suite["character"] = character
            if port is not C64:
                suite["port"] = port.name
            write_json(suite_path(goal.name, character, port.name), {**suite,
                                               "frozen": time.strftime("%Y-%m-%d"),
                                               "program_sha256": build_identity(build)["program_sha256"]})
            print(f"froze {suite_path(goal.name, character, port.name).relative_to(ROOT)}")
    else:
        results = session_until_reached(for_port(for_character(GOALS[args.goal], character), port),
                                        args.seed_start, args.workers, session, build)
        reached = [r.seed for r in results if r.outcome == "reached"]
        print(f"goal {args.goal} reached by seed {reached[0]} after {len(results)} characters")
    session.summary["findings"] = session.findings
    session.summary["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    session.save_summary()
    print(f"findings: {session.findings} (see {session.dir / 'findings'})")
    return 0 if ok else 1


def parse_seeds(text: str) -> list[int]:
    seeds: list[int] = []
    for part in text.split(","):
        if "-" in part:
            lo, hi = part.split("-")
            seeds += list(range(int(lo), int(hi) + 1))
        elif part:
            seeds.append(int(part))
    return seeds


if __name__ == "__main__":
    sys.exit(main())
