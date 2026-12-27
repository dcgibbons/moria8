"""Recorder (§6.8): everything a session writes under build/playtest/sessions/<id>/.

- ``summary.json``: goal, mode, seeds, per-character results.
- ``events.jsonl``: character start/end, level entry, findings, restarts, plateau,
  kills ("You have slain the <name>.": name, dlvl, clvl).
- ``w<N>/<goal>/<seed>/trace.jsonl.gz``: every decision. The goal is in the
  path because regression plays the same seeds for every goal.
- ``w<N>/snapshots/<goal>-<seed>-s<step>-dl<N>.vsf`` + ``.brain.json``: level
  entries (written by Worker). Each character keeps only its latest (the
  restart point) and those a finding cites.
- ``findings/<id>.json``: kind, detail, snapshot, and the keys that replay it.
- ``status-w<N>.json``: live worker state for the dashboard.
"""

from __future__ import annotations

import contextlib
import fcntl
import gzip
import json
import threading
import time
import re
from collections import Counter, deque
from collections.abc import Iterator
from pathlib import Path
from typing import Any

from .game import Game, Observation

_LOCK = threading.Lock()


def write_json(path: Path, data: Any) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, indent=1, default=str))
    tmp.replace(path)


class SessionLog:
    """Session-wide files shared by all workers: thread and process safe.

    The owning (parent) process records characters in ``summary.json``;
    worker processes ``attach`` and only append events and findings.
    """

    def __init__(self, session_dir: Path, summary: dict[str, Any] | None, *, owner: bool = True) -> None:
        self.dir = session_dir
        (session_dir / "findings").mkdir(parents=True, exist_ok=True)
        self.owner = owner
        self.summary = summary if summary is not None else {}
        self.summary.setdefault("characters", [])
        if owner:
            self.save_summary()

    @classmethod
    def attach(cls, session_dir: Path) -> "SessionLog":
        """A worker process's view of a session another process owns."""
        return cls(session_dir, None, owner=False)

    @property
    def findings(self) -> int:
        """Findings filed by every process of the session."""
        return len(list((self.dir / "findings").glob("F*.json")))

    @contextlib.contextmanager
    def locked(self) -> Iterator[None]:
        with _LOCK, (self.dir / ".lock").open("a") as fh:
            fcntl.flock(fh, fcntl.LOCK_EX)
            yield

    def event(self, kind: str, **data: Any) -> None:
        line = json.dumps({"t": round(time.time(), 2), "kind": kind, **data}, default=str)
        with self.locked(), (self.dir / "events.jsonl").open("a") as fh:
            fh.write(line + "\n")

    def character(self, result: dict[str, Any]) -> None:
        if not self.owner:
            return   # the owning process records results it collects from workers
        with self.locked():
            self.summary["characters"].append(result)
            write_json(self.dir / "summary.json", self.summary)

    def save_summary(self) -> None:
        if not self.owner:
            return
        with self.locked():
            write_json(self.dir / "summary.json", self.summary)

    def finding(self, record: dict[str, Any]) -> Path:
        with self.locked():
            record["id"] = f"F{self.findings + 1:04d}"
            path = self.dir / "findings" / f"{record['id']}.json"
            write_json(path, record)
        self.event("finding", id=record["id"], finding_kind=record["kind"], cls=record["cls"],
                   detail=record["detail"], seed=record["seed"], step=record["step"])
        return path


class Activity:
    """Count preparation transitions, rather than every walk toward a shop."""

    def __init__(self) -> None:
        self.layers: Counter[str] = Counter()
        self.trips: Counter[str] = Counter()
        self.stores: Counter[str] = Counter()
        self.depth: int | None = None
        self.need: str | None = None
        self.trip: str | None = None
        self.store: str | None = None

    def note(self, depth: int, mode: str, decision: dict[str, Any]) -> None:
        layer = decision.get("layer", "unknown")
        self.layers[layer] += 1
        if depth == 0 and self.depth == 1 and self.trip:
            self.trips[self.trip] += 1
            self.trip = None
            self.need = None
        if depth == 1 and self.depth == 0:
            self.trip, self.need = self.need, None
        elif depth > 1:
            self.trip = self.need = None
        if depth == 0:
            match = re.match(r"short of (.+?) with ", decision.get("reason", ""))
            if layer == "restock" and match:
                self.need = match.group(1)
            elif layer != "restock":
                self.need = None
        store = str(decision["store"]) if mode == "STORE" and decision.get("store") is not None else None
        if store is not None and store != self.store:
            self.stores[store] += 1
        self.store, self.depth = store, depth

    def summary(self) -> dict[str, Any]:
        return {"layers": dict(self.layers), "restock_trips": dict(self.trips), "store_visits": dict(self.stores)}


class CharacterLog:
    """Per-character trace and live dashboard status for one worker."""

    STATUS_EVERY = 10
    FLUSH_SECONDS = 5.0

    def __init__(self, session: SessionLog, worker: int, seed: int, goal: str) -> None:
        self.session = session
        self.worker = worker
        self.seed = seed
        self.goal = goal
        self.dir = session.dir / f"w{worker}" / goal / str(seed)
        self.dir.mkdir(parents=True, exist_ok=True)
        self.trace = gzip.open(self.dir / "trace.jsonl.gz", "wt", compresslevel=1)
        self.recent: deque[dict[str, Any]] = deque(maxlen=30)
        self.started = time.monotonic()
        self.start_step: int | None = None
        self.flush_after = self.started + self.FLUSH_SECONDS
        self.activity = Activity()

    def decision(self, obs: Observation, decision: dict[str, Any]) -> None:
        self.activity.note(obs.dlvl, obs.mode.value, decision)
        if self.start_step is None:
            self.start_step = obs.step
        entry = {"step": obs.step, "mode": obs.mode.value, "stage": obs.stage, "dlvl": obs.dlvl,
                 "pos": list(obs.pos), "hp": obs.hp,
                 "msg": " | ".join(r.strip() for r in obs.rows[:2] if r.strip()),
                 # Row 21 too: hunger, Poisoned and Search* are there since
                 # 2026-11-12 (dashboard: a starvation death reads "Weak").
                 "status": obs.rows[23].strip(), "states": obs.rows[21].strip(), **decision}
        self.trace.write(json.dumps(entry) + "\n")
        now = time.monotonic()
        if now >= self.flush_after:
            self.trace.flush()
            self.flush_after = now + self.FLUSH_SECONDS
        self.recent.append(entry)

    def status(self, game: Game, obs: Observation, steps: int, extra: dict[str, Any]) -> None:
        colors = game.colors()
        elapsed = time.monotonic() - self.started
        run_steps = max(0, steps - self.start_step) if self.start_step is not None else 0
        write_json(self.session.dir / f"status-w{self.worker}.json", {
            "worker": self.worker, "seed": self.seed, "goal": self.goal, "port": game.port.name, "steps": steps,
            "run_steps": run_steps, "steps_per_s": round(run_steps / elapsed, 1) if elapsed else 0,
            "activity": self.activity.summary(),
            **obs.summary(), **extra,
            "rows": obs.rows, "colors": colors.hex(),
            "decisions": list(self.recent), "updated": round(time.time(), 1)})

    def close(self) -> None:
        self.trace.close()
