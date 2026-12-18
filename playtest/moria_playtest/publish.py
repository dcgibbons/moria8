"""``make playtest-publish``: the dashboard, published as static files.

Every ``--every`` seconds, writes the dashboard page and a snapshot of its data
(the newest round's overview, the M5 milestone grid, M6's port coverage, the
continuous queue, and each live worker's focus view) under ``build/playtest/publish/``, then copies
it with ``rsync`` over SSH to ``PLAYTEST_PUBLISH_TARGET`` (for example
``deploy@host:/var/www/playtest/``), using ``PLAYTEST_PUBLISH_KEY`` if set.
Both come from the caller's environment only (AGENTS.md rule 9). The page
reads the static files when it carries the ``playtest-static`` meta tag.

Absolute host paths are stripped from everything published: the page is
public (maintainer, 2026-10-27).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

from . import dashboard
from .launch import PLAYTEST_OUT

OUT = PLAYTEST_OUT / "publish"
STATIC_META = '<meta name="playtest-static" content="1">'
HOST_PATH = re.compile(r"(?:/home|/Users|/tmp|/var|/backup|/root)/[^\s\"'|,;)]*")


def scrub(value: Any) -> Any:
    """``value`` with every absolute host path cut down to its last part."""
    if isinstance(value, str):
        return HOST_PATH.sub(lambda m: Path(m.group(0)).name, value)
    if isinstance(value, list):
        return [scrub(v) for v in value]
    if isinstance(value, dict):
        return {k: scrub(v) for k, v in value.items()}
    return value


def worker_file(session: str, worker: int) -> str:
    return f"{session}--w{worker}.json"


_COV_DIGESTS: dict[str, bytes] = {}
_PUBLISHED_REL_META: dict[str, tuple[Any, ...]] = {}
_ACTIVE_RELS: dict[str, set[str]] = {}


def write_json(path: Path, value: Any, *, if_changed: bool = False) -> None:
    encoded = json.dumps(scrub(value), default=str, separators=(",", ":")).encode()
    if if_changed:
        key = str(path)
        digest = hashlib.sha256(encoded).digest()
        prev = _COV_DIGESTS.get(key)
        if prev is None and path.is_file():
            prev = hashlib.sha256(path.read_bytes()).digest()
        if prev == digest and path.is_file():
            _COV_DIGESTS[key] = digest
            return
    tmp = path.with_suffix(".tmp")
    tmp.write_bytes(encoded)
    tmp.replace(path)
    if if_changed:
        _COV_DIGESTS[key] = digest


def snapshot(out: Path = OUT) -> dict[str, int]:
    """Write the page and its data under ``out``: what ``rsync`` sends."""
    data = out / "data"
    workers = data / "workers"
    workers.mkdir(parents=True, exist_ok=True)
    live: set[str] = set()
    overview = dashboard.overview(None)
    overview["rounds"] = [overview["round"]] if overview.get("round") else []
    write_json(data / "overview.json", overview)
    write_json(data / "milestone.json", dashboard.milestone())
    write_json(data / "ports.json", dashboard.ports())
    write_json(data / "disk.json", dashboard.disk())
    cov_dir = data / "coverage"
    cov_key = str(cov_dir)
    active_rels = _ACTIVE_RELS.get(cov_key, set())
    prefix = cov_key + os.sep
    clean_rels = {
        Path(k).stem for k in _PUBLISHED_REL_META
        if k.startswith(prefix) and (rel := Path(k).stem) not in active_rels and (cov_dir / f"{rel}.json").is_file()
    }
    with dashboard.coverage_session(skip_details_for=clean_rels):
        queue = dashboard.queue()
        write_json(data / "queue.json", queue)
        for name, payload in dashboard.split_queue(queue).items():
            write_json(data / f"{name}.json", payload)
        cov = queue.get("coverage") or {}
        releases = cov.get("releases") or []
        default_rel = cov.get("default_release") or ""
        if default_rel:
            _ACTIVE_RELS[cov_key] = {default_rel}
        rel_sigs = {
            rel: (r.get("runs"), r.get("scenarios"), r.get("spells_done"), r.get("items_done"),
                  r.get("monsters_done"), r.get("latest"), tuple(r.get("tags") or ()), r.get("subject"))
            for r in releases
            if (rel := r.get("release", "")) and "/" not in rel and "\\" not in rel and ".." not in rel
        }
        published_rels = {f"{rel}.json" for rel in rel_sigs}
        dirty_rels = {
            rel for rel, sig in rel_sigs.items()
            if _PUBLISHED_REL_META.get(str(cov_dir / f"{rel}.json")) != sig
            or not (cov_dir / f"{rel}.json").is_file()
        }
        if dirty_rels:
            from .queue import HOME as queue_home
            cov_dir.mkdir(parents=True, exist_ok=True)
            by_rel = dashboard.coverage_by_release(queue_home)
            missing = dirty_rels - by_rel.keys()
            if missing:
                with dashboard.coverage_session(skip_details_for=set(rel_sigs) - missing):
                    by_rel = {**by_rel, **dashboard.coverage_by_release(queue_home)}
            for rel in dirty_rels:
                payload = by_rel.get(rel)
                if payload is None:
                    continue
                target = cov_dir / f"{rel}.json"
                write_json(target, payload, if_changed=True)
                _PUBLISHED_REL_META[str(target)] = rel_sigs[rel]
        if cov_dir.exists():
            for stale in cov_dir.glob("*.json"):
                if stale.name not in published_rels:
                    stale.unlink()
                    _COV_DIGESTS.pop(str(stale), None)
                    _PUBLISHED_REL_META.pop(str(stale), None)
    for run in queue["live"]:
        if run.get("paused"):
            continue
        detail = dashboard.queue_run(run["id"])
        if detail:
            name = f"queue--{run['id']}.json"
            write_json(workers / name, detail)
            live.add(name)
    for suite in overview.get("suites", []):
        for status in suite.get("workers", []):
            if status.get("outcome"):
                continue
            name = worker_file(suite["session"], status["worker"])
            detail = dashboard.worker(suite["session"], status["worker"])
            if detail:
                write_json(workers / name, detail)
                live.add(name)
    for stale in workers.glob("*.json"):
        if stale.name not in live:
            stale.unlink()
    page = dashboard.INDEX.read_text().replace("<head>", "<head>\n" + STATIC_META, 1)
    (out / "index.html").write_text(page)
    return {"suites": len(overview.get("suites", [])), "workers": len(live)}


def push(out: Path, target: str, key: str | None) -> None:
    ssh = ["ssh", "-o", "BatchMode=yes"] + (["-i", key] if key else [])
    subprocess.run(["rsync", "-az", "--delete-after", "-e", " ".join(ssh), f"{out}/", target],
                   check=True, timeout=120)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="playtest-publish")
    parser.add_argument("--every", type=float, default=30.0, help="seconds between snapshots")
    parser.add_argument("--once", action="store_true", help="one snapshot and push, then stop")
    parser.add_argument("--no-push", action="store_true", help="write the snapshot only")
    args = parser.parse_args(argv)
    target = os.environ.get("PLAYTEST_PUBLISH_TARGET", "")
    key = os.environ.get("PLAYTEST_PUBLISH_KEY", "") or None
    if not args.no_push and not target:
        parser.error("PLAYTEST_PUBLISH_TARGET is not set (e.g. deploy@host:/var/www/playtest/)")
    if not args.no_push and not shutil.which("rsync"):
        parser.error("rsync is not installed")
    while True:
        started = time.monotonic()
        try:
            counts = snapshot()
            if not args.no_push:
                push(OUT, target, key)
            print(f"{time.strftime('%H:%M:%S')} published {counts['suites']} suites, "
                  f"{counts['workers']} live workers", flush=True)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"{time.strftime('%H:%M:%S')} publish failed: {error}", file=sys.stderr, flush=True)
        if args.once:
            return 0
        time.sleep(max(1.0, args.every - (time.monotonic() - started)))


if __name__ == "__main__":
    sys.exit(main())
