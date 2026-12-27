"""Unit tests for Balrog throughput upgrades: weighted scheduling, periodic
checkpoints, MAME binary FIFO + rect map cache, and fast gzip traces."""

from __future__ import annotations

import gzip
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from moria_playtest import mame, queue, recorder
from moria_playtest.ports import PORTS


class PerfUpgradesTest(unittest.TestCase):
    def test_port_rate_ewma_updates_and_clamps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            cfg = home / "queue.json"
            cfg.write_text("{}")
            svc = queue.Service(home=home, config_path=cfg)
            self.assertAlmostEqual(svc.port_rate("c64-noreu"), 5.2)
            # Too short runs ignored.
            svc.note_port_rate({"platform": "c64-noreu", "outcome": "died", "wall_s": 10.0, "steps": 5000})
            self.assertAlmostEqual(svc.port_rate("c64-noreu"), 5.2)
            # Non-gameplay outcomes ignored.
            for bad_out in ("error", "abandoned", "cancelled", "stale"):
                svc.note_port_rate({"platform": "c64-noreu", "outcome": bad_out, "wall_s": 300.0, "steps": 50})
            self.assertAlmostEqual(svc.port_rate("c64-noreu"), 5.2)
            # Valid run uses active_wall_s when paused time was recorded.
            svc.note_port_rate({
                "platform": "c64-noreu",
                "outcome": "died",
                "wall_s": 3700.0,
                "active_wall_s": 100.0,
                "steps": 10_920,
                "resumed_from": {"step": 10_000},
            })
            self.assertAlmostEqual(svc.port_rate("c64-noreu"), round(0.75 * 5.2 + 0.25 * 9.2, 2))
            # Extreme sample clamped relative to baseline (DEFAULT_PORT_STEPS_PER_S=40 -> cap 160).
            svc.port_rates["fast"] = 100.0
            svc.note_port_rate({"platform": "fast", "outcome": "reached", "wall_s": 60.0, "steps": 600_000})
            self.assertAlmostEqual(svc.port_rate("fast"), round(0.75 * 100.0 + 0.25 * 160.0, 2))
            # Contention slowdown clamped to 0.25 * baseline (c64=30.2 -> floor 7.55).
            svc.note_port_rate({"platform": "c64", "outcome": "died", "wall_s": 300.0, "steps": 300})
            self.assertAlmostEqual(svc.port_rate("c64"), round(0.75 * 30.2 + 0.25 * (0.25 * 30.2), 2))

    def test_periodic_checkpoint_wanted_name_and_promotion(self) -> None:
        # Unchanged XP within interval: not wanted.
        self.assertFalse(queue.checkpoint_wanted(35, 40, 35, 40, 1_000_000, 1_000_000, dlvl=0))
        # Step interval reached with non-regressing XP: wanted.
        self.assertTrue(queue.checkpoint_wanted(
            35, 40, 35, 40, 1_000_000, 1_000_000, dlvl=0,
            steps_since=queue.CHECKPOINT_INTERVAL_STEPS,
        ))
        # Wall interval reached with non-regressing XP: wanted.
        self.assertTrue(queue.checkpoint_wanted(
            35, 40, 35, 40, 1_000_000, 1_000_000, dlvl=0,
            wall_since_s=queue.CHECKPOINT_INTERVAL_S,
        ))
        # Regressing AC or XP: never wanted.
        self.assertFalse(queue.checkpoint_wanted(
            35, 35, 35, 40, 1_000_000, 1_000_000, dlvl=0,
            steps_since=queue.CHECKPOINT_INTERVAL_STEPS,
        ))
        self.assertFalse(queue.checkpoint_wanted(
            35, 40, 35, 40, 999_999, 1_000_000, dlvl=0,
            steps_since=queue.CHECKPOINT_INTERVAL_STEPS,
        ))
        # Non-colliding periodic name includes step when XP is unchanged (even when ac is None).
        n1 = queue.checkpoint_name(35, 35, 40, 1_000_000, last_xp=1_000_000, step=150_000)
        n2 = queue.checkpoint_name(35, 35, 40, 1_000_000, last_xp=1_000_000, step=250_000)
        self.assertNotEqual(n1, n2)
        self.assertIn("-s00150000", n1)
        self.assertIn("-s00150000", queue.checkpoint_name(35, 35, None, 1_000_000, last_xp=1_000_000, step=150_000))
        # Normal XP-gain name unchanged.
        self.assertEqual(
            queue.checkpoint_name(35, 35, 40, 1_030_000, last_xp=1_000_000, step=150_000),
            "clvl35-ac040-xp01030000",
        )
        # BalrogQueue.checkpoint promotes periodic progress with same clvl and XP.
        with tempfile.TemporaryDirectory() as tmp:
            bal = queue.Balrog(Path(tmp))
            bal.graduate("c64-noreu", "human-warrior", {"run": "g"})
            item = bal.state["items"]["c64-noreu/human-warrior"]
            item["start"] = {"run": "s0", "clvl": 35, "xp": 1_000_000, "ac": 40, "step": 100_000}
            rec = {"platform": "c64-noreu", "character": "human-warrior"}
            job = {"resume": {"run": "s0"}}
            self.assertTrue(bal.checkpoint(rec, job, {
                "run": "s1", "clvl": 35, "xp": 1_000_000, "ac": 40, "step": 200_000, "periodic": True,
            }))
            self.assertEqual(item["start"]["run"], "s1")
            # Earlier step periodic checkpoint is rejected.
            self.assertFalse(bal.checkpoint(rec, job, {
                "run": "s0b", "clvl": 35, "xp": 1_000_000, "ac": 40, "step": 150_000, "periodic": True,
            }))
            # Regressed AC periodic checkpoint is rejected.
            self.assertFalse(bal.checkpoint(rec, job, {
                "run": "s2", "clvl": 35, "xp": 1_000_000, "ac": 35, "step": 300_000, "periodic": True,
            }))
            # Consecutive same-(clvl, xp, ac) periodic promotions coalesce instead of growing start_history.
            hist_before = len(item.get("start_history", []))
            self.assertTrue(bal.checkpoint(rec, job, {
                "run": "s3", "clvl": 35, "xp": 1_000_000, "ac": 40, "step": 400_000, "periodic": True,
            }))
            self.assertEqual(item["start"]["run"], "s3")
            self.assertEqual(len(item.get("start_history", [])), hist_before)

        # balrog_checkpoint breaks ties on step even without rotate/handover.
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            cfg = home / "queue.json"
            cfg.write_text("{}")
            svc = queue.Service(home=home, config_path=cfg)
            svc.balrog.graduate("c64-noreu", "human-warrior", {"run": "g"})
            item = svc.balrog.state["items"]["c64-noreu/human-warrior"]
            item["start"] = {"run": "s0", "clvl": 35, "xp": 1_000_000, "ac": 40, "step": 100_000}
            run_id = "r-periodic"
            for st in (150_000, 250_000):
                d = home / "runs" / run_id / queue.CHECKPOINTS / f"clvl35-ac040-xp01000000-s{st:08d}"
                d.mkdir(parents=True)
                queue.write_json(d / "checkpoint.json", {
                    "clvl": 35, "xp": 1_000_000, "ac": 40, "dlvl": 0, "step": st, "periodic": True,
                })
                (d / "graduate.brain.pickle").write_bytes(b"PKL")
                (d / "save.d64").write_bytes(b"D64")
            rec = {"id": run_id, "platform": "c64-noreu", "character": "human-warrior", "outcome": "died"}
            job = {"build": "b1", "resume": {"run": "s0", "clvl": 35, "xp": 1_000_000}}
            self.assertTrue(svc.balrog_checkpoint(rec, job))
            self.assertEqual(item["start"]["step"], 250_000)

    def test_mame_binary_block_and_rect_reads_and_map_cache(self) -> None:
        proc = mock.Mock()
        proc.receive.side_effect = ["B 4", "B 6"]
        proc.receive_bytes.side_effect = [b"\x01\x02\x03\x04", b"ABCDEF"]
        mon = mame.MameMonitor(proc, PORTS["bbcmaster"])
        self.assertEqual(mon.mem_get(0x1000, 4, mon.bank("ram")), b"\x01\x02\x03\x04")
        proc.send.assert_called_with("B main 1000 4")
        self.assertEqual(mon.mem_get_rect(0x8000, 10, 2, 5, 1, 3, mon.bank("bank5")), b"ABCDEF")
        proc.send.assert_called_with("P sw45 4000 10 2 5 1 3")

        # Invalid bridge block length raises BridgeClosed rather than ValueError.
        proc_bad = mock.Mock()
        proc_bad.receive.return_value = "B nope"
        with self.assertRaises(mame.BridgeClosed):
            mame.MameMonitor(proc_bad, PORTS["bbcmaster"]).mem_get(0x1000, 4, ("main", 0))

        # MameGame delta map read splices rectangle into cached full map, and invalidates on non-local key.
        cols, rows = 40, 25
        full = bytearray(range(256)) * ((cols * rows) // 256 + 1)
        full = full[:cols * rows]
        abi = SimpleNamespace(
            hal_layout_map_cols=cols, hal_layout_map_rows=rows,
            hal_layout_viewport_w=10, hal_layout_viewport_h=8,
            MAP_BASE=0x8000, zp_view_x=0, zp_view_y=1, zp_player_x=2, zp_player_y=3, zp_player_dlvl=4,
            input_get_key=0x1000,
        )
        game = mame.MameGame(mock.Mock(), abi, Path("."), port=PORTS["atari8"])  # type: ignore[arg-type]
        zp = bytearray(256)
        zp[0], zp[1], zp[2], zp[3], zp[4] = 5, 4, 8, 6, 1
        game.last = SimpleNamespace(zp=bytes(zp), step=1)  # type: ignore[assignment]
        game.mon = mock.Mock()
        game.mon.mem_get.return_value = bytes(full)
        game.map_bank = ("main", 0)
        game.step = 1
        got1 = game.read_map()
        self.assertEqual(got1, bytes(full))
        game.mon.mem_get.assert_called_once()

        # Local move key: calls mem_get_rect, NOT full mem_get.
        game.step = 2
        game.last.step = 2
        game.keylog.append(ord("L"))
        x0, x1, y0, y1 = 0, 34, 0, 17
        rect = bytes([0xAA]) * ((x1 - x0) * (y1 - y0))
        game.mon.mem_get_rect.return_value = rect
        got2 = game.read_map()
        game.mon.mem_get.assert_called_once()  # still only 1 full read
        game.mon.mem_get_rect.assert_called_once()
        self.assertEqual(got2[6 * cols + 8], 0xAA)
        self.assertEqual(got2[24 * cols + 39], full[24 * cols + 39])

        # invalidate_map forces a full read next time.
        game.invalidate_map()
        game.step = 3
        game.last.step = 3
        game.read_map()
        self.assertEqual(game.mon.mem_get.call_count, 2)

    def test_recorder_writes_valid_gzip_and_caps_recent_deque(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            sess = recorder.SessionLog(Path(tmp), {"mode": "test"})
            log = recorder.CharacterLog(sess, 0, 42, "balrog")
            for i in range(35):
                obs = SimpleNamespace(
                    step=i, mode=SimpleNamespace(value="COMMAND"), stage="", dlvl=0,
                    pos=(1, 1), hp=100, rows=["", ""] + [""] * 22,
                )
                log.decision(obs, {"layer": "explore", "idx": i})  # type: ignore[arg-type]
            log.close()
            self.assertEqual(len(log.recent), 30)
            self.assertEqual(log.recent[0]["idx"], 5)
            lines = gzip.decompress((log.dir / "trace.jsonl.gz").read_bytes()).decode().splitlines()
            self.assertEqual(len(lines), 35)

    def test_deferred_periodic_checkpoint_rechecks_ac_when_safe(self) -> None:
        from moria_playtest import graduate, launch, session, worker
        from moria_playtest.game import Mode

        def run_case(safe_ac: int) -> list[int]:
            seen_steps: list[int] = []
            with tempfile.TemporaryDirectory() as tmp:
                run = Path(tmp) / "runs" / "r1"
                run.mkdir(parents=True)
                queue.write_json(run / "job.json", {
                    "id": "r1", "queue": "balrog", "platform": "cpm", "character": "human-warrior",
                    "goal": "balrog", "seed": 7, "step_budget": 500_000, "build": "b", "commit": "c",
                    "dirty": False, "started": 1,
                })

                def make_obs(hp: int, ac: int):
                    rows = [""] * 24
                    rows[23] = f"HP:{hp}/100  AC:{ac}"
                    return SimpleNamespace(
                        mode=Mode.COMMAND, dlvl=0, clvl=35, xp=1_000_000, hp=hp, mhp=100, rows=rows,
                    )

                fake_game = SimpleNamespace(last=make_obs(20, 40), press=lambda k: fake_game.last)
                fake_worker = mock.Mock(worker_id=0, game=fake_game)
                fake_sess = graduate.SaveSession(port=PORTS["cpm"])

                def fake_play(char):
                    char.checkpoint_clvl = 35
                    char.checkpoint_ac = 40
                    char.checkpoint_xp = 1_000_000
                    char.checkpoint_step = 0
                    char.result.steps = queue.CHECKPOINT_INTERVAL_STEPS
                    char.brain.poisoned = False
                    orig_keep = char.keep_checkpoint

                    def spy_keep(obs, *, allow_periodic: bool = True):
                        seen_steps.append(char.result.steps)
                        orig_keep(obs, allow_periodic=allow_periodic)

                    char.keep_checkpoint = spy_keep
                    char.save_checkpoint = mock.Mock()
                    try:
                        # First arrival in town at low HP defers the periodic checkpoint.
                        char.take_snapshot(make_obs(20, 40))
                        self.assertTrue(char.checkpoint_waiting)
                        # Healed in town at safe_ac: press() re-checks checkpoint_wanted().
                        fake_game.last = make_obs(100, safe_ac)
                        char.press(ord("5"))
                        self.assertFalse(char.checkpoint_waiting)
                        self.assertEqual(char.save_checkpoint.call_count, 1 if safe_ac >= 40 else 0)
                    finally:
                        char.log.close()
                    return char.result

                with (mock.patch.object(launch.Build, "shipping"),
                      mock.patch.object(launch, "check_disk"),
                      mock.patch.object(launch, "build_identity", return_value={}),
                      mock.patch.object(graduate, "prepare_media", return_value=fake_sess),
                      mock.patch.object(worker, "Worker", return_value=fake_worker),
                      mock.patch.object(session.Character, "take_snapshot"),
                      mock.patch.object(session.Character, "press", return_value=fake_game.last),
                      mock.patch.object(session.Character, "play", fake_play)):
                    queue.run_one(run)
                rec = queue.read_json(run / "result.json") or {}
                self.assertNotEqual(rec.get("outcome"), "error", rec.get("findings"))
            return seen_steps

        self.assertEqual(run_case(40), [queue.CHECKPOINT_INTERVAL_STEPS])
        self.assertEqual(run_case(35), [])


if __name__ == "__main__":
    unittest.main()
