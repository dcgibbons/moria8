#!/usr/bin/env python3
"""Anonymous telemetry collector, static summary exporter, and CLI reporter for play.moria8.org."""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import socketserver
import sqlite3
import sys
import tempfile
import threading
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DB = ROOT / "build" / "webplay-stats.db"

RACE_NAMES = (
    "Human",
    "Half-Elf",
    "Elf",
    "Halfling",
    "Gnome",
    "Dwarf",
    "Half-Orc",
    "Half-Troll",
)

CLASS_NAMES = (
    "Warrior",
    "Mage",
    "Priest",
    "Rogue",
    "Ranger",
    "Paladin",
)

EVENT_TYPES = (
    "session_start",
    "session_heartbeat",
    "session_end",
    "run_finish",
    "save_snapshot",
)

UI_FLAGS = (
    "audio",
    "fullscreen",
    "keys",
    "keypad",
    "export",
    "import",
    "clear",
    "reset",
)

DEPTH_BUCKETS = (
    ("Town (0)", 0, 0),
    ("DL 1-5", 1, 5),
    ("DL 6-10", 6, 10),
    ("DL 11-20", 11, 20),
    ("DL 21-35", 21, 35),
    ("DL 36-50+", 36, 999),
)

DURATION_BUCKETS = (
    ("<1m", 0, 59),
    ("1-5m", 60, 299),
    ("5-15m", 300, 899),
    ("15-60m", 900, 3599),
    ("60m+", 3600, 10**9),
)

MAX_BODY_BYTES = 4096
SESSION_ID_RE = re.compile(r"^[a-f0-9-]{8,64}$")
VERSION_RE = re.compile(r"^[a-zA-Z0-9._+-]{0,32}$")
HASH_RE = re.compile(r"^[a-f0-9]{8,64}$")
SLOT_RE = re.compile(r"^[A-Z0-9_.]{1,16}$")

# Binary layout constants verified against core/6502/{player,score_io,zeropage}.s
HOF_HEADER_SIZE = 4
HOF_ENTRY_SIZE = 23
HOF_MAX_ENTRIES = 10

SAVE_V3_MAGIC = b"M8SV"
SAVE_V3_VERSION = 0x23
SAVE_V3_HEADER_SIZE = 8
SAVE_V3_PLAYER_OFFSET = 8
SAVE_V3_PLAYER_SIZE = 114
SAVE_V3_BG_SIZE = 160
SAVE_V3_ZP_OFFSET = SAVE_V3_PLAYER_OFFSET + SAVE_V3_PLAYER_SIZE + SAVE_V3_BG_SIZE  # 282
SAVE_V3_ZP_SIZE = 32
SAVE_V3_MIN_BYTES = SAVE_V3_ZP_OFFSET + SAVE_V3_ZP_SIZE  # 314


def _is_int(val: object, lo: int, hi: int) -> bool:
    return type(val) is int and lo <= val <= hi


def _is_bool(val: object) -> bool:
    return type(val) is bool


def parse_hall_of_fame(data: bytes) -> list[dict[str, object]]:
    """Reference parser for Moria8 HALL.OF.FAME (mirrors webplay/index.html)."""
    if len(data) < HOF_HEADER_SIZE:
        return []
    if data[0:3] != b"MH\x01":
        return []
    count = data[3]
    if count > HOF_MAX_ENTRIES:
        return []
    entries: list[dict[str, object]] = []
    for i in range(count):
        off = HOF_HEADER_SIZE + i * HOF_ENTRY_SIZE
        if off + HOF_ENTRY_SIZE > len(data):
            break
        rec = data[off : off + HOF_ENTRY_SIZE]
        score = rec[16] | (rec[17] << 8) | (rec[18] << 16)
        level = rec[19]
        max_dlvl = rec[20]
        race = rec[21]
        class_byte = rec[22]
        class_id = class_byte & 0x7F
        winner = (class_byte & 0x80) != 0
        if race >= len(RACE_NAMES) or class_id >= len(CLASS_NAMES):
            continue
        if not (1 <= level <= 40) or max_dlvl > 99:
            continue
        entry_hash = hashlib.sha256(rec).hexdigest()[:24]
        entries.append(
            {
                "entry_hash": entry_hash,
                "score": score,
                "level": level,
                "max_dlvl": max_dlvl,
                "race": race,
                "class_id": class_id,
                "winner": winner,
            }
        )
    return entries


def parse_save_v3(data: bytes) -> dict[str, object] | None:
    """Reference parser for Moria8 Save Schema V3 ('M8SV', $23)."""
    if len(data) < SAVE_V3_MIN_BYTES:
        return None
    if data[0:4] != SAVE_V3_MAGIC or data[7] != SAVE_V3_VERSION:
        return None
    pl = SAVE_V3_PLAYER_OFFSET
    zp = SAVE_V3_ZP_OFFSET
    race = data[pl + 17]
    class_id = data[pl + 18]
    level = data[pl + 19]
    dlvl = data[pl + 20]
    gold = data[pl + 43] | (data[pl + 44] << 8) | (data[pl + 45] << 16)
    xp = data[pl + 46] | (data[pl + 47] << 8) | (data[pl + 48] << 16)
    max_dlvl = data[pl + 56]
    turns = data[zp] | (data[zp + 1] << 8)
    flags = data[zp + 3]
    wizard = (flags & 0x02) != 0
    winner = (flags & 0x04) != 0
    if race >= len(RACE_NAMES) or class_id >= len(CLASS_NAMES):
        return None
    if not (1 <= level <= 40) or dlvl > 99 or max_dlvl > 99:
        return None
    return {
        "race": race,
        "class_id": class_id,
        "level": level,
        "dlvl": dlvl,
        "max_dlvl": max_dlvl,
        "gold": gold,
        "xp": xp,
        "turns": turns,
        "wizard": wizard,
        "winner": winner,
    }


def validate_event(payload: object) -> dict[str, object]:
    """Validate and normalize one incoming telemetry payload."""
    if not isinstance(payload, dict):
        raise ValueError("Payload must be a JSON object")

    ev_type = payload.get("type")
    if ev_type not in EVENT_TYPES:
        raise ValueError("Unsupported event type")

    session_id = payload.get("session_id")
    if not isinstance(session_id, str) or not SESSION_ID_RE.match(session_id):
        raise ValueError("Invalid session_id")

    version = payload.get("version", "")
    if not isinstance(version, str) or not VERSION_RE.match(version):
        raise ValueError("Invalid version")

    if ev_type in ("session_start", "session_heartbeat", "session_end"):
        device = payload.get("device", "desktop")
        if device not in ("desktop", "mobile"):
            raise ValueError("Invalid device")
        active_sec = payload.get("active_sec", 0)
        key_count = payload.get("key_count", 0)
        if not _is_int(active_sec, 0, 86400):
            raise ValueError("Invalid active_sec")
        if not _is_int(key_count, 0, 5_000_000):
            raise ValueError("Invalid key_count")
        ui = payload.get("ui", {})
        if not isinstance(ui, dict):
            raise ValueError("Invalid ui map")
        clean_ui: dict[str, int] = {}
        for flag in UI_FLAGS:
            val = ui.get(flag, False)
            if not _is_bool(val):
                raise ValueError(f"Invalid ui.{flag}")
            clean_ui[flag] = 1 if val else 0
        return {
            "type": ev_type,
            "session_id": session_id,
            "version": version,
            "device": device,
            "active_sec": active_sec,
            "key_count": key_count,
            "ui": clean_ui,
        }

    if ev_type == "run_finish":
        race = payload.get("race")
        class_id = payload.get("class_id")
        level = payload.get("level")
        max_dlvl = payload.get("max_dlvl")
        score = payload.get("score")
        winner = payload.get("winner", False)
        entry_hash = payload.get("entry_hash")
        if not _is_int(race, 0, len(RACE_NAMES) - 1):
            raise ValueError("Invalid race")
        if not _is_int(class_id, 0, len(CLASS_NAMES) - 1):
            raise ValueError("Invalid class_id")
        if not _is_int(level, 1, 40):
            raise ValueError("Invalid level")
        if not _is_int(max_dlvl, 0, 99):
            raise ValueError("Invalid max_dlvl")
        if not _is_int(score, 0, 50_000_000):
            raise ValueError("Invalid score")
        if not _is_bool(winner):
            raise ValueError("Invalid winner")
        if not isinstance(entry_hash, str) or not HASH_RE.match(entry_hash):
            raise ValueError("Invalid entry_hash")
        return {
            "type": ev_type,
            "session_id": session_id,
            "version": version,
            "race": race,
            "class_id": class_id,
            "level": level,
            "max_dlvl": max_dlvl,
            "score": score,
            "winner": 1 if winner else 0,
            "entry_hash": entry_hash,
        }

    # save_snapshot
    slot = payload.get("slot", "THE.GAME")
    race = payload.get("race")
    class_id = payload.get("class_id")
    level = payload.get("level")
    dlvl = payload.get("dlvl")
    max_dlvl = payload.get("max_dlvl")
    gold = payload.get("gold")
    xp = payload.get("xp")
    turns = payload.get("turns")
    wizard = payload.get("wizard", False)
    winner = payload.get("winner", False)
    digest = payload.get("digest")
    if not isinstance(slot, str) or not SLOT_RE.match(slot):
        raise ValueError("Invalid slot")
    if not _is_int(race, 0, len(RACE_NAMES) - 1):
        raise ValueError("Invalid race")
    if not _is_int(class_id, 0, len(CLASS_NAMES) - 1):
        raise ValueError("Invalid class_id")
    if not _is_int(level, 1, 40):
        raise ValueError("Invalid level")
    if not _is_int(dlvl, 0, 99):
        raise ValueError("Invalid dlvl")
    if not _is_int(max_dlvl, 0, 99):
        raise ValueError("Invalid max_dlvl")
    if not _is_int(gold, 0, 16_777_215):
        raise ValueError("Invalid gold")
    if not _is_int(xp, 0, 16_777_215):
        raise ValueError("Invalid xp")
    if not _is_int(turns, 0, 65535):
        raise ValueError("Invalid turns")
    if not _is_bool(wizard) or not _is_bool(winner):
        raise ValueError("Invalid flags")
    if not isinstance(digest, str) or not HASH_RE.match(digest):
        raise ValueError("Invalid digest")
    return {
        "type": ev_type,
        "session_id": session_id,
        "version": version,
        "slot": slot,
        "race": race,
        "class_id": class_id,
        "level": level,
        "dlvl": dlvl,
        "max_dlvl": max_dlvl,
        "gold": gold,
        "xp": xp,
        "turns": turns,
        "wizard": 1 if wizard else 0,
        "winner": 1 if winner else 0,
        "digest": digest,
    }


def open_db(db_path: Path) -> sqlite3.Connection:
    """Open or initialize the SQLite telemetry database."""
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), timeout=5.0, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute("PRAGMA busy_timeout=5000")
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS sessions (
            session_id TEXT PRIMARY KEY,
            started_at INTEGER NOT NULL,
            last_seen_at INTEGER NOT NULL,
            version TEXT NOT NULL DEFAULT '',
            device TEXT NOT NULL DEFAULT 'desktop',
            active_sec INTEGER NOT NULL DEFAULT 0,
            key_count INTEGER NOT NULL DEFAULT 0,
            used_audio INTEGER NOT NULL DEFAULT 0,
            used_fullscreen INTEGER NOT NULL DEFAULT 0,
            used_keys INTEGER NOT NULL DEFAULT 0,
            used_keypad INTEGER NOT NULL DEFAULT 0,
            used_export INTEGER NOT NULL DEFAULT 0,
            used_import INTEGER NOT NULL DEFAULT 0,
            used_clear INTEGER NOT NULL DEFAULT 0,
            used_reset INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_sessions_started_at ON sessions(started_at);

        CREATE TABLE IF NOT EXISTS runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            recorded_at INTEGER NOT NULL,
            version TEXT NOT NULL DEFAULT '',
            race INTEGER NOT NULL,
            class_id INTEGER NOT NULL,
            level INTEGER NOT NULL,
            max_dlvl INTEGER NOT NULL,
            score INTEGER NOT NULL,
            winner INTEGER NOT NULL DEFAULT 0,
            entry_hash TEXT NOT NULL,
            UNIQUE(session_id, entry_hash)
        );
        CREATE INDEX IF NOT EXISTS idx_runs_recorded_at ON runs(recorded_at);

        CREATE TABLE IF NOT EXISTS saves (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            recorded_at INTEGER NOT NULL,
            version TEXT NOT NULL DEFAULT '',
            slot TEXT NOT NULL,
            race INTEGER NOT NULL,
            class_id INTEGER NOT NULL,
            level INTEGER NOT NULL,
            dlvl INTEGER NOT NULL,
            max_dlvl INTEGER NOT NULL,
            gold INTEGER NOT NULL,
            xp INTEGER NOT NULL,
            turns INTEGER NOT NULL,
            wizard INTEGER NOT NULL DEFAULT 0,
            winner INTEGER NOT NULL DEFAULT 0,
            digest TEXT NOT NULL,
            UNIQUE(session_id, digest)
        );
        CREATE INDEX IF NOT EXISTS idx_saves_recorded_at ON saves(recorded_at);

        CREATE TABLE IF NOT EXISTS ingest_meta (
            key TEXT PRIMARY KEY,
            value INTEGER NOT NULL DEFAULT 0
        );
        """
    )
    conn.commit()
    return conn


def increment_meta(conn: sqlite3.Connection, key: str, delta: int = 1) -> None:
    conn.execute(
        """
        INSERT INTO ingest_meta(key, value) VALUES (?, ?)
        ON CONFLICT(key) DO UPDATE SET value = value + excluded.value
        """,
        (key, delta),
    )
    conn.commit()


def record_event(conn: sqlite3.Connection, ev: dict[str, object], now: int | None = None) -> None:
    """Persist one validated event idempotently."""
    ts = int(now if now is not None else time.time())
    ev_type = ev["type"]

    if ev_type in ("session_start", "session_heartbeat", "session_end"):
        ui: dict[str, int] = ev["ui"]  # type: ignore[assignment]
        conn.execute(
            """
            INSERT INTO sessions (
                session_id, started_at, last_seen_at, version, device,
                active_sec, key_count,
                used_audio, used_fullscreen, used_keys, used_keypad,
                used_export, used_import, used_clear, used_reset
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(session_id) DO UPDATE SET
                last_seen_at = MAX(last_seen_at, excluded.last_seen_at),
                version = CASE WHEN excluded.version != '' THEN excluded.version ELSE version END,
                device = excluded.device,
                active_sec = MAX(active_sec, excluded.active_sec),
                key_count = MAX(key_count, excluded.key_count),
                used_audio = MAX(used_audio, excluded.used_audio),
                used_fullscreen = MAX(used_fullscreen, excluded.used_fullscreen),
                used_keys = MAX(used_keys, excluded.used_keys),
                used_keypad = MAX(used_keypad, excluded.used_keypad),
                used_export = MAX(used_export, excluded.used_export),
                used_import = MAX(used_import, excluded.used_import),
                used_clear = MAX(used_clear, excluded.used_clear),
                used_reset = MAX(used_reset, excluded.used_reset)
            """,
            (
                ev["session_id"],
                ts,
                ts,
                ev["version"],
                ev["device"],
                ev["active_sec"],
                ev["key_count"],
                ui["audio"],
                ui["fullscreen"],
                ui["keys"],
                ui["keypad"],
                ui["export"],
                ui["import"],
                ui["clear"],
                ui["reset"],
            ),
        )
        conn.commit()
        return

    if ev_type == "run_finish":
        conn.execute(
            """
            INSERT OR IGNORE INTO runs (
                session_id, recorded_at, version, race, class_id,
                level, max_dlvl, score, winner, entry_hash
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                ev["session_id"],
                ts,
                ev["version"],
                ev["race"],
                ev["class_id"],
                ev["level"],
                ev["max_dlvl"],
                ev["score"],
                ev["winner"],
                ev["entry_hash"],
            ),
        )
        conn.commit()
        return

    # save_snapshot
    conn.execute(
        """
        INSERT OR IGNORE INTO saves (
            session_id, recorded_at, version, slot, race, class_id,
            level, dlvl, max_dlvl, gold, xp, turns, wizard, winner, digest
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            ev["session_id"],
            ts,
            ev["version"],
            ev["slot"],
            ev["race"],
            ev["class_id"],
            ev["level"],
            ev["dlvl"],
            ev["max_dlvl"],
            ev["gold"],
            ev["xp"],
            ev["turns"],
            ev["wizard"],
            ev["winner"],
            ev["digest"],
        ),
    )
    conn.commit()


def _window_totals(conn: sqlite3.Connection, min_ts: int) -> dict[str, object]:
    s_row = conn.execute(
        "SELECT COUNT(*) AS cnt, COALESCE(SUM(active_sec), 0) AS sec FROM sessions WHERE started_at >= ?",
        (min_ts,),
    ).fetchone()
    r_row = conn.execute(
        """
        SELECT COUNT(*) AS cnt,
               COALESCE(SUM(winner), 0) AS wins,
               COALESCE(MAX(max_dlvl), 0) AS max_dl,
               COALESCE(MAX(level), 0) AS max_lv,
               COALESCE(MAX(score), 0) AS max_score
        FROM runs WHERE recorded_at >= ?
        """,
        (min_ts,),
    ).fetchone()
    v_row = conn.execute(
        """
        SELECT COUNT(*) AS cnt,
               COALESCE(MAX(max_dlvl), 0) AS max_dl,
               COALESCE(MAX(level), 0) AS max_lv
        FROM saves WHERE wizard = 0 AND recorded_at >= ?
        """,
        (min_ts,),
    ).fetchone()
    return {
        "sessions": int(s_row["cnt"]),
        "active_hours": round(int(s_row["sec"]) / 3600.0, 1),
        "completed_runs": int(r_row["cnt"]),
        "victories": int(r_row["wins"]),
        "saves": int(v_row["cnt"]),
        "deepest_dlvl": max(int(r_row["max_dl"]), int(v_row["max_dl"])),
        "highest_level": max(int(r_row["max_lv"]), int(v_row["max_lv"])),
        "highest_score": int(r_row["max_score"]),
    }


def build_public_summary(conn: sqlite3.Connection, now: int | None = None) -> dict[str, object]:
    """Compute public, fully anonymous aggregate stats JSON (no session IDs, names, or wizard data)."""
    ts = int(now if now is not None else time.time())
    cutoff_30d = ts - 30 * 86400

    run_races = {int(r["race"]): int(r["cnt"]) for r in conn.execute("SELECT race, COUNT(*) AS cnt FROM runs GROUP BY race")}
    save_races = {
        int(r["race"]): int(r["cnt"])
        for r in conn.execute("SELECT race, COUNT(*) AS cnt FROM saves WHERE wizard = 0 GROUP BY race")
    }
    races = [
        {
            "id": idx,
            "name": name,
            "runs": run_races.get(idx, 0),
            "saves": save_races.get(idx, 0),
        }
        for idx, name in enumerate(RACE_NAMES)
    ]

    run_classes = {
        int(r["class_id"]): int(r["cnt"])
        for r in conn.execute("SELECT class_id, COUNT(*) AS cnt FROM runs GROUP BY class_id")
    }
    save_classes = {
        int(r["class_id"]): int(r["cnt"])
        for r in conn.execute("SELECT class_id, COUNT(*) AS cnt FROM saves WHERE wizard = 0 GROUP BY class_id")
    }
    classes = [
        {
            "id": idx,
            "name": name,
            "runs": run_classes.get(idx, 0),
            "saves": save_classes.get(idx, 0),
        }
        for idx, name in enumerate(CLASS_NAMES)
    ]

    depth_buckets = []
    for label, lo, hi in DEPTH_BUCKETS:
        rc = conn.execute(
            "SELECT COUNT(*) FROM runs WHERE max_dlvl BETWEEN ? AND ?", (lo, hi)
        ).fetchone()[0]
        sc = conn.execute(
            "SELECT COUNT(*) FROM saves WHERE wizard = 0 AND max_dlvl BETWEEN ? AND ?", (lo, hi)
        ).fetchone()[0]
        depth_buckets.append({"label": label, "runs": int(rc), "saves": int(sc)})

    today_utc = datetime.fromtimestamp(ts, tz=timezone.utc).date()
    start_day = today_utc - timedelta(days=29)
    start_epoch = int(datetime(start_day.year, start_day.month, start_day.day, tzinfo=timezone.utc).timestamp())

    day_sessions = {
        r["d"]: (int(r["cnt"]), int(r["sec"]))
        for r in conn.execute(
            """
            SELECT strftime('%Y-%m-%d', started_at, 'unixepoch') AS d,
                   COUNT(*) AS cnt,
                   COALESCE(SUM(active_sec), 0) AS sec
            FROM sessions
            WHERE started_at >= ?
            GROUP BY d
            """,
            (start_epoch,),
        )
    }
    day_runs = {
        r["d"]: int(r["cnt"])
        for r in conn.execute(
            """
            SELECT strftime('%Y-%m-%d', recorded_at, 'unixepoch') AS d,
                   COUNT(*) AS cnt
            FROM runs
            WHERE recorded_at >= ?
            GROUP BY d
            """,
            (start_epoch,),
        )
    }
    daily_30d = []
    for offset in range(30):
        day_str = (start_day + timedelta(days=offset)).isoformat()
        scnt, ssec = day_sessions.get(day_str, (0, 0))
        daily_30d.append(
            {
                "date": day_str,
                "sessions": scnt,
                "active_hours": round(ssec / 3600.0, 2),
                "runs": day_runs.get(day_str, 0),
            }
        )

    return {
        "generated_at": datetime.fromtimestamp(ts, tz=timezone.utc).isoformat().replace("+00:00", "Z"),
        "all_time": _window_totals(conn, 0),
        "last_30d": _window_totals(conn, cutoff_30d),
        "races": races,
        "classes": classes,
        "depth_buckets": depth_buckets,
        "daily_30d": daily_30d,
    }


def build_private_report(conn: sqlite3.Connection, now: int | None = None) -> dict[str, object]:
    """Compute maintainer-only breakdown including device split, UI buttons, and rejected payloads."""
    public = build_public_summary(conn, now=now)
    total_sessions = max(1, int(public["all_time"]["sessions"]))  # type: ignore[index]

    dev_rows = {
        r["device"]: int(r["cnt"])
        for r in conn.execute("SELECT device, COUNT(*) AS cnt FROM sessions GROUP BY device")
    }
    devices = {
        "desktop": dev_rows.get("desktop", 0),
        "mobile": dev_rows.get("mobile", 0),
    }

    duration_buckets = []
    for label, lo, hi in DURATION_BUCKETS:
        cnt = conn.execute(
            "SELECT COUNT(*) FROM sessions WHERE active_sec BETWEEN ? AND ?", (lo, hi)
        ).fetchone()[0]
        duration_buckets.append({"label": label, "sessions": int(cnt)})

    ui_cols = ", ".join(f"COALESCE(SUM(used_{flag}), 0) AS {flag}" for flag in UI_FLAGS)
    ui_row = conn.execute(f"SELECT {ui_cols} FROM sessions").fetchone()
    ui_features = {
        flag: {
            "sessions": int(ui_row[flag]),
            "pct": round(100.0 * int(ui_row[flag]) / total_sessions, 1) if public["all_time"]["sessions"] else 0.0,  # type: ignore[index]
        }
        for flag in UI_FLAGS
    }

    versions = [
        {"version": r["version"] or "(unknown)", "sessions": int(r["cnt"])}
        for r in conn.execute(
            "SELECT version, COUNT(*) AS cnt FROM sessions GROUP BY version ORDER BY cnt DESC"
        )
    ]

    wizard_saves = int(conn.execute("SELECT COUNT(*) FROM saves WHERE wizard = 1").fetchone()[0])
    rej_row = conn.execute("SELECT value FROM ingest_meta WHERE key = 'rejected_events'").fetchone()
    rejected_events = int(rej_row[0]) if rej_row else 0

    return {
        **public,
        "private": {
            "devices": devices,
            "session_duration_buckets": duration_buckets,
            "ui_features": ui_features,
            "versions": versions,
            "wizard_saves": wizard_saves,
            "rejected_events": rejected_events,
        },
    }


def format_private_report(report: dict[str, object]) -> str:
    """Format private maintainer report as readable plain text."""
    at = report["all_time"]  # type: ignore[index]
    l30 = report["last_30d"]  # type: ignore[index]
    priv = report["private"]  # type: ignore[index]
    lines = [
        f"Moria8 Webplay Stats Report ({report['generated_at']})",
        "=" * 60,
        f"All-time : {at['sessions']} sessions | {at['active_hours']} h | "
        f"{at['completed_runs']} runs ({at['victories']} wins) | {at['saves']} saves | "
        f"deepest DL:{at['deepest_dlvl']} | max LV:{at['highest_level']} | top score:{at['highest_score']}",
        f"Last 30d : {l30['sessions']} sessions | {l30['active_hours']} h | "
        f"{l30['completed_runs']} runs ({l30['victories']} wins) | {l30['saves']} saves",
        "",
        f"Devices  : desktop={priv['devices']['desktop']} mobile={priv['devices']['mobile']}",
        "Duration : " + ", ".join(f"{b['label']}={b['sessions']}" for b in priv["session_duration_buckets"]),
        "UI usage : "
        + ", ".join(f"{k}={v['sessions']} ({v['pct']}%)" for k, v in priv["ui_features"].items()),
        "Versions : " + (", ".join(f"{v['version']}:{v['sessions']}" for v in priv["versions"]) or "none"),
        f"Filtered : wizard_saves={priv['wizard_saves']} rejected_events={priv['rejected_events']}",
        "",
        "Races    : " + ", ".join(f"{r['name']}={r['runs']}r/{r['saves']}s" for r in report["races"]),  # type: ignore[attr-defined]
        "Classes  : " + ", ".join(f"{c['name']}={c['runs']}r/{c['saves']}s" for c in report["classes"]),  # type: ignore[attr-defined]
        "Depths   : " + ", ".join(f"{d['label']}={d['runs']}r/{d['saves']}s" for d in report["depth_buckets"]),  # type: ignore[attr-defined]
    ]
    return "\n".join(lines)


def write_json_atomic(path: Path, payload: dict[str, object]) -> None:
    """Write ``payload`` as compact JSON atomically inside ``path.parent``."""
    path.parent.mkdir(parents=True, exist_ok=True)
    data = json.dumps(payload, separators=(",", ":")) + "\n"
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(data)
        os.chmod(tmp_name, 0o644)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


class StatsServerState:
    def __init__(self, conn: sqlite3.Connection, static_out: Path | None) -> None:
        self.conn = conn
        self.static_out = static_out
        self.lock = threading.Lock()
        self._cache_ts = 0.0
        self._cache_json = b""

    def ingest(self, raw_body: bytes) -> tuple[int, bytes]:
        if len(raw_body) > MAX_BODY_BYTES:
            with self.lock:
                increment_meta(self.conn, "rejected_events")
            return 413, b'{"error":"payload too large"}\n'
        try:
            parsed = json.loads(raw_body.decode("utf-8"))
            ev = validate_event(parsed)
        except Exception:
            with self.lock:
                increment_meta(self.conn, "rejected_events")
            return 400, b'{"error":"invalid payload"}\n'

        with self.lock:
            record_event(self.conn, ev)
            self._cache_ts = 0.0
        return 204, b""

    def public_json_bytes(self) -> bytes:
        now = time.monotonic()
        with self.lock:
            if not self._cache_json or (now - self._cache_ts) >= 15.0:
                summary = build_public_summary(self.conn)
                self._cache_json = (json.dumps(summary, separators=(",", ":")) + "\n").encode("utf-8")
                self._cache_ts = now
            return self._cache_json

    def export_static(self) -> None:
        if self.static_out is None:
            return
        with self.lock:
            summary = build_public_summary(self.conn)
        write_json_atomic(self.static_out, summary)


class ThreadedStatsServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(state: StatsServerState) -> type[http.server.BaseHTTPRequestHandler]:
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: object) -> None:
            pass

        def do_GET(self) -> None:
            path = self.path.split("?", 1)[0]
            if path == "/healthz":
                body = b'{"ok":true}\n'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if path in ("/api/stats.json", "/stats.json"):
                body = state.public_json_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Cache-Control", "public, max-age=30")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:
            path = self.path.split("?", 1)[0]
            if path != "/api/stats":
                self.send_response(404)
                self.end_headers()
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = -1
            if length < 0 or length > MAX_BODY_BYTES:
                with state.lock:
                    increment_meta(state.conn, "rejected_events")
                self.send_response(400 if length < 0 else 413)
                self.end_headers()
                return
            raw = self.rfile.read(length)
            status, body = state.ingest(raw)
            self.send_response(status)
            if body:
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if body:
                self.wfile.write(body)

    return Handler


def verify_binary_offsets(root: Path = ROOT) -> None:
    """Assert that Python/JS offsets match the 6502 core sources and save_schema.json."""
    score_io = (root / "core" / "6502" / "score_io.s").read_text(encoding="utf-8")
    player_s = (root / "core" / "6502" / "player.s").read_text(encoding="utf-8")
    zp_s = (root / "core" / "6502" / "zeropage.s").read_text(encoding="utf-8")
    schema = json.loads((root / "data" / "save_schema.json").read_text(encoding="utf-8"))

    def const_val(text: str, name: str) -> int:
        m = re.search(rf"^\.const\s+{re.escape(name)}\s*=\s*(\$[0-9a-fA-F]+|\d+)", text, re.M)
        if not m:
            raise AssertionError(f"Missing .const {name}")
        raw = m.group(1)
        return int(raw[1:], 16) if raw.startswith("$") else int(raw)

    def label_hex(text: str, name: str) -> int:
        m = re.search(rf"^\.label\s+{re.escape(name)}\s*=\s*\$([0-9a-fA-F]+)", text, re.M)
        if not m:
            raise AssertionError(f"Missing .label {name}")
        return int(m.group(1), 16)

    assert const_val(score_io, "HISCORE_HEADER_SIZE") == HOF_HEADER_SIZE
    assert const_val(score_io, "HISCORE_ENTRY_SIZE") == HOF_ENTRY_SIZE
    assert const_val(score_io, "HISCORE_MAX_ENTRIES") == HOF_MAX_ENTRIES

    assert schema["magic"].encode("ascii") == SAVE_V3_MAGIC
    assert schema["version_byte"] == SAVE_V3_VERSION
    assert schema["header_size"] == SAVE_V3_HEADER_SIZE

    assert const_val(player_s, "PL_RACE") == 17
    assert const_val(player_s, "PL_CLASS") == 18
    assert const_val(player_s, "PL_LEVEL") == 19
    assert const_val(player_s, "PL_DLEVEL") == 20
    assert const_val(player_s, "PL_GOLD_0") == 43
    assert const_val(player_s, "PL_XP_0") == 46
    assert const_val(player_s, "PL_MAX_DLVL") == 56
    assert const_val(player_s, "PL_STRUCT_SIZE") == SAVE_V3_PLAYER_SIZE

    assert label_hex(zp_s, "zp_turn_lo") == 0x40
    assert label_hex(zp_s, "zp_game_flags") == 0x43
    assert const_val(zp_s, "GAME_FLAG_WIZARD") == 0x02
    assert const_val(zp_s, "GAME_FLAG_WINNER") == 0x04


def run_selftest() -> None:
    """Verify source binary offsets, parsers, validation, HTTP ingest, privacy, and reports."""
    verify_binary_offsets(ROOT)

    # 1. HALL.OF.FAME binary fixture
    hof = bytearray(b"MH\x01\x02")
    e1 = bytearray(b"THORIN          ") + bytes([0x4A, 0x01, 0x00, 1, 1, 5, 0])  # score=330, lv=1, dl=1, Dwarf Warrior
    e2 = bytearray(b"LEGOLAS         ") + bytes([0x10, 0x27, 0x00, 25, 50, 2, 0x84])  # score=10000, lv=25, dl=50, Elf Ranger winner
    hof.extend(e1 + e2)
    parsed_hof = parse_hall_of_fame(bytes(hof))
    assert len(parsed_hof) == 2
    assert parsed_hof[0]["score"] == 330 and parsed_hof[0]["race"] == 5 and parsed_hof[0]["winner"] is False
    assert parsed_hof[1]["score"] == 10000 and parsed_hof[1]["class_id"] == 4 and parsed_hof[1]["winner"] is True

    # 2. Save Schema V3 ("M8SV", $23) binary fixture
    sav = bytearray(SAVE_V3_MIN_BYTES)
    sav[0:8] = b"M8SV\x05\x02\x30\x23"
    sav[SAVE_V3_PLAYER_OFFSET + 17] = 7   # Half-Troll
    sav[SAVE_V3_PLAYER_OFFSET + 18] = 0   # Warrior
    sav[SAVE_V3_PLAYER_OFFSET + 19] = 14  # level 14
    sav[SAVE_V3_PLAYER_OFFSET + 20] = 12  # dlvl 12
    sav[SAVE_V3_PLAYER_OFFSET + 43 : SAVE_V3_PLAYER_OFFSET + 46] = (12345).to_bytes(3, "little")
    sav[SAVE_V3_PLAYER_OFFSET + 46 : SAVE_V3_PLAYER_OFFSET + 49] = (98765).to_bytes(3, "little")
    sav[SAVE_V3_PLAYER_OFFSET + 56] = 18  # max_dlvl 18
    sav[SAVE_V3_ZP_OFFSET : SAVE_V3_ZP_OFFSET + 2] = (4321).to_bytes(2, "little")
    sav[SAVE_V3_ZP_OFFSET + 3] = 0x00
    parsed_sav = parse_save_v3(bytes(sav))
    assert parsed_sav is not None
    assert parsed_sav["race"] == 7 and parsed_sav["level"] == 14 and parsed_sav["max_dlvl"] == 18
    assert parsed_sav["gold"] == 12345 and parsed_sav["xp"] == 98765 and parsed_sav["turns"] == 4321
    assert parsed_sav["wizard"] is False

    # 3. Live HTTP server + SQLite + static atomic export + privacy guarantees
    build_root = ROOT / "build"
    build_root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="webplay-stats-test-", dir=build_root) as tmp:
        tmp_path = Path(tmp)
        db_path = tmp_path / "stats.db"
        static_path = tmp_path / "stats.json"
        conn = open_db(db_path)
        state = StatsServerState(conn, static_path)
        server = ThreadedStatsServer(("127.0.0.1", 0), make_handler(state))
        port = server.server_address[1]
        t = threading.Thread(target=server.serve_forever, daemon=True)
        t.start()
        try:
            def post(obj: object) -> int:
                req = urllib.request.Request(
                    f"http://127.0.0.1:{port}/api/stats",
                    data=json.dumps(obj).encode("utf-8"),
                    headers={"Content-Type": "application/json"},
                    method="POST",
                )
                try:
                    with urllib.request.urlopen(req, timeout=3) as r:
                        return r.status
                except urllib.error.HTTPError as e:
                    return e.code

            sid = "a1b2c3d4-e5f6-4789-9012-abcdef123456"
            assert post({"type": "session_start", "session_id": sid, "version": "v2.1.0", "device": "desktop", "active_sec": 0, "key_count": 0, "ui": {}}) == 204
            assert post({"type": "session_heartbeat", "session_id": sid, "version": "v2.1.0", "device": "desktop", "active_sec": 180, "key_count": 420, "ui": {"audio": True}}) == 204
            # Earlier heartbeat must not shrink active_sec (idempotent MAX)
            assert post({"type": "session_end", "session_id": sid, "version": "v2.1.0", "device": "desktop", "active_sec": 90, "key_count": 100, "ui": {"fullscreen": True}}) == 204

            # Duplicate run_finish must be deduplicated
            run_ev = {
                "type": "run_finish",
                "session_id": sid,
                "version": "v2.1.0",
                "race": parsed_hof[0]["race"],
                "class_id": parsed_hof[0]["class_id"],
                "level": parsed_hof[0]["level"],
                "max_dlvl": parsed_hof[0]["max_dlvl"],
                "score": parsed_hof[0]["score"],
                "winner": parsed_hof[0]["winner"],
                "entry_hash": parsed_hof[0]["entry_hash"],
            }
            assert post(run_ev) == 204
            assert post(run_ev) == 204

            # Normal save + wizard save (wizard must stay excluded from public summary)
            assert post({"type": "save_snapshot", "session_id": sid, "version": "v2.1.0", "slot": "THE.GAME", **parsed_sav, "digest": "deadbeef1234"}) == 204
            assert post({"type": "save_snapshot", "session_id": sid, "version": "v2.1.0", "slot": "THE.GAME2", **parsed_sav, "max_dlvl": 99, "wizard": True, "digest": "cafebabe5678"}) == 204

            # Invalid payloads rejected cleanly
            assert post({"type": "bogus", "session_id": sid}) == 400
            assert post({"type": "run_finish", "session_id": "bad!", "race": 99}) == 400

            state.export_static()
            assert static_path.is_file()
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/stats.json", timeout=3) as r:
                pub = json.loads(r.read().decode("utf-8"))

            raw_pub = json.dumps(pub)
            assert sid not in raw_pub
            assert "THORIN" not in raw_pub
            assert "private" not in pub
            assert pub["all_time"]["sessions"] == 1
            assert pub["all_time"]["completed_runs"] == 1
            assert pub["all_time"]["saves"] == 1
            assert pub["all_time"]["deepest_dlvl"] == 18  # wizard max_dlvl=99 excluded!
            assert pub["all_time"]["highest_score"] == 330
            assert len(pub["daily_30d"]) == 30

            rep = build_private_report(conn)
            assert rep["private"]["devices"]["desktop"] == 1
            assert rep["private"]["ui_features"]["audio"]["sessions"] == 1
            assert rep["private"]["ui_features"]["fullscreen"]["sessions"] == 1
            assert rep["private"]["wizard_saves"] == 1
            assert rep["private"]["rejected_events"] == 2
            text = format_private_report(rep)
            assert "wizard_saves=1" in text
            assert "rejected_events=2" in text
        finally:
            server.shutdown()
            conn.close()

    print("webplay_stats selftest passed.", flush=True)


def cmd_serve(args: argparse.Namespace) -> int:
    conn = open_db(args.db)
    state = StatsServerState(conn, args.static_out)
    state.export_static()

    stop_ev = threading.Event()

    def exporter_loop() -> None:
        while not stop_ev.wait(args.publish_interval):
            try:
                state.export_static()
            except Exception as exc:
                print(f"webplay_stats export error: {exc}", file=sys.stderr, flush=True)

    t = threading.Thread(target=exporter_loop, daemon=True)
    t.start()
    server = ThreadedStatsServer((args.host, args.port), make_handler(state))
    print(f"webplay_stats listening on http://{args.host}:{args.port} (db={args.db})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        stop_ev.set()
        server.shutdown()
        state.export_static()
        conn.close()
    return 0


def cmd_report(args: argparse.Namespace) -> int:
    if not args.db.is_file():
        print(f"Database not found: {args.db}", file=sys.stderr)
        return 1
    conn = open_db(args.db)
    try:
        rep = build_private_report(conn)
    finally:
        conn.close()
    if args.json:
        print(json.dumps(rep, indent=2))
    else:
        print(format_private_report(rep))
    return 0


def cmd_export(args: argparse.Namespace) -> int:
    conn = open_db(args.db)
    try:
        pub = build_public_summary(conn)
    finally:
        conn.close()
    write_json_atomic(args.out, pub)
    print(f"Exported public stats to {args.out}", flush=True)
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run self-contained tests")
    sub = parser.add_subparsers(dest="command")

    p_srv = sub.add_parser("serve", help="Run telemetry collector HTTP server")
    p_srv.add_argument("--host", default="127.0.0.1")
    p_srv.add_argument("--port", type=int, default=8788)
    p_srv.add_argument("--db", type=Path, default=DEFAULT_DB)
    p_srv.add_argument("--static-out", type=Path, default=None)
    p_srv.add_argument("--publish-interval", type=float, default=30.0)

    p_rep = sub.add_parser("report", help="Print private maintainer report from SQLite DB")
    p_rep.add_argument("--db", type=Path, default=DEFAULT_DB)
    p_rep.add_argument("--json", action="store_true")

    p_exp = sub.add_parser("export", help="Write public stats.json once from SQLite DB")
    p_exp.add_argument("--db", type=Path, default=DEFAULT_DB)
    p_exp.add_argument("--out", type=Path, required=True)

    args = parser.parse_args(argv)
    if args.selftest:
        run_selftest()
        return 0
    if args.command == "serve":
        return cmd_serve(args)
    if args.command == "report":
        return cmd_report(args)
    if args.command == "export":
        return cmd_export(args)

    parser.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
