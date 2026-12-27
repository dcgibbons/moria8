"""``make playtest-dashboard`` (§6.9): stdlib HTTP server on 127.0.0.1:8064.

Serves playtest/dashboard/index.html and a read-only JSON API over the session
directories. It only reads files, so it can never affect a running session.

A round is the set of sessions named ``<round>-<goal>-<character>`` (for
example ``m5b-r36b-clvl10-human-priest``); the page shows one round's suites
side by side, every worker's live screen, depth over steps, causes of death,
and the scores of earlier rounds of the same project.

- ``/api/overview[?round=R]``: the round (default: the newest), its suites,
  the round list and the project's history.
- ``/api/worker?session=S&worker=N``: one worker's status with its decisions,
  and the HP and mana of its last ``TIMELINE`` steps.
- ``/api/milestone``: every race and class on the M5 goals: frozen or not,
  its bar, and the latest full result.
- ``/api/ports``: M6's coverage map (§21.4): the primary characters on each
  port's goals, frozen or not, the latest full result and when it ran.
- ``/api/disk``: the disk scenarios (§22, ``make playtest-disk``): each
  port's latest run, scenario by scenario, live while it runs.
- ``/api/queue``: the continuous queue (§23.6): the service and the build it
  plays, each platform's cycle grid, live runs, subqueues, the feature
  counts and difficulty ratings from every run's record.
- ``/api/queue_run?id=R``: one live queue run's focus view.
"""

from __future__ import annotations

import argparse
import gzip
import json
import math
import sqlite3
import statistics
import re
import subprocess
import sys
import threading
import time
import zlib
from collections import OrderedDict, deque
from contextlib import closing, contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

from . import knowledge
from . import records as run_records
from .goals import (CHARACTER_BARS, CHARACTERS, CLASS_BARS, CLASSES, GOALS, QUALIFICATION_SEEDS, RACE_KEYS,
                    for_character, required)
from .launch import PLAYTEST_OUT, ROOT
from .ports import C64, PORTS

INDEX = ROOT / "playtest" / "dashboard" / "index.html"
SESSIONS = PLAYTEST_OUT / "sessions"
DISK_RUNS = PLAYTEST_OUT / "disk"            # make playtest-disk: <time>-<port>/summary.json
LIVE_SECONDS = 300   # a round that wrote within this is running
SUITES = ROOT / "playtest" / "suites"
MILESTONE_GOALS = ("clvl10", "reach_dl8")   # M4 and M5 (§16)
PORT_GOALS = ("clvl5", "reach_dl5")          # M6 (§21.2)
PORT_CHARACTERS = ("half-troll-warrior", "human-warrior", "human-priest", "human-mage", "human-rogue")
DEFAULT_CHARACTER = "half-troll-warrior"     # suites named by goal alone (session.suite_path)
TIMELINE = 400                               # steps of HP and mana the focus view draws
NOW = PLAYTEST_OUT / "now.json"              # {"text": ...}: what the current runs are for
STATUS = re.compile(r"(?:HP|H):\s*(-?\d+)/(\d+)\s+(?:MP|M):\s*(\d+)/(\d+)")
# Names may hold lowercase words ("White Worm mass"), never "the" (a name
# clipped at the line end, "the Ko | the Kobold hits you").
KILLER = re.compile(r"[Tt]he ([A-Z][\w'-]*(?:,? (?!the\b)[\w'-]+)*?) "
                    r"(?:hits|bites|touches|stings|claws|crushes|kicks|casts|breathes|gazes|spits|butts|crawls"
                    r"|poisons|confuses|paralyzes|frightens)")
_cache: dict[tuple, Any] = {}
_file_cache_keys: dict[Any, tuple] = {}
_file_cache_seq: dict[Any, int] = {}
_cache_lock = threading.Lock()
_CACHE_MISS = object()


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return None


def _cache_get_or_set(slot: Any, key: tuple, build) -> Any:
    """Return a cached value for ``key`` or build and replace ``slot``'s prior key."""
    with _cache_lock:
        val = _cache.get(key, _CACHE_MISS)
        if val is not _CACHE_MISS:
            return val
        seq = _file_cache_seq.get(slot, 0) + 1
        _file_cache_seq[slot] = seq
    built = build()
    with _cache_lock:
        existing = _cache.get(key, _CACHE_MISS)
        if existing is not _CACHE_MISS:
            return existing
        if _file_cache_seq.get(slot) != seq:
            return built
        previous = _file_cache_keys.get(slot)
        if previous is not None and previous != key:
            _cache.pop(previous, None)
        _file_cache_keys[slot] = key
        _cache[key] = built
        return built


def cached(path: Path, build):
    """``build(path)``, remembered until the file changes. Keyed by the
    builder too: two readers of one file (runs.jsonl's records and its death
    counts) each keep their own."""
    try:
        st = path.stat()
    except OSError:
        return None
    slot = (str(path), build.__qualname__)
    key = (*slot, (st.st_mtime_ns, st.st_size))
    return _cache_get_or_set(slot, key, lambda: build(path))


def split_name(name: str) -> tuple[str, str, str] | None:
    """``(round, goal, character)`` of a session directory name."""
    for goal in sorted(GOALS, key=len, reverse=True):
        marker = f"-{goal}"
        at = name.find(marker + "-")
        if at > 0:
            return name[:at], goal, name[at + len(marker) + 1:]
        if name.endswith(marker):
            return name[:-len(marker)], goal, "half-troll-warrior"
    return None


def bar(goal: str, character: str) -> int:
    if goal not in GOALS or character not in CHARACTERS:
        return 16
    return required(for_character(GOALS[goal], character), len(QUALIFICATION_SEEDS))


def session_parts(path: Path) -> tuple[str, str, str] | None:
    """``(round, goal, character)``: the goal and character the session
    recorded in its summary, the round its name less those; a summary
    without them falls back to the name (``split_name``). Names put the
    character before the goal or after it, or leave it out (M5d and M5e
    sessions showed as Half-Troll Warriors, 2026-10-26)."""
    summary = read_json(path / "summary.json") or {}
    goal, character = summary.get("goal"), summary.get("character")
    if goal not in GOALS or character not in CHARACTERS:
        return split_name(path.name)
    round_name = path.name
    for token in (character, goal):
        round_name = re.sub(rf"(^|-){re.escape(token)}(?=-|$)", "", round_name)
    return round_name, goal, character


def sessions() -> list[tuple[Path, str, str, str]]:
    found = []
    for path in SESSIONS.glob("*"):
        if not path.is_dir() or not (path / "summary.json").exists():
            continue
        parts = session_parts(path)
        if parts:
            found.append((path, *parts))
    return found


def mtime(path: Path) -> float:
    newest = (path / "summary.json").stat().st_mtime
    for status in path.glob("status-w*.json"):
        newest = max(newest, status.stat().st_mtime)
    return newest


def depth_series(events: Path) -> dict[str, list[list[int]]]:
    """Per seed, [step, dlvl] at each level entry where the depth changed."""
    series: dict[str, list[list[int]]] = {}
    try:
        lines = events.read_text().splitlines()
    except OSError:
        return series
    for line in lines:
        if '"level_entry"' not in line:
            continue
        event = json.loads(line)
        points = series.setdefault(str(event["seed"]), [])
        if not points or points[-1][1] != event["dlvl"]:
            points.append([event["step"], event["dlvl"]])
    return series


KILLS_SINCE = "20261111-1500"   # runs from here on log kill events (session.py)
MET_SINCE = "20261112-0215"     # ... and met events: a creature named or looked at


def kill_counts(events: Path) -> dict[str, int]:
    """Per creature name, the run's ``kill`` events (session: "You have slain
    the <name>."), names as the game prints them: the first runs logged
    cut-off ones ("Metallic Blue Centipethe Giant Static Ant misses you")."""
    counts: dict[str, int] = {}
    try:
        lines = events.read_text().splitlines()
    except OSError:
        return counts
    for line in lines:
        if '"kill"' not in line:
            continue
        name = json.loads(line).get("name")
        if name:
            name = knowledge.creature_name(name)
            counts[name] = counts.get(name, 0) + 1
    return counts


def met_names(events: Path) -> list[str]:
    """The creatures a run met: its ``met`` events (session: the first time
    the run named or looked at each)."""
    try:
        lines = events.read_text().splitlines()
    except OSError:
        return []
    return sorted({json.loads(line).get("name") for line in lines if '"met"' in line} - {None})


def queue_group(queue: str | None) -> str:
    """The Balrog queue, the build queue, or everything else (the main
    queue and subqueues)."""
    return queue if queue in ("balrog", "build") else "other"


def deaths(runs: Path) -> list[tuple[str, str, str]]:
    """Each death the queue recorded: (run id, cause, queue group)."""
    return [(record.get("id") or "", cause, queue_group(record.get("queue"))) for record in queue_records(runs)
            if record.get("outcome") == "died" and (cause := (record.get("death") or {}).get("cause"))]


def death_counts(runs: Path, since: str = "") -> dict[str, dict[str, int]]:
    """Per creature, the characters it killed, by queue group, over the runs
    the queue recorded from ``since`` (a run id prefix) on."""
    out: dict[str, dict[str, int]] = {}
    for run_id, cause, key in cached(runs, deaths) or []:
        if run_id[:len(since)] < since:
            continue
        group = out.setdefault(cause, {})
        group[key] = group.get(key, 0) + 1
    return out


def monster_stats(home: Path, since: str = "") -> dict[str, Any]:
    """The Monsters panel: per creature, how many runs slew it (kill events,
    by queue group), how many runs met it (met events) and how many
    characters it has killed (run records): runs alike, so slain and met
    compare (maintainer, 2026-11-12: Evil Iggy, 69 kills in 22 runs, showed
    more kills than the 53 runs that met him). Kills count from
    KILLS_SINCE, meetings from MET_SINCE, deaths from the first run, all
    from ``since`` (config "stats_since") when later: a fresh start, the
    runs before it kept (maintainer, 2026-11-15, after 708f3df's 370 items:
    "archive all the stats ... especially the monsters grid")."""
    kills_since, met_since = max(KILLS_SINCE, since), max(MET_SINCE, since)
    creatures: dict[str, dict[str, dict[str, int]]] = {}
    def entry(name: str) -> dict[str, dict[str, int]]:
        return creatures.setdefault(name, {"slain": {}, "met": {}, "killed": {}})
    runs = met_runs = 0
    for events in home.glob("runs/*/events.jsonl"):
        if events.parent.name[:len(kills_since)] < kills_since:
            continue
        counts = cached(events, kill_counts) or {}
        met = (cached(events, met_names) or []) if events.parent.name[:len(met_since)] >= met_since else []
        if not (counts or met):
            continue
        runs += bool(counts)
        met_runs += bool(met)
        job = cached(events.parent / "job.json", read_json) or {}
        key = queue_group(job.get("queue") or ("balrog" if "-balrog-" in events.parent.name else None))
        for name in counts:
            slain = entry(name)["slain"]
            slain[key] = slain.get(key, 0) + 1
        for name in met:
            seen = entry(name)["met"]
            seen[key] = seen.get(key, 0) + 1
    shipped = set(knowledge.creature_names())
    for name, killed in death_counts(home / "runs.jsonl", since).items():
        if name in shipped:   # not poison, traps, starvation or "caster's spell"
            entry(name)["killed"] = killed
    return {"creatures": creatures, "runs": runs, "met_runs": met_runs, "since": kills_since,
            "met_since": met_since}


COVERAGE_QUEUES = ("build", "balrog")   # the queues still playing (the M7 main queue ended 2026-11-07)
COVERAGE_PORT = "c64"                     # the Balrog queue's port: its catalog's creatures
NOT_USED = ("ICAT_GOLD", "ICAT_JUNK")     # picked up, never used


_creatures_lock = threading.Lock()
_creatures_cache: list[str] | None = None


def coverage_creatures() -> list[str]:
    """The catalog's unique creatures, by name: COVERAGE_PORT's build, the
    process's port restored after."""
    global _creatures_cache
    with _creatures_lock:
        if _creatures_cache is None:
            before = knowledge.uses_catalog()
            knowledge.use_port(COVERAGE_PORT)
            raw = list(knowledge.catalog_names()) if knowledge.uses_catalog() else list(knowledge.creature_names())
            if not before:
                knowledge.use_port("")
            _creatures_cache = list(dict.fromkeys(raw))
        return list(_creatures_cache)


def release_id(build: str) -> str:
    """Return the game-commit release prefix for ``build``, stripping any ``-bot-<hash>`` suffix."""
    return build.split("-bot-", 1)[0] if build else ""


def _build_matches(record_build: str, target: str) -> bool:
    if not target:
        return True
    if "-bot-" in target:
        return record_build == target
    return record_build == target or release_id(record_build) == target


def _safe_path_part(value: str) -> bool:
    return bool(value) and "/" not in value and "\\" not in value and ".." not in value


def _safe_ts(val: Any, fallback: float = 0.0) -> float:
    if isinstance(val, (int, float)) and not isinstance(val, bool):
        return float(val)
    if isinstance(val, str):
        try:
            return float(val)
        except ValueError:
            return fallback
    return fallback


def _safe_mtime(path: Path) -> float:
    try:
        return path.stat().st_mtime
    except OSError:
        return 0.0


_cov_session_local = threading.local()


@contextmanager
def coverage_session(skip_details_for: set[str] | frozenset[str] = frozenset()):
    """Reuse one split-release pass between ``coverage()`` and ``coverage_by_release()``."""
    prev = getattr(_cov_session_local, "bundle", None)
    slot: dict[str, Any] = {"skip": frozenset(skip_details_for)}
    _cov_session_local.bundle = slot
    try:
        yield slot
    finally:
        _cov_session_local.bundle = prev


def _index_build_specs(home: Path) -> dict[str, Path]:
    specs: dict[str, Path] = {}
    builds_dir = home / "builds"
    if not builds_dir.is_dir():
        return specs
    try:
        children = sorted(builds_dir.iterdir())
    except OSError:
        return specs
    for child in children:
        spec = child / "platforms/shared/item_catalog/item_catalog_spec.json"
        if spec.is_file():
            specs.setdefault(child.name, spec)
            specs.setdefault(release_id(child.name), spec)
    return specs


def _resolve_catalog(
    home: Path,
    build: str = "",
    cache: dict[str, tuple[dict[int, Any], str, set[str]]] | None = None,
    build_specs: dict[str, Path] | None = None,
) -> tuple[dict[int, Any], str, set[str]]:
    rel = release_id(build)
    spec: Path | None = None
    if build_specs is not None:
        for candidate in (build, rel):
            if _safe_path_part(candidate) and candidate in build_specs:
                spec = build_specs[candidate]
                break
    else:
        for candidate in (build, rel):
            if not _safe_path_part(candidate):
                continue
            p = home / "builds" / candidate / "platforms/shared/item_catalog/item_catalog_spec.json"
            if p.exists():
                spec = p
                break
        if spec is None and _safe_path_part(rel):
            builds_dir = home / "builds"
            if builds_dir.is_dir():
                for child in sorted(builds_dir.glob(f"{rel}-bot-*")):
                    p = child / "platforms/shared/item_catalog/item_catalog_spec.json"
                    if p.exists():
                        spec = p
                        break
    key = str(spec) if spec is not None else ""
    if cache is not None and key in cache:
        return cache[key]
    cat = knowledge.item_catalog(spec)
    sig = knowledge.item_catalog_signature(spec)
    usable_ids = {str(item.id) for item in cat.values() if item.category not in NOT_USED}
    val = (cat, sig, usable_ids)
    if cache is not None:
        cache[key] = val
    return val


def _new_cov_bucket(
    klass: str,
    catalog: dict[int, Any],
    catalog_sig: str,
    monsters_list: list[str],
    counters: tuple[str, ...],
) -> dict[str, Any]:
    spells: dict[str, dict[str, Any]] = {}
    for caster in CLASSES:
        if klass and caster != klass:
            continue
        for name, level in knowledge.spells(caster).items():
            entry = spells.setdefault(name, {"classes": {}, "cast": 0, "effect": 0,
                "run_cast": 0, "run_effect": 0, "scenario_cast": 0, "scenario_effect": 0,
                "legacy_cast": 0, "legacy_effect": 0, "by_class": {}})
            entry["classes"][caster] = level
            entry["by_class"][caster] = {"cast": 0, "effect": 0, "run_cast": 0, "run_effect": 0,
                                         "legacy_cast": 0, "legacy_effect": 0,
                                         "scenario_cast": 0, "scenario_effect": 0}
    items_by_id = {str(item.id): {"name": item.name, "category": item.category[5:].lower(),
                    **dict.fromkeys(counters, 0), "egos": {}, "verbs": {},
                    "natural": dict.fromkeys(counters, 0), "controlled": dict.fromkeys(counters, 0)}
                   for item in catalog.values() if item.category not in NOT_USED}
    return {
        "light": False, "spells": spells, "items_by_id": items_by_id, "catalog_sig": catalog_sig,
        "unidentified_ids": {}, "foreign_catalogs": {}, "outcome_logs": 0,
        "scenario_count": 0, "run_count": 0, "dimensions": {},
        "monster_stats": {}, "monsters_list": monsters_list,
        "builds": set(), "commit": "", "latest": 0.0, "run_latest": 0.0,
    }


def _new_light_bucket(
    catalog_sig: str,
    usable_ids: set[str],
    spells_total: int,
    monsters_total: int,
    known_spell_cells: set[tuple[str, str]],
    known_monsters: set[str],
) -> dict[str, Any]:
    return {
        "light": True, "catalog_sig": catalog_sig, "usable_ids": usable_ids,
        "known_spell_cells": known_spell_cells, "known_monsters": known_monsters,
        "spells_done": set(), "spells_total": spells_total,
        "items_done": set(), "items_total": len(usable_ids),
        "monsters_done": set(), "monsters_total": monsters_total,
        "scenario_count": 0, "run_count": 0,
        "builds": set(), "commit": "", "latest": 0.0, "run_latest": 0.0,
    }


def _note_release_meta(bucket: dict[str, Any], record: dict[str, Any], ts: float, *, is_run: bool = False) -> None:
    rec_build = record.get("build") or ""
    if rec_build:
        bucket["builds"].add(rec_build)
    commit = record.get("commit") or ""
    if len(commit) > len(bucket["commit"]):
        bucket["commit"] = commit
    if ts > bucket["latest"]:
        bucket["latest"] = ts
    if is_run and ts > bucket["run_latest"]:
        bucket["run_latest"] = ts


def _add_spell_record(
    bucket: dict[str, Any], record: dict[str, Any], *, include_legacy_in_effect: bool, ts: float = 0.0
) -> None:
    is_scenario = record.get("queue") == "scenario"
    _note_release_meta(bucket, record, ts, is_run=not is_scenario)
    if is_scenario:
        bucket["scenario_count"] += 1
    else:
        bucket["run_count"] += 1
    caster = record.get("character", "").rsplit("-", 1)[-1]
    casts = (record.get("features") or {}).get("casts") or {}
    if bucket["light"]:
        legacy = (record.get("features") or {}).get("casts_scope") != "run"
        if is_scenario and not record.get("passed"):
            return
        if not is_scenario and legacy and not include_legacy_in_effect:
            return
        for name, cast in casts.items():
            cell = (name, caster)
            if cell in bucket["known_spell_cells"] and cast.get("effect"):
                bucket["spells_done"].add(cell)
        return
    dimension = (record.get("platform") or "", record.get("build") or "", caster)
    bucket["dimensions"][dimension] = bucket["dimensions"].get(dimension, 0) + 1
    legacy = (record.get("features") or {}).get("casts_scope") != "run"
    spells = bucket["spells"]
    for name, cast in casts.items():
        if name not in spells:
            continue
        entry = spells[name]
        cell = entry["by_class"].get(caster)
        for key in ("cast", "effect"):
            value = int(bool(cast.get(key, 0)))
            if is_scenario:
                if key == "effect" and not record.get("passed"):
                    value = 0
                entry["scenario_" + key] += value
                if cell is not None:
                    cell["scenario_" + key] += value
                continue
            if legacy:
                entry["legacy_" + key] += value
                if cell is not None:
                    cell["legacy_" + key] += value
            else:
                entry["run_" + key] += value
                if cell is not None:
                    cell["run_" + key] += value
            if not legacy or include_legacy_in_effect:
                entry[key] += value
                if cell is not None:
                    cell[key] += value


def _add_item_evidence(
    bucket: dict[str, Any], evidence: dict[str, Any], counters: tuple[str, ...], ts: float = 0.0
) -> None:
    is_scenario = evidence.get("queue") == "scenario"
    _note_release_meta(bucket, evidence, ts, is_run=not is_scenario)
    if evidence.get("catalog") != bucket["catalog_sig"]:
        if not bucket["light"]:
            bucket["outcome_logs"] += 1
            signature = evidence.get("catalog") or "unknown"
            bucket["foreign_catalogs"][signature] = bucket["foreign_catalogs"].get(signature, 0) + 1
        return
    if bucket["light"]:
        if is_scenario and not evidence.get("passed"):
            return
        usable = bucket["usable_ids"]
        for item_id, counts in evidence.get("items", {}).items():
            if item_id in usable and counts.get("effect_verified", 0):
                bucket["items_done"].add(item_id)
        return
    bucket["outcome_logs"] += 1
    items_by_id = bucket["items_by_id"]
    for item_id, counts in evidence.get("items", {}).items():
        if item_id not in items_by_id:
            bucket["unidentified_ids"][item_id] = counts
            continue
        entry = items_by_id[item_id]
        source = "controlled" if is_scenario else "natural"
        for key in counters:
            count = counts.get(key, 0)
            if source == "controlled" and key == "effect_verified" and not evidence.get("passed"):
                count = 0
            entry[key] += count
            entry[source][key] += count
        for key in ("egos", "verbs"):
            for name, count in counts.get(key, {}).items():
                entry[key][name] = entry[key].get(name, 0) + count


def _add_monster_events(bucket: dict[str, Any], slain: dict[str, int], met: list[str]) -> None:
    if bucket["light"]:
        known = bucket["known_monsters"]
        done = bucket["monsters_done"]
        for name in slain:
            if name in known:
                done.add(name)
        for name in met:
            if name in known:
                done.add(name)
        return
    stats = bucket["monster_stats"]
    for field, names in (("slain", slain), ("met", met)):
        for name in names:
            entry = stats.setdefault(name, {"met": 0, "slain": 0})
            entry[field] += 1


def _cov_counts(bucket: dict[str, Any], *, include_legacy: bool) -> dict[str, int]:
    if bucket["light"]:
        return {
            "spells_done": len(bucket["spells_done"]), "spells_total": bucket["spells_total"],
            "items_done": len(bucket["items_done"]), "items_total": bucket["items_total"],
            "monsters_done": len(bucket["monsters_done"]), "monsters_total": bucket["monsters_total"],
        }
    spells_total = 0
    spells_done = 0
    for s in bucket["spells"].values():
        for cell in s["by_class"].values():
            spells_total += 1
            if cell["run_effect"] or cell["scenario_effect"] or (include_legacy and cell["legacy_effect"]):
                spells_done += 1
    items_total = len(bucket["items_by_id"])
    items_done = sum(1 for it in bucket["items_by_id"].values() if it["effect_verified"])
    monsters_total = len(bucket["monsters_list"])
    stats = bucket["monster_stats"]
    monsters_done = sum(1 for m in bucket["monsters_list"]
                        if (stats.get(m) or {}).get("met") or (stats.get(m) or {}).get("slain"))
    return {
        "spells_done": spells_done, "spells_total": spells_total,
        "items_done": items_done, "items_total": items_total,
        "monsters_done": monsters_done, "monsters_total": monsters_total,
    }


def _finalize_cov_bucket(
    bucket: dict[str, Any], *, platform: str, build: str, klass: str
) -> dict[str, Any]:
    stats = bucket["monster_stats"]
    monsters = {name: {"met": stats.get(name, {}).get("met", 0),
                       "slain": stats.get(name, {}).get("slain", 0)}
                for name in bucket["monsters_list"]}
    return {
        "spells": bucket["spells"], "items_by_id": bucket["items_by_id"],
        "unidentified_ids": bucket["unidentified_ids"],
        "catalog": bucket["catalog_sig"], "foreign_catalogs": bucket["foreign_catalogs"],
        "monsters": monsters,
        "runs": bucket["run_count"],
        "runs_with_item_outcomes": bucket["outcome_logs"],
        "controlled_scenarios": bucket["scenario_count"],
        "queues": list(COVERAGE_QUEUES),
        "scope": {"platform": platform, "build": build, "class": klass},
        "scopes": [{"platform": p, "build": b, "class": c, "records": n}
                   for (p, b, c), n in sorted(bucket["dimensions"].items())],
    }


def _collect_coverage(
    home: Path,
    *,
    platform: str = "",
    build: str = "",
    klass: str = "",
    split_releases: bool = False,
    light_releases: bool = False,
    skip_details_for: frozenset[str] = frozenset(),
) -> tuple[dict[str, Any], dict[str, dict[str, Any]]]:
    from .item_coverage import COUNTERS

    def selected(record: dict[str, Any]) -> bool:
        return (record.get("queue") in (*COVERAGE_QUEUES, "scenario")
                and (not platform or record.get("platform") == platform)
                and _build_matches(record.get("build") or "", build)
                and (not klass or record.get("character", "").rsplit("-", 1)[-1] == klass))

    runs = [r for r in cached(home / "runs.jsonl", queue_records) or [] if selected(r)]
    scenario_items: list[tuple[Path, dict[str, Any]]] = []
    for path in home.glob("scenarios/*/result.json"):
        if (r := cached(path, read_json)) and selected(r):
            scenario_items.append((path, r))
    cat_cache: dict[str, tuple[dict[int, Any], str, set[str]]] = {}
    build_specs = _index_build_specs(home)
    monsters_list = list(dict.fromkeys(coverage_creatures()))
    catalog, catalog_signature, _ = _resolve_catalog(home, build, cat_cache, build_specs)
    overall = _new_cov_bucket(klass, catalog, catalog_signature, monsters_list, COUNTERS)
    known_spell_cells = {
        (name, caster) for name, entry in overall["spells"].items() for caster in entry["by_class"]
    }
    known_monsters = set(monsters_list)
    by_rel: dict[str, dict[str, Any]] = {}

    def rel_bucket(record: dict[str, Any]) -> dict[str, Any] | None:
        if not split_releases:
            return None
        rel = release_id(record.get("build") or "")
        if not rel:
            return None
        if rel not in by_rel:
            rcat, rsig, r_usable = _resolve_catalog(home, rel, cat_cache, build_specs)
            if light_releases or rel in skip_details_for:
                by_rel[rel] = _new_light_bucket(
                    rsig, r_usable, len(known_spell_cells), len(monsters_list),
                    known_spell_cells, known_monsters,
                )
            else:
                by_rel[rel] = _new_cov_bucket(klass, rcat, rsig, monsters_list, COUNTERS)
        return by_rel[rel]

    include_legacy = not build
    seen_runs: dict[str, str] = {}
    for r in runs:
        ts = _safe_ts(r.get("ended"), _safe_ts(r.get("started"), 0.0))
        _add_spell_record(overall, r, include_legacy_in_effect=include_legacy, ts=ts)
        rel = release_id(r.get("build") or "")
        if (rb := rel_bucket(r)) is not None:
            _add_spell_record(rb, r, include_legacy_in_effect=False, ts=ts)
        seen_runs[r["id"]] = rel
    for path, r in scenario_items:
        ts = _safe_ts(r.get("ended"), _safe_ts(r.get("started"), 0.0))
        if not ts and split_releases:
            ts = _safe_mtime(path)
        _add_spell_record(overall, r, include_legacy_in_effect=include_legacy, ts=ts)
        if (rb := rel_bucket(r)) is not None:
            _add_spell_record(rb, r, include_legacy_in_effect=False, ts=ts)
    for path in (*home.glob("runs/*/item-coverage.json"), *home.glob("scenarios/*/item-coverage.json")):
        evidence = cached(path, read_json) or {}
        if not selected(evidence):
            continue
        ts = _safe_ts(evidence.get("ended"), _safe_ts(evidence.get("started"), 0.0))
        if not ts and split_releases and evidence.get("queue") == "scenario":
            ts = _safe_mtime(path)
        _add_item_evidence(overall, evidence, COUNTERS, ts=ts)
        if (rb := rel_bucket(evidence)) is not None:
            _add_item_evidence(rb, evidence, COUNTERS, ts=ts)
    for run_id, rel in seen_runs.items():
        events = home / "runs" / run_id / "events.jsonl"
        slain = cached(events, kill_counts) or {}
        met = cached(events, met_names) or []
        _add_monster_events(overall, slain, met)
        if split_releases and rel in by_rel:
            _add_monster_events(by_rel[rel], slain, met)
    return overall, by_rel


def coverage(home: Path, *, platform: str = "", build: str = "", klass: str = "") -> dict[str, Any]:
    """Build/Balrog evidence, optionally scoped to an exact build or release, port and class."""
    split_releases = not build
    sess = getattr(_cov_session_local, "bundle", None)
    use_full_session = split_releases and sess is not None and not platform and not klass
    skip_rels = sess.get("skip", frozenset()) if use_full_session else frozenset()
    overall, by_rel = _collect_coverage(
        home, platform=platform, build=build, klass=klass,
        split_releases=split_releases, light_releases=not use_full_session,
        skip_details_for=skip_rels,
    )
    out = _finalize_cov_bucket(overall, platform=platform, build=build, klass=klass)
    if split_releases:
        releases: list[dict[str, Any]] = []
        for rel, bucket in sorted(
            by_rel.items(),
            key=lambda kv: (1 if kv[1]["run_latest"] > 0 else 0, kv[1]["run_latest"] or kv[1]["latest"], kv[0]),
            reverse=True,
        ):
            commit = bucket["commit"] or rel
            counts = _cov_counts(bucket, include_legacy=False)
            releases.append({
                "release": rel, "commit": commit, "tags": commit_tags(commit),
                "subject": commit_subject(commit), "builds": sorted(bucket["builds"]),
                "latest": bucket["run_latest"] or bucket["latest"], "runs": bucket["run_count"],
                "scenarios": bucket["scenario_count"], **counts,
            })
        out["releases"] = releases
        out["default_release"] = releases[0]["release"] if releases else ""
        if use_full_session:
            sess["by_rel"] = {
                rel: _finalize_cov_bucket(bucket, platform="", build=rel, klass="")
                for rel, bucket in by_rel.items()
                if not bucket["light"]
            }
            sess["home"] = str(home)
    return out


def coverage_by_release(home: Path) -> dict[str, dict[str, Any]]:
    """Return finalized coverage dicts keyed by game-commit release ID."""
    sess = getattr(_cov_session_local, "bundle", None)
    if sess is not None and sess.get("home") == str(home) and "by_rel" in sess:
        return sess["by_rel"]
    skip = sess.get("skip", frozenset()) if sess is not None else frozenset()
    _, by_rel = _collect_coverage(home, split_releases=True, light_releases=False, skip_details_for=skip)
    return {rel: _finalize_cov_bucket(bucket, platform="", build=rel, klass="")
            for rel, bucket in by_rel.items()
            if not bucket["light"]}


_HTTP_COV_TTL = 10.0
_http_cov_lock = threading.Lock()
_http_cov_cache: tuple[str, tuple[int, int, int], float, dict[str, Any], dict[str, dict[str, Any]]] | None = None


def _home_cov_stamp(home: Path) -> tuple[int, int, int]:
    try:
        rs = (home / "runs.jsonl").stat()
        r_stamp = (rs.st_mtime_ns, rs.st_size)
    except OSError:
        r_stamp = (0, 0)
    try:
        s_stamp = (home / "scenarios").stat().st_mtime_ns
    except OSError:
        s_stamp = 0
    return (r_stamp[0], r_stamp[1], s_stamp)


def _empty_coverage(home: Path, *, platform: str = "", build: str = "", klass: str = "") -> dict[str, Any]:
    from .item_coverage import COUNTERS
    monsters_list = list(dict.fromkeys(coverage_creatures()))
    cat, sig, _ = _resolve_catalog(home, build)
    bucket = _new_cov_bucket(klass, cat, sig, monsters_list, COUNTERS)
    return _finalize_cov_bucket(bucket, platform=platform, build=build, klass=klass)


def _http_coverage(home: Path, *, platform: str = "", build: str = "", klass: str = "") -> dict[str, Any]:
    """Serve live HTTP coverage routes from a stamp-validated single-pass bundle cache."""
    global _http_cov_cache
    if platform or klass or "-bot-" in build:
        return coverage(home, platform=platform, build=build, klass=klass)
    key = str(home)
    stamp = _home_cov_stamp(home)
    now = time.monotonic()
    with _http_cov_lock:
        entry = _http_cov_cache
        if entry is not None and entry[0] == key and entry[1] == stamp and now - entry[2] < _HTTP_COV_TTL:
            all_cov, by_rel = entry[3], entry[4]
        else:
            with coverage_session():
                all_cov = coverage(home)
                by_rel = coverage_by_release(home)
            _http_cov_cache = (key, _home_cov_stamp(home), time.monotonic(), all_cov, by_rel)
    if not build:
        return all_cov
    if build in by_rel:
        return by_rel[build]
    return _empty_coverage(home, platform=platform, build=build, klass=klass)


BALROG_CLVL_MILESTONES = ("clvl5", "clvl10", "clvl15", "clvl20", "clvl25", "clvl30", "clvl35", "clvl40")
BALROG_CELL_MILESTONES = ("clvl10", "clvl20", "clvl30", "clvl35", "clvl40")
BALROG_DLVL_MILESTONES = ("dl5", "dl10", "dl15", "dl20", "dl25", "dl30", "dl35", "dl40", "dl45", "dl50")
BALROG_ALL_MILESTONES = BALROG_CLVL_MILESTONES + BALROG_DLVL_MILESTONES
BALROG_BANDS = (
    ("L1-5", None, "clvl5"),
    ("L5-10", "clvl5", "clvl10"),
    ("L10-15", "clvl10", "clvl15"),
    ("L15-20", "clvl15", "clvl20"),
    ("L20-25", "clvl20", "clvl25"),
    ("L25-30", "clvl25", "clvl30"),
    ("L30-35", "clvl30", "clvl35"),
    ("L35-40", "clvl35", "clvl40"),
)
BALROG_SURVIVAL_LEVELS = (5, 10, 15, 20, 25, 30, 35, 40)


def _new_balrog_bucket(is_cell: bool = False) -> dict[str, Any]:
    b: dict[str, Any] = {
        "runs": 0, "wins": 0, "deaths": 0, "budgets": 0, "completed": 0,
        "max_clvl": 0, "max_dlvl": 0, "clvl_sum": 0, "clvl_n": 0,
        "ms_vals": {},
        "win_vals": [],
    }
    if not is_cell:
        b["total_steps"] = 0
        b["total_wall_s"] = 0.0
        b["band_vals"] = {}
        b["surv"] = {str(lv): 0 for lv in BALROG_SURVIVAL_LEVELS} | {"won": 0}
    return b


def _finalize_stats_map(vals_map: dict[str, list[float]]) -> dict[str, dict[str, int]]:
    return {
        k: {"avg": round(sum(vs) / len(vs)), "p50": round(statistics.median(vs)), "n": len(vs)}
        for k, vs in vals_map.items()
        if vs
    }


def _finalize_balrog_bucket(b: dict[str, Any], sps: float | None = None) -> dict[str, Any]:
    win_vals = b["win_vals"]
    win_n = len(win_vals)
    win_avg = round(sum(win_vals) / win_n) if win_n else None
    win_p50 = round(statistics.median(win_vals)) if win_n else None
    out: dict[str, Any] = {
        "runs": b["runs"],
        "wins": b["wins"],
        "deaths": b["deaths"],
        "budgets": b["budgets"],
        "completed": b["completed"],
        "max_clvl": b["max_clvl"],
        "max_dlvl": b["max_dlvl"],
        "avg_clvl": round(b["clvl_sum"] / b["clvl_n"], 1) if b["clvl_n"] else None,
        "total_steps": b["total_steps"],
        "total_wall_s": round(b["total_wall_s"], 1),
        "win_steps_avg": win_avg,
        "win_steps_p50": win_p50,
        "win_steps_min": min(win_vals) if win_n else None,
        "win_steps_max": max(win_vals) if win_n else None,
        "win_n": win_n,
        "est_win_wall_s": round(win_avg / sps, 1) if (win_avg is not None and sps and sps > 0) else None,
        "est_win_wall_p50_s": round(win_p50 / sps, 1) if (win_p50 is not None and sps and sps > 0) else None,
        "milestones": _finalize_stats_map(b["ms_vals"]),
        "bands": _finalize_stats_map(b["band_vals"]),
        "survival": {k: b["surv"][k] for k in (*(str(lv) for lv in BALROG_SURVIVAL_LEVELS), "won")},
    }
    if sps is not None:
        out["steps_per_sec"] = round(sps, 2) if sps > 0 else None
    return out


def _finalize_balrog_cell(b: dict[str, Any], sps: float | None = None) -> dict[str, Any]:
    win_vals = b["win_vals"]
    win_n = len(win_vals)
    win_avg = round(sum(win_vals) / win_n) if win_n else None
    win_p50 = round(statistics.median(win_vals)) if win_n else None
    return {
        "runs": b["runs"],
        "wins": b["wins"],
        "deaths": b["deaths"],
        "completed": b["completed"],
        "max_clvl": b["max_clvl"],
        "max_dlvl": b["max_dlvl"],
        "avg_clvl": round(b["clvl_sum"] / b["clvl_n"], 1) if b["clvl_n"] else None,
        "win_steps_avg": win_avg,
        "win_steps_p50": win_p50,
        "win_steps_min": min(win_vals) if win_n else None,
        "win_n": win_n,
        "est_win_wall_s": round(win_avg / sps, 1) if (win_avg is not None and sps and sps > 0) else None,
        "est_win_wall_p50_s": round(win_p50 / sps, 1) if (win_p50 is not None and sps and sps > 0) else None,
        "milestones": _finalize_stats_map({k: v for k, v in b["ms_vals"].items() if k in BALROG_CELL_MILESTONES}),
    }


def _aggregate_balrog_scope(records: list[dict[str, Any]], label: str, campaign_id: str | None) -> dict[str, Any]:
    """Aggregate Balrog run records into chart-ready summaries."""
    glob = _new_balrog_bucket()
    by_port: dict[str, dict[str, Any]] = {}
    by_char: dict[str, dict[str, Any]] = {}
    by_class: dict[str, dict[str, Any]] = {}
    by_race: dict[str, dict[str, Any]] = {}
    cells: dict[str, dict[str, Any]] = {}
    port_delta_steps: dict[str, int] = {}
    port_wall_s: dict[str, float] = {}
    death_by_clvl: dict[int, int] = {lv: 0 for lv in range(1, 41)}
    killers: dict[str, dict[str, int]] = {"all": {}, "early": {}, "mid": {}, "endgame": {}}
    wins_list: list[dict[str, Any]] = []
    cell_ms_set = frozenset(BALROG_CELL_MILESTONES)

    def add_ms(buckets: tuple[dict[str, Any], ...], key: str, val: float) -> None:
        for bk in buckets:
            bk["ms_vals"].setdefault(key, []).append(val)

    def add_band(buckets: tuple[dict[str, Any], ...], key: str, val: float) -> None:
        for bk in buckets:
            bk["band_vals"].setdefault(key, []).append(val)

    for r in records:
        outcome = r.get("outcome")
        if outcome not in ("reached", "died", "budget"):
            continue
        platform = r.get("platform") or ""
        character = r.get("character") or ""
        if not platform or not character:
            continue
        race, _, klass = character.rpartition("-")
        cell_key = f"{platform}/{character}"
        bp = by_port.setdefault(platform, _new_balrog_bucket())
        bc = by_char.setdefault(character, _new_balrog_bucket())
        bcl = by_class.setdefault(klass, _new_balrog_bucket())
        br = by_race.setdefault(race, _new_balrog_bucket())
        bce = cells.setdefault(cell_key, _new_balrog_bucket(is_cell=True))
        std_bk = (glob, bp, bc, bcl, br)
        all_bk = (*std_bk, bce)

        steps = int(r.get("steps") or 0)
        wall_s = float(r.get("wall_s") or 0.0)
        resumed = r.get("resumed_from") or None
        start_step = int((resumed or {}).get("step") or 0)
        delta_steps = max(0, steps - start_step)
        if delta_steps > 0 and wall_s > 0:
            port_delta_steps[platform] = port_delta_steps.get(platform, 0) + delta_steps
            port_wall_s[platform] = port_wall_s.get(platform, 0.0) + wall_s

        clvl = int(r.get("clvl") or 0)
        max_dlvl = int(r.get("max_dlvl") or 0)
        is_completed = outcome in ("died", "reached")
        for bk in all_bk:
            bk["runs"] += 1
            if clvl > bk["max_clvl"]:
                bk["max_clvl"] = clvl
            if max_dlvl > bk["max_dlvl"]:
                bk["max_dlvl"] = max_dlvl
            if outcome == "reached":
                bk["wins"] += 1
            elif outcome == "died":
                bk["deaths"] += 1
            elif outcome == "budget":
                bk["budgets"] += 1
            if is_completed:
                bk["completed"] += 1
                if clvl > 0:
                    bk["clvl_sum"] += clvl
                    bk["clvl_n"] += 1
        for bk in std_bk:
            bk["total_steps"] += delta_steps
            bk["total_wall_s"] += max(0.0, wall_s)
            if is_completed:
                for lv in BALROG_SURVIVAL_LEVELS:
                    if clvl >= lv:
                        bk["surv"][str(lv)] += 1
                if outcome == "reached":
                    bk["surv"]["won"] += 1

        ms = r.get("milestones") or {}
        if isinstance(ms, dict):
            for m in BALROG_ALL_MILESTONES:
                mv = ms.get(m)
                if isinstance(mv, (int, float)) and mv > 0:
                    add_ms(all_bk if m in cell_ms_set else std_bk, m, float(mv))
            for band_name, prev_m, cur_m in BALROG_BANDS:
                cv = ms.get(cur_m)
                if not (isinstance(cv, (int, float)) and cv > 0):
                    continue
                if prev_m is None:
                    d = float(cv)
                else:
                    pv = ms.get(prev_m)
                    if not (isinstance(pv, (int, float)) and pv > 0):
                        continue
                    d = float(cv) - float(pv)
                if d > 0:
                    add_band(std_bk, band_name, d)
            if outcome == "reached":
                c40 = ms.get("clvl40")
                if isinstance(c40, (int, float)) and c40 > 0 and steps > c40:
                    add_band(std_bk, "L40-Win", float(steps) - float(c40))

        if outcome == "reached" and steps > 0:
            for bk in all_bk:
                bk["win_vals"].append(steps)
            wins_list.append({
                "id": r.get("id") or "",
                "platform": platform,
                "character": character,
                "race": race,
                "class": klass,
                "steps": steps,
                "wall_s": round(wall_s, 1),
                "resumed": bool(resumed),
                "restores": int((resumed or {}).get("restores") or 0),
                "clvl": clvl,
                "ended": r.get("ended") or 0,
                "campaign": r.get("campaign") or "",
            })

        if outcome == "died":
            if 1 <= clvl <= 40:
                death_by_clvl[clvl] = death_by_clvl.get(clvl, 0) + 1
            death = r.get("death") or {}
            kname = str(death.get("killer") or death.get("cause") or "unknown").strip() or "unknown"
            killers["all"][kname] = killers["all"].get(kname, 0) + 1
            tier = "early" if clvl < 15 else ("mid" if clvl < 30 else "endgame")
            killers[tier][kname] = killers[tier].get(kname, 0) + 1

    port_sps: dict[str, float] = {
        p: port_delta_steps[p] / port_wall_s[p]
        for p in port_wall_s
        if port_wall_s[p] > 0 and port_delta_steps.get(p, 0) > 0
    }
    fin_ports = {p: _finalize_balrog_bucket(b, sps=port_sps.get(p, 0.0)) for p, b in sorted(by_port.items())}
    fin_chars = {c: _finalize_balrog_bucket(b) for c, b in sorted(by_char.items())}
    fin_classes = {cl: _finalize_balrog_bucket(b) for cl, b in sorted(by_class.items())}
    fin_races = {ra: _finalize_balrog_bucket(b) for ra, b in sorted(by_race.items())}
    fin_cells = {
        k: _finalize_balrog_cell(b, sps=port_sps.get(k.split("/", 1)[0], 0.0))
        for k, b in sorted(cells.items())
    }
    for w in wins_list:
        sps = port_sps.get(w["platform"], 0.0)
        w["est_win_wall_s"] = round(w["steps"] / sps, 1) if sps > 0 else None
    wins_list.sort(key=lambda w: w["ended"] or 0, reverse=True)

    est_wins = [w["est_win_wall_s"] for w in wins_list if w["est_win_wall_s"] is not None]
    fastest_port = max(port_sps.items(), key=lambda kv: kv[1]) if port_sps else (None, 0.0)
    deadliest_clvl = max(death_by_clvl.items(), key=lambda kv: kv[1])[0] if any(death_by_clvl.values()) else None
    top_class = None
    if fin_classes:
        best_cl = max(
            fin_classes.items(),
            key=lambda kv: (kv[1]["wins"], kv[1]["wins"] / max(1, kv[1]["completed"]), kv[1]["avg_clvl"] or 0),
        )
        top_class = {"class": best_cl[0], "wins": best_cl[1]["wins"], "completed": best_cl[1]["completed"]}

    fin_killers = {
        tier: [{"name": n, "count": cnt} for n, cnt in sorted(d.items(), key=lambda kv: (-kv[1], kv[0]))[:20]]
        for tier, d in killers.items()
    }
    glob_fin = _finalize_balrog_bucket(glob)
    return {
        "label": label,
        "campaign": campaign_id,
        "totals": {
            "runs": glob_fin["runs"],
            "wins": glob_fin["wins"],
            "deaths": glob_fin["deaths"],
            "budgets": glob_fin["budgets"],
            "completed": glob_fin["completed"],
            "avg_win_steps": glob_fin["win_steps_avg"],
            "p50_win_steps": glob_fin["win_steps_p50"],
            "min_win_steps": glob_fin["win_steps_min"],
            "avg_est_win_wall_s": round(sum(est_wins) / len(est_wins), 1) if est_wins else None,
            "p50_est_win_wall_s": round(statistics.median(est_wins), 1) if est_wins else None,
            "fastest_port": fastest_port[0],
            "fastest_port_sps": round(fastest_port[1], 2) if fastest_port[0] else None,
            "deadliest_clvl": deadliest_clvl,
            "top_class": top_class,
        },
        "global": {
            "milestones": glob_fin["milestones"],
            "bands": glob_fin["bands"],
            "survival": glob_fin["survival"],
        },
        "by_port": fin_ports,
        "by_character": fin_chars,
        "by_class": fin_classes,
        "by_race": fin_races,
        "cells": fin_cells,
        "survival": glob_fin["survival"],
        "death_by_clvl": {str(lv): death_by_clvl[lv] for lv in range(1, 41)},
        "killers": fin_killers,
        "wins_list": wins_list,
        "milestones_order": list(BALROG_CLVL_MILESTONES),
        "bands_order": [b[0] for b in BALROG_BANDS] + ["L40-Win"],
    }


def _in_campaign(record: dict[str, Any], campaign_id: str | None) -> bool:
    if not campaign_id:
        return False
    if record.get("campaign") == campaign_id:
        return True
    build = record.get("build") or ""
    return build == campaign_id or build.startswith(f"{campaign_id}-")


def balrog_analytics(home: Path, active_campaign: str | None = None) -> dict[str, Any]:
    """Cached Balrog queue analytics across all history and the active campaign."""
    def build_from_records(records: list[dict[str, Any]]) -> dict[str, Any]:
        current_recs = [r for r in records if _in_campaign(r, active_campaign)] if active_campaign else []
        all_scope = _aggregate_balrog_scope(records, "All History", None)
        cur_scope = _aggregate_balrog_scope(
            current_recs,
            f"Campaign {active_campaign}" if active_campaign else "Active Campaign",
            active_campaign,
        )
        default_scope = "current" if cur_scope["totals"]["wins"] >= 5 else "all"
        return {
            "default_scope": default_scope,
            "active_campaign": active_campaign,
            "scopes": {"all": all_scope, "current": cur_scope},
        }

    db = run_records.open_ro(home)
    if db is not None:
        try:
            with closing(db):
                row = db.execute(
                    "SELECT COUNT(*), COALESCE(MAX(rowid), 0) FROM runs WHERE queue = 'balrog'"
                ).fetchone()
                count, max_rowid = int(row[0] or 0), int(row[1] or 0)
                slot = (str(home), "balrog_analytics")
                key = (*slot, active_campaign or "", count, max_rowid)

                def _load_db() -> dict[str, Any]:
                    cur = db.execute(
                        "SELECT id, platform, character, outcome, build, steps, clvl, max_dlvl, ended, "
                        "json_extract(record, '$.wall_s'), "
                        "json_extract(record, '$.campaign'), "
                        "json_extract(record, '$.milestones'), "
                        "json_extract(record, '$.resumed_from') IS NOT NULL, "
                        "json_extract(record, '$.resumed_from.step'), "
                        "json_extract(record, '$.resumed_from.restores'), "
                        "json_extract(record, '$.death.killer'), "
                        "json_extract(record, '$.death.cause') "
                        "FROM runs "
                        "WHERE queue = 'balrog' AND outcome IN ('reached', 'died', 'budget')"
                    )
                    recs = []
                    for (
                        rid, platform, character, outcome, build, steps, clvl, max_dlvl, ended,
                        wall_s, campaign, ms_raw, is_resumed, r_step, r_restores, d_killer, d_cause,
                    ) in cur:
                        ms = None
                        if ms_raw:
                            try:
                                ms = json.loads(ms_raw)
                            except ValueError:
                                ms = None
                        recs.append({
                            "id": rid,
                            "platform": platform,
                            "character": character,
                            "outcome": outcome,
                            "build": build,
                            "steps": steps,
                            "clvl": clvl,
                            "max_dlvl": max_dlvl,
                            "ended": ended,
                            "wall_s": wall_s,
                            "campaign": campaign,
                            "milestones": ms,
                            "resumed_from": {"step": r_step or 0, "restores": r_restores or 0} if is_resumed else None,
                            "death": {"killer": d_killer or "", "cause": d_cause or ""},
                        })
                    return build_from_records(recs)

                return _cache_get_or_set(slot, key, _load_db)
        except sqlite3.Error:
            pass

    log = home / "runs.jsonl"
    try:
        st = log.stat()
    except OSError:
        return build_from_records([])
    slot = (str(home), "balrog_analytics_jsonl")
    key = (*slot, active_campaign or "", st.st_mtime_ns, st.st_size)

    def _load_jsonl() -> dict[str, Any]:
        recs = []
        try:
            with log.open() as fh:
                for line in fh:
                    if '"balrog"' not in line:
                        continue
                    try:
                        r = json.loads(line)
                    except ValueError:
                        continue
                    if r.get("queue") == "balrog":
                        recs.append(r)
        except OSError:
            pass
        return build_from_records(recs)

    return _cache_get_or_set(slot, key, _load_jsonl)


def balrog_kills(home: Path, since: str = "") -> dict[str, Any]:
    """The Balrog queue's kills over every run it kept from ``since`` on:
    what falls, and whether the Balrog, Evil Iggy or an Ancient Multi-Hued
    Dragon ever has."""
    total: dict[str, int] = {}
    runs = 0
    cut = max(KILLS_SINCE, since)
    for events in home.glob("runs/*-balrog-*/events.jsonl"):
        if events.parent.name[:len(cut)] < cut:
            continue
        counts = cached(events, kill_counts) or {}
        runs += bool(counts)
        for name, count in counts.items():
            total[name] = total.get(name, 0) + count
    return {"total": total, "runs": runs}


def killer(trace: Path) -> str:
    try:
        with gzip.open(trace, "rt") as handle:
            lines = handle.read().splitlines()[-15:]
    except (OSError, EOFError):
        return ""
    found = KILLER.findall(" ".join(json.loads(line).get("msg") or "" for line in lines))
    return found[-1] if found else ""


TAIL_KEEP = 256       # trace lines kept per trace between reads (TIMELINE * 2 and fewer)
TAIL_TRACES = 64      # traces whose read position is kept (the live runs and a few more)


class _Tail:
    """Where a trace's reading stopped: its gzip stream grows as the run
    plays, so the next read decompresses only what was added."""

    def __init__(self, keep: int) -> None:
        self.offset = 0
        self.inflate = zlib.decompressobj(16 + zlib.MAX_WBITS)
        self.partial = b""
        self.lines: deque[bytes] = deque(maxlen=keep)


_tails: OrderedDict[str, _Tail] = OrderedDict()


def trace_tail(trace: Path, count: int) -> list[dict[str, Any]]:
    """The trace's last ``count`` decisions. Read from its start, decoding
    every line, the 26 live runs' traces (541 MB compressed, twice each) took
    523 of a 645-second publish, the dashboard showed data 16 minutes stale
    and the publisher held a core (2026-11-13): each trace is now read on
    from where the last read stopped, and only the kept lines decoded."""
    key = str(trace)
    try:
        size = trace.stat().st_size
    except OSError:
        return []
    tail = _tails.pop(key, None)
    if tail is None or size < tail.offset or count > (tail.lines.maxlen or 0):
        tail = _Tail(max(count, TAIL_KEEP))
    try:
        with trace.open("rb") as handle:
            handle.seek(tail.offset)
            data = handle.read()
        tail.offset += len(data)
        text = b""
        while data:
            text += tail.inflate.decompress(data)
            if not tail.inflate.eof:
                break
            data = tail.inflate.unused_data   # a further gzip member
            tail.inflate = zlib.decompressobj(16 + zlib.MAX_WBITS)
    except (OSError, zlib.error):
        return []
    *complete, tail.partial = (tail.partial + text).split(b"\n")
    tail.lines.extend(line for line in complete if line)
    _tails[key] = tail
    while len(_tails) > TAIL_TRACES:
        _tails.popitem(last=False)
    rows: list[dict[str, Any]] = []
    for line in list(tail.lines)[-count:]:
        try:
            rows.append(json.loads(line))
        except ValueError:
            continue
    return rows


# The Phase 4 traps' messages (core/6502/trap_trigger_cold.s, huffman DF_DART_HITS):
# unnamed, their deaths were "unknown" (2026-11-16: 10 of 45 on 3e9fd0c).
TRAP_MESSAGES = {"A trap door opens!": "trap: trap door", "A blade hits you!": "trap: blade",
                 "Flames hit you!": "trap: fire", "Acid hits you!": "trap: acid", "A dart hits you!": "trap: dart"}


def death(trace: Path) -> dict[str, Any]:
    """How a character died, from its trace's end: the cause in groups (a
    trap, poison, a caster's spell, or the creature that hit it), the kit it
    still held, and its mana (the M5f questions: what kills them, and did
    they die holding potions?)."""
    rows = trace_tail(trace, 60)
    if not rows:
        return {}
    text = " | ".join(r.get("msg") or "" for r in rows[-6:])
    commands = [r for r in rows if r.get("mode") == "COMMAND"]
    last = commands[-1] if commands else rows[-1]
    found = KILLER.findall(" ".join(r.get("msg") or "" for r in rows[-15:]))
    slain = next((r for r in reversed(rows) if "have been slain" in (r.get("msg") or "")), {})
    before = next((r.get("hp") for r in reversed(rows[:rows.index(slain)]) if r.get("hp") is not None), 0) \
        if slain else 0
    if "falling rock" in text or "Rocks fall" in text:
        cause = "trap: falling rock"
    elif re.search(r"\bpit\b", text):   # not "the Green Naga spits acid" (M7 queue)
        cause = "trap: pit"
    elif "arrow" in text.lower():
        cause = "trap: arrow"
    elif any(message in text for message in TRAP_MESSAGES):
        cause = next(name for message, name in TRAP_MESSAGES.items() if message in text)
    elif "casts a spell" in text:
        cause = "caster's spell"
    elif any("poison" in (r.get("msg") or "").lower() for r in rows) and (
            all(r.get("layer") in ("rest", "search-mode", "explore", "look") for r in commands[-3:])
            or (slain.get("hp") == 0 and 0 < before <= 4 and not KILLER.search(slain.get("msg") or ""))):
        # The poison tick (at most 4 HP) stops at 0 HP; a killing blow usually
        # leaves HP below 0 and prints no "hits you" (M7 queue).
        cause = "poison"
    elif not found and re.search(r"\b(?:Weak|Faint|Wk|Fnt)\b", (last.get("states") or "") + " " + (last.get("status") or "")):
        # Starving prints no message; the tombstone says "Starvation" (core/6502/
        # score.s). Recorded as "unknown" until 2026-11-10: Apple IIe, BBC
        # and CX16 build-queue characters lost on no-way-up levels.
        cause = "starvation"
    else:
        cause = found[-1] if found else "unknown"
    status = STATUS.search(last.get("status") or "")
    return {"cause": cause, "killer": found[-1] if found else "", "clw": last.get("clw"),
            "oil": last.get("oil"), "mp": int(status.group(3)) if status else None,
            "mmp": int(status.group(4)) if status else None, "last": last.get("reason") or ""}


def suite(path: Path, goal: str, character: str) -> dict[str, Any]:
    summary = read_json(path / "summary.json") or {}
    characters = summary.get("characters", [])
    for char in characters:
        if char.get("outcome") == "died":
            traces = list(path.glob(f"w*/*/{char['seed']}/trace.jsonl.gz"))
            detail = cached(traces[0], death) if traces else {}
            char.update(detail or {})
            char.setdefault("killer", "")
    workers = []
    for status_path in sorted(path.glob("status-w*.json")):
        status = read_json(status_path)
        if status:
            status.pop("decisions", None)
            workers.append(status)
    findings: dict[str, int] = {}
    for finding in path.glob("findings/*.json"):
        kind = (read_json(finding) or {}).get("kind", "?")
        findings[kind] = findings.get(kind, 0) + 1
    return {"session": path.name, "goal": goal, "character": character, "port": summary.get("port", C64.name),
            "bar": bar(goal, character),
            "seeds": len(QUALIFICATION_SEEDS), "started": summary.get("started"),
            "updated": mtime(path), "characters": characters, "workers": workers,
            "depth": cached(path / "events.jsonl", depth_series) or {}, "findings": findings}


def regress_suites(path: Path, character: str) -> list[dict[str, Any]]:
    """A ``--regress`` session runs each of its character's frozen suites in
    turn and records no goal of its own: one entry per suite, each with the
    characters that played it and the bar it was frozen at. A finished
    character's goal is its start's: each end is paired with the earliest
    unfinished start of the same seed (the suites run one after another)."""
    summary = read_json(path / "summary.json") or {}
    finished = summary.get("characters", [])
    starts: dict[int, list[str]] = {}
    goals_done: list[str] = []
    try:
        lines = (path / "events.jsonl").read_text().splitlines()
    except OSError:
        lines = []
    for line in lines:
        if '"character_start"' in line or '"character_end"' in line:
            event = json.loads(line)
            if event["kind"] == "character_start":
                starts.setdefault(event["seed"], []).append(event.get("goal", ""))
            elif starts.get(event["seed"]):
                goals_done.append(starts[event["seed"]].pop(0))
    by_goal: dict[str, list[dict[str, Any]]] = {}
    for char, goal in zip(finished, goals_done):
        by_goal.setdefault(goal, []).append(char)
    statuses = [status for status_path in sorted(path.glob("status-w*.json"))
                if (status := read_json(status_path))]
    for status in statuses:
        status.pop("decisions", None)
    entries = []
    for goal in GOALS:
        frozen = read_json(suite_file(goal, character, summary.get("port", C64.name)))
        if not frozen:
            continue
        chars = by_goal.get(goal, [])
        for char in chars:
            if char.get("outcome") == "died":
                traces = [t for t in path.glob(f"w*/{goal}/{char['seed']}/trace.jsonl.gz")]
                char.update((cached(traces[0], death) if traces else {}) or {})
                char.setdefault("killer", "")
        live = [w for w in statuses if w.get("goal") == goal and not w.get("outcome")
                and len(chars) < len(frozen.get("seeds", []))]
        entries.append({"session": path.name, "goal": goal, "character": character,
                        "port": summary.get("port", C64.name),
                        "bar": frozen.get("required", bar(goal, character)), "seeds": len(frozen.get("seeds", [])),
                        "started": summary.get("started"), "updated": mtime(path), "characters": chars,
                        "workers": live, "depth": {}, "findings": {}, "regress": True})
    return entries


def history(project: str, all_sessions) -> list[dict[str, Any]]:
    rounds: dict[str, dict[str, Any]] = {}
    for path, round_name, goal, character in all_sessions:
        if not round_name.startswith(project + "-"):
            continue
        summary = cached(path / "summary.json", read_json) or {}
        chars = summary.get("characters", [])
        entry = rounds.setdefault(round_name, {"round": round_name, "started": summary.get("started") or "",
                                               "suites": {}})
        entry["started"] = min(entry["started"] or "~", summary.get("started") or "~")
        entry["suites"][f"{goal} {character}"] = {
            "reached": sum(c.get("outcome") == "reached" for c in chars), "done": len(chars),
            "bar": bar(goal, character)}
    return sorted(rounds.values(), key=lambda r: r["started"])


def overview(round_name: str | None) -> dict[str, Any]:
    all_sessions = sessions()
    if not all_sessions:
        return {"round": None, "rounds": [], "suites": [], "history": [], "now": time.time()}
    by_round: dict[str, list] = {}
    for item in all_sessions:
        by_round.setdefault(item[1], []).append(item)
    latest = {name: max(mtime(p) for p, *_ in items) for name, items in by_round.items()}
    rounds = sorted(by_round, key=latest.get, reverse=True)[:40]
    if round_name in by_round:
        names = [round_name]
    else:
        # Every round running now, not only the last to write: ports and
        # regressions run side by side, and the view flipped between them
        # (M6, 2026-10-28). With none running, the latest.
        names = [name for name in rounds if time.time() - latest[name] < LIVE_SECONDS] or rounds[:1]
        round_name = " + ".join(names)
        if len(names) > 1:
            rounds.insert(0, round_name)
    project = names[0].split("-")[0]
    members = sorted((item for name in names for item in by_round[name]),
                     key=lambda item: (item[3], item[2], item[1]))
    suites = []
    for path, _, goal, character in members:
        if (cached(path / "summary.json", read_json) or {}).get("mode") == "regress":
            suites += regress_suites(path, character)
        else:
            suites.append(suite(path, goal, character))
    return {"round": round_name, "now_text": (read_json(NOW) or {}).get("text", ""),
            "rounds": rounds,
            "suites": suites,
            "history": history(project, all_sessions),
            "now": time.time()}


def worker(session: str, number: int) -> dict[str, Any] | None:
    base = SESSIONS / Path(session).name
    status = read_json(base / f"status-w{number}.json")
    if not status:
        return status
    traces = sorted(base.glob(f"w{number}/*/{status.get('seed')}/trace.jsonl.gz"))
    timeline = []
    for row in trace_tail(traces[0], TIMELINE * 2) if traces else []:
        match = STATUS.search(row.get("status") or "")
        if row.get("mode") == "COMMAND" and match:
            timeline.append([row["step"], int(match.group(1)), int(match.group(2)),
                             int(match.group(3)), int(match.group(4)), row.get("layer") or ""])
    status["timeline"] = timeline[-TIMELINE:]
    if timeline:
        last = traces and trace_tail(traces[0], 1)
        status["kit"] = {"clw": last[0].get("clw"), "oil": last[0].get("oil")} if last else {}
    return status


def suite_file(goal: str, character: str, port: str = C64.name) -> Path:
    """session.suite_path: the goal, then the character and port unless defaults."""
    parts = [goal, *([character] if character != DEFAULT_CHARACTER else []),
             *([port] if port != C64.name else [])]
    return SUITES / f"{'-'.join(parts)}.json"


def milestone() -> dict[str, Any]:
    """Every allowed race and class on the M5 goals: its bar, whether its
    suite is frozen (and at what), and its latest finished result."""
    latest: dict[tuple[str, str], tuple[float, int, int]] = {}
    for path, _, goal, character in sessions():
        if goal not in MILESTONE_GOALS:
            continue
        summary = cached(path / "summary.json", read_json) or {}
        chars = summary.get("characters", [])
        if len(chars) < len(QUALIFICATION_SEEDS):
            continue
        when = mtime(path)
        if when > latest.get((goal, character), (0.0, 0, 0))[0]:
            latest[(goal, character)] = (when, sum(c.get("outcome") == "reached" for c in chars), len(chars))
    cells = {}
    for character in CHARACTERS:
        for goal in MILESTONE_GOALS:
            frozen = read_json(suite_file(goal, character))
            result = latest.get((goal, character))
            cells[f"{character} {goal}"] = {
                "bar": bar(goal, character), "frozen": bool(frozen),
                "frozen_bar": (frozen or {}).get("required"), "frozen_on": (frozen or {}).get("frozen"),
                "latest": result[1] if result else None}
    return {"races": list(RACE_KEYS), "classes": list(CLASSES), "goals": list(MILESTONE_GOALS),
            "characters": sorted(CHARACTERS), "cells": cells, "legend": legend()}


def ports() -> dict[str, Any]:
    """M6's coverage map (§21.4): each primary character on each port's
    goals, its bar, whether its suite is frozen, and the latest finished
    qualification with the day it ran."""
    latest: dict[tuple[str, str, str], tuple[float, int, int, str]] = {}
    for path, _, goal, character in sessions():
        if goal not in PORT_GOALS or character not in PORT_CHARACTERS:
            continue
        summary = cached(path / "summary.json", read_json) or {}
        chars = summary.get("characters", [])
        if summary.get("mode") != "qualify" or len(chars) < len(QUALIFICATION_SEEDS):
            continue
        key = (summary.get("port", C64.name), goal, character)
        when = mtime(path)
        if when > latest.get(key, (0.0,))[0]:
            latest[key] = (when, sum(c.get("outcome") == "reached" for c in chars), len(chars),
                           (summary.get("started") or "")[:10])
    cells, frozen_count = {}, {}
    # The ports, not their variants (C64 without an REU, the cartridge): they
    # have no frozen suites of their own, and the build queue covers them.
    for port in (name for name, p in PORTS.items() if not p.source):
        frozen_count[port] = 0
        for character in PORT_CHARACTERS:
            for goal in PORT_GOALS:
                frozen = read_json(suite_file(goal, character, port))
                result = latest.get((port, goal, character))
                frozen_count[port] += bool(frozen)
                cells[f"{port} {character} {goal}"] = {
                    "bar": (frozen or {}).get("required", bar(goal, character)), "frozen": bool(frozen),
                    "frozen_on": (frozen or {}).get("frozen"),
                    "latest": result[1] if result else None, "ran": result[3] if result else None}
    return {"ports": list(frozen_count), "characters": list(PORT_CHARACTERS), "goals": list(PORT_GOALS),
            "cells": cells, "frozen": frozen_count, "suites": len(PORT_CHARACTERS) * len(PORT_GOALS)}


def disk() -> dict[str, Any]:
    """Each port's disk-scenario run to show: one running now, else the
    newest with the most scenarios (a SCENARIOS= rerun of a few does not
    hide the last full run); and the recent runs."""
    runs = []
    for path in sorted(DISK_RUNS.glob("*/summary.json"), key=lambda p: mtime(p.parent), reverse=True)[:60]:
        summary = cached(path, read_json)
        if not summary or not summary.get("scenarios"):
            continue
        rows = summary["scenarios"]
        runs.append({"run": path.parent.name, "port": summary.get("port"), "started": summary.get("started"),
                     "finished": summary.get("finished"), "scenarios": rows,
                     "live": not summary.get("finished") and time.time() - mtime(path.parent) < LIVE_SECONDS,
                     "expected": sum(r["outcome"] in ("pass", "xfail") for r in rows), "total": len(rows)})
    latest: dict[str, dict[str, Any]] = {}
    for port in {run["port"] for run in runs}:
        port_runs = [run for run in runs if run["port"] == port]   # newest first
        live = [run for run in port_runs if run["live"]]
        most = max(run["total"] for run in port_runs)
        latest[port] = live[0] if live else next(run for run in port_runs if run["total"] == most)
    names: list[str] = []
    for run in latest.values():
        names += [r["name"] for r in run["scenarios"] if r["name"] not in names]
    return {"ports": [p for p in PORTS if p in latest], "latest": latest, "scenarios": names,
            "runs": [{k: r[k] for k in ("run", "port", "started", "finished", "live", "expected", "total")}
                     for r in runs[:20]], "now": time.time()}


# -- the continuous queue (§23.6) ------------------------------------------------

RATINGS = ("Easy", "Medium", "Hard", "Very Hard")
RATING_MIN_RUNS = 5   # counted runs before a combination is rated
SPELL_COVERAGE_LEVEL = 25   # criterion 2: the spells a class learns below this level, castable before it


def rate(value: float, bounds: tuple[float, float, float], higher_is_easier: bool = True) -> str:
    """``value`` against three bounds, Easy to Very Hard."""
    for rating, bound in zip(RATINGS, bounds):
        if (value >= bound) if higher_is_easier else (value <= bound):
            return rating
    return RATINGS[-1]


def queue_records(path: Path) -> list[dict[str, Any]]:
    records = []
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return records
    for line in lines:
        try:
            records.append(json.loads(line))
        except ValueError:
            continue
    return records


def queue_runs(home: Path, goal: str, counted: tuple[str, ...], epoch: str = "", since: str = "") -> dict[str, Any]:
    """The run records' part of /api/queue: ratings and feature counts over
    the main queue's counted runs on ``goal``, the number of runs and the
    newest 30. From queue.db, the derived counts remembered until a row is
    written (the database file's mtime lags its WAL); from runs.jsonl before
    the service has made the database. Runs before ``since`` (config
    "stats_since", a run id prefix) are left out."""
    def fresh(records: list[dict[str, Any]]) -> list[dict[str, Any]]:
        return [r for r in records if (r.get("id") or "")[:len(since)] >= since] if since else records
    db = run_records.open_ro(home)
    if db is not None:
        try:
            with closing(db):
                # Keep all read queries in queue_runs on one consistent WAL snapshot.
                db.execute("BEGIN")
                # Every insert takes a new rowid, so the count and the last rowid change with each.
                version = db.execute("SELECT count(*), max(rowid) FROM runs").fetchone()
                slot = f"{run_records.path(home)}:{goal}:{epoch}:{since}"
                key = (slot, version)
                cached_view = _cache_get_or_set(
                    slot,
                    key,
                    lambda: (lambda main: {
                        "ratings": ratings(main), "features": queue_features(main), "difficulty": difficulty(main),
                        "builds": build_history(run_records.records(db, "queue = 'build' AND id >= ?", (since,)), counted),
                        "runs": db.execute("SELECT count(*) FROM runs WHERE id >= ?", (since,)).fetchone()[0],
                    })(fresh([r for r in run_records.records(
                        db,
                        f"queue = 'main' AND goal = ? AND outcome IN ({', '.join('?' * len(counted))})",
                        (goal, *counted),
                    ) if r.get("epoch", "") == epoch])),
                )
                return {**cached_view, "recent": fresh(run_records.records(db, newest=30))}
        except (sqlite3.Error, ValueError):
            pass
    records = fresh(cached(home / "runs.jsonl", queue_records) or [])
    main = [r for r in records if r.get("queue") == "main" and r.get("goal") == goal and r["outcome"] in counted
            and r.get("epoch", "") == epoch]
    return {"ratings": ratings(main), "features": queue_features(main), "difficulty": difficulty(main),
            "builds": build_history(records, counted), "runs": len(records),
            "recent": records[-30:][::-1]}


BUILD_HISTORY = 40      # builds the Builds card shows, newest last
# The bot's own notes (every finding of class "bot": session.file_finding
# and the auditor): a stall it recovers from by stair-scumming, a square
# entered too often, a prompt it did not know, no new character level for
# the goal's level_steps (no_level). Shown apart from the findings
# (maintainer, 2026-11-16: about 40% of runs showed a stall note as a
# finding, "they're noise"; no_level too: "things like we ran out of steps").
BOT_NOTES = ("stall:", "loop:", "unknown_prompt:", "no_level:")
NOISE_FINDINGS = BOT_NOTES + ("load_retry:",)   # findings that are no defect (watch.py does the same)
BALROG_STUCK_LIMIT = 10


def wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """The 95% Wilson score interval of k successes in n."""
    if not n:
        return 0.0, 1.0
    p, d = k / n, 1 + z * z / n
    mid, half = (p + z * z / (2 * n)) / d, z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, mid - half), min(1.0, mid + half)


_subjects: dict[str, str] = {}
TAGS_TTL = 60.0
_tags_cache: tuple[float, dict[str, list[str]]] = (0.0, {})


def commit_subject(commit: str) -> str:
    """A commit's subject line, from this tree's git; "" when unknown."""
    if commit and commit not in _subjects:
        try:
            done = subprocess.run(["git", "log", "-1", "--format=%s", commit], cwd=ROOT, capture_output=True,
                                  text=True, timeout=10)
            _subjects[commit] = done.stdout.strip() if done.returncode == 0 else ""
        except (OSError, subprocess.SubprocessError):
            _subjects[commit] = ""
    return _subjects.get(commit, "")


def commit_tags(commit: str) -> list[str]:
    """Git tags pointing directly at ``commit`` (full or >=7-char SHA prefix)."""
    global _tags_cache
    if not commit:
        return []
    now = time.monotonic()
    cached_at, by_sha = _tags_cache
    if cached_at == 0.0 or now - cached_at >= TAGS_TTL:
        fresh: dict[str, list[str]] = {}
        try:
            done = subprocess.run(
                ["git", "for-each-ref", "--format=%(*objectname)|%(objectname)|%(refname:short)", "refs/tags"],
                cwd=ROOT, capture_output=True, text=True, timeout=10)
            if done.returncode == 0:
                for line in done.stdout.splitlines():
                    if "|" not in line:
                        continue
                    deref, obj, name = line.split("|", 2)
                    sha = (deref or obj).strip()
                    tag = name.strip()
                    if sha and tag:
                        tags = fresh.setdefault(sha, [])
                        if tag not in tags:
                            tags.append(tag)
                for tags in fresh.values():
                    tags.sort()
        except (OSError, subprocess.SubprocessError):
            fresh = {}
        _tags_cache = (now, fresh)
        by_sha = fresh
    exact = by_sha.get(commit)
    if exact:
        return list(exact)
    if len(commit) >= 7:
        matched: list[str] = []
        for sha, tags in by_sha.items():
            if sha.startswith(commit):
                for tag in tags:
                    if tag not in matched:
                        matched.append(tag)
        if matched:
            matched.sort()
            return matched
    return []


def build_history(records: list[dict[str, Any]], counted: tuple[str, ...]) -> list[dict[str, Any]]:
    """The build queue's builds in the order they started playing (§23.4
    Builds card): each one's live span (its first game's start to the next
    build's), its counted games and goals reached, a 95% range on the rate,
    the median last level, its findings, and the same counts by port. Each
    build's ``detail`` by port feeds the build-queue panel, which shows the
    build being played alone (maintainer, 2026-11-08: the counts reset with
    each build): its counted games, goals reached, deaths, median last level,
    the combinations played, and every finding with its run."""
    by: dict[str, list[dict[str, Any]]] = {}
    for r in records:
        if r.get("queue") == "build" and r.get("build"):
            by.setdefault(r["build"], []).append(r)
    ordered = sorted(by.items(), key=lambda kv: min(r.get("started") or 0 for r in kv[1]))
    first = len(ordered) - len(ordered[-BUILD_HISTORY:])
    builds = ordered[first:]
    out = []
    for i, (build, runs) in enumerate(builds):
        games = [r for r in runs if r.get("outcome") in counted]
        reached = sum(r["outcome"] == "reached" for r in games)
        levels = sorted(r.get("clvl") or 0 for r in games)
        ports: dict[str, list[int]] = {}
        for r in games:
            entry = ports.setdefault(r.get("platform") or "?", [0, 0])
            entry[0] += 1
            entry[1] += r["outcome"] == "reached"
        detail: dict[str, dict[str, Any]] = {}
        for r in games:
            d = detail.setdefault(r.get("platform") or "?", {"games": 0, "reached": 0, "died": 0, "levels": [],
                                                             "played": set(), "findings": [], "notes": []})
            found = [f for f in r.get("findings") or [] if not f.startswith(NOISE_FINDINGS)]
            if found:
                d["findings"].append({"id": r.get("id"), "character": r.get("character"), "text": found[0]})
            notes = [f for f in r.get("findings") or [] if f.startswith(BOT_NOTES)]
            if notes:
                d["notes"].append({"id": r.get("id"), "character": r.get("character"), "text": notes[0]})
            d["games"] += 1
            d["reached"] += r["outcome"] == "reached"
            d["died"] += r["outcome"] == "died"
            d["levels"].append(r.get("clvl") or 0)
            d["played"].add(r.get("character"))
        for d in detail.values():
            port_levels = sorted(d.pop("levels"))
            d["median_clvl"] = port_levels[len(port_levels) // 2] if port_levels else None
            d["played"] = len(d["played"])
        lo, hi = wilson(reached, len(games))
        commit = runs[0].get("commit") or ""
        out.append({"build": build, "ordinal": first + i,   # its place in the whole history: its colour
                    "commit": commit[:12], "tags": commit_tags(commit), "subject": commit_subject(commit),
                    "start": min(r.get("started") or 0 for r in runs),
                    "end": min(r.get("started") or 0 for r in builds[i + 1][1]) if i + 1 < len(builds) else None,
                    "games": len(games), "reached": reached, "lo": round(lo, 3), "hi": round(hi, 3),
                    "median_clvl": levels[len(levels) // 2] if levels else None,
                    "findings": sum(any(not f.startswith(NOISE_FINDINGS) for f in r.get("findings") or [])
                                    for r in games),
                    "notes": sum(any(f.startswith(BOT_NOTES) for f in r.get("findings") or []) for r in games),
                    "ports": ports, "detail": detail})
    return out


DIFFICULTY_LEVELS = 25   # the main queue's goal level: the charts' x axis (§23.6)


def difficulty(records: list[dict[str, Any]]) -> dict[str, Any]:
    """The Difficulty charts' counts (§23.6): per class and in all, how many
    games reached each character level 1..DIFFICULTY_LEVELS (their last
    level, capped there); how many ended at each level, by death or not;
    and per combination its games, median last level and goals reached."""
    top = DIFFICULTY_LEVELS

    def last(record: dict[str, Any]) -> int:
        return max(0, min(top, record.get("clvl") or 0))

    def reach(runs: list[dict[str, Any]]) -> list[int]:
        levels = [last(r) for r in runs]
        return [sum(level >= n for level in levels) for n in range(1, top + 1)]

    by_class: dict[str, list[dict[str, Any]]] = {}
    by_combo: dict[str, list[dict[str, Any]]] = {}
    died, other = [0] * (top + 1), [0] * (top + 1)
    for record in records:
        by_class.setdefault(record["character"].rsplit("-", 1)[1], []).append(record)
        by_combo.setdefault(record["character"], []).append(record)
        (died if record["outcome"] == "died" else other)[last(record)] += 1
    grid = {}
    for combo, runs in by_combo.items():
        levels = sorted(last(r) for r in runs)
        grid[combo] = {"runs": len(runs), "median": levels[len(levels) // 2],
                       "reached": sum(r["outcome"] == "reached" for r in runs),
                       "reach10": sum(level >= 10 for level in levels)}
    return {"levels": top, "runs": len(records), "all": reach(records),
            "classes": {k: {"runs": len(v), "reach": reach(v)} for k, v in by_class.items()},
            "ends": {"died": died, "other": other}, "grid": grid}


def ratings(records: list[dict[str, Any]]) -> dict[str, Any]:
    """Per combination (§23.7): survival (runs not ended by death), the
    median character level at death, and the share of deaths at level 5 or
    below, each rated Easy to Very Hard once it has RATING_MIN_RUNS runs."""
    by_combo: dict[str, list[dict[str, Any]]] = {}
    for record in records:
        by_combo.setdefault(record["character"], []).append(record)
    out = {}
    for combo, runs in by_combo.items():
        deaths = sorted(r.get("clvl") or 0 for r in runs if r["outcome"] == "died")
        survival = 1 - len(deaths) / len(runs)
        median = deaths[len(deaths) // 2] if deaths else None
        early = sum(level <= 5 for level in deaths) / len(runs)
        entry: dict[str, Any] = {"runs": len(runs), "survival": round(survival, 2), "median_death_clvl": median,
                                 "early_deaths": round(early, 2)}
        if len(runs) >= RATING_MIN_RUNS:
            entry["ratings"] = {"survival": rate(survival, (0.75, 0.5, 0.25)),
                                "median_death_clvl": rate(median, (20, 12, 6)) if median is not None else "Easy",
                                "early_deaths": rate(early, (0.1, 0.25, 0.5), higher_is_easier=False)}
        out[combo] = entry
    return out


def queue_features(records: list[dict[str, Any]]) -> dict[str, Any]:
    """The feature grid's counts (§23.6), per class: decisions by brain
    layer, milestones reached, recall trips and causes of death."""
    from . import knowledge
    classes: dict[str, dict[str, Any]] = {}
    for record in records:
        klass = record["character"].rsplit("-", 1)[1]
        entry = classes.get(klass)
        if entry is None:
            # Criterion 2 (§23.2): every spell or prayer the class learns
            # below level 25 (one learned at 25 comes as the game ends), with
            # how often it was cast and its effect seen.
            entry = classes[klass] = {"runs": 0, "layers": {}, "milestones": {}, "causes": {}, "spells": {
                name: {"level": level, "cast": 0, "effect": 0, "evidence": ""}
                for name, level in knowledge.spells(klass).items() if level < SPELL_COVERAGE_LEVEL}}
        entry["runs"] += 1
        for key, count in ((record.get("features") or {}).get("missiles") or {}).items():
            entry.setdefault("missiles", {"shots": 0, "kills": 0})[key] += count
        for name, cast in ((record.get("features") or {}).get("casts") or {}).items():
            spell = entry["spells"].setdefault(name, {"level": None, "cast": 0, "effect": 0, "evidence": ""})
            spell["cast"] += cast.get("cast", 0)
            spell["effect"] += cast.get("effect", 0)
            spell["evidence"] = spell["evidence"] or cast.get("evidence", "")
        for layer, count in ((record.get("features") or {}).get("layers") or {}).items():
            entry["layers"][layer] = entry["layers"].get(layer, 0) + count
        for name in record.get("milestones") or {}:
            entry["milestones"][name] = entry["milestones"].get(name, 0) + 1
        cause = (record.get("death") or {}).get("cause")
        if cause:
            entry["causes"][cause] = entry["causes"].get(cause, 0) + 1
    return classes


def queue_live(home: Path, run_id: str, job: dict[str, Any], full: bool = False, include_screen: bool = True) -> dict[str, Any]:
    run_dir = home / "runs" / run_id
    status = next((read_json(p) for p in sorted(run_dir.glob("status-w*.json"))), None) or {}
    if not full:
        status.pop("decisions", None)
    if not include_screen:
        for drop in ("rows", "colors", "timeline"):
            status.pop(drop, None)
    progress = read_json(run_dir / "progress.json") or {}
    remote = job.get("remote")
    raw_node = remote.get("node") if isinstance(remote, dict) else None
    return {"id": run_id, **{k: job.get(k) for k in ("queue", "platform", "character", "goal", "seed", "step_budget",
                                                     "paused", "started", "commit", "dirty", "build")},
            "node": raw_node if isinstance(raw_node, str) and raw_node else None,
            "milestones": progress.get("milestones", {}), "status": status}


def goal_summary(sub: dict[str, Any], counted: frozenset[str] | set[str]) -> dict[str, Any]:
    """A subqueue's results as the M7 grid shows the main queue's: games and
    combinations that reached the goal, character levels, and each
    combination's runs (maintainer, 2026-11-03: with the main queue idle the
    dashboard showed no goal counts for the A/B runs)."""
    results = [r for r in sub.get("results", []) if r.get("outcome") in counted]
    names = sorted({item["character"] for item in sub.get("items", [])})
    clvls = sorted(r.get("clvl") or 0 for r in results)
    grid = {}
    for name in names:
        mine = [r for r in results if r.get("character") == name]
        grid[name] = {"runs": len(mine), "total": sum(i["character"] == name for i in sub.get("items", [])),
                      "loops": sum(bool(r.get("loops")) for r in mine),
                      "reached": sum(r["outcome"] == "reached" for r in mine),
                      "best": max((r.get("clvl") or 0 for r in mine), default=None),
                      "last": ({k: mine[-1].get(k) for k in ("outcome", "clvl", "max_dlvl", "cause")} if mine else None)}
    return {"games": len(results), "reached": sum(r["outcome"] == "reached" for r in results),
            "combos": len(names), "combos_reached": sum(g["reached"] > 0 for g in grid.values()),
            "median_clvl": statistics.median(clvls) if clvls else None,
            "clvl15": sum(c >= 15 for c in clvls), "clvl20": sum(c >= 20 for c in clvls),
            "early": sum(r["outcome"] == "died" and (r.get("clvl") or 0) <= 5 for r in results),
            "loops": sum(bool(r.get("loops")) for r in results),   # games with a loop finding (session.LoopWatch)
            "grid": grid}


def _matches_campaign(record: dict[str, Any], active: str, bot_mark: str) -> bool:
    campaign = record.get("campaign")
    if campaign:
        return campaign == active
    build = record.get("build") or ""
    return bool(build) and build.split(bot_mark)[0] == active


def _summarize_balrog_findings(
    records: list[dict[str, Any]],
    active_campaign: str,
    bot_mark: str,
    counted: tuple[str, ...],
) -> tuple[list[dict[str, Any]], list[dict[str, Any]], dict[str, int]]:
    defect_rows: list[tuple[tuple[float, float, str], dict[str, Any]]] = []
    other_rows: list[tuple[tuple[float, float, str], dict[str, Any]]] = []
    for r in records:
        if r.get("queue") != "balrog" or not _matches_campaign(r, active_campaign, bot_mark):
            continue
        outcome = r.get("outcome") or ""
        is_defect = outcome in ("finding", "error")
        raw_findings = [str(f) for f in (r.get("findings") or []) if f]
        non_noise = [f for f in raw_findings if not f.startswith(NOISE_FINDINGS)]
        if not is_defect and (outcome not in counted or not non_noise):
            continue
        text = non_noise[0] if non_noise else str(r.get("error") or outcome)
        entry = {
            "id": r.get("id"),
            "platform": r.get("platform"),
            "character": r.get("character"),
            "outcome": outcome,
            "clvl": r.get("clvl"),
            "max_dlvl": r.get("max_dlvl"),
            "ended": r.get("ended"),
            "text": text,
            "count": 1,
        }
        order = (float(r.get("ended") or 0), float(r.get("started") or 0), str(r.get("id") or ""))
        (defect_rows if is_defect else other_rows).append((order, entry))
    defect_rows.sort(key=lambda item: item[0], reverse=True)
    other_rows.sort(key=lambda item: item[0], reverse=True)
    collapsed: list[dict[str, Any]] = []
    seen: dict[tuple[Any, Any, str], dict[str, Any]] = {}
    for _, entry in other_rows:
        kind = entry["text"].split(":", 1)[0]
        key = (entry["platform"], entry["character"], kind)
        if key in seen:
            seen[key]["count"] += 1
            continue
        seen[key] = entry
        collapsed.append(entry)
    shown = collapsed[:BALROG_STUCK_LIMIT]
    meta = {
        "stalls": len(other_rows),
        "groups": len(collapsed),
        "shown_groups": len(shown),
    }
    return [entry for _, entry in defect_rows], shown, meta


def _cached_balrog_findings(
    home: Path,
    active_campaign: str,
    bot_mark: str,
    counted: tuple[str, ...],
) -> tuple[list[dict[str, Any]], list[dict[str, Any]], dict[str, int]]:
    db = run_records.open_ro(home)
    if db is not None:
        try:
            with closing(db):
                db.execute("BEGIN")
                version = db.execute("SELECT count(*), max(rowid) FROM runs").fetchone()
                slot = f"{run_records.path(home)}:balrog_findings:{active_campaign}"
                key = (slot, version)
                return _cache_get_or_set(
                    slot,
                    key,
                    lambda: _summarize_balrog_findings(
                        run_records.records(db, "queue = 'balrog'"), active_campaign, bot_mark, counted
                    ),
                )
        except (sqlite3.Error, ValueError):
            pass
    log = home / "runs.jsonl"
    try:
        st = log.stat()
    except OSError:
        return [], [], {"stalls": 0, "groups": 0, "shown_groups": 0}
    slot = f"{log}:balrog_findings:{active_campaign}"
    key = (slot, (st.st_mtime_ns, st.st_size))
    return _cache_get_or_set(
        slot,
        key,
        lambda: _summarize_balrog_findings(queue_records(log) or [], active_campaign, bot_mark, counted),
    )


def balrog_findings_with_summary(
    home: Path,
    active_campaign: str | None,
    blocked: dict[str, Any] | None = None,
) -> tuple[list[dict[str, Any]], dict[str, int]]:
    """Active-campaign Balrog findings and untruncated summary counts."""
    empty_summary = {"blocking": 0, "cleared": 0, "stalls": 0, "groups": 0, "shown_groups": 0}
    if not active_campaign:
        return [], empty_summary
    from . import queue as q
    defects, stalls, meta = _cached_balrog_findings(home, active_campaign, q.BOT_MARK, q.COUNTED)
    if blocked is None:
        camp = q.QualificationCampaigns(home).state.get("campaigns", {}).get(active_campaign)
        blocked = camp.get("blocked") if isinstance(camp, dict) else {}
    blocked_map = blocked if isinstance(blocked, dict) else {}
    blocked_runs = {str(info.get("run")) for info in blocked_map.values() if isinstance(info, dict) and info.get("run")}
    active_defects: list[dict[str, Any]] = []
    cleared_defects: list[dict[str, Any]] = []
    for row in defects:
        is_blocking = str(row.get("id") or "") in blocked_runs
        copy = {**row, "blocking": is_blocking}
        (active_defects if is_blocking else cleared_defects).append(copy)
    items = active_defects + cleared_defects + [{**row, "blocking": False} for row in stalls]
    summary = {
        "blocking": len(active_defects),
        "cleared": len(cleared_defects),
        "stalls": meta["stalls"],
        "groups": meta["groups"],
        "shown_groups": meta["shown_groups"],
    }
    return items, summary


def balrog_findings(
    home: Path,
    active_campaign: str | None,
    blocked: dict[str, Any] | None = None,
) -> list[dict[str, Any]]:
    """Active-campaign Balrog findings: actively blocking ``finding``/``error``
    runs first, then cleared defects, followed by non-blocking non-noise
    findings such as ``stuck:`` budget stalls (collapsed and bounded)."""
    return balrog_findings_with_summary(home, active_campaign, blocked)[0]


_SLIM_STATUS_DROP = ("rows", "colors", "decisions", "timeline")
_SLIM_SCREEN_KEEP_DROP = ("decisions", "timeline")


def _best_live_id(live: list[dict[str, Any]]) -> str | None:
    """Return the id of the highest-ranked non-paused live run that has a screen."""
    best_key: tuple[int, int, int, int, str] | None = None
    best_id: str | None = None
    for run in live:
        if run.get("paused"):
            continue
        status = run.get("status")
        if not isinstance(status, dict) or not status.get("rows"):
            continue
        rid = str(run.get("id") or "")
        key = (
            int(status.get("clvl") or 0),
            int(status.get("dlvl") or 0),
            int(status.get("xp") or 0),
            int(status.get("step") or 0),
            rid,
        )
        if best_key is None or key > best_key:
            best_key = key
            best_id = rid
    return best_id or None


def _slim_live(live: list[dict[str, Any]], keep_screen_ids: frozenset[str] = frozenset()) -> list[dict[str, Any]]:
    """Copy live run descriptors, stripping multi-KB screen frames unless kept."""
    slim: list[dict[str, Any]] = []
    for run in live:
        status = run.get("status")
        drop = _SLIM_SCREEN_KEEP_DROP if str(run.get("id") or "") in keep_screen_ids else _SLIM_STATUS_DROP
        if isinstance(status, dict):
            slim_status = {k: v for k, v in status.items() if k not in drop}
        else:
            slim_status = status
        slim.append({**run, "status": slim_status})
    return slim


def _balrog_summary(q: dict[str, Any], slim_live: list[dict[str, Any]]) -> dict[str, Any]:
    """Compact Balrog campaign rollup and latest winners for the Overview slice."""
    balrog = q.get("balrog") or {}
    items = balrog.get("items") or {}
    camp = q.get("qualification_campaign") or {}
    cfg = q.get("config") or {}
    blocked_map = camp.get("blocked") or {}
    ports = list(camp.get("platforms") or cfg.get("qualification_platforms") or cfg.get("balrog_platforms") or [])
    by_port: dict[str, dict[str, int]] = {
        p: {"won": 0, "total": 0, "blocked": 0, "live": 0} for p in ports
    }
    winners: list[dict[str, Any]] = []
    won_count = 0
    for key, it in items.items():
        if not isinstance(it, dict):
            continue
        port = str(it.get("platform") or (key.split("/", 1)[0] if "/" in key else "?"))
        ch = str(it.get("character") or (key.split("/", 1)[1] if "/" in key else key))
        bucket = by_port.setdefault(port, {"won": 0, "total": 0, "blocked": 0, "live": 0})
        bucket["total"] += 1
        if it.get("won"):
            won_count += 1
            bucket["won"] += 1
            wins_list = it.get("wins") or []
            latest_win = wins_list[-1] if wins_list and isinstance(wins_list[-1], dict) else {}
            last = it.get("last") or {}
            best = it.get("best") or {}
            ended = latest_win.get("ended") or (last.get("ended") if last.get("outcome") == "reached" else None) or 0
            winners.append({
                "platform": port,
                "character": ch,
                "won": int(it.get("won") or 0),
                "clvl": best.get("clvl") if best.get("clvl") is not None else last.get("clvl"),
                "max_dlvl": best.get("max_dlvl") if best.get("max_dlvl") is not None else last.get("max_dlvl"),
                "steps": last.get("steps") if last.get("outcome") == "reached" else None,
                "restores": latest_win.get("restores"),
                "ended": ended,
                "run": latest_win.get("id") or best.get("run") or last.get("id"),
            })
        if it.get("blocked"):
            bucket["blocked"] += 1
    for port in blocked_map:
        bucket = by_port.setdefault(str(port), {"won": 0, "total": 0, "blocked": 0, "live": 0})
        if bucket["blocked"] == 0:
            bucket["blocked"] = 1
    playing = 0
    for run in slim_live:
        if run.get("queue") == "balrog" and not run.get("paused"):
            playing += 1
            port = str(run.get("platform") or "?")
            by_port.setdefault(port, {"won": 0, "total": 0, "blocked": 0, "live": 0})["live"] += 1
    winners.sort(key=lambda w: (float(w.get("ended") or 0), str(w.get("run") or "")), reverse=True)
    return {
        "total": camp.get("planned_total") or camp.get("total") or len(items),
        "won": camp.get("passed") if camp.get("passed") is not None and not items else won_count,
        "playing": playing,
        "blocked": len(blocked_map),
        "winners": winners,
        "by_port": by_port,
    }


def _smoke_summary(q: dict[str, Any], slim_live: list[dict[str, Any]]) -> dict[str, Any]:
    """Compact smoke-queue per-port and current-build summary without full matrix items."""
    cfg = q.get("config") or {}
    svc = q.get("service") or {}
    cstate = svc.get("build_queue_state") or {}
    cbuild = str((cstate.get("playing") or {}).get("commit") or "")
    cid = str(svc.get("build_queue_build") or "")
    builds = list(q.get("builds") or [])
    bq_platforms = (q.get("build_queue") or {}).get("platforms") or {}
    cports = list(cfg.get("build_platforms") or sorted(bq_platforms.keys()))
    cur = next((b for b in reversed(builds) if cid and b.get("build") == cid), None)
    if cur is None and cbuild:
        cur = next((b for b in reversed(builds) if str(b.get("commit") or "")[:12] == cbuild[:12]), None)
    if cur is None and builds:
        cur = builds[-1]

    def on_build(commit: Any) -> bool:
        return bool(cbuild and commit and str(commit)[:12] == cbuild[:12])

    same_builds = sorted(
        [b for b in builds if (cid and b.get("build") == cid) or on_build(b.get("commit"))],
        key=lambda b: float(b.get("start") or 0),
        reverse=True,
    )
    recent_all = sorted(builds, key=lambda b: float(b.get("start") or 0), reverse=True)
    characters_len = len(q.get("characters") or [])

    by_port: dict[str, dict[str, Any]] = {}
    tot_games = tot_reached = tot_findings = tot_played = tot_combos = 0
    for port in cports:
        pinfo = bq_platforms.get(port) or {}
        combos = len(pinfo.get("items") or {}) or characters_len
        ds = [
            d for d in ((b.get("detail") or {}).get(port) for b in same_builds)
            if d and (d.get("games") or d.get("findings") or d.get("notes"))
        ]
        if len(ds) == 1:
            det = ds[0]
        elif len(ds) > 1:
            det = {
                "games": sum(d.get("games", 0) for d in ds),
                "reached": sum(d.get("reached", 0) for d in ds),
                "died": sum(d.get("died", 0) for d in ds),
                "played": min(combos, sum(d.get("played", 0) for d in ds)) if combos else sum(d.get("played", 0) for d in ds),
                "findings": [f for d in ds for f in (d.get("findings") or [])],
            }
        elif cstate.get("game_unchanged"):
            start_idx = recent_all.index(cur) if cur in recent_all else 0
            det = next(
                (d for d in ((b.get("detail") or {}).get(port) for b in recent_all[start_idx:]) if d and d.get("games")),
                {"games": 0, "reached": 0, "died": 0, "played": 0, "findings": []},
            )
        else:
            det = {"games": 0, "reached": 0, "died": 0, "played": 0, "findings": []}
        ci_on = bool(pinfo and (not cid or pinfo.get("build") == cid))
        ci_next = int(pinfo.get("next") or 0) if ci_on else 0
        retry = pinfo.get("retry") if ci_on else None
        ci_retry = len(retry) if isinstance(retry, list) else (1 if retry else 0)
        live_all = [r for r in slim_live if r.get("queue") == "build" and r.get("platform") == port]
        live_on = sum(1 for r in live_all if not cid or r.get("build") == cid)
        played = max(
            int(det.get("played") or 0),
            min(max(0, ci_next - live_on - ci_retry), combos) if combos else max(0, ci_next - live_on - ci_retry),
        )
        games = int(det.get("games") or 0)
        reached = int(det.get("reached") or 0)
        findings = len(det.get("findings") or [])
        by_port[port] = {
            "games": games,
            "reached": reached,
            "died": int(det.get("died") or 0),
            "findings": findings,
            "played": played,
            "combos": combos,
            "live": sum(1 for r in live_all if not r.get("paused")),
        }
        tot_games += games
        tot_reached += reached
        tot_findings += findings
        tot_played += played
        tot_combos += combos

    compact_cur = None
    if isinstance(cur, dict):
        keys = ("build", "ordinal", "commit", "tags", "subject", "start", "end",
                "games", "reached", "lo", "hi", "median_clvl", "findings", "notes", "ports")
        compact_cur = {k: cur.get(k) for k in keys}
    return {
        "current": compact_cur,
        "games": tot_games,
        "reached": tot_reached,
        "findings": tot_findings,
        "played": tot_played,
        "combos": tot_combos,
        "by_port": by_port,
    }


def split_queue(q: dict[str, Any]) -> dict[str, dict[str, Any]]:
    """Split a full queue() payload into lean per-view slices."""
    now = q.get("now")
    raw_live = list(q.get("live") or [])
    slim_live = _slim_live(raw_live)
    best_id = _best_live_id(raw_live)
    summary_live = _slim_live(raw_live, keep_screen_ids=frozenset([best_id]) if best_id else frozenset())
    smoke_findings = [
        f
        for b in (q.get("builds") or [])
        for d in (b.get("detail") or {}).values()
        for f in (d.get("findings") or [])
        if isinstance(f, dict) and f.get("id")
    ]
    return {
        "queue-summary": {
            "now": now,
            "service": q.get("service") or {},
            "config": q.get("config") or {},
            "races": q.get("races") or [],
            "classes": q.get("classes") or [],
            "characters": q.get("characters") or [],
            "goal": q.get("goal") or {},
            "runs": q.get("runs", 0),
            "recent": q.get("recent") or [],
            "subqueues": q.get("subqueues") or [],
            "qualification_campaign": q.get("qualification_campaign") or {},
            "balrog_qualification": q.get("balrog_qualification") or {},
            "balrog_kills": q.get("balrog_kills") or {},
            "balrog_findings": q.get("balrog_findings") or [],
            "balrog_findings_summary": q.get("balrog_findings_summary") or {},
            "balrog_summary": _balrog_summary(q, slim_live),
            "smoke_summary": _smoke_summary(q, slim_live),
            "live": summary_live,
        },
        "queue-live": {
            "now": now,
            "service": q.get("service") or {},
            "config": q.get("config") or {},
            "races": q.get("races") or [],
            "classes": q.get("classes") or [],
            "subqueues": q.get("subqueues") or [],
            "live": raw_live,
        },
        "queue-builds": {
            "now": now,
            "service": q.get("service") or {},
            "config": q.get("config") or {},
            "characters": q.get("characters") or [],
            "builds": q.get("builds") or [],
            "build_queue": q.get("build_queue") or {"platforms": {}},
            "live": slim_live,
        },
        "queue-balrog": {
            "now": now,
            "service": q.get("service") or {},
            "config": q.get("config") or {},
            "races": q.get("races") or [],
            "classes": q.get("classes") or [],
            "balrog": q.get("balrog") or {"items": {}, "order": []},
            "balrog_qualification": q.get("balrog_qualification") or {},
            "qualification_campaign": q.get("qualification_campaign") or {},
            "balrog_findings": q.get("balrog_findings") or [],
            "balrog_findings_summary": q.get("balrog_findings_summary") or {},
            "balrog_kills": q.get("balrog_kills") or {},
            "smoke_findings": smoke_findings,
            "live": slim_live,
        },
        "queue-balrog-charts": {
            "now": now,
            "config": q.get("config") or {},
            "races": q.get("races") or [],
            "classes": q.get("classes") or [],
            "characters": q.get("characters") or [],
            "qualification_campaign": q.get("qualification_campaign") or {},
            "balrog_analytics": q.get("balrog_analytics") or {},
        },
        "queue-coverage": {
            "now": now,
            "coverage": q.get("coverage"),
        },
        "queue-monsters": {
            "now": now,
            "monsters": q.get("monsters") or {"creatures": {}, "runs": 0, "since": ""},
        },
        "queue-history": {
            "now": now,
            "service": q.get("service") or {},
            "config": q.get("config") or {},
            "races": q.get("races") or [],
            "classes": q.get("classes") or [],
            "goal": q.get("goal") or {},
            "slowest_success": q.get("slowest_success"),
            "budget": q.get("budget"),
            "platforms": q.get("platforms") or {},
            "archived": q.get("archived") or [],
            "ratings": q.get("ratings") or {},
            "features": q.get("features") or {},
            "difficulty": q.get("difficulty") or {},
            "live": slim_live,
        },
    }


def _queue_data(
    *,
    include_coverage: bool = True,
    include_monsters: bool = True,
    include_live_screens: bool = True,
    include_archived: bool = True,
    include_runs: bool = True,
    include_balrog: bool = True,
    include_balrog_charts: bool = True,
    include_builds: bool = True,
    include_subs: bool = True,
) -> dict[str, Any]:
    from . import queue as q
    from . import qualification
    home = q.HOME
    config = q.load_config()
    service = read_json(home / "service.json") or {}
    state = read_json(q.state_path(home, config["goal"], config.get("epoch", ""))) or {}
    running = read_json(home / "running.json") or {}
    since = config.get("stats_since", "")

    balrog_state: dict[str, Any] = {"items": {}, "order": []}
    qualified: dict[str, Any] = {}
    campaign: dict[str, Any] = {}
    active_findings: list[dict[str, Any]] = []
    findings_summary: dict[str, int] = {"blocking": 0, "cleared": 0, "stalls": 0, "groups": 0, "shown_groups": 0}
    active_campaign_id: str | None = None
    if config.get("qualification_enabled") and (include_balrog or include_balrog_charts):
        qual_meta = read_json(home / "qualification.json") or {}
        active_campaign_id = qual_meta.get("active") or None
    if include_balrog:
        balrog_state = read_json(home / "state-balrog.json") or {"items": {}, "order": []}
        balrog_ports = config.get("balrog_platforms") or sorted({k.split("/", 1)[0] for k in balrog_state["items"]})
        qualified = qualification.report(home, qualification.current_builds(home, balrog_ports))
        if config.get("qualification_enabled"):
            campaigns = q.QualificationCampaigns(home)
            campaign = {**campaigns.view(), "enabled": True,
                        "planned_total": len(config.get("qualification_platforms") or config.get("build_platforms") or []) * len(CHARACTERS)}
            pinned = campaigns.balrog()
            balrog_state = pinned.state if pinned else {"items": {}, "order": []}
            active_campaign_id = campaign.get("active") or active_campaign_id
        active_findings, findings_summary = balrog_findings_with_summary(
            home,
            campaign.get("active") if campaign else None,
            campaign.get("blocked") if campaign else {},
        )
        if campaign:
            campaign["findings"] = active_findings
            campaign["findings_summary"] = findings_summary

    runs = (queue_runs(home, config["goal"], q.COUNTED, config.get("epoch", ""), since)
            if include_runs
            else {"ratings": {}, "features": {}, "difficulty": {}, "builds": [], "runs": 0, "recent": []})

    def summary(path: Path) -> dict[str, Any]:
        sub = cached(path, read_json) or {}
        return ({k: sub.get(k) for k in ("name", "created", "finished", "build", "note", "done", "cancelled",
                                          "report", "variant", "ab")} |
                {"items": len(sub.get("items", [])), "results": len(sub.get("results", [])),
                 "reached": sum(r["outcome"] == "reached" for r in sub.get("results", [])),
                 "progress": q.subqueue_report(sub) if not sub.get("done") and sub.get("items") else None,
                 "ab_report": (sub.get("ab_report") or q.ab_report(sub)) if sub.get("ab") else None,
                 "goal": goal_summary(sub, q.COUNTED)})

    newest = {"key": lambda p: p.stat().st_mtime, "reverse": True}
    subs = [summary(path) for path in sorted((home / "subqueues").glob("*.json"), **newest)[:12]] if include_subs else []
    archived = ([summary(path) | {"archive": path.parent.name}
                 for path in sorted(home.glob("archive/*-subqueues/*.json"), **newest)]
                if include_archived else [])
    remote_workers: dict[str, dict[str, Any]] = {}
    raw_rw = service.get("remote_workers")
    if isinstance(raw_rw, dict):
        for name, info in sorted(
            ((k, v) for k, v in raw_rw.items() if isinstance(k, str) and k and isinstance(v, dict)),
            key=lambda kv: kv[0],
        ):
            raw_ports = info.get("ports")
            if isinstance(raw_ports, (list, tuple, set, dict)):
                ports_count = len(raw_ports)
            elif isinstance(raw_ports, (int, float)) and not isinstance(raw_ports, bool) and math.isfinite(raw_ports):
                ports_count = max(0, int(raw_ports))
            else:
                ports_count = 0
            raw_ls = info.get("last_seen")
            if isinstance(raw_ls, (int, float)) and not isinstance(raw_ls, bool) and math.isfinite(raw_ls):
                last_seen: float | None = float(raw_ls)
            else:
                last_seen = None
            remote_workers[name] = {
                "last_seen": last_seen,
                "ports": ports_count,
            }
    return {
        "now": time.time(),
        "service": {
            "up": time.time() - service.get("updated", 0) < 60,
            "updated": service.get("updated"),
            "build": service.get("build"),
            "build_state": service.get("build_state", {}),
            "log": service.get("log", [])[-12:],
            "build_queue_build": service.get("build_queue_build"),
            "build_queue_state": service.get("build_queue_state", {}),
            "remote_workers": remote_workers,
        },
        "config": config,
        "races": list(RACE_KEYS),
        "classes": list(CLASSES),
        "characters": sorted(CHARACTERS),
        "goal": {"name": config["goal"], "what": GOALS[config["goal"]].description.split(". ")[0].rstrip(".") + "."
                 if config["goal"] in GOALS else ""},
        "slowest_success": state.get("slowest_success"),
        "budget": max(int(state["slowest_success"] * config["budget_factor"]), int(config["budget_floor"]))
        if state.get("slowest_success") else config["start_budget"],
        "platforms": state.get("platforms", {}),
        "live": [queue_live(home, run_id, job, include_screen=include_live_screens) for run_id, job in running.items()],
        "subqueues": subs,
        "archived": archived,
        "balrog": balrog_state,
        "balrog_qualification": qualified,
        "qualification_campaign": campaign,
        "balrog_findings": active_findings,
        "balrog_findings_summary": findings_summary,
        "balrog_kills": balrog_kills(home, since) if include_balrog else {},
        "balrog_analytics": balrog_analytics(home, active_campaign_id) if include_balrog_charts else {},
        "monsters": monster_stats(home, since) if include_monsters else {"creatures": {}, "runs": 0, "since": ""},
        "coverage": coverage(home) if include_coverage else None,
        "build_queue": (read_json(home / "state-build.json") or {"platforms": {}}) if include_builds else {"platforms": {}},
        "ratings": runs["ratings"],
        "features": runs["features"],
        "difficulty": runs["difficulty"],
        "builds": runs["builds"],
        "runs": runs["runs"],
        "recent": [
            {k: r.get(k) for k in ("id", "queue", "character", "platform", "outcome", "clvl", "max_dlvl", "steps", "ended")}
            | {"cause": (r.get("death") or {}).get("cause")}
            for r in runs["recent"]
            if r.get("queue") in {"main", "balrog", "build"} | {s["name"] for s in subs}
        ],
    }


def queue() -> dict[str, Any]:
    return _queue_data()


def queue_section(section: str) -> dict[str, Any]:
    """Compute and return one dashboard view's split queue slice."""
    from . import queue as q
    home = q.HOME
    if section == "coverage":
        return {"now": time.time(), "coverage": _http_coverage(home)}
    if section == "monsters":
        since = q.load_config().get("stats_since", "")
        return {"now": time.time(), "monsters": monster_stats(home, since)}
    if section == "live":
        data = _queue_data(
            include_coverage=False,
            include_monsters=False,
            include_live_screens=True,
            include_archived=False,
            include_runs=False,
            include_balrog=False,
            include_balrog_charts=False,
            include_builds=False,
            include_subs=True,
        )
        return split_queue(data)["queue-live"]
    if section == "builds":
        data = _queue_data(
            include_coverage=False,
            include_monsters=False,
            include_live_screens=False,
            include_archived=False,
            include_runs=True,
            include_balrog=False,
            include_balrog_charts=False,
            include_builds=True,
            include_subs=False,
        )
        return split_queue(data)["queue-builds"]
    if section == "balrog":
        data = _queue_data(
            include_coverage=False,
            include_monsters=False,
            include_live_screens=False,
            include_archived=False,
            include_runs=True,
            include_balrog=True,
            include_balrog_charts=False,
            include_builds=False,
            include_subs=False,
        )
        return split_queue(data)["queue-balrog"]
    if section == "balrog_charts":
        config = q.load_config()
        active_camp = (read_json(home / "qualification.json") or {}).get("active") if config.get("qualification_enabled") else None
        return {
            "now": time.time(),
            "config": config,
            "races": list(RACE_KEYS),
            "classes": list(CLASSES),
            "characters": sorted(CHARACTERS),
            "qualification_campaign": {"enabled": bool(config.get("qualification_enabled")), "active": active_camp},
            "balrog_analytics": balrog_analytics(home, active_camp),
        }
    if section == "history":
        data = _queue_data(
            include_coverage=False,
            include_monsters=False,
            include_live_screens=False,
            include_archived=True,
            include_runs=True,
            include_balrog=False,
            include_balrog_charts=False,
            include_builds=False,
            include_subs=False,
        )
        return split_queue(data)["queue-history"]
    if section == "summary":
        data = _queue_data(
            include_coverage=False,
            include_monsters=False,
            include_live_screens=True,
            include_archived=False,
            include_runs=True,
            include_balrog=True,
            include_balrog_charts=False,
            include_builds=True,
            include_subs=True,
        )
        return split_queue(data)["queue-summary"]
    raise ValueError(f"unknown queue section: {section}")


def queue_run(run_id: str) -> dict[str, Any] | None:
    from . import queue as q
    running = read_json(q.HOME / "running.json") or {}
    job = running.get(Path(run_id).name)
    if job is None:
        return None
    live = queue_live(q.HOME, Path(run_id).name, job, full=True)
    status = live["status"]
    traces = sorted((q.HOME / "runs" / live["id"]).glob("w*/*/*/trace.jsonl.gz"))
    timeline = []
    for row in trace_tail(traces[0], TIMELINE * 2) if traces else []:
        match = STATUS.search(row.get("status") or "")
        if row.get("mode") == "COMMAND" and match:
            timeline.append([row["step"], int(match.group(1)), int(match.group(2)),
                             int(match.group(3)), int(match.group(4)), row.get("layer") or ""])
    status["timeline"] = timeline[-TIMELINE:]
    if traces:
        last = trace_tail(traces[0], 1)
        status["kit"] = {"clw": last[0].get("clw"), "oil": last[0].get("oil")} if last else {}
    return {**status, "run": live}


def legend() -> dict[str, Any]:
    """What the page's bars and goals mean, from the code that sets them
    (goals.py), so the explanation cannot drift from the numbers."""
    default = next(iter(GOALS.values())).__class__.__dataclass_fields__["qualify_bar"].default
    return {"seeds": len(QUALIFICATION_SEEDS), "default_bar": default, "class_bars": CLASS_BARS,
            "character_bars": [{"character": c, "goal": g, "bar": b} for (c, g), b in sorted(CHARACTER_BARS.items())],
            "goals": [{"name": g.name, "what": g.description.split(". ")[0].rstrip(".") + ".",
                       "steps": g.step_budget} for g in GOALS.values()]}


def make_handler() -> type[BaseHTTPRequestHandler]:
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802 - http.server API
            url = urlparse(self.path)
            query = {k: v[-1] for k, v in parse_qs(url.query).items()}
            if url.path == "/api/overview":
                body = json.dumps(overview(query.get("round")), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/milestone":
                body = json.dumps(milestone(), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/ports":
                body = json.dumps(ports(), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/queue":
                body = json.dumps(queue(), default=str).encode()
                kind = "application/json"
            elif url.path.startswith("/api/queue_") and url.path[len("/api/queue_"):] in (
                "summary", "live", "builds", "balrog", "balrog_charts", "coverage", "monsters", "history"
            ):
                section = url.path[len("/api/queue_"):]
                body = json.dumps(queue_section(section), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/coverage":
                from .queue import HOME
                body = json.dumps(_http_coverage(HOME, platform=query.get("platform", ""), build=query.get("build", ""),
                                                 klass=query.get("class", "")), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/queue_run":
                body = json.dumps(queue_run(query.get("id", "")), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/disk":
                body = json.dumps(disk(), default=str).encode()
                kind = "application/json"
            elif url.path == "/api/worker":
                body = json.dumps(worker(query.get("session", ""), int(query.get("worker", "0"))),
                                  default=str).encode()
                kind = "application/json"
            elif url.path in ("/", "/index.html"):
                body, kind = INDEX.read_bytes(), "text/html; charset=utf-8"
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", kind)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args: object) -> None:
            pass

    return Handler


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="playtest-dashboard")
    parser.add_argument("--port", type=int, default=8064)
    args = parser.parse_args(argv)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler())
    print(f"playtest dashboard: http://127.0.0.1:{args.port}/", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
