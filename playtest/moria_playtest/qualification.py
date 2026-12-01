"""Separate historical Balrog achievements from qualification of an exact game/bot build."""

from __future__ import annotations

import argparse
import json
import sqlite3
from contextlib import closing
from pathlib import Path
from typing import Any, Iterator

from . import records
from .goals import CHARACTERS


def winning_records(home: Path) -> Iterator[dict[str, Any]]:
    db = records.open_ro(home)
    if db is not None:
        try:
            with closing(db):
                yield from records.records(db, 'goal = ? AND outcome = ?', ("balrog", "reached"))
            return
        except sqlite3.Error:
            pass
    source = home / "runs.jsonl"
    if source.exists():
        with source.open() as lines:
            for line in lines:
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                if isinstance(row, dict) and row.get("goal") == "balrog" and row.get("outcome") == "reached":
                    yield row


def current_builds(home: Path, platforms: list[str]) -> dict[str, str | None]:
    from .queue import newer_build
    return {platform: newer_build("", platform, home) for platform in platforms}


def report(home: Path, builds: dict[str, str | None]) -> dict[str, Any]:
    state = home / "state-balrog.json"
    items = json.loads(state.read_text()).get("items", {}) if state.exists() else {}
    rows = {f"{platform}/{character}": {
        "platform": platform, "character": character, "build": build,
        "enrolled": f"{platform}/{character}" in items,
        "historical": bool(items.get(f"{platform}/{character}", {}).get("won")),
        "current_runs": [], "fresh_current_runs": [],
    } for platform, build in builds.items() for character in CHARACTERS}
    for record in winning_records(home):
        row = rows.get(f"{record.get('platform')}/{record.get('character')}")
        if row is None or record.get("error"):
            continue
        row["historical"] = True
        if row["build"] and record.get("build") == row["build"]:
            row["current_runs"].append(record["id"])
            if not record.get("resumed_from") and not record.get("restarts"):
                row["fresh_current_runs"].append(record["id"])
    return {"legal": len(rows), "enrolled": sum(r["enrolled"] for r in rows.values()),
            "historical": sum(r["historical"] for r in rows.values()),
            "current": sum(bool(r["current_runs"]) for r in rows.values()),
            "fresh_current": sum(bool(r["fresh_current_runs"]) for r in rows.values()),
            "builds": builds, "combinations": rows,
            "policy": "Current means an exact game/bot build match. Fresh means no resumed start or emulator recovery."}


def main(argv: list[str] | None = None) -> int:
    from .queue import HOME, load_config
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platforms", help="comma-separated targets; defaults to the configured Balrog ports")
    parser.add_argument("--build", help="qualify this exact build instead of each target's newest build")
    args = parser.parse_args(argv)
    platforms = args.platforms.split(",") if args.platforms else load_config().get("balrog_platforms") or ["c64"]
    builds = {p: args.build for p in platforms} if args.build else current_builds(HOME, platforms)
    print(json.dumps(report(HOME, builds), indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
