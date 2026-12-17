import collections
import contextlib
import dataclasses
import functools
import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from moria_playtest import queue
from moria_playtest.brain import ready_level


def record(combo: str, outcome: str, steps: int = 1000, **extra) -> dict:
    return {"id": f"r-{combo}-{outcome}", "platform": "c64", "character": combo, "outcome": outcome,
            "steps": steps, "clvl": extra.pop("clvl", 5), "max_dlvl": extra.pop("max_dlvl", 3), **extra}


class QueueOrderTest(unittest.TestCase):
    """§23.4: a success goes to the back; a failure to the head, up to the
    retry cap in a row, then to the back marked struggling."""

    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.queue = queue.Queue("deep", Path(self.tmp.name))
        self.entry = self.queue.platform("c64")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def play(self, outcome: str, **extra) -> str:
        combo = self.queue.take("c64", "run")
        self.queue.finish(record(combo, outcome, **extra), retry_cap=3)
        return combo

    def test_every_combination_is_an_item(self) -> None:
        self.assertEqual(len(self.entry["items"]), 31)
        self.assertEqual(len(self.entry["order"]), 31)

    def test_success_goes_to_the_back(self) -> None:
        first = self.play("reached")
        self.assertEqual(self.entry["order"][-1], first)
        self.assertNotEqual(self.queue.head("c64"), first)
        self.assertEqual(self.entry["items"][first]["success"]["run"], f"r-{first}-reached")

    def test_failures_retry_at_the_head_then_struggle(self) -> None:
        first = self.queue.head("c64")
        for _ in range(3):
            self.assertEqual(self.play("died"), first)
            self.assertEqual(self.queue.head("c64"), first)
        self.assertEqual(self.play("died"), first)   # the fourth failure in a row
        item = self.entry["items"][first]
        self.assertTrue(item["struggling"])
        self.assertEqual(self.entry["order"][-1], first)
        self.assertEqual(item["streak"], -4)

    def test_a_struggling_item_waits_ahead_of_the_successes(self) -> None:
        succeeded = self.play("reached")                 # now last
        first = self.queue.head("c64")
        for _ in range(4):
            self.play("died")
        order = self.entry["order"]
        self.assertTrue(self.entry["items"][first]["struggling"])
        self.assertEqual(order.index(first), order.index(succeeded) - 1)

    def test_open_items_get_parallel_runs_once_the_head_has_succeeded(self) -> None:
        import collections
        items = self.entry["items"]
        for combo in list(items)[:-1]:                   # all but one have succeeded
            items[combo]["success"] = {"run": "r"}
        open_ = list(items)[-1]
        self.entry["order"] = [c for c in self.entry["order"] if c != open_]
        self.queue.take("c64", "primary") if self.queue.head("c64") == open_ else None
        playing = collections.Counter({open_: 1})
        self.assertEqual(self.queue.parallel_pick("c64", playing, 3), open_)
        self.assertIsNone(self.queue.parallel_pick("c64", collections.Counter({open_: 3}), 3))   # the cap
        items[open_]["in_flight"] = "primary"
        order = list(self.entry["order"])
        self.queue.finish(record(open_, "reached"), retry_cap=3, parallel=True)
        self.assertEqual((items[open_]["runs"], items[open_]["in_flight"]), (1, "primary"))
        self.assertIsNotNone(items[open_]["success"])
        self.assertEqual(self.entry["order"], order)      # its place is its own run's

    def test_no_parallel_run_while_an_open_item_waits(self) -> None:
        import collections
        self.assertIsNone(self.queue.parallel_pick("c64", collections.Counter(), 3))

    def test_a_success_clears_struggling(self) -> None:
        first = self.queue.head("c64")
        for _ in range(4):
            self.play("budget")
        self.entry["order"].remove(first)
        self.entry["order"].insert(0, first)
        self.play("reached")
        self.assertFalse(self.entry["items"][first]["struggling"])
        self.assertEqual(self.entry["items"][first]["streak"], 1)

    def test_uncounted_outcomes_go_back_to_the_head_unchanged(self) -> None:
        first = self.queue.head("c64")
        for outcome in ("stale", "abandoned", "cancelled"):
            self.assertEqual(self.play(outcome), first)
            self.assertEqual(self.queue.head("c64"), first)
        self.assertEqual(self.entry["items"][first]["runs"], 0)

    def test_budget_is_three_times_the_slowest_success(self) -> None:
        config = dict(queue.DEFAULTS)
        self.assertEqual(self.queue.budget(config), 2_000_000)
        self.play("reached", steps=400_000)
        self.play("reached", steps=250_000)
        self.assertEqual(self.queue.budget(config), 1_200_000)

    def test_budget_has_a_floor(self) -> None:
        config = dict(queue.DEFAULTS)
        self.play("reached", steps=167_476)
        self.assertEqual(self.queue.budget(config), 750_000)   # not 502,428

    def test_the_cycle_counts_every_item_once(self) -> None:
        for _ in range(31):
            self.play("reached")
        self.assertEqual(self.entry["cycle"], 2)
        self.assertEqual(self.entry["cycle_done"], [])

    def test_best_keeps_the_deepest_run(self) -> None:
        first = self.queue.head("c64")
        self.play("died", max_dlvl=12, clvl=14, milestones={"dl5": 1, "dl10": 2, "clvl10": 3})
        self.play("died", max_dlvl=6, clvl=20)
        best = self.entry["items"][first]["best"]
        self.assertEqual((best["max_dlvl"], best["clvl"]), (12, 14))
        self.assertEqual(best["deepest"], "clvl10 dl10")


class VictoryKeptTest(unittest.TestCase):
    def test_a_wins_crown_screen_is_kept_in_victories(self) -> None:
        """Maintainer, 2026-11-14: the wins were looked for in var/moria8/
        victories, which held only the first two, copied by hand; every
        capture stayed in its run's worker directory. A won run's crown
        screen ("really the one i want captured") is kept there as
        <date>-<platform>-<character>.png; nothing for a run that did not
        win or has no capture."""
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run_dir = home / "runs" / "20261114-120510-balrog-c64-half-elf-paladin-450219427"
            victory = run_dir / "w10" / "victory"
            victory.mkdir(parents=True)
            for n, text in enumerate(("You have won! Shift+Q to claim victory.", "          Veni, Vidi, Vici!",
                                      "   * Total Winner *", "")):
                (victory / f"{n:02d}.txt").write_text(text + "\n")
                (victory / f"{n:02d}.png").write_bytes(bytes([n]) * 8)
            record = {"outcome": "reached", "platform": "c64", "character": "half-elf-paladin"}
            kept = queue.keep_victory(run_dir, home, record)
            self.assertIsNotNone(kept)
            assert kept is not None
            self.assertEqual(kept.parent, home / "victories")
            self.assertTrue(kept.name.endswith("-c64-half-elf-paladin.png"))
            self.assertEqual(kept.read_bytes(), bytes([1]) * 8)            # the crown, not Total Winner
            self.assertIsNone(queue.keep_victory(run_dir, home, {**record, "outcome": "died"}))
            self.assertIsNone(queue.keep_victory(home / "runs" / "none", home, record))


class KeepFightTest(unittest.TestCase):
    def test_a_balrog_battle_becomes_an_animated_gif(self) -> None:
        """Maintainer, 2026-11-24: the battle's pictures (session.record_fight)
        as one animated GIF in balrog-fights, <date>-<platform>-<character>-
        <outcome>.gif, the last screen held; nothing for a run with none."""
        from PIL import Image
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run_dir = home / "runs" / "20261124-150000-balrog-c64-human-mage-1"
            frames = run_dir / "w13" / "balrog_fight"
            frames.mkdir(parents=True)
            for n, colour in enumerate(("red", "green", "blue")):
                Image.new("RGB", (8, 8), colour).save(frames / f"{n:05d}.png")
            record = {"outcome": "reached", "platform": "c64", "character": "human-mage"}
            kept = queue.keep_fight(run_dir, home, record)
            assert kept is not None
            self.assertEqual(kept.parent, home / "balrog-fights")
            self.assertTrue(kept.name.endswith("-c64-human-mage-reached.gif"))
            with Image.open(kept) as gif:
                self.assertEqual(gif.n_frames, 3)
                gif.seek(2)
                self.assertEqual(gif.info["duration"], queue.FIGHT_LAST_MS)
            self.assertIsNone(queue.keep_fight(home / "runs" / "none", home, record))

    def test_reached_fight_appends_crown_and_winner_screens(self) -> None:
        from PIL import Image
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run_dir = home / "runs" / "20261124-150100-balrog-c64-half-elf-priest-2"
            frames = run_dir / "w13" / "balrog_fight"
            victory = run_dir / "w13" / "victory"
            frames.mkdir(parents=True)
            victory.mkdir(parents=True)
            for n, colour in enumerate(("red", "green")):
                Image.new("RGB", (8, 8), colour).save(frames / f"{n:05d}.png")
            screens = [
                ("00", "You feel yourself yanked away!", (0, 0, 0)),
                ("01", "Veni, Vidi, Vici!", (255, 215, 0)),
                ("02", "* Total Winner *", (255, 255, 255)),
                ("03", "The Dungeons of Moria", (100, 100, 100)),
            ]
            for stem, text, colour in screens:
                (victory / f"{stem}.txt").write_text(text + "\n")
                Image.new("RGB", (8, 8), colour).save(victory / f"{stem}.png")

            reached = queue.keep_fight(
                run_dir, home, {"outcome": "reached", "platform": "c64", "character": "half-elf-priest"})
            assert reached is not None
            with Image.open(reached) as gif:
                self.assertEqual(gif.n_frames, 4)
                durs = []
                for idx in range(gif.n_frames):
                    gif.seek(idx)
                    durs.append(gif.info["duration"])
                self.assertEqual(durs, [queue.FIGHT_FRAME_MS, queue.FIGHT_FRAME_MS, queue.FIGHT_LAST_MS, queue.FIGHT_LAST_MS])
                gif.seek(2)
                self.assertEqual(gif.convert("RGB").getpixel((0, 0)), (255, 215, 0))
                gif.seek(3)
                self.assertEqual(gif.convert("RGB").getpixel((0, 0)), (255, 255, 255))

            died = queue.keep_fight(
                run_dir, home, {"outcome": "died", "platform": "c64", "character": "half-elf-priest"})
            assert died is not None
            with Image.open(died) as gif:
                self.assertEqual(gif.n_frames, 2)


class ScheduleTest(unittest.TestCase):
    """§23.5: subqueues borrow workers; the main queue keeps its minimum,
    pausing its newest runs rather than losing them."""

    def service(self, workers: int) -> queue.Service:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        home = Path(tmp.name)
        config = home / "queue.json"
        config.write_text(json.dumps({"workers": workers}))
        service = queue.Service(home, config)
        service.build_id = "b1"
        started = []

        def start(job):
            job["slot"], job["pid"], job["paused"] = len(service.running), 0, False
            job["started"] = len(started)
            started.append(job)
            service.running[job["id"]] = job

        service.start = start   # type: ignore[method-assign]
        service.pause = lambda run_id, paused: service.running[run_id].update(paused=paused)   # type: ignore[method-assign]
        return service

    def test_main_characters_limit_the_main_queue(self) -> None:
        """2026-11-05: after M7 the main queue plays only the combinations
        the Balrog queue has no start for, one run each."""
        service = self.service(4)
        service.config["main_characters"] = ["human-warrior", "elf-warrior"]
        q = queue.Queue("deep", service.home)
        entry = q.platform("c64")
        for combo in entry["items"]:
            entry["items"][combo]["success"] = {"run": "m7"}   # M7 met: no parallel runs
        service.schedule(q, {})
        self.assertEqual(sorted(j["character"] for j in service.running.values()), ["elf-warrior", "human-warrior"])
        self.assertEqual(entry["order"], [c for c in queue.combos("c64")
                                          if c not in ("human-warrior", "elf-warrior")])   # the others keep their places

    def test_the_build_queue_plays_one_run_per_port(self) -> None:
        """2026-11-05: one run per port in build_platforms, of the build
        queue's own build, out of the total; the main queue keeps the rest."""
        service = self.service(6)
        service.config.update(build_platforms=["c64", "atari8", "apple2"], build_goal="clvl10")
        service.ci_build = "head1"
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        build = [j for j in service.running.values() if j["queue"] == "build"]
        self.assertEqual(sorted(j["platform"] for j in build), ["apple2", "atari8", "c64"])
        self.assertTrue(all(j["build"] == "head1" and j["goal"] == "clvl10" for j in build))
        # 2026-11-16: the default tactics, as the Balrog queue plays them; the
        # clvl10 goal itself (the pre-commit gate's) has none.
        from moria_playtest.goals import DEFAULT_TACTICS, GOALS, apply_variant
        self.assertTrue(all(apply_variant(GOALS["clvl10"], j["variant"]).tactics == DEFAULT_TACTICS for j in build))
        self.assertEqual(GOALS["clvl10"].tactics, frozenset())
        self.assertEqual({j["character"] for j in build}, {queue.combos("c64")[0]})
        by_port = {j["platform"]: j["step_budget"] for j in build}
        self.assertEqual(by_port["c64"], 100_000)
        self.assertEqual(by_port["apple2"], round(100_000 * queue.PORTS["apple2"].map_scale))   # 80-column map
        self.assertEqual(sum(j["queue"] == "main" for j in service.running.values()), 3)
        service.schedule(q, {})   # one each: nothing more starts
        self.assertEqual(sum(j["queue"] == "build" for j in service.running.values()), 3)

    def test_a_commit_of_bot_or_docs_alone_keeps_the_build_queue_on_its_build(self) -> None:
        """Maintainer, 2026-11-19: "commiting playtest bot changes should NOT
        restart the build queue. the build queue is for the game itself." A
        new HEAD whose changes since the build's commit are all under
        playtest/ or docs/, or top-level Markdown, is built (the Balrog queue
        plays the newest bot) but each port's coverage goes on where it was;
        one that touches anything else starts the coverage again."""
        service = self.service(4)
        service.config.update(build_platforms=["c64"], fetch_every_s=0)
        service.ci_build = "b1"
        service.last_ci = 0
        changed = {"files": ""}

        def fake_git(*args: str, **_: object) -> str:
            if args[:2] == ("rev-parse", "HEAD"):
                return "new"
            if args[0] == "diff":
                return changed["files"]
            raise AssertionError(args)

        meta = {"commit": "old", "platforms": ["c64"]}
        entry = service.buildq.coverage("c64", "b1")
        entry["next"] = 7
        with mock.patch.object(queue, "git", fake_git), \
                mock.patch.object(queue, "build_meta", return_value=meta), \
                mock.patch.object(queue, "snapshot_build", side_effect=["b2", "b3"]):
            changed["files"] = "playtest/moria_playtest/brain.py\nplaytest/tests/test_m1.py\ndocs/FEATURE_MAP.md\nAGENTS.md"
            service.refresh_ci()
            self.assertEqual(service.ci_build, "b2")
            self.assertEqual(service.buildq.take("c64", "b2"), queue.combos("c64")[7])   # goes on
            self.assertEqual(service.buildq.platform("c64")["cycle"], 1)
            changed["files"] = "playtest/moria_playtest/brain.py\ncore/6502/turn.s"
            service.last_ci = 0
            service.refresh_ci()
            self.assertEqual(service.ci_build, "b3")
            self.assertEqual(service.buildq.take("c64", "b3"), queue.combos("c64")[0])   # starts again

    def test_adding_a_target_with_a_new_bot_preserves_same_game_smoke(self) -> None:
        service = self.service(4)
        service.config.update(build_platforms=["c128", "c128-vdc64k"], fetch_every_s=0)
        service.ci_build = "game-bot-old"
        service.last_ci = 0
        entry = service.buildq.coverage("c128", service.ci_build)
        entry["next"] = 7
        entry["smoke"] = {"human-warrior": {"run": "r", "outcome": "reached", "build": service.ci_build}}
        with mock.patch.object(queue, "git", return_value="same-commit"), \
                mock.patch.object(queue, "build_meta", return_value={"commit": "same-commit", "platforms": ["c128"]}), \
                mock.patch.object(queue, "snapshot_build", return_value="game"), \
                mock.patch.object(queue, "with_bot", return_value="game-bot-new"):
            service.refresh_ci()
        status = service.buildq.smoke_status(service.ci_build, service.config["build_platforms"])
        self.assertTrue(status["targets"]["c128"]["ready"])
        self.assertFalse(status["targets"]["c128-vdc64k"]["ready"])
        self.assertEqual(service.buildq.platform("c128")["next"], 7)
        self.assertEqual(service.buildq.remaining("c128-vdc64k", service.ci_build), 31)

    def test_build_per_port_plays_that_many_runs_of_each_port(self) -> None:
        """Maintainer, 2026-11-18: idle cores; ``build_per_port`` runs of each
        port at once, each a different combination, never more than are
        left of the build's coverage."""
        service = self.service(8)
        service.config.update(build_platforms=["c64", "atari8"], build_goal="clvl10", build_per_port=2)
        service.ci_build = "head1"
        q = queue.Queue("deep", service.home)
        service.schedule(q, {})
        build = [j for j in service.running.values() if j["queue"] == "build"]
        self.assertEqual(sorted(j["platform"] for j in build), ["atari8", "atari8", "c64", "c64"])
        c64 = [j["character"] for j in build if j["platform"] == "c64"]
        self.assertEqual(c64, queue.combos("c64")[:2])                    # two different combinations
        service.schedule(q, {})                                           # two each: nothing more starts
        self.assertEqual(sum(j["queue"] == "build" for j in service.running.values()), 4)
        entry = service.buildq.platform("c64")
        entry["next"] = len(queue.combos("c64")) - 1                      # one combination left
        for run_id in [r for r, j in service.running.items() if j["platform"] == "c64"]:
            del service.running[run_id]
        service.schedule(q, {})
        self.assertEqual(sum(j["platform"] == "c64" and j["queue"] == "build"
                             for j in service.running.values()), 1)       # not two

    def test_build_workers_go_to_the_ports_still_covering(self) -> None:
        """Maintainer, 2026-11-18: the disk ports cover a build several times
        slower; ``build_workers`` build slots in all: one to each port still
        covering, the rest to the port with the most combinations left per
        run it plays, none past what it has left."""
        service = self.service(10)
        service.config.update(build_platforms=["c64", "atari8", "apple2"], build_goal="clvl10",
                              build_workers=6, build_per_port=1)
        service.ci_build = "head1"
        for name, left in (("atari8", 0), ("apple2", 1)):
            entry = service.buildq.coverage(name, "head1")
            entry["next"] = len(queue.combos(name)) - left
        q = queue.Queue("deep", service.home)
        service.schedule(q, {})
        build = collections.Counter(j["platform"] for j in service.running.values() if j["queue"] == "build")
        self.assertEqual(build, {"c64": 5, "apple2": 1})       # atari8 is covered; apple2 has one left
        c64 = [j["character"] for j in service.running.values() if j["platform"] == "c64"]
        self.assertEqual(len(set(c64)), 5)
        service.schedule(q, {})                                 # the pool is full: nothing more starts
        self.assertEqual(sum(j["queue"] == "build" for j in service.running.values()), 6)

    def test_the_build_queue_plays_beside_a_focus(self) -> None:
        """Maintainer, 2026-11-08: the build queue "ready to test each
        platform" while the Balrog queue focuses on one character; a focus
        stopped every build run and started none."""
        service = self.service(4)
        service.config.update(build_platforms=["c64", "atari8"], build_goal="clvl10",
                              balrog_characters=["half-troll-priest"], platforms=["c128"])
        service.ci_build = "head1"
        q = queue.Queue("deep", service.home)
        q.platform("c128")
        service.schedule(q, {})
        build = [j for j in service.running.values() if j["queue"] == "build"]
        self.assertEqual(sorted(j["platform"] for j in build), ["atari8", "c64"])
        self.assertFalse(any(j["queue"] == "main" for j in service.running.values()))   # the focus's workers
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        service.schedule(q, {})
        self.assertEqual(stopped, [])

    def test_a_restart_ends_the_balrog_runs_on_older_builds(self) -> None:
        """2026-11-09: old bots stuck on full packs played out their budgets
        while the maintainer stopped them by hand a few at a time."""
        service = self.service(4)
        service.build_id = "new"
        service.running = {r: {"queue": q, "build": b} for r, q, b in
                           (("a", "balrog", "old"), ("b", "balrog", "new"), ("c", "main", "old"), ("d", "balrog", "older"))}
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        service.restart_balrog()
        self.assertEqual(stopped, [])                                     # not asked
        (service.home / "restart-balrog").touch()
        (service.home / "rebuild").touch()
        service.restart_balrog()
        self.assertEqual(stopped, [])                                     # the new snapshot not built yet
        (service.home / "rebuild").unlink()
        service.restart_balrog()
        self.assertEqual(stopped, ["a", "d"])
        self.assertFalse((service.home / "restart-balrog").exists())      # once

    def test_stale_and_disabled_build_runs_are_stopped(self) -> None:
        """2026-11-28: 14 cpm-c128 runs from earlier commits pinned all build
        workers and blocked newer game builds; disabled ports and superseded
        game builds end, while same-game bot/doc updates keep playing."""
        service = self.service(6)
        service.config.update(build_platforms=["c64", "c128"])
        service.ci_build = "newgame-bot-b2"
        service.ci_state = {"playing": {"commit": "c_new"}}
        service.running = {
            "dis": {"queue": "build", "platform": "cpm-c128", "build": "newgame-bot-b2", "commit": "c_new"},
            "old_game": {"queue": "build", "platform": "c128", "build": "oldgame-bot-b1", "commit": "c_old"},
            "same_game_bot": {"queue": "build", "platform": "c64", "build": "newgame-bot-b1", "commit": "c_new"},
            "doc_only": {"queue": "build", "platform": "c128", "build": "docgame-bot-b1", "commit": "c_docs"},
            "balrog_old": {"queue": "balrog", "platform": "cpm-c128", "build": "oldgame-bot-b1", "commit": "c_old"},
        }
        stopped: list[str] = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        with mock.patch.object(queue, "game_changed", side_effect=lambda old, new: old == "c_old"):
            service.stop_stale_build()
        self.assertEqual(stopped, ["dis", "old_game"])

    def test_stop_balrog_ends_only_the_named_characters_live_runs(self) -> None:
        """2026-11-13: a combination that had won twice played on in six slots."""
        service = self.service(4)
        service.running = {r: {"queue": q, "platform": "c64", "character": c, **x} for r, q, c, x in
                           (("a", "balrog", "half-troll-priest", {}), ("b", "balrog", "dwarf-priest", {}),
                            ("c", "main", "half-troll-priest", {}), ("d", "balrog", "half-troll-priest", {"cancelled": True}),
                            ("e", "balrog", "half-troll-priest", {}))}
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        service.stop_balrog()
        self.assertEqual(stopped, [])                                     # not asked
        queue.write_json(service.home / "stop-balrog", ["c64/half-troll-priest"])
        service.stop_balrog()
        self.assertEqual(stopped, ["a", "e"])                             # the Balrog queue's, not yet cancelled
        self.assertFalse((service.home / "stop-balrog").exists())         # once

    def test_a_drained_balrog_run_starts_again_from_its_checkpoint(self) -> None:
        """Maintainer, 2026-11-23: "just kill it and reload from snapshot so we
        aren't wasting time with it": a clvl 40 Half-Elf Priest played on at
        5.24M of its checkpoint's 6.63M. A run DRAIN_RESTART below the
        checkpoint it started from ends; a stale status, a run with no
        checkpoint and one drained a little play on."""
        service = self.service(4)
        service.running = {r: {"queue": "balrog", "platform": "c64", "character": c, "started": 100.0, **x}
                           for r, c, x in (("drained", "half-elf-priest", {"resume": {"xp": 6_632_203}}),
                                           ("little", "elf-priest", {"resume": {"xp": 8_704_512}}),
                                           ("stale", "human-mage", {"resume": {"xp": 3_524_182}}),
                                           ("fresh", "gnome-mage", {}))}
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        service.save_running = lambda: None   # type: ignore[method-assign]
        for run_id, xp, updated in (("drained", 5_243_205, 200.0), ("little", 8_600_000, 200.0),
                                    ("stale", 1_000_000, 50.0), ("fresh", 10, 200.0)):
            queue.write_json(service.home / "runs" / run_id / "status-w1.json", {"xp": xp, "updated": updated})
        service.drained_restart()                                         # each run's first experience seen
        self.assertEqual(stopped, [])
        self.assertEqual(service.running["drained"]["first_xp"], 5_243_205)
        # A checkpoint saved drained (an Elf Ranger's 710,154 of its record's
        # 800,130) plays on from where it loaded: no restart loop.
        queue.write_json(service.home / "runs" / "drained" / "status-w1.json", {"xp": 5_250_000, "updated": 300.0})
        service.drained_restart()
        self.assertEqual(stopped, [])
        queue.write_json(service.home / "runs" / "drained" / "status-w1.json", {"xp": 4_700_000, "updated": 400.0})
        service.drained_restart()                                         # drained again, 10% below that
        self.assertEqual(stopped, ["drained"])
        # Twice an hour at most: Warriors drained again within 7 minutes of
        # each restart restarted four times an hour (C64 Balrog, 2026-11-23).
        service.drain_restarts["half-elf-priest"].append(time.time())
        service.running["drained"].pop("cancelled", None)
        service.drained_restart()
        self.assertEqual(stopped, ["drained"])                            # a third this hour: plays on

    def test_drain_restart_waits_for_an_active_balrog_battle_to_end(self) -> None:
        service = self.service(4)
        service.running = {r: {"queue": "balrog", "platform": "c64", "character": c,
                               "started": 100.0, "resume": {"xp": 6_015_232}, "first_xp": 6_015_232}
                           for r, c in (("fight", "half-elf-rogue"), ("training", "dwarf-priest"),
                                        ("town", "half-elf-warrior"))}
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        service.save_running = lambda: None   # type: ignore[method-assign]
        status = {"xp": 5_116_953, "updated": 200.0, "clvl": 39, "dlvl": 50,
                  "hp": 391, "balrog_fight": True}
        queue.write_json(service.home / "runs/fight/status-w1.json", status)
        queue.write_json(service.home / "runs/training/status-w1.json", {**status, "balrog_fight": False})
        queue.write_json(service.home / "runs/town/status-w1.json", {**status, "dlvl": 0})
        service.drained_restart()
        self.assertEqual(stopped, ["training", "town"])
        self.assertNotIn("half-elf-rogue", service.drain_restarts)

        # A lost/escaped Balrog no longer exempts the run from its drain limit.
        queue.write_json(service.home / "runs/fight/status-w1.json", {**status, "balrog_fight": False})
        service.drained_restart()
        self.assertIn("fight", stopped)

    def test_a_subqueue_plays_beside_a_focus(self) -> None:
        """2026-11-10: an A/B subqueue's 64 games were all stopped within five
        seconds by the Balrog focus; only the main queue's runs and other
        characters' Balrog games give their workers to it."""
        service = self.service(4)
        service.config.update(balrog_characters=["half-troll-priest"], platforms=["c128"])
        service.running = {r: {"queue": q, "character": c, "platform": "c64", "paused": False, "started": 1.0}
                           for r, q, c in (("m", "main", "elf-mage"), ("ab", "early-cures", "elf-mage"),
                                           ("b1", "balrog", "half-troll-priest"), ("b2", "balrog", "elf-priest"),
                                           ("bq", "build", "elf-mage"))}
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        q = queue.Queue("deep", service.home)
        q.platform("c128")
        service.schedule(q, {})
        self.assertEqual(sorted(stopped), ["b2", "m"])

    def test_a_port_that_covered_its_build_waits_for_the_next(self) -> None:
        service = self.service(6)
        service.config.update(build_platforms=["c64", "atari8"], build_goal="clvl10")
        service.ci_build = "head1"
        entry = service.buildq.coverage("c64", "head1")
        entry["next"] = len(queue.combos("c64"))                         # every combination played on head1
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        self.assertEqual([j["platform"] for j in service.running.values() if j["queue"] == "build"], ["atari8"])
        service.ci_build = "head2"                                       # the next build: covered again
        service.schedule(q, {})
        self.assertEqual(sorted(j["platform"] for j in service.running.values() if j["queue"] == "build"),
                         ["atari8", "c64"])

    def test_no_build_queue_run_without_its_build(self) -> None:
        service = self.service(3)
        service.config["build_platforms"] = ["c64"]
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        self.assertFalse(any(j["queue"] == "build" for j in service.running.values()))

    def sub(self, count: int) -> dict:
        items = [{"goal": "clvl5", "character": "human-mage", "platform": "c64", "seed": n, "step_budget": 10}
                 for n in range(count)]
        return {"name": "ab", "build": "b1", "items": items, "next": 0, "results": []}

    def test_the_main_queue_fills_every_worker(self) -> None:
        service = self.service(4)
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        self.assertEqual(len(service.running), 4)
        self.assertEqual(len({j["character"] for j in service.running.values()}), 4)

    def test_a_subqueue_pauses_main_runs_down_to_the_minimum(self) -> None:
        service = self.service(4)
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        subs = {"ab": self.sub(10)}
        service.schedule(q, subs)
        main = [j for j in service.running.values() if j["queue"] == "main"]
        self.assertEqual(sum(not j["paused"] for j in main), 1)
        self.assertEqual(len(main), 4)   # paused, not stopped
        self.assertEqual(sum(j["queue"] == "ab" for j in service.running.values()), 3)
        # The subqueue drains: the paused runs resume before new ones start.
        for run_id in [r for r, j in service.running.items() if j["queue"] == "ab"]:
            del service.running[run_id]
        subs["ab"]["next"] = 10
        service.schedule(q, subs)
        self.assertEqual(sum(not j["paused"] for j in service.running.values()), 4)
        self.assertEqual(len(service.running), 4)

    def test_paused_config_pauses_everything(self) -> None:
        service = self.service(2)
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        service.config["paused"] = True
        service.schedule(q, {})
        self.assertTrue(all(j["paused"] for j in service.running.values()))


class BuildQueueTest(unittest.TestCase):
    """The build queue plays every combination in table order whatever the
    outcome, once per build, then waits for the next build; a run that did
    not count plays again first."""

    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.buildq = queue.BuildQueue(self.home)

    def test_covers_each_build_once_in_table_order(self) -> None:
        """Maintainer, 2026-11-08: "it should just be after coverage is
        complete, until the next build"."""
        order = queue.combos("bbcmaster")
        taken = [self.buildq.take("bbcmaster", "b1") for _ in range(len(order) + 2)]
        self.assertEqual(taken, order + [None, None])                    # covered: nothing more on b1
        self.assertFalse(self.buildq.pending("bbcmaster", "b1"))
        self.assertTrue(self.buildq.pending("bbcmaster", "b2"))
        self.assertEqual(self.buildq.take("bbcmaster", "b2"), order[0])   # a new build starts again
        self.assertEqual(self.buildq.platform("bbcmaster")["cycle"], 2)

    def test_two_runs_that_did_not_count_are_both_played_again(self) -> None:
        """With two runs of a port at once (build_per_port), two that did not
        count (stale, cancelled) are both played again, not the last only."""
        order = queue.combos("bbcmaster")
        first, second = self.buildq.take("bbcmaster", "b1"), self.buildq.take("bbcmaster", "b1")
        for combo in (first, second):
            self.buildq.finish({"platform": "bbcmaster", "character": combo, "outcome": "cancelled", "build": "b1"})
        self.assertEqual([self.buildq.take("bbcmaster", "b1") for _ in range(3)], [first, second, order[2]])
        self.buildq.platform("bbcmaster")["retry"] = order[5]             # a state from before: one name
        self.assertEqual(self.buildq.take("bbcmaster", "b1"), order[5])

    def test_an_older_builds_abandoned_run_is_not_retried(self) -> None:
        first = self.buildq.take("c64", "b1")
        self.buildq.take("c64", "b2")
        self.buildq.finish({**record(first, "abandoned"), "build": "b1"})
        self.assertNotEqual(self.buildq.take("c64", "b2"), first)

    def test_a_death_moves_on_and_an_abandoned_run_plays_again(self) -> None:
        first = self.buildq.take("c64")
        self.buildq.finish({**record(first, "died", clvl=7), "commit": "abc"})
        second = self.buildq.take("c64")
        self.assertNotEqual(second, first)
        self.buildq.finish(record(second, "abandoned"))
        self.assertEqual(self.buildq.take("c64"), second)
        item = self.buildq.platform("c64")["items"][first]
        self.assertEqual((item["runs"], item["reached"], item["best"]["clvl"], item["last"]["commit"]),
                         (1, 0, 7, "abc"))
        self.assertEqual(self.buildq.platform("c64")["items"][second]["runs"], 0)

    def test_its_runs_move_nothing_in_the_main_queue(self) -> None:
        service = queue.Service(self.home, self.home / "queue.json")
        q = queue.Queue("deep", self.home)
        q.platform("c64")
        before = json.dumps(q.state, sort_keys=True)
        combo = service.buildq.take("c64")
        run_dir = self.home / "runs" / "b1"
        queue.write_json(run_dir / "result.json", {**record(combo, "reached", clvl=10), "id": "b1", "queue": "build",
                                                    "goal": "deep"})
        service.running["b1"] = {"id": "b1", "queue": "build", "platform": "c64", "character": combo,
                                 "goal": "deep", "pid": 0, "started": 0}
        service.reap(q, {})
        self.assertEqual(json.dumps(q.state, sort_keys=True), before)
        self.assertEqual(queue.BuildQueue(self.home).platform("c64")["items"][combo]["reached"], 1)
        # It reached the bar: its combination joins the Balrog queue (maintainer, 2026-11-15).
        self.assertEqual(list(queue.Balrog(self.home).state["items"]), [f"c64/{combo}"])

    def test_carry_accepts_inflight_finished_and_abandoned_runs_from_carried_build(self) -> None:
        order = queue.combos("c64")
        c0, c1, c2 = (self.buildq.take("c64", "b1") for _ in range(3))
        self.assertEqual([c0, c1, c2], order[:3])
        # Failed c2 and c0 on b1 are set to retrying, then bot/docs carry moves active build to b2 -> b3.
        self.buildq.finish({"id": "r-err", "platform": "c64", "character": c2, "outcome": "error", "build": "b1", "clvl": 1})
        self.buildq.finish({"id": "r-err0", "platform": "c64", "character": c0, "outcome": "finding", "build": "b1", "clvl": 1})
        self.buildq.retry_smoke("c64", "b1")
        self.buildq.carry("b1", "b2")
        self.buildq.carry("b2", "b3")
        # Carried retry finishing died clears "retrying"; carried reached marks ready; abandoned retries under b3.
        self.buildq.finish({"id": "r0d", "platform": "c64", "character": c0, "outcome": "died", "build": "b1", "clvl": 3})
        self.assertEqual(self.buildq.platform("c64")["smoke"][c0]["outcome"], "died")
        self.buildq.finish({"id": "r0", "platform": "c64", "character": c2, "outcome": "reached", "build": "b1", "clvl": 10})
        self.buildq.finish({"id": "r1", "platform": "c64", "character": c1, "outcome": "abandoned", "build": "b1"})
        self.assertTrue(self.buildq.smoke_status("b3", ["c64"])["ready"])
        self.assertEqual([self.buildq.take("c64", "b3"), self.buildq.take("c64", "b3"), self.buildq.take("c64", "b3")],
                         [c2, c0, c1])
        # Late carried death must not overwrite a newer b3 reached, while finding/error still records.
        self.buildq.finish({"id": "r2", "platform": "c64", "character": c1, "outcome": "reached", "build": "b3", "clvl": 10})
        self.buildq.finish({"id": "r3", "platform": "c64", "character": c1, "outcome": "died", "build": "b1", "clvl": 3})
        self.assertEqual(self.buildq.platform("c64")["smoke"][c1]["outcome"], "reached")
        self.buildq.finish({"id": "r4", "platform": "c64", "character": c1, "outcome": "finding", "build": "b1", "clvl": 2})
        self.assertEqual(self.buildq.platform("c64")["smoke"][c1]["outcome"], "finding")
        # A genuine new game build clears carried provenance.
        self.buildq.take("c64", "b4")
        self.assertEqual(self.buildq.platform("c64")["carried"], [])

    def test_smoke_exhausted_without_reached_requeues_and_subset_ports_do_not_keyerror(self) -> None:
        service = queue.Service(self.home, self.home / "queue.json")
        service.ci_build = "g1-bot-t1"
        service.config.update(
            build_platforms=["c64", "plus4"],
            qualification_platforms=["c64"],
            qualification_enabled=True,
            build_workers=2,
        )
        # Subsetting qualification_platforms vs build_platforms must not raise KeyError for "plus4".
        self.assertEqual(service.build_ready(service.config), ["c64", "c64"])
        order = queue.combos("c64")
        for _ in range(len(order)):
            combo = service.buildq.take("c64", service.ci_build)
            assert combo is not None
            service.buildq.finish({"id": f"r-{combo}", "platform": "c64", "character": combo,
                                 "outcome": "died", "build": service.ci_build, "clvl": 4})
        # Still in-flight run prevents duplicate requeue on c64; remaining 1 worker goes to plus4.
        service.running["inflight"] = {"id": "inflight", "queue": "build", "platform": "c64",
                                       "character": order[0], "goal": "clvl10", "pid": 0, "started": 0}
        self.assertEqual(service.build_ready(service.config), ["plus4"])
        service.running.clear()
        # Once idle with 0 reached, c64 retries up to UNREACHED_SMOKE_RETRY_CAP times, then escalates once.
        for idx in range(service.buildq.UNREACHED_SMOKE_RETRY_CAP):
            ready = service.build_ready(service.config)
            self.assertEqual(ready[0], "c64")
            retried = service.buildq.take("c64", service.ci_build)
            self.assertEqual(retried, order[idx])
            service.buildq.finish({"id": f"r-retry-{idx}", "platform": "c64", "character": order[idx],
                                   "outcome": "died", "build": service.ci_build, "clvl": 4})
        self.assertEqual(service.build_ready(service.config), ["plus4", "plus4"])
        self.assertTrue(any("Needs you: smoke c64: 0 reached" in line for line in service.log_lines))
        self.assertTrue(service.buildq.smoke_status(service.ci_build, ["c64"])["targets"]["c64"]["exhausted"])
        # Manual retry_smoke or carried bot update resets exhaustion cleanly.
        service.buildq.retry_smoke("c64", service.ci_build)
        self.assertEqual(service.build_ready(service.config)[0], "c64")
        self.assertEqual(service.buildq.take("c64", service.ci_build), order[0])
        service.buildq.finish({"id": "r-manual", "platform": "c64", "character": order[0],
                               "outcome": "died", "build": service.ci_build, "clvl": 4})
        service.buildq.carry(service.ci_build, "g1-bot-t2")
        service.ci_build = "g1-bot-t2"
        self.assertEqual(service.build_ready(service.config)[0], "c64")
        self.assertEqual(service.buildq.take("c64", service.ci_build), order[0])
        # A finding must block rather than requeue, and must not outrank clean unready smoke ports.
        service.buildq.finish({"id": "r-find", "platform": "c64", "character": order[0],
                               "outcome": "finding", "build": service.ci_build, "clvl": 2})
        service.config.update(qualification_platforms=["c64", "plus4"])
        self.assertEqual(service.build_ready(service.config), ["plus4", "plus4"])

    def test_reap_blocks_pinned_campaign_on_carried_nongame_smoke_finding(self) -> None:
        service = queue.Service(self.home, self.home / "queue.json")
        service.config.update(qualification_enabled=True)
        q = queue.Queue("deep", self.home)
        service.campaigns.state["active"] = "g1"
        service.campaigns.state["campaigns"]["g1"] = {
            "game": "g1", "commit": "c1", "platforms": ["c64"], "created": "now", "smoke_build": "g1-bot-t1", "blocked": {}
        }
        balrog = service.campaigns.balrog()
        assert balrog is not None
        balrog.join("c64")
        balrog.save()
        # Simulate newer ineligible ci_build (g3) while in-flight non-game g2-bot-t2 finishes with finding.
        queue.write_json(self.home / "builds" / "g2-bot-t2" / "build.json", {"commit": "c2", "platforms": ["c64"]})
        service.ci_build = "g3-bot-t3"
        service.campaigns.state["candidate"] = {
            "game": "g3", "build": "g3-bot-t3", "commit": "c3",
            "platforms": ["c64"], "smoke": {"ready": False, "targets": {}},
            "status": "waiting for smoke",
        }
        combo = service.buildq.take("c64", "g1-bot-t1")
        service.buildq.carry("g1-bot-t1", "g2-bot-t2")
        run_dir = self.home / "runs" / "b_find"
        queue.write_json(run_dir / "result.json", {**record(combo, "finding", clvl=3), "id": "b_find",
                                                    "queue": "build", "goal": "clvl10", "build": "g2-bot-t2"})
        service.running["b_find"] = {"id": "b_find", "queue": "build", "platform": "c64", "character": combo,
                                     "goal": "clvl10", "build": "g2-bot-t2", "pid": 0, "started": 0}
        with mock.patch.object(queue, "game_changed", side_effect=lambda old, new: (old, new) != ("c1", "c2")):
            service.reap(q, {})
        self.assertIn("c64", service.campaigns.state["campaigns"]["g1"]["blocked"])


class SubqueueReportTest(unittest.TestCase):
    def test_suites_pass_at_their_bar(self) -> None:
        sub = {"items": [{"suite": "clvl5", "goal": "clvl5", "character": "x", "platform": "c64"}] * 3,
               "results": [{"suite": "clvl5", "goal": "clvl5", "character": "x", "platform": "c64",
                            "outcome": o} for o in ("reached", "reached", "died")],
               "suites": {"clvl5": {"required": 2, "seeds": 3}}}
        self.assertEqual(queue.subqueue_report(sub)["clvl5"],
                         {"reached": 2, "done": 3, "total": 3, "required": 2, "passed": True})

    def test_regress_items_cover_every_frozen_suite(self) -> None:
        items, suites = queue.regress_items("c64", None)
        self.assertEqual(len(suites), len([p for p in queue.SUITES.glob("*.json")
                                           if json.loads(p.read_text()).get("port", "c64") == "c64"]))
        self.assertEqual(len(items), sum(s["seeds"] for s in suites.values()))


class DeepGoalTest(unittest.TestCase):
    def test_readiness_tapers_to_level_25_on_dl30(self) -> None:
        taper = (12, 30, 25)
        self.assertEqual(ready_level(10, 3, taper), ready_level(10, 3))
        self.assertEqual(ready_level(30, 3, taper), 25)
        levels = [ready_level(d, 3, taper) for d in range(1, 31)]
        self.assertEqual(levels, sorted(levels))

    def test_deepest_names_the_furthest_milestones(self) -> None:
        self.assertEqual(queue.deepest({"milestones": {"dl5": 1, "clvl5": 2, "clvl10": 3}}), "clvl10 dl5")
        self.assertIsNone(queue.deepest({}))


class BalrogQueueTest(unittest.TestCase):
    """§23.9: a combination past the M7 bar joins the Balrog queue for good;
    its runs take up to balrog_workers of the total, turn about."""

    def service(self, workers: int, balrog_workers: int) -> queue.Service:
        service = ScheduleTest.service(self, workers)   # type: ignore[arg-type]
        service.config.update(balrog_workers=balrog_workers)
        service.build_id = "b0"
        self.make_build(service, "b0")
        return service

    @staticmethod
    def make_build(service: queue.Service, build: str, built: float = 1.0) -> Path:
        root = service.home / "builds" / build
        queue.write_json(root / "build.json", {"id": build, "platforms": sorted(queue.PORTS), "built": built})
        return root

    def test_an_m7_success_joins_once_and_stays_across_epochs(self) -> None:
        service = self.service(4, 2)
        q = queue.Queue("deep", service.home, "e1")
        combo = q.take("c64", "r1")
        q.finish(record(combo, "reached"), retry_cap=3)
        service.graduate(q)
        service.graduate(q)
        self.assertEqual(service.balrog.state["order"], [f"c64/{combo}"])
        self.assertEqual(service.balrog.state["items"][f"c64/{combo}"]["graduated"]["epoch"], "e1")
        service.graduate(queue.Queue("deep", service.home, "e2"))   # a new epoch, no successes yet
        self.assertEqual(queue.Balrog(service.home).state["order"], [f"c64/{combo}"])

    def test_explicit_enrollment_adds_missing_combinations_without_resetting_wins(self) -> None:
        service = self.service(4, 2)
        service.balrog.graduate("c64", "human-warrior", {"level1": True})
        service.balrog.state["items"]["c64/human-warrior"]["won"] = 1
        service.balrog.save()
        with mock.patch.object(queue, "HOME", service.home):
            self.assertEqual(queue.main(["enroll-balrog", "--platforms", "c64", "--characters",
                                         "gnome-priest,halfling-mage"]), 0)
        self.assertNotIn("c64/gnome-priest", service.balrog.state["items"])
        service.enroll_balrog()
        service.enroll_balrog()
        items = queue.Balrog(service.home).state["items"]
        self.assertEqual(len(items), 3)
        self.assertEqual(items["c64/human-warrior"]["won"], 1)
        self.assertEqual(items["c64/gnome-priest"]["won"], 0)
        self.assertTrue(items["c64/halfling-mage"]["graduated"]["level1"])
        self.assertFalse((service.home / "enroll-balrog").exists())

    def test_its_workers_come_out_of_the_total(self) -> None:
        service = self.service(4, 2)
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.schedule(q, {})
        self.assertEqual(len(service.running), 4)
        self.assertFalse(any(j["queue"] == "balrog" for j in service.running.values()))   # no graduates
        service.config["balrog_copies"] = 2
        service.balrog.graduate("c64", "elf-priest", {"run": "r"})
        service.schedule(q, {})
        balrog = [j for j in service.running.values() if j["queue"] == "balrog"]
        self.assertEqual([(j["character"], j["goal"], j["step_budget"]) for j in balrog],
                         [("elf-priest", "balrog", queue.DEFAULTS["balrog_budget"])] * 2)   # one graduate: two seeds of it
        self.assertEqual(len({j["seed"] for j in balrog}), 2)
        self.assertEqual(sum(not j["paused"] for j in service.running.values()), 4)
        self.assertEqual(sum(j["paused"] for j in service.running.values() if j["queue"] == "main"), 2)

    def balrog(self) -> queue.Balrog:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        return queue.Balrog(Path(tmp.name))

    def test_graduates_take_turns(self) -> None:
        balrog = self.balrog()
        for combo in ("elf-priest", "human-priest"):
            balrog.graduate("c64", combo, {})
        self.assertEqual([balrog.take()["character"] for _ in range(3)], ["elf-priest", "human-priest", "elf-priest"])

    def test_a_winner_is_done(self) -> None:
        """Maintainer, 2026-11-12: the C64 Human Priest killed the Balrog twice;
        a combination that has won is done, and its slots go to the others."""
        balrog = self.balrog()
        for combo in ("elf-priest", "human-priest"):
            balrog.graduate("c64", combo, {})
        balrog.state["items"]["c64/human-priest"]["won"] = 2
        self.assertEqual([balrog.take()["character"] for _ in range(3)], ["elf-priest"] * 3)
        self.assertIsNone(balrog.take(only=("human-priest",)))           # the focus done: nothing
        balrog.state["items"]["c64/elf-priest"]["won"] = 1
        self.assertIsNone(balrog.take())

    def test_the_highest_start_goes_first(self) -> None:
        """Maintainer, 2026-11-06: the highest-level save first, as the likeliest
        to go further and find something new; equal levels take turns."""
        balrog = self.balrog()
        for combo in ("elf-priest", "human-priest", "dwarf-priest", "gnome-mage"):
            balrog.graduate("c64", combo, {})
        items = balrog.state["items"]
        items["c64/human-priest"]["start"] = {"run": "h", "clvl": 29, "checkpoint": True}
        items["c64/dwarf-priest"]["start"] = {"run": "d", "clvl": 30, "checkpoint": True}
        items["c64/gnome-mage"]["start"] = {"run": "g", "clvl": 29, "checkpoint": True}
        taken = [balrog.take()["character"] for _ in range(5)]
        self.assertEqual(taken, ["dwarf-priest", "dwarf-priest", "dwarf-priest", "dwarf-priest", "dwarf-priest"])
        self.assertEqual(balrog.take({"c64/dwarf-priest"})["character"], "human-priest")
        self.assertEqual(balrog.take({"c64/dwarf-priest"})["character"], "gnome-mage")   # 29s take turns
        self.assertEqual(balrog.take({"c64/dwarf-priest", "c64/human-priest", "c64/gnome-mage"})["character"],
                         "elf-priest")                                                   # level 1, last
        self.assertEqual(balrog.state["order"][0], "c64/dwarf-priest")                    # the order shows it

    def test_a_focus_takes_only_its_characters_and_none_when_busy(self) -> None:
        """Maintainer, 2026-11-07: "hyperfocus on this half-troll priest, run
        multiple copies of it"."""
        balrog = self.balrog()
        for combo in ("half-troll-priest", "human-priest"):
            balrog.graduate("c64", combo, {})
        balrog.state["items"]["c64/human-priest"]["start"] = {"run": "h", "clvl": 33, "checkpoint": True}
        balrog.state["items"]["c64/half-troll-priest"]["start"] = {"run": "t", "clvl": 34, "checkpoint": True}
        only = ("half-troll-priest",)
        self.assertEqual(balrog.take((), only)["character"], "half-troll-priest")
        self.assertIsNone(balrog.take({"c64/half-troll-priest"}, only))      # at its copies: nothing else
        self.assertEqual(balrog.take({"c64/half-troll-priest"})["character"], "human-priest")   # unfocused

    def test_a_focus_runs_its_copies_and_stops_every_other_run(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        service.config.update(balrog_characters=["elf-priest"], balrog_copies=3, balrog_workers=4)
        for _ in range(3):
            self.assertTrue(service.start_balrog())
        self.assertFalse(service.start_balrog())                          # three copies at once, no more
        runs = [j for j in service.running.values() if j["queue"] == "balrog"]
        self.assertEqual(len(runs), 3)
        self.assertEqual(len({j["seed"] for j in runs}), 3)               # each its own dice
        self.assertTrue(all(j["resume"]["run"] == item["start"]["run"] for j in runs))

    def test_a_focus_share_leaves_the_rest_to_everyone_else(self) -> None:
        """Maintainer, 2026-11-11: "half the workers for this priest
        character, and the other half for everyone else": past its share the
        focus's copies wait, the others take turns, one game each first, and
        the focus stops none of their games."""
        service = self.service(6, 5)
        for combo in ("half-troll-priest", "elf-priest", "human-warrior"):
            service.balrog.graduate("c64", combo, {})
        service.config.update(balrog_characters=["half-troll-priest"], balrog_copies=24,
                              balrog_focus_workers=2, platforms=["c128"])
        for _ in range(5):
            self.assertTrue(service.start_balrog())
        playing = sorted(j["character"] for j in service.running.values() if j["queue"] == "balrog")
        self.assertEqual(playing, ["elf-priest", "elf-priest", "half-troll-priest", "half-troll-priest",
                                   "human-warrior"])
        stopped = []
        service.stop_run = stopped.append   # type: ignore[method-assign]
        q = queue.Queue("deep", service.home)
        q.platform("c128")
        service.schedule(q, {})
        self.assertEqual(stopped, [])
        self.assertNotEqual(service.balrog.take(exclude=("half-troll-priest",))["character"], "half-troll-priest")

    def test_a_graduate_playing_already_is_not_taken_again(self) -> None:
        """2026-11-06: the rotation lapped a long game, and two games of one
        combination played from one start while others waited."""
        balrog = self.balrog()
        for combo in ("elf-priest", "human-priest"):
            balrog.graduate("c64", combo, {})
        self.assertEqual(balrog.take({"c64/elf-priest"})["character"], "human-priest")
        self.assertEqual(balrog.take({"c64/human-priest"})["character"], "elf-priest")
        self.assertEqual(balrog.take({"c64/elf-priest", "c64/human-priest"})["character"],
                         "human-priest")   # all playing: a second seed, as before

    def test_a_finished_run_counts_for_its_graduate(self) -> None:
        balrog = self.balrog()
        balrog.graduate("c64", "elf-priest", {})
        balrog.finish(record("elf-priest", "died", max_dlvl=41, clvl=31, milestones={"dl40": 1, "clvl30": 2}))
        balrog.finish(record("elf-priest", "stale"))
        balrog.finish(record("elf-priest", "reached", max_dlvl=100, clvl=40))
        item = balrog.state["items"]["c64/elf-priest"]
        self.assertEqual((item["runs"], item["won"]), (2, 1))
        self.assertEqual((item["best"]["max_dlvl"], item["best"]["clvl"]), (100, 40))

    def test_the_best_run_is_the_highest_level_then_the_deepest(self) -> None:
        """Maintainer: character level over depth (2026-11-06: an L27 game
        ranked below an L24 one that had gone deeper)."""
        balrog = self.balrog()
        balrog.graduate("c64", "elf-priest", {})
        balrog.finish(record("elf-priest", "died", max_dlvl=20, clvl=24))
        balrog.finish(record("elf-priest", "budget", max_dlvl=19, clvl=27))
        best = balrog.state["items"]["c64/elf-priest"]["best"]
        self.assertEqual((best["clvl"], best["max_dlvl"]), (27, 19))

    def success_run(self, service: queue.Service, with_brain: bool = True) -> dict:
        """An M7 success whose run kept a DL30 snapshot (with its brain, one
        stationary creature in its level memory)."""
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import save_brain
        from moria_playtest.view import Creature
        rec = record("elf-priest", "reached", id="m7", build="b0", goal="deep", clvl=25, max_dlvl=30)
        snaps = service.home / "runs" / "m7" / "w3" / "snapshots"
        snaps.mkdir(parents=True)
        vsf = snaps / "deep-9-s125346-dl30.vsf"
        vsf.write_bytes(b"VICE")
        queue.write_json(vsf.with_suffix(".brain.json"), {"seed": 9, "step": 125346, "dlvl": 30})
        if with_brain:
            brain = Brain(for_character(GOALS["deep"], "elf-priest"))
            brain.level.stationary[(3, 4)] = Creature("e", 1)
            save_brain(brain, vsf)
        self.make_build(service, "b0")
        return rec

    def test_an_m7_success_keeps_its_dl30_snapshot_as_the_start(self) -> None:
        service = self.service(4, 2)
        service.balrog_start({**self.success_run(service), "platform": "plus4"})   # a snapshot port
        item = service.balrog.state["items"]["plus4/elf-priest"]
        start = item["start"]
        self.assertEqual((start["run"], start["build"], start["step"], start["dlvl"]), ("m7", "b0", 125346, 30))
        kept = Path(start["snapshot"])
        self.assertEqual(kept.parent, service.home / "balrog" / "m7")
        self.assertTrue(kept.exists() and kept.with_suffix(".brain.pickle").exists())
        service.start_balrog()
        job = next(iter(service.running.values()))
        self.assertEqual((job["build"], job["resume"]["run"]), ("b0", "m7"))   # the start's build: its bot

    def test_a_start_plays_the_current_bot_when_its_brain_loads_there(self) -> None:
        """Maintainer, 2026-11-02: graduates of the build before the level-40
        Balrog goal still dove to DL30. A saved brain names only classes in
        brain.py, magic.py and view.py (the goal is not in it): a build with
        the same game and no attribute the saved brain lacks plays the
        start, with its own goals and bot."""
        service = self.service(4, 2)
        service.balrog_start({**self.success_run(service), "platform": "plus4"})   # a snapshot port
        same = "class Brain:\n    def __init__(self):\n        self.food = 0\n"
        creature = "class Creature:\n    def __init__(self):\n        self.glyph = ''\n"
        reworded = same + "    def eat(self):\n        return self.food - 1\n"   # new code, no new state
        reworded = reworded.replace("self.food = 0", "self.food = 0\n        self.restock_wait = 0")   # filled on load
        grown = creature.replace("self.glyph = ''", "self.glyph = ''\n        self.level = 0")   # not filled
        for n, (build, goals, brain, view) in enumerate((("b0", "old", same, creature), ("b1", "new", reworded, creature),
                                                         ("b2", "new", same, grown))):
            root = self.make_build(service, build, built=n)
            (root / "build").mkdir(parents=True)
            (root / "build" / "moria8-c64.d64").write_bytes(b"disk")
            bot = root / "playtest" / "moria_playtest"
            bot.mkdir(parents=True)
            (bot / "goals.py").write_text(goals)
            (bot / "brain.py").write_text(brain)
            (bot / "magic.py").write_text("")
            (bot / "view.py").write_text(view)
        self.assertTrue(queue.same_game_and_brain("b0", "b1", service.home))
        self.assertFalse(queue.same_game_and_brain("b0", "b2", service.home))
        service.build_id = "b1"
        service.start_balrog()
        job = next(iter(service.running.values()))
        self.assertEqual((job["build"], job["resume"]["run"]), ("b1", "m7"))
        service.running.clear()
        service.build_id = "b2"   # an attribute the old brain lacks: a new character, in the newest build
        service.start_balrog()
        job = next(iter(service.running.values()))
        self.assertEqual(job["build"], "b2")
        self.assertNotIn("resume", job)
        item = service.balrog.state["items"]["plus4/elf-priest"]
        self.assertIsNone(item["start"])
        self.assertEqual([s["run"] for s in item["retired_starts"]], ["m7"])

    def test_a_success_without_a_saved_brain_plays_from_the_title(self) -> None:
        service = self.service(4, 2)
        service.balrog_start(self.success_run(service, with_brain=False))
        service.balrog.graduate("c64", "elf-priest", {})
        service.start_balrog()
        job = next(iter(service.running.values()))
        self.assertEqual(job["build"], "b0")
        self.assertNotIn("resume", job)

    def c128_saved_game(self, service: queue.Service, rec: dict) -> None:
        """The run's graduate/ directory: a save disk and the brain (graduate.py)."""
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import save_brain
        grad = service.home / "runs" / rec["id"] / "graduate"
        grad.mkdir(parents=True)
        (grad / "save.d64").write_bytes(b"D64")
        queue.write_json(grad / "graduate.brain.json", {"seed": 9, "step": 270563, "dlvl": 28})
        save_brain(Brain(for_character(GOALS["deep"], "elf-priest")), grad / "graduate.vsf")

    def test_a_c128_success_starts_the_balrog_queue_from_its_saved_game(self) -> None:
        """VICE's C128 snapshot leaves out the VDC: a restore stalled past the
        60 s limit, so a C128 graduate saves its game instead (2026-11-02)."""
        service = self.service(4, 2)
        rec = {**self.success_run(service), "platform": "c128"}   # a snapshot too: the saved game wins
        self.c128_saved_game(service, rec)
        service.balrog_start(rec)
        start = service.balrog.state["items"]["c128/elf-priest"]["start"]
        self.assertEqual((start["save"], start["step"], start["dlvl"]), (str(service.home / "balrog" / "m7"), 270563, 28))
        self.assertNotIn("snapshot", start)
        self.assertTrue((Path(start["save"]) / "save.d64").exists())
        self.assertTrue(service.start_balrog())
        job = next(iter(service.running.values()))
        self.assertEqual((job["build"], job["resume"]["save"]), ("b0", start["save"]))

    def test_a_c128_success_without_a_saved_game_gets_no_start(self) -> None:
        service = self.service(4, 2)
        service.balrog_start({**self.success_run(service), "platform": "c128"})
        service.balrog.graduate("c128", "elf-priest", {})
        self.assertIsNone(service.balrog.state["items"]["c128/elf-priest"].get("start"))
        self.assertTrue(service.start_balrog())   # no start: a new character from level 1
        self.assertNotIn("resume", next(iter(service.running.values())))

    def test_a_c128_snapshot_start_is_retired_for_a_new_character(self) -> None:
        """VICE's C128 snapshot leaves out the VDC: only a saved game goes on
        there, so a snapshot start retires and the combination plays from
        level 1 (maintainer, 2026-11-06)."""
        service = self.service(4, 2)
        service.balrog.graduate("c128", "elf-priest", {"run": "r"})
        item = service.balrog.state["items"]["c128/elf-priest"]
        item["start"] = {"run": "r", "build": "b0", "snapshot": "deep.vsf"}
        self.assertTrue(service.start_balrog())
        self.assertNotIn("resume", next(iter(service.running.values())))
        self.assertIsNone(item["start"])
        self.assertEqual([s["run"] for s in item["retired_starts"]], ["r"])

    def policy_build(self, service: queue.Service, build: str, oldest: int, current: int, built: float) -> None:
        """A build whose C128 loader takes saves ``oldest``..``current``, with a bot."""
        root = self.make_build(service, build, built)
        policy = root / "platforms" / "commodore" / "c128" / "hal" / "storage_policy.s"
        policy.parent.mkdir(parents=True)
        policy.write_text(f"#if HAL_PLATFORM_MONSTER_CATALOG\n.const hal_storage_save_v1_version = ${oldest:02X}\n"
                          f".const hal_storage_save_version = ${current:02X}\n#else\n"
                          f".const hal_storage_save_v1_version = $10\n.const hal_storage_save_version = $18\n#endif\n")
        bot = root / "playtest" / "moria_playtest"
        bot.mkdir(parents=True)
        for name in queue.BRAIN_MODULES:
            (bot / name).write_text("class Brain:\n    def __init__(self):\n        self.food = 0\n")

    def test_a_saved_game_goes_on_in_the_newest_build_that_loads_it(self) -> None:
        """Maintainer, 2026-11-06: the newest build always; a start whose
        save that build's loader takes goes on there, else a new character."""
        service = self.service(4, 2)
        self.policy_build(service, "old", 0x19, 0x19, 1)
        self.policy_build(service, "mid", 0x1A, 0x1A, 2)
        self.policy_build(service, "new", 0x1A, 0x1A, 3)
        self.assertEqual(queue.save_versions("old", "c128", service.home), (0x19, 0x19))
        service.build_id, service.ci_build = "mid", "new"
        self.assertEqual(service.newest_build("c128"), "new")
        for combo, build in (("elf-priest", "mid"), ("human-priest", "old")):
            service.balrog.graduate("c128", combo, {"run": combo})
            service.balrog.state["items"][f"c128/{combo}"]["start"] = {"run": combo, "build": build, "save": "s"}
        self.assertTrue(service.start_balrog())
        self.assertTrue(service.start_balrog())
        jobs = {j["character"]: j for j in service.running.values()}
        self.assertEqual({c: j["build"] for c, j in jobs.items()}, {"elf-priest": "new", "human-priest": "new"})
        self.assertEqual(jobs["elf-priest"]["resume"]["run"], "elf-priest")   # $1A loads in $1A
        self.assertNotIn("resume", jobs["human-priest"])                     # $19 does not
        self.assertIsNone(service.balrog.state["items"]["c128/human-priest"]["start"])

    def test_single_save_version_policy_without_v1_constant_pins_exact_version(self) -> None:
        """Save Format V2 policies define only hal_storage_save_version ($22),
        rejecting legacy $17/$21 saves while continuing matching $22 runs."""
        service = self.service(4, 2)
        for build, ver, built in (("v1", 0x17, 1), ("cur1", 0x22, 2), ("cur2", 0x22, 3)):
            root = self.make_build(service, build, built)
            policy = root / "platforms" / "commodore" / "c64" / "hal" / "storage_policy.s"
            policy.parent.mkdir(parents=True)
            policy.write_text(f".const hal_storage_save_version = ${ver:02X}\n")
            bot = root / "playtest" / "moria_playtest"
            bot.mkdir(parents=True)
            for name in queue.BRAIN_MODULES:
                (bot / name).write_text("class Brain:\n    def __init__(self):\n        self.food = 0\n")
        self.assertEqual(queue.save_versions("cur2", "c64", service.home), (0x22, 0x22))
        self.assertFalse(queue.start_loads({"run": "old", "build": "v1", "save": "s"}, "cur2", "c64", service.home))
        self.assertTrue(queue.start_loads({"run": "ok", "build": "cur1", "save": "s"}, "cur2", "c64", service.home))

    def test_a_field_on_a_class_no_save_holds_keeps_the_start(self) -> None:
        """2026-11-06: a field added to View, built anew each step and never
        pickled, retired nine level-17-24 starts to level 1. Only the
        classes the start's pickle names count."""
        import pickle
        from moria_playtest.magic import Prayer
        from moria_playtest.view import Creature
        service = self.service(4, 2)
        self.policy_build(service, "old", 0x17, 0x17, 1)
        self.policy_build(service, "new", 0x17, 0x17, 2)
        view = service.home / "builds" / "new" / "playtest" / "moria_playtest" / "view.py"
        view.write_text(view.read_text() + "class View:\n    last_path: list = []\n")
        save = service.home / "balrog" / "s"
        save.mkdir(parents=True)
        brain = {"stationary": {(1, 2): Creature("o", 3), (4, 5): Creature("k", 2)}, "known": [Prayer("a", 1, 1)]}
        (save / "graduate.brain.pickle").write_bytes(pickle.dumps(brain))
        self.assertEqual(queue.pickled_classes(save / "graduate.brain.pickle"),
                         {"view.py:Creature", "magic.py:Prayer"})
        start = {"run": "s", "build": "old", "save": str(save)}
        self.assertTrue(queue.start_loads(start, "new", "c128", service.home))
        self.assertFalse(queue.same_brain("old", "new", service.home))   # every class: View counted
        view.write_text(view.read_text() + "class Creature:\n    glyph: str\n")   # a class it holds grew
        self.assertFalse(queue.start_loads(start, "new", "c128", service.home))
        # 2026-11-11: Creature's defaulted ``name`` retired a level-25 start;
        # an old Creature reads the class's default.
        base = "class Creature:\n    glyph: str\n    level: int\n"
        old_view = service.home / "builds" / "old" / "playtest" / "moria_playtest" / "view.py"
        old_view.write_text(old_view.read_text() + base)
        grown = base + '    name: str = field(default="", compare=False)\n    note: str = ""\n'
        view.write_text("class View:\n    last_path: list = []\n" + grown)
        self.assertTrue(queue.start_loads(start, "new", "c128", service.home))
        view.write_text(view.read_text() + "    seen: set = field(default_factory=set)\n")
        self.assertFalse(queue.start_loads(start, "new", "c128", service.home))   # no class default

    def test_build_queue_runs_at_the_bar_fill_the_balrog_queue(self) -> None:
        """Maintainer, 2026-11-15: the Balrog queue is filled by the build
        queue, each platform/race/class joining as one of its runs reaches
        clvl 10 (unless it is in already), from level 1; on
        ``balrog_platforms`` alone. Nothing joins until then, and the C128's
        M7 successes stay out as before."""
        service = self.service(4, 2)
        service.config["balrog_platforms"] = ["c64"]
        q = queue.Queue("deep", service.home)
        entry = q.platform("c128")
        entry["items"]["elf-priest"]["success"] = {"run": "m7"}
        service.graduate(q)
        items = service.balrog.state["items"]
        self.assertEqual(items, {})                                       # not every combination at once
        reached = {"id": "b1", "queue": "build", "platform": "c64", "character": "elf-priest",
                   "outcome": "reached", "clvl": 10, "build": "b0"}
        service.build_graduate({**reached, "outcome": "died", "id": "b0"})
        self.assertEqual(items, {})                                       # short of the bar
        service.build_graduate(reached)
        self.assertEqual(list(items), ["c64/elf-priest"])
        self.assertTrue(items["c64/elf-priest"]["graduated"]["level1"])
        service.build_graduate({**reached, "id": "b2"})                   # in already
        service.build_graduate({**reached, "id": "b3", "platform": "c128"})   # not a Balrog platform
        self.assertEqual(service.balrog.state["order"], ["c64/elf-priest"])
        service.balrog_start({**self.success_run(service), "platform": "c128"})
        self.assertNotIn("c128/elf-priest", items)
        self.assertTrue(service.start_balrog())
        job = next(iter(service.running.values()))
        self.assertEqual((job["platform"], job["character"], job["build"]), ("c64", "elf-priest", "b0"))
        self.assertNotIn("resume", job)

    def test_balrog_copies_hold_with_every_combination_playing(self) -> None:
        # 2026-11-15: the first build-queue graduate took all eight Balrog
        # workers at balrog_copies 1; its 20M-step runs kept every later one out.
        service = self.service(8, 8)
        service.config["balrog_copies"] = 1
        q = queue.Queue("deep", service.home)
        service.balrog.graduate("c64", "human-paladin", {"run": "r", "level1": True})
        service.schedule(q, {})
        balrog = [j["character"] for j in service.running.values() if j["queue"] == "balrog"]
        self.assertEqual(balrog, ["human-paladin"])
        service.balrog.graduate("c64", "elf-priest", {"run": "r2", "level1": True})
        service.schedule(q, {})
        balrog = sorted(j["character"] for j in service.running.values() if j["queue"] == "balrog")
        self.assertEqual(balrog, ["elf-priest", "human-paladin"])

    def test_an_m7_success_leads_a_chain_still_below_its_level(self) -> None:
        balrog = self.balrog()
        balrog.graduate("c128", "elf-priest", {})
        item = balrog.state["items"]["c128/elf-priest"]
        item["start"] = {"run": "r1-clvl12", "clvl": 12, "checkpoint": True, "save": "balrog/r1-clvl12"}
        balrog.set_start(self.balrog_record("m7", "reached"), {"run": "m7", "save": "balrog/m7"})
        self.assertEqual(item["start"]["run"], "m7")
        self.assertEqual([s["run"] for s in item["start_history"]], ["r1-clvl12"])

    def test_a_saved_brain_loads_with_the_balrog_goal(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import load_brain, save_brain
        with tempfile.TemporaryDirectory() as tmp:
            snap = Path(tmp) / "s.vsf"
            brain = Brain(for_character(GOALS["deep"], "elf-priest"))
            brain.clw, brain.oil = 5, 10
            self.assertTrue(save_brain(brain, snap))
            balrog = for_character(GOALS["balrog"], "elf-priest")
            loaded = load_brain(snap, balrog)
        self.assertIs(loaded.goal, balrog)
        self.assertEqual((loaded.clw, loaded.oil), (5, 10))

    # -- checkpoints (maintainer, 2026-11-05: a save at each new character
    # level, so a death goes on from the latest; a win through them counts)

    def checkpoint_run(self, service: queue.Service, run_id: str, clvl: int, step: int,
                       snapshot: bool = False, ac: int | None = None, base_ac: int | None = None,
                       xp: int = 0) -> None:
        """A Balrog run's checkpoint directory, as run_one's QueueCharacter keeps it."""
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import save_brain
        name = queue.checkpoint_name(clvl, clvl if base_ac is not None else None, ac, xp)
        ckpt = service.home / "runs" / run_id / queue.CHECKPOINTS / name
        ckpt.mkdir(parents=True)
        state: dict = {"clvl": clvl, "step": step, "dlvl": 20, "ac": ac, "base_ac": base_ac, "xp": xp}
        if snapshot:
            brain_file = ckpt / "balrog-1-s1-dl20.vsf"
            brain_file.write_bytes(b"VICE")
            state["snapshot"] = brain_file.name
        else:
            brain_file = ckpt / "graduate.vsf"
            (ckpt / "save.d64").write_bytes(b"D64")
        save_brain(Brain(for_character(GOALS["deep"], "elf-priest")), brain_file)
        queue.write_json(ckpt / "checkpoint.json", state)

    def c128_graduate(self, service: queue.Service) -> dict:
        rec = {**self.success_run(service), "platform": "c128"}
        self.c128_saved_game(service, rec)
        service.balrog_start(rec)
        return service.balrog.state["items"]["c128/elf-priest"]

    def balrog_record(self, run_id: str, outcome: str = "died", **extra) -> dict:
        return {**record("elf-priest", outcome, id=run_id, **extra), "platform": "c128"}

    def test_a_balrog_run_goes_on_from_its_highest_checkpoint(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        job = {"id": "b1", "build": "b0", "resume": item["start"]}
        self.checkpoint_run(service, "b1", 26, 300_000)
        self.checkpoint_run(service, "b1", 27, 350_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1", clvl=27), job))
        start = item["start"]
        self.assertEqual((start["run"], start["clvl"], start["step"], start["build"], start["graduate"], start["restores"]),
                         ("b1-clvl27", 27, 350_000, "b0", "m7", 1))
        self.assertTrue((Path(start["save"]) / "save.d64").exists())
        self.assertEqual([s["run"] for s in item["start_history"]], ["m7"])
        self.assertTrue(service.start_balrog())
        run = next(iter(service.running.values()))
        self.assertEqual((run["resume"]["run"], run["step_budget"]), ("b1-clvl27", queue.DEFAULTS["balrog_budget"] + 350_000))

    def test_a_snapshot_port_checkpoint_is_its_level_entry_snapshot(self) -> None:
        service = self.service(4, 2)
        service.balrog_start({**self.success_run(service), "platform": "plus4"})
        item = service.balrog.state["items"]["plus4/elf-priest"]
        self.checkpoint_run(service, "b1", 26, 300_000, snapshot=True)
        rec = {**self.balrog_record("b1"), "platform": "plus4"}
        self.assertTrue(service.balrog_checkpoint(rec, {"build": "b0", "resume": item["start"]}))
        self.assertEqual(Path(item["start"]["snapshot"]), service.home / "balrog" / "b1-clvl26" / "balrog-1-s1-dl20.vsf")
        self.assertTrue(Path(item["start"]["snapshot"]).exists())

    def test_a_checkpoint_no_higher_than_the_start_is_not_taken(self) -> None:
        """Two runs from one start: the second's lower level does not undo the first's."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        graduate_start = dict(item["start"])
        self.checkpoint_run(service, "b1", 27, 350_000)
        self.checkpoint_run(service, "b2", 26, 320_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": graduate_start}))
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": graduate_start}))
        self.assertEqual(item["start"]["run"], "b1-clvl27")
        service.balrog.fell_short(self.balrog_record("b2"), {"resume": graduate_start})   # not the start now
        self.assertNotIn("fails", item["start"])

    def test_better_armour_at_the_same_level_becomes_the_start(self) -> None:
        """2026-11-07: a town visit's armour (AC 5 or more up) is kept for
        the retries; less, or another run's lower AC, is not taken."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 27, 350_000, ac=40)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        level = dict(item["start"])
        self.checkpoint_run(service, "b2", 27, 360_000, ac=44, base_ac=40)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": level}))
        self.checkpoint_run(service, "b3", 27, 370_000, ac=52, base_ac=40)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3"), {"build": "b0", "resume": level}))
        self.assertEqual((item["start"]["run"], item["start"]["clvl"], item["start"]["ac"]), ("b3-clvl27-ac052-xp00000000", 27, 52))
        self.assertTrue((Path(item["start"]["save"]) / "save.d64").exists())
        self.checkpoint_run(service, "b4", 27, 380_000, ac=55, base_ac=40)   # from the level start: below 52 + 5
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b4"), {"build": "b0", "resume": level}))

    def test_a_run_checkpoints_a_new_level_or_better_armour(self) -> None:
        wanted = functools.partial(queue.checkpoint_wanted, dlvl=0)
        self.assertTrue(wanted(28, 40, 27, 40))
        self.assertTrue(wanted(27, 45, 27, 40))
        self.assertFalse(wanted(27, 44, 27, 40))
        self.assertFalse(wanted(27, None, 27, 40))
        self.assertFalse(wanted(26, 60, 27, 40))   # a drained level
        self.assertFalse(wanted(27, 60, None, None))   # not a Balrog run
        self.assertEqual(queue.checkpoint_name(28, 27, 40), "clvl28")
        self.assertEqual(queue.checkpoint_name(27, 27, 45, 3_781_288), "clvl27-ac045-xp03781288")
        # 2026-11-10: a run that ended on its step budget at clvl 39 went back
        # 2,000,000 experience to its clvl 39 checkpoint.
        self.assertTrue(wanted(39, 40, 39, 40, 4_100_000, 3_850_000))
        self.assertTrue(wanted(39, 40, 39, 40, 3_875_000, 3_850_000))    # late-level 25,000 cap
        self.assertFalse(wanted(39, 40, 39, 40, 3_874_999, 3_850_000))
        self.assertTrue(wanted(30, 40, 30, 40, 315_000, 300_000))        # 5% below the cap
        self.assertFalse(wanted(30, 40, 30, 40, 314_999, 300_000))
        self.assertFalse(wanted(5, 40, 5, 40, 109_999, 100_000))         # the 10,000 floor
        self.assertTrue(wanted(5, 40, 5, 40, 110_000, 100_000))
        # 2026-11-11: armour checkpoints on DL37 and DL39 level entries put
        # every later game of two clvl 31 Warriors on the level that had
        # killed the last, 84 steps in for one: in town only.
        self.assertFalse(queue.checkpoint_wanted(28, 40, 27, 40, dlvl=37))
        self.assertFalse(queue.checkpoint_wanted(31, 36, 31, 31, dlvl=39))
        self.assertTrue(queue.checkpoint_wanted(31, 36, 31, 31, dlvl=0))

    def test_high_xp_training_keeps_town_gains_before_another_death(self) -> None:
        """The Gnome Mage gained less than 5% before dying on DL39, so its
        repeated town visits never saved the training it had earned."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 39, 350_000, xp=6_834_396)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"),
                                                 {"build": "b0", "resume": item["start"]}))
        start = dict(item["start"])
        self.checkpoint_run(service, "b2", 39, 360_000, xp=6_999_129)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b2"),
                                                 {"build": "b0", "resume": start}))
        self.assertEqual(item["start"]["xp"], 6_999_129)
        wanted = functools.partial(queue.checkpoint_wanted, dlvl=0)
        self.assertFalse(wanted(39, 40, 39, 40, 6_859_395, 6_834_396))
        self.assertTrue(wanted(39, 40, 39, 40, 6_859_396, 6_834_396))
        self.assertFalse(wanted(38, 40, 39, 40, 6_859_396, 6_834_396))
        self.assertFalse(queue.checkpoint_wanted(39, 40, 39, 40, 6_859_396, 6_834_396, dlvl=39))

    def test_an_old_start_without_ac_takes_its_runs_better_armour(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 27, 350_000)
        service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]})
        start = dict(item["start"])
        start.pop("ac", None)
        item["start"] = start
        self.checkpoint_run(service, "b2", 27, 360_000, ac=50, base_ac=45)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": start}))
        self.assertEqual(item["start"]["run"], "b2-clvl27-ac050-xp00000000")

    def test_more_experience_at_the_same_level_becomes_the_start(self) -> None:
        """2026-11-10: a budget's end threw away 2,000,000 experience gained
        since the clvl 39 checkpoint; a checkpoint CHECKPOINT_XP richer now
        becomes the start, and a run keeps its richest."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 39, 350_000, xp=3_500_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        level = dict(item["start"])
        self.assertEqual(level["xp"], 3_500_000)
        self.checkpoint_run(service, "b2", 39, 360_000, ac=40, base_ac=40, xp=3_524_999)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": level}))
        self.checkpoint_run(service, "b3", 39, 370_000, ac=40, base_ac=40, xp=4_000_000)
        self.checkpoint_run(service, "b3", 39, 380_000, ac=40, base_ac=40, xp=5_800_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3"), {"build": "b0", "resume": level}))
        self.assertEqual((item["start"]["run"], item["start"]["xp"]), ("b3-clvl39-ac040-xp05800000", 5_800_000))

    def test_a_run_that_hands_over_keeps_any_gain(self) -> None:
        """A handover keeps even one XP gained; a normal checkpoint still
        requires checkpoint_xp more."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 39, 350_000, xp=5_764_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        level = dict(item["start"])
        self.checkpoint_run(service, "b2", 39, 360_000, ac=40, base_ac=40, xp=5_764_001)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2", outcome="budget"),
                                                   {"build": "b0", "resume": level}))   # not handed over
        self.checkpoint_run(service, "b3", 39, 370_000, ac=40, base_ac=40, xp=5_764_001)
        (service.home / "runs" / "b3" / "events.jsonl").write_text(
            '{"t": 1, "kind": "rotate", "seed": 1, "step": 370000, "build": "b9"}\\n')
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3", outcome="budget"),
                                                  {"build": "b0", "resume": level}))
        self.assertEqual(item["start"]["xp"], 5_764_001)

    def test_handover_keeps_latest_supplies_without_more_experience(self) -> None:
        from moria_playtest.brain import Brain, HEALING
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import load_brain, save_brain
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 40, 350_000, ac=60, xp=6_000_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"),
                                                  {"build": "b0", "resume": item["start"]}))
        original = dict(item["start"])
        self.checkpoint_run(service, "b2", 40, 360_000, ac=60, base_ac=60, xp=6_000_000)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2", outcome="budget"),
                                                   {"build": "b0", "resume": original}))
        # Town shopping gained supplies; a gear swap lowered AC by one. The
        # latest handover state must win over an older checkpoint's higher AC.
        self.checkpoint_run(service, "b3", 40, 360_000, ac=60, base_ac=60, xp=6_000_000)
        self.checkpoint_run(service, "b3", 40, 370_000, ac=59, base_ac=60, xp=6_000_000)
        ckpt = service.home / "runs" / "b3" / queue.CHECKPOINTS / queue.checkpoint_name(40, 40, 59, 6_000_000)
        goal = for_character(GOALS["balrog"], "elf-priest")
        brain = Brain(goal)
        brain.strong[HEALING] = 9
        save_brain(brain, ckpt / "graduate.vsf")
        (service.home / "runs" / "b3" / "events.jsonl").write_text(
            json.dumps({"kind": "rotate", "step": 370_000, "build": "b9"}) + "\n")
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3", outcome="budget"),
                                                  {"build": "b0", "resume": original}))
        start = item["start"]
        self.assertEqual((start["xp"], start["ac"], start["step"]), (6_000_000, 59, 370_000))
        self.assertEqual(load_brain(Path(start["save"]) / "graduate.vsf", goal).strong[HEALING], 9)
        self.checkpoint_run(service, "b4", 40, 380_000, ac=60, base_ac=59, xp=5_999_999)
        (service.home / "runs" / "b4" / "events.jsonl").write_text('{"kind": "rotate"}\n')
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b4", outcome="budget"),
                                                   {"build": "b0", "resume": start}))

    def stocked_handover(self, service, run_id, xp, step, healing):
        from moria_playtest.brain import Brain, HEALING
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import save_brain
        self.checkpoint_run(service, run_id, 40, step, ac=60, base_ac=60, xp=xp)
        ckpt = service.home / "runs" / run_id / queue.CHECKPOINTS / queue.checkpoint_name(40, 40, 60, xp)
        state = queue.read_json(ckpt / "checkpoint.json")
        state["dlvl"] = 0
        queue.write_json(ckpt / "checkpoint.json", state)
        brain = Brain(for_character(GOALS["balrog"], "elf-priest"))
        brain.strong[HEALING] = healing
        save_brain(brain, ckpt / "graduate.vsf")
        (service.home / "runs" / run_id / "events.jsonl").write_text(
            json.dumps({"kind": "rotate", "step": step, "build": "b9"}) + "\n")

    def test_parallel_handover_keeps_own_supplies_below_another_copys_xp(self) -> None:
        from moria_playtest.brain import HEALING
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import load_brain
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "best", 40, 350_000, ac=60, xp=7_800_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("best"), {"build": "b0", "resume": item["start"]}))
        best = dict(item["start"])
        own = {**best, "run": "own-earlier", "xp": 7_797_000}
        self.stocked_handover(service, "stocked", 7_799_000, 400_000, 38)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("stocked", outcome="budget"),
                                                  {"build": "b0", "resume": own}))
        self.assertEqual(item["start"], best)  # preserve the global recovery checkpoint
        self.assertTrue(service.start_balrog())
        job = next(iter(service.running.values()))
        self.assertEqual(job["resume"]["xp"], 7_799_000)
        goal = for_character(GOALS["balrog"], "elf-priest")
        self.assertEqual(load_brain(Path(job["resume"]["save"]) / "graduate.vsf", goal).strong[HEALING], 38)
        service.running.clear()
        self.assertTrue(service.start_balrog())
        self.assertEqual(next(iter(service.running.values()))["resume"]["run"], best["run"])  # used exactly once

    def test_two_copy_handovers_survive_service_reload_and_each_resume_once(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "best", 40, 350_000, ac=60, xp=7_800_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("best"), {"build": "b0", "resume": item["start"]}))
        own = {**item["start"], "run": "own-earlier", "xp": 7_797_000}
        for rid, xp, step in (("copy-a", 7_798_000, 400_000), ("copy-b", 7_799_000, 500_000)):
            self.stocked_handover(service, rid, xp, step, 38)
            self.assertTrue(service.balrog_checkpoint(self.balrog_record(rid, outcome="budget"),
                                                      {"build": "b0", "resume": own}))
        service.balrog.save()
        service.balrog = queue.Balrog(service.home)
        resumed = []
        for _ in range(3):
            self.assertTrue(service.start_balrog())
            resumed.append(next(iter(service.running.values()))["resume"]["xp"])
            service.running.clear()
        self.assertEqual(resumed, [7_798_000, 7_799_000, 7_800_000])

    def test_incompatible_copy_handover_falls_back_without_retiring_best_start(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        best = dict(item["start"])
        item["handover_starts"] = [{**best, "run": "obsolete-copy", "build": "missing-build"}]
        self.assertTrue(service.start_balrog())
        self.assertEqual(next(iter(service.running.values()))["resume"]["run"], best["run"])
        self.assertEqual(item["start"], best)
        self.assertFalse(item.get("retired_starts"))

    def test_handover_does_not_queue_a_town_save_from_before_the_rotation(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "best", 40, 350_000, ac=60, xp=7_800_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("best"), {"build": "b0", "resume": item["start"]}))
        best = dict(item["start"])
        self.stocked_handover(service, "stale-town", 7_799_000, 400_000, 38)
        (service.home / "runs" / "stale-town" / "events.jsonl").write_text(
            json.dumps({"kind": "rotate", "step": 500_000}) + "\n")
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("stale-town", outcome="budget"),
                                                   {"build": "b0", "resume": {**best, "xp": 7_797_000}}))
        self.assertTrue(service.start_balrog())
        self.assertEqual(next(iter(service.running.values()))["resume"]["run"], best["run"])

    def test_handover_rejects_a_checkpoint_that_regressed_from_its_own_start(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "best", 40, 350_000, ac=60, xp=7_810_000)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("best"), {"build": "b0", "resume": item["start"]}))
        best = dict(item["start"])
        self.stocked_handover(service, "regressed", 7_799_000, 400_000, 38)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("regressed", outcome="budget"),
                                                   {"build": "b0", "resume": {**best, "xp": 7_800_000}}))
        self.assertTrue(service.start_balrog())
        self.assertEqual(next(iter(service.running.values()))["resume"]["run"], best["run"])

    def test_handover_requests_equal_xp_checkpoint_only_in_town_without_regression(self) -> None:
        wanted = functools.partial(queue.checkpoint_wanted, handed_over=True)
        self.assertTrue(wanted(40, 59, 40, 60, 6_000_000, 6_000_000, dlvl=0))
        self.assertFalse(wanted(40, 60, 40, 60, 5_999_999, 6_000_000, dlvl=0))
        self.assertFalse(wanted(39, 60, 40, 60, 6_000_000, 6_000_000, dlvl=0))
        self.assertFalse(wanted(40, 60, 40, 60, 6_000_000, 6_000_000, dlvl=1))

    def test_a_run_short_of_a_flat_250000_still_moves_a_mid_level_start(self) -> None:
        """C64 Balrog, 2026-11-21: a clvl 36 Half-Orc Priest's runs reached
        890,535 and 784,527 from its 729,169 start, both short of a flat
        250,000 more, and each began again from 729,169; nine characters
        replayed one checkpoint for 10-36 hours. 5% of the start is enough."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 36, 350_000, xp=729_169)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        level = dict(item["start"])
        self.checkpoint_run(service, "b2", 36, 360_000, ac=43, base_ac=43, xp=750_000)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": level}))
        self.checkpoint_run(service, "b3", 36, 370_000, ac=43, base_ac=43, xp=890_535)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3"), {"build": "b0", "resume": level}))
        self.assertEqual(item["start"]["xp"], 890_535)
        self.assertTrue(queue.checkpoint_wanted(36, 43, 36, 43, 890_535, 729_169, dlvl=0))
        self.assertFalse(queue.checkpoint_wanted(36, 43, 36, 43, 750_000, 729_169, dlvl=0))

    def test_better_armour_never_costs_experience(self) -> None:
        """C64 Balrog, 2026-11-21: the clvl 36 Half-Orc Priest's start went
        from 890,535 experience at AC 43 to a run's 784,527 at AC 48 by the
        armour rule alone: 106,000 experience for 5 AC."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 36, 350_000, ac=43, xp=890_535)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        level = dict(item["start"])
        self.checkpoint_run(service, "b2", 36, 360_000, ac=48, base_ac=43, xp=784_527)
        self.assertFalse(service.balrog_checkpoint(self.balrog_record("b2"), {"build": "b0", "resume": level}))
        self.checkpoint_run(service, "b3", 36, 370_000, ac=48, base_ac=43, xp=890_535)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b3"), {"build": "b0", "resume": level}))

    def test_a_run_keeps_the_better_of_its_checkpoints(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 27, 350_000, ac=40)
        self.checkpoint_run(service, "b1", 27, 360_000, ac=47, base_ac=40)
        self.assertTrue(service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]}))
        self.assertEqual(item["start"]["run"], "b1-clvl27-ac047-xp00000000")

    def test_a_checkpoint_is_never_stepped_back_from(self) -> None:
        """Maintainer, 2026-11-06: never step back, the highest save first
        (three deaths from a level-30 save had stepped back to level 16)."""
        balrog = self.balrog()
        balrog.graduate("c128", "elf-priest", {})
        item = balrog.state["items"]["c128/elf-priest"]
        base = {"run": "m7", "save": "balrog/m7", "step": 1, "dlvl": 20}
        item["start"] = base
        self.assertTrue(balrog.checkpoint(self.balrog_record("r1"), {"resume": base},
                                          {"run": "r1-clvl28", "clvl": 28, "save": "balrog/r1-clvl28"}))
        checkpoint = item["start"]
        for n in range(5):
            balrog.fell_short(self.balrog_record(f"f{n}"), {"resume": checkpoint})
        self.assertEqual(item["start"]["run"], "r1-clvl28")
        self.assertEqual((item["start"]["fails"], item["start"]["restores"]), (5, 1 + 5))
        balrog.fell_short(self.balrog_record("w", "reached"), {"resume": item["start"]})   # a win: not a fail
        self.assertEqual(item["start"]["fails"], 5)

    def test_the_longest_waiting_character_plays_next(self) -> None:
        """Maintainer, 2026-11-15: 25 C64 graduates for 18 slots, and
        highest-first kept seven from ever playing; the one waiting longest
        since its last game plays next, the highest start among equals."""
        balrog = self.balrog()
        for combo in ("human-paladin", "half-elf-warrior", "dwarf-warrior", "half-orc-rogue"):
            balrog.graduate("c64", combo, {})
        items = balrog.state["items"]
        items["c64/human-paladin"].update(start={"run": "p", "clvl": 36, "checkpoint": True}, last={"ended": 300.0})
        items["c64/half-elf-warrior"].update(start={"run": "w", "clvl": 33, "checkpoint": True}, last={"ended": 200.0})
        items["c64/dwarf-warrior"]["graduated"] = {"ended": 100.0}      # joined, never played
        items["c64/half-orc-rogue"]["graduated"] = {"ended": 100.0}
        self.assertEqual(balrog.take()["character"], "dwarf-warrior")   # ties: the order among equals
        self.assertEqual(balrog.take({"c64/dwarf-warrior"})["character"], "half-orc-rogue")
        busy = {"c64/dwarf-warrior", "c64/half-orc-rogue"}
        self.assertEqual(balrog.take(busy)["character"], "half-elf-warrior")   # waiting since 200, not the clvl 36
        items["c64/half-elf-warrior"]["last"] = {"ended": 300.0}
        self.assertEqual(balrog.take(busy)["character"], "human-paladin")      # equal waits: the higher start

    def test_a_long_game_yields_in_town_to_one_waiting_long(self) -> None:
        """2026-11-15: 25 C64 graduates for 18 slots, 20M-step games and two
        deaths in 2.5 hours: seven waited on. Past BALROG_SLICE_S waiting,
        the longest-playing run is asked to yield at its next town visit."""
        service = self.service(4, 2)
        balrog = service.balrog
        for combo in ("human-paladin", "human-priest", "dwarf-warrior"):
            balrog.graduate("c64", combo, {})
        t = time.time()
        balrog.state["items"]["c64/dwarf-warrior"]["graduated"] = {"ended": t - 600}
        service.running = {
            "old": {"queue": "balrog", "platform": "c64", "character": "human-paladin", "started": t - 5 * 3600},
            "new": {"queue": "balrog", "platform": "c64", "character": "human-priest", "started": t - 4 * 3600}}
        service.balrog_yield()
        self.assertFalse((service.home / "runs" / "old" / queue.YIELD).exists())   # not waiting long yet
        balrog.state["items"]["c64/dwarf-warrior"]["graduated"] = {"ended": t - queue.BALROG_SLICE_S - 60}
        service.balrog_yield()
        self.assertTrue((service.home / "runs" / "old" / queue.YIELD).exists())    # the longest playing
        self.assertFalse((service.home / "runs" / "new" / queue.YIELD).exists())   # one per waiting
        service.balrog_yield()
        self.assertFalse((service.home / "runs" / "new" / queue.YIELD).exists())   # already asked
        run = service.home / "runs" / "old"
        self.assertEqual(queue.yield_due(run, "balrog", 0, 1000), queue.YIELD)
        self.assertIsNone(queue.yield_due(run, "balrog", 12, 1000))               # in town only
        self.assertIsNone(queue.yield_due(run, "balrog", 0, 1001))                # at the poll steps
        self.assertIsNone(queue.yield_due(service.home / "runs" / "new", "balrog", 0, 1000))

    def test_non_checkpoint_ports_never_yield_or_rotate(self) -> None:
        self.assertTrue(queue.can_checkpoint("c64"))
        self.assertTrue(queue.can_checkpoint("plus4"))
        for port in ("plus4-cart", "atari8-cart", "apple2", "bbcmaster", "cx16-cart", "cpm", "cpm8080"):
            self.assertFalse(queue.can_checkpoint(port))

        service = self.service(4, 2)
        balrog = service.balrog
        for combo in ("human-paladin", "human-priest", "dwarf-warrior", "elf-mage"):
            balrog.graduate("c64", combo, {})
        t = time.time()
        balrog.state["items"]["c64/dwarf-warrior"]["graduated"] = {"ended": t - queue.BALROG_SLICE_S - 60}
        stale_yield = service.home / "runs" / "cart" / queue.YIELD
        stale_yield.parent.mkdir(parents=True, exist_ok=True)
        stale_yield.touch()
        service.running = {
            "cart": {"queue": "balrog", "platform": "plus4-cart", "character": "human-paladin", "started": t - 6 * 3600},
            "a8": {"queue": "balrog", "platform": "atari8-cart", "character": "human-priest", "started": t - 5 * 3600},
            "cpm8": {"queue": "balrog", "platform": "cpm8080", "character": "elf-mage", "started": t - 4 * 3600},
            "ckpt": {"queue": "balrog", "platform": "c64", "character": "human-warrior", "started": t - 3.5 * 3600},
        }
        service.balrog_yield()
        self.assertFalse(stale_yield.exists())
        self.assertFalse((service.home / "runs" / "a8" / queue.YIELD).exists())
        self.assertFalse((service.home / "runs" / "cpm8" / queue.YIELD).exists())
        self.assertTrue((service.home / "runs" / "ckpt" / queue.YIELD).exists())

        # Focus yield must also spare non-checkpoint ports.
        (service.home / "runs" / "ckpt" / queue.YIELD).unlink()
        service.config.update(balrog_characters=["elf-priest"], balrog_focus_workers=1)
        balrog.graduate("c64", "elf-priest", {})
        balrog.state["items"]["c64/elf-priest"]["graduated"] = {"ended": t - 120}
        service.balrog_yield()
        self.assertFalse(stale_yield.exists())
        self.assertFalse((service.home / "runs" / "a8" / queue.YIELD).exists())
        self.assertFalse((service.home / "runs" / "cpm8" / queue.YIELD).exists())
        self.assertTrue((service.home / "runs" / "ckpt" / queue.YIELD).exists())

        # rotate_due skips non-checkpoint ports even when a newer bot build exists for the campaign.
        queue.write_json(service.home / "service.json", {
            "qualification": {"active": "g1", "build": "g1-bot-new"},
        })
        self.assertEqual(queue.rotate_due("balrog", 0, 500, "g1-bot-old", "c64", service.home, campaign="g1"),
                         "g1-bot-new")
        for port in ("plus4-cart", "atari8-cart", "cpm", "cpm8080", "apple2", "bbcmaster", "cx16-cart"):
            self.assertIsNone(queue.rotate_due("balrog", 0, 500, "g1-bot-old", port, service.home, campaign="g1"))

    def test_a_focus_short_of_its_slots_has_other_games_yield_at_once(self) -> None:
        """2026-11-21: the focus set for the clvl 37 characters found every
        slot taken by games 20 minutes old; they waited for the 3-hour slice.
        A shared focus short of its slots has the longest-playing games
        outside it yield at once, never a focus game."""
        service = self.service(4, 2)
        service.config.update(balrog_characters=["elf-priest"], balrog_focus_workers=1)
        balrog = service.balrog
        for combo in ("human-paladin", "human-priest", "elf-priest"):
            balrog.graduate("c64", combo, {})
        t = time.time()
        balrog.state["items"]["c64/elf-priest"]["graduated"] = {"ended": t - 60}   # waiting a minute
        service.running = {
            "old": {"queue": "balrog", "platform": "c64", "character": "human-paladin", "started": t - 1200},
            "new": {"queue": "balrog", "platform": "c64", "character": "human-priest", "started": t - 600}}
        service.balrog_yield()
        self.assertTrue((service.home / "runs" / "old" / queue.YIELD).exists())    # the longest playing
        self.assertFalse((service.home / "runs" / "new" / queue.YIELD).exists())   # one for the one short
        service.running["focus"] = {"queue": "balrog", "platform": "c64", "character": "elf-priest", "started": t}
        (service.home / "runs" / "old" / queue.YIELD).unlink()
        service.balrog_yield()
        self.assertFalse((service.home / "runs" / "old" / queue.YIELD).exists())   # the focus plays: no yield

    def test_a_focus_game_between_two_of_its_own_or_a_game_just_begun_makes_no_yield(self) -> None:
        """C64 Balrog, 2026-11-23: a clvl 32 Half-Elf Warrior's games ended in
        town 7 seconds after each start, as focus games ended and restarted
        around it (26 ends in 12 minutes), and its checkpoint stood 28 hours.
        A focus character a tick from its next game is not short, and a game
        outside the focus plays FOCUS_YIELD_MIN_S before it yields."""
        service = self.service(4, 2)
        service.config.update(balrog_characters=["elf-priest"], balrog_focus_workers=1)
        balrog = service.balrog
        for combo in ("human-paladin", "half-elf-warrior", "elf-priest"):
            balrog.graduate("c64", combo, {})
        t = time.time()
        balrog.state["items"]["c64/elf-priest"]["last"] = {"ended": t - 5}   # its game just ended
        service.running = {
            "old": {"queue": "balrog", "platform": "c64", "character": "human-paladin", "started": t - 1200},
            "new": {"queue": "balrog", "platform": "c64", "character": "half-elf-warrior", "started": t - 7}}
        service.balrog_yield()
        self.assertFalse((service.home / "runs" / "old" / queue.YIELD).exists())   # a tick from its next game
        balrog.state["items"]["c64/elf-priest"]["last"] = {"ended": t - 120}  # short for two minutes
        del service.running["old"]
        service.balrog_yield()
        self.assertFalse((service.home / "runs" / "new" / queue.YIELD).exists())   # 7 seconds in: plays on
        service.running["new"]["started"] = t - queue.FOCUS_YIELD_MIN_S - 1
        service.balrog_yield()
        self.assertTrue((service.home / "runs" / "new" / queue.YIELD).exists())

    def test_characters_at_the_focus_level_join_the_focus_on_their_own(self) -> None:
        """Maintainer, 2026-11-21: "putting the higher level games at the
        head of the queue is important for forward progress with limited
        machine resources". With balrog_focus_min_clvl, each character whose
        start reaches it is in the focus with a slot of its own, and the
        others yield for it as for a named one."""
        service = self.service(4, 2)
        balrog = service.balrog
        for combo in ("human-paladin", "human-priest", "elf-priest"):
            balrog.graduate("c64", combo, {})
        balrog.state["items"]["c64/elf-priest"]["start"] = {"run": "r", "clvl": 37, "xp": 1, "set": 1}
        balrog.state["items"]["c64/human-priest"]["start"] = {"run": "s", "clvl": 30, "xp": 1, "set": 1}
        self.assertEqual(service.balrog_focus(), ((), 0))                  # not set: no focus
        service.config.update(balrog_focus_min_clvl=36)
        self.assertEqual(service.balrog_focus(), (("elf-priest",), 1))
        service.config.update(balrog_characters=["human-paladin"], balrog_focus_workers=1)
        self.assertEqual(service.balrog_focus(), (("human-paladin", "elf-priest"), 2))   # named and reached
        service.config.update(balrog_characters=[], balrog_focus_workers=0)
        t = time.time()
        balrog.state["items"]["c64/elf-priest"]["graduated"] = {"ended": t - 60}
        service.running = {
            "old": {"queue": "balrog", "platform": "c64", "character": "human-paladin", "started": t - 1200},
            "new": {"queue": "balrog", "platform": "c64", "character": "human-priest", "started": t - 600}}
        service.balrog_yield()
        self.assertTrue((service.home / "runs" / "old" / queue.YIELD).exists())    # yields for the L37

    def test_a_checkpoint_waits_for_a_character_out_of_danger(self) -> None:
        """2026-11-15: the C64 Human Warrior's clvl 10 checkpoint was taken on
        its arrival in town poisoned, and all 1,722 of its restores died 14
        steps in."""
        self.assertTrue(queue.checkpoint_safe(64, 64, False))
        self.assertTrue(queue.checkpoint_safe(32, 64, False))
        self.assertFalse(queue.checkpoint_safe(31, 64, False))
        self.assertFalse(queue.checkpoint_safe(64, 64, True))   # poisoned, whatever the HP

    def test_a_start_whose_restores_die_at_once_plays_from_level_1(self) -> None:
        """2026-11-15: 1,722 restores of one start died 14 steps in; a start
        that dies within DOOMED_STEPS DOOMED_DEATHS times in a row is retired,
        as a save that does not load is."""
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        start = item["start"]
        start["step"] = 24_101
        for n in range(queue.DOOMED_DEATHS - 1):
            service.balrog.fell_short(self.balrog_record(f"q{n}", steps=24_115), {"resume": start})
        service.balrog.fell_short(self.balrog_record("long", steps=24_101 + queue.DOOMED_STEPS), {"resume": start})
        self.assertEqual(start["quick_deaths"], 0)                       # a death further in: the count starts again
        for n in range(queue.DOOMED_DEATHS - 1):
            service.balrog.fell_short(self.balrog_record(f"r{n}", steps=24_115), {"resume": start})
        self.assertFalse(service.balrog.doomed(start))
        self.assertTrue(service.start_balrog())                          # one short: from the start
        job = next(j for j in service.running.values() if j["queue"] == "balrog")
        self.assertEqual(job["resume"]["run"], start["run"])
        service.running.clear()
        service.balrog.fell_short(self.balrog_record("last", steps=24_115), {"resume": start})
        self.assertTrue(service.balrog.doomed(start))
        self.assertTrue(service.start_balrog())
        job = next(j for j in service.running.values() if j["queue"] == "balrog")
        self.assertNotIn("resume", job)                                  # a new character
        self.assertIsNone(item["start"])
        self.assertEqual(item["retired_starts"][0]["run"], start["run"])

    def test_a_win_through_checkpoints_counts(self) -> None:
        balrog = self.balrog()
        balrog.graduate("c128", "elf-priest", {})
        balrog.finish(self.balrog_record("w", "reached", clvl=40, max_dlvl=50,
                                         resumed_from={"run": "r1-clvl39", "restores": 7}))
        item = balrog.state["items"]["c128/elf-priest"]
        self.assertEqual(item["won"], 1)
        self.assertEqual([(w["id"], w["restores"]) for w in item["wins"]], [("w", 7)])

    def test_a_newer_graduate_keeps_the_chain(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 27, 350_000)
        service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]})
        service.balrog.set_start({**self.balrog_record("m7b", "reached"), "id": "m7b"}, {"run": "m7b", "save": "x"})
        self.assertEqual(item["start"]["run"], "b1-clvl27")
        self.assertEqual([s["run"] for s in item["start_history"]], ["m7b"])   # the base a step back reaches

    def test_retention_keeps_the_chains_starts(self) -> None:
        service = self.service(4, 2)
        item = self.c128_graduate(service)
        self.checkpoint_run(service, "b1", 27, 350_000)
        service.balrog_checkpoint(self.balrog_record("b1"), {"build": "b0", "resume": item["start"]})
        (service.home / "balrog" / "gone").mkdir()
        service.last_sweep = 0.0
        service.sweep()
        self.assertEqual(sorted(p.name for p in (service.home / "balrog").iterdir()), ["b1-clvl27", "m7"])

    def test_level_40_before_the_balrog(self) -> None:
        """Maintainer, 2026-11-02: character level 38-40 (really 40), then
        the Balrog. A graduate at level 25 does not go below DL22."""
        from moria_playtest.brain import ready_level
        from moria_playtest.goals import GOALS
        goal = GOALS["balrog"]
        def ready(dlvl: int) -> int:
            return ready_level(dlvl, goal.ready_margin, goal.ready_taper)
        self.assertEqual(max(d for d in range(1, 101) if ready(d) <= 25), 22)
        self.assertEqual(max(d for d in range(1, 101) if ready(d) <= 39), 36)
        self.assertEqual(ready(50), 40)

    def test_a_saved_brain_gains_the_attributes_newer_code_adds(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import load_brain, save_brain
        with tempfile.TemporaryDirectory() as tmp:
            snap = Path(tmp) / "s.vsf"
            brain = Brain(for_character(GOALS["deep"], "elf-priest"))
            del brain.restock_wait, brain.magic.known, brain.level.bumped   # as an older bot saved it
            brain.clw = 5
            self.assertTrue(save_brain(brain, snap))
            loaded = load_brain(snap, for_character(GOALS["balrog"], "elf-priest"))
        self.assertEqual(loaded.clw, 5)
        self.assertEqual((loaded.restock_wait, loaded.magic.known, loaded.level.bumped),
                         (Brain(GOALS["deep"]).restock_wait, {}, {}))

    def test_a_saved_brain_gains_the_keys_newer_code_adds_to_its_counts(self) -> None:
        """C64 Balrog, 2026-11-13: the Potion of Healing counter (brain.strong)
        was new; a Gnome Rogue's and an Elf Mage's saved brains had strong
        without it, and every resume ended in KeyError('Potion of Healing') at
        the Black Market, 400 runs each in two hours."""
        from moria_playtest.brain import CCW, HEALING, Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.session import load_brain, save_brain
        with tempfile.TemporaryDirectory() as tmp:
            snap = Path(tmp) / "s.vsf"
            brain = Brain(for_character(GOALS["balrog"], "gnome-rogue"))
            del brain.strong[HEALING]                                     # as the older bot saved it
            brain.strong[CCW] = 7
            self.assertTrue(save_brain(brain, snap))
            loaded = load_brain(snap, for_character(GOALS["balrog"], "gnome-rogue"))
        self.assertEqual((loaded.strong[CCW], loaded.strong[HEALING]), (7, 0))

    def test_a_saved_brain_without_motion_attribute_loads_and_backfills(self) -> None:
        """Old-bot checkpoints (before MotionLore) lack brain.motion entirely;
        load_brain must backfill Brain before reading brain.motion."""
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.knowledge import MotionLore
        from moria_playtest.session import load_brain, save_brain
        with tempfile.TemporaryDirectory() as tmp:
            snap = Path(tmp) / "old.vsf"
            brain = Brain(for_character(GOALS["balrog"], "human-warrior"))
            del brain.motion, brain._moves_version
            self.assertTrue(save_brain(brain, snap))
            loaded = load_brain(snap, for_character(GOALS["balrog"], "human-warrior"))
            self.assertIsInstance(loaded.motion, MotionLore)
            self.assertEqual(loaded.motion.cadence_by_name, {})
            self.assertIsNone(loaded._moves_steps)
            self.assertEqual(loaded._moves_version, -1)

            snap2 = Path(tmp) / "partial.vsf"
            brain2 = Brain(for_character(GOALS["balrog"], "human-warrior"))
            del brain2.motion.cadence_by_name
            self.assertTrue(save_brain(brain2, snap2))
            loaded2 = load_brain(snap2, for_character(GOALS["balrog"], "human-warrior"))
            self.assertEqual(loaded2.motion.cadence_by_name, {})

    def test_a_game_without_a_level_for_level_steps_ends(self) -> None:
        from moria_playtest.goals import GOALS
        from moria_playtest.session import LevelWatch
        watch = LevelWatch()
        self.assertIsNone(watch.note(0, 18, 2, 150_000))
        self.assertIsNone(watch.note(149_999, 18, 2, 150_000))
        self.assertIsNone(watch.note(149_999, 19, 2, 150_000))          # a level restarts the count
        self.assertIsNone(watch.note(299_998, 19, 2, 150_000))
        self.assertIn("clvl 19 on DL2", watch.note(299_999, 19, 2, 150_000))
        self.assertIsNone(LevelWatch().note(10**7, 18, 2, 0))           # 0: never
        self.assertEqual(GOALS["deep"].level_steps, 150_000)
        self.assertEqual(GOALS["balrog"].level_steps, 0)

    def test_the_bot_comes_from_its_own_snapshot_the_game_from_its_build(self) -> None:
        """Maintainer, 2026-11-23: "have the playtesting logic come from the
        working branch ... ONLY the build queue etc should come off of game
        commits". A bot snapshot joins a game build as a build of its own:
        the game's files linked, playtest/ the bot's, newer than both, and
        the build queue's coverage goes on with it."""
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            game = home / "builds" / "abc123"
            (game / "build").mkdir(parents=True)
            (game / "build" / "moria8-c64.d64").write_text("disk")
            (game / "playtest" / "moria_playtest").mkdir(parents=True)
            (game / "playtest" / "moria_playtest" / "brain.py").write_text("old bot")
            queue.write_json(game / "build.json", {"id": "abc123", "commit": "c", "platforms": ["c64"], "built": 100.0})
            self.assertEqual(queue.with_bot("abc123", home), "abc123")             # no bot made: the game build
            bot = home / "bots" / "b1" / "playtest" / "moria_playtest"
            bot.mkdir(parents=True)
            (bot / "brain.py").write_text("new bot")
            queue.write_json(home / "bot.json", {"id": "b1", "made": 200.0})
            combined = queue.with_bot("abc123", home)
            self.assertEqual(combined, "abc123-bot-b1")
            out = home / "builds" / combined
            self.assertEqual((out / "playtest" / "moria_playtest" / "brain.py").read_text(), "new bot")
            self.assertEqual((out / "build" / "moria8-c64.d64").read_text(), "disk")   # the game's, linked
            self.assertTrue((out / "build").is_symlink())
            meta = queue.build_meta(combined, home)
            self.assertEqual((meta["game"], meta["bot"], meta["built"], meta["platforms"]), ("abc123", "b1", 100.0, ["c64"]))
            # Ordered by game, then bot: an older game with the new bot is not newer.
            old = home / "builds" / "old999"
            (old / "build").mkdir(parents=True)
            (old / "playtest").mkdir()
            queue.write_json(old / "build.json", {"id": "old999", "commit": "o", "platforms": ["c64"], "built": 50.0})
            stale = queue.with_bot("old999", home)
            self.assertLess(queue.build_order(queue.build_meta(stale, home)), queue.build_order(meta))
            self.assertLess(queue.build_order(queue.build_meta("abc123", home)), queue.build_order(meta))
            self.assertEqual(queue.with_bot(combined, home), combined)            # made once
            queue.write_json(home / "bot.json", {"id": "b2", "made": 300.0})
            (home / "bots" / "b2" / "playtest").mkdir(parents=True)
            self.assertEqual(queue.with_bot(combined, home), "abc123-bot-b2")     # the same game, the next bot
            service = self.service(4, 2)
            service.home = home
            service.ci_build = service.build_id = combined
            service.buildq.platform("c64")["build"] = combined
            service.refresh_bot()
            self.assertEqual((service.ci_build, service.build_id), ("abc123-bot-b2", "abc123-bot-b2"))
            self.assertEqual(service.buildq.platform("c64")["build"], "abc123-bot-b2")   # coverage goes on

    def test_features_count_each_item_used_by_its_verb(self) -> None:
        """Maintainer, 2026-11-23: "I want to know that every spell/prayer has
        been used, every item, and every monster has been encountered". The
        trace names each item picked at a use prompt: counted by verb, its
        bonuses and charges left off; a drop is not a use."""
        import gzip, json, tempfile
        rows = [
            {"layer": "quaff", "reason": "hurt: drink Healing", "msg": ""},
            {"layer": "prompt", "reason": "list the items", "msg": "Quaff which potion (a-i)?"},
            {"layer": "prompt", "reason": "pick Potion of Healing", "msg": "Inventory | ---------"},
            {"layer": "gear", "reason": "wield it", "msg": ""},
            {"layer": "prompt", "reason": "list", "msg": "Wear which item (a-c)?"},
            {"layer": "prompt", "reason": "pick Heavy Crossbow (+4,+7)", "msg": "Inventory"},
            {"layer": "aim", "reason": "aim", "msg": "Aim which wand (a-a)?"},
            {"layer": "prompt", "reason": "pick Wand of Lightning Balls (5 charges)", "msg": ""},
            {"layer": "pray", "reason": "pray Magic Missile", "msg": "Spell book (a-c)?"},
            {"layer": "prompt", "reason": "the book Beginners-Magick", "msg": "Spell book (a-c)?"},
            {"layer": "prompt", "reason": "pray Magic Missile", "msg": "Cast which? (a-e, ESC)"},
            {"layer": "pray", "reason": "pray Bless", "msg": "Prayer book (a-d)?"},
            {"layer": "prompt", "reason": "the book Words of Wisdom", "msg": "Prayer book (a-d)?"},
            {"layer": "shoot", "reason": "fire the Heavy Crossbow at 'p'", "msg": ""},
            {"layer": "prompt", "reason": "direction for the pending action", "msg": "Direction?"},
            {"layer": "shoot", "reason": "fire the Sling at 'k'", "msg": ""},
            {"layer": "prompt", "reason": "direction", "msg": "Direction? | the Iron Shot hits the Kobold"},
            {"layer": "drop", "reason": "drop junk", "msg": "Drop which item (a-c)?"},
            {"layer": "prompt", "reason": "pick Rusty Chain Mail [32,-5]", "msg": ""},
        ]
        with tempfile.TemporaryDirectory() as tmp:
            trace = Path(tmp) / "trace.jsonl.gz"
            with gzip.open(trace, "wt") as handle:
                handle.writelines(json.dumps(r) + "\n" for r in rows)
            uses = queue.features(trace)["uses"]
        self.assertEqual(uses, {"Potion of Healing": {"Quaff": 1}, "Heavy Crossbow": {"Wear": 1},
                                "Wand of Lightning Balls": {"Aim": 1}, "Spellbook Beginners-Magick": {"Cast": 1},
                                "Holy Book of Prayers Words of Wisdom": {"Pray": 1}, "Bolt": {"Fire": 1},
                                "Iron Shot": {"Fire": 1}})

    def test_a_balrog_game_with_neither_xp_nor_depth_changed_ends(self) -> None:
        """C64 Balrog, 2026-11-23: a clvl 37 Paladin walked one 20-square lap
        on DL37 for 2.4 million steps overnight, its XP and depth unchanged:
        the Balrog goal has no level_steps (a clvl 39 goes hours between
        levels), and nothing else ended it."""
        from moria_playtest.goals import GOALS
        from moria_playtest.session import LevelWatch
        watch = LevelWatch()
        self.assertEqual(GOALS["balrog"].stuck_steps, 100_000)
        self.assertIsNone(watch.stuck(0, 1_575_138, 37, 100_000))
        self.assertIsNone(watch.stuck(99_999, 1_575_138, 37, 100_000))
        self.assertIsNone(watch.stuck(99_999, 1_575_200, 37, 100_000))   # a kill restarts the count
        self.assertIsNone(watch.stuck(199_998, 1_575_200, 38, 100_000))  # so does a new level
        self.assertIn("1575200 XP on DL38", watch.stuck(299_998, 1_575_200, 38, 100_000))
        self.assertIsNone(LevelWatch().stuck(10**7, 5, 2, 0))           # 0: never
        self.assertEqual(GOALS["deep"].stuck_steps, 0)

    def test_a_loop_is_named_once_a_stay(self) -> None:
        """Maintainer, 2026-11-03: loops should be obvious. One square entered
        LOOP_RECENT times within LOOP_WINDOW steps is named once a stay on a
        level, with the decisions that kept coming back; exploring is not."""
        from moria_playtest.session import LOOP_RECENT, LoopWatch
        watch = LoopWatch()
        named = [watch.note(step, 2, (5, 5) if step % 2 else (6, 5), "rest", "hurt: back away")
                 for step in range(1, 2 * LOOP_RECENT + 10)]
        found = [n for n in named if n]
        self.assertEqual(len(found), 1)
        self.assertIn("on DL2: rest: hurt: back away", found[0])
        walk = LoopWatch()
        self.assertFalse(any(walk.note(step, 3, (step, 5), "explore", "edge") for step in range(5000)))
        self.assertIsNotNone(next(n for n in (watch.note(9000 + k, 3, (5, 5) if k % 2 else (6, 5), "rest", "x")
                                              for k in range(2 * LOOP_RECENT + 10)) if n))   # a new stay: named again

    def test_a_restored_game_goes_on_counting_its_steps(self) -> None:
        """M8, 2026-11-02: a new emulator counted game steps from 0, so the
        brain's town-trip timers, set at the graduate's steps, were hundreds
        of thousands of steps away."""
        from moria_playtest.worker import Snapshot, Worker

        class Fake:
            step = 0
            seed = 0

            def undump(self, path: Path) -> str:
                return f"step {self.step}"
        worker = Worker.__new__(Worker)
        worker.restarts, game = 0, Fake()
        worker._spawn = lambda autostart: game   # type: ignore[method-assign]
        obs = worker.restore(Snapshot(Path("s.vsf"), {"seed": 7, "step": 251110}))
        self.assertEqual((obs, game.step, game.seed), ("step 251110", 251110, 7))

    def test_the_goal_is_the_winner_flag(self) -> None:
        from moria_playtest.goals import GOALS
        goal = GOALS["balrog"]
        self.assertTrue(goal.reached(mock.Mock(game_flags=0x04)))
        self.assertFalse(goal.reached(mock.Mock(game_flags=0x01)))
        self.assertEqual(goal.target_dlvl, 100)

    def test_readiness_tops_out_at_level_40(self) -> None:
        taper = (12, 30, 25)
        levels = [ready_level(d, 3, taper) for d in range(1, 101)]
        self.assertEqual(levels, sorted(levels))
        self.assertEqual(ready_level(30, 3, taper), 25)   # the deep goal's curve is unchanged
        self.assertEqual(max(levels), 40)


class ProcAliveTest(unittest.TestCase):
    def test_a_run_is_known_by_its_id_wherever_home_lives(self) -> None:
        """A run started before HOME moved (var/playtest-queue to var/moria8)
        is still alive; a suffixed id is another run."""
        import subprocess
        import sys
        proc = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)",
                                 "/x/var/playtest-queue/runs/20261101-1-main-c64-elf-priest-5"])
        self.addCleanup(proc.wait)
        self.addCleanup(proc.kill)
        cmdline = Path(f"/proc/{proc.pid}/cmdline")
        for _ in range(500):   # until the child has exec'd (until then it shows the parent's)
            if b"time.sleep" in cmdline.read_bytes():
                break
            queue.time.sleep(0.01)
        self.assertTrue(queue.proc_alive(proc.pid, "/x/var/moria8/runs/20261101-1-main-c64-elf-priest-5"))
        self.assertFalse(queue.proc_alive(proc.pid, "/x/var/moria8/runs/20261101-1-main-c64-elf-priest-5-2"))
        self.assertFalse(queue.proc_alive(proc.pid, "/x/var/moria8/runs/20261101-1-main-c64-elf-priest"))


class AdoptTest(unittest.TestCase):
    def test_a_run_gone_before_the_service_started_is_not_counted(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "queue.json").write_text("{}")
            q = queue.Queue("deep", home)
            combo = q.take("c64", "r1")
            q.save()
            job = {"id": "r1", "queue": "main", "platform": "c64", "character": combo, "goal": "deep",
                   "seed": 5, "pid": 999_999_999, "slot": 0, "paused": False, "started": 1, "build": "b"}
            queue.write_json(home / "running.json", {"r1": job})
            service = queue.Service(home, home / "queue.json")
            with mock.patch.object(queue.time, "sleep"):
                service.reap(q, {}, adopting=True)
            self.assertEqual(q.head("c64"), combo)
            self.assertEqual(q.platform("c64")["items"][combo]["runs"], 0)
            self.assertIn('"abandoned"', (home / "runs.jsonl").read_text())
            res = queue.read_json(home / "runs" / "r1" / "result.json")
            self.assertEqual(res["outcome"], "abandoned")
            self.assertEqual(res["findings"], [])

    def test_a_run_gone_during_service_records_an_error_finding(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "queue.json").write_text("{}")
            q = queue.Queue("deep", home)
            combo = q.take("c64", "r1")
            q.save()
            job = {"id": "r1", "queue": "main", "platform": "c64", "character": combo, "goal": "deep",
                   "seed": 5, "pid": 999_999_999, "slot": 0, "paused": False, "started": 1, "build": "b"}
            queue.write_json(home / "running.json", {"r1": job})
            service = queue.Service(home, home / "queue.json")
            with mock.patch.object(queue.time, "sleep"):
                service.reap(q, {}, adopting=False)
            res = queue.read_json(home / "runs" / "r1" / "result.json")
            self.assertEqual(res["outcome"], "error")
            self.assertEqual(res["findings"], ["error: run process exited without a result (see r1/run.log)"])


if __name__ == "__main__":
    unittest.main()


class CastLedgerTest(unittest.TestCase):
    """M7 criterion 2: each cast is recorded, and its effect only when
    something came of it (a message of its own, a move, a heal)."""

    def cast(self, name: str, after: str, moved: bool = False, hp: int = 10, signature=None) -> dict:
        import dataclasses
        from moria_playtest.game import Mode
        from moria_playtest.magic import Magic, Prayer
        from test_m1 import command_obs
        magic = Magic("mage")
        magic.signature = (0, 0, 0)
        magic.known[name] = Prayer("a", 1, 1, "Beginners-Magick")
        magic.wanted, magic.current = name, "Beginners-Magick"
        magic.listed_books.add("Beginners-Magick")
        which = dataclasses.replace(command_obs(hp=10, mhp=20), mode=Mode.SPELL, stage="which")
        which.rows[0] = "Cast which? (a-a, ESC)".ljust(40)
        magic.prompt(which)
        done = command_obs(hp=hp, mhp=20, pos=(11, 5) if moved else (10, 5))
        done.rows[0] = after.ljust(40)
        magic.watch_cast(done, signature or (0, 0, 0))
        return magic.ledger[name]

    def test_a_message_is_the_effect(self) -> None:
        entry = self.cast("Light Area", "The area fills with light.")
        self.assertEqual((entry["cast"], entry["effect"], entry["failed"]), (1, 1, 0))
        self.assertEqual(entry["evidence"], "The area fills with light.")

    def test_a_failed_or_fizzled_cast_is_not(self) -> None:
        self.assertEqual(self.cast("Light Area", "Your spell fails.")["failed"], 1)
        self.assertEqual(self.cast("Magic Missile", "Your spell fizzles out.")["effect"], 0)

    def test_a_move_or_a_heal_without_a_message(self) -> None:
        self.assertEqual(self.cast("Phase Door", "", moved=True)["evidence"], "moved")
        self.assertEqual(self.cast("Cure Light Wounds", "", hp=15)["evidence"], "healed")
        self.assertEqual(self.cast("Detect Monsters", "")["effect"], 0)
        self.assertEqual(self.cast("Find Traps", "", signature=(2, 0, 0))["evidence"], "traps shown")

    def test_a_hit_below_the_direction_prompt(self) -> None:
        import dataclasses
        from moria_playtest.game import Mode
        from moria_playtest.magic import Magic, Prayer
        from test_m1 import command_obs
        magic = Magic("mage")
        magic.signature = (0, 0, 0)
        magic.known["Magic Missile"] = Prayer("a", 1, 1, "Beginners-Magick")
        magic.wanted, magic.current = "Magic Missile", "Beginners-Magick"
        magic.listed_books.add("Beginners-Magick")
        which = dataclasses.replace(command_obs(), mode=Mode.SPELL, stage="which")
        magic.prompt(which)
        more = dataclasses.replace(command_obs(), mode=Mode.DISMISS, stage="more")
        more.rows[0] = "Direction?                        -more-"
        more.rows[1] = "Your spell hits the Giant White Centipede."
        magic.watch_cast(more)
        magic.watch_cast(command_obs(), (0, 0, 0))
        self.assertEqual(magic.ledger["Magic Missile"]["evidence"], "Your spell hits the Giant White Centipede.")

    def test_a_creatures_doing_is_not_the_spells(self) -> None:
        self.assertEqual(self.cast("Magic Missile", "The White Icky-Thing hits you.")["effect"], 0)
        self.assertEqual(self.cast("Magic Missile", "The Kobold dies. The Jackal bites you.")["evidence"],
                         "The Kobold dies.")

    def test_every_class_spell_list_comes_from_the_sources(self) -> None:
        from moria_playtest import knowledge
        counts = {c: sum(level <= 25 for level in knowledge.spells(c).values())
                  for c in ("mage", "priest", "rogue", "ranger", "paladin")}
        self.assertEqual(counts, {"mage": 28, "priest": 29, "rogue": 11, "ranger": 24, "paladin": 24})


class GroupCasterTest(unittest.TestCase):
    """M7 queue (tactic group_casters): three Orc Shamans, each alone too weak to worry about, took
    a 56-HP level-13 Elf Mage from 24 HP to dead in two turns. On the deep
    goal ``leave_caster`` adds up every caster in view."""

    def decide(self, goal: str, shamans: int) -> str:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        brain = Brain(GOALS[goal])
        brain.food = 3
        view = town_view((5, 5), (12, 5), dlvl=10, stairs_type=0xA)   # within RETREAT_RANGE
        view.creatures = {(5 + 8, 13 + i): Creature("o", 9) for i in range(shamans)}
        return brain.decide(command_obs(pos=(5, 5), dlvl=10, clvl=13, hp=60, mhp=60), view).layer

    def test_a_pack_of_casters_is_left(self) -> None:
        self.assertNotEqual(self.decide("deep", 1), "leave-caster")   # two casts (48) cannot kill 60 HP
        self.assertEqual(self.decide("deep", 3), "leave-caster")

    def test_other_goals_keep_their_frozen_rule(self) -> None:
        self.assertNotEqual(self.decide("clvl10", 3), "leave-caster")


class HealBeforeCureTest(unittest.TestCase):
    """M7 queue (tactic heal_first): a Gnome Priest prayed Neutralize Poison twice
    beside a Black Mamba from 29 HP and died; the heal comes first."""

    def decide(self, goal: str, hp: int, creature: tuple[str, int] = ("R", 9),
               *, fast: bool = False) -> str:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.magic import Prayer
        from moria_playtest.view import Creature
        from test_m1 import command_obs, observe_fast, town_view
        brain = Brain(dataclasses.replace(GOALS[goal], klass="priest"))
        brain.food = 3
        brain.magic.known = {"Cure Light Wounds": Prayer("b", 1, 1), "Neutralize Poison": Prayer("a", 6, 1)}
        brain.magic.study_due, brain.magic.listed = False, True
        brain.poisoned = True
        foe = Creature(*creature)
        if fast:
            observe_fast(brain, foe)
        view = town_view((5, 5), (12, 5), dlvl=12, stairs_type=0xA)
        view.creatures = {(6, 5): foe}
        obs = command_obs(pos=(5, 5), dlvl=12, clvl=15, hp=hp, mhp=60,
                          rows={23: f"HP:{hp}/60  MP:20/20 AC:20  AU:100"})
        return brain.decide(obs, view).reason

    def test_hurt_beside_a_creature_the_heal_comes_first(self) -> None:
        # A King Cobra (normal speed; VMS: 1d2 spit, 3d4 poison bite, against
        # AC 20 about 4 a turn) is one the heal outruns.
        self.assertIn("Cure Light Wounds", self.decide("deep", 25))
        # Not hurt: the poison is cured after the fight, as the cobra's next
        # bite poisons again (a level-37 Priest prayed Neutralize Poison seven
        # times beside a Ninja, C64 Balrog 2026-11-08); beside a creature that
        # does not poison, at once.
        self.assertNotIn("Neutralize Poison", self.decide("deep", 50))
        self.assertIn("Neutralize Poison", self.decide("deep", 50, ("p", 1)))
        self.assertIn("Neutralize Poison", self.decide("clvl10", 25))   # the frozen goals keep their order

    def test_no_heal_that_a_black_mamba_outruns(self) -> None:
        """M7 queue, 2026-11-02: a Black Mamba bites twice a turn (fast),
        more than Cure Light Wounds (3d3) heals; 45 characters healed beside
        one until they died. Fighting on at least hurts it."""
        self.assertEqual(self.decide("deep", 25, ("R", 12), fast=True), "attack adjacent 'R'")


class FastCreatureTest(unittest.TestCase):
    """M7 queue (tactic fight_fast): a Gnome Rogue ran from a Black Mamba on the
    turns it missed and died with its potions drunk; it fights instead."""

    def test_a_fast_creature_close_is_not_run_from(self) -> None:
        from moria_playtest import knowledge
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs, observe_fast, town_view
        mamba = knowledge.kinds_by_name()["Black Mamba"]
        layers = {}
        for goal in ("deep", "clvl10"):
            brain = Brain(GOALS[goal])
            brain.food = 3
            observe_fast(brain, Creature(*mamba))
            view = town_view((5, 5), (12, 5), dlvl=13, stairs_type=0xA)
            view.creatures = {(6, 6): Creature(*mamba)}
            layers[goal] = brain.decide(command_obs(pos=(5, 5), dlvl=13, clvl=16, hp=40, mhp=103), view).layer
        self.assertNotEqual(layers["deep"], "retreat")
        self.assertEqual(layers["clvl10"], "retreat")


class SlowKindTest(unittest.TestCase):
    """M8, 2026-11-02: a level-25 Halfling fought an Iron Golem (slow, 80d8,
    AC 99) to the death with no stairs known: walking away judged 'g' by
    glyph, and a Ghoul drawn the same is not slow."""

    def test_walks_away_from_a_slow_kind_whose_glyph_is_shared(self) -> None:
        from moria_playtest import knowledge
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from moria_playtest.view import Creature
        from test_m1 import command_obs, observe_normal, observe_slow, town_view
        golem = knowledge.kinds_by_name()["Iron Golem"]
        flesh_golem = knowledge.kinds_by_name()["Flesh Golem"]
        brain = Brain(for_character(GOALS["balrog"], "halfling-warrior"))
        brain.food = 20
        observe_slow(brain, Creature(*golem))
        observe_normal(brain, Creature(*flesh_golem))
        self.assertTrue(brain.slow(Creature(*golem)))
        self.assertFalse(brain.slow(Creature(*flesh_golem), by_glyph=True))
        view = town_view((10, 10), (40, 40), dlvl=22)   # no stairs known
        view.creatures = {(11, 10): Creature(*golem)}
        obs = command_obs(pos=(10, 10), dlvl=22, clvl=25, hp=100, mhp=207,
                          rows={23: "HP:100/207  MP:0/0  AC:40  AU:100"})
        brain.track(obs, view)
        decision = brain.decide(obs, view)
        self.assertEqual((decision.layer, decision.reason), ("retreat", "walk away from a slower creature"))
        # The blocker clear_way went to kill is no threat to walk from
        # (2026-11-06: two C128 games stepped between the two, a ',').
        brain.level.clear_target = (11, 10)
        self.assertNotEqual(getattr(brain.retreat(obs, view), "reason", None), "walk away from a slower creature")


class CautionReadinessTest(unittest.TestCase):
    """The danger, caution, readiness and memory rules (maintainer,
    2026-11-03). Expected values come from the rules as decided, not from
    the bot's code."""

    def setUp(self) -> None:
        from moria_playtest import knowledge
        from moria_playtest.view import Creature
        self.kobold = Creature("k", 1)                                  # VMS Kobold: 1d6 bite, normal speed
        self.mamba = Creature(*knowledge.kinds_by_name()["Black Mamba"])   # fast, 4d4 bite

    def brain(self, character: str = "human-warrior"):  # type: ignore[no-untyped-def]
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        brain = Brain(for_character(GOALS["deep"], character))
        brain.food = 10
        return brain

    def test_with_no_way_out_a_potion_that_outlasts_the_turn_is_drunk(self) -> None:
        # 2026-11-04: Mages at clvl 17-22 spent their mana, then fought to the
        # death holding five Cure Light Wounds.
        from test_m1 import command_obs, observe_fast, town_view
        mage = self.brain("elf-mage")
        observe_fast(mage, self.mamba)
        mage.clw, mage.phase = 5, 0
        view = town_view((5, 5), (30, 30), dlvl=15)
        view.creatures = {(6, 5): self.mamba}                           # danger 32: 8 heals under a third
        mage.adjacent = [self.mamba]
        hurt = command_obs(pos=(5, 5), dlvl=15, clvl=20, hp=30, mhp=90, rows={23: "HP:30/90  MP:0/30 AU:100"})
        self.assertEqual(mage.quaff(hurt, view).layer, "quaff")
        mage.phase = 1                                                   # a way out: phase, not this potion
        self.assertIsNone(mage.quaff(hurt, view))

    def test_early_and_out_of_potions_goes_back_to_town(self) -> None:
        # 2026-11-04: eleven of twelve Kobold deaths at level 1-4 had drunk
        # their Cure Light Wounds and explored on.
        from test_m1 import command_obs
        priest = self.brain("elf-priest")
        broke = command_obs(dlvl=1, clvl=2, rows={23: "HP:10/10  MP:2/2 AC:10 AU:30"})
        rich = command_obs(dlvl=1, clvl=2, rows={23: "HP:10/10  MP:2/2 AC:10 AU:100"})
        self.assertFalse(priest.out_of_cures(broke))                       # not the gold for two
        self.assertTrue(priest.out_of_cures(rich))
        self.assertTrue(priest.needs_resupply(rich))
        priest.end_visit(rich)                                             # town had none: not straight back
        self.assertFalse(priest.needs_resupply(rich))
        priest.clw = 1
        self.assertFalse(priest.out_of_cures(rich))
        self.assertFalse(priest.out_of_cures(command_obs(dlvl=1, clvl=5, rows={23: "AU:100"})))

    def test_an_early_caster_keeps_potion_gold_before_word_of_recall(self) -> None:
        # 2026-11-04: Elf Priests paid 160 of 238 gold for Word of Recall at
        # level 1 and died at level 1-4 holding no potions.
        from moria_playtest.brain import CLW_GOLD, CLW_RESERVE
        from test_m1 import command_obs
        priest, warrior = self.brain("elf-priest"), self.brain("human-warrior")
        early, later = command_obs(dlvl=0, clvl=1), command_obs(dlvl=0, clvl=5)
        self.assertEqual(priest.early_potion_gold(early), CLW_RESERVE * CLW_GOLD)
        self.assertEqual(priest.early_potion_gold(later), 0)
        self.assertEqual(warrior.early_potion_gold(early), 0)
        priest.clw = CLW_RESERVE
        self.assertEqual(priest.early_potion_gold(early), 0)

    def test_after_a_phase_the_bot_makes_for_the_stairs(self) -> None:
        # 2026-11-04: a level-4 Elf Priest phased from an Orc at 5 HP, saw
        # nothing and explored straight back to it.
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        priest = self.brain("elf-priest")
        priest.phase = 1
        orc = Creature("o", 3)
        view = town_view((5, 5), (20, 5), dlvl=2, stairs_type=0xA)
        view.creatures = {(6, 5): orc}
        priest.adjacent = [orc]
        hurt = command_obs(pos=(5, 5), dlvl=2, clvl=4, hp=5, mhp=25)
        self.assertEqual(priest.phase_door(hurt, view).layer, "phase")
        after = town_view((12, 5), (20, 5), dlvl=2, stairs_type=0xA)   # landed, nothing in view
        priest.adjacent = []
        decision = priest.retreat(command_obs(pos=(12, 5), dlvl=2, clvl=4, hp=6, mhp=25), after)
        self.assertEqual((decision.layer, priest.level.retreat_to), ("retreat", (20, 5)))

    def test_danger_counts_reach_speed_and_breeders(self) -> None:
        from test_m1 import command_obs, observe_fast, town_view
        brain = self.brain()
        observe_fast(brain, self.mamba)
        obs = command_obs(pos=(5, 5), dlvl=3, clvl=5, hp=40, mhp=40)
        view = town_view((5, 5), (40, 40), dlvl=3)
        view.creatures = {(6, 5): self.kobold}
        self.assertEqual(brain.danger((5, 5), view, obs), 6)          # beside: 1d6 at its most
        self.assertEqual(brain.danger((4, 5), view, obs), 0)          # two off, normal speed: cannot reach
        view.creatures = {(7, 5): self.mamba}
        self.assertEqual(brain.danger((5, 5), view, obs), 16)         # two off, fast: steps in, strikes once
        view.creatures = {(6, 5): self.mamba}
        self.assertEqual(brain.danger((5, 5), view, obs), 32)         # beside: strikes twice

    def test_back_away_only_from_a_slower_creature(self) -> None:
        """2026-11-03: backing away from a Kobold (as fast as the player) gave
        up every attack while it followed and bit; half the early deaths of a
        run without the leash had done so. Only a slower creature is backed
        away from, to a square out of its reach."""
        from moria_playtest.view import DIRS, Creature
        from test_m1 import command_obs, observe_slow, town_view
        brain = self.brain()
        view = town_view((5, 5), (40, 40), dlvl=2)
        view.creatures = {(6, 5): self.kobold}
        obs = command_obs(pos=(5, 5), dlvl=2, clvl=3, hp=12, mhp=30)        # danger 6 > 0.4 x 12
        self.assertIsNone(brain.caution(obs, view))                         # as fast: no backing away
        snake = Creature("R", 2)                                            # Large Black Snake: slow
        observe_slow(brain, snake)
        view.creatures = {(6, 5): snake}
        hp = int(brain.danger((5, 5), view, obs) / 0.4) - 1                 # just over CAUTION_BACK
        obs = command_obs(pos=(5, 5), dlvl=2, clvl=3, hp=hp, mhp=30)
        decision = brain.caution(obs, view)
        self.assertEqual(decision.layer, "caution")
        step = next(d for d, k in DIRS.items() if k == decision.key)
        self.assertGreater(abs((5 + step[0]) - 6), 1)                       # out of its reach

    def test_readiness_wants_hp_and_supplies_by_class(self) -> None:
        from test_m1 import command_obs
        mage, warrior = self.brain("human-mage"), self.brain("human-warrior")
        for b in (mage, warrior):
            b.clw, b.recall = 2, 1
        self.assertFalse(warrior.prepared(command_obs(dlvl=1, clvl=2, hp=20, mhp=20), 2))   # DL2: 30 HP
        self.assertTrue(warrior.prepared(command_obs(dlvl=2, clvl=4, hp=50, mhp=50), 3))
        self.assertFalse(mage.prepared(command_obs(dlvl=2, clvl=4, hp=50, mhp=50), 3))      # Mage: clvl 11
        self.assertTrue(mage.prepared(command_obs(dlvl=2, clvl=11, hp=40, mhp=40), 3))
        self.assertTrue(mage.prepared(command_obs(dlvl=4, clvl=18, hp=57, mhp=57), 5))      # no HP floor past DL2
        self.assertFalse(mage.prepared(command_obs(dlvl=13, clvl=18, hp=90, mhp=90), 14))   # a Mage: five over from DL10
        self.assertTrue(mage.prepared(command_obs(dlvl=13, clvl=19, hp=90, mhp=90), 14))
        self.assertTrue(warrior.prepared(command_obs(dlvl=13, clvl=17, hp=150, mhp=150), 14))   # others: three
        warrior.clw = 1
        self.assertFalse(warrior.prepared(command_obs(dlvl=2, clvl=4, hp=50, mhp=50), 3))   # two cure potions
        warrior.clw, warrior.recall = 2, 0
        self.assertFalse(warrior.prepared(command_obs(dlvl=4, clvl=6, hp=60, mhp=60), 5))   # Word of Recall

    def test_a_weak_character_leaves_a_breeding_level_and_never_rests_near_one(self) -> None:
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        brain = self.brain()
        obs = command_obs(pos=(5, 5), dlvl=2, clvl=5, hp=20, mhp=40)
        view = town_view((5, 5), (40, 40), dlvl=2)
        view.creatures = {(20, 20): Creature("w", 1)}                  # a White Worm mass, far off
        brain.decide(obs, view)
        self.assertFalse(brain.level.scum)
        brain.level.breeders_seen.update({(21, 20): obs.step, (22, 20): obs.step})
        brain.decide(obs, view)
        self.assertTrue(brain.level.scum)                              # three seen below clvl 15
        near = town_view((5, 5), (40, 40), dlvl=2)
        brain.level.breeders_seen = {(12, 5): obs.step}                # 7 squares off, out of sight
        self.assertIsNone(brain.rest(obs, near))

    def test_a_mage_walks_to_melee_nothing(self) -> None:
        from test_m1 import command_obs, town_view
        obs = command_obs(pos=(5, 5), dlvl=1, clvl=5, hp=30, mhp=30)
        view = town_view((5, 5), (40, 40), dlvl=1)
        view.types[5 * 80 + 2] = 0xA
        view.creatures = {(8, 5): self.kobold}
        self.assertIsNone(self.brain("human-mage").hunt(obs, view))
        self.assertIsNotNone(self.brain("human-warrior").hunt(obs, view))

    def test_paths_go_round_squares_a_creature_could_hurt_badly(self) -> None:
        from test_m1 import command_obs, town_view
        brain = self.brain()
        obs = command_obs(pos=(5, 5), dlvl=2, clvl=3, hp=10, mhp=30)
        view = town_view((5, 5), (9, 5), dlvl=2)
        view.creatures = {(7, 4): self.kobold}                         # 6 at most beside it: over 0.3 x 10
        brain.decide(obs, view)
        self.assertIn((6, 5), view.perilous)
        step = view.step_toward({(9, 5)}, avoid_monsters=True)
        self.assertGreater(chebyshev_from((5 + step[0], 5 + step[1]), (7, 4)), 1)

    def test_no_progress_for_long_forgets_what_was_remembered(self) -> None:
        from moria_playtest.brain import FORGET_STEPS
        from test_m1 import command_obs, town_view
        brain = self.brain()
        obs = command_obs(pos=(5, 5), dlvl=2, clvl=5, hp=40, mhp=40)
        brain.track(obs, town_view((5, 5), (40, 40), dlvl=2))
        brain.level.slow_seen[(20, 20)] = obs.step
        brain.level.loop_blocks[(6, 5)] = 3
        brain.level.bumped[(6, 5)] = obs.step + 100
        brain.level.since_progress = FORGET_STEPS - 1                  # this step makes 500
        brain.decide(obs, town_view((5, 5), (40, 40), dlvl=2))
        self.assertEqual((brain.level.slow_seen, brain.level.bumped), ({}, {}))
        self.assertEqual(brain.level.loop_blocks, {(6, 5): 3})          # a loop that returns is blocked longer
        # Once per 500 steps, not every step after: a block set now holds.
        brain.level.bumped[(7, 5)] = obs.step + 100
        brain.decide(obs, town_view((5, 5), (40, 40), dlvl=2))
        self.assertIn((7, 5), brain.level.bumped)

    def test_a_walk_up_keeps_its_staircase(self) -> None:
        from test_m1 import command_obs, town_view
        brain = self.brain()
        brain.food = 0.5                                               # short of food: heads up
        view = town_view((10, 5), (2, 5), dlvl=2, stairs_type=0xA)
        view.types[5 * 80 + 20] = 0xA                                   # a second up staircase, east
        obs = command_obs(pos=(10, 5), dlvl=2, clvl=5, hp=40, mhp=40)
        brain.level.up_target = (20, 5)                                # committed east earlier
        decision = brain.resupply(obs, view)
        self.assertEqual(decision.key, __import__("moria_playtest.view", fromlist=["DIRS"]).DIRS[(1, 0)])


def chebyshev_from(a: tuple[int, int], b: tuple[int, int]) -> int:
    return max(abs(a[0] - b[0]), abs(a[1] - b[1]))


class WandTest(unittest.TestCase):
    """Wands and staffs (maintainer, 2026-11-04: "this is a big gap"): kept,
    bought, aimed, and the Staff of Teleportation as the far escape."""

    def brain(self, character: str):  # type: ignore[no-untyped-def]
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        brain = Brain(for_character(GOALS["deep"], character))
        brain.food = 10
        return brain

    def test_charges_are_counted_from_buying_picking_up_and_the_pack(self) -> None:
        from moria_playtest.game import Mode
        from test_m1 import command_obs, town_view
        brain = self.brain("human-mage")
        brain.credit("Wand of Frost (7 charges)", 1)
        self.assertEqual(brain.wands, {"Wand of Frost": 7})
        brain.track_light("You picked up a Wand of Lightning (5 charges).")
        self.assertEqual(brain.wands["Wand of Lightning"], 5)
        brain.track_light("You picked up a Wand of Cold Balls (magik).")   # sensed: charges not shown
        self.assertEqual(brain.wands["Wand of Cold Balls"], 1)
        brain.picking, brain.listed = "Wand of Frost", True
        pick = command_obs(dlvl=3, clvl=12, rows={0: "Aim which wand (a-b)?", 2: " a) Wand of Lightning (5 charges)",
                                                  3: " b) Wand of Frost (4 charges)"})
        pick.mode = Mode.ITEM
        self.assertEqual(brain.pick_item(pick).key, ord("B"))
        self.assertEqual(brain.wands["Wand of Frost"], 3)                 # the pack's count, less this one
        brain.last_aimed = "Wand of Lightning"
        brain.decide(command_obs(pos=(5, 5), dlvl=3, clvl=12, rows={0: "No charges left."}),
                     town_view((5, 5), (30, 30), dlvl=3))
        self.assertEqual(brain.wands["Wand of Lightning"], 0)

    def test_a_wand_is_aimed_when_spells_or_melee_will_not_do(self) -> None:
        from moria_playtest.brain import KEY_AIM
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        mage = self.brain("human-mage")
        mage.wands = {"Wand of Frost": 5, "Wand of Stinking Cloud": 5}
        view = town_view((5, 5), (30, 30), dlvl=10)
        view.creatures = {(9, 5): Creature("k", 1)}                     # in line, four east
        out = command_obs(pos=(5, 5), dlvl=10, clvl=15, hp=60, mhp=60, rows={23: "HP:60/60  MP:0/30 AU:100"})
        decision = mage.aim(out, view)
        self.assertEqual((decision.key, decision.reason), (KEY_AIM, "aim the Wand of Stinking Cloud at 'k'"))
        warrior = self.brain("human-warrior")
        warrior.wands = {"Wand of Frost": 5}
        well = command_obs(pos=(5, 5), dlvl=10, clvl=15, hp=150, mhp=150)
        self.assertIsNone(warrior.aim(well, view))                      # a Kobold at full HP: melee
        hurt = command_obs(pos=(5, 5), dlvl=10, clvl=15, hp=50, mhp=150)
        self.assertEqual(warrior.aim(hurt, view).reason, "aim the Wand of Frost at 'k'")
        from moria_playtest import knowledge
        worm = Creature(*sorted(knowledge.breeder_kinds())[0])
        view.creatures = {(9, 5): worm}
        self.assertIsNone(warrior.aim(hurt, view))                       # a bolt is not worth a breeder
        warrior.wands["Wand of Stinking Cloud"] = 5
        self.assertIsNone(warrior.aim(hurt, view))                       # nor a ball on one alone
        view.creatures = {(9, 5): worm, (10, 5): worm, (9, 6): worm}
        self.assertEqual(warrior.aim(hurt, view).reason, f"aim the Wand of Stinking Cloud at 3 '{worm.glyph}'")

    def test_the_staff_of_teleportation_is_the_far_escape(self) -> None:
        from moria_playtest.brain import KEY_USE, TELEPORT_STAFF
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        mage = self.brain("human-mage")
        mage.wands = {TELEPORT_STAFF: 4}
        kobold = Creature("k", 1)
        view = town_view((5, 5), (30, 30), dlvl=10)
        view.creatures, mage.adjacent = {(6, 5): kobold}, [kobold]
        dying = command_obs(pos=(5, 5), dlvl=10, clvl=15, hp=10, mhp=60)
        self.assertTrue(mage.can_phase(dying))
        decision = mage.phase_door(dying, view)
        self.assertEqual((decision.key, decision.layer), (KEY_USE, "phase"))

    def test_the_magic_shop_sells_the_wands_and_staff_wanted(self) -> None:
        """2026-11-11 (maintainer: warriors "should be using magic items like
        wands and staves"): the best attack wands not carried with charges,
        up to the KEEP_ATTACK_WANDS kinds drop_junk keeps, and each fight
        staff or wand; one charged wand no longer stops the rest."""
        from moria_playtest.brain import FIGHT_DEVICES, KEEP_ATTACK_WANDS, TELEPORT_STAFF, WAND_BUYS
        brain = self.brain("human-warrior")
        self.assertEqual(brain.wands_wanted(), [*WAND_BUYS[:KEEP_ATTACK_WANDS], *FIGHT_DEVICES, TELEPORT_STAFF])
        brain.wands = {"Wand of Lightning": 6}
        others = [w for w in WAND_BUYS if w != "Wand of Lightning"][:KEEP_ATTACK_WANDS - 1]
        self.assertEqual(brain.wands_wanted(), [*others, *FIGHT_DEVICES, TELEPORT_STAFF])
        brain.wands.update({w: 3 for w in (*others, *FIGHT_DEVICES, TELEPORT_STAFF)})
        self.assertEqual(brain.wands_wanted(), [])                       # four kinds charged: no more
        brain.wands[others[0]] = 0                                       # run empty: one wanted again
        self.assertEqual(brain.wands_wanted(), [WAND_BUYS[0]])


class UnknownItemTest(unittest.TestCase):
    """Identification (maintainer, 2026-11-04): found potions and scrolls are
    kept and tried when safe; unknown wands and staffs are identified."""

    def brain(self, character: str):  # type: ignore[no-untyped-def]
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        brain = Brain(for_character(GOALS["deep"], character))
        brain.food = 10
        return brain

    def test_flavours_are_told_from_known_names(self) -> None:
        from moria_playtest.brain import unknown_kind
        self.assertEqual([unknown_kind(n) for n in ("Blue Potion", "an Azure Potion", "White Scroll", "Scroll of Lumen",
                                                    "Iron Wand", "Birch Staff", "Bronze Ring")],
                         ["potion", "potion", "scroll", "scroll", "wand", "staff", "ring"])
        self.assertEqual({unknown_kind(n) for n in ("Potion of Cure Light Wounds", "Scroll of Light", "Wand of Frost",
                                                    "Ration of Food", "Spellbook Magick I")}, {None})

    def test_found_items_are_counted_and_unknown_ones_kept(self) -> None:
        brain = self.brain("human-warrior")
        brain.track_light("You picked up a Potion of Cure Light Wounds.")
        brain.track_light("You picked up a Blue Potion.")
        self.assertEqual((brain.clw, brain.unknown["Blue Potion"]), (1, 1))

    def test_an_unknown_potion_is_tried_only_when_safe(self) -> None:
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        brain = self.brain("human-warrior")
        brain.unknown["Blue Potion"] = 1
        view = town_view((5, 5), (30, 30), dlvl=3)
        hurt = command_obs(pos=(5, 5), dlvl=3, clvl=5, hp=20, mhp=40)
        self.assertIsNone(brain.try_unknown(hurt, view))
        view.creatures = {(9, 5): Creature("k", 1)}
        well = command_obs(pos=(5, 5), dlvl=3, clvl=5, hp=40, mhp=40)
        self.assertIsNone(brain.try_unknown(well, view))                 # something in view
        view.creatures = {}
        decision = brain.try_unknown(well, view)
        self.assertEqual((decision.key, decision.layer, brain.picking), (ord("Q"), "try", "Blue Potion"))

    def test_the_pack_lists_a_flavour_with_its_article(self) -> None:
        # 2026-11-04: "try the Blue Potion" found "a Blue Potion" in the list
        # and cancelled ("item to pick not listed").
        from moria_playtest.game import Mode
        from test_m1 import command_obs
        brain = self.brain("human-warrior")
        brain.picking, brain.listed = "Blue Potion", True
        pick = command_obs(dlvl=3, rows={0: "Quaff which potion (a-b)?", 2: " a) Potion of Cure Light Wounds",
                                         3: " b) a Blue Potion"})
        pick.mode = Mode.ITEM
        self.assertEqual(brain.pick_item(pick).key, ord("B"))

    def test_an_unknown_wand_is_identified_then_counted(self) -> None:
        from test_m1 import command_obs, town_view
        brain = self.brain("human-warrior")
        brain.unknown["Iron Wand"] = 1
        brain.identify_scrolls = 1
        decision = brain.identify_items(command_obs(pos=(5, 5), dlvl=3, clvl=8), town_view((5, 5), (30, 30), dlvl=3))
        self.assertEqual((decision.key, brain.picking, brain.picking_next), (ord("R"), "Scroll of Identify", "Iron Wand"))
        brain.track_light("This is a Wand of Frost (6 charges).")
        self.assertEqual((brain.wands.get("Wand of Frost"), brain.unknown["Iron Wand"]), (6, 0))

    def test_an_identify_scroll_not_listed_is_not_asked_for_again(self) -> None:
        """2026-11-06: a count above the pack's read Identify, found none on
        the list, cancelled and asked again for 30,000 steps."""
        from moria_playtest.game import Mode
        from test_m1 import command_obs, town_view
        brain = self.brain("human-warrior")
        brain.unknown["Silver Wand"] = 1
        brain.identify_scrolls = 1
        brain.identify_items(command_obs(pos=(5, 5), dlvl=1, clvl=14), town_view((5, 5), (30, 30), dlvl=1))
        brain.listed = True
        listing = command_obs(dlvl=1, rows={0: "Read which scroll (a-a)?", 2: " a) Scroll of Light"})
        listing.mode = Mode.ITEM
        self.assertEqual(brain.pick_item(listing).reason, "item to pick not listed: cancel")
        self.assertEqual((brain.identify_scrolls, brain.picking, brain.picking_next), (0, None, None))
        self.assertIsNone(brain.identify_items(command_obs(pos=(5, 5), dlvl=1, clvl=14),
                                               town_view((5, 5), (30, 30), dlvl=1)))


class StrongPotionTest(unittest.TestCase):
    """M7 queue (tactic strong_potions): a level-14 Warrior with 136 HP drank five Cure
    Light Wounds beside three creatures and died holding 17,000 gold."""

    def brain(self, goal: str = "deep"):
        from moria_playtest.brain import Brain, CCW
        from moria_playtest.goals import GOALS
        brain = Brain(GOALS[goal])
        brain.food, brain.clw, brain.clvl = 3, 2, 14
        return brain, CCW

    def test_badly_hurt_it_drinks_the_strongest_carried(self) -> None:
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        brain, ccw = self.brain()
        brain.strong[ccw] = 2
        view = town_view((5, 5), (12, 5), dlvl=11, stairs_type=0xA)
        view.creatures = {(6, 5): Creature("k", 1)}                  # something that can hurt it
        obs = command_obs(pos=(5, 5), dlvl=11, clvl=14, hp=30, mhp=136)
        self.assertEqual(brain.quaff(obs, view).reason, "HP 30/136: drink Cure Critical Wounds")
        view.creatures = {}                                           # nothing: rest instead
        self.assertIsNone(brain.quaff(obs, view))

    def test_no_potion_that_the_creatures_beside_outrun(self) -> None:
        """M8, 2026-11-02: a level-25 Half-Troll drank seven beside a
        Swordsman and a Stone Giant that took more back each turn, and died
        with none left."""
        from moria_playtest import knowledge
        from moria_playtest.view import Creature
        from test_m1 import command_obs, observe_fast, town_view
        mamba = Creature(*knowledge.kinds_by_name()["Black Mamba"])
        reasons = {}
        for beside in ((), (mamba,), (mamba,) * 3):
            brain, ccw = self.brain()
            observe_fast(brain, mamba)
            self.assertEqual(brain.moves()[(mamba.glyph, mamba.level)], 2.0)   # fast: two moves a turn
            brain.strong[ccw] = 2
            brain.adjacent = list(beside)
            view = town_view((5, 5), (12, 5), dlvl=11, stairs_type=0xA)
            view.creatures = dict(zip(((6, 5), (6, 6), (6, 4)), beside))
            obs = command_obs(pos=(5, 5), dlvl=11, clvl=14, hp=30, mhp=136,
                              rows={23: "HP:30/136  MP:0/0   AC:20  AU:100"})
            decision = brain.quaff(obs, view)
            reasons[len(beside)] = decision.reason if decision else None
        self.assertIsNone(reasons[0])                                           # nothing can hurt it: rest
        self.assertEqual(reasons[1], "HP 30/136: drink Cure Critical Wounds")   # 32 at most: survives, 24 > 32/3
        self.assertIsNone(reasons[3])                                           # 96 at most: drinking cannot save it

    def test_it_wants_them_from_level_ten_on_the_deep_goal_only(self) -> None:
        self.assertTrue(self.brain()[0].strong_wanted())
        self.assertFalse(self.brain("clvl10")[0].strong_wanted())

    def test_neutralize_poison_is_bought_and_drunk_out_of_the_fight(self) -> None:
        """2026-11-05: Gnome Mages at 1 mana drained to death from a Black
        Mamba's stacked poison, Cure Poison known but no mana to cast it."""
        from moria_playtest.brain import NEUTRALIZE
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        brain, _ = self.brain()
        self.assertIn(NEUTRALIZE, brain.shopping_list(10_000))
        self.assertNotIn(NEUTRALIZE, self.brain("clvl10")[0].shopping_list(10_000))
        brain.credit(NEUTRALIZE + " Poison", 2)
        self.assertNotIn(NEUTRALIZE, brain.shopping_list(10_000))
        brain.poisoned = True
        view = town_view((5, 5), (12, 5), dlvl=13, stairs_type=0xA)
        obs = command_obs(pos=(5, 5), dlvl=13, clvl=19, hp=30, mhp=61, rows={23: "HP:30/61  MP:1/29  AC:20  AU:100"})
        self.assertEqual(brain.quaff(obs, view).reason, "HP 30/61 poisoned: drink Neutralize Poison")
        mamba = Creature("R", 12)
        brain.adjacent, view.creatures = [mamba], {(6, 5): mamba}
        decision = brain.quaff(obs, view)
        self.assertNotIn("Neutralize", decision.reason if decision else "")   # beside it: the next bite poisons again


class DangerousTest(unittest.TestCase):
    """M7 queue (tactic dangerous): giants at walking speed killed nine characters
    on DL15-20; below DL10 a creature that wins by the lore marks the level
    for leaving, fast or not."""

    def test_a_giant_marks_the_level_for_leaving(self) -> None:
        from moria_playtest import knowledge
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        giant = knowledge.kinds_by_name()["Fire Giant"]
        scum = {}
        for goal, dlvl in (("deep", 17), ("deep", 8), ("clvl10", 17)):
            brain = Brain(GOALS[goal])
            brain.food = 3
            view = town_view((5, 5), (40, 5), dlvl=dlvl, stairs_type=0xA)
            view.creatures = {(5, 15): Creature(*giant)}
            obs = command_obs(pos=(5, 5), dlvl=dlvl, clvl=16, hp=140, mhp=140)
            self.assertGreater(brain.fight_odds(Creature(*giant), obs), 1.0)
            brain.decide(obs, view)
            scum[(goal, dlvl)] = brain.level.scum
        self.assertEqual(scum, {("deep", 17): True, ("deep", 8): False, ("clvl10", 17): False})


class DrainTest(unittest.TestCase):
    """M7 queue (tactic drain): two level-15 characters rested from 14 HP to
    death a point a turn, poisoned with no message shown."""

    def test_rests_that_lose_hp_mean_poison_and_a_recall(self) -> None:
        from moria_playtest.brain import Brain, DRAIN_RESTS
        from moria_playtest.goals import GOALS
        from test_m1 import command_obs, town_view
        brain = Brain(GOALS["deep"])
        brain.food, brain.recall = 3, 2
        view = town_view((5, 5), (40, 5), dlvl=13, stairs_type=0xA)
        layers = []
        # Supplied: no town trip of its own (resupply is not under test).
        with mock.patch.object(Brain, "needs_resupply", return_value=False):
            for i, hp in enumerate(range(70, 70 - DRAIN_RESTS - 2, -1)):
                obs = command_obs(pos=(5, 5), dlvl=13, clvl=16, hp=hp, mhp=136)
                obs.step = i
                layers.append(brain.decide(obs, view).layer)
        self.assertEqual(layers[0], "rest")
        self.assertTrue(brain.poisoned)
        self.assertEqual(layers[-1], "recall")


class RestockTest(unittest.TestCase):
    """M7 queue (tactic restock): characters drank all five strong potions and
    never went back for more."""

    def test_out_of_strong_potions_with_gold_it_goes_back(self) -> None:
        from moria_playtest.brain import Brain, CSW
        from moria_playtest.goals import GOALS
        from test_m1 import command_obs
        obs = command_obs(pos=(5, 5), dlvl=13, clvl=16, hp=100, mhp=136,
                          rows={23: "HP:100/136 MP:0/0 AC:20 AU:5000"})
        other = ("light_low", "food_low", "wants_recall", "wants_gear", "wants_book_trip")
        with contextlib.ExitStack() as stack:
            for name in other:   # only the restock under test
                stack.enter_context(mock.patch.object(Brain, name, return_value=False))
            brain = Brain(GOALS["deep"])
            brain.clvl = 16
            self.assertTrue(brain.needs_resupply(obs))
            brain.strong[CSW] = 1
            self.assertTrue(brain.needs_resupply(obs))    # no Phase Door either
            brain.phase = 2
            self.assertFalse(brain.needs_resupply(obs))
            frozen = Brain(GOALS["clvl10"])
            frozen.clvl = 16
            self.assertFalse(frozen.needs_resupply(obs))


class SummonerTest(unittest.TestCase):
    """M7 queue (tactic summoner, ghost): deaths beside a Magic User summoning again and
    again; the level is left, by Word of Recall when no stairs are known."""

    def test_a_summoner_with_no_stairs_known_sends_it_home(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import View
        from test_m1 import COLS, ROWS, command_obs
        layers = {}
        with mock.patch.object(Brain, "needs_resupply", return_value=False):
            for heard in ("the Magic User summons help!", ""):
                brain = Brain(GOALS["deep"])
                brain.food, brain.recall = 3, 2
                view = View(COLS, ROWS, [0] * (COLS * ROWS), (5, 5), 20, {})
                obs = command_obs(pos=(5, 5), dlvl=20, clvl=22, hp=180, mhp=184, rows={0: heard})
                layers[heard] = (brain.decide(obs, view).layer, brain.level.summoned)
        self.assertEqual(layers["the Magic User summons help!"], ("recall", obs.step))
        self.assertIsNone(layers[""][1])   # nothing heard: no summoner marked

    def test_a_ghost_strikes_from_the_walls(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import View
        from test_m1 import COLS, ROWS, command_obs
        brain = Brain(GOALS["deep"])
        brain.food, brain.recall = 3, 2
        view = View(COLS, ROWS, [0] * (COLS * ROWS), (5, 5), 24, {})
        obs = command_obs(pos=(5, 5), dlvl=24, clvl=22, hp=180, mhp=184, rows={0: "the Banshee touches you."})
        brain.decide(obs, view)
        self.assertEqual(brain.level.summoned, obs.step)
        self.assertTrue(brain.level.scum)


class SwatYieldsTest(unittest.TestCase):
    """M7 queue (tactic swat_yield): a Half-Elf Mage swatted a Bloodshot Eye from
    56 HP to death holding fifteen potions."""

    def test_badly_hurt_beside_an_eye_it_drinks(self) -> None:
        from moria_playtest import knowledge
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs, town_view
        eye = next(kind for name, kind in knowledge.kinds_by_name().items() if name == "Bloodshot Eye")
        layers = {}
        for goal in ("deep", "clvl10"):
            brain = Brain(GOALS[goal])
            brain.food, brain.clw = 3, 5
            view = town_view((5, 5), (40, 5), dlvl=13, stairs_type=0xA)
            view.creatures = {(6, 5): Creature(*eye)}
            layers[goal] = brain.decide(command_obs(pos=(5, 5), dlvl=13, clvl=15, hp=12, mhp=65), view).layer
        self.assertEqual(layers["deep"], "quaff")
        self.assertEqual(layers["clvl10"], "fight")   # the frozen goals keep their order


class CancelTest(unittest.TestCase):
    """Runs a subqueue cancel stops are recorded as cancelled and left out of
    its report (m7-regress-1, 2026-10-31: 23 killed runs scored as errors)."""

    def test_a_cancelled_run_is_no_result(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "queue.json").write_text("{}")
            item = {"goal": "clvl10", "character": "elf-rogue", "platform": "c64", "seed": 1, "step_budget": 10}
            sub = {"name": "s", "build": "b", "items": [item], "next": 1, "results": [], "suites": {}}
            queue.write_json(home / "subqueues" / "s.json", sub)
            job = {"id": "r1", "queue": "s", "platform": "c64", "character": "elf-rogue", "goal": "clvl10",
                   "seed": 1, "pid": 999_999_999, "slot": 0, "paused": False, "started": 1, "build": "b",
                   "item": 0, "cancelled": True}
            queue.write_json(home / "running.json", {"r1": job})
            service = queue.Service(home, home / "queue.json")
            subs = {"s": queue.read_json(home / "subqueues" / "s.json")}
            with mock.patch.object(queue.time, "sleep"):
                service.reap(queue.Queue("deep", home), subs)
            res = queue.read_json(home / "runs" / "r1" / "result.json")
            self.assertEqual(res["outcome"], "cancelled")
            self.assertEqual(res["findings"], [])
            self.assertEqual(subs["s"]["results"], [])

    def test_a_partial_cancel_stops_and_skips_only_its_characters(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "queue.json").write_text("{}")
            items = [{"goal": "deep", "character": c, "platform": "c128", "seed": s, "step_budget": 10}
                     for s in (1, 2) for c in ("human-mage", "human-warrior")]
            queue.write_json(home / "subqueues" / "s.json",
                             {"name": "s", "build": "b", "items": items, "next": 2, "results": [], "suites": {}})
            queue.write_json(home / "subqueues" / "s.cancel", ["human-warrior"])
            job = {"id": "r1", "queue": "s", "platform": "c128", "character": "human-warrior", "goal": "deep",
                   "seed": 1, "pid": 999_999_999, "slot": 0, "paused": False, "started": 1, "build": "b", "item": 1}
            queue.write_json(home / "running.json", {"r1": job})
            service = queue.Service(home, home / "queue.json")
            sub = service.load_subs()["s"]
            self.assertTrue(service.running["r1"]["cancelled"])
            self.assertFalse(sub.get("cancelled"))
            self.assertFalse((home / "subqueues" / "s.cancel").exists())
            self.assertEqual(service.sub_pending(sub), 1)            # only seed 2's mage is left
            self.assertEqual(service.next_sub_item(sub), 2)
            self.assertEqual(service.sub_pending(sub), 0)


class RestartBuildTest(unittest.TestCase):
    """A restarted service keeps playing the build it played."""

    def test_the_previous_build_is_kept(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            queue.write_json(home / "builds" / "b7" / "build.json", {"id": "b7", "commit": "c", "platforms": ["c64"]})
            queue.write_json(home / "service.json", {"build": "b7"})
            self.assertEqual(queue.Service(home, home / "q.json").build_id, "b7")
            queue.write_json(home / "service.json", {"build": "gone"})
            self.assertIsNone(queue.Service(home, home / "q.json").build_id)

    def test_the_build_queue_build_is_kept(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            queue.write_json(home / "builds" / "h1" / "build.json", {"id": "h1", "commit": "c", "platforms": ["c64"]})
            queue.write_json(home / "service.json", {"build_queue_build": "h1"})
            self.assertEqual(queue.Service(home, home / "q.json").ci_build, "h1")

    def test_a_snapshot_finds_the_trees_kick_assembler(self) -> None:
        """Every port's Makefile finds it at its default path (2026-11-05:
        KICKASS set to the jar sent the Atari build to download it)."""
        with tempfile.TemporaryDirectory() as tmp:
            queue.link_kickass(Path(tmp))
            jar = Path(tmp) / "tools" / "kickass" / "KickAss.jar"
            self.assertEqual(jar.exists(), (queue.ROOT / "tools" / "kickass" / "KickAss.jar").exists())


class SummonPhaseTest(unittest.TestCase):
    """M7 queue (tactic summon_phase): beside a Quylthulg's Banshee, 146 HP to dead
    in three turns; after a summoning anything in contact is phased from."""

    def test_after_a_summoning_contact_means_phase_door(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs
        obs = command_obs(pos=(5, 5), dlvl=26, clvl=23, hp=140, mhp=146)
        for goal, expected in (("deep", True), ("clvl10", False)):
            brain = Brain(GOALS[goal])
            brain.phase = 2
            brain.adjacent = [Creature("G", 24)]
            brain.level.summoned = obs.step
            self.assertEqual(brain.phase_due(obs), expected)

    def test_not_from_a_creature_far_beneath_the_character(self) -> None:
        """2026-11-08: a level-37 Priest prayed Portal four times at 285/285
        beside a level-11 Nasty little Gnome that had summoned help."""
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from moria_playtest.view import Creature
        from test_m1 import command_obs
        brain = Brain(GOALS["deep"])
        brain.phase = 2
        brain.adjacent = [Creature("p", 11)]
        full = command_obs(pos=(5, 5), dlvl=34, clvl=37, hp=285, mhp=285)
        brain.level.summoned = full.step
        self.assertFalse(brain.phase_due(full))
        hurt = command_obs(pos=(5, 5), dlvl=34, clvl=37, hp=150, mhp=285)
        self.assertTrue(brain.phase_due(hurt))                     # hurt: escaped as before


@contextlib.contextmanager
def scratch_home():
    """``queue.main`` against a temporary home: never the live queue's
    (a submit there is scheduled by the running service)."""
    real_submit = queue.submit
    with tempfile.TemporaryDirectory() as tmp, \
            mock.patch.object(queue, "HOME", Path(tmp)), \
            mock.patch.object(queue, "snapshot_build", return_value="b1"), \
            mock.patch.object(queue, "submit", lambda *a, **k: real_submit(*a, **{**k, "home": Path(tmp)})), \
            contextlib.redirect_stdout(None):
        yield Path(tmp)


class TacticsTest(unittest.TestCase):
    """§23.10: the deep goal's tactics are named, so an A/B subqueue can play
    without one; every other goal has none (the frozen suites)."""

    def test_the_deep_goal_has_every_tactic_and_the_others_none(self) -> None:
        from moria_playtest.goals import DEFAULT_TACTICS, GOALS, TACTICS
        for name in ("deep", "balrog"):   # the Balrog goal plays as deep (§23.9)
            self.assertEqual(GOALS[name].tactics, DEFAULT_TACTICS, name)
        # A tactic being measured joins the defaults once an A/B round shows it helps.
        self.assertEqual(frozenset(TACTICS) - DEFAULT_TACTICS, {"early_cures"})
        for name, goal in GOALS.items():
            if name not in ("deep", "balrog"):
                self.assertEqual(goal.tactics, frozenset(), name)

    def test_every_tactic_the_brain_checks_is_named(self) -> None:
        import re
        from moria_playtest import brain
        from moria_playtest.goals import TACTICS
        source = Path(brain.__file__).read_text()
        self.assertNotIn("deep_tactics", source)
        checked = set(re.findall(r'"(\w+)" (?:not )?in (?:self\.goal\.)?tactics', source))
        self.assertEqual(checked, set(TACTICS))

    def test_a_tactic_turned_off_plays_as_the_frozen_goals(self) -> None:
        """The behaviour tests above, on the deep goal without their tactic."""
        from moria_playtest import knowledge
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, apply_variant
        from moria_playtest.view import Creature
        from test_m1 import command_obs, observe_fast, town_view
        deep = GOALS["deep"]
        with mock.patch.dict(GOALS, {"deep_without": apply_variant(deep, "tactics=-group_casters")}):
            self.assertEqual(GroupCasterTest().decide("deep", 3), "leave-caster")
            self.assertNotEqual(GroupCasterTest().decide("deep_without", 3), "leave-caster")
        brain = Brain(apply_variant(deep, "tactics=-strong_potions"))
        brain.clvl = 14
        self.assertFalse(brain.strong_wanted())
        giant = knowledge.kinds_by_name()["Fire Giant"]
        obs = command_obs(pos=(5, 5), dlvl=17, clvl=16, hp=140, mhp=140)
        self.assertTrue(Brain(deep).dangerous(Creature(*giant), obs))
        self.assertFalse(Brain(apply_variant(deep, "tactics=-dangerous")).dangerous(Creature(*giant), obs))
        mamba = knowledge.kinds_by_name()["Black Mamba"]
        for spec, retreats in (("", False), ("tactics=-fight_fast", True)):
            brain = Brain(apply_variant(deep, spec))
            brain.food = 3
            observe_fast(brain, Creature(*mamba))
            view = town_view((5, 5), (12, 5), dlvl=13, stairs_type=0xA)
            view.creatures = {(6, 6): Creature(*mamba)}
            layer = brain.decide(command_obs(pos=(5, 5), dlvl=13, clvl=16, hp=40, mhp=103), view).layer
            self.assertEqual(layer == "retreat", retreats, spec)
        obs = command_obs(pos=(5, 5), dlvl=26, clvl=23, hp=140, mhp=146)
        # A ghost beside is dangerous on DL26 too: both off to see summon_phase alone.
        for spec, expected in (("", True), ("tactics=-dangerous", True), ("tactics=-summon_phase,-dangerous", False)):
            brain = Brain(apply_variant(deep, spec))
            brain.phase, brain.adjacent, brain.level.summoned = 2, [Creature("G", 24)], obs.step
            self.assertEqual(brain.phase_due(obs), expected, spec)

    def test_summoner_and_ghost_are_separate(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, apply_variant
        from moria_playtest.view import View
        from test_m1 import COLS, ROWS, command_obs
        marked = {}
        for spec in ("", "tactics=-summoner", "tactics=-ghost"):
            for heard in ("the Magic User summons help!", "the Banshee touches you."):
                brain = Brain(apply_variant(GOALS["deep"], spec))
                brain.food, brain.recall = 3, 2
                view = View(COLS, ROWS, [0] * (COLS * ROWS), (5, 5), 24, {})
                obs = command_obs(pos=(5, 5), dlvl=24, clvl=22, hp=180, mhp=184, rows={0: heard})
                with mock.patch.object(Brain, "needs_resupply", return_value=False):
                    brain.decide(obs, view)
                marked[(spec, heard.split()[1])] = brain.level.summoned is not None
        self.assertEqual(marked, {("", "Magic"): True, ("", "Banshee"): True,
                                  ("tactics=-summoner", "Magic"): False, ("tactics=-summoner", "Banshee"): True,
                                  ("tactics=-ghost", "Magic"): True, ("tactics=-ghost", "Banshee"): False})


class VariantTest(unittest.TestCase):
    """§23.10: a subqueue's variant changes goal fields for its runs."""

    def test_tactics_are_added_removed_or_set(self) -> None:
        from moria_playtest.goals import DEFAULT_TACTICS, GOALS, TACTICS, apply_variant
        deep, clvl10 = GOALS["deep"], GOALS["clvl10"]
        self.assertEqual(apply_variant(deep, "tactics=-dangerous,-summoner").tactics,
                         DEFAULT_TACTICS - {"dangerous", "summoner"})
        self.assertEqual(apply_variant(clvl10, "tactics=+drain").tactics, {"drain"})
        self.assertEqual(apply_variant(deep, "tactics=drain,ghost").tactics, {"drain", "ghost"})
        self.assertEqual(apply_variant(deep, "tactics=none").tactics, frozenset())
        self.assertEqual(apply_variant(clvl10, "tactics=all,-restock").tactics, frozenset(TACTICS) - {"restock"})
        self.assertEqual(apply_variant(deep, ""), deep)

    def test_scalar_fields(self) -> None:
        from moria_playtest.goals import GOALS, apply_variant
        goal = apply_variant(GOALS["deep"], "ready_margin=2; exercise=false step_budget=500_000 ready_taper=10/30/24")
        self.assertEqual((goal.ready_margin, goal.exercise, goal.step_budget, goal.ready_taper),
                         (2, False, 500_000, (10, 30, 24)))
        self.assertIsNone(apply_variant(GOALS["deep"], "ready_taper=none").ready_taper)
        self.assertEqual(apply_variant(GOALS["deep"], "missile_classes=-warrior").missile_classes, ("rogue", "ranger"))
        # Several terms on one field apply in order.
        self.assertEqual(apply_variant(GOALS["deep"], "tactics=-drain,tactics=+drain").tactics, GOALS["deep"].tactics)

    def test_bad_specs_are_refused(self) -> None:
        from moria_playtest.goals import GOALS, apply_variant
        for spec in ("tactics=-nonsense", "colour=red", "dangerous", "exercise=maybe", "ready_margin=two",
                     "ready_margin=1,2", "ready_taper=12/30", "missile_classes=+bard"):
            with self.assertRaises(ValueError, msg=spec):
                apply_variant(GOALS["deep"], spec)

    def test_a_submitted_variant_reaches_every_item(self) -> None:
        with scratch_home() as tmp:
            queue.main(["submit", "--name", "v", "--goal", "clvl10", "--characters", "elf-rogue",
                        "--seeds", "1-3", "--variant", "tactics=+dangerous,ready_margin=2"])
            sub = queue.read_json(tmp / "subqueues" / "v.json")
            with self.assertRaises(SystemExit), contextlib.redirect_stderr(None):
                queue.main(["submit", "--name", "w", "--goal", "deep", "--variant", "tactics=-bogus"])
            self.assertFalse((tmp / "subqueues" / "w.json").exists())
        self.assertEqual(sub["variant"], "tactics=+dangerous,ready_margin=2")
        self.assertEqual({i["variant"] for i in sub["items"]}, {"tactics=+dangerous,ready_margin=2"})
        self.assertEqual(list(queue.subqueue_report(sub)), ["clvl10 elf-rogue c64 [tactics=+dangerous,ready_margin=2]"])

    def test_the_job_carries_its_items_arm_and_variant(self) -> None:
        service = ScheduleTest.service(self, 1)   # type: ignore[arg-type]
        q = queue.Queue("deep", service.home)
        q.platform("c64")
        service.config["min_per_platform"] = 0
        item = {"goal": "deep", "character": "elf-rogue", "platform": "c64", "seed": 7, "step_budget": 10,
                "arm": "B", "variant": "tactics=-drain"}
        sub = {"name": "ab", "build": "b1", "items": [item], "next": 0, "results": []}
        service.save_sub = lambda sub: None   # type: ignore[method-assign]
        service.schedule(q, {"ab": sub})
        job = next(j for j in service.running.values() if j["queue"] == "ab")
        self.assertEqual((job["arm"], job["variant"]), ("B", "tactics=-drain"))


class AbTest(unittest.TestCase):
    """§23.10: an A/B subqueue plays the same seeds under both arms."""

    def test_items_pair_the_seeds_and_interleave_the_arms(self) -> None:
        seeds = {("c64", "elf-rogue"): [11, 12], ("c64", "dwarf-priest"): [21, 22]}
        items = queue.ab_items("deep", ["elf-rogue", "dwarf-priest"], ["c64"], seeds,
                               {"A": "", "B": "tactics=-dangerous"}, step_budget=1000)
        self.assertEqual([(i["character"], i["seed"], i["arm"]) for i in items], [
            ("elf-rogue", 11, "A"), ("elf-rogue", 11, "B"), ("dwarf-priest", 21, "A"), ("dwarf-priest", 21, "B"),
            ("elf-rogue", 12, "A"), ("elf-rogue", 12, "B"), ("dwarf-priest", 22, "A"), ("dwarf-priest", 22, "B")])
        self.assertEqual({i["step_budget"] for i in items}, {1000})
        self.assertEqual({i["variant"] for i in items if i["arm"] == "B"}, {"tactics=-dangerous"})
        own = queue.ab_items("deep", ["elf-rogue"], ["c64"], {("c64", "elf-rogue"): [1]},
                             {"A": "", "B": "step_budget=5000"}, step_budget=1000)
        self.assertEqual([i["step_budget"] for i in own], [1000, 5000])

    def test_random_seeds_are_drawn_once_for_both_arms(self) -> None:
        with scratch_home() as tmp:
            queue.main(["ab", "--name", "ab1", "--characters", "elf-rogue,human-mage", "--random-seeds", "3",
                        "--variant-b", "tactics=-summoner,-ghost"])
            sub = queue.read_json(tmp / "subqueues" / "ab1.json")
        self.assertEqual(sub["ab"], {"A": "", "B": "tactics=-summoner,-ghost"})
        self.assertEqual(len(sub["items"]), 12)
        for name in ("elf-rogue", "human-mage"):
            arms = {arm: [i["seed"] for i in sub["items"] if i["character"] == name and i["arm"] == arm]
                    for arm in ("A", "B")}
            self.assertEqual(arms["A"], arms["B"])
            self.assertEqual(len(set(arms["A"])), 3)

    def test_the_report(self) -> None:
        seeds = {("c64", "elf-rogue"): [1, 2, 3], ("c64", "human-mage"): [4]}
        items = queue.ab_items("deep", ["elf-rogue", "human-mage"], ["c64"], seeds, {"A": "", "B": "tactics=none"})
        played = {   # (arm, seed): outcome, max_dlvl, clvl, cause
            ("A", 1): ("reached", 30, 25, None), ("B", 1): ("died", 20, 22, "Stone Giant"),
            ("A", 2): ("died", 12, 15, "Black Mamba"), ("B", 2): ("died", 14, 15, "Stone Giant"),
            ("A", 3): ("budget", 18, 20, None), ("B", 3): ("budget", 18, 20, None),
            ("A", 4): ("died", 5, 8, "Orc Shaman")}   # B 4 still playing: no pair
        results = [{**i, "outcome": o, "max_dlvl": d, "clvl": c, "cause": cause}
                   for i in items if (key := (i["arm"], i["seed"])) in played
                   for o, d, c, cause in [played[key]]]
        sub = {"name": "ab", "items": items, "results": results, "ab": {"A": "", "B": "tactics=none"}}
        report = queue.ab_report(sub)
        a, b = report["arms"]["A"], report["arms"]["B"]
        self.assertEqual((a["reached"], a["done"], a["total"], a["median_max_dlvl"], a["median_clvl"]),
                         (1, 4, 4, 15, 17.5))
        self.assertEqual((b["reached"], b["done"], b["total"], b["median_max_dlvl"], b["median_clvl"]),
                         (0, 3, 4, 18, 20))
        self.assertEqual(a["deaths"], {"Black Mamba": 1, "Orc Shaman": 1})
        self.assertEqual(b["deaths"], {"Stone Giant": 2})
        self.assertEqual(b["variant"], "tactics=none")
        self.assertEqual(report["characters"]["elf-rogue"]["A"],
                         {"reached": 1, "done": 3, "total": 3, "median_max_dlvl": 18, "median_clvl": 20})
        self.assertEqual(report["characters"]["human-mage"]["B"]["done"], 0)
        self.assertEqual(report["paired"], {"pairs": 3, "only_a_reached": ["elf-rogue 1"], "only_b_reached": [],
                                            "a_deeper": ["elf-rogue 1"], "b_deeper": ["elf-rogue 2"],
                                            "same_depth": 1})
        self.assertEqual(sorted(queue.subqueue_report(sub)), ["deep elf-rogue c64 [A]", "deep elf-rogue c64 [B]",
                                                              "deep human-mage c64 [A]", "deep human-mage c64 [B]"])
        text = queue.report_text(sub)
        self.assertIn("only A reached 1, only B reached 0; A deeper 1, B deeper 1, same 1", text)
        self.assertIn("arm B [tactics=none]: reached 0/3 of 4", text)

    def test_a_result_keeps_its_arm_and_cause(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "queue.json").write_text("{}")
            item = {"goal": "deep", "character": "elf-rogue", "platform": "c64", "seed": 1, "step_budget": 10,
                    "arm": "B", "variant": "tactics=-drain"}
            sub = {"name": "s", "build": "b", "items": [item], "next": 1, "results": [], "suites": {}}
            queue.write_json(home / "subqueues" / "s.json", sub)
            job = {"id": "r1", "queue": "s", "platform": "c64", "character": "elf-rogue", "goal": "deep",
                   "seed": 1, "pid": 999_999_999, "slot": 0, "paused": False, "started": 1, "build": "b",
                   "item": 0, "arm": "B", "variant": "tactics=-drain"}
            queue.write_json(home / "running.json", {"r1": job})
            queue.write_json(home / "runs" / "r1" / "result.json",
                             {**job, "outcome": "died", "clvl": 9, "max_dlvl": 7, "steps": 5,
                              "death": {"cause": "Cave Bear"}})
            service = queue.Service(home, home / "queue.json")
            subs = {"s": queue.read_json(home / "subqueues" / "s.json")}
            service.reap(queue.Queue("deep", home), subs)
            [result] = subs["s"]["results"]
            self.assertEqual((result["arm"], result["variant"], result["cause"]), ("B", "tactics=-drain", "Cave Bear"))


class BlindReadTest(unittest.TestCase):
    """M7 queue, 2026-11-01: blind characters re-read Word of Recall for 1.9M
    steps; the refusal takes no turn, so the blindness never ran down."""

    def test_a_refused_read_is_not_retried_while_blind(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS
        from test_m1 import command_obs, town_view
        for clw, layer in ((0, None), (2, "quaff")):
            brain = Brain(GOALS["clvl10"])   # every goal: this is a stall, not a tactic
            brain.food, brain.recall, brain.clw = 3, 2, clw
            view = town_view((5, 5), (40, 5), dlvl=17, stairs_type=0xA)
            with mock.patch.object(Brain, "needs_resupply", return_value=True):
                obs = command_obs(pos=(5, 5), dlvl=17, clvl=19, hp=150, mhp=150,
                                  rows={0: "You can't see to read!"})
                decision = brain.decide(obs, view)
            self.assertNotEqual(decision.layer, "recall")
            if layer:
                self.assertEqual(decision.reason, "blind: drink Cure Light Wounds")


class RunIdTest(unittest.TestCase):
    """ab1, 2026-11-01: both arms of an A/B pair started in the same second
    under one run id and overwrote each other."""

    def test_paired_jobs_get_distinct_ids(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            service = queue.Service(home, home / "q.json")
            a = service.new_job("ab", "c64", "human-mage", "deep", 7, 10, "b", arm="A")
            service.running[a["id"]] = a
            b = service.new_job("ab", "c64", "human-mage", "deep", 7, 10, "b", arm="B")
            service.running[b["id"]] = b
            again = service.new_job("ab", "c64", "human-mage", "deep", 7, 10, "b", arm="B")
            self.assertEqual(len({a["id"], b["id"], again["id"]}), 3)


class ClassBooksTest(unittest.TestCase):
    """M7 queue, 2026-11-01: Rogues and Rangers never bought past
    Beginners-Magick (5 of 11 and 7 of 24 spells seen)."""

    def test_a_ranger_wants_magick_i_at_level_seven(self) -> None:
        from moria_playtest.brain import Brain
        from moria_playtest.goals import GOALS, for_character
        from test_m1 import command_obs
        obs = command_obs(pos=(5, 5), dlvl=0, clvl=7, hp=50, mhp=50)
        self.assertEqual(Brain(for_character(GOALS["deep"], "human-ranger")).book_wanted(obs), "Magick I")
        self.assertIsNone(Brain(for_character(GOALS["clvl10"], "human-ranger")).book_wanted(obs))
        rogue = Brain(for_character(GOALS["deep"], "human-rogue"))
        self.assertIsNone(rogue.book_wanted(obs))   # Magick I from level 15
        self.assertEqual(rogue.book_wanted(command_obs(pos=(5, 5), dlvl=0, clvl=15, hp=50, mhp=50)), "Magick I")




class StrategyEvidenceTest(unittest.TestCase):
    def test_deaths_are_grouped_by_depth(self) -> None:
        from moria_playtest import strategy
        runs = [{"outcome": "died", "max_dlvl": 2, "clvl": 3, "death": {"cause": "Kobold"}, "steps": 900},
                {"outcome": "died", "max_dlvl": 18, "clvl": 19, "death": {"cause": "Stone Giant"}, "steps": 9e4},
                {"outcome": "reached", "max_dlvl": 30, "clvl": 25, "steps": 167476,
                 "features": {"kit": {"weapon": ["Mace", 2]}}}]
        s = strategy.summary(runs)
        self.assertEqual((s["runs"], s["reached"], s["early"], s["best"]), (3, 1, 1, (30, 25)))
        self.assertEqual(s["stages"], {"DL1-5": [("Kobold", 1)], "DL15-24": [("Stone Giant", 1)]})
        self.assertIn("in 167,476 steps, wielding Mace", strategy.render("deep", {"x-priest": s}, 3))


class EpochTest(unittest.TestCase):
    """Maintainer, 2026-11-01: reset the statistics for a new epoch; records
    are kept and tagged, the old state file stays."""

    def test_an_epoch_has_its_own_state_and_tags_its_runs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            old = queue.Queue("deep", home)
            old.state["slowest_success"] = 100
            old.save()
            new = queue.Queue("deep", home, "e2")
            self.assertIsNone(new.state["slowest_success"])
            self.assertEqual(new.path.name, "state-deep-e2.json")
            self.assertTrue((home / "state-deep.json").exists())
            (home / "q.json").write_text(json.dumps({"epoch": "e2"}))
            service = queue.Service(home, home / "q.json")
            self.assertEqual(service.new_job("main", "c64", "human-mage", "deep", 1, 10, "b")["epoch"], "e2")

    def test_the_dashboard_counts_the_current_epoch_only(self) -> None:
        from moria_playtest import dashboard
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            lines = [{"id": f"r{i}", "queue": "main", "goal": "deep", "character": "human-mage", "platform": "c64",
                      "outcome": "died", "clvl": 3, "max_dlvl": 2, "steps": 10, "epoch": e}
                     for i, e in enumerate(["", "", "e2"])]
            (home / "runs.jsonl").write_text("".join(json.dumps(l) + "\n" for l in lines))
            self.assertEqual(dashboard.queue_runs(home, "deep", queue.COUNTED, "e2")["ratings"]["human-mage"]["runs"], 1)
            self.assertEqual(dashboard.queue_runs(home, "deep", queue.COUNTED, "")["ratings"]["human-mage"]["runs"], 2)


class GraduateSaveTest(unittest.TestCase):
    """graduate.save follows the screens: a first save through Disk Setup,
    and a loaded game's, which overwrites slot 1 (a Balrog checkpoint,
    2026-11-05; screens from a C128 probe of a Balrog start)."""

    class Game:
        def __init__(self, screens: list[tuple[str, str]]) -> None:
            self.screens = screens   # (the key it expects, the screen after it)
            self.keys: list[str] = []

        def press(self, key: int):   # type: ignore[no-untyped-def]
            want, screen = self.screens.pop(0)
            self.keys.append(chr(key))
            assert self.keys[-1] == want, (self.keys, want)
            return mock.Mock(rows=screen.split("\n"))

    def save(self, screens: list[tuple[str, str]]) -> list[str]:
        from moria_playtest import graduate
        game = self.Game(screens)
        text = mock.Mock(command=mock.Mock(return_value=""))
        graduate.save(game, text, Path("save.d64"))
        self.assertEqual(text.command.mock_calls, [mock.call("detach 9"), mock.call('attach "save.d64" 9')])
        self.assertEqual(game.screens, [])
        return game.keys

    def test_a_detach_error_fails(self) -> None:
        from moria_playtest import graduate
        slots = "Save Slots:\n1) *bot\n2)  Empty\nSelect Slot 1-4"
        game = self.Game([("\x18", slots), ("1", "Overwrite? Y/N"),
                          ("Y", "Overwrite? Y/N\nSaving game... -more-"), (" ", "N)ew  L)oad")])
        text = mock.Mock(command=mock.Mock(return_value="ERROR: detach 9 failed"))
        with self.assertRaises(graduate.GraduateError):
            graduate.save(game, text, Path("save.d64"))
        text.command.assert_called_once_with("detach 9")

    def test_a_first_save(self) -> None:
        slots = "Save Slots:\n1)  Empty\nSelect Slot 1-4"
        self.assertEqual(self.save([("\x18", "Disk Setup\n3) Done"), ("3", "Insert a Save Disk"),
                                    (" ", "Initialize this disk? Y/N"), ("Y", slots), ("1", "N)ew  L)oad")]),
                         ["\x18", "3", " ", "Y", "1"])

    def test_a_loaded_games_save_overwrites_slot_1(self) -> None:
        slots = "Save Slots:\n1) *bot\n2)  Empty\nSelect Slot 1-4"
        self.assertEqual(self.save([("\x18", slots), ("1", "Overwrite? Y/N"),
                                    ("Y", "Overwrite? Y/N\nSaving game... -more-"), (" ", "N)ew  L)oad")]),
                         ["\x18", "1", "Y", " "])

    def test_an_unknown_screen_fails(self) -> None:
        from moria_playtest import graduate
        with self.assertRaises(graduate.GraduateError):
            self.save([("\x18", "Disk error")])

    def test_a_first_save_switches_save_drive_to_9(self) -> None:
        slots = "Save Slots:\n1)  Empty\nSelect Slot 1-4"
        menu8 = "Disk Setup\nProgram:  8\nSave:     8\n1) Same as program\n2) Pick save drive\n3) Done"
        menu9 = "Disk Setup\nProgram:  8\nSave:     9\n1) Same as program\n2) Pick save drive\n3) Done"
        self.assertEqual(self.save([
            ("\x18", menu8),
            ("2", "Disk Setup\nSave drive (8-11): "),
            ("9", "Disk Setup\nSave drive (8-11): 9"),
            ("\r", menu9),
            ("3", "Disk Setup\nInsert a Save Disk in\ndrive  9.\nPress any key"),
            (" ", "Disk Setup\nNo Save Disk marker found.\nInitialize this disk? (Y/N)"),
            ("Y", slots),
            ("1", "N)ew  L)oad"),
        ]), ["\x18", "2", "9", "\r", "3", " ", "Y", "1"])

    def test_a_first_save_keeps_drive_9_when_already_selected(self) -> None:
        slots = "Save Slots:\n1)  Empty\nSelect Slot 1-4"
        menu9 = "Disk Setup\nProgram:  8\nSave:     9\n1) Same as program\n2) Pick save drive\n3) Done"
        self.assertEqual(self.save([
            ("\x18", menu9),
            ("3", "Disk Setup\nInsert a Save Disk in\ndrive  9.\nPress any key"),
            (" ", "Disk Setup\nNo Save Disk marker found.\nInitialize this disk? (Y/N)"),
            ("Y", slots),
            ("1", "N)ew  L)oad"),
        ]), ["\x18", "3", " ", "Y", "1"])

    def test_load_switches_save_drive_to_9(self) -> None:
        from moria_playtest import graduate
        from moria_playtest.game import Mode
        menu8 = "Disk Setup\nProgram:  8\nSave:     8\n1) Same as program\n2) Pick save drive\n3) Done"
        menu9 = "Disk Setup\nProgram:  8\nSave:     9\n1) Same as program\n2) Pick save drive\n3) Done"
        slots = "Save Slots:\n1) *bot\n2)  Empty\nSelect Slot 1-4"
        screens = [
            ("L", menu8, Mode.UNKNOWN),
            ("2", "Disk Setup\nSave drive (8-11): ", Mode.UNKNOWN),
            ("9", "Disk Setup\nSave drive (8-11): 9", Mode.UNKNOWN),
            ("\r", menu9, Mode.UNKNOWN),
            ("3", "Disk Setup\nInsert a Save Disk in\ndrive  9.\nPress any key", Mode.DISMISS),
            (" ", slots, Mode.UNKNOWN),
            ("1", "HP:100/100", Mode.COMMAND),
        ]

        class LoadGame:
            def __init__(self) -> None:
                self.keys: list[str] = []

            def press(self, key: int):   # type: ignore[no-untyped-def]
                want, screen, mode = screens.pop(0)
                self.keys.append(chr(key))
                assert self.keys[-1] == want, (self.keys, want)
                return mock.Mock(rows=screen.split("\n"), mode=mode)

        game = LoadGame()
        text = mock.Mock()
        obs = graduate.load(game, text)
        self.assertEqual(obs.mode, Mode.COMMAND)
        self.assertEqual(screens, [])
        self.assertEqual(game.keys, ["L", "2", "9", "\r", "3", " ", "1"])


class BalrogEncounterTest(unittest.TestCase):
    """Maintainer, 2026-11-10: a snapshot at the first Balrog sighting, to
    rehearse the fight rather than the whole level."""

    def test_the_balrog_is_known_by_its_glyph_and_level(self) -> None:
        from moria_playtest.view import Creature, View
        view = View(4, 4, [0] * 16, (0, 0), 50, {(2, 2): Creature("B", 4)})   # a bird, not the Balrog
        self.assertFalse(queue.balrog_in_view(view))
        view.creatures[(3, 3)] = Creature("B", 100)
        self.assertTrue(queue.balrog_in_view(view))

    def test_sighting_on_level_arrival_preserves_the_recovery_snapshot(self) -> None:
        from types import SimpleNamespace
        from moria_playtest import launch, session, worker
        from moria_playtest.view import Creature
        with tempfile.TemporaryDirectory() as tmp:
            run = Path(tmp) / "runs/r1"
            run.mkdir(parents=True)
            snaps = run / "snapshots"
            snaps.mkdir()
            queue.write_json(run / "job.json", {
                "id": "r1", "queue": "balrog", "platform": "c64", "character": "human-warrior",
                "goal": "balrog", "seed": 7, "step_budget": 200, "build": "b", "commit": "c",
                "dirty": False, "started": 1,
            })
            def snapshot(name, state):
                snap = worker.Snapshot(snaps / (name + ".vsf"), state)
                snap.path.write_bytes(b"recovery")
                snap.save_brain()
                return snap
            emulator = mock.Mock(worker_id=0, snapshot=mock.Mock(side_effect=snapshot))
            def play(character):
                character.result.steps = 100
                character.snapshot = snapshot("balrog-7-s100-dl50", {"step": 100})
                obs = SimpleNamespace(dlvl=50, clvl=40, hp=300, mhp=400)
                view = SimpleNamespace(pos=(10, 10), creatures={(11, 10): Creature("B", 100, "Balrog")})
                try:
                    character.noticed(obs, view)
                    return character.result
                finally:
                    character.log.close()
            port = dataclasses.replace(queue.PORTS["c64"], graduate_save=False)
            with (mock.patch.dict(queue.PORTS, {"c64": port}),
                  mock.patch.object(launch.Build, "shipping"), mock.patch.object(launch, "check_disk"),
                  mock.patch.object(launch, "build_identity", return_value={}),
                  mock.patch.object(worker, "Worker", return_value=emulator),
                  mock.patch.object(session.Character, "play", play)):
                self.assertEqual(queue.run_one(run), 0)
            result = json.loads((run / "result.json").read_text())
            self.assertEqual(result["outcome"], "budget", result.get("findings"))
            self.assertEqual((snaps / "balrog-7-s100-dl50.vsf").read_bytes(), b"recovery")
            encounter = json.loads((Path(tmp) / "encounters/r1-s100/encounter.json").read_text())
            self.assertNotEqual(encounter["snapshot"], "balrog-7-s100-dl50.vsf")

    def test_an_encounter_keeps_the_snapshot_its_brain_and_the_facts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            snaps = home / "w1" / "snapshots"
            snaps.mkdir(parents=True)
            for ext in ("vsf", "brain.json", "brain.pickle", "vdc"):
                (snaps / f"balrog-7-s100-dl50.{ext}").write_text(ext)
            (snaps / "other-s1-dl1.vsf").write_text("not this one")
            info = {"seed": 7, "step": 100, "dlvl": 50, "clvl": 40}
            dest = queue.keep_encounter(home, "run-7", snaps / "balrog-7-s100-dl50.vsf", info)
            self.assertEqual(dest, home / queue.ENCOUNTERS / "run-7-s100")
            self.assertEqual(sorted(p.name for p in dest.iterdir()),
                             ["balrog-7-s100-dl50.brain.json", "balrog-7-s100-dl50.brain.pickle",
                              "balrog-7-s100-dl50.vdc", "balrog-7-s100-dl50.vsf", "encounter.json"])
            self.assertEqual(json.loads((dest / "encounter.json").read_text()),
                             {**info, "snapshot": "balrog-7-s100-dl50.vsf"})


class VdcSizeTest(unittest.TestCase):
    """2026-11-16: VICE's C128 defaults to a 64 KB VDC (a C128DCR's), so no
    run played the 16 KB layout of a stock C128 (C128M-015). Disk and
    cartridge builds both play on 16 KB (maintainer)."""

    def test_the_c128_plays_a_16kb_vdc(self) -> None:
        from moria_playtest.ports import PORTS
        for name in ("c128", "c128-cart", "c128-256k"):
            args = PORTS[name].resource_args
            self.assertIn("-VDC16KB", args, name)
            self.assertGreater(args.index("-VDC16KB"), args.index("-default"), name)   # -default resets it

    def test_64kb_vdc_variant_changes_only_vdc_ram_and_preserves_disk_and_cpu_ram(self) -> None:
        from moria_playtest.ports import PORTS
        stock, expanded = PORTS["c128"], PORTS["c128-vdc64k"]
        self.assertEqual(expanded.platform, "c128")
        self.assertEqual((expanded.out, expanded.disk, expanded.disk_target),
                         (stock.out, stock.disk, stock.disk_target))
        self.assertEqual(expanded.resource_args,
                         tuple("-VDC64KB" if x == "-VDC16KB" else x for x in stock.resource_args))
        self.assertEqual(expanded.resource_args.count("-VDC64KB"), 1)
        self.assertNotIn("-VDC16KB", expanded.resource_args)
        self.assertNotIn("-c128fullbanks", expanded.resource_args)
        for port, flag in ((stock, "-VDC16KB"), (expanded, "-VDC64KB")):
            self.assertGreater(port.resource_args.index(flag), port.resource_args.index("-default"))
            self.assertGreater(port.resource_args.index(flag), port.resource_args.index("VICE_CONFIG"))


class CatalogNamesTest(unittest.TestCase):
    """2026-11-10: the view names each creature by its slot's catalog id, as
    a look does: an Ancient Red Dragon apart from an Ancient Multi-Hued."""

    def test_slot_names_from_one_read(self) -> None:
        from moria_playtest import knowledge, view
        knowledge.use_port("c64")                               # the catalog's creatures
        self.addCleanup(knowledge.use_port, "")
        names = knowledge.catalog_names()
        if not names:
            self.skipTest("no catalog in this checkout")
        red, multi = names.index("Ancient Red Dragon"), names.index("Ancient Multi-Hued Dragon")
        count = 32
        low, high = bytearray(count), bytearray(count)
        for slot, cid in ((3, red), (7, multi), (9, 9999)):
            low[slot], high[slot] = cid & 0xFF, cid >> 8
        reads = []
        def mem_get(start, length, bank):
            reads.append((start, length))
            return bytes(low + high)[start - 0x4000:start - 0x4000 + length]
        game = mock.Mock(ram="ram", mon=mock.Mock(mem_get=mem_get))
        game.abi = mock.Mock(CATALOG_DUNGEON_CREATURES=count, MAX_TOWN_CREATURES=8,
                             all_symbols={"cat_slot_id_lo": [0x4000], "cat_slot_id_hi": [0x4020]})
        got = view.catalog_slot_names(game)
        self.assertEqual(reads, [(0x4000, 64)])                         # one read for both tables
        self.assertEqual((got[3], got[7]), ("Ancient Red Dragon", "Ancient Multi-Hued Dragon"))
        self.assertNotIn(9, got)                                          # past the catalog: unnamed
        # Town creature types follow the dungeon's: catalog id = type - base
        # (core/6502/recall.s recall_slot_to_cat_id). Unnamed, the town's 'p' took
        # a dungeon type's name, "Grey Mushroom patch", which never moves, and
        # the squares it walked walled a Plus/4 Paladin off the stairs.
        self.assertEqual((got[count], got[count + 7]), (names[0], names[7]))
        game.abi.all_symbols = {}
        self.assertEqual(view.catalog_slot_names(game), {})             # a port without the catalog

    def test_a_creature_is_named_by_its_type_not_its_live_slot(self) -> None:
        """The species table is indexed by creature type (``MX_TYPE``), as
        cat_fetch fills it: build_view looked it up by live monster slot
        (2026-11-10 to 2026-11-16), so most names were another type's."""
        from moria_playtest import view
        by_pos = {(5, 5): 3, (6, 6): 40}                                  # position -> MX_TYPE
        names = {0: "Floating Eye", 3: "Kobold", 40: "Blubbering Idiot"}
        self.assertEqual(view.creature_names(by_pos, names),
                         {(5, 5): "Kobold", (6, 6): "Blubbering Idiot"})


class NewerBuildTest(unittest.TestCase):
    """A Balrog run ends in town when a newer build is waiting (rotate),
    replacing a 3,000,000-step budget that cut runs off on their way back
    down to the Balrog (maintainer, 2026-11-11)."""

    def test_a_later_build_with_the_port_is_newer(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            def build(name: str, built: float, platforms: list[str]) -> None:
                (home / "builds" / name).mkdir(parents=True)
                (home / "builds" / name / "build.json").write_text(
                    json.dumps({"built": built, "platforms": platforms}))
            build("old", 100.0, ["c64"])
            build("tree", 200.0, ["c64", "c128"])
            build("ci", 300.0, ["c128"])            # newer, but not for the C64
            (home / "service.json").write_text(json.dumps({"build": "tree", "build_queue_build": "ci"}))
            self.assertEqual(queue.newer_build("old", "c64", home), "tree")
            self.assertIsNone(queue.newer_build("tree", "c64", home))     # it is the newest
            self.assertEqual(queue.newer_build("tree", "c128", home), "ci")
            self.assertIsNone(queue.newer_build("ci", "c128", home))
            (home / "service.json").write_text(json.dumps({}))
            self.assertIsNone(queue.newer_build("old", "c64", home))      # no service yet

    def test_a_run_looks_for_newer_builds_in_its_own_queue_home(self) -> None:
        """2026-11-15: a worker's HOME is its build snapshot's, with no
        service.json, so no Balrog run ever rotated: the queue home is the
        one the run's directory is in."""
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run = home / "runs" / "20261115-175034-balrog-c64-human-ranger-1"
            run.mkdir(parents=True)
            self.assertEqual(queue.run_home(run), home.resolve())

    def test_only_a_balrog_run_in_town_rotates(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            for name, built in (("old", 100.0), ("new", 200.0)):
                (home / "builds" / name).mkdir(parents=True)
                (home / "builds" / name / "build.json").write_text(json.dumps({"built": built, "platforms": ["c64"]}))
            (home / "service.json").write_text(json.dumps({"build": "new"}))
            poll = queue.ROTATE_POLL_STEPS
            self.assertEqual(queue.rotate_due("balrog", 0, poll * 3, "old", "c64", home), "new")
            self.assertIsNone(queue.rotate_due("balrog", 50, poll * 3, "old", "c64", home))     # deep: plays on
            self.assertIsNone(queue.rotate_due("balrog", 0, poll * 3 + 1, "old", "c64", home))  # between polls
            self.assertIsNone(queue.rotate_due("deep", 0, poll * 3, "old", "c64", home))        # not a Balrog run
            self.assertIsNone(queue.rotate_due("balrog", 0, poll * 3, "new", "c64", home))      # already the newest


class FastForwardTest(unittest.TestCase):
    """2026-11-23: the service fast-forwarded only a clean tree; the bot's
    uncommitted changes and the local queue.json kept it dirty, and the
    build queue never saw c93302c. A dirty tree fast-forwards too, keeping
    its changes; git refuses only a commit that would overwrite one."""

    def repo(self, root: Path) -> None:
        import os
        import subprocess
        env = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}
        def run(*args: str) -> None:
            subprocess.run(["git", "-c", "commit.gpgsign=false", *args], cwd=root, check=True,
                           capture_output=True, env=env)
        run("init", "-q", "-b", "main")
        run("config", "user.email", "t@example.com")
        run("config", "user.name", "t")
        (root / "game.s").write_text("v1\n")
        (root / "bot.py").write_text("bot v1\n")
        run("add", ".")
        run("commit", "-q", "-m", "one")
        run("branch", "upstream")
        run("checkout", "-q", "upstream")
        (root / "game.s").write_text("v2\n")
        run("commit", "-q", "-am", "two")
        run("checkout", "-q", "main")

    def test_a_dirty_tree_fast_forwards_and_keeps_its_changes(self) -> None:
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.repo(root)
            (root / "bot.py").write_text("bot, uncommitted\n")           # the working tree's bot
            with mock.patch.object(queue, "ROOT", root):
                self.assertIsNone(queue.fast_forward("upstream"))
            self.assertEqual((root / "game.s").read_text(), "v2\n")       # the new game
            self.assertEqual((root / "bot.py").read_text(), "bot, uncommitted\n")

    def test_a_commit_that_would_overwrite_a_change_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.repo(root)
            (root / "game.s").write_text("local edit\n")
            with mock.patch.object(queue, "ROOT", root):
                self.assertIsNotNone(queue.fast_forward("upstream"))
            self.assertEqual((root / "game.s").read_text(), "local edit\n")


class BotSnapshotTest(unittest.TestCase):
    def test_cached_bot_build_refreshes_platforms_when_game_snapshot_expands(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            source = home / "builds" / "game"
            (source / "playtest").mkdir(parents=True)
            (home / "bots" / "bot" / "playtest").mkdir(parents=True)
            queue.write_json(home / "bot.json", {"id": "bot"})
            meta = {"id": "game", "commit": "same-commit", "platforms": ["c128"]}
            queue.write_json(source / "build.json", meta)
            combined = queue.with_bot("game", home)
            meta["platforms"].append("c128-vdc64k")
            queue.write_json(source / "build.json", meta)
            self.assertEqual(queue.with_bot("game", home), combined)
            got = queue.build_meta(combined, home)
            self.assertEqual(got["platforms"], meta["platforms"])
            self.assertEqual((got["id"], got["game"], got["bot"]), (combined, "game", "bot"))

    def test_snapshot_bot_falls_back_to_filesystem_when_git_unavailable(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            with mock.patch.object(queue, "git", side_effect=RuntimeError("gitfile unavailable")):
                bot_id = queue.snapshot_bot(home=home)
            self.assertEqual(len(bot_id), 10)
            self.assertTrue((home / "bot.json").is_file())
            out = home / "bots" / bot_id
            self.assertTrue((out / "playtest" / "moria_playtest" / "brain.py").is_file())
            self.assertFalse(any(p.suffix == ".pyc" or "__pycache__" in p.parts for p in out.rglob("*")))


class QueueDiagnosticsTest(unittest.TestCase):
    def test_spell_evidence_excludes_inherited_casts_and_old_messages(self) -> None:
        from types import SimpleNamespace
        from moria_playtest.session import Character
        character = Character.__new__(Character)
        character.cast_baseline = {"Orb": {"cast": 100, "failed": 10, "effect": 90, "evidence": "old"},
                                   "Portal": {"cast": 10, "effect": 10, "evidence": "old"}}
        character.brain = SimpleNamespace(magic=SimpleNamespace(ledger={
            "Orb": {"cast": 103, "failed": 11, "effect": 92, "evidence": "old"},
            "Portal": {"cast": 10, "effect": 10, "evidence": "old"},
            "Frost Ball": {"cast": 1, "effect": 1, "evidence": "new hit"},
        }))
        got = character.casts_this_run()
        self.assertEqual(got["Orb"], {"cast": 3, "failed": 1, "effect": 2})
        self.assertNotIn("Portal", got)
        self.assertEqual(got["Frost Ball"]["evidence"], "new hit")

    @staticmethod
    def observation(step: int):
        from types import SimpleNamespace
        from moria_playtest.game import Mode
        return SimpleNamespace(step=step, mode=Mode.COMMAND, stage="command", dlvl=5,
                               pos=(10, 10), hp=100, rows=[""] * 25,
                               summary=lambda: {"step": step})

    def test_resumed_throughput_counts_only_this_runs_steps(self) -> None:
        from types import SimpleNamespace
        from moria_playtest.recorder import CharacterLog, SessionLog
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            with mock.patch("moria_playtest.recorder.time.monotonic", return_value=0):
                log = CharacterLog(SessionLog(home, {}), 0, 7, "balrog")
                log.decision(self.observation(15_000_000), {"layer": "explore"})
            try:
                game = SimpleNamespace(colors=lambda: b"", port=SimpleNamespace(name="c64"))
                with mock.patch("moria_playtest.recorder.time.monotonic", return_value=5):
                    log.status(game, self.observation(15_000_100), 15_000_100, {})
                status = json.loads((home / "status-w0.json").read_text())
                self.assertEqual(status["steps"], 15_000_100)
                self.assertEqual(status["run_steps"], 100)
                self.assertEqual(status["steps_per_s"], 20)
            finally:
                log.close()

    def test_live_trace_becomes_readable_without_closing_it(self) -> None:
        import zlib
        from moria_playtest.recorder import CharacterLog, SessionLog
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch("moria_playtest.recorder.time.monotonic", return_value=0):
                log = CharacterLog(SessionLog(Path(tmp), {}), 0, 7, "balrog")
            try:
                with mock.patch("moria_playtest.recorder.time.monotonic", return_value=2):
                    log.decision(self.observation(1), {"layer": "explore"})
                partial = zlib.decompressobj(31).decompress((log.dir / "trace.jsonl.gz").read_bytes())
                self.assertIn(b'"step": 1', partial)
            finally:
                log.close()

    def test_queue_sigterm_closes_trace_and_stops_worker(self) -> None:
        import gzip
        import subprocess
        import sys
        import textwrap
        script = textwrap.dedent('''
            import os, signal, sys
            from pathlib import Path
            from types import SimpleNamespace
            from moria_playtest import queue
            from moria_playtest.game import Mode
            from moria_playtest.recorder import CharacterLog, SessionLog
            from moria_playtest.session import Character
            home = Path(sys.argv[1])
            character = Character.__new__(Character)
            character.log = CharacterLog(SessionLog(home, {}), 0, 7, "balrog")
            character.keep_worker = False
            character.worker = SimpleNamespace(stop=lambda: (home / "stopped").touch())
            def start():
                obs = SimpleNamespace(step=15000000, mode=Mode.COMMAND, stage="command",
                                      dlvl=5, pos=(10,10), hp=100, rows=[""]*25)
                character.log.decision(obs, {"layer": "explore"})
                os.kill(os.getpid(), signal.SIGTERM)
            character.start = start
            queue.run_one = lambda _: character.play()
            queue.main(["run", str(home)])
        ''')
        with tempfile.TemporaryDirectory() as tmp:
            done = subprocess.run([sys.executable, "-c", script, tmp], capture_output=True,
                                  text=True, timeout=5)
            self.assertEqual(done.returncode, 143, done.stderr)
            self.assertTrue((Path(tmp) / "stopped").exists())
            with gzip.open(Path(tmp) / "w0/balrog/7/trace.jsonl.gz", "rt") as trace:
                self.assertEqual(json.loads(trace.readline())["step"], 15_000_000)

    def test_interrupted_disk_save_worker_closes_its_retained_emulator_and_monitor(self) -> None:
        from moria_playtest import graduate, launch, session, worker
        with tempfile.TemporaryDirectory() as tmp:
            run = Path(tmp) / "runs/r1"
            run.mkdir(parents=True)
            queue.write_json(run / "job.json", {
                "id": "r1", "queue": "balrog", "platform": "c64", "character": "human-warrior",
                "goal": "balrog", "seed": 7, "step_budget": 100, "build": "b", "commit": "c",
                "dirty": False, "started": 1,
            })
            emulator = mock.Mock(worker_id=0)
            monitor = mock.Mock()
            def interrupted(character):
                character.log.close()
                raise SystemExit(143)
            with (mock.patch.object(launch.Build, "shipping"),
                  mock.patch.object(launch, "check_disk"), mock.patch.object(launch, "build_identity", return_value={}),
                  mock.patch.object(graduate, "fresh_disk", return_value=run / "save.d64"),
                  mock.patch.object(graduate, "TextMonitor", return_value=monitor),
                  mock.patch.object(launch, "allocate_port", return_value=12345),
                  mock.patch.object(worker, "Worker", return_value=emulator),
                  mock.patch.object(session.Character, "play", interrupted)):
                with self.assertRaises(SystemExit):
                    queue.run_one(run)
            emulator.stop.assert_called_once()
            monitor.close.assert_called_once()
            evidence = json.loads((run / "item-coverage.json").read_text())
            self.assertEqual(evidence["items"], {})
            self.assertEqual(evidence["build"], "b")

