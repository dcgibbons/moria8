import tempfile
import unittest
from pathlib import Path
from unittest import mock

from moria_playtest import queue


class CampaignFixture:
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.campaigns = queue.QualificationCampaigns(self.home)
        self.ports = ["c64", "cpm"]
        self.changed = mock.patch.object(queue, "game_changed", side_effect=lambda a, b: a != b)
        self.changed.start()
        self.addCleanup(self.changed.stop)

    def build(self, game):
        p = self.home / "builds" / game
        p.mkdir(parents=True, exist_ok=True)
        queue.write_json(p / "build.json", {"id": game, "commit": game, "platforms": self.ports})
        return game

    def refresh(self, game, ready=True, inflight=False, after="baseline"):
        self.build(game)
        return self.campaigns.refresh(game, self.ports, {"ready": ready, "targets": {}}, after, inflight)

    def win_all(self):
        active = self.campaigns.balrog()
        for item in active.state["items"].values():
            item["won"] = 1
        active.save()


class CampaignTest(CampaignFixture, unittest.TestCase):
    def test_waits_for_next_game_and_smoke_then_enrolls_every_legal_combination(self):
        self.assertFalse(self.refresh("baseline"))
        self.assertFalse(self.refresh("merge", ready=False))
        self.assertTrue(self.refresh("merge"))
        state = self.campaigns.balrog().state
        self.assertEqual(len(state["items"]), 2 * len(queue.CHARACTERS))
        self.assertTrue(all(not i.get("start") and not i["won"] for i in state["items"].values()))

    def test_new_game_archives_unfinished_campaign_before_smoke_passes(self):
        self.refresh("one")
        self.campaigns.block("cpm", "r1", "invariant")
        self.assertFalse(self.refresh("two", ready=False, inflight=True))
        self.assertIsNone(self.campaigns.state["active"])
        self.assertEqual(self.campaigns.view()["candidate"]["game"], "two")
        self.assertTrue(self.campaigns.state["campaigns"]["one"]["superseded"])
        self.assertTrue((self.home / "archive" / "qualification" / "one" / "state-balrog.json").is_file())
        self.campaigns = queue.QualificationCampaigns(self.home)
        self.assertIsNone(self.campaigns.state["active"])
        self.assertFalse(self.refresh("two", inflight=True))
        self.assertTrue(self.refresh("two"))
        self.assertEqual(self.campaigns.view()["game"], "two")
        self.assertEqual(self.campaigns.view()["passed"], 0)
        self.assertFalse(self.campaigns.state["campaigns"]["two"]["blocked"])
        self.assertNotIn("completed", self.campaigns.state["campaigns"]["one"])
        self.assertEqual(self.campaigns.state["campaigns"]["one"]["blocked"]["cpm"]["run"], "r1")

    def test_completed_campaign_is_archived_when_next_game_arrives(self):
        self.refresh("one")
        self.win_all()
        self.assertTrue(self.refresh("two"))
        self.assertTrue(self.campaigns.state["campaigns"]["one"]["completed"])
        self.assertTrue(self.campaigns.state["campaigns"]["one"]["superseded"])

    def test_docs_or_bot_updates_do_not_start_another_game_campaign(self):
        self.refresh("one")
        self.win_all()
        with mock.patch.object(queue, "game_changed", return_value=False):
            self.assertFalse(self.refresh("one-bot-new"))
        self.assertEqual(self.campaigns.view()["game"], "one")

    def test_initial_merge_baseline_does_not_exempt_a_later_game_revert(self):
        self.refresh("merge")
        self.win_all()
        self.assertTrue(self.refresh("baseline"))
        self.assertEqual(self.campaigns.view()["game"], "baseline")

    def test_game_finding_blocks_only_its_target(self):
        self.refresh("merge")
        self.campaigns.block("cpm", "r1", "monster/map invariant")
        state = self.campaigns.balrog()
        self.assertIsNone(state.take(platforms=["cpm"]))
        self.assertIsNotNone(state.take(platforms=["c64"]))
        self.assertEqual(self.campaigns.view()["blocked"]["cpm"]["run"], "r1")
        self.campaigns.retry_target("cpm")
        self.assertIsNotNone(self.campaigns.balrog().take(platforms=["cpm"]))

    def test_superseding_preserves_old_progress_but_waits_for_a_different_game(self):
        self.refresh("bad")
        self.campaigns.block("cpm", "r1", "invariant")
        self.campaigns.supersede()
        self.assertIsNone(self.campaigns.state["active"])
        self.assertTrue(self.campaigns.state["campaigns"]["bad"]["superseded"])
        self.assertFalse(self.refresh("bad"))
        self.assertTrue(self.refresh("fixed"))
        self.assertEqual(self.campaigns.view()["passed"], 0)

    def test_current_game_smoke_requires_success_and_rejects_infra_failures(self):
        smoke = queue.BuildQueue(self.home)
        b = "merge-bot-one"
        chars = list(queue.CHARACTERS)
        smoke.take("c64", b)
        smoke.finish({"id": "r1", "platform": "c64", "character": chars[0],
                      "build": b, "outcome": "died"})
        self.assertFalse(smoke.smoke_status(b, ["c64"])["ready"])
        smoke.finish({"id": "r2", "platform": "c64", "character": chars[1],
                      "build": b, "outcome": "reached"})
        self.assertTrue(smoke.smoke_status(b, ["c64"])["ready"])
        smoke.finish({"id": "r3", "platform": "c64", "character": chars[2],
                      "build": b, "outcome": "error"})
        self.assertFalse(smoke.smoke_status(b, ["c64"])["ready"])
        smoke.retry_smoke("c64", b)
        self.assertFalse(smoke.smoke_status(b, ["c64"])["ready"])
        self.assertEqual(smoke.take("c64", b), chars[2])
        smoke.finish({"id": "retry", "platform": "c64", "character": chars[2],
                      "build": b, "outcome": "reached"})
        self.assertTrue(smoke.smoke_status(b, ["c64"])["ready"])
        smoke.coverage("c64", "newgame")
        self.assertFalse(smoke.smoke_status("newgame", ["c64"])["ready"])
        smoke.finish({"id": "late", "platform": "c64", "character": chars[0],
                      "build": b, "outcome": "reached"})
        self.assertFalse(smoke.smoke_status("newgame", ["c64"])["ready"])


class PendingCastTest(unittest.TestCase):
    def test_inherited_pending_cast_does_not_fill_current_run_effect_coverage(self):
        from types import SimpleNamespace
        from moria_playtest.brain import Brain
        from moria_playtest.game import Mode
        from moria_playtest.goals import GOALS
        from moria_playtest.session import Character
        c = Character.__new__(Character)
        c.brain = Brain(GOALS["balrog"])
        name = "Cure Light Wounds"
        c.brain.magic.ledger[name] = {"cast": 1, "failed": 0, "effect": 0, "evidence": ""}
        c.brain.magic.casting = {"name": name, "hp": 10, "pos": [10, 10], "messages": "", "signature": (0, 0, 0)}
        c.begin_cast_coverage()
        obs = SimpleNamespace(mode=Mode.COMMAND, hp=20, pos=(10, 10), rows=["You feel better.", ""])
        c.brain.magic.watch_cast(obs, (0, 0, 0))
        c.record_cast_progress()
        self.assertEqual(c.casts_this_run(), {})
        c.brain.magic.ledger[name]["cast"] += 1
        c.brain.magic.ledger[name]["effect"] += 1
        self.assertEqual(c.casts_this_run()[name], {"cast": 1, "failed": 0, "effect": 1})


class CampaignServiceTest(CampaignFixture, unittest.TestCase):
    def service(self):
        config = self.home / "queue.json"
        queue.write_json(config, {"qualification_enabled": True, "qualification_platforms": self.ports,
                                 "platforms": [], "build_platforms": self.ports,
                                 "balrog_focus_min_clvl": 0})
        return queue.Service(self.home, config)

    def test_new_game_stops_old_jobs_and_waits_for_current_smoke(self):
        self.refresh("one")
        service = self.service()
        service.ci_build = self.build("two")
        service.running = {"old": {"queue": "balrog", "campaign": "one", "platform": "c64", "character": "human-warrior"},
                           "smoke": {"queue": "build", "build": "two"}}
        stopped = []
        service.stop_run = stopped.append
        service.refresh_qualification()
        self.assertEqual(stopped, ["old"])
        self.assertIsNone(service.campaigns.state["active"])
        self.assertFalse(service.balrog.ready())
        self.assertFalse(service.start_balrog())
        # Recover an old process if the service restarts after archiving but before stopping it.
        service = self.service()
        service.ci_build = "two"
        service.running = {"old": {"queue": "balrog", "campaign": "one", "platform": "c64", "character": "human-warrior"}}
        service.stop_run = stopped.append
        service.refresh_qualification()
        self.assertEqual(stopped, ["old", "old"])
        service.running.clear()
        for p in self.ports:
            service.buildq.coverage(p, "two")["smoke"] = {
                "human-warrior": {"run": "r", "outcome": "reached", "build": "two"}}
        service.refresh_qualification()
        self.assertEqual(service.campaigns.state["active"], "two")
        self.assertTrue(service.balrog.ready())

    def test_starts_on_pinned_game_and_distributes_workers_across_targets(self):
        self.refresh("one")
        service = self.service()
        service.ci_build = self.build("two")
        def start(job):
            job["pid"], job["paused"] = 0, False
            service.running[job["id"]] = job
        service.start = start
        service.port_rates = {"c64": 30.0, "cpm": 120.0}
        for _ in range(4):
            self.assertTrue(service.start_balrog())
        self.assertEqual({j["build"] for j in service.running.values()}, {"one"})
        self.assertEqual({j["campaign"] for j in service.running.values()}, {"one"})
        # Weighted by remaining CPU-hours: c64 (30 steps/s) gets more slots than cpm (120 steps/s),
        # while every target still gets at least 1 slot (starvation-free).
        self.assertEqual(sorted(j["platform"] for j in service.running.values()), ["c64", "c64", "c64", "cpm"])

    def test_compatible_checkpoint_from_another_game_is_never_used(self):
        self.refresh("one")
        active = self.campaigns.balrog()
        active.state["items"]["c64/human-warrior"]["start"] = {"build": "old", "clvl": 39, "run": "old"}
        active.save()
        service = self.service()
        jobs = []
        service.start = jobs.append
        with mock.patch.object(queue, "start_loads", return_value=True):
            self.assertTrue(service.start_balrog())
        self.assertNotIn("resume", jobs[0])

    def test_legacy_main_queue_graduates_cannot_seed_a_campaign(self):
        from moria_playtest.graduate import BRAIN
        self.refresh("one")
        service = self.service()
        saved = self.home / "runs/main/graduate"
        saved.mkdir(parents=True)
        (saved / BRAIN).with_suffix(".brain.pickle").write_bytes(b"legacy brain")
        service.balrog_start({"id": "main", "platform": "c64", "character": "human-warrior",
                              "build": "different-game", "ended": 1})
        self.assertNotIn("start", service.balrog.state["items"]["c64/human-warrior"])

    def test_town_rotation_ignores_newer_game_but_accepts_same_game_bot(self):
        queue.write_json(self.home / "service.json", {"qualification": {"active": "one", "build": "one-bot-new"},
                         "build_queue_build": "two-bot-new"})
        self.assertEqual(queue.rotate_due("balrog", 0, 500, "one-bot-old", "c64", self.home, campaign="one"),
                         "one-bot-new")
        queue.write_json(self.home / "service.json", {"qualification": {"active": "one", "build": "two-bot-new"}})
        self.assertIsNone(queue.rotate_due("balrog", 0, 500, "one-bot-old", "c64", self.home, campaign="one"))

    def test_smoke_uses_all_workers_before_qualification_is_admitted(self):
        service = self.service()
        service.config.update(workers=30, build_workers=30, qualification_workers=26)
        service.ci_build = self.build("one")
        def start(job):
            job["pid"], job["paused"] = 0, False
            service.running[job["id"]] = job
        service.start = start
        service.schedule(queue.Queue("deep", self.home), {})
        self.assertEqual(len(service.running), 30)
        self.assertTrue(all(j["queue"] == "build" for j in service.running.values()))
        self.assertEqual(len({(j["platform"], j["character"]) for j in service.running.values()}), 30)
        service.schedule(queue.Queue("deep", self.home), {})
        self.assertEqual(len(service.running), 30)

    def test_smoke_takes_priority_and_qualification_uses_remaining_slots(self):
        self.refresh("one")
        service = self.service()
        service.config.update(workers=30, build_workers=30, qualification_workers=26)
        service.ci_build = self.build("two")
        def start(job):
            job["pid"], job["paused"] = 0, False
            service.running[job["id"]] = job
        service.start = start
        service.schedule(queue.Queue("deep", self.home), {})
        jobs = list(service.running.values())
        self.assertEqual(len(jobs), 30)
        self.assertTrue(all(j["queue"] == "build" for j in jobs))
        # After smoke runs finish, only four coverage cells remain.
        service.running.clear()
        for p in self.ports:
            service.buildq.coverage(p, service.ci_build)["next"] = len(queue.combos(p)) - 2
        service.schedule(queue.Queue("deep", self.home), {})
        jobs = list(service.running.values())
        self.assertEqual(sum(j["queue"] == "build" for j in jobs), 4)
        self.assertEqual(sum(j["queue"] == "balrog" for j in jobs), 26)
        self.assertEqual({j["build"] for j in jobs if j["queue"] == "balrog"}, {"one"})
        # A new smoke candidate fills a released slot without stopping pinned jobs.
        service.ci_build = self.build("three")
        old = set(service.running)
        released = next(k for k, j in service.running.items() if j["queue"] == "balrog")
        del service.running[released]
        service.schedule(queue.Queue("deep", self.home), {})
        self.assertTrue(old - {released} <= set(service.running))
        self.assertEqual(sum(j["queue"] == "build" for j in service.running.values()), 5)
        self.assertEqual(len(service.running), 30)

    def test_smoke_prioritizes_targets_without_a_success(self):
        service = self.service()
        service.config.update(workers=1, build_workers=1)
        service.ci_build = self.build("one")
        entry = service.buildq.coverage("c64", service.ci_build)
        entry["smoke"] = {"human-warrior": {"run": "r", "outcome": "reached", "build": service.ci_build}}
        self.assertEqual(service.build_ready(service.config), ["cpm"])

    def test_smoke_builds_committed_upstream_even_with_a_dirty_working_branch(self):
        service = self.service()
        service.ci_build = self.build("old")
        self.build("merge")
        with (mock.patch.object(queue, "git", return_value="merge") as git,
              mock.patch.object(queue, "snapshot_build", return_value="merge") as snapshot,
              mock.patch.object(queue, "with_bot", side_effect=lambda b, h: b)):
            service.refresh_ci()
        git.assert_called_with("rev-parse", "origin/main")
        snapshot.assert_called_once_with(self.ports, "commit", self.home, commit="merge")

    def test_upstream_fetch_never_fast_forwards_the_working_branch_in_campaign_mode(self):
        service = self.service()
        with (mock.patch.object(queue, "git", return_value="merge"),
              mock.patch.object(queue, "fast_forward") as fast_forward):
            service.refresh_build(force=True)
        fast_forward.assert_not_called()
        self.assertEqual(service.build_state["head"], "merge")

    def test_paused_fetch_resolves_local_branch_or_tag_without_fetching(self):
        service = self.service()
        service.config.update(remote="", branch="v2.1.0^{commit}", fetch_every_s=0)
        service.ci_build = self.build("old")
        self.build("v210")
        with (mock.patch.object(queue, "git", return_value="v210") as git,
              mock.patch.object(queue, "snapshot_build", return_value="v210") as snapshot,
              mock.patch.object(queue, "with_bot", side_effect=lambda b, h: b)):
            service.refresh_build(force=True)
            service.refresh_ci()
        self.assertFalse(any(call.args and call.args[0] == "fetch" for call in git.call_args_list))
        git.assert_called_with("rev-parse", "v2.1.0^{commit}")
        snapshot.assert_called_once_with(self.ports, "commit", self.home, commit="v210")
        self.assertEqual(service.build_state["head"], "v210")

    def test_retention_keeps_pinned_games_and_completed_campaign_winning_runs(self):
        self.refresh("one")
        active = self.campaigns.balrog()
        item = next(iter(active.state["items"].values()))
        item["won"], item["wins"] = 1, [{"id": "win"}]
        active.save()
        run = self.home / "runs/win"
        run.mkdir(parents=True)
        queue.write_json(run / "result.json", {"ended": 1, "build": "one"})
        service = self.service()
        service.sweep()
        self.assertTrue(run.exists())
        self.assertTrue((self.home / "builds/one/build.json").exists())

    def test_dashboard_does_not_show_legacy_wins_as_the_new_campaign(self):
        from moria_playtest import dashboard
        legacy = queue.Balrog(self.home)
        legacy.join("c64")
        for item in legacy.state["items"].values():
            item["won"] = 1
        legacy.save()
        service = self.service()
        with (mock.patch.object(queue, "HOME", self.home),
              mock.patch.object(queue, "load_config", return_value=service.config)):
            data = dashboard.queue()
        self.assertEqual(data["balrog"]["items"], {})
        self.assertEqual(data["qualification_campaign"]["planned_total"], 2 * len(queue.CHARACTERS))

    def test_qualification_balrog_picks_highest_checkpoint_first_within_platform(self):
        self.refresh("one")
        service = self.service()
        service.campaigns = self.campaigns
        service.balrog = self.campaigns.balrog()
        items = service.balrog.state["items"]
        chars = list(queue.CHARACTERS)
        # c64 has older waiting CL1, newer CL20, CL37 handover, and CL38 start.
        items[f"c64/{chars[0]}"]["graduated"] = {"ended": 10.0}
        items[f"c64/{chars[1]}"].update(start={"run": "r20", "build": "one", "clvl": 20, "checkpoint": True},
                                        last={"ended": 20.0})
        items[f"c64/{chars[2]}"].update(start={"run": "r38", "build": "one", "clvl": 38, "checkpoint": True},
                                        last={"ended": 500.0})
        items[f"c64/{chars[3]}"].update(start={"run": "r15", "build": "one", "clvl": 15, "checkpoint": True},
                                        handover_starts=[{"run": "h37", "build": "one", "clvl": 37, "checkpoint": True}],
                                        last={"ended": 600.0})
        # Make cpm wait longer than c64 on a running c64 slot so per_target balances to cpm first.
        service.running = {"c64_active": {"queue": "balrog", "platform": "c64", "character": chars[4]}}
        started = []
        with (mock.patch.object(queue, "with_bot", side_effect=lambda b, h: b),
              mock.patch.object(queue, "start_loads", return_value=True),
              mock.patch.object(service, "start", side_effect=lambda job: started.append(job))):
            self.assertTrue(service.start_balrog())
            # Now both ports have 1 active; c64 waits longer than cpm? Set c64's min wait lower to pick c64 next.
            service.running["cpm_active"] = {"queue": "balrog", "platform": "cpm", "character": chars[0]}
            self.assertTrue(service.start_balrog())
            service.running["c64_r38"] = {"queue": "balrog", "platform": "c64", "character": chars[2]}
            service.running["cpm_2"] = {"queue": "balrog", "platform": "cpm", "character": chars[1]}
            self.assertTrue(service.start_balrog())
        self.assertEqual([j["platform"] for j in started], ["cpm", "c64", "c64"])
        self.assertEqual([j["character"] for j in started[1:]], [chars[2], chars[3]])

    def test_qualification_balrog_yield_protects_cl35_and_promotes_higher_waiting_checkpoint(self):
        import time as _time
        self.refresh("one")
        service = self.service()
        service.campaigns = self.campaigns
        service.balrog = self.campaigns.balrog()
        items = service.balrog.state["items"]
        chars = list(queue.CHARACTERS)
        t = _time.time()

        # 1. A CL36 run running for 5 hours is protected even with CL37 waiting, and clears a stale yield.
        items[f"c64/{chars[0]}"].update(start={"run": "r37", "build": "one", "clvl": 37, "checkpoint": True},
                                        last={"ended": t - 10})
        service.running = {
            "cl36_run": {"queue": "balrog", "platform": "c64", "character": chars[1],
                         "started": t - 5 * 3600, "resume": {"clvl": 36}},
        }
        stale_yield = service.home / "runs" / "cl36_run" / queue.YIELD
        stale_yield.parent.mkdir(parents=True, exist_ok=True)
        stale_yield.touch()
        service.balrog_yield()
        self.assertFalse(stale_yield.exists())

        # 2. A CL20 run running > FOCUS_YIELD_MIN_S yields for the waiting CL37 checkpoint.
        service.running = {
            "cl20_run": {"queue": "balrog", "platform": "c64", "character": chars[1],
                         "started": t - queue.FOCUS_YIELD_MIN_S - 60, "resume": {"clvl": 20}},
        }
        service.balrog_yield()
        yield_20 = service.home / "runs" / "cl20_run" / queue.YIELD
        self.assertTrue(yield_20.exists())

        # 3. A CL20 run does NOT yield when only CL1 or CL20 runs are waiting (no strictly higher start).
        yield_20.unlink()
        items[f"c64/{chars[0]}"].update(start={"run": "r20", "build": "one", "clvl": 20, "checkpoint": True})
        service.balrog_yield()
        self.assertFalse(yield_20.exists())
