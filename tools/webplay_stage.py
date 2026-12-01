#!/usr/bin/env python3
"""Stage and publish the static Commander X16 web player for play.moria8.org."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

X16EMU_WASM_VERSION = "r49"
X16EMU_WASM_URL = (
    "https://github.com/X16Community/x16-emulator/releases/download/"
    f"{X16EMU_WASM_VERSION}/x16emu_wasm-{X16EMU_WASM_VERSION}.zip"
)
X16EMU_WASM_SHA256 = "9711036cf5b33504815b278fa872b8ec20aef9cb609fd7b17f3685d91312628f"

DEFAULT_WASM_CACHE = ROOT / "tools" / "x16emu-wasm" / f"x16emu_wasm-{X16EMU_WASM_VERSION}.zip"
DEFAULT_STAGE_DIR = ROOT / "build" / "webplay"
DEFAULT_CRT_PATH = ROOT / "build" / "moria8-cx16.crt"
DEFAULT_TEMPLATE_PATH = ROOT / "webplay" / "index.html"
DEFAULT_STATS_TEMPLATE_PATH = ROOT / "webplay" / "stats.html"
DEFAULT_VERSION_PATH = ROOT / "version.json"

WASM_EXTRACT_MEMBERS = (
    "x16emu.js",
    "x16emu.wasm",
    "x16emu.data",
    "webassembly/jszip.min.js",
)

DOC_ASSET_FILES = (
    "favicon.svg",
    "favicon.ico",
    "favicon-32.png",
    "apple-touch-icon.png",
    "og-image.png",
)

COMPLIANCE_FILES = (
    "LICENSE",
    "SOURCE-OFFER",
)


def file_sha256(path: Path) -> str:
    """Return lowercase hex SHA256 digest of ``path``."""
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def ensure_wasm_zip(
    wasm_zip: Path | None,
    expected_sha256: str = X16EMU_WASM_SHA256,
    download_url: str = X16EMU_WASM_URL,
) -> Path:
    """Locate or download the pinned x16emu WASM archive and verify its SHA256."""
    if wasm_zip is not None:
        target = wasm_zip
    else:
        env_zip = os.environ.get("X16EMU_WASM_ZIP", "").strip()
        target = Path(env_zip) if env_zip else DEFAULT_WASM_CACHE

    if not target.exists():
        if wasm_zip is not None or os.environ.get("X16EMU_WASM_ZIP", "").strip():
            raise FileNotFoundError(f"Missing X16EMU_WASM_ZIP archive: {target}")
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_suffix(".tmp")
        print(f"Downloading {download_url} -> {target}", flush=True)
        urllib.request.urlretrieve(download_url, tmp)
        tmp.replace(target)

    actual = file_sha256(target)
    if actual != expected_sha256:
        raise ValueError(
            f"SHA256 mismatch for {target}: expected {expected_sha256}, got {actual}"
        )
    return target


def read_cx16_version(version_path: Path) -> str:
    """Read the CX16 release version string from ``version.json``."""
    data = json.loads(version_path.read_text(encoding="utf-8"))
    ver = str(data.get("cx16", "")).strip()
    if not ver:
        raise ValueError(f"Missing 'cx16' version in {version_path}")
    return ver if ver.startswith("v") else f"v{ver}"


def render_template(src_path: Path, dest_path: Path, version: str, crt_hash: str) -> None:
    """Substitute webplay template placeholders and write ``dest_path``."""
    html = src_path.read_text(encoding="utf-8")
    html = html.replace("__MORIA8_VERSION__", version)
    html = html.replace("__MORIA8_CRT_HASH__", crt_hash)
    if "__MORIA8_" in html:
        raise ValueError(f"Unreplaced template placeholder remains in rendered {dest_path.name}")
    dest_path.write_text(html, encoding="utf-8")


def stage(
    stage_dir: Path = DEFAULT_STAGE_DIR,
    crt_path: Path = DEFAULT_CRT_PATH,
    template_path: Path = DEFAULT_TEMPLATE_PATH,
    stats_template_path: Path = DEFAULT_STATS_TEMPLATE_PATH,
    version_path: Path = DEFAULT_VERSION_PATH,
    wasm_zip: Path | None = None,
    expected_sha256: str = X16EMU_WASM_SHA256,
    root: Path = ROOT,
) -> dict[str, str]:
    """Assemble a clean static deploy directory for play.moria8.org."""
    if not crt_path.is_file():
        raise FileNotFoundError(f"Missing cartridge image (run `make cartridgecx16`): {crt_path}")
    if not template_path.is_file():
        raise FileNotFoundError(f"Missing webplay template: {template_path}")
    if not stats_template_path.is_file():
        raise FileNotFoundError(f"Missing webplay stats template: {stats_template_path}")

    archive_path = ensure_wasm_zip(wasm_zip, expected_sha256=expected_sha256)
    version = read_cx16_version(version_path)
    crt_hash = file_sha256(crt_path)[:8]

    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    stage_dir.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(archive_path) as zf:
        available = set(zf.namelist())
        for member in WASM_EXTRACT_MEMBERS:
            if member not in available:
                raise KeyError(f"Expected {member!r} inside {archive_path}")
            dest = stage_dir / member
            dest.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(member) as src, dest.open("wb") as dst:
                shutil.copyfileobj(src, dst)

    shutil.copy2(crt_path, stage_dir / "moria8-cx16.crt")

    for name in DOC_ASSET_FILES:
        shutil.copy2(root / "docs" / "assets" / name, stage_dir / name)

    for name in COMPLIANCE_FILES:
        shutil.copy2(root / "data" / name, stage_dir / name)

    render_template(template_path, stage_dir / "index.html", version, crt_hash)
    render_template(stats_template_path, stage_dir / "stats.html", version, crt_hash)

    return {"stage_dir": str(stage_dir), "version": version, "crt_hash": crt_hash}


def publish(stage_dir: Path = DEFAULT_STAGE_DIR, target: str = "", key: str = "") -> None:
    """Sync the staged static site to ``WEBPLAY_PUBLISH_TARGET`` via rsync."""
    dest = (target or os.environ.get("WEBPLAY_PUBLISH_TARGET", "")).strip()
    if not dest:
        raise ValueError("WEBPLAY_PUBLISH_TARGET must be set (e.g. deploy@host:/var/www/play/)")
    ssh_key = (key or os.environ.get("WEBPLAY_PUBLISH_KEY", "")).strip()

    cmd = ["rsync", "-az", "--delete-after"]
    if ":" in dest:
        ssh_parts = ["ssh", "-o", "BatchMode=yes"]
        if ssh_key:
            ssh_parts += ["-i", ssh_key]
        cmd += ["-e", " ".join(ssh_parts)]
    cmd += [f"{stage_dir}/", dest]
    subprocess.run(cmd, check=True)


def run_selftest() -> None:
    """Verify SHA256 rejection, staging output, template substitution, and publish guard."""
    build_root = ROOT / "build"
    build_root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="webplay-selftest-", dir=build_root) as tmp:
        tmp_path = Path(tmp)
        fake_root = tmp_path / "repo"
        (fake_root / "docs" / "assets").mkdir(parents=True)
        (fake_root / "data").mkdir(parents=True)
        for name in DOC_ASSET_FILES:
            (fake_root / "docs" / "assets" / name).write_bytes(b"asset-" + name.encode())
        for name in COMPLIANCE_FILES:
            (fake_root / "data" / name).write_text(f"{name}\n", encoding="utf-8")

        fake_crt = tmp_path / "moria8-cx16.crt"
        fake_crt.write_bytes(b"CX16 CARTRIDGE TEST")
        fake_ver = tmp_path / "version.json"
        fake_ver.write_text('{"cx16": "2.1.0"}', encoding="utf-8")

        fake_zip = tmp_path / "x16emu_wasm.zip"
        with zipfile.ZipFile(fake_zip, "w") as zf:
            for member in WASM_EXTRACT_MEMBERS:
                zf.writestr(member, f"stub:{member}")
        good_sha = file_sha256(fake_zip)

        # 1. Bad SHA256 must be rejected before extraction.
        try:
            stage(
                stage_dir=tmp_path / "bad-stage",
                crt_path=fake_crt,
                template_path=DEFAULT_TEMPLATE_PATH,
                version_path=fake_ver,
                wasm_zip=fake_zip,
                expected_sha256="0" * 64,
                root=fake_root,
            )
        except ValueError as exc:
            assert "SHA256 mismatch" in str(exc)
        else:
            raise AssertionError("Expected SHA256 mismatch failure")

        # 2. Valid archive stages all expected files and substitutes placeholders.
        out_dir = tmp_path / "staged"
        info = stage(
            stage_dir=out_dir,
            crt_path=fake_crt,
            template_path=DEFAULT_TEMPLATE_PATH,
            version_path=fake_ver,
            wasm_zip=fake_zip,
            expected_sha256=good_sha,
            root=fake_root,
        )
        expected_hash = file_sha256(fake_crt)[:8]
        assert info["version"] == "v2.1.0"
        assert info["crt_hash"] == expected_hash
        rendered = (out_dir / "index.html").read_text(encoding="utf-8")
        assert "v2.1.0" in rendered
        assert f"moria8-cx16.crt?v={expected_hash}" in rendered
        assert "__MORIA8_" not in rendered
        rendered_stats = (out_dir / "stats.html").read_text(encoding="utf-8")
        assert "v2.1.0" in rendered_stats
        assert "__MORIA8_" not in rendered_stats
        for rel in (*WASM_EXTRACT_MEMBERS, "moria8-cx16.crt", "index.html", "stats.html", *DOC_ASSET_FILES, *COMPLIANCE_FILES):
            assert (out_dir / rel).is_file(), f"Missing staged file: {rel}"

        # 3. Missing WEBPLAY_PUBLISH_TARGET fails explicitly.
        old_target = os.environ.pop("WEBPLAY_PUBLISH_TARGET", None)
        try:
            try:
                publish(stage_dir=out_dir, target="")
            except ValueError as exc:
                assert "WEBPLAY_PUBLISH_TARGET" in str(exc)
            else:
                raise AssertionError("Expected missing WEBPLAY_PUBLISH_TARGET failure")
        finally:
            if old_target is not None:
                os.environ["WEBPLAY_PUBLISH_TARGET"] = old_target

    print("webplay_stage selftest passed.", flush=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run self-contained tests")
    sub = parser.add_subparsers(dest="command")

    p_stage = sub.add_parser("stage", help="Stage build/webplay/")
    p_stage.add_argument("--stage-dir", type=Path, default=DEFAULT_STAGE_DIR)
    p_stage.add_argument("--crt", type=Path, default=DEFAULT_CRT_PATH)
    p_stage.add_argument("--template", type=Path, default=DEFAULT_TEMPLATE_PATH)
    p_stage.add_argument("--version-file", type=Path, default=DEFAULT_VERSION_PATH)
    p_stage.add_argument("--wasm-zip", type=Path, default=None)

    p_pub = sub.add_parser("publish", help="Stage and rsync build/webplay/ to WEBPLAY_PUBLISH_TARGET")
    p_pub.add_argument("--no-stage", action="store_true")
    p_pub.add_argument("--stage-dir", type=Path, default=DEFAULT_STAGE_DIR)
    p_pub.add_argument("--target", default="")
    p_pub.add_argument("--key", default="")

    args = parser.parse_args(argv)
    if args.selftest:
        run_selftest()
        return 0

    cmd = args.command or "stage"
    if cmd == "stage":
        info = stage(
            stage_dir=args.stage_dir,
            crt_path=args.crt,
            template_path=args.template,
            version_path=args.version_file,
            wasm_zip=args.wasm_zip,
        )
        print(
            f"Staged {info['stage_dir']} ({info['version']}, crt={info['crt_hash']})",
            flush=True,
        )
        return 0

    if cmd == "publish":
        if not args.no_stage:
            stage(stage_dir=args.stage_dir)
        publish(stage_dir=args.stage_dir, target=args.target, key=args.key)
        print("Published webplay.", flush=True)
        return 0

    parser.error(f"Unknown command: {cmd}")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
