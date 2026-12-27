"""Unit and integration tests for the transient remote worker lease API."""

from __future__ import annotations

import json
import tarfile
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from unittest import mock

from moria_playtest import queue as q
from moria_playtest import worker_api
from moria_playtest.remote_worker import RemoteWorker, WorkerClient, _encounter_dirs


def _make_config(path: Path, **overrides) -> None:
    cfg = {
        "workers": 1,
        "min_per_platform": 0,
        "platforms": [],
        "goal": "deep",
        "retry_cap": 3,
        "start_budget": 100000,
        "budget_factor": 3,
        "budget_floor": 100000,
        "retention_days": 14,
        "fetch_every_s": 600,
        "paused": False,
        "balrog_workers": 1,
        "balrog_budget": 200000,
        "balrog_platforms": ["c64", "plus4"],
        "build_platforms": [],
        "qualification_enabled": False,
    }
    cfg.update(overrides)
    path.write_text(json.dumps(cfg), encoding="utf-8")


def _make_build(home: Path, build_id: str, platforms: list[str], *, symlink_from: str | None = None) -> Path:
    bdir = home / "builds" / build_id
    bdir.mkdir(parents=True, exist_ok=True)
    if symlink_from:
        src = home / "builds" / symlink_from
        for name in ("build", "tools", "core", "platforms", "data"):
            (bdir / name).symlink_to(src / name)
        (bdir / "playtest").mkdir(exist_ok=True)
        (bdir / "playtest" / "bot.txt").write_text("bot-v2\n", encoding="utf-8")
    else:
        (bdir / "build").mkdir(exist_ok=True)
        (bdir / "build" / "game.bin").write_bytes(b"MORIA8")
        (bdir / "playtest").mkdir(exist_ok=True)
        (bdir / "playtest" / "bot.txt").write_text("bot-v1\n", encoding="utf-8")
        (bdir / "tools").mkdir(exist_ok=True)
        (bdir / "tools" / "isolated.sh").write_text("#!/bin/sh\nexec \"$@\"\n", encoding="utf-8")
    (bdir / "build.json").write_text(
        json.dumps({"commit": "abc123", "platforms": platforms, "built": time.time(), "source": "commit"}),
        encoding="utf-8",
    )
    return bdir


def _make_checkpoint(home: Path, name: str, *, snapshot: str | None = None, clvl: int = 20) -> Path:
    cdir = home / "balrog" / name
    cdir.mkdir(parents=True, exist_ok=True)
    meta = {"clvl": clvl, "step": 1000, "dlvl": 0, "xp": 5000, "ac": 20}
    if snapshot:
        meta["snapshot"] = snapshot
        (cdir / snapshot).write_bytes(b"VSF")
        (cdir / "graduate.brain.pickle").write_bytes(b"PKL")
    else:
        (cdir / "save.d64").write_bytes(b"D64")
        (cdir / "graduate.brain.pickle").write_bytes(b"PKL")
    (cdir / "checkpoint.json").write_text(json.dumps(meta), encoding="utf-8")
    return cdir


class WorkerAPITests(unittest.TestCase):
    def setUp(self) -> None:
        self.td = tempfile.TemporaryDirectory()
        self.home = Path(self.td.name) / "var"
        self.home.mkdir(parents=True)
        self.cfg_path = Path(self.td.name) / "queue.json"
        _make_config(self.cfg_path)
        _make_build(self.home, "game1", ["c64", "plus4"])
        _make_build(self.home, "game1-bot-b1", ["c64", "plus4"], symlink_from="game1")
        (self.home / "service.json").write_text(json.dumps({"build": "game1-bot-b1"}), encoding="utf-8")
        self.svc = q.Service(home=self.home, config_path=self.cfg_path)
        self.svc.emu_fp = {
            "vice": "3.10",
            "mame": "0.289",
            "vic20-p3": True,
            "x16emu": "r49",
            "x16_block": True,
            "jiffydos_plus4": True,
        }
        self.server = worker_api.WorkerAPIServer(self.svc, "127.0.0.1:0")
        self.server.start()
        self.token = self.server.token
        self.client = WorkerClient(self.server.url, self.token)

    def tearDown(self) -> None:
        self.server.stop()
        self.td.cleanup()

    def test_auth_required_and_health(self) -> None:
        req = urllib.request.Request(f"{self.server.url}/worker/health")
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(req, timeout=5)
        self.assertEqual(ctx.exception.code, 401)
        bad = WorkerClient(self.server.url, "wrong-token")
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            bad.health()
        self.assertEqual(ctx.exception.code, 401)
        health = self.client.health()
        self.assertTrue(health["ok"])
        self.assertEqual(health["fingerprints"]["vice"], "3.10")

    def test_full_lease_lifecycle_with_symlink_build_and_checkpoint(self) -> None:
        ckpt_dir = _make_checkpoint(self.home, "prev-c64-clvl20", clvl=20)
        self.svc.balrog.graduate("c64", "human-warrior", {"run": "m7-1", "ended": 1.0})
        self.svc.balrog.state["items"]["c64/human-warrior"]["start"] = {
            "run": "prev-c64-clvl20",
            "build": "game1-bot-b1",
            "save": str(ckpt_dir),
            "step": 1000,
            "dlvl": 0,
            "clvl": 20,
            "xp": 5000,
            "ac": 20,
            "checkpoint": True,
        }
        self.svc.balrog.save()

        lease = self.client.claim({
            "node": "steambox",
            "slot": 0,
            "ports": ["c64"],
            "fingerprints": {"vice": "3.9"},  # graduate_save is portable across VICE versions
            "lease_s": 120,
        })
        self.assertIsNotNone(lease)
        assert lease is not None
        self.assertEqual(lease["build_id"], "game1-bot-b1")
        self.assertEqual(lease["checkpoint_id"], "prev-c64-clvl20")
        self.assertNotIn("save", lease["job"]["resume"])
        self.assertIn(lease["run_id"], self.svc.running)

        # Build archive must dereference symlinks from bot overlay build.
        build_arc = Path(self.td.name) / "build.tar.gz"
        self.client.download("/worker/build/game1-bot-b1.tar.gz", build_arc)
        extracted_build = Path(self.td.name) / "unpacked-build"
        worker_api.safe_extract_tar(build_arc, extracted_build, fmt="gz")
        self.assertEqual((extracted_build / "build" / "game.bin").read_bytes(), b"MORIA8")
        self.assertEqual((extracted_build / "playtest" / "bot.txt").read_text(), "bot-v2\n")

        # Checkpoint download.
        ckpt_arc = Path(self.td.name) / "start.tar.gz"
        self.client.download(f"/worker/checkpoint/{lease['checkpoint_id']}.tar.gz", ckpt_arc)
        extracted_ckpt = Path(self.td.name) / "unpacked-ckpt"
        worker_api.safe_extract_tar(ckpt_arc, extracted_ckpt, fmt="gz")
        self.assertTrue((extracted_ckpt / "save.d64").is_file())

        # Heartbeat updates status-w0.json and returns controller yield/pause/cancel flags.
        run_dir = self.home / "runs" / lease["run_id"]
        (run_dir / q.YIELD).touch()
        code, reply = self.client.heartbeat(lease["run_id"], {
            "lease_id": lease["lease_id"],
            "node": "steambox",
            "status": {"clvl": 21, "dlvl": 0, "steps": 2500, "updated": time.time()},
            "progress": {"clvl": 21, "max_dlvl": 12, "steps": 2500},
        })
        self.assertEqual(code, 200)
        self.assertTrue(reply["yield"])
        self.assertFalse(reply["cancel"])
        self.assertEqual(json.loads((run_dir / "status-w0.json").read_text())["clvl"], 21)

        # Incremental town checkpoint upload.
        mid_ckpt = Path(self.td.name) / "clvl21"
        mid_ckpt.mkdir()
        (mid_ckpt / "checkpoint.json").write_text(
            json.dumps({"clvl": 21, "step": 2500, "dlvl": 0, "xp": 15000, "ac": 25}),
            encoding="utf-8",
        )
        (mid_ckpt / "save.d64").write_bytes(b"D64-21")
        (mid_ckpt / "graduate.brain.pickle").write_bytes(b"PKL-21")
        mid_arc = Path(self.td.name) / "mid.tar.gz"
        worker_api.pack_dir_archive(mid_ckpt, mid_arc, fmt="gz")
        code, _ = self.client.upload_file(
            f"/worker/checkpoint/{lease['run_id']}?name=clvl21&fmt=gz", mid_arc, lease["lease_id"]
        )
        self.assertEqual(code, 200)
        self.assertTrue((run_dir / "checkpoints" / "clvl21" / "checkpoint.json").is_file())

        # Finish upload & reap.
        stage = Path(self.td.name) / "finish-stage"
        stage.mkdir()
        (stage / "result.json").write_text(json.dumps({
            "id": lease["run_id"],
            "queue": "balrog",
            "platform": "c64",
            "character": "human-warrior",
            "goal": "balrog",
            "seed": lease["job"]["seed"],
            "step_budget": lease["job"]["step_budget"],
            "build": lease["build_id"],
            "outcome": "budget",
            "steps": 3000,
            "clvl": 21,
            "dlvl": 0,
            "max_dlvl": 15,
            "findings": [],
            "resumed_from": {"run": "prev-c64-clvl20", "restores": 0},
            "ended": time.time(),
        }), encoding="utf-8")
        finish_arc = Path(self.td.name) / "finish.tar.gz"
        worker_api.pack_dir_archive(stage, finish_arc, fmt="gz")
        code, resp = self.client.upload_file(
            f"/worker/finish/{lease['run_id']}?fmt=gz", finish_arc, lease["lease_id"]
        )
        self.assertEqual(code, 200)
        self.assertFalse(resp["late"])

        queue = q.Queue("deep", self.home)
        self.svc.reap(queue, {})
        self.assertNotIn(lease["run_id"], self.svc.running)
        item = self.svc.balrog.state["items"]["c64/human-warrior"]
        self.assertEqual(item["start"]["clvl"], 21)

    def test_lease_expiry_abandons_and_keeps_uploaded_checkpoint(self) -> None:
        ckpt_dir = _make_checkpoint(self.home, "prev-c64-clvl20", clvl=20)
        self.svc.balrog.graduate("c64", "elf-mage", {"run": "m7-2", "ended": 1.0})
        self.svc.balrog.state["items"]["c64/elf-mage"]["start"] = {
            "run": "prev-c64-clvl20",
            "build": "game1-bot-b1",
            "save": str(ckpt_dir),
            "step": 1000,
            "dlvl": 0,
            "clvl": 20,
            "xp": 5000,
            "ac": 20,
            "checkpoint": True,
        }
        self.svc.balrog.save()

        lease = self.client.claim({
            "node": "spot-1",
            "slot": 0,
            "ports": ["c64"],
            "fingerprints": {"vice": "3.10"},
            "lease_s": 60,
        })
        assert lease is not None
        # Upload a town checkpoint before disappearing.
        mid_ckpt = Path(self.td.name) / "clvl22"
        mid_ckpt.mkdir()
        (mid_ckpt / "checkpoint.json").write_text(
            json.dumps({"clvl": 22, "step": 4000, "dlvl": 0, "xp": 25000, "ac": 22}),
            encoding="utf-8",
        )
        (mid_ckpt / "save.d64").write_bytes(b"D64-22")
        (mid_ckpt / "graduate.brain.pickle").write_bytes(b"PKL-22")
        mid_arc = Path(self.td.name) / "mid22.tar.gz"
        worker_api.pack_dir_archive(mid_ckpt, mid_arc, fmt="gz")
        code, _ = self.client.upload_file(
            f"/worker/checkpoint/{lease['run_id']}?name=clvl22&fmt=gz", mid_arc, lease["lease_id"]
        )
        self.assertEqual(code, 200)

        # Controller restart adopts the active remote run and extends lease.
        self.svc.running[lease["run_id"]]["remote"]["lease_until"] = time.time() - 1
        self.svc.reap(q.Queue("deep", self.home), {}, adopting=True)
        self.assertIn(lease["run_id"], self.svc.running)

        # Now expire the lease normally -> abandoned (NOT error), checkpoint promoted.
        self.svc.running[lease["run_id"]]["remote"]["lease_until"] = time.time() - 10
        self.svc.reap(q.Queue("deep", self.home), {})
        self.assertNotIn(lease["run_id"], self.svc.running)
        rec = json.loads((self.home / "runs" / lease["run_id"] / "result.json").read_text())
        self.assertEqual(rec["outcome"], "abandoned")
        self.assertEqual(rec["findings"], [])
        item = self.svc.balrog.state["items"]["c64/elf-mage"]
        self.assertEqual(item["start"]["clvl"], 22)
        self.assertEqual(item["start"].get("fails", 0), 0)

        # Late finish with a >2 MB payload returns 200 late=True cleanly (Expect: 100-continue).
        late_stage = Path(self.td.name) / "late-stage"
        late_stage.mkdir()
        (late_stage / "result.json").write_text(json.dumps({"id": lease["run_id"], "outcome": "died"}), encoding="utf-8")
        import os
        (late_stage / "blob.bin").write_bytes(os.urandom(2 * 1024 * 1024 + 4096))
        late_arc = Path(self.td.name) / "late.tar.gz"
        worker_api.pack_dir_archive(late_stage, late_arc, fmt="gz")
        code, resp = self.client.upload_file(
            f"/worker/finish/{lease['run_id']}?fmt=gz", late_arc, lease["lease_id"]
        )
        self.assertEqual(code, 200)
        self.assertTrue(resp["late"])
        # Invalid lease with >2 MB payload returns 409 cleanly without BrokenPipeError.
        code, _ = self.client.upload_file(
            f"/worker/finish/{lease['run_id']}?fmt=gz", late_arc, "bogus-lease"
        )
        self.assertEqual(code, 409)

    def test_snapshot_fingerprint_mismatch_blocks_plus4_resume_only(self) -> None:
        ckpt_dir = _make_checkpoint(self.home, "prev-plus4-clvl15", snapshot="s.vsf", clvl=15)
        self.svc.balrog.graduate("plus4", "dwarf-warrior", {"run": "m7-3", "ended": 1.0})
        self.svc.balrog.state["items"]["plus4/dwarf-warrior"]["start"] = {
            "run": "prev-plus4-clvl15",
            "build": "game1-bot-b1",
            "snapshot": str(ckpt_dir / "s.vsf"),
            "step": 500,
            "dlvl": 0,
            "clvl": 15,
            "xp": 3000,
            "ac": 12,
            "checkpoint": True,
        }
        self.svc.balrog.save()

        # Mismatched VICE version gets 204 and does NOT retire the start.
        lease = self.client.claim({
            "node": "cloud-old",
            "slot": 0,
            "ports": ["plus4"],
            "fingerprints": {"vice": "3.8", "jiffydos_plus4": True},
        })
        self.assertIsNone(lease)
        self.assertIsNotNone(self.svc.balrog.state["items"]["plus4/dwarf-warrior"]["start"])

        # Matching VICE version claims the run normally.
        lease_ok = self.client.claim({
            "node": "steambox",
            "slot": 0,
            "ports": ["plus4"],
            "fingerprints": {"vice": "3.10", "jiffydos_plus4": True},
        })
        self.assertIsNotNone(lease_ok)
        assert lease_ok is not None
        self.assertEqual(lease_ok["checkpoint_snapshot"], "s.vsf")

    def test_schedule_keeps_full_local_budget_beside_remote_runs(self) -> None:
        self.svc.balrog.graduate("c64", "human-warrior", {"run": "m7-a", "ended": 1.0})
        self.svc.balrog.graduate("c64", "human-mage", {"run": "m7-b", "ended": 2.0})
        self.svc.balrog.save()
        lease = self.client.claim({
            "node": "steambox",
            "slot": 0,
            "ports": ["c64"],
            "fingerprints": {"vice": "3.10"},
        })
        self.assertIsNotNone(lease)
        assert lease is not None
        with mock.patch.object(self.svc, "start", side_effect=lambda job: self.svc.running.__setitem__(job["id"], {**job, "paused": False, "slot": 0})):
            self.svc.schedule(q.Queue("deep", self.home), {})
        local_runs = [j for j in self.svc.running.values() if not j.get("remote")]
        self.assertEqual(len(local_runs), 1)
        self.assertNotEqual(local_runs[0]["character"], lease["job"]["character"])

    def test_safe_extract_rejects_traversal_and_symlinks(self) -> None:
        evil = Path(self.td.name) / "evil.tar.gz"
        with tarfile.open(evil, "w:gz") as tf:
            info = tarfile.TarInfo("../escape.txt")
            info.size = 1
            import io
            tf.addfile(info, io.BytesIO(b"x"))
        with self.assertRaises(ValueError):
            worker_api.safe_extract_tar(evil, Path(self.td.name) / "out1", fmt="gz")

        sym = Path(self.td.name) / "sym.tar.gz"
        with tarfile.open(sym, "w:gz") as tf:
            info = tarfile.TarInfo("link")
            info.type = tarfile.SYMTYPE
            info.linkname = "/etc/passwd"
            tf.addfile(info)
        with self.assertRaises(ValueError):
            worker_api.safe_extract_tar(sym, Path(self.td.name) / "out2", fmt="gz")

    def test_checkpoint_compat_x16_and_cpm_c128(self) -> None:
        ctrl = {"vice": "3.10", "mame": "0.289", "vic20-p3": True, "x16emu": "r49", "x16_block": True, "jiffydos_plus4": True}
        self.assertFalse(worker_api.checkpoint_compatible("cx16", ctrl, {**ctrl, "x16emu": "r48"}))
        self.assertTrue(worker_api.checkpoint_compatible("cx16", ctrl, ctrl))
        self.assertFalse(worker_api.checkpoint_compatible("cpm-c128", ctrl, {**ctrl, "vice": "3.9"}))
        self.assertTrue(worker_api.checkpoint_compatible("cpm-c128", ctrl, ctrl))

    def test_detect_capabilities_requires_existing_rom_paths(self) -> None:
        missing_env = {"PATH": "", "A2ROMS": str(Path(self.td.name) / "no-such-dir"), "PLAYTEST_PLUS4_KERNAL": str(Path(self.td.name) / "missing.bin")}
        ports, fp = worker_api.detect_capabilities(env=missing_env)
        self.assertNotIn("apple2", ports)
        self.assertFalse(fp["jiffydos_plus4"])

    def test_encounter_dirs_excludes_sibling_suffix_runs(self) -> None:
        enc_root = Path(self.td.name) / "encounters"
        (enc_root / "run-123-s400").mkdir(parents=True)
        (enc_root / "run-123-2-s400").mkdir(parents=True)
        found = [p.name for p in _encounter_dirs(enc_root, "run-123")]
        self.assertEqual(found, ["run-123-s400"])

    def test_malformed_claim_and_corrupt_finish_return_400(self) -> None:
        req = urllib.request.Request(
            f"{self.server.url}/worker/claim",
            data=json.dumps({"node": "bad-node", "slot": "abc", "ports": ["c64"]}).encode("utf-8"),
            method="POST",
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
        )
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(req, timeout=5)
        self.assertEqual(ctx.exception.code, 400)
        ctx.exception.close()

        self.svc.balrog.graduate("c64", "human-rogue", {"run": "m7-r", "ended": 1.0})
        self.svc.balrog.save()
        lease = self.client.claim({"node": "n1", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}})
        assert lease is not None
        bad_stage = Path(self.td.name) / "bad-stage"
        bad_stage.mkdir()
        (bad_stage / "result.json").write_text("{not-json", encoding="utf-8")
        bad_arc = Path(self.td.name) / "bad.tar.gz"
        worker_api.pack_dir_archive(bad_stage, bad_arc, fmt="gz")
        code, _ = self.client.upload_file(f"/worker/finish/{lease['run_id']}?fmt=gz", bad_arc, lease["lease_id"])
        self.assertEqual(code, 400)

        # Heartbeat stamps controller clock to neutralize cross-host skew.
        code, _ = self.client.heartbeat(lease["run_id"], {
            "lease_id": lease["lease_id"],
            "node": "n1",
            "status": {"clvl": 10, "updated": 1.0},
        })
        self.assertEqual(code, 200)
        status = json.loads((self.home / "runs" / lease["run_id"] / "status-w0.json").read_text())
        self.assertGreater(status["updated"], 1_000_000_000.0)

        # Missing outcome in result.json returns 400 (cannot strand reap()).
        no_out = Path(self.td.name) / "no-outcome-stage"
        no_out.mkdir()
        (no_out / "result.json").write_text(json.dumps({"steps": 100}), encoding="utf-8")
        no_out_arc = Path(self.td.name) / "no-outcome.tar.gz"
        worker_api.pack_dir_archive(no_out, no_out_arc, fmt="gz")
        code, _ = self.client.upload_file(f"/worker/finish/{lease['run_id']}?fmt=gz", no_out_arc, lease["lease_id"])
        self.assertEqual(code, 400)

        # Corrupt clvl / path-traversal snapshot in checkpoint.json must fail validation.
        evil_ckpt = Path(self.td.name) / "evil-ckpt"
        evil_ckpt.mkdir()
        (evil_ckpt / "checkpoint.json").write_text(json.dumps({"clvl": "oops", "snapshot": "../../x.vsf"}), encoding="utf-8")
        (evil_ckpt / "graduate.brain.pickle").write_bytes(b"PKL")
        self.assertFalse(worker_api.validate_checkpoint_dir(evil_ckpt))
        (evil_ckpt / "checkpoint.json").write_text(json.dumps({"clvl": 10, "snapshot": "/etc/passwd"}), encoding="utf-8")
        self.assertFalse(worker_api.validate_checkpoint_dir(evil_ckpt))

        # Incomplete snapshot checkpoint missing its referenced .vsf returns 400.
        bad_ckpt = Path(self.td.name) / "bad-ckpt"
        bad_ckpt.mkdir()
        (bad_ckpt / "checkpoint.json").write_text(json.dumps({"clvl": 15, "snapshot": "missing.vsf"}), encoding="utf-8")
        (bad_ckpt / "graduate.brain.pickle").write_bytes(b"PKL")
        bad_ckpt_arc = Path(self.td.name) / "bad-ckpt.tar.gz"
        worker_api.pack_dir_archive(bad_ckpt, bad_ckpt_arc, fmt="gz")
        code, _ = self.client.upload_file(
            f"/worker/checkpoint/{lease['run_id']}?name=clvl15&fmt=gz", bad_ckpt_arc, lease["lease_id"]
        )
        self.assertEqual(code, 400)

        # Release returns job immediately without waiting for lease expiry.
        self.client.release(lease["run_id"], lease["lease_id"])
        self.svc.reap(q.Queue("deep", self.home), {})
        self.assertNotIn(lease["run_id"], self.svc.running)
        rel_rec = json.loads((self.home / "runs" / lease["run_id"] / "result.json").read_text())
        self.assertEqual(rel_rec["outcome"], "abandoned")

    def test_pass6_error_release_adopted_node_204_and_build_mtime(self) -> None:
        # 204 No Content must omit Content-Length header (RFC 9110 §8.6).
        req = urllib.request.Request(
            f"{self.server.url}/worker/claim",
            data=json.dumps({"node": "empty-node", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}}).encode("utf-8"),
            method="POST",
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            self.assertEqual(resp.status, 204)
            self.assertIsNone(resp.headers.get("Content-Length"))

        # release_remote(error=...) records outcome="error" with finding (no infinite abandoned loop).
        self.svc.balrog.graduate("c64", "half-orc-warrior", {"run": "m7-ho", "ended": 1.0})
        self.svc.balrog.save()
        lease = self.client.claim({"node": "n-err", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}})
        assert lease is not None
        self.assertGreater(lease.get("build_mtime", 0), 0)

        # heartbeat_remote() seeds missing remote_nodes so adopted nodes stay visible after restart.
        self.svc.remote_nodes.clear()
        code, _ = self.client.heartbeat(lease["run_id"], {"lease_id": lease["lease_id"], "node": "n-err"})
        self.assertEqual(code, 200)
        self.assertIn("n-err", self.svc.remote_nodes)

        # Touching build.json invalidates controller's cached build archive.
        import os
        arc = self.server._ensure_build_archive_unlocked(lease["build_id"], "gz")
        assert arc is not None
        old_ino = arc.stat().st_ino
        old_mtime = arc.stat().st_mtime
        meta = self.home / "builds" / lease["build_id"] / "build.json"
        os.utime(meta, (old_mtime + 10, old_mtime + 10))
        arc2 = self.server._ensure_build_archive_unlocked(lease["build_id"], "gz")
        assert arc2 is not None
        self.assertNotEqual(arc2.stat().st_ino, old_ino)

        self.client.release(lease["run_id"], lease["lease_id"], error="remote finish rejected (HTTP 413)")
        self.svc.reap(q.Queue("deep", self.home), {})
        rec = json.loads((self.home / "runs" / lease["run_id"] / "result.json").read_text())
        self.assertEqual(rec["outcome"], "error")
        self.assertIn("HTTP 413", rec["findings"][0])

    def test_release_requeues_subqueue_item_and_preserves_exec_bit(self) -> None:
        sub_dir = self.home / "subqueues"
        sub_dir.mkdir(parents=True, exist_ok=True)
        sub = {
            "name": "abtest",
            "build": "game1-bot-b1",
            "items": [{"platform": "c64", "character": "human-warrior", "goal": "deep", "seed": 1, "step_budget": 1000}],
            "next": 0,
            "requeue": [],
            "results": [],
        }
        (sub_dir / "abtest.json").write_text(json.dumps(sub), encoding="utf-8")
        self.svc.subs = self.svc.load_subs()
        lease = self.client.claim({"node": "n-sub", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}})
        assert lease is not None
        self.client.release(lease["run_id"], lease["lease_id"])
        self.svc.reap(q.Queue("deep", self.home), self.svc.subs)
        updated = json.loads((sub_dir / "abtest.json").read_text())
        self.assertEqual(updated["requeue"], [0])
        self.assertEqual(updated["results"], [])

        # safe_extract_tar preserves executable bits (needed for cpm_runner) and mtimes (check_disk).
        import io
        arc = Path(self.td.name) / "exec.tar.gz"
        with tarfile.open(arc, "w:gz") as tf:
            info = tarfile.TarInfo("cpm_runner")
            info.mode = 0o755
            info.mtime = 1700000123
            info.size = 4
            tf.addfile(info, io.BytesIO(b"ELF!"))
        out = Path(self.td.name) / "exec-out"
        worker_api.safe_extract_tar(arc, out, fmt="gz")
        self.assertTrue((out / "cpm_runner").stat().st_mode & 0o100)
        self.assertEqual(int((out / "cpm_runner").stat().st_mtime), 1700000123)

        # x16emu "present" sentinel must fail closed for checkpoints.
        ctrl = {"x16emu": "present", "x16_block": True}
        self.assertFalse(worker_api.checkpoint_compatible("cx16", ctrl, ctrl))

        # Partial paired_roms or nonexistent rom_env disables port.
        p4_env = {"PATH": "", "PLAYTEST_PLUS4_KERNAL": str(Path(self.td.name) / "nope.bin")}
        ports, _ = worker_api.detect_capabilities(env=p4_env, only_ports=["plus4"])
        self.assertEqual(ports, [])
        c64_env = {"PATH": "/usr/bin", "PLAYTEST_KERNAL": str(Path(self.td.name) / "missing.bin")}
        c64_ports, _ = worker_api.detect_capabilities(env=c64_env, only_ports=["c64"])
        self.assertEqual(c64_ports, [])

    def test_remote_finished_without_result_records_error(self) -> None:
        self.svc.balrog.graduate("c64", "dwarf-priest", {"run": "m7-dp", "ended": 1.0})
        self.svc.balrog.save()
        lease = self.client.claim({"node": "n2", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}})
        assert lease is not None
        stage = Path(self.td.name) / "no-result-stage"
        stage.mkdir()
        (stage / "run.log").write_text("boom\n", encoding="utf-8")
        arc = Path(self.td.name) / "no-result.tar.gz"
        worker_api.pack_dir_archive(stage, arc, fmt="gz")
        code, _ = self.client.upload_file(f"/worker/finish/{lease['run_id']}?fmt=gz", arc, lease["lease_id"])
        self.assertEqual(code, 200)
        self.svc.reap(q.Queue("deep", self.home), {})
        rec = json.loads((self.home / "runs" / lease["run_id"] / "result.json").read_text())
        self.assertEqual(rec["outcome"], "error")
        self.assertTrue(rec["findings"])


    def test_remote_worker_releases_lease_on_setup_failure(self) -> None:
        self.svc.balrog.graduate("c64", "gnome-mage", {"run": "m7-gm", "ended": 1.0})
        self.svc.balrog.save()
        lease = self.client.claim({"node": "n3", "slot": 0, "ports": ["c64"], "fingerprints": {"vice": "3.10"}})
        assert lease is not None
        rw = RemoteWorker(self.server.url, self.token, "n3", Path(self.td.name) / "rw-work", 1, ports=["c64"])
        with mock.patch.object(rw, "_ensure_build", side_effect=RuntimeError("disk full")):
            ok = rw._execute_lease(0, lease)
        self.assertFalse(ok)
        self.svc.reap(q.Queue("deep", self.home), {})
        self.assertNotIn(lease["run_id"], self.svc.running)


if __name__ == "__main__":
    unittest.main()
