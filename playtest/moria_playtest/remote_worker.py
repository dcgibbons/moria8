"""Stateless pull-worker daemon for transient remote playtest nodes.

Claims jobs from a ``queue.Service`` HTTP lease API, caches packaged build
snapshots under ``<work-dir>/builds/``, runs each job locally with
``moria_playtest.queue run`` (via ``tools/isolated.sh``), ships live status and
new town checkpoints back mid-run, and uploads finished artifacts on exit.
"""

from __future__ import annotations

import argparse
import http.client
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from .ports import PORTS
from .worker_api import (
    DEFAULT_LEASE_S,
    FINISH_DIRS,
    FINISH_FILES,
    detect_capabilities,
    has_zstd,
    pack_dir_archive,
    pack_paths_archive,
    safe_extract_tar,
    validate_checkpoint_dir,
)

CHECKPOINTS = "checkpoints"
YIELD = "yield"
PAUSE = "pause"
MAX_CACHED_BUILDS = 4


def _read_json(path: Path) -> dict[str, Any] | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def _read_token(args: argparse.Namespace) -> str:
    if args.token:
        return args.token.strip()
    if args.token_file:
        return Path(args.token_file).read_text(encoding="utf-8").strip()
    env = os.environ.get("MORIA8_WORKER_TOKEN", "").strip()
    if env:
        return env
    raise SystemExit("error: provide --token-file, --token, or MORIA8_WORKER_TOKEN")


def _kill_group(proc: subprocess.Popen[bytes], grace: float = 5.0) -> None:
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except OSError:
        return
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        proc.poll()
        try:
            os.killpg(proc.pid, 0)
        except OSError:
            return
        time.sleep(0.2)
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        pass
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass


def _can_unshare_net() -> bool:
    if not shutil.which("unshare") or not shutil.which("ip"):
        return False
    try:
        res = subprocess.run(
            ["unshare", "--user", "--map-root-user", "--net", "true"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        return res.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _encounter_dirs(enc_root: Path, run_id: str) -> list[Path]:
    """Return encounter directories owned strictly by ``run_id`` (never prefix siblings)."""
    if not enc_root.is_dir():
        return []
    enc_re = re.compile(rf"^{re.escape(run_id)}-s[0-9]+$")
    return sorted(p for p in enc_root.iterdir() if p.is_dir() and enc_re.match(p.name))


class WorkerClient:
    """Tiny stdlib HTTP client for the controller lease API."""

    def __init__(self, controller: str, token: str) -> None:
        self.base = controller.rstrip("/")
        self.token = token

    def _headers(self, extra: dict[str, str] | None = None) -> dict[str, str]:
        headers = {"Authorization": f"Bearer {self.token}"}
        if extra:
            headers.update(extra)
        return headers

    def health(self, timeout: float = 15.0) -> dict[str, Any]:
        req = urllib.request.Request(f"{self.base}/worker/health", headers=self._headers())
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def claim(self, payload: dict[str, Any], timeout: float = 30.0) -> dict[str, Any] | None:
        body = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            f"{self.base}/worker/claim",
            data=body,
            method="POST",
            headers=self._headers({"Content-Type": "application/json"}),
        )
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if resp.status == 204:
                return None
            return json.loads(resp.read().decode("utf-8"))

    def release(self, run_id: str, lease_id: str, *, error: str = "", timeout: float = 15.0) -> None:
        payload: dict[str, Any] = {"lease_id": lease_id}
        if error:
            payload["error"] = error
        body = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            f"{self.base}/worker/release/{urllib.parse.quote(run_id)}",
            data=body,
            method="POST",
            headers=self._headers({"Content-Type": "application/json"}),
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout):
                return
        except (urllib.error.URLError, OSError):
            return

    def download(self, url_path: str, dest: Path, timeout: float = 300.0) -> None:
        req = urllib.request.Request(f"{self.base}{url_path}", headers=self._headers())
        with urllib.request.urlopen(req, timeout=timeout) as resp, dest.open("wb") as out:
            shutil.copyfileobj(resp, out, length=256 * 1024)

    def heartbeat(self, run_id: str, payload: dict[str, Any], timeout: float = 20.0) -> tuple[int, dict[str, Any]]:
        body = json.dumps(payload, default=str).encode("utf-8")
        req = urllib.request.Request(
            f"{self.base}/worker/heartbeat/{urllib.parse.quote(run_id)}",
            data=body,
            method="POST",
            headers=self._headers({"Content-Type": "application/json"}),
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            code = exc.code
            exc.close()
            return code, {}

    def upload_file(self, url_path: str, archive: Path, lease_id: str, timeout: float = 120.0) -> tuple[int, dict[str, Any]]:
        """Upload ``archive`` with HTTP/1.1 ``Expect: 100-continue`` so early 200/4xx replies avoid RST/BrokenPipe."""
        parsed = urllib.parse.urlparse(f"{self.base}{url_path}")
        size = archive.stat().st_size
        conn_cls = http.client.HTTPSConnection if parsed.scheme == "https" else http.client.HTTPConnection
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        target = parsed.path + (f"?{parsed.query}" if parsed.query else "")
        conn = conn_cls(parsed.hostname or "127.0.0.1", port, timeout=timeout)
        try:
            conn.putrequest("POST", target)
            for key, val in self._headers({
                "X-Lease-Id": lease_id,
                "Content-Type": "application/octet-stream",
                "Content-Length": str(size),
                "Expect": "100-continue",
                "Connection": "close",
            }).items():
                conn.putheader(key, val)
            conn.endheaders()
            # Read interim HTTP response line(s) before streaming the body.
            sock = conn.sock
            assert sock is not None
            rfile = sock.makefile("rb")
            try:
                status_line = rfile.readline(4096)
                parts = status_line.decode("latin-1").split(None, 2)
                try:
                    code = int(parts[1]) if len(parts) >= 2 else 0
                except ValueError:
                    return 0, {}
                headers: dict[str, str] = {}
                saw_end = False
                while True:
                    hline = rfile.readline(4096)
                    if hline in (b"\r\n", b"\n"):
                        saw_end = True
                        break
                    if not hline:
                        break
                    if b":" in hline:
                        k, v = hline.decode("latin-1").split(":", 1)
                        headers[k.strip().lower()] = v.strip()
                if not saw_end:
                    return 0, {}
                if code != 100:
                    try:
                        length = int(headers.get("content-length") or 0)
                    except ValueError:
                        length = 0
                    raw = rfile.read(length) if length > 0 else b""
                    try:
                        payload = json.loads(raw.decode("utf-8")) if raw else {}
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        payload = {}
                    return code, payload if isinstance(payload, dict) else {}
            finally:
                rfile.close()
            with archive.open("rb") as fh:
                while True:
                    chunk = fh.read(256 * 1024)
                    if not chunk:
                        break
                    conn.send(chunk)
            resp = conn.getresponse()
            raw = resp.read()
            try:
                payload = json.loads(raw.decode("utf-8")) if raw else {}
            except (UnicodeDecodeError, json.JSONDecodeError):
                payload = {}
            return resp.status, payload if isinstance(payload, dict) else {}
        finally:
            conn.close()


class RemoteWorker:
    """Runs ``workers`` concurrent local slots against a remote controller."""

    def __init__(
        self,
        controller: str,
        token: str,
        node: str,
        work_dir: Path,
        workers: int,
        *,
        ports: list[str] | None = None,
        heartbeat_s: float = 20.0,
        lease_s: int = DEFAULT_LEASE_S,
        shutdown_grace_s: float = 75.0,
        nice_level: int = 19,
    ) -> None:
        self.node = node
        self.work_dir = work_dir.resolve()
        self.builds_dir = self.work_dir / "builds"
        self.runs_dir = self.work_dir / "runs"
        self.tmp_dir = self.work_dir / "tmp"
        self.builds_dir.mkdir(parents=True, exist_ok=True)
        self.runs_dir.mkdir(parents=True, exist_ok=True)
        self.tmp_dir.mkdir(parents=True, exist_ok=True)
        self.workers = max(1, workers)
        self.heartbeat_s = max(2.0, heartbeat_s)
        self.lease_s = lease_s
        self.shutdown_grace_s = max(5.0, shutdown_grace_s)
        self.nice_level = max(0, min(19, nice_level))
        self.fmt = "zst" if has_zstd() else "gz"
        self.client = WorkerClient(controller, token)
        self.ports, self.fingerprints = detect_capabilities(only_ports=ports)
        self.stopping = threading.Event()
        self._build_locks: dict[str, threading.Lock] = {}
        self._build_locks_guard = threading.Lock()
        self._active_lock = threading.Lock()
        self._active: dict[str, tuple[Path, str, subprocess.Popen[bytes]]] = {}
        self._build_refs: dict[str, int] = {}
        self._has_netns = _can_unshare_net()
        self._grad_stagger_lock = threading.Lock()
        self._grad_last_start = 0.0

    def log(self, text: str) -> None:
        print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} [{self.node}] {text}", flush=True)

    def _build_lock(self, build_id: str) -> threading.Lock:
        with self._build_locks_guard:
            lock = self._build_locks.get(build_id)
            if lock is None:
                lock = threading.Lock()
                self._build_locks[build_id] = lock
            return lock

    def _release_build_ref(self, build_id: str) -> None:
        with self._active_lock:
            count = self._build_refs.get(build_id, 0) - 1
            if count <= 0:
                self._build_refs.pop(build_id, None)
            else:
                self._build_refs[build_id] = count

    def _prune_old_builds(self) -> None:
        cached = []
        for entry in self.builds_dir.iterdir():
            if not entry.is_dir() or entry.name.startswith(".") or ".partial" in entry.name:
                continue
            marker = entry / ".ready"
            try:
                mtime = marker.stat().st_mtime
            except OSError:
                continue
            cached.append((mtime, entry))
        cached.sort(reverse=True)
        for _, entry in cached[MAX_CACHED_BUILDS:]:
            lock = self._build_lock(entry.name)
            if not lock.acquire(blocking=False):
                continue
            try:
                with self._active_lock:
                    in_use = (
                        self._build_refs.get(entry.name, 0) > 0
                        or any(bid == entry.name for _, bid, _ in self._active.values())
                    )
                if in_use:
                    continue
                shutil.rmtree(entry, ignore_errors=True)
                self.log(f"pruned old cached build {entry.name}")
            finally:
                lock.release()

    def _ensure_build(self, build_id: str, build_mtime: float = 0.0) -> Path:
        dest = self.builds_dir / build_id
        marker = dest / ".ready"
        stamp_str = f"{build_mtime:.3f}" if build_mtime > 0 else ""
        with self._build_lock(build_id):
            if marker.is_file():
                try:
                    cached_stamp = marker.read_text(encoding="utf-8").strip()
                except OSError:
                    cached_stamp = ""
                with self._active_lock:
                    in_use = (
                        self._build_refs.get(build_id, 0) > 0
                        or any(bid == build_id for _, bid, _ in self._active.values())
                    )
                if not stamp_str or cached_stamp == stamp_str or in_use:
                    marker.touch()
                    with self._active_lock:
                        self._build_refs[build_id] = self._build_refs.get(build_id, 0) + 1
                    return dest
            tmp = self.builds_dir / f".{build_id}.{os.getpid()}.{threading.get_ident()}.partial"
            if tmp.exists():
                shutil.rmtree(tmp, ignore_errors=True)
            tmp.mkdir(parents=True, exist_ok=True)
            fmt = self.fmt
            try:
                with tempfile.NamedTemporaryFile(dir=self.tmp_dir, suffix=f".tar.{fmt}", delete=False) as tf:
                    arc = Path(tf.name)
                try:
                    self.log(f"downloading build {build_id}.tar.{fmt}")
                    try:
                        self.client.download(f"/worker/build/{urllib.parse.quote(build_id)}.tar.{fmt}", arc)
                    except urllib.error.HTTPError as exc:
                        code = exc.code
                        exc.close()
                        if code == 501 and fmt == "zst":
                            fmt = "gz"
                            self.fmt = "gz"
                            self.client.download(f"/worker/build/{urllib.parse.quote(build_id)}.tar.gz", arc)
                        else:
                            raise
                    safe_extract_tar(arc, tmp, fmt=fmt, max_bytes=1024 * 1024 * 1024)
                finally:
                    arc.unlink(missing_ok=True)
                iso = tmp / "tools" / "isolated.sh"
                if iso.is_file():
                    iso.chmod(iso.stat().st_mode | 0o111)
                (tmp / ".ready").write_text(f"{stamp_str or time.time()}\n", encoding="utf-8")
                if dest.exists():
                    shutil.rmtree(dest, ignore_errors=True)
                os.replace(tmp, dest)
                self.log(f"cached build {build_id}")
                with self._active_lock:
                    self._build_refs[build_id] = self._build_refs.get(build_id, 0) + 1
            except Exception:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
        self._prune_old_builds()
        return dest

    def _fetch_checkpoint(self, ckpt_id: str, dest: Path) -> Path:
        with tempfile.NamedTemporaryFile(dir=self.tmp_dir, suffix=f".tar.{self.fmt}", delete=False) as tf:
            arc = Path(tf.name)
        try:
            self.client.download(f"/worker/checkpoint/{urllib.parse.quote(ckpt_id)}.tar.{self.fmt}", arc)
            safe_extract_tar(arc, dest, fmt=self.fmt, max_bytes=64 * 1024 * 1024)
        finally:
            arc.unlink(missing_ok=True)
        return dest

    def _upload_new_checkpoints(self, run_id: str, lease_id: str, run_dir: Path, uploaded: set[str]) -> bool:
        """Upload completed town checkpoints; returns False if lease was revoked (409)."""
        ckpt_root = run_dir / CHECKPOINTS
        if not ckpt_root.is_dir():
            return True
        for ckpt in sorted(ckpt_root.glob("clvl*")):
            if not ckpt.is_dir() or ckpt.name in uploaded:
                continue
            if not validate_checkpoint_dir(ckpt):
                continue
            with tempfile.NamedTemporaryFile(dir=self.tmp_dir, suffix=f".tar.{self.fmt}", delete=False) as tf:
                arc = Path(tf.name)
            try:
                pack_dir_archive(ckpt, arc, fmt=self.fmt)
                url = f"/worker/checkpoint/{urllib.parse.quote(run_id)}?name={urllib.parse.quote(ckpt.name)}&fmt={self.fmt}"
                timeout = 15.0 if self.stopping.is_set() else 120.0
                code, _ = self.client.upload_file(url, arc, lease_id, timeout=timeout)
                if code == 409:
                    return False
                if 200 <= code < 300:
                    uploaded.add(ckpt.name)
                    self.log(f"uploaded checkpoint {run_id}/{ckpt.name}")
                elif code in (400, 413):
                    uploaded.add(ckpt.name)
                    self.log(f"checkpoint {run_id}/{ckpt.name} permanently rejected (HTTP {code})")
                else:
                    self.log(f"checkpoint upload HTTP {code} for {run_id}/{ckpt.name}")
            except Exception as exc:  # noqa: BLE001
                self.log(f"checkpoint upload failed for {run_id}/{ckpt.name}: {exc}")
            finally:
                arc.unlink(missing_ok=True)
        return True

    def _pack_and_finish(self, run_id: str, lease_id: str, run_dir: Path, uploaded_ckpts: set[str]) -> bool:
        items: list[tuple[Path, str]] = []
        for fname in FINISH_FILES:
            p = run_dir / fname
            if p.is_file():
                items.append((p, fname))
        for dname in FINISH_DIRS:
            p = run_dir / dname
            if not p.is_dir():
                continue
            if dname == CHECKPOINTS:
                for ckpt in sorted(p.glob("clvl*")):
                    if ckpt.is_dir() and ckpt.name not in uploaded_ckpts:
                        items.append((ckpt, f"{CHECKPOINTS}/{ckpt.name}"))
            else:
                items.append((p, dname))
        for wdir in sorted(run_dir.glob("w*")):
            if not wdir.is_dir():
                continue
            for sub in ("victory", "balrog_fight", "snapshots"):
                sp = wdir / sub
                if sp.is_dir():
                    items.append((sp, f"{wdir.name}/{sub}"))
        enc_root = self.work_dir / "encounters"
        for enc in _encounter_dirs(enc_root, run_id):
            items.append((enc, f"encounters/{enc.name}"))
        if not items:
            self.client.release(run_id, lease_id)
            return True
        arc: Path | None = None
        try:
            with tempfile.NamedTemporaryFile(dir=self.tmp_dir, suffix=f".tar.{self.fmt}", delete=False) as tf:
                arc = Path(tf.name)
            pack_paths_archive(items, arc, fmt=self.fmt)
        except Exception as exc:  # noqa: BLE001
            self.log(f"finish pack failed for {run_id}: {exc}; releasing lease")
            if arc is not None:
                arc.unlink(missing_ok=True)
            self.client.release(run_id, lease_id)
            return False
        try:
            url = f"/worker/finish/{urllib.parse.quote(run_id)}?fmt={self.fmt}"
            attempts = 1 if self.stopping.is_set() else 5
            timeout = 30.0 if self.stopping.is_set() else 180.0
            for attempt in range(attempts):
                try:
                    code, resp = self.client.upload_file(url, arc, lease_id, timeout=timeout)
                    if 200 <= code < 300:
                        tag = " (late)" if resp.get("late") else ""
                        self.log(f"finished {run_id}{tag}")
                        return True
                    if code == 409:
                        self.log(f"finish rejected (409) for {run_id}")
                        return True
                    if code in (400, 413):
                        self.log(f"finish permanently rejected (HTTP {code}) for {run_id}; recording error")
                        self.client.release(run_id, lease_id, error=f"remote finish rejected (HTTP {code})")
                        return False
                    self.log(f"finish HTTP {code} for {run_id}, attempt {attempt + 1}/{attempts}")
                except Exception as exc:  # noqa: BLE001
                    self.log(f"finish error for {run_id} (attempt {attempt + 1}/{attempts}): {exc}")
                if attempt + 1 < attempts:
                    if self.stopping.wait(min(30.0, 3.0 * (attempt + 1))):
                        break
            self.log(f"finish exhausted retries for {run_id}; releasing lease")
            self.client.release(run_id, lease_id)
            return False
        finally:
            arc.unlink(missing_ok=True)

    def _spawn_run(self, build_dir: Path, run_dir: Path, port_name: str) -> subprocess.Popen[bytes]:
        port = PORTS.get(port_name)
        if not self._has_netns and port is not None and port.graduate_save and port.backend in ("vice", "vic20_p3"):
            # Stagger TextMonitor boots only when running without netns isolation.
            with self._grad_stagger_lock:
                wait = 2.0 - (time.monotonic() - self._grad_last_start)
                if wait > 0:
                    time.sleep(wait)
                self._grad_last_start = time.monotonic()
        env = dict(os.environ, PYTHONPATH=str(build_dir / "playtest"), PYTHONDONTWRITEBYTECODE="1")
        env.pop("MORIA8_ISOLATED", None)
        cmd = [str(build_dir / "tools" / "isolated.sh"), sys.executable, "-m", "moria_playtest.queue",
               "run", str(run_dir)]
        if self.nice_level > 0 and shutil.which("nice"):
            cmd = ["nice", "-n", str(self.nice_level), *cmd]
        log = (run_dir / "run.log").open("ab")
        try:
            return subprocess.Popen(
                cmd,
                cwd=build_dir,
                env=env,
                stdout=log,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
        finally:
            log.close()

    def _execute_lease(self, slot: int, lease: dict[str, Any]) -> bool:
        """Execute one leased job; returns False if setup/finish failed (apply backoff)."""
        run_id = str(lease.get("run_id") or "")
        lease_id = str(lease.get("lease_id") or "")
        build_id = str(lease.get("build_id") or "")
        build_mtime = float(lease.get("build_mtime") or 0.0)
        run_dir = self.runs_dir / run_id
        uploaded_ckpts: set[str] = set()
        proc: subprocess.Popen[bytes] | None = None
        build_pinned = False
        revoked = False
        worker_stopped = False
        try:
            job = dict(lease["job"])
            job["slot"] = slot
            if self.stopping.is_set():
                self.client.release(run_id, lease_id)
                return True
            if run_dir.exists():
                shutil.rmtree(run_dir, ignore_errors=True)
            run_dir.mkdir(parents=True, exist_ok=True)
            self._ensure_build(build_id, build_mtime)
            build_pinned = True
            build_dir = self.builds_dir / build_id
            ckpt_id = lease.get("checkpoint_id")
            if ckpt_id:
                ckpt_dir = self._fetch_checkpoint(str(ckpt_id), run_dir / "remote_ckpt")
                resume = dict(job.get("resume") or {})
                snap_name = lease.get("checkpoint_snapshot")
                if snap_name:
                    resume["snapshot"] = str(ckpt_dir / str(snap_name))
                else:
                    resume["save"] = str(ckpt_dir)
                job["resume"] = resume
            if self.stopping.is_set():
                self.client.release(run_id, lease_id)
                return True
            (run_dir / "job.json").write_text(json.dumps(job, indent=1) + "\n", encoding="utf-8")
            self.log(f"slot {slot}: start {run_id} ({job['queue']} {job['platform']} {job['character']})")
            proc = self._spawn_run(build_dir, run_dir, job["platform"])
            with self._active_lock:
                self._active[run_id] = (run_dir, build_id, proc)
            port = PORTS.get(job["platform"])
            can_yield = job.get("queue") == "balrog" and bool(port and (port.snapshots or port.graduate_save))
            shutdown_deadline: float | None = None
            while proc.poll() is None:
                if self.stopping.is_set() and shutdown_deadline is None:
                    if can_yield:
                        try:
                            (run_dir / YIELD).touch()
                        except OSError:
                            pass
                        shutdown_deadline = time.monotonic() + self.shutdown_grace_s
                    else:
                        # Non-checkpointable runs cannot yield cleanly in town; stop promptly.
                        worker_stopped = True
                        _kill_group(proc)
                        break
                if shutdown_deadline is not None and time.monotonic() >= shutdown_deadline:
                    self.log(f"slot {slot}: shutdown grace exceeded for {run_id}, stopping")
                    worker_stopped = True
                    _kill_group(proc)
                    break
                status = next((_read_json(p) for p in sorted(run_dir.glob("status-w*.json"))), None)
                progress = _read_json(run_dir / "progress.json")
                try:
                    code, reply = self.client.heartbeat(run_id, {
                        "lease_id": lease_id,
                        "node": self.node,
                        "status": status,
                        "progress": progress,
                    })
                    if code == 409:
                        self.log(f"slot {slot}: lease revoked for {run_id}, terminating")
                        revoked = True
                        _kill_group(proc)
                        return True
                    if 200 <= code < 300:
                        if reply.get("cancel"):
                            self.log(f"slot {slot}: cancelled {run_id}")
                            _kill_group(proc)
                            break
                        try:
                            if reply.get("pause"):
                                (run_dir / PAUSE).touch()
                            else:
                                (run_dir / PAUSE).unlink(missing_ok=True)
                            if reply.get("yield"):
                                (run_dir / YIELD).touch()
                            elif not self.stopping.is_set():
                                (run_dir / YIELD).unlink(missing_ok=True)
                        except OSError:
                            pass
                except Exception as exc:  # noqa: BLE001
                    self.log(f"slot {slot}: heartbeat failed for {run_id}: {exc}")
                if not self._upload_new_checkpoints(run_id, lease_id, run_dir, uploaded_ckpts):
                    self.log(f"slot {slot}: lease lost during checkpoint upload for {run_id}")
                    revoked = True
                    _kill_group(proc)
                    return True
                if shutdown_deadline is not None:
                    rem = max(0.0, shutdown_deadline - time.monotonic())
                    time.sleep(min(2.0, rem))
                elif self.stopping.is_set():
                    time.sleep(min(2.0, self.heartbeat_s))
                else:
                    self.stopping.wait(self.heartbeat_s)
            if proc.poll() is None:
                _kill_group(proc)
            if not revoked:
                if not self._upload_new_checkpoints(run_id, lease_id, run_dir, uploaded_ckpts):
                    revoked = True
            if not revoked:
                if worker_stopped and not (run_dir / "result.json").is_file():
                    self.log(f"slot {slot}: releasing {run_id} (stopped on shutdown without result)")
                    self.client.release(run_id, lease_id)
                else:
                    return self._pack_and_finish(run_id, lease_id, run_dir, uploaded_ckpts)
            return True
        except Exception as exc:  # noqa: BLE001
            self.log(f"slot {slot}: run {run_id} failed: {exc}")
            if run_id and lease_id:
                self.client.release(run_id, lease_id)
            return False
        finally:
            if proc is not None:
                if proc.poll() is None:
                    _kill_group(proc)
                with self._active_lock:
                    self._active.pop(run_id, None)
            if build_pinned:
                self._release_build_ref(build_id)
            for enc in _encounter_dirs(self.work_dir / "encounters", run_id):
                shutil.rmtree(enc, ignore_errors=True)
            shutil.rmtree(run_dir, ignore_errors=True)

    def _slot_loop(self, slot: int) -> None:
        backoff = 3.0
        while not self.stopping.is_set():
            try:
                lease = self.client.claim({
                    "node": self.node,
                    "slot": slot,
                    "ports": self.ports,
                    "fingerprints": self.fingerprints,
                    "lease_s": self.lease_s,
                })
            except Exception as exc:  # noqa: BLE001
                self.log(f"slot {slot}: claim failed: {exc}")
                self.stopping.wait(backoff)
                backoff = min(30.0, backoff * 1.5)
                continue
            if lease is None:
                self.stopping.wait(backoff)
                backoff = min(15.0, backoff * 1.25)
                continue
            try:
                ok = self._execute_lease(slot, lease)
            except Exception as exc:  # noqa: BLE001
                self.log(f"slot {slot}: unexpected lease error: {exc}")
                ok = False
            if ok:
                backoff = 3.0
            else:
                self.stopping.wait(backoff)
                backoff = min(30.0, backoff * 1.5)

    def request_stop(self) -> None:
        """Signal-safe: only set ``stopping``; the main loop logs and touches ``yield``."""
        self.stopping.set()

    def _notify_active_stop(self) -> None:
        self.log("shutdown requested: yielding active runs")
        with self._active_lock:
            for run_dir, _, _ in self._active.values():
                try:
                    (run_dir / YIELD).touch()
                except OSError:
                    pass

    def _clean_stale_scratch(self) -> None:
        for d in (self.tmp_dir, self.runs_dir, self.work_dir / "encounters"):
            if d.is_dir():
                for child in d.iterdir():
                    if child.is_dir():
                        shutil.rmtree(child, ignore_errors=True)
                    else:
                        child.unlink(missing_ok=True)
        for partial in self.builds_dir.glob("*.partial"):
            shutil.rmtree(partial, ignore_errors=True)

    def run(self) -> int:
        if not self.ports:
            self.log("error: no supported ports detected")
            return 1
        self._clean_stale_scratch()
        if self.workers > 20 and not self._has_netns:
            self.log("warning: unshare --net unavailable; >20 concurrent graduate_save slots may collide on ports")
        signal.signal(signal.SIGTERM, lambda *_: self.request_stop())
        signal.signal(signal.SIGINT, lambda *_: self.request_stop())
        self.log(f"starting {self.workers} slots; ports={','.join(self.ports)}; fp={json.dumps(self.fingerprints)}")
        try:
            health = self.client.health()
            if not (health.get("zstd") and self.fmt == "zst"):
                self.fmt = "gz"
            self.log(f"controller reachable: build={health.get('build')} fmt={self.fmt} fp={json.dumps(health.get('fingerprints'))}")
            # Pre-warm active builds before claiming so 30 cold slots do not hit lease expiry during pack/download.
            build_mtimes = health.get("build_mtimes") or {}
            for bid in dict.fromkeys(b for b in (health.get("ci_build"), health.get("build")) if b):
                try:
                    self._ensure_build(str(bid), float(build_mtimes.get(str(bid)) or 0.0))
                    self._release_build_ref(str(bid))
                except Exception as exc:  # noqa: BLE001
                    self.log(f"warning: build pre-warm failed for {bid}: {exc}")
        except Exception as exc:  # noqa: BLE001
            self.log(f"warning: initial controller health check failed: {exc}")
        threads = [
            threading.Thread(target=self._slot_loop, args=(slot,), name=f"worker-slot-{slot}", daemon=True)
            for slot in range(self.workers)
        ]
        for t in threads:
            t.start()
        stop_notified = False
        stop_deadline: float | None = None
        try:
            while any(t.is_alive() for t in threads):
                if self.stopping.is_set() and not stop_notified:
                    stop_notified = True
                    stop_deadline = time.monotonic() + self.shutdown_grace_s + 55
                    self._notify_active_stop()
                if stop_deadline is not None and time.monotonic() >= stop_deadline:
                    self.log("shutdown deadline reached; terminating surviving emulator groups")
                    break
                time.sleep(0.5)
        except KeyboardInterrupt:
            self.request_stop()
            if not stop_notified:
                self._notify_active_stop()
            deadline = stop_deadline if stop_deadline is not None else time.monotonic() + self.shutdown_grace_s + 55
            for t in threads:
                remaining = max(0.0, deadline - time.monotonic())
                t.join(timeout=remaining)
        with self._active_lock:
            survivors = [proc for _, _, proc in self._active.values()]
        for proc in survivors:
            _kill_group(proc, grace=2.0)
        self.log("worker stopped cleanly")
        return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Stateless pull-worker for moria8 playtest queues.")
    parser.add_argument("--controller", required=True, help="Controller base URL, e.g. http://host:8787")
    parser.add_argument("--token-file", default="", help="Path to bearer token file")
    parser.add_argument("--token", default="", help="Bearer token string (prefer --token-file)")
    parser.add_argument("--node", default=os.uname().nodename, help="Node name shown on controller")
    parser.add_argument("--workers", type=int, default=30, help="Concurrent worker slots")
    parser.add_argument("--work-dir", default="work", help="Local scratch/cache directory")
    parser.add_argument("--ports", default="", help="Optional comma-separated port allowlist")
    parser.add_argument("--heartbeat-s", type=float, default=20.0, help="Heartbeat interval in seconds")
    parser.add_argument("--lease-s", type=int, default=DEFAULT_LEASE_S, help="Lease TTL requested in seconds")
    parser.add_argument("--shutdown-grace-s", type=float, default=75.0, help="Seconds to wait for town yield on SIGTERM")
    parser.add_argument("--nice", type=int, default=19, help="Nice level for child emulator processes (0-19)")
    args = parser.parse_args(argv)
    token = _read_token(args)
    only_ports = [p.strip() for p in args.ports.split(",") if p.strip()] or None
    worker = RemoteWorker(
        args.controller,
        token,
        args.node,
        Path(args.work_dir),
        args.workers,
        ports=only_ports,
        heartbeat_s=args.heartbeat_s,
        lease_s=args.lease_s,
        shutdown_grace_s=args.shutdown_grace_s,
        nice_level=args.nice,
    )
    return worker.run()


if __name__ == "__main__":
    raise SystemExit(main())
