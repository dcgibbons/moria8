"""HTTP lease API for transient remote playtest workers.

Keeps ``var/moria8/`` on the primary controller host while allowing stateless
worker nodes (LAN workstations, containers, or ephemeral cloud VMs) to claim
jobs, cache packaged build snapshots, stream live telemetry/checkpoints back,
and upload finished run artifacts.
"""

from __future__ import annotations

import errno
import hmac
import json
import os
import re
import secrets
import selectors
import shutil
import subprocess
import tarfile
import tempfile
import threading
import time
from collections.abc import Callable, Collection
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

from .launch import emulator_executable, missing_prereqs
from .ports import PORTS

TOKEN_FILE = "worker.token"
SAFE_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,190}$")
DEFAULT_LEASE_S = 180
MIN_LEASE_S = 60
MAX_LEASE_S = 600
MAX_CHECKPOINT_BYTES = 32 * 1024 * 1024
MAX_FINISH_BYTES = 128 * 1024 * 1024
MAX_TAR_MEMBERS = 5000
MAX_JSON_BODY = 4 * 1024 * 1024
STREAM_CHUNK = 256 * 1024
HTTP_SOCKET_TIMEOUT_S = 30.0

# Exclude whole tools/ (~69 MB of build/wasm toolchains); only tools/isolated.sh is needed.
BUILD_ENTRIES = ("build", "playtest", "tools/isolated.sh", "core", "platforms", "data", "build.json", "version.json")
SKIP_DIR_NAMES = frozenset({"__pycache__", ".git", "var", "docs", "artwork", "tests", "webplay"})
SKIP_SUFFIXES = (".pyc", ".pyo")

# Files copied into a remote worker's finish archive (relative to run_dir).
FINISH_FILES = ("result.json", "events.jsonl", "item-coverage.json", "progress.json", "run.log")
FINISH_DIRS = ("checkpoints", "findings", "graduate")


def ensure_token(home: Path) -> str:
    """Load the controller bearer token from ``home/worker.token``, creating it if absent."""
    env_token = os.environ.get("PLAYTEST_WORKER_TOKEN", "").strip()
    if env_token:
        return env_token
    path = home / TOKEN_FILE
    if path.is_file():
        token = path.read_text(encoding="utf-8").strip()
        if token:
            return token
    home.mkdir(parents=True, exist_ok=True)
    token = secrets.token_hex(32)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, (token + "\n").encode("utf-8"))
    finally:
        os.close(fd)
    return token


def valid_name(value: str) -> bool:
    return bool(value and SAFE_NAME_RE.match(value) and ".." not in value)


def _run_version(cmd: list[str], *, use_temp_home: bool = False, timeout: float = 10.0) -> str:
    with tempfile.TemporaryDirectory() as td:
        env = dict(os.environ)
        if use_temp_home:
            env.update(HOME=td, XDG_CONFIG_HOME=td, XDG_STATE_HOME=td, XDG_CACHE_HOME=td, XDG_DATA_HOME=td)
        try:
            res = subprocess.run(
                cmd,
                env=env,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                timeout=timeout,
            )
        except (OSError, subprocess.SubprocessError):
            return ""
        return ((res.stdout or "") + "\n" + (res.stderr or "")).strip()


def emu_fingerprints(env: dict[str, str] | None = None) -> dict[str, Any]:
    """Summarize installed emulator versions and ROM-mode flags for snapshot matching."""
    env = os.environ if env is None else env
    plus4_kernal = env.get("PLAYTEST_PLUS4_KERNAL", "").strip()
    fp: dict[str, Any] = {
        "vice": "",
        "mame": "",
        "vic20-p3": False,
        "x16emu": "",
        "x16_block": env.get("PLAYTEST_X16_BLOCK") == "1",
        "jiffydos_plus4": bool(plus4_kernal and Path(plus4_kernal).is_file()),
    }
    for exe in ("x64sc", "xplus4", "x128", "xvic"):
        resolved = shutil.which(exe, path=env.get("PATH"))
        if resolved:
            out = _run_version([resolved, "--version"])
            m = re.search(r"VICE\s+(\d+\.\d+(?:\.\d+)?)", out)
            if m:
                fp["vice"] = m.group(1)
                break
    mame_exe = shutil.which("mame", path=env.get("PATH"))
    if mame_exe:
        out = _run_version([mame_exe, "-version"], use_temp_home=True)
        m = re.search(r"\b(0\.\d{3,})\b", out)
        if m:
            fp["mame"] = m.group(1)
    p3_exe = env.get("VICEVIC20_P3", "").strip()
    if p3_exe and shutil.which(p3_exe, path=env.get("PATH")):
        fp["vic20-p3"] = True
    x16_exe = env.get("X16EMU", "").strip() or "x16emu"
    if shutil.which(x16_exe, path=env.get("PATH")):
        out = _run_version([x16_exe, "-version"])
        m = re.search(r"r\d+", out, re.IGNORECASE)
        fp["x16emu"] = m.group(0).lower() if m else "present"
    return fp


def _required_roms_present(port_name: str, env: dict[str, str]) -> bool:
    port = PORTS[port_name]
    for var in port.required_roms:
        val = env.get(var, "").strip()
        if not val or not Path(val).exists():
            return False
    paired = set(port.paired_roms)
    if paired:
        present = [bool(env.get(var, "").strip()) for var in port.paired_roms]
        if any(present) and not all(present):
            return False
    for var, _ in port.rom_env:
        val = env.get(var, "").strip()
        if val and not Path(val).exists():
            return False
    return True


def detect_capabilities(
    env: dict[str, str] | None = None,
    only_ports: Collection[str] | None = None,
) -> tuple[list[str], dict[str, Any]]:
    """Return ``(supported_ports, fingerprints)`` for this host or container."""
    env = os.environ if env is None else env
    fp = emu_fingerprints(env)
    allowed = set(only_ports) if only_ports is not None else None
    supported: list[str] = []
    for name, port in PORTS.items():
        if allowed is not None and name not in allowed:
            continue
        if missing_prereqs(port, env):
            continue
        if not _required_roms_present(name, env):
            continue
        if port.backend == "cpm":
            supported.append(name)
            continue
        if port.backend == "x16":
            exe = env.get("X16EMU", "").strip() or port.emulator
            if shutil.which(exe, path=env.get("PATH")):
                supported.append(name)
            continue
        exe = emulator_executable(port, env)
        if shutil.which(exe, path=env.get("PATH")):
            supported.append(name)
    return supported, fp


def checkpoint_compatible(
    port_name: str,
    controller_fp: dict[str, Any] | None,
    worker_fp: dict[str, Any] | None,
) -> bool:
    """True if a checkpoint made on ``controller_fp`` can safely resume on ``worker_fp``."""
    port = PORTS.get(port_name)
    if port is None:
        return False
    if port.graduate_save or port.backend == "cpm":
        return True
    if not controller_fp or not worker_fp:
        return False
    if port_name in ("plus4", "plus4-cart"):
        return bool(
            worker_fp.get("vice")
            and worker_fp.get("vice") == controller_fp.get("vice")
            and bool(worker_fp.get("jiffydos_plus4")) == bool(controller_fp.get("jiffydos_plus4"))
        )
    if port_name == "vic20":
        return bool(worker_fp.get("vice") and worker_fp.get("vice") == controller_fp.get("vice"))
    if port_name == "vic20-p3":
        return bool(
            worker_fp.get("vice")
            and worker_fp.get("vice") == controller_fp.get("vice")
            and bool(worker_fp.get("vic20-p3"))
        )
    if port.backend == "cpm_c128":
        return bool(worker_fp.get("vice") and worker_fp.get("vice") == controller_fp.get("vice"))
    if port.backend == "mame":
        return bool(worker_fp.get("mame") and worker_fp.get("mame") == controller_fp.get("mame"))
    if port.backend == "x16":
        return bool(
            worker_fp.get("x16emu")
            and worker_fp.get("x16emu") != "present"
            and worker_fp.get("x16emu") == controller_fp.get("x16emu")
            and bool(worker_fp.get("x16_block")) == bool(controller_fp.get("x16_block"))
        )
    return False


def has_zstd() -> bool:
    return shutil.which("zstd") is not None


def _open_tar_writer(dest: Path, fmt: str) -> tuple[tarfile.TarFile, subprocess.Popen[bytes] | None, Any]:
    if fmt == "zst":
        zstd = shutil.which("zstd")
        if not zstd:
            raise RuntimeError("zstd executable not available")
        out_fh = dest.open("wb")
        try:
            proc = subprocess.Popen(
                [zstd, "-q", "-3", "-T1", "-c"],
                stdin=subprocess.PIPE,
                stdout=out_fh,
                stderr=subprocess.PIPE,
            )
        except Exception:
            out_fh.close()
            raise
        assert proc.stdin is not None
        tf = tarfile.open(fileobj=proc.stdin, mode="w|")
        return tf, proc, out_fh
    if fmt == "gz":
        tf = tarfile.open(dest, mode="w:gz", compresslevel=3)
        return tf, None, None
    raise ValueError(f"unsupported archive format: {fmt}")


def _close_pipes(proc: subprocess.Popen[bytes]) -> None:
    for pipe in (proc.stdin, proc.stdout, proc.stderr):
        if pipe is not None:
            try:
                pipe.close()
            except OSError:
                pass


def _close_tar_writer(tf: tarfile.TarFile, proc: subprocess.Popen[bytes] | None, out_fh: Any) -> None:
    try:
        tf.close()
    finally:
        if proc is not None:
            if proc.stdin is not None:
                try:
                    proc.stdin.close()
                except OSError:
                    pass
            stderr = proc.stderr.read() if proc.stderr is not None else b""
            rc = proc.wait()
            _close_pipes(proc)
            if out_fh is not None:
                out_fh.close()
            if rc != 0:
                raise RuntimeError(f"zstd failed ({rc}): {stderr.decode('utf-8', 'replace').strip()}")


def _add_filtered(tf: tarfile.TarFile, path: Path, arcname: str, visited: set[tuple[int, int]] | None = None) -> None:
    if not path.exists():
        return
    if visited is None:
        visited = set()
    if path.is_symlink():
        try:
            target = path.resolve()
        except OSError:
            return
        if not target.exists():
            return
        path = target
    if path.is_file():
        if path.name.endswith(SKIP_SUFFIXES):
            return
        tf.add(path, arcname=arcname, recursive=False)
        return
    if not path.is_dir():
        return
    for root, dirs, files in os.walk(path, followlinks=True):
        root_p = Path(root)
        try:
            st = root_p.stat()
        except OSError:
            dirs[:] = []
            continue
        key = (st.st_dev, st.st_ino)
        if key in visited:
            dirs[:] = []
            continue
        visited.add(key)
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIR_NAMES)
        rel_root = root_p.relative_to(path)
        for fname in sorted(files):
            if fname.endswith(SKIP_SUFFIXES):
                continue
            fpath = root_p / fname
            if not fpath.exists():
                continue
            try:
                target = fpath.resolve() if fpath.is_symlink() else fpath
            except OSError:
                continue
            if not target.is_file():
                continue
            sub_arc = f"{arcname}/{rel_root / fname}" if str(rel_root) != "." else f"{arcname}/{fname}"
            tf.add(target, arcname=sub_arc, recursive=False)


def _write_tar_archive(dest: Path, fmt: str, populate: Callable[[tarfile.TarFile], None]) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.parent / f".{dest.name}.{os.getpid()}.{threading.get_ident()}.tmp"
    tf, proc, out_fh = _open_tar_writer(tmp, fmt)
    ok = False
    try:
        populate(tf)
        _close_tar_writer(tf, proc, out_fh)
        ok = True
        os.replace(tmp, dest)
        return dest
    finally:
        if not ok:
            try:
                tf.close()
            except Exception:
                pass
            if proc is not None:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
                _close_pipes(proc)
            if out_fh is not None:
                try:
                    out_fh.close()
                except OSError:
                    pass
            tmp.unlink(missing_ok=True)


def pack_build_archive(build_dir: Path, dest: Path, fmt: str = "zst") -> Path:
    """Create a self-contained compressed tarball of a build snapshot (dereferencing links)."""
    return _write_tar_archive(
        dest,
        fmt,
        lambda tf: [_add_filtered(tf, build_dir / entry, entry) for entry in BUILD_ENTRIES],
    )


def pack_dir_archive(src_dir: Path, dest: Path, fmt: str = "zst") -> Path:
    """Compress a directory (e.g., a Balrog checkpoint) into ``dest``."""
    return _write_tar_archive(dest, fmt, lambda tf: _add_filtered(tf, src_dir, "."))


def pack_paths_archive(items: list[tuple[Path, str]], dest: Path, fmt: str = "zst") -> Path:
    """Archive an explicit list of ``(path, arcname)`` pairs."""
    return _write_tar_archive(
        dest,
        fmt,
        lambda tf: [_add_filtered(tf, path, arcname) for path, arcname in items],
    )


def safe_extract_tar(archive_path: Path, dest: Path, *, fmt: str = "zst", max_bytes: int = MAX_FINISH_BYTES) -> None:
    """Safely extract a compressed tar archive into ``dest``.

    Rejects absolute paths, parent traversal (``..``), symlinks, hardlinks,
    special files, excessive member counts, and uncompressed size bombs.
    """
    dest.mkdir(parents=True, exist_ok=True)
    root = dest.resolve()
    proc: subprocess.Popen[bytes] | None = None
    in_fh: Any = None
    try:
        if fmt == "zst":
            zstd = shutil.which("zstd")
            if not zstd:
                raise RuntimeError("zstd executable not available")
            in_fh = archive_path.open("rb")
            proc = subprocess.Popen([zstd, "-d", "-q", "-c"], stdin=in_fh, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            assert proc.stdout is not None
            tf = tarfile.open(fileobj=proc.stdout, mode="r|")
        elif fmt == "gz":
            tf = tarfile.open(archive_path, mode="r:gz")
        else:
            raise ValueError(f"unsupported archive format: {fmt}")
        total = 0
        count = 0
        try:
            for member in tf:
                count += 1
                if count > MAX_TAR_MEMBERS:
                    raise ValueError("archive exceeds maximum member count")
                raw = member.name.replace("\\", "/")
                if raw in ("", ".", "./"):
                    continue
                if raw.startswith("/"):
                    raise ValueError(f"archive member has absolute path: {member.name}")
                parts = [p for p in raw.split("/") if p not in ("", ".")]
                if not parts:
                    continue
                if any(p == ".." for p in parts):
                    raise ValueError(f"archive member traverses parent: {member.name}")
                if member.issym() or member.islnk() or member.isdev() or member.isfifo():
                    raise ValueError(f"archive member has forbidden type: {member.name}")
                target = (root / Path(*parts)).resolve()
                if not target.is_relative_to(root):
                    raise ValueError(f"archive member escapes destination: {member.name}")
                if member.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                    continue
                if not member.isreg():
                    raise ValueError(f"archive member is not a regular file: {member.name}")
                total += member.size
                if total > max_bytes:
                    raise ValueError("archive exceeds maximum uncompressed size")
                target.parent.mkdir(parents=True, exist_ok=True)
                src = tf.extractfile(member)
                if src is None:
                    continue
                with src, target.open("wb") as out:
                    shutil.copyfileobj(src, out, length=STREAM_CHUNK)
                os.chmod(target, 0o755 if (member.mode & 0o111) else 0o644)
                try:
                    os.utime(target, (member.mtime, member.mtime))
                except OSError:
                    pass
        finally:
            tf.close()
        if proc is not None:
            # Drain stdout/stderr with bounded size and a single deadline (no unbounded communicate() buffer or deadlock).
            deadline = time.monotonic() + 30.0
            stderr_chunks: list[bytes] = []
            stderr_len = 0
            trailing_bytes = 0
            sel = selectors.DefaultSelector()
            try:
                if proc.stdout is not None:
                    sel.register(proc.stdout, selectors.EVENT_READ, "stdout")
                if proc.stderr is not None:
                    sel.register(proc.stderr, selectors.EVENT_READ, "stderr")
                while sel.get_map():
                    wait_s = deadline - time.monotonic()
                    if wait_s <= 0:
                        proc.kill()
                        proc.wait()
                        raise ValueError("zstd decompress timed out")
                    events = sel.select(timeout=wait_s)
                    if not events:
                        proc.kill()
                        proc.wait()
                        raise ValueError("zstd decompress timed out")
                    for key, _ in events:
                        data = os.read(key.fileobj.fileno(), STREAM_CHUNK)
                        if not data:
                            sel.unregister(key.fileobj)
                            continue
                        if key.data == "stdout":
                            trailing_bytes += len(data)
                            if trailing_bytes > 1024 * 1024:
                                proc.kill()
                                proc.wait()
                                raise ValueError("zstd archive has excessive trailing data")
                        else:
                            if stderr_len < 65536:
                                take = data[:65536 - stderr_len]
                                stderr_chunks.append(take)
                                stderr_len += len(take)
                remaining = max(0.1, deadline - time.monotonic())
                try:
                    rc = proc.wait(timeout=remaining)
                except subprocess.TimeoutExpired as exc:
                    proc.kill()
                    proc.wait()
                    raise ValueError("zstd decompress timed out") from exc
            finally:
                sel.close()
            if rc != 0:
                err_txt = b"".join(stderr_chunks).decode("utf-8", "replace").strip()
                raise ValueError(f"zstd decompress failed ({rc}): {err_txt}")
    finally:
        if proc is not None:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            _close_pipes(proc)
        if in_fh is not None:
            in_fh.close()


def _parse_listen(listen: str) -> tuple[str, int]:
    if ":" not in listen:
        raise ValueError(f"worker_listen must be host:port, got {listen!r}")
    host, port_str = listen.rsplit(":", 1)
    host = host.strip("[]") or "0.0.0.0"
    port = int(port_str)
    if not 0 <= port <= 65535:
        raise ValueError(f"invalid port in worker_listen: {listen!r}")
    return host, port


def _atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.parent / f".{path.name}.{os.getpid()}.{threading.get_ident()}.tmp"
    tmp.write_text(json.dumps(data, indent=1, default=str) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def _move_or_copy_file(sp: Path, dp: Path) -> None:
    try:
        os.replace(sp, dp)
    except OSError as exc:
        if exc.errno != errno.EXDEV:
            raise
        tmp = dp.parent / f".{dp.name}.{os.getpid()}.{threading.get_ident()}.tmp"
        try:
            shutil.copy2(sp, tmp)
            os.replace(tmp, dp)
        except Exception:
            tmp.unlink(missing_ok=True)
            raise


def _move_or_copy_dir(src: Path, dst: Path) -> None:
    if dst.exists():
        shutil.rmtree(dst, ignore_errors=True)
    try:
        os.replace(src, dst)
    except OSError as exc:
        if exc.errno != errno.EXDEV:
            raise
        try:
            shutil.copytree(src, dst)
        except Exception:
            shutil.rmtree(dst, ignore_errors=True)
            raise


def _swap_dir(tmp_dir: Path, final_dir: Path) -> None:
    """Atomically replace ``final_dir`` with ``tmp_dir``, rolling back or cleaning ``tmp_dir`` on error."""
    old_dir: Path | None = None
    if final_dir.exists():
        old_dir = final_dir.parent / f".old.{final_dir.name}.{os.getpid()}.{threading.get_ident()}"
        if old_dir.exists():
            shutil.rmtree(old_dir, ignore_errors=True)
        try:
            os.replace(final_dir, old_dir)
        except Exception:
            shutil.rmtree(tmp_dir, ignore_errors=True)
            raise
    try:
        os.replace(tmp_dir, final_dir)
    except Exception:
        shutil.rmtree(tmp_dir, ignore_errors=True)
        if old_dir is not None:
            os.replace(old_dir, final_dir)
        raise
    if old_dir is not None:
        shutil.rmtree(old_dir, ignore_errors=True)


def _merge_tree(src: Path, dst: Path, *, skip_names: Collection[str] = (), skip_dirs: Collection[str] = ()) -> None:
    for root, dirs, files in os.walk(src):
        root_p = Path(root)
        rel = root_p.relative_to(src)
        if str(rel) == "." and skip_dirs:
            dirs[:] = [d for d in dirs if d not in skip_dirs]
        target_dir = dst / rel if str(rel) != "." else dst
        target_dir.mkdir(parents=True, exist_ok=True)
        for fname in files:
            if str(rel) == "." and fname in skip_names:
                continue
            _move_or_copy_file(root_p / fname, target_dir / fname)


class _WorkerHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 64


class WorkerAPIServer:
    """Embedded HTTP lease server attached to ``queue.Service``."""

    def __init__(self, service: Any, listen: str, token: str | None = None) -> None:
        self.service = service
        self.token = token or ensure_token(service.home)
        self.host, self.port = _parse_listen(listen)
        self.cache_dir = service.home / "worker-cache"
        self.ckpt_cache_dir = self.cache_dir / "checkpoints"
        self.tmp_dir = self.cache_dir / "tmp"
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        self.ckpt_cache_dir.mkdir(parents=True, exist_ok=True)
        self.tmp_dir.mkdir(parents=True, exist_ok=True)
        self._build_stripes = [threading.Lock() for _ in range(64)]
        self._ckpt_stripes = [threading.Lock() for _ in range(64)]
        self._httpd = _WorkerHTTPServer((self.host, self.port), self._make_handler())
        self.bound_port = int(self._httpd.server_address[1])
        self._thread = threading.Thread(target=self._httpd.serve_forever, name="worker-api", daemon=True)

    @property
    def url(self) -> str:
        host = "127.0.0.1" if self.host == "0.0.0.0" else self.host
        return f"http://{host}:{self.bound_port}"

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()
        self._thread.join(timeout=5)

    def archive_lock(self, key: str) -> threading.Lock:
        # Separate fixed striped tables prevent build packs from stalling checkpoint downloads.
        table = self._build_stripes if key.startswith("build:") else self._ckpt_stripes
        return table[hash(key) & 63]

    def _ensure_build_archive_unlocked(self, build_id: str, fmt: str) -> Path | None:
        build_dir = self.service.home / "builds" / build_id
        if not build_dir.is_dir():
            return None
        archive = self.cache_dir / f"{build_id}.tar.{fmt}"
        meta = build_dir / "build.json"
        if archive.is_file():
            try:
                if not meta.is_file() or archive.stat().st_mtime >= meta.stat().st_mtime:
                    return archive
            except OSError:
                return archive
        return pack_build_archive(build_dir, archive, fmt=fmt)

    def _ensure_checkpoint_archive_unlocked(self, ckpt_id: str, fmt: str) -> Path | None:
        ckpt_dir = self.service.home / "balrog" / ckpt_id
        if not ckpt_dir.is_dir():
            return None
        archive = self.ckpt_cache_dir / f"{ckpt_id}.tar.{fmt}"
        if archive.is_file():
            return archive
        return pack_dir_archive(ckpt_dir, archive, fmt=fmt)

    def _make_handler(self) -> type[BaseHTTPRequestHandler]:
        api = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            timeout = HTTP_SOCKET_TIMEOUT_S

            def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
                return

            def handle_expect_100(self) -> bool:
                # Defer 100 Continue until auth, lease, and Content-Length checks pass.
                return True

            def _send_json(self, code: int, payload: Any) -> None:
                if self.command == "POST" and code >= 400:
                    self.close_connection = True
                body = json.dumps(payload, default=str).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                if self.close_connection:
                    self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)

            def _maybe_send_continue(self) -> None:
                if self.headers.get("Expect", "").strip().lower() == "100-continue":
                    self.wfile.write(b"HTTP/1.1 100 Continue\r\n\r\n")
                    self.wfile.flush()

            def _send_empty(self, code: int) -> None:
                self.send_response(code)
                if code != HTTPStatus.NO_CONTENT:
                    self.send_header("Content-Length", "0")
                self.end_headers()

            def _authorized(self) -> bool:
                auth = self.headers.get("Authorization", "")
                if not auth.startswith("Bearer "):
                    self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "missing bearer token"})
                    return False
                supplied = auth[7:].strip()
                if not hmac.compare_digest(supplied, api.token):
                    self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "invalid bearer token"})
                    return False
                return True

            def _validated_content_length(self, max_bytes: int) -> int | None:
                raw_len = self.headers.get("Content-Length")
                if raw_len is None:
                    self._send_json(HTTPStatus.LENGTH_REQUIRED, {"error": "Content-Length required"})
                    return None
                try:
                    length = int(raw_len)
                except ValueError:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid Content-Length"})
                    return None
                if length < 0 or length > max_bytes:
                    self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "body too large"})
                    return None
                return length

            def _read_body_to_file(self, dest: Path, length: int) -> bool:
                remaining = length
                with dest.open("wb") as out:
                    while remaining > 0:
                        chunk = self.rfile.read(min(STREAM_CHUNK, remaining))
                        if not chunk:
                            self._send_json(HTTPStatus.REQUEST_TIMEOUT, {"error": "truncated body"})
                            return False
                        out.write(chunk)
                        remaining -= len(chunk)
                return True

            def _read_json(self) -> dict[str, Any] | None:
                raw_len = self.headers.get("Content-Length", "0")
                try:
                    length = int(raw_len)
                except ValueError:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid Content-Length"})
                    return None
                if length < 0 or length > MAX_JSON_BODY:
                    self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "body too large"})
                    return None
                raw = self.rfile.read(length) if length else b"{}"
                try:
                    data = json.loads(raw.decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid JSON"})
                    return None
                if not isinstance(data, dict):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "JSON object expected"})
                    return None
                return data

            def _open_locked_archive(self, lock_key: str, builder: Callable[[], Path | None]) -> tuple[Any, int] | None:
                with api.archive_lock(lock_key):
                    archive = builder()
                    if archive is None or not archive.is_file():
                        return None
                    fh = archive.open("rb")
                    try:
                        size = os.fstat(fh.fileno()).st_size
                    except Exception:
                        fh.close()
                        raise
                    return fh, size

            def _send_stream(self, fh: Any, size: int, content_type: str = "application/octet-stream") -> None:
                try:
                    self.send_response(HTTPStatus.OK)
                    self.send_header("Content-Type", content_type)
                    self.send_header("Content-Length", str(size))
                    self.end_headers()
                    while True:
                        chunk = fh.read(STREAM_CHUNK)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                finally:
                    fh.close()

            def _archive_fmt(self, name: str) -> tuple[str, str] | None:
                if name.endswith(".tar.zst"):
                    return name[:-8], "zst"
                if name.endswith(".tar.gz"):
                    return name[:-7], "gz"
                return None

            def do_GET(self) -> None:  # noqa: N802
                if not self._authorized():
                    return
                parsed = urlparse(self.path)
                path = parsed.path
                if path == "/worker/health":
                    mtimes: dict[str, float] = {}
                    for bid in (api.service.build_id, api.service.ci_build):
                        if bid:
                            mp = api.service.home / "builds" / bid / "build.json"
                            try:
                                mtimes[bid] = mp.stat().st_mtime if mp.is_file() else 0.0
                            except OSError:
                                mtimes[bid] = 0.0
                    self._send_json(HTTPStatus.OK, {
                        "ok": True,
                        "build": api.service.build_id,
                        "ci_build": api.service.ci_build,
                        "build_mtimes": mtimes,
                        "fingerprints": api.service.emu_fp,
                        "zstd": has_zstd(),
                        "paused": bool(api.service.config.get("paused")),
                        "running": len(api.service.running),
                    })
                    return
                if path.startswith("/worker/build/"):
                    spec = self._archive_fmt(path[len("/worker/build/"):])
                    if spec is None:
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid build archive name"})
                        return
                    build_id, fmt = spec
                    if fmt == "zst" and not has_zstd():
                        self._send_json(HTTPStatus.NOT_IMPLEMENTED, {"error": "zstd unavailable"})
                        return
                    if not valid_name(build_id) or ".partial" in build_id:
                        self._send_json(HTTPStatus.NOT_FOUND, {"error": "build not found"})
                        return
                    opened = self._open_locked_archive(
                        f"build:{build_id}",
                        lambda: api._ensure_build_archive_unlocked(build_id, fmt),
                    )
                    if opened is None:
                        self._send_json(HTTPStatus.NOT_FOUND, {"error": "build not found"})
                        return
                    self._send_stream(*opened)
                    return
                if path.startswith("/worker/checkpoint/"):
                    spec = self._archive_fmt(path[len("/worker/checkpoint/"):])
                    if spec is None:
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid checkpoint archive name"})
                        return
                    ckpt_id, fmt = spec
                    if not valid_name(ckpt_id):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid checkpoint id"})
                        return
                    if fmt == "zst" and not has_zstd():
                        self._send_json(HTTPStatus.NOT_IMPLEMENTED, {"error": "zstd unavailable"})
                        return
                    opened = self._open_locked_archive(
                        f"ckpt:{ckpt_id}",
                        lambda: api._ensure_checkpoint_archive_unlocked(ckpt_id, fmt),
                    )
                    if opened is None:
                        self._send_json(HTTPStatus.NOT_FOUND, {"error": "checkpoint not found"})
                        return
                    self._send_stream(*opened)
                    return
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})

            def do_POST(self) -> None:  # noqa: N802
                if not self._authorized():
                    return
                parsed = urlparse(self.path)
                path = parsed.path
                query = parse_qs(parsed.query)
                if path == "/worker/claim":
                    body = self._read_json()
                    if body is None:
                        return
                    node = str(body.get("node") or "").strip()[:64]
                    if not valid_name(node):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid node name"})
                        return
                    try:
                        slot = int(body.get("slot") or 0)
                        raw_lease = int(body.get("lease_s") or DEFAULT_LEASE_S)
                    except (TypeError, ValueError):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "slot and lease_s must be integers"})
                        return
                    raw_ports = body.get("ports") or []
                    if not isinstance(raw_ports, list):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "ports must be a list"})
                        return
                    ports = [str(p) for p in raw_ports if str(p) in PORTS]
                    fp = body.get("fingerprints") or {}
                    if not isinstance(fp, dict):
                        fp = {}
                    lease_s = max(MIN_LEASE_S, min(MAX_LEASE_S, raw_lease))
                    lease = api.service.claim_remote(node, slot, ports, fp, lease_s)
                    if lease is None:
                        self._send_empty(HTTPStatus.NO_CONTENT)
                        return
                    self._send_json(HTTPStatus.OK, lease)
                    return
                if path.startswith("/worker/heartbeat/"):
                    run_id = path[len("/worker/heartbeat/"):]
                    if not valid_name(run_id):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid run id"})
                        return
                    body = self._read_json()
                    if body is None:
                        return
                    lease_id = str(body.get("lease_id") or "")
                    status = body.get("status") if isinstance(body.get("status"), dict) else None
                    progress = body.get("progress") if isinstance(body.get("progress"), dict) else None
                    result = api.service.heartbeat_remote(run_id, lease_id, status=status, progress=progress)
                    if result is None:
                        self._send_json(HTTPStatus.CONFLICT, {"error": "lease expired or revoked"})
                        return
                    self._send_json(HTTPStatus.OK, result)
                    return
                if path.startswith("/worker/release/"):
                    run_id = path[len("/worker/release/"):]
                    if not valid_name(run_id):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid run id"})
                        return
                    body = self._read_json()
                    if body is None:
                        return
                    lease_id = str(body.get("lease_id") or "")
                    error = str(body.get("error") or "").strip()[:500]
                    if not api.service.release_remote(run_id, lease_id, error=error):
                        self._send_json(HTTPStatus.CONFLICT, {"error": "lease expired or revoked"})
                        return
                    self._send_json(HTTPStatus.OK, {"ok": True})
                    return
                if path.startswith("/worker/checkpoint/"):
                    run_id = path[len("/worker/checkpoint/"):]
                    ckpt_name = (query.get("name") or [""])[0]
                    fmt = (query.get("fmt") or ["zst"])[0]
                    lease_id = self.headers.get("X-Lease-Id", "")
                    if not valid_name(run_id) or not valid_name(ckpt_name) or fmt not in ("zst", "gz"):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid checkpoint upload request"})
                        return
                    if not api.service.verify_remote_lease(run_id, lease_id):
                        self._send_json(HTTPStatus.CONFLICT, {"error": "lease expired or revoked"})
                        return
                    length = self._validated_content_length(MAX_CHECKPOINT_BYTES)
                    if length is None:
                        return
                    self._maybe_send_continue()
                    with tempfile.TemporaryDirectory(dir=api.tmp_dir) as td:
                        archive = Path(td) / f"ckpt.tar.{fmt}"
                        if not self._read_body_to_file(archive, length):
                            return
                        stage = Path(td) / "extracted"
                        try:
                            safe_extract_tar(archive, stage, fmt=fmt, max_bytes=MAX_CHECKPOINT_BYTES)
                        except (ValueError, RuntimeError, tarfile.TarError, OSError) as exc:
                            self._send_json(HTTPStatus.BAD_REQUEST, {"error": f"bad checkpoint archive: {exc}"})
                            return
                        if not validate_checkpoint_dir(stage):
                            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "checkpoint missing metadata, brain, or snapshot"})
                            return
                        dest = api.service.home / "runs" / run_id / "checkpoints" / ckpt_name
                        dest.parent.mkdir(parents=True, exist_ok=True)
                        tmp_dest = dest.parent / f".{ckpt_name}.{os.getpid()}.{threading.get_ident()}.tmp"
                        _move_or_copy_dir(stage, tmp_dest)
                        valid = False
                        with api.service._lock:
                            if api.service.verify_remote_lease(run_id, lease_id):
                                valid = True
                                _swap_dir(tmp_dest, dest)
                        if not valid:
                            shutil.rmtree(tmp_dest, ignore_errors=True)
                            self._send_json(HTTPStatus.CONFLICT, {"error": "lease expired or revoked"})
                            return
                    self._send_json(HTTPStatus.OK, {"ok": True, "name": ckpt_name})
                    return
                if path.startswith("/worker/finish/"):
                    run_id = path[len("/worker/finish/"):]
                    fmt = (query.get("fmt") or ["zst"])[0]
                    lease_id = self.headers.get("X-Lease-Id", "")
                    if not valid_name(run_id) or fmt not in ("zst", "gz"):
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid finish request"})
                        return
                    lease_state = api.service.remote_lease_state(run_id, lease_id)
                    if lease_state == "invalid":
                        self.close_connection = True
                        self._send_json(HTTPStatus.CONFLICT, {"error": "invalid lease"})
                        return
                    if lease_state == "expired":
                        self.close_connection = True
                        api.service.log(f"late finish received for already-reaped remote run {run_id}")
                        self._send_json(HTTPStatus.OK, {"ok": True, "late": True})
                        return
                    length = self._validated_content_length(MAX_FINISH_BYTES)
                    if length is None:
                        return
                    self._maybe_send_continue()
                    with tempfile.TemporaryDirectory(dir=api.tmp_dir) as td:
                        archive = Path(td) / f"finish.tar.{fmt}"
                        if not self._read_body_to_file(archive, length):
                            return
                        stage = Path(td) / "extracted"
                        try:
                            safe_extract_tar(archive, stage, fmt=fmt, max_bytes=MAX_FINISH_BYTES)
                            result_data = validate_finish_stage(stage, run_id)
                        except (ValueError, RuntimeError, tarfile.TarError, OSError) as exc:
                            self._send_json(HTTPStatus.BAD_REQUEST, {"error": f"bad finish archive: {exc}"})
                            return
                        # Prepare atomic checkpoint directories outside _lock; re-verify lease before merging.
                        staged_ckpts = prepare_finish_checkpoints(api.service.home, run_id, stage)
                        late = api.service.install_and_commit_remote_finish(run_id, lease_id, stage, staged_ckpts, result_data)
                    if late is None:
                        self._send_json(HTTPStatus.CONFLICT, {"error": "invalid lease"})
                        return
                    self._send_json(HTTPStatus.OK, {"ok": True, "late": late})
                    return
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})

        return Handler


def sanitize_job_for_remote(job: dict[str, Any]) -> tuple[dict[str, Any], str | None, str | None]:
    """Return ``(sanitized_job, checkpoint_id, checkpoint_snapshot)`` without host paths."""
    out = dict(job)
    ckpt_id: str | None = None
    ckpt_snap: str | None = None
    resume = job.get("resume")
    if isinstance(resume, dict):
        r = dict(resume)
        save_path = r.pop("save", None)
        snap_path = r.pop("snapshot", None)
        if save_path:
            ckpt_id = Path(str(save_path)).name
        elif snap_path:
            p = Path(str(snap_path))
            ckpt_id = p.parent.name
            ckpt_snap = p.name
        elif r.get("run"):
            ckpt_id = str(r["run"])
        out["resume"] = r
    return out, ckpt_id, ckpt_snap


def validate_checkpoint_dir(ckpt_dir: Path) -> bool:
    """True when ``ckpt_dir`` contains valid ``checkpoint.json``, a brain pickle,
    and either its referenced snapshot or a recognized save media artifact."""
    from .graduate import SAVE_FILENAMES, SAVE_FILES_DIR, is_primary_save_file

    meta_path = ckpt_dir / "checkpoint.json"
    if not meta_path.is_file() or not list(ckpt_dir.glob("*.brain.pickle")):
        return False
    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return False
    if not isinstance(meta, dict):
        return False
    clvl = meta.get("clvl")
    if not isinstance(clvl, int) or isinstance(clvl, bool) or clvl <= 0:
        return False
    snap = meta.get("snapshot")
    if snap is not None and snap != "":
        if not isinstance(snap, str) or not valid_name(snap):
            return False
        if not (ckpt_dir / snap).is_file():
            return False
        return True
    has_file = any((ckpt_dir / fname).is_file() and (ckpt_dir / fname).stat().st_size > 0 for fname in SAVE_FILENAMES)
    save_dir = ckpt_dir / SAVE_FILES_DIR
    has_dir = save_dir.is_dir() and any(
        p.is_file() and p.stat().st_size > 0 and is_primary_save_file(p.name)
        for p in save_dir.iterdir()
    )
    return has_file or has_dir


def validate_finish_stage(stage: Path, run_id: str) -> dict[str, Any] | None:
    """Validate ``stage/result.json`` before merging any files."""
    result_src = stage / "result.json"
    if not result_src.is_file():
        return None
    try:
        data = json.loads(result_src.read_text(encoding="utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"invalid result.json: {exc}") from exc
    if not isinstance(data, dict):
        raise ValueError("result.json must be a JSON object")
    if not isinstance(data.get("outcome"), str) or not data["outcome"]:
        raise ValueError("result.json missing non-empty outcome")
    data["id"] = run_id
    return data


def prepare_finish_checkpoints(home: Path, run_id: str, stage: Path) -> list[tuple[Path, Path]]:
    """Stage ``checkpoints/clvl*`` into temp dirs next to ``run_dir/checkpoints`` for atomic swap."""
    ckpt_src = stage / "checkpoints"
    if not ckpt_src.is_dir():
        return []
    staged: list[tuple[Path, Path]] = []
    dest_root = home / "runs" / run_id / "checkpoints"
    try:
        for child in sorted(ckpt_src.glob("clvl*")):
            if not child.is_dir() or not valid_name(child.name):
                continue
            if not validate_checkpoint_dir(child):
                continue
            dest_root.mkdir(parents=True, exist_ok=True)
            tmp_dir = dest_root / f".{child.name}.{os.getpid()}.{threading.get_ident()}.tmp"
            _move_or_copy_dir(child, tmp_dir)
            staged.append((tmp_dir, dest_root / child.name))
    except Exception:
        for tmp_dir, _ in staged:
            shutil.rmtree(tmp_dir, ignore_errors=True)
        raise
    return staged


def install_finish_files(
    home: Path,
    run_id: str,
    stage: Path,
    *,
    merge_encounters: bool = True,
) -> None:
    """Merge non-result, non-checkpoint finish artifacts into ``home/runs/<run_id>``."""
    run_dir = home / "runs" / run_id
    run_dir.mkdir(parents=True, exist_ok=True)
    enc_src = stage / "encounters"
    if merge_encounters and enc_src.is_dir():
        enc_re = re.compile(rf"^{re.escape(run_id)}-s[0-9]+$")
        for child in enc_src.iterdir():
            if child.is_dir() and enc_re.match(child.name) and valid_name(child.name):
                _merge_tree(child, home / "encounters" / child.name)
    _merge_tree(stage, run_dir, skip_names=("result.json",), skip_dirs=("encounters", "checkpoints"))


def swap_staged_checkpoints(staged_ckpts: list[tuple[Path, Path]]) -> None:
    """Atomically swap all prepared checkpoint temp dirs into place."""
    for idx, (tmp_dir, final_dir) in enumerate(staged_ckpts):
        try:
            _swap_dir(tmp_dir, final_dir)
        except Exception:
            for rem_tmp, _ in staged_ckpts[idx + 1:]:
                shutil.rmtree(rem_tmp, ignore_errors=True)
            raise


def write_finish_result(home: Path, run_id: str, result_data: dict[str, Any] | None) -> None:
    """Atomically write ``result.json`` last so ``reap()`` sees all artifacts."""
    if result_data is not None:
        _atomic_write_json(home / "runs" / run_id / "result.json", result_data)
