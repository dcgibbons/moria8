import json
import tempfile
import unittest
from pathlib import Path

from moria_playtest import dashboard


class SessionPartsTest(unittest.TestCase):
    """The dashboard takes a session's goal and character from its summary,
    whatever order its name gives them in (M5d and M5e sessions showed as
    Half-Troll Warriors, 2026-10-26)."""

    def parts(self, name: str, summary: dict) -> tuple[str, str, str] | None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / name
            path.mkdir()
            (path / "summary.json").write_text(json.dumps(summary))
            return dashboard.session_parts(path)

    def test_character_from_the_summary(self) -> None:
        self.assertEqual(self.parts("m5e-base-clvl10", {"goal": "clvl10", "character": "human-mage"}),
                         ("m5e-base", "clvl10", "human-mage"))
        self.assertEqual(self.parts("m5d-r1-human-rogue-clvl10", {"goal": "clvl10", "character": "human-rogue"}),
                         ("m5d-r1", "clvl10", "human-rogue"))
        self.assertEqual(self.parts("m5b-r55-reach_dl8-dwarf-priest",
                                    {"goal": "reach_dl8", "character": "dwarf-priest"}),
                         ("m5b-r55", "reach_dl8", "dwarf-priest"))

    def test_an_old_summary_falls_back_to_the_name(self) -> None:
        self.assertEqual(self.parts("m4-r3-clvl10", {"goal": "clvl10"}), ("m4-r3", "clvl10", "half-troll-warrior"))



class PublishTest(unittest.TestCase):
    """The published dashboard is public (maintainer, 2026-10-27): no host
    paths leave the machine."""

    def test_scrub_cuts_host_paths_to_their_last_part(self) -> None:
        from moria_playtest.publish import scrub
        data = {"session": "/home/someone/Projects/x/build/playtest/sessions/m5f-r1-clvl10-elf-mage",
                "nested": ["see /tmp/foo/bar.vsf here", {"p": "/backup/a/b.bin"}], "n": 3, "rel": "data/w.json"}
        self.assertEqual(scrub(data), {"session": "m5f-r1-clvl10-elf-mage",
                                       "nested": ["see bar.vsf here", {"p": "b.bin"}], "n": 3, "rel": "data/w.json"})

    def test_the_page_is_marked_static(self) -> None:
        from unittest import mock
        from moria_playtest import publish
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(publish.dashboard, "overview", return_value={"round": "r1", "rounds": ["r1", "r0"], "suites": []}), \
                mock.patch.object(publish.dashboard, "milestone", return_value={"cells": {}}), \
                mock.patch.object(publish.dashboard, "queue", return_value={"live": []}):
            counts = publish.snapshot(Path(tmp))
            page = (Path(tmp) / "index.html").read_text()
            self.assertIn(publish.STATIC_META, page)
            self.assertEqual(json.loads((Path(tmp) / "data" / "overview.json").read_text())["rounds"], ["r1"])
            for slice_name in ("queue-summary", "queue-live", "queue-builds", "queue-balrog",
                               "queue-coverage", "queue-monsters", "queue-history"):
                self.assertTrue((Path(tmp) / "data" / f"{slice_name}.json").is_file())
            self.assertEqual(counts, {"suites": 0, "workers": 0})

    def test_snapshot_writes_per_release_coverage_files_and_prunes_stale(self) -> None:
        import os
        from unittest import mock
        from moria_playtest import publish
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            out2 = Path(tmp) / "out2"
            cov_dir = out / "data" / "coverage"
            cov_dir2 = out2 / "data" / "coverage"
            cov_dir.mkdir(parents=True)
            cov_dir2.mkdir(parents=True)
            (cov_dir / "oldstale.json").write_text("{}")
            (cov_dir2 / "rel2.json").write_text('{"stale":true}')
            queue_payload = {"live": [], "coverage": {"default_release": "rel2", "releases": [{"release": "rel2"}, {"release": "rel1"}]}}
            rel_payload = {"spells": {}, "items_by_id": {}, "monsters": {}, "scope": {"build": "rel2"}}
            rel1_payload = {"spells": {}, "items_by_id": {}, "monsters": {}, "scope": {"build": "rel1"}}
            publish._COV_DIGESTS.clear()
            publish._PUBLISHED_REL_META.clear()
            publish._ACTIVE_RELS.clear()
            seen_skips: list[frozenset[str]] = []

            def fake_cov_by_rel(_home):
                skip = dashboard._cov_session_local.bundle["skip"]
                seen_skips.append(skip)
                all_rels = {"rel2": rel_payload, "rel1": rel1_payload, "../bad": rel_payload}
                return {k: v for k, v in all_rels.items() if k not in skip}

            with (mock.patch.object(publish.dashboard, "overview", return_value={"round": None, "rounds": [], "suites": []}),
                  mock.patch.object(publish.dashboard, "milestone", return_value={"cells": {}}),
                  mock.patch.object(publish.dashboard, "queue", return_value=queue_payload),
                  mock.patch.object(publish.dashboard, "coverage_by_release", side_effect=fake_cov_by_rel) as mock_by_rel):
                publish.snapshot(out)
                self.assertEqual(mock_by_rel.call_count, 1)
                self.assertEqual(seen_skips[-1], frozenset())
                target = cov_dir / "rel2.json"
                self.assertTrue(target.is_file())
                self.assertFalse((cov_dir / "oldstale.json").exists())
                self.assertFalse((out / "data" / "bad.json").exists())
                self.assertEqual(json.loads(target.read_text())["scope"]["build"], "rel2")
                old_mtime = target.stat().st_mtime - 60
                os.utime(target, (old_mtime, old_mtime))
                # Second tick on same unchanged output skips coverage_by_release; active rel2 stays out of skip_details_for.
                publish.snapshot(out)
                self.assertEqual(mock_by_rel.call_count, 1)
                self.assertEqual(target.stat().st_mtime, old_mtime)
                # Active rel2 advancing skips clean rel1 (not rel2).
                queue_payload["coverage"]["releases"][0] = {"release": "rel2", "runs": 2}
                publish.snapshot(out)
                self.assertEqual(mock_by_rel.call_count, 2)
                self.assertEqual(seen_skips[-1], frozenset({"rel1"}))
                # Separate output directory out2 is not fooled by out1's cached metadata.
                publish.snapshot(out2)
                self.assertEqual(json.loads((cov_dir2 / "rel2.json").read_text())["scope"]["build"], "rel2")
                # Missing-release fallback: clean rel1 gets a late run while rel1.json still exists,
                # so initial pass skips rel1 and fallback opens a second session skipping only clean rel2.
                queue_payload["coverage"]["releases"][1] = {"release": "rel1", "runs": 5}
                publish.snapshot(out)
                self.assertEqual(seen_skips[-2:], [frozenset({"rel1"}), frozenset({"rel2"})])
                self.assertEqual(json.loads((cov_dir / "rel1.json").read_text())["scope"]["build"], "rel1")
                # Failed write_json(if_changed=True) must not poison _COV_DIGESTS on retry.
                retry_target = cov_dir / "retry.json"
                with mock.patch.object(Path, "replace", side_effect=OSError("disk full")):
                    with self.assertRaises(OSError):
                        publish.write_json(retry_target, rel_payload, if_changed=True)
                self.assertNotIn(str(retry_target), publish._COV_DIGESTS)
                publish.write_json(retry_target, rel_payload, if_changed=True)
                self.assertEqual(json.loads(retry_target.read_text())["scope"]["build"], "rel2")


class RegressSuitesTest(unittest.TestCase):
    """A --regress session runs its character's frozen suites in turn and
    records no goal of its own (summary goal enter_dungeon): the dashboard
    shows one row per suite, at the bar it was frozen at."""

    def test_characters_go_to_the_suite_they_played(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            suites, path = root / "suites", root / "m5-regress-elf-mage"
            suites.mkdir()
            path.mkdir()
            (suites / "clvl10-elf-mage.json").write_text(json.dumps({"seeds": [1001, 1002], "required": 1}))
            (suites / "reach_dl8-elf-mage.json").write_text(json.dumps({"seeds": [1001, 1002], "required": 2}))
            events = [{"kind": "character_start", "seed": 1001, "goal": "clvl10"},
                      {"kind": "character_start", "seed": 1002, "goal": "clvl10"},
                      {"kind": "character_end", "seed": 1002, "outcome": "reached"},
                      {"kind": "character_end", "seed": 1001, "outcome": "reached"},
                      {"kind": "character_start", "seed": 1001, "goal": "reach_dl8"},
                      {"kind": "character_end", "seed": 1001, "outcome": "budget"}]
            (path / "events.jsonl").write_text("\n".join(json.dumps(e) for e in events))
            (path / "summary.json").write_text(json.dumps({
                "mode": "regress", "goal": "enter_dungeon", "character": "elf-mage",
                "characters": [{"seed": 1002, "outcome": "reached"}, {"seed": 1001, "outcome": "reached"},
                               {"seed": 1001, "outcome": "budget"}]}))
            with mock.patch.object(dashboard, "SUITES", suites):
                rows = {r["goal"]: r for r in dashboard.regress_suites(path, "elf-mage")}
        self.assertEqual(set(rows), {"clvl10", "reach_dl8"})
        self.assertEqual([c["seed"] for c in rows["clvl10"]["characters"]], [1002, 1001])
        self.assertEqual([c["outcome"] for c in rows["reach_dl8"]["characters"]], ["budget"])
        self.assertEqual((rows["clvl10"]["bar"], rows["reach_dl8"]["bar"]), (1, 2))


class PortsTest(unittest.TestCase):
    """M6's coverage map (§21.4): each primary character on each port."""

    def test_frozen_suites_and_latest_results_per_port(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            suites, sessions = root / "suites", root / "sessions"
            suites.mkdir()
            (suites / "clvl5-human-mage-plus4.json").write_text(json.dumps({"required": 10, "frozen": "2026-10-27"}))
            (suites / "clvl5.json").write_text(json.dumps({"required": 16}))
            path = sessions / "m6b-c128-reach_dl5-human-rogue"
            path.mkdir(parents=True)
            (path / "summary.json").write_text(json.dumps({
                "mode": "qualify", "goal": "reach_dl5", "character": "human-rogue", "port": "c128",
                "started": "2026-10-27T21:00:00",
                "characters": [{"seed": s, "outcome": "reached" if s < 1013 else "died"} for s in range(1001, 1021)]}))
            with mock.patch.object(dashboard, "SUITES", suites), mock.patch.object(dashboard, "SESSIONS", sessions):
                cover = dashboard.ports()
        self.assertEqual(cover["ports"][:3], ["c64", "plus4", "c128"])
        self.assertEqual((cover["frozen"]["plus4"], cover["frozen"]["c64"], cover["frozen"]["c128"]), (1, 1, 0))
        mage = cover["cells"]["plus4 human-mage clvl5"]
        self.assertEqual((mage["frozen"], mage["bar"], mage["frozen_on"]), (True, 10, "2026-10-27"))
        rogue = cover["cells"]["c128 human-rogue reach_dl5"]
        self.assertEqual((rogue["frozen"], rogue["latest"], rogue["bar"], rogue["ran"]), (False, 12, 16, "2026-10-27"))
        self.assertIsNone(cover["cells"]["c64 human-rogue reach_dl5"]["latest"])


class LiveRoundsTest(unittest.TestCase):
    """The default view shows every round running now: a BBC qualification
    and C64 and X16 regressions ran side by side, and the view flipped to
    whichever wrote last (M6, 2026-10-28)."""

    def test_every_running_round_and_not_a_finished_one(self) -> None:
        import os
        import time
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            sessions = Path(tmp)
            for name, port, age in (("m6k-bbcmaster-clvl5-human-mage", "bbcmaster", 10),
                                    ("m6i-c128-clvl5-human-mage", "c128", 20),
                                    ("m6a-c64-clvl5-human-mage", "c64", 3600)):
                path = sessions / name
                path.mkdir()
                (path / "summary.json").write_text(json.dumps({
                    "mode": "qualify", "goal": "clvl5", "character": "human-mage", "port": port,
                    "started": "2026-10-28T12:00:00", "characters": []}))
                stamp = time.time() - age
                os.utime(path / "summary.json", (stamp, stamp))
            with mock.patch.object(dashboard, "SESSIONS", sessions):
                view = dashboard.overview(None)
                alone = dashboard.overview("m6a-c64")
        self.assertEqual(sorted(s["port"] for s in view["suites"]), ["bbcmaster", "c128"])
        self.assertEqual(view["round"], "m6k-bbcmaster + m6i-c128")
        self.assertEqual(view["rounds"][0], view["round"])
        self.assertEqual([s["port"] for s in alone["suites"]], ["c64"])


class DiskRunsTest(unittest.TestCase):
    """The disk panel (§22) shows each port's run: one running now, else the
    newest with the most scenarios, so a SCENARIOS= rerun of one does not
    hide the last full run."""

    def run_dir(self, root: Path, name: str, port: str, names: list[str], age: float, finished: bool) -> None:
        import os
        import time
        path = root / name
        path.mkdir()
        (path / "summary.json").write_text(json.dumps({
            "port": port, "started": "2026-10-30T12:00:00",
            "finished": "2026-10-30T12:05:00" if finished else None,
            "scenarios": [{"name": n, "doc": "", "outcome": "pass", "seconds": 1.0, "detail": "", "known": ""}
                          for n in names]}))
        stamp = time.time() - age
        os.utime(path / "summary.json", (stamp, stamp))

    def test_a_full_run_over_a_newer_partial_and_a_live_one_first(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.run_dir(root, "20261030-1200-c64", "c64", ["save_resume", "full_disk"], 600, True)
            self.run_dir(root, "20261030-1300-c64", "c64", ["full_disk"], 300, True)
            self.run_dir(root, "20261030-1200-plus4", "plus4", ["save_resume", "full_disk"], 600, True)
            self.run_dir(root, "20261030-1310-plus4", "plus4", ["save_resume"], 5, False)
            with mock.patch.object(dashboard, "DISK_RUNS", root):
                view = dashboard.disk()
        self.assertEqual(view["ports"], ["c64", "plus4"])
        self.assertEqual(view["latest"]["c64"]["run"], "20261030-1200-c64")
        self.assertEqual(view["latest"]["plus4"]["run"], "20261030-1310-plus4")
        self.assertTrue(view["latest"]["plus4"]["live"])
        self.assertEqual(view["scenarios"], ["save_resume", "full_disk"])


if __name__ == "__main__":
    unittest.main()


class DeathCauseTest(unittest.TestCase):
    """M7 queue: a Warrior slain beside a Green Naga that "spits acid" was
    recorded as killed by a pit trap."""

    def cause(self, *messages: str, hp: int = 0, before: int = 2, status: str = "") -> str:
        """The cause for a trace of these messages, the last at `hp` and the
        others at `before`."""
        import gzip
        with tempfile.TemporaryDirectory() as tmp:
            trace = Path(tmp) / "trace.jsonl.gz"
            with gzip.open(trace, "wt") as fh:
                for i, msg in enumerate(messages):
                    fh.write(json.dumps({"step": i, "mode": "COMMAND", "msg": msg, "status": status,
                                         "hp": hp if i == len(messages) - 1 else before}) + "\n")
            return dashboard.death(trace)["cause"]

    def test_starving_is_starvation_not_unknown(self) -> None:
        """2026-11-10: characters starved on no-way-up levels were recorded
        as "unknown": starving prints no message, the status shows Faint."""
        faint = "HP:  1/40  MP:0/0  AC:9  AU:12  Faint"
        self.assertEqual(self.cause("You found nothing.", "You have been slain.", status=faint), "starvation")
        self.assertEqual(self.cause("the Kobold hits you. | You have been slain.", status=faint), "Kobold")
        self.assertEqual(self.cause("You found nothing.", "You have been slain."), "unknown")

    def test_the_phase_4_traps_are_named(self) -> None:
        """2026-11-16: 10 of 45 deaths on 3e9fd0c were "unknown": the trap
        door, blade, fire, acid and dart traps (core/6502/trap_trigger_cold.s)
        were not named. The damage line itself is garbled on screen."""
        for message, cause in (("A trap door opens!", "trap: trap door"), ("A blade hits you!", "trap: blade"),
                               ("Flames hit you!", "trap: fire"), ("Acid hits you!", "trap: acid"),
                               ("A dart hits you!", "trap: dart")):
            self.assertEqual(self.cause(f"{message} | You take  -more-ge.", "You have been slain. | -more-"), cause)
        self.assertEqual(self.cause("the Red Dragon breathes acid. | You have been slain."), "Red Dragon")

    def test_spits_is_not_a_pit(self) -> None:
        self.assertEqual(self.cause("the Green Naga spits acid on you.", "You have been slain."), "Green Naga")
        self.assertEqual(self.cause("You fall into a pit!", "You have been slain."), "trap: pit")

    def test_lowercase_name_words_and_poison_tick(self) -> None:
        """M7 queue: a Human Ranger poisoned by a White Worm mass died to the
        poison tick and was recorded as "unknown"."""
        self.assertEqual(self.cause("the White Worm mass hits you. | You have been slain."), "White Worm mass")
        self.assertEqual(self.cause("the White Worm mass poisons you. | the White Worm mass hits you.",
                                    "You have been slain. | -more-"), "poison")
        self.assertEqual(self.cause("the White Worm mass poisons you.",
                                    "the Kobold hits you. | You have been slain."), "Kobold")
        # The killing blow prints no "hits you": HP below 0 is that blow.
        self.assertEqual(self.cause("the Black Mamba poisons you.", "the Black Mamba hits you.",
                                    "You hit the Black Mamba. | You have been slain.", hp=-7), "Black Mamba")
        # From 9 HP to 0 is a blow, not a poison tick.
        self.assertEqual(self.cause("the Black Mamba poisons you.", "You hit the Black Mamba.",
                                    "You have been slain.", hp=0, before=9), "Black Mamba")
        self.assertEqual(self.cause("the Flask of Oil hits the Ko", "the Kobold hits you.",
                                    "You have been slain.", hp=-2), "Kobold")


class GoalSummaryTest(unittest.TestCase):
    """Maintainer, 2026-11-03: with the main queue idle, the dashboard showed
    no goal counts for the A/B subqueues."""

    def test_a_subqueue_counts_games_and_combinations_that_reached_the_goal(self) -> None:
        from moria_playtest.queue import COUNTED
        items = [{"character": c, "seed": n} for c in ("human-warrior", "elf-mage") for n in (1, 2)]
        results = [{"character": "human-warrior", "outcome": "reached", "clvl": 25, "loops": 1},
                   {"character": "human-warrior", "outcome": "died", "clvl": 18, "cause": "Orc"},
                   {"character": "elf-mage", "outcome": "died", "clvl": 3, "cause": "Kobold"},
                   {"character": "elf-mage", "outcome": "abandoned", "clvl": None}]
        g = dashboard.goal_summary({"items": items, "results": results}, COUNTED)
        self.assertEqual((g["games"], g["reached"], g["combos"], g["combos_reached"]), (3, 1, 2, 1))
        self.assertEqual((g["median_clvl"], g["clvl15"], g["clvl20"], g["early"], g["loops"]), (18, 2, 1, 1, 1))
        self.assertEqual(g["grid"]["elf-mage"], {"runs": 1, "total": 2, "loops": 0, "reached": 0, "best": 3,
                                                 "last": {"outcome": "died", "clvl": 3, "max_dlvl": None,
                                                          "cause": "Kobold"}})


class ArchivedSubqueuesTest(unittest.TestCase):
    """Maintainer, 2026-11-04: "clean up the old queues and move them to
    history": a subqueue moved to archive/<date>-subqueues/ leaves the Queue
    tab's list and is listed for the History tab."""

    def test_an_archived_subqueue_is_listed_apart(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q
        sub = {"name": "", "build": "b", "done": True, "items": [{"character": "human-warrior", "seed": 1}],
               "results": [{"character": "human-warrior", "outcome": "reached", "clvl": 25}]}
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            for path, name in ((home / "subqueues" / "live.json", "live"),
                               (home / "archive" / "2026-11-04-subqueues" / "old.json", "old")):
                path.parent.mkdir(parents=True)
                path.write_text(json.dumps({**sub, "name": name}))
            with mock.patch.object(q, "HOME", home), \
                    mock.patch.object(q, "load_config", return_value={**q.DEFAULTS, "platforms": [], "epoch": "e"}):
                data = dashboard.queue()
        self.assertEqual([s["name"] for s in data["subqueues"]], ["live"])
        self.assertEqual([(s["name"], s["archive"], s["reached"]) for s in data["archived"]],
                         [("old", "2026-11-04-subqueues", 1)])

    def test_the_build_queue_is_shown(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            buildq = q.BuildQueue(home)
            combo = buildq.take("atari8")
            buildq.finish({"id": "b1", "platform": "atari8", "character": combo, "outcome": "died", "clvl": 4})
            buildq.save()
            (home / "runs.jsonl").write_text(json.dumps({"id": "b1", "queue": "build", "platform": "atari8",
                                                         "character": combo, "goal": "clvl10", "outcome": "died",
                                                         "clvl": 4, "ended": 1.0}) + "\n")
            with mock.patch.object(q, "HOME", home), \
                    mock.patch.object(q, "load_config", return_value={**q.DEFAULTS, "platforms": [], "epoch": "e",
                                                                      "build_platforms": ["atari8"]}):
                data = dashboard.queue()
        self.assertEqual(data["build_queue"]["platforms"]["atari8"]["items"][combo]["runs"], 1)
        self.assertEqual([r["id"] for r in data["recent"]], ["b1"])



class DifficultyTest(unittest.TestCase):
    """The Difficulty charts' counts (§23.6): levels reached per class, the
    level each game ended at, and each combination's median."""

    def test_counts(self) -> None:
        def run(combo: str, outcome: str, clvl: int | None) -> dict:
            return {"character": combo, "outcome": outcome, "clvl": clvl}
        records = [run("human-mage", "died", 1), run("human-mage", "died", 3), run("elf-mage", "budget", 12),
                   run("human-warrior", "reached", 25), run("human-warrior", "died", None),
                   run("human-warrior", "finding", 30)]   # past the goal level: counted at 25
        d = dashboard.difficulty(records)
        self.assertEqual((d["levels"], d["runs"]), (25, 6))
        self.assertEqual(d["classes"]["mage"]["reach"][:4], [3, 2, 2, 1])   # clvl 1, 2, 3, 4
        self.assertEqual(d["classes"]["warrior"]["reach"][0], 2)            # the clvl-0 game reached none
        self.assertEqual(d["all"][24], 2)                                   # clvl 25
        self.assertEqual((d["ends"]["died"][0], d["ends"]["died"][1], d["ends"]["died"][3]), (1, 1, 1))
        self.assertEqual((d["ends"]["other"][12], d["ends"]["other"][25]), (1, 2))
        self.assertEqual(d["grid"]["human-warrior"], {"runs": 3, "median": 25, "reached": 1, "reach10": 2})
        self.assertEqual(d["grid"]["human-mage"]["median"], 3)


class BuildHistoryTest(unittest.TestCase):
    """The Builds card (§23.4): the build queue's builds in the order they
    started, each live until the next one's first game, with its counted
    games, goals reached and a 95% range, overall and by port."""

    def test_spans_counts_and_ranges(self) -> None:
        from unittest import mock

        def run(build, started, port, outcome, clvl=10, findings=()):
            return {"queue": "build", "build": build, "commit": build * 4, "started": started, "platform": port,
                    "outcome": outcome, "clvl": clvl, "findings": list(findings), "id": f"{build}-{started}",
                    "character": "human-warrior"}
        records = [run("bbb", 200, "c64", "reached"), run("aaa", 100, "c64", "reached"),
                   run("aaa", 110, "bbcmaster", "died", 4, ["stall: x", "hang: y"]),
                   run("aaa", 120, "c64", "abandoned"), {"queue": "main", "build": "zzz", "started": 1, "outcome": "died"}]
        with mock.patch.object(dashboard, "commit_subject", lambda c: f"subject {c[:3]}"):
            builds = dashboard.build_history(records, ("reached", "died", "budget", "finding", "error"))
        self.assertEqual([(b["build"], b["start"], b["end"]) for b in builds], [("aaa", 100, 200), ("bbb", 200, None)])
        aaa = builds[0]
        self.assertEqual((aaa["games"], aaa["reached"], aaa["median_clvl"], aaa["findings"]), (2, 1, 10, 1))
        # The build-queue panel's counts by port, this build's alone (2026-11-08)
        self.assertEqual(aaa["detail"]["bbcmaster"], {"games": 1, "reached": 0, "died": 1, "median_clvl": 4, "played": 1,
                                                      "findings": [{"id": "aaa-110", "character": "human-warrior",
                                                                    "text": "hang: y"}],
                                                      "notes": [{"id": "aaa-110", "character": "human-warrior",
                                                                 "text": "stall: x"}]})
        self.assertEqual((aaa["detail"]["c64"]["games"], aaa["detail"]["c64"]["reached"]), (1, 1))   # abandoned not counted
        self.assertEqual(builds[1]["detail"]["c64"]["games"], 1)
        self.assertEqual(aaa["ports"], {"c64": [1, 1], "bbcmaster": [1, 0]})
        self.assertEqual(aaa["subject"], "subject aaa")
        self.assertLess(aaa["lo"], 0.5)
        self.assertGreater(aaa["hi"], 0.5)
        self.assertEqual(dashboard.wilson(0, 0), (0.0, 1.0))

    def test_the_bots_notes_are_not_findings(self) -> None:
        """Maintainer, 2026-11-16: stall notes counted as findings in about 40%
        of build-queue runs ("they're noise"). Bot notes (stall, loop, an
        unknown prompt) count apart; a game fault is still a finding."""
        from unittest import mock
        records = [{"queue": "build", "build": "aaa", "commit": "aaaa", "started": 100 + n, "platform": "c64",
                    "outcome": "reached", "clvl": 10, "id": f"r{n}", "character": "human-warrior", "findings": f}
                   for n, f in enumerate((["loop: square (1, 2) entered 100 times"], ["unknown_prompt: Direction?"],
                                          ["stall: no new map"], ["hang: no key wait"], [],
                                          ["no_level: no new character level in 60000 steps"]))]
        with mock.patch.object(dashboard, "commit_subject", lambda c: ""):
            build = dashboard.build_history(records, ("reached",))[0]
        self.assertEqual((build["findings"], build["notes"]), (1, 4))
        self.assertEqual([f["text"] for f in build["detail"]["c64"]["findings"]], ["hang: no key wait"])
        self.assertEqual(len(build["detail"]["c64"]["notes"]), 4)

    def test_uncounted_build_outcomes_do_not_add_findings_or_notes(self) -> None:
        from unittest import mock

        records = [
            {"queue": "build", "build": "aaa", "commit": "aaaa", "started": 100, "platform": "c64",
             "outcome": "reached", "clvl": 10, "id": "ok1", "character": "human-warrior", "findings": []},
            {"queue": "build", "build": "aaa", "commit": "aaaa", "started": 101, "platform": "c64",
             "outcome": "abandoned", "clvl": None, "id": "ab1", "character": "elf-mage",
             "findings": ["error: run process exited without a result (see ab1/run.log)", "stall: x"]},
            {"queue": "build", "build": "aaa", "commit": "aaaa", "started": 102, "platform": "c128",
             "outcome": "cancelled", "clvl": None, "id": "ca1", "character": "dwarf-priest",
             "findings": ["error: run process exited without a result (see ca1/run.log)"]},
            {"queue": "build", "build": "aaa", "commit": "aaaa", "started": 103, "platform": "apple2",
             "outcome": "stale", "clvl": None, "id": "st1", "character": "human-mage",
             "findings": ["error: run process exited without a result (see st1/run.log)"]},
            {"queue": "build", "build": "aaa", "commit": "aaaa", "started": 104, "platform": "plus4",
             "outcome": "error", "clvl": 2, "id": "er1", "character": "human-rogue",
             "findings": ["error: real failure"]},
        ]
        with mock.patch.object(dashboard, "commit_subject", lambda c: ""):
            build = dashboard.build_history(records, ("reached", "died", "budget", "finding", "error"))[0]
        self.assertEqual((build["games"], build["findings"], build["notes"]), (2, 1, 0))
        self.assertEqual(build["detail"]["c64"]["findings"], [])
        self.assertEqual(build["detail"]["c64"]["notes"], [])
        self.assertNotIn("c128", build["detail"])
        self.assertNotIn("apple2", build["detail"])
        self.assertEqual([f["id"] for f in build["detail"]["plus4"]["findings"]], ["er1"])

    def test_commit_tags_and_build_history(self) -> None:
        import subprocess
        from unittest import mock

        full_ann = "6b3301513b5db6ad02409b229df837c5be175a69"
        full_lw = "deadbeef1234567890abcdef1234567890abcdef"
        stdout = (
            f"{full_ann}|371606d11348bd4542004eb1801911caf1408e9a|v2.0.0\n"
            f"|{full_lw}|v2.0.1\n"
        )
        ok_proc = mock.Mock(returncode=0, stdout=stdout)
        old_cache = dashboard._tags_cache
        try:
            dashboard._tags_cache = (0.0, {})
            with mock.patch.object(dashboard.subprocess, "run", return_value=ok_proc):
                self.assertEqual(dashboard.commit_tags(full_ann), ["v2.0.0"])
                self.assertEqual(dashboard.commit_tags(full_ann[:12]), ["v2.0.0"])
                self.assertEqual(dashboard.commit_tags(full_lw[:12]), ["v2.0.1"])
                self.assertEqual(dashboard.commit_tags("000000000000"), [])
                self.assertEqual(dashboard.commit_tags(""), [])

            records = [{"queue": "build", "build": "b1", "commit": full_ann[:12], "started": 100,
                        "platform": "c64", "outcome": "reached", "clvl": 10, "id": "r1",
                        "character": "human-warrior", "findings": []}]
            with mock.patch.object(dashboard, "commit_subject", lambda c: "release"):
                builds = dashboard.build_history(records, ("reached",))
            self.assertEqual(builds[0]["tags"], ["v2.0.0"])

            dashboard._tags_cache = (0.0, {})
            with mock.patch.object(dashboard.subprocess, "run", side_effect=OSError("no git")):
                self.assertEqual(dashboard.commit_tags(full_ann), [])
        finally:
            dashboard._tags_cache = old_cache

    def test_build_queue_panel_resets_for_new_game_commit(self) -> None:
        """Maintainer, 2026-11-26: switching to a new game commit must reset
        build-queue table counts and coverage rather than falling back to the
        previous game commit's detail or stale BuildQueue next index."""
        from unittest import mock

        page = dashboard.INDEX.read_text()
        self.assertIn("const sameGame = b => (cid && b.build === cid) || onBuild(b.commit);", page)
        self.assertIn("if (cstate.game_unchanged)", page)
        self.assertIn("const ciOnBuild = p => !!(ci[p] && (!cid || ci[p].build === cid));", page)

        records = [
            {"queue": "build", "build": "old111-bot-a", "commit": "111111111111", "started": 100,
             "platform": "c64", "outcome": "reached", "clvl": 10, "id": "o1",
             "character": "human-warrior", "findings": []},
            {"queue": "build", "build": "new222-bot-a", "commit": "222222222222", "started": 200,
             "platform": "c64", "outcome": "reached", "clvl": 10, "id": "n1",
             "character": "human-warrior", "findings": []},
            {"queue": "build", "build": "new222-bot-b", "commit": "222222222222", "started": 300,
             "platform": "plus4", "outcome": "died", "clvl": 4, "id": "n2",
             "character": "human-warrior", "findings": []},
        ]
        with mock.patch.object(dashboard, "commit_subject", lambda c: "msg"), \
                mock.patch.object(dashboard, "commit_tags", lambda c: []):
            builds = dashboard.build_history(records, ("reached", "died"))
        by_id = {b["build"]: b for b in builds}
        self.assertEqual(by_id["old111-bot-a"]["commit"], "111111111111")
        self.assertEqual(by_id["new222-bot-a"]["commit"], "222222222222")
        self.assertEqual(by_id["new222-bot-b"]["commit"], "222222222222")
        self.assertNotIn("atari8", by_id["new222-bot-b"]["detail"])
        self.assertNotIn("atari8", by_id["new222-bot-a"]["detail"])


class BalrogKillsTest(unittest.TestCase):
    """The Balrog panel's kill tally (2026-11-11): whether an Ancient
    Multi-Hued Dragon or Evil Iggy had ever fallen had no record at all."""

    def test_kills_are_summed_over_the_balrog_runs_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            def run(name: str, kills: list[str]) -> None:
                path = home / "runs" / name
                path.mkdir(parents=True)
                lines = [json.dumps({"kind": "level_entry", "dlvl": 40})]
                lines += [json.dumps({"kind": "kill", "name": k, "dlvl": 40}) for k in kills]
                lines.append(json.dumps({"kind": "character_end", "killer": "Balrog"}))
                (path / "events.jsonl").write_text("\n".join(lines) + "\n")
            run("20261111-1600-balrog-c64-half-troll-priest-1", ["Ancient Multi-Hued Dragon", "Kobold", "Kobold"])
            run("20261111-1700-balrog-c64-half-troll-priest-2", ["Evil Iggy"])
            run("20261111-1800-balrog-c64-half-troll-priest-3", [])
            run("20261111-1900-build-c64-human-mage-4", ["Balrog"])   # another queue
            kills = dashboard.balrog_kills(home)
            self.assertEqual(kills["total"], {"Ancient Multi-Hued Dragon": 1, "Kobold": 2, "Evil Iggy": 1})
            self.assertEqual(kills["runs"], 2)


class MonsterStatsTest(unittest.TestCase):
    """The Monsters panel (2026-11-11): per creature, the bots' kills by
    queue (kill events since KILLS_SINCE, cut-off names mended) and the
    characters it killed (the run records)."""

    def test_kills_and_deaths_by_queue(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            def run(name: str, queue: str, kills: list[str], met: tuple[str, ...] = ()) -> None:
                path = home / "runs" / name
                path.mkdir(parents=True)
                (path / "job.json").write_text(json.dumps({"queue": queue}))
                (path / "events.jsonl").write_text(
                    "\n".join([json.dumps({"kind": "kill", "name": k}) for k in kills] +
                              [json.dumps({"kind": "met", "name": m}) for m in met]) + "\n")
            run("20261111-1600-balrog-c64-half-troll-priest-1", "balrog",
                ["Kobold", "Metallic Blue Centipethe Giant Static Ant misses you"])
            run("20261111-1700-build-c64-human-mage-2", "build", ["Kobold"])
            run("20261111-0900-build-c64-human-mage-3", "build", ["Kobold"])   # before kill logging
            # Met events from MET_SINCE: an Evil Iggy met and never slain.
            run("20261112-0300-balrog-c64-half-troll-priest-4", "balrog", [], ("Evil Iggy", "Kobold"))
            run("20261112-0400-balrog-c64-half-troll-priest-5", "balrog", ["Kobold"], ("Evil Iggy", "Kobold"))
            run("20261112-0500-build-c64-human-mage-6", "build", [], ("Kobold",))
            (home / "runs.jsonl").write_text("\n".join(json.dumps(r) for r in [
                {"queue": "balrog", "outcome": "died", "death": {"cause": "Balrog"}},
                {"queue": "balrog", "outcome": "died", "death": {"cause": "Ancient Multi-Hued Dragon"}},
                {"queue": "main", "outcome": "died", "death": {"cause": "Kobold"}},
                {"queue": "early-cures", "outcome": "died", "death": {"cause": "Kobold"}},
                {"queue": "build", "outcome": "died", "death": {"cause": "trap: pit"}},
                {"queue": "build", "outcome": "budget"}]) + "\n")
            stats = dashboard.monster_stats(home)
            creatures = stats["creatures"]
            self.assertEqual(stats["runs"], 3)
            self.assertEqual(stats["met_runs"], 3)
            self.assertEqual(creatures["Kobold"], {"slain": {"balrog": 2, "build": 1},
                                                   "met": {"balrog": 2, "build": 1}, "killed": {"other": 2}})
            self.assertEqual(creatures["Evil Iggy"], {"slain": {}, "met": {"balrog": 2}, "killed": {}})
            self.assertEqual(creatures["Metallic Blue Centipedes"]["slain"], {"balrog": 1})
            self.assertEqual(creatures["Balrog"], {"slain": {}, "met": {}, "killed": {"balrog": 1}})
            self.assertEqual(creatures["Ancient Multi-Hued Dragon"]["killed"], {"balrog": 1})
            self.assertNotIn("trap: pit", creatures)   # not a creature


class MonsterStatsTest(unittest.TestCase):
    def test_slain_and_met_count_runs(self) -> None:
        """Maintainer, 2026-11-12: Evil Iggy showed 69 slain against 53 met
        because slain counted kills (one run killed him 16 times: every
        level from DL50 places one) and met counted runs. Both count runs."""
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            for run, kills, met in (("20261112-100000-balrog-c64-human-priest-1", 3, True),
                                    ("20261112-110000-balrog-c64-human-priest-2", 1, True),
                                    ("20261112-120000-balrog-c64-human-priest-3", 0, True)):
                run_dir = home / "runs" / run
                run_dir.mkdir(parents=True)
                lines = [{"kind": "met", "name": "Evil Iggy"}] if met else []
                lines += [{"kind": "kill", "name": "Evil Iggy"}] * kills
                (run_dir / "events.jsonl").write_text("".join(json.dumps(l) + "\n" for l in lines))
                (run_dir / "job.json").write_text(json.dumps({"queue": "balrog"}))
            iggy = dashboard.monster_stats(home)["creatures"]["Evil Iggy"]
            self.assertEqual((iggy["slain"], iggy["met"]), ({"balrog": 2}, {"balrog": 3}))


class StatsSinceTest(unittest.TestCase):
    """A fresh start (maintainer, 2026-11-15: "archive all the stats on the
    main queue page ... especially the monsters grid"): config "stats_since"
    leaves the earlier runs out of the page's counts, on disk as they were."""

    def test_the_monsters_balrog_kills_and_run_counts_start_over(self) -> None:
        from moria_playtest import records as run_records
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            def run(name: str, queue: str, kills: list[str], met: tuple[str, ...] = ()) -> None:
                path = home / "runs" / name
                path.mkdir(parents=True)
                (path / "job.json").write_text(json.dumps({"queue": queue}))
                (path / "events.jsonl").write_text(
                    "\n".join([json.dumps({"kind": "kill", "name": k}) for k in kills] +
                              [json.dumps({"kind": "met", "name": m}) for m in met]) + "\n")
            old, new = "20261114-100000-balrog-c64-human-priest-1", "20261115-130000-balrog-c64-human-priest-2"
            run(old, "balrog", ["Kobold", "Evil Iggy"], ("Kobold", "Evil Iggy"))
            run(new, "balrog", ["Kobold"], ("Kobold",))
            records = [{"id": old, "queue": "balrog", "outcome": "died", "death": {"cause": "Evil Iggy"}},
                       {"id": "20261114-110000-build-c64-human-mage-3", "queue": "build", "outcome": "reached",
                        "platform": "c64", "build": "a", "character": "human-mage"},
                       {"id": new, "queue": "balrog", "outcome": "died", "death": {"cause": "Kobold"}}]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))
            since = "20261115-120000"
            creatures = dashboard.monster_stats(home, since)["creatures"]
            self.assertEqual(creatures["Kobold"], {"slain": {"balrog": 1}, "met": {"balrog": 1},
                                                   "killed": {"balrog": 1}})
            self.assertNotIn("Evil Iggy", creatures)
            self.assertEqual(dashboard.balrog_kills(home, since), {"total": {"Kobold": 1}, "runs": 1})
            whole = dashboard.monster_stats(home)["creatures"]   # no cut-off: every run, as before
            self.assertEqual(whole["Evil Iggy"]["killed"], {"balrog": 1})
            runs = dashboard.queue_runs(home, "deep", ("reached", "died"), since=since)
            self.assertEqual((runs["runs"], runs["builds"], [r["id"] for r in runs["recent"]]), (1, [], [new]))
            run_records.import_jsonl(home / "runs.jsonl", home, rebuild=True)   # the service's database
            runs = dashboard.queue_runs(home, "deep", ("reached", "died"), since=since)
            self.assertEqual((runs["runs"], runs["builds"], [r["id"] for r in runs["recent"]]), (1, [], [new]))
            self.assertEqual(dashboard.queue_runs(home, "deep", ("reached", "died"))["runs"], 3)


class CoverageEvidenceTest(unittest.TestCase):
    def test_controlled_spell_evidence_is_separate_from_natural_runs(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            scenario = home / "scenarios/fixture"
            scenario.mkdir(parents=True)
            (scenario / "result.json").write_text(json.dumps({"id": "fixture", "queue": "scenario",
                "character": "human-mage", "platform": "c64", "build": "b", "passed": True,
                "features": {"casts_scope": "run", "casts": {"Genocide": {"cast": 2, "effect": 1}}}}))
            with mock.patch.object(dashboard, "coverage_creatures", return_value=[]):
                got = dashboard.coverage(home, platform="c64", build="b")
            spell = got["spells"]["Genocide"]
            self.assertEqual(spell["run_effect"], 0)
            self.assertEqual(spell["scenario_effect"], 1)
            self.assertEqual(spell["by_class"]["mage"]["scenario_cast"], 1)
            self.assertEqual(got["controlled_scenarios"], 1)
            (scenario / "item-coverage.json").write_text(json.dumps({"queue": "scenario", "passed": True,
                "platform": "c64", "build": "b", "character": "human-mage",
                "catalog": dashboard.knowledge.item_catalog_signature(),
                "items": {"83": {"attempted": 1, "consumed": 1, "effect_verified": 1}}}))
            with mock.patch.object(dashboard, "coverage_creatures", return_value=[]):
                item = dashboard.coverage(home, platform="c64", build="b")["items_by_id"]["83"]
            self.assertEqual(item["natural"]["effect_verified"], 0)
            self.assertEqual(item["controlled"]["effect_verified"], 1)

    def test_monster_evidence_respects_build_and_platform_scope(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            rows = [{"id": "a", "queue": "balrog", "platform": "c64", "character": "human-mage", "build": "b1"},
                    {"id": "b", "queue": "build", "platform": "cpm", "character": "human-ranger", "build": "b2"}]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
            for run_id, monster in (("a", "Kobold"), ("b", "Balrog")):
                run = home / "runs" / run_id
                run.mkdir(parents=True)
                (run / "events.jsonl").write_text(json.dumps({"kind": "met", "name": monster}) + "\n")
            with mock.patch.object(dashboard, "coverage_creatures", return_value=["Kobold", "Balrog"]):
                all_ = dashboard.coverage(home)
                self.assertEqual(all_["monsters"]["Kobold"]["met"], 1)
                self.assertEqual(all_["monsters"]["Balrog"]["met"], 1)
                one = dashboard.coverage(home, platform="cpm", build="b2", klass="ranger")
                self.assertEqual(one["monsters"]["Kobold"]["met"], 0)
                self.assertEqual(one["monsters"]["Balrog"]["met"], 1)

    def test_spell_evidence_is_separate_by_class_and_exact_build(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            rows = [{"id": "a", "queue": "balrog", "platform": "c64", "character": "human-mage", "build": "b1",
                     "features": {"casts": {"Shared": {"cast": 100, "effect": 90}}}},
                    {"id": "b", "queue": "balrog", "platform": "cpm", "character": "human-ranger", "build": "b2",
                     "features": {"casts_scope": "run", "casts": {"Shared": {"cast": 1, "effect": 1}}}}]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
            spells = lambda klass: {"Shared": 1} if klass in ("mage", "ranger") else {}
            with (mock.patch.object(dashboard.knowledge, "spells", side_effect=spells),
                  mock.patch.object(dashboard, "monster_stats", return_value={"creatures": {}}),
                  mock.patch.object(dashboard, "coverage_creatures", return_value=[])):
                all_ = dashboard.coverage(home)["spells"]["Shared"]
                self.assertEqual(all_["by_class"]["mage"]["legacy_effect"], 1)
                self.assertEqual(all_["by_class"]["ranger"]["effect"], 1)
                current = dashboard.coverage(home, platform="cpm", build="b2", klass="ranger")
                self.assertEqual(current["spells"]["Shared"]["effect"], 1)
                old = dashboard.coverage(home, platform="c64", build="b1", klass="mage")
                self.assertEqual(old["spells"]["Shared"]["effect"], 0)
                self.assertEqual(old["spells"]["Shared"]["legacy_effect"], 1)

    def test_duplicate_names_keep_distinct_catalog_ids(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run = home / "runs/20261129-100000-balrog-cpm-human-ranger-1"
            run.mkdir(parents=True)
            row = {"id": run.name, "queue": "balrog", "platform": "cpm", "character": "human-ranger", "build": "b2"}
            (home / "runs.jsonl").write_text(json.dumps(row) + "\n")
            (run / "item-coverage.json").write_text(json.dumps({"version": 1, **row,
                "catalog": dashboard.knowledge.item_catalog_signature(), "items": {
                "113": {"attempted": 1, "consumed": 1, "effect_verified": 0, "egos": {"0": 1}, "verbs": {"Read": 1}},
                "114": {"attempted": 2, "consumed": 1, "effect_verified": 1, "egos": {"0": 2}, "verbs": {"Read": 2}},
            }}))
            with (mock.patch.object(dashboard, "monster_stats", return_value={"creatures": {}}),
                  mock.patch.object(dashboard, "coverage_creatures", return_value=[])):
                got = dashboard.coverage(home)
                self.assertEqual(got["items_by_id"]["113"]["attempted"], 1)
                self.assertEqual(got["items_by_id"]["114"]["attempted"], 2)
                self.assertEqual(got["items_by_id"]["113"]["effect_verified"], 0)
                self.assertEqual(got["items_by_id"]["114"]["effect_verified"], 1)
                self.assertNotIn("items", got)
                self.assertNotIn("runs_with_uses", got)
                other = dashboard.coverage(home, build="b1")
                self.assertEqual(other["items_by_id"]["114"]["attempted"], 0)

    def test_item_ids_from_another_catalog_cannot_fill_current_catalog_cells(self) -> None:
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run = home / "runs/r1"
            run.mkdir(parents=True)
            (run / "item-coverage.json").write_text(json.dumps({"version": 1, "queue": "balrog",
                "platform": "c64", "character": "human-mage", "build": "b", "catalog": "different-catalog",
                "items": {"113": {"attempted": 1, "effect_verified": 1}}}))
            with mock.patch.object(dashboard, "coverage_creatures", return_value=[]):
                got = dashboard.coverage(home)
            self.assertEqual(got["items_by_id"]["113"]["attempted"], 0)
            self.assertEqual(got["foreign_catalogs"], {"different-catalog": 1})

    def test_coverage_groups_bot_rebuilds_by_release_and_excludes_legacy_per_release(self) -> None:
        import os
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            sig = dashboard.knowledge.item_catalog_signature()
            rows = [
                {"id": "r0", "queue": "balrog", "platform": "c64", "character": "human-mage",
                 "build": "", "started": 50.0, "ended": 60.0},
                {"id": "r1", "queue": "build", "platform": "c64", "character": "human-mage",
                 "build": "rel1abc-bot-1111", "commit": "rel1abc000000", "started": 100.0, "ended": 110.0,
                 "features": {"casts": {"Magic Missile": {"cast": 1, "effect": 1}}}},
                {"id": "r2", "queue": "balrog", "platform": "c64", "character": "human-mage",
                 "build": "rel2def-bot-aaaa", "commit": "rel2def000000", "started": 200.0, "ended": 210.0,
                 "features": {"casts_scope": "run", "casts": {"Magic Missile": {"cast": 1, "effect": 1}}}},
                {"id": "r3", "queue": "balrog", "platform": "cpm", "character": "human-ranger",
                 "build": "rel2def-bot-bbbb", "commit": "rel2def000000", "started": 220.0, "ended": 230.0,
                 "features": {"casts_scope": "run", "casts": {"Identify": {"cast": 1, "effect": 1}}}},
            ]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
            for run_id, monster in (("r1", "Kobold"), ("r2", "Kobold"), ("r3", "Balrog")):
                d = home / "runs" / run_id
                d.mkdir(parents=True)
                (d / "events.jsonl").write_text(json.dumps({"kind": "met", "name": monster}) + "\n")
            (home / "runs/r2/item-coverage.json").write_text(json.dumps({
                "version": 1, "queue": "balrog", "platform": "c64", "character": "human-mage",
                "build": "rel2def-bot-aaaa", "catalog": sig, "ended": 210.0,
                "items": {"113": {"attempted": 1, "effect_verified": 1}},
            }))
            scen = home / "scenarios/s1"
            scen.mkdir(parents=True)
            res_path = scen / "result.json"
            res_path.write_text(json.dumps({
                "id": "s1", "queue": "scenario", "platform": "c64", "character": "human-mage",
                "build": "rel1abc-bot-2222", "passed": True, "ended": None,
                "features": {"casts_scope": "run", "casts": {"Detect Evil": {"cast": 1, "effect": 1}}},
            }))
            os.utime(res_path, (999999.0, 999999.0))
            spells_map = {
                "mage": {"Magic Missile": 1, "Detect Evil": 2},
                "ranger": {"Identify": 5},
            }
            with (mock.patch.object(dashboard.knowledge, "spells", side_effect=lambda c: spells_map.get(c, {})),
                  mock.patch.object(dashboard, "coverage_creatures", return_value=["Kobold", "Balrog", "Balrog"]),
                  mock.patch.object(dashboard, "commit_tags", side_effect=lambda c: ["v2.1.0-rc6"] if c.startswith("rel2def") else []),
                  mock.patch.object(dashboard, "commit_subject", return_value="release note")):
                self.assertEqual(dashboard.release_id("rel2def-bot-aaaa"), "rel2def")
                all_cov = dashboard.coverage(home)
                self.assertEqual(all_cov["runs"], 4)
                self.assertEqual(all_cov["default_release"], "rel2def")
                rels = all_cov["releases"]
                self.assertEqual([r["release"] for r in rels], ["rel2def", "rel1abc"])
                r2, r1 = rels
                self.assertEqual(r2["tags"], ["v2.1.0-rc6"])
                self.assertEqual(r2["builds"], ["rel2def-bot-aaaa", "rel2def-bot-bbbb"])
                self.assertEqual((r2["spells_done"], r2["spells_total"]), (2, 3))
                self.assertEqual(r2["items_done"], 1)
                # Duplicate creature name is deduplicated so light & full modes stay in parity (2/2).
                self.assertEqual((r2["monsters_done"], r2["monsters_total"]), (2, 2))
                self.assertEqual((r1["spells_done"], r1["spells_total"]), (1, 3))
                self.assertEqual(r1["scenarios"], 1)
                by_rel = dashboard.coverage_by_release(home)
                self.assertEqual(dashboard.coverage(home, build="rel2def"), by_rel["rel2def"])
                with dashboard.coverage_session(skip_details_for={"rel1abc"}) as sess:
                    direct_rel = dashboard.coverage_by_release(home)
                    self.assertEqual(set(direct_rel), {"rel2def"})
                    sess_cov = dashboard.coverage(home)
                    self.assertEqual(sess_cov["releases"], rels)
                    self.assertEqual(set(sess["by_rel"]), {"rel2def"})
                dashboard._http_cov_cache = None
                with mock.patch.object(dashboard, "coverage", wraps=dashboard.coverage) as spy_cov:
                    h_all = dashboard._http_coverage(home)
                    h_rel = dashboard._http_coverage(home, build="rel2def")
                    h_empty = dashboard._http_coverage(home, build="nonexistent")
                    self.assertEqual(spy_cov.call_count, 1)
                    self.assertEqual(h_all["releases"], rels)
                    self.assertEqual(h_rel, by_rel["rel2def"])
                    self.assertEqual(h_empty["runs"], 0)
                    self.assertEqual(h_empty["scope"]["build"], "nonexistent")
                self.assertIsNotNone(dashboard._resolve_catalog(home, "../escape"))
                exact = dashboard.coverage(home, build="rel2def-bot-aaaa")
                self.assertEqual(exact["spells"]["Identify"]["effect"], 0)
                self.assertEqual(exact["spells"]["Magic Missile"]["effect"], 1)


class CoverageCacheTest(unittest.TestCase):
    def test_a_new_file_does_not_scan_every_other_cached_file(self) -> None:
        from unittest import mock
        class NoIteration(dict):
            def __iter__(self):
                raise AssertionError("full cache scan")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "uses.json"
            path.write_text('{"Read": 1}')
            with mock.patch.object(dashboard, "_cache", NoIteration()):
                self.assertEqual(dashboard.cached(path, dashboard.read_json), {"Read": 1})

    def test_changed_files_replace_their_previous_cache_entry(self) -> None:
        import os
        from unittest import mock
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "uses.json"
            path.write_text('{"Read": 1}')
            before = path.stat().st_mtime
            with mock.patch.object(dashboard, "_cache", {}):
                self.assertEqual(dashboard.cached(path, dashboard.read_json), {"Read": 1})
                path.write_text('{"Read": 2}')
                os.utime(path, (before + 2, before + 2))
                self.assertEqual(dashboard.cached(path, dashboard.read_json), {"Read": 2})
                self.assertEqual(len(dashboard._cache), 1)


class BalrogQualificationTest(unittest.TestCase):
    def test_historical_current_bot_and_uninterrupted_wins_are_distinct(self) -> None:
        from moria_playtest import qualification
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / "state-balrog.json").write_text(json.dumps({"items": {
                "c64/human-warrior": {"won": 1}, "c64/dwarf-priest": {"won": 0},
            }}))
            base = {"queue": "balrog", "goal": "balrog", "outcome": "reached", "platform": "c64",
                    "character": "human-warrior", "restarts": 0}
            runs = [dict(base, id="old", build="game-bot-old"),
                    dict(base, id="new-resumed", build="game-bot-new", resumed_from={"clvl": 40}),
                    dict(base, id="recovered", character="dwarf-priest", build="game-bot-new", restarts=1),
                    dict(base, id="fresh", character="human-mage", build="game-bot-new"),
                    dict(base, id="not-a-win", character="elf-priest", build="game-bot-new", outcome="died"),
                    dict(base, id="not-balrog", character="gnome-warrior", build="game-bot-new", goal="clvl10")]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in runs))
            report = qualification.report(home, {"c64": "game-bot-new"})
            self.assertEqual({k: report[k] for k in ("legal", "enrolled", "historical", "current", "fresh_current")},
                             {"legal": 31, "enrolled": 2, "historical": 3, "current": 3, "fresh_current": 1})
            rows = report["combinations"]
            self.assertEqual(rows["c64/human-warrior"]["current_runs"], ["new-resumed"])
            self.assertEqual(rows["c64/dwarf-priest"]["fresh_current_runs"], [])
            self.assertFalse(rows["c64/halfling-mage"]["enrolled"])
            changed = qualification.report(home, {"c64": "game-bot-later"})
            self.assertEqual((changed["historical"], changed["current"]), (3, 0))

    def test_qualification_reads_the_index_without_scanning_the_history_log(self) -> None:
        from unittest import mock
        from moria_playtest import qualification, records
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            records.insert({"id": "r1", "queue": "qualification", "goal": "balrog", "outcome": "reached",
                            "platform": "cpm", "character": "dwarf-priest", "build": "game-bot-b", "restarts": 0}, home)
            with mock.patch.object(Path, "open", side_effect=AssertionError("history scan")):
                report = qualification.report(home, {"cpm": "game-bot-b"})
            self.assertEqual((report["historical"], report["current"], report["fresh_current"]), (1, 1, 1))


class TraceTailTest(unittest.TestCase):
    def test_a_growing_trace_is_read_on_from_where_the_last_read_stopped(self) -> None:
        """2026-11-13: reading the 26 live traces from their start took 523
        of a 645-second publish; the page showed data 16 minutes stale."""
        import gzip
        import zlib
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "trace.jsonl.gz"
            raw = path.open("wb")
            pack = zlib.compressobj(6, zlib.DEFLATED, 16 + zlib.MAX_WBITS)
            def write(lo: int, hi: int) -> None:
                text = "".join(json.dumps({"step": i}) + "\n" for i in range(lo, hi))
                raw.write(pack.compress(text.encode()) + pack.flush(zlib.Z_SYNC_FLUSH))
                raw.flush()
            write(0, 500)
            self.assertEqual([r["step"] for r in dashboard.trace_tail(path, 3)], [497, 498, 499])
            first = dashboard._tails[str(path)].offset
            write(500, 1000)
            self.assertEqual([r["step"] for r in dashboard.trace_tail(path, 2)], [998, 999])
            self.assertGreater(dashboard._tails[str(path)].offset, first)          # read on, not again
            raw.write(pack.flush())
            raw.close()
            with gzip.open(path, "rt") as whole:
                last = [json.loads(line) for line in whole.read().splitlines()[-300:]]
            self.assertEqual(dashboard.trace_tail(path, 300), last)               # a longer tail: read again
            self.assertEqual(dashboard.trace_tail(path, 1), last[-1:])


class BalrogCampaignFindingsTest(unittest.TestCase):
    def _setup_campaign(self, home: Path, active: str | None = "game-cur") -> dict:
        from moria_playtest import queue as q
        campaigns = q.QualificationCampaigns(home)
        campaigns.state = {
            "active": active,
            "candidate": None,
            "campaigns": {
                "game-old": {"game": "game-old", "commit": "old111", "platforms": ["c128", "cpm"], "blocked": {}},
                "game-cur": {"game": "game-cur", "commit": "cur222", "platforms": ["c128", "cpm"],
                             "blocked": {"c128": {"run": "cur-c128-find", "reason": "finding", "at": 200.0}}},
            },
        }
        campaigns.save()
        for name in ("game-old", "game-cur"):
            balrog = q.Balrog(home / "campaigns" / name)
            balrog.join("c128")
            balrog.join("cpm")
            balrog.save()
        return {**q.DEFAULTS, "platforms": [], "epoch": "e", "qualification_enabled": True,
                "qualification_platforms": ["c128", "cpm"], "build_platforms": ["c128", "cpm"]}

    def test_exposes_active_campaign_findings_and_stuck_stalls_excluding_noise_and_old_campaigns(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            records = [
                {"id": "cur-c128-find", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 14, "max_dlvl": 9,
                 "ended": 200.0, "findings": ["view_mismatch: status HP=10 but memory has 12"]},
                {"id": "cur-a2-err", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "apple2", "character": "elf-mage", "outcome": "error", "clvl": 5, "max_dlvl": 2,
                 "ended": 250.0, "findings": ["error: RuntimeError('boom')"]},
                {"id": "cur-cpm-stuck", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "cpm", "character": "dwarf-priest", "outcome": "budget", "clvl": 39, "max_dlvl": 45,
                 "ended": 300.0, "findings": ["stall: no new map", "stuck: no experience and no new dungeon level for 120000 steps: 90000 XP on DL45"]},
                {"id": "cur-cpm-noise-1", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "cpm", "character": "human-rogue", "outcome": "budget", "clvl": 12, "max_dlvl": 6,
                 "ended": 310.0, "findings": ["stall: x", "loop: y", "unknown_prompt: z", "no_level: w", "load_retry: r"]},
                {"id": "cur-c128-died", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-mage", "outcome": "died", "clvl": 8, "max_dlvl": 4,
                 "ended": 320.0, "findings": ["no_level: no new character level"]},
                {"id": "old-c128-find", "queue": "balrog", "campaign": "game-old", "build": "game-old-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 20, "max_dlvl": 15,
                 "ended": 400.0, "findings": ["hang: old campaign"]},
                {"id": "legacy-cpm-stuck", "queue": "balrog", "build": "legacy-bot-1",
                 "platform": "cpm", "character": "human-warrior", "outcome": "budget", "clvl": 30, "max_dlvl": 20,
                 "ended": 410.0, "findings": ["stuck: legacy"]},
                {"id": "smoke-c128-find", "queue": "build", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 3, "max_dlvl": 1,
                 "ended": 420.0, "findings": ["hang: smoke run"]},
            ]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                data = dashboard.queue()
        findings = data["balrog_findings"]
        self.assertEqual(data["qualification_campaign"]["findings"], findings)
        self.assertEqual([f["id"] for f in findings], ["cur-c128-find", "cur-a2-err", "cur-cpm-stuck"])
        self.assertEqual([f["blocking"] for f in findings], [True, False, False])
        self.assertEqual(findings[0], {
            "id": "cur-c128-find", "platform": "c128", "character": "human-warrior", "outcome": "finding",
            "clvl": 14, "max_dlvl": 9, "ended": 200.0,
            "text": "view_mismatch: status HP=10 but memory has 12", "blocking": True, "count": 1,
        })
        self.assertTrue(findings[2]["text"].startswith("stuck: "))

    def test_repeated_stuck_stalls_are_summarized_and_bounded(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            records = [
                {"id": "cur-c128-find", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 10, "max_dlvl": 5,
                 "ended": 10.0, "findings": ["view_mismatch: status mismatch"]},
            ]
            for i in range(15):
                records.append({
                    "id": f"stuck-hw-{i}", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "platform": "cpm", "character": "human-warrior", "outcome": "budget", "clvl": 39, "max_dlvl": 40,
                    "ended": 100.0 + i, "findings": [f"stuck: no experience for 120000 steps: {i} XP on DL40"],
                })
            for i in range(12):
                records.append({
                    "id": f"stuck-other-{i}", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "platform": "cpm", "character": f"race{i}-warrior", "outcome": "budget", "clvl": 25, "max_dlvl": 20,
                    "ended": 200.0 + i, "findings": [f"stuck: no experience for 120000 steps: {i} XP on DL20"],
                })
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                data = dashboard.queue()
                findings = data["balrog_findings"]
                summary = data["balrog_findings_summary"]
        self.assertEqual(summary, {"blocking": 1, "cleared": 0, "stalls": 27, "groups": 13, "shown_groups": 10})
        self.assertEqual(findings[0]["id"], "cur-c128-find")
        self.assertTrue(findings[0]["blocking"])
        non_blocking = findings[1:]
        self.assertLessEqual(len(non_blocking), dashboard.BALROG_STUCK_LIMIT)
        self.assertEqual(non_blocking[0]["id"], "stuck-other-11")   # newest first among non-blocking
        # Include a test with fewer distinct characters so we also observe the collapsed count=15 entry.
        with tempfile.TemporaryDirectory() as tmp2:
            home2 = Path(tmp2)
            config2 = self._setup_campaign(home2, active="game-cur")
            same_char = [r for r in records if r["id"] == "cur-c128-find" or r["id"].startswith("stuck-hw-")]
            (home2 / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in same_char))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home2), mock.patch.object(q, "load_config", return_value=config2):
                collapsed = dashboard.queue()["balrog_findings"]
        self.assertEqual([f["id"] for f in collapsed], ["cur-c128-find", "stuck-hw-14"])
        self.assertEqual(collapsed[1]["count"], 15)

    def test_reads_active_campaign_findings_from_sqlite_index_and_handles_inactive(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q, records as run_records
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            rows = [
                {"id": "cur-db-find", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 11, "max_dlvl": 6,
                 "ended": 50.0, "findings": ["view_mismatch: db"]},
                {"id": "old-db-find", "queue": "balrog", "campaign": "game-old", "build": "game-old-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 11, "max_dlvl": 6,
                 "ended": 60.0, "findings": ["view_mismatch: old"]},
            ]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
            run_records.import_jsonl(home / "runs.jsonl", home, rebuild=True)
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                self.assertEqual([f["id"] for f in dashboard.queue()["balrog_findings"]], ["cur-db-find"])
            inactive_cfg = self._setup_campaign(home, active=None)
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=inactive_cfg):
                self.assertEqual(dashboard.queue()["balrog_findings"], [])

    def test_caches_sqlite_findings_updates_blocking_on_retry_and_falls_back_on_sqlite_error(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q, records as run_records
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            rows = [
                {"id": "cur-c128-find", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 31, "max_dlvl": 40,
                 "ended": 200.0, "findings": ["view_mismatch: bad player"]},
            ]
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
            run_records.import_jsonl(home / "runs.jsonl", home, rebuild=True)
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                first = dashboard.queue()["balrog_findings"]
                self.assertEqual((first[0]["id"], first[0]["blocking"]), ("cur-c128-find", True))
                with mock.patch.object(dashboard, "_summarize_balrog_findings", side_effect=AssertionError("rescan")):
                    second = dashboard.queue()["balrog_findings"]
                self.assertEqual(second, first)
                q.QualificationCampaigns(home).retry_target("c128")
                with mock.patch.object(dashboard, "_summarize_balrog_findings", side_effect=AssertionError("rescan")):
                    cleared = dashboard.queue()["balrog_findings"]
                self.assertEqual((cleared[0]["id"], cleared[0]["blocking"]), ("cur-c128-find", False))
            # Missing or null campaign["blocked"] must never mark historical defects blocking.
            campaigns = q.QualificationCampaigns(home)
            campaigns.state["campaigns"]["game-cur"]["blocked"] = None
            campaigns.save()
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                null_blocked = dashboard.queue()
                self.assertEqual(null_blocked["balrog_findings"][0]["blocking"], False)
                self.assertEqual(null_blocked["balrog_findings_summary"]["blocking"], 0)
            campaigns.state["campaigns"]["game-cur"].pop("blocked", None)
            campaigns.save()
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                self.assertEqual(dashboard.queue()["balrog_findings"][0]["blocking"], False)
            # Direct balrog_findings / balrog_findings_with_summary (blocked=None) must resolve qualification.json
            # and never mark historical defects blocking when "blocked" is None or missing.
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                direct_items, direct_sum = dashboard.balrog_findings_with_summary(home, "game-cur")
                self.assertEqual(direct_items[0]["blocking"], False)
                self.assertEqual(direct_sum["blocking"], 0)
            campaigns.state["campaigns"]["game-cur"]["blocked"] = {"c128": {"run": "cur-c128-find", "reason": "finding", "at": 200.0}}
            campaigns.save()
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                self.assertEqual(dashboard.balrog_findings(home, "game-cur")[0]["blocking"], True)
            # Corrupt JSON inside SQLite queue.db falls back cleanly to runs.jsonl instead of failing with JSONDecodeError.
            import sqlite3
            with sqlite3.connect(run_records.path(home)) as bad_db:
                bad_db.execute("UPDATE runs SET record = '{bad'")
                bad_db.commit()
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard, "_file_cache_keys", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                bad_json_fallback = dashboard.queue()
                self.assertEqual([f["id"] for f in bad_json_fallback["balrog_findings"]], ["cur-c128-find"])
            # Corrupt/0-byte queue.db falls back cleanly to runs.jsonl across all of dashboard.queue(),
            # and same-second/same-float-mtime runs.jsonl appends invalidate both balrog_findings and queue_runs.
            import os
            (home / "queue.db").write_bytes(b"")
            ts_ns = 1_700_000_000_000_000_000
            os.utime(home / "runs.jsonl", ns=(ts_ns, ts_ns))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard, "_file_cache_keys", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                fallback = dashboard.queue()
                self.assertEqual([f["id"] for f in fallback["balrog_findings"]], ["cur-c128-find"])
                self.assertEqual(fallback["runs"], 1)
                extra = {"id": "cur-cpm-stuck-new", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                         "platform": "cpm", "character": "human-warrior", "outcome": "budget", "clvl": 35, "max_dlvl": 38,
                         "ended": 250.0, "findings": ["stuck: same float mtime"]}
                (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in (*rows, extra)))
                os.utime(home / "runs.jsonl", ns=(ts_ns, ts_ns))
                updated = dashboard.queue()
                self.assertEqual([f["id"] for f in updated["balrog_findings"]], ["cur-c128-find", "cur-cpm-stuck-new"])
                self.assertEqual(updated["runs"], 2)
                self.assertEqual(len(updated["recent"]), 2)

    def test_cache_get_or_set_does_not_evict_newer_version_from_slow_older_build(self) -> None:
        import threading
        from unittest import mock
        started_v1 = threading.Event()
        allow_v1_finish = threading.Event()
        results: dict[str, str] = {}
        with mock.patch.object(dashboard, "_cache", {}), \
                mock.patch.object(dashboard, "_file_cache_keys", {}), \
                mock.patch.object(dashboard, "_file_cache_seq", {}):
            def build_v1() -> str:
                started_v1.set()
                self.assertTrue(allow_v1_finish.wait(timeout=2.0))
                return "v1"

            t1 = threading.Thread(target=lambda: results.__setitem__("t1", dashboard._cache_get_or_set("slot", ("slot", 1), build_v1)))
            t1.start()
            self.assertTrue(started_v1.wait(timeout=2.0))
            results["t2"] = dashboard._cache_get_or_set("slot", ("slot", 2), lambda: "v2")
            allow_v1_finish.set()
            t1.join(timeout=2.0)
            self.assertEqual(results, {"t2": "v2", "t1": "v1"})
            self.assertEqual(dashboard._cache.get(("slot", 2)), "v2")
            self.assertNotIn(("slot", 1), dashboard._cache)

    def test_dashboard_html_renders_balrog_findings_and_does_not_misattribute_smoke_blocks(self) -> None:
        import shutil
        import subprocess
        from unittest import mock
        from moria_playtest import queue as q
        node = shutil.which("node")
        if not node:
            self.skipTest("node is required to execute dashboard UI script tests")
        smoke_run = "smoke-c128-fail"
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            campaigns = q.QualificationCampaigns(home)
            campaigns.state["campaigns"]["game-cur"]["blocked"] = {"c128": {"run": smoke_run, "reason": "smoke finding", "at": 300.0}}
            campaigns.state["candidate"] = {
                "commit": "game-cur",
                "status": "smoke blocked",
                "smoke": {"targets": {"c128": {"ready": False, "failures": [{"run": smoke_run, "outcome": "finding"}]}}},
            }
            campaigns.save()
            balrog = q.Balrog(home / "campaigns" / "game-cur")
            balrog.state["items"]["c128/human-warrior"]["blocked"] = {"run": smoke_run, "reason": "smoke finding", "at": 300.0}
            balrog.save()
            records = [
                {"id": "cur-c128-old-balrog", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-paladin", "outcome": "finding", "clvl": 32, "max_dlvl": 40,
                 "ended": 200.0, "findings": ["view_mismatch: old balrog bug"]},
                {"id": smoke_run, "queue": "build", "campaign": "game-cur", "build": "game-cur-bot-1",
                 "platform": "c128", "character": "human-warrior", "outcome": "finding", "clvl": 3, "max_dlvl": 1,
                 "ended": 300.0, "started": 290.0, "findings": ["hang: smoke hang"]},
            ]
            for i in range(3):
                records.append({
                    "id": f"cur-cpm-stuck-{i}", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "platform": "cpm", "character": "elf-mage", "outcome": "budget", "clvl": 2, "max_dlvl": 1,
                    "ended": 310.0 + i, "findings": ["stuck: 100000 steps"],
                })
            for i in range(10):
                records.append({
                    "id": f"cur-cpm-extra-{i}", "queue": "balrog", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "platform": "cpm", "character": f"extra{i}-warrior", "outcome": "budget", "clvl": 20, "max_dlvl": 15,
                    "ended": 295.0 + i, "findings": ["stuck: 100000 steps"],
                })
            (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                qdata = dashboard.queue()
        page = (Path(__file__).resolve().parents[1] / "dashboard" / "index.html").read_text()
        start = page.index("<script>") + len("<script>")
        end = page.index("</script>", start)
        script = page[start:end]
        harness = """
const elems = {};
const cls = () => ({toggle(){}, remove(){}, add(){}});
const el = id => (elems[id] ||= {id, innerHTML: "", textContent: "", title: "", hidden: false, style: {}, classList: cls(), addEventListener(){}, closest(){return {classList: cls()};}, querySelector(){return null;}, querySelectorAll(){return [];}, options: []});
globalThis.window = {innerWidth: 1200};
globalThis.location = {hash: ""};
globalThis.setInterval = () => 0;
globalThis.localStorage = {getItem(){return null;}, setItem(){}};
globalThis.document = {
  getElementById: el,
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener: () => {},
  body: {},
};
globalThis.history = {replaceState(){}};
globalThis.fetch = async () => ({ok: false, status: 500, json: async () => ({})});
""" + script + f"""
qdata = {json.dumps(qdata)};
renderQueue();
console.log(JSON.stringify({{
  bline: elems.bline.innerHTML,
  bfindingsHidden: elems.bfindings.hidden,
  bfindings: elems.bfindings.innerHTML,
  balrog: elems.balrog.innerHTML,
}}));
"""
        proc = subprocess.run([node], input=harness, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = json.loads(proc.stdout)
        self.assertFalse(out["bfindingsHidden"])
        self.assertIn("1 cleared", out["bfindings"])
        self.assertIn("13 stalls (top 10 of 11 groups)", out["bfindings"])
        self.assertNotIn("1 blocking", out["bfindings"])
        self.assertIn("view_mismatch: old balrog bug", out["bfindings"])
        self.assertIn("(cleared)", out["bfindings"])
        self.assertIn("×3", out["bfindings"])
        # Smoke block tooltip must resolve to the smoke finding, never the old cleared Balrog finding.
        self.assertIn(f"{smoke_run}: hang: smoke hang", out["bline"])
        self.assertNotIn("old balrog bug", out["bline"])
        self.assertIn(f"{smoke_run}: hang: smoke hang", out["balrog"])
        self.assertNotIn("old balrog bug", out["balrog"])

    def test_cpm8080_and_all_ports_mapped_and_pgrid_columns_dynamic(self) -> None:
        import shutil
        import subprocess
        from moria_playtest import ports as port_defs
        from moria_playtest import queue as q

        ports_payload = dashboard.ports()
        self.assertIn("cpm8080", ports_payload["ports"])
        cfg = q.read_json(q.CONFIG)
        self.assertIn("cpm8080", cfg["build_platforms"])
        self.assertIn("cpm8080", cfg["qualification_platforms"])
        self.assertIn("vic20-p3", cfg["build_platforms"])
        self.assertIn("vic20-p3", cfg["qualification_platforms"])
        expected_ports = sorted(set(port_defs.PORTS) | set(ports_payload["ports"]) |
                                set(cfg["build_platforms"]) | set(cfg["qualification_platforms"]))

        node = shutil.which("node")
        if not node:
            self.skipTest("node not installed")
        page = (Path(__file__).resolve().parents[1] / "dashboard" / "index.html").read_text()
        start = page.index("<script>") + len("<script>")
        end = page.index("</script>", start)
        script = page[start:end]
        harness = """
const elems = {};
const cls = () => ({toggle(){}, remove(){}, add(){}});
const el = id => (elems[id] ||= {id, innerHTML: "", textContent: "", title: "", hidden: false, style: {}, classList: cls(), addEventListener(){}, closest(){return {classList: cls()};}, querySelector(){return null;}, querySelectorAll(){return [];}, options: []});
globalThis.window = {innerWidth: 1200};
globalThis.location = {hash: ""};
globalThis.setInterval = () => 0;
globalThis.localStorage = {getItem(){return null;}, setItem(){}};
globalThis.document = {
  getElementById: el,
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener: () => {},
  body: {},
};
globalThis.history = {replaceState(){}};
globalThis.fetch = async () => ({ok: false, status: 500, json: async () => ({})});
""" + script + f"""
cover = {json.dumps(ports_payload)};
renderPorts();
console.log(JSON.stringify({{
  portNames: PORT_NAMES,
  pgridCols: elems.pgrid.style.gridTemplateColumns,
  pgridHtml: elems.pgrid.innerHTML,
}}));
"""
        proc = subprocess.run([node], input=harness, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = json.loads(proc.stdout)
        for p in expected_ports:
            self.assertIn(p, out["portNames"])
        self.assertEqual(out["portNames"]["cpm8080"], "CP/M (8080)")
        self.assertEqual(out["pgridCols"], f"8rem repeat({len(ports_payload['ports'])}, minmax(0, 1fr))")
        self.assertIn("CP/M (8080)", out["pgridHtml"])

    def test_split_queue_and_http_sections(self) -> None:
        import io
        from unittest import mock
        sample = {
            "now": 1000.0,
            "service": {"up": True, "updated": 995.0, "build": "g1-bot-b1",
                        "build_state": {"playing": {"commit": "g1", "build": "g1-bot-b1"}},
                        "log": ["tick ok"], "build_queue_build": "g1-bot-b1",
                        "build_queue_state": {"playing": {"commit": "g1"}}},
            "config": {"qualification_platforms": ["c64", "plus4"], "build_platforms": ["c64", "plus4"]},
            "races": ["human"], "classes": ["warrior"], "characters": ["human-warrior"],
            "goal": {"name": "clvl10", "what": "Reach clvl 10."},
            "runs": 5, "recent": [], "subqueues": [], "archived": [{"name": "old"}],
            "platforms": {}, "ratings": {}, "features": {}, "difficulty": {},
            "slowest_success": None, "budget": 2000000,
            "live": [{
                "id": "run-1", "queue": "balrog", "platform": "c64", "character": "human-warrior",
                "goal": "balrog", "build": "g1-bot-b1", "paused": False,
                "status": {"clvl": 35, "dlvl": 40, "hp": 300, "mhp": 350, "xp": 99999,
                           "steps_per_s": 500, "rows": ["top-row"], "colors": "0f0f0f0f0f0f0f", "timeline": [[1, 10]]},
            }, {
                "id": "run-2", "queue": "balrog", "platform": "plus4", "character": "elf-mage",
                "goal": "balrog", "build": "g1-bot-b1", "paused": False,
                "status": {"clvl": 10, "dlvl": 5, "hp": 50, "mhp": 60, "xp": 1000,
                           "steps_per_s": 300, "rows": ["low-row"], "colors": "0f0f0f0f0f0f0f", "timeline": [[1, 10]]},
            }],
            "balrog": {"items": {
                "c64/human-warrior": {"platform": "c64", "character": "human-warrior", "won": 1, "runs": 2,
                                      "best": {"clvl": 40, "max_dlvl": 50, "run": "win-1"},
                                      "last": {"id": "win-1", "outcome": "reached", "steps": 12345, "ended": 950.0},
                                      "wins": [{"id": "win-1", "restores": 0, "ended": 950.0}]},
                "plus4/human-warrior": {"platform": "plus4", "character": "human-warrior", "won": 0, "runs": 1,
                                        "blocked": {"run": "smoke-fail", "reason": "smoke finding"}},
            }, "order": []},
            "qualification_campaign": {"enabled": True, "active": "g1", "commit": "g1",
                                       "platforms": ["c64", "plus4"], "planned_total": 2,
                                       "passed": 1, "blocked": {"plus4": {"run": "smoke-fail", "reason": "smoke finding"}}},
            "balrog_qualification": {}, "balrog_kills": {"total": {"Balrog": 1}, "runs": 1},
            "balrog_findings": [], "balrog_findings_summary": {"blocking": 0, "cleared": 0, "stalls": 0},
            "monsters": {"creatures": {"Kobold": {"slain": {"build": 2}, "met": {"build": 3}, "killed": {}}}, "runs": 2},
            "coverage": {"spells": {}, "items_by_id": {}, "monsters": {}},
            "build_queue": {"platforms": {"c64": {"build": "g1-bot-b1", "next": 1, "items": {"human-warrior": {}}}}},
            "builds": [{"build": "g1-bot-b1", "ordinal": 0, "commit": "g1", "tags": [], "subject": "fix",
                        "start": 900.0, "end": None, "games": 2, "reached": 1, "lo": 0.1, "hi": 0.9,
                        "median_clvl": 8, "findings": 1, "notes": 0, "ports": {"c64": [1, 1], "plus4": [1, 0]},
                        "detail": {"c64": {"games": 1, "reached": 1, "died": 0, "played": 1, "findings": []},
                                   "plus4": {"games": 1, "reached": 0, "died": 1, "played": 1,
                                             "findings": [{"id": "smoke-fail", "character": "human-warrior", "text": "hang: boom"}]}}}],
        }
        slices = dashboard.split_queue(sample)
        self.assertEqual(set(slices), {"queue-summary", "queue-live", "queue-builds", "queue-balrog",
                                       "queue-balrog-charts", "queue-coverage", "queue-monsters", "queue-history"})
        summary = slices["queue-summary"]
        by_id = {r["id"]: r for r in summary["live"]}
        # Only the top-ranked live run retains its screen in queue-summary; others are stripped.
        self.assertEqual(by_id["run-1"]["status"]["rows"], ["top-row"])
        self.assertIn("colors", by_id["run-1"]["status"])
        self.assertNotIn("timeline", by_id["run-1"]["status"])
        self.assertNotIn("rows", by_id["run-2"]["status"])
        self.assertNotIn("colors", by_id["run-2"]["status"])
        self.assertEqual(by_id["run-1"]["status"]["clvl"], 35)
        self.assertEqual(summary["balrog_summary"]["won"], 1)
        self.assertEqual(summary["balrog_summary"]["total"], 2)
        self.assertEqual(summary["balrog_summary"]["blocked"], 1)
        self.assertEqual(summary["balrog_summary"]["winners"][0]["run"], "win-1")
        self.assertEqual(summary["smoke_summary"]["findings"], 1)
        self.assertEqual(slices["queue-live"]["live"][0]["status"]["rows"], ["top-row"])
        self.assertEqual(slices["queue-live"]["live"][1]["status"]["rows"], ["low-row"])
        self.assertEqual(slices["queue-balrog"]["smoke_findings"][0]["id"], "smoke-fail")

        # Verify every /api/queue_* route serves its slice via make_handler().
        handler_cls = dashboard.make_handler()
        for sec in ("summary", "live", "builds", "balrog", "balrog_charts", "coverage", "monsters", "history"):
            with mock.patch.object(dashboard, "queue_section", return_value={"section": sec}) as mocked:
                h = object.__new__(handler_cls)
                h.path = f"/api/queue_{sec}"
                h.request_version = "HTTP/1.1"
                h.requestline = f"GET /api/queue_{sec} HTTP/1.1"
                h.command = "GET"
                h.headers = {}
                h.client_address = ("127.0.0.1", 12345)
                h.wfile = io.BytesIO()
                h._headers_buffer = []
                h.do_GET()
                mocked.assert_called_once_with(sec)
                raw = h.wfile.getvalue().decode()
                self.assertIn(f'"section": "{sec}"', raw)

    def test_dashboard_html_overview_views_and_filters(self) -> None:
        import shutil
        import subprocess
        node = shutil.which("node")
        if not node:
            self.skipTest("node is required to execute dashboard UI script tests")
        page = (Path(__file__).resolve().parents[1] / "dashboard" / "index.html").read_text()
        script = page[page.index("<script>") + len("<script>"):page.index("</script>")]
        payload = {
            "now": 1000.0,
            "service": {"up": True, "updated": 995.0, "build": "abc12345-bot-deadbeef",
                        "build_state": {"playing": {"commit": "abc12345", "build": "abc12345-bot-deadbeef"}},
                        "log": ["ok line"], "build_queue_build": "abc12345-bot-deadbeef",
                        "build_queue_state": {"playing": {"commit": "abc12345"}}},
            "config": {"qualification_platforms": ["c64"], "build_platforms": ["c64"]},
            "races": ["human"], "classes": ["warrior"], "characters": ["human-warrior"],
            "goal": {"name": "clvl10", "what": "Reach clvl 10."},
            "runs": 10, "recent": [], "subqueues": [],
            "qualification_campaign": {"enabled": True, "active": "abc12345", "commit": "abc12345",
                                       "platforms": ["c64"], "planned_total": 1, "passed": 1, "blocked": {}},
            "balrog_findings": [], "balrog_findings_summary": {"blocking": 0, "cleared": 0, "stalls": 0},
            "balrog_kills": {"total": {"Balrog": 1}, "runs": 1},
            "balrog_summary": {
                "total": 1, "won": 1, "playing": 1, "blocked": 0,
                "winners": [{"platform": "c64", "character": "human-warrior", "clvl": 40, "max_dlvl": 50,
                             "steps": 123456, "ended": 950.0, "run": "win-1"}],
                "by_port": {"c64": {"won": 1, "total": 1, "blocked": 0, "live": 1}},
            },
            "smoke_summary": {
                "current": {"commit": "abc12345", "games": 2, "reached": 2, "findings": 0},
                "games": 2, "reached": 2, "findings": 0, "played": 2, "combos": 2,
                "by_port": {"c64": {"games": 2, "reached": 2, "findings": 0, "played": 2, "combos": 2, "live": 0}},
            },
            "live": [
                {"id": "low", "queue": "balrog", "platform": "c64", "character": "human-warrior",
                 "build": "abc12345-bot-deadbeef", "paused": False,
                 "status": {"clvl": 5, "dlvl": 3, "hp": 20, "mhp": 30, "xp": 100, "steps_per_s": 200}},
                {"id": "high", "queue": "balrog", "platform": "c64", "character": "human-paladin",
                 "build": "abc12345-bot-deadbeef", "paused": False,
                 "status": {"clvl": 38, "dlvl": 45, "hp": 400, "mhp": 500, "xp": 5000000, "steps_per_s": 400,
                            "rows": ["@...#"], "colors": "010707070b"}},
            ],
            "monsters": {"creatures": {
                "Kobold": {"slain": {"build": 5}, "met": {"build": 8}, "killed": {"build": 1}},
                "Grid Bug": {"slain": {"build": 3}, "met": {"build": 4}, "killed": {}},
            }, "runs": 10, "since": "20261201"},
            "coverage": {
                "default_release": "rel2def",
                "releases": [
                    {"release": "rel2def", "commit": "rel2def000", "tags": ["v2.1.0-rc6"],
                     "subject": "latest rel", "spells_done": 1, "spells_total": 1,
                     "items_done": 1, "items_total": 1, "monsters_done": 1, "monsters_total": 1,
                     "runs": 5, "scenarios": 1},
                    {"release": "rel1abc", "commit": "rel1abc000", "tags": [],
                     "subject": "older rel", "spells_done": 0, "spells_total": 1,
                     "items_done": 0, "items_total": 1, "monsters_done": 0, "monsters_total": 1,
                     "runs": 3, "scenarios": 0},
                ],
                "spells": {"Detect Evil": {
                    "classes": {"mage": 2},
                    "by_class": {"mage": {"run_cast": 0, "run_effect": 0, "scenario_cast": 0, "scenario_effect": 0, "legacy_effect": 1}},
                }},
                "items_by_id": {"83": {"name": "Scroll of Test", "category": "scroll", "attempted": 1,
                                       "consumed": 1, "charge_spent": 0, "effect_verified": 1,
                                       "natural": {"effect_verified": 1}, "controlled": {"effect_verified": 0}, "egos": {}}},
                "monsters": {"Kobold": {"met": 2, "slain": 1}},
                "runs_with_item_outcomes": 2,
                "controlled_scenarios": 1,
                "foreign_catalogs": {},
            },
        }
        rel2_detail = {
            "scope": {"platform": "", "build": "rel2def", "class": ""},
            "spells": {"Detect Evil": {
                "classes": {"mage": 2},
                "by_class": {"mage": {"run_cast": 1, "run_effect": 1, "scenario_cast": 0, "scenario_effect": 0, "legacy_effect": 0}},
            }},
            "items_by_id": {"83": {"name": "Scroll of Test", "category": "scroll", "attempted": 1,
                                   "consumed": 1, "charge_spent": 0, "effect_verified": 1,
                                   "natural": {"effect_verified": 1}, "controlled": {"effect_verified": 0}, "egos": {}}},
            "monsters": {"Kobold": {"met": 1, "slain": 1}},
            "runs_with_item_outcomes": 1,
            "controlled_scenarios": 1,
            "foreign_catalogs": {},
        }
        harness = """
const elems = {};
const cls = () => {
  const s = new Set();
  return {toggle(k, f){ if (f === undefined) f = !s.has(k); f ? s.add(k) : s.delete(k); },
          remove(k){ s.delete(k); }, add(k){ s.add(k); }, contains(k){ return s.has(k); }};
};
const el = id => (elems[id] ||= {id, innerHTML: "", textContent: "", title: "", value: "", hidden: false, style: {}, classList: cls(), addEventListener(){}, closest(){return {classList: cls()};}, querySelector(){return null;}, querySelectorAll(){return [];}, options: []});
globalThis.window = {innerWidth: 1200};
globalThis.location = {hash: ""};
globalThis.setInterval = () => 0;
globalThis.localStorage = {getItem(){return null;}, setItem(){}};
globalThis.document = {
  getElementById: el,
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener: () => {},
  body: {},
};
globalThis.history = {replaceState(){}};
const relDetail = """ + json.dumps(rel2_detail) + """;
let fetchCalls = 0;
globalThis.fetch = async url => {
  if (String(url).includes("build=rel2def")) {
    fetchCalls += 1;
    return {ok: true, status: 200, json: async () => relDetail};
  }
  return {ok: false, status: 500, json: async () => ({})};
};
""" + script + f"""
(async () => {{
  qdata = {json.dumps(payload)};
  renderQueue();
  // Second poll before initial fetch resolves must reuse the in-flight request cleanly.
  renderCoverage(JSON.parse(JSON.stringify(qdata)));
  // Switching to All builds and back while rel2def is still in flight must show loading state without re-fetching.
  loadCoverageRelease("");
  loadCoverageRelease("rel2def");
  const midSwitchCov = elems["coverage"].innerHTML;
  const midSwitchCount = elems["covcount"].textContent;
  await new Promise(r => setTimeout(r, 0));
  const rel2Cov = elems["coverage"].innerHTML;
  const rel2Head = elems["cov-releases"].innerHTML;
  const rel2Sel = elems["cov-release-filter"].value;
  // Polling with a new object reference and unchanged counts must reuse cache without re-fetching.
  qdata = JSON.parse(JSON.stringify(qdata));
  renderCoverage(qdata);
  const pollFetchCalls = fetchCalls;
  loadCoverageRelease("");
  const allCov = elems["coverage"].innerHTML;
  const allCount = elems["covcount"].textContent;
  // Fetch failure while switching to an uncached release must clear the Loading indicator.
  global.fetch = () => Promise.resolve({{ok: false}});
  loadCoverageRelease("rel1abc");
  await new Promise(r => setTimeout(r, 0));
  const errCov = elems["coverage"].innerHTML;
  const errCount = elems["covcount"].textContent;
  setView("balrog", {{updateHash: false}});
  const afterBalrogOn = elems["view-balrog"].classList.contains("on");
  const afterOverviewOn = elems["view-overview"].classList.contains("on");
  monQuery = "kobold";
  renderMonsters(qdata);
  console.log(JSON.stringify({{
    alerts: elems["ov-alerts"].innerHTML,
    kpis: elems["ov-kpis"].innerHTML,
    spotlight: elems["ov-spotlight"].innerHTML,
    contenders: elems["ov-contenders"].innerHTML,
    wins: elems["ov-wins"].innerHTML,
    ports: elems["ov-ports"].innerHTML,
    afterBalrogOn,
    afterOverviewOn,
    montable: elems["montable"].innerHTML,
    midSwitchCov,
    midSwitchCount,
    rel2Cov,
    rel2Head,
    rel2Sel,
    pollFetchCalls,
    allCov,
    allCount,
    errCov,
    errCount,
  }}));
}})();
"""
        proc = subprocess.run([node], input=harness, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = json.loads(proc.stdout)
        self.assertIn("All systems nominal", out["alerts"])
        self.assertIn("abc12345", out["kpis"])
        self.assertIn("bot-deadbeef", out["kpis"])
        self.assertIn("spotlight-scr", out["spotlight"])
        self.assertIn("Human Paladin", out["spotlight"])
        self.assertIn("@", out["spotlight"])
        self.assertIn("Human Paladin", out["contenders"])
        # Higher clvl run must appear before lower clvl run.
        self.assertLess(out["contenders"].index("Human Paladin"), out["contenders"].index("Human Warrior"))
        self.assertIn("Human Warrior", out["wins"])
        self.assertIn("C64", out["ports"])
        self.assertTrue(out["afterBalrogOn"])
        self.assertFalse(out["afterOverviewOn"])
        self.assertIn("Kobold", out["montable"])
        self.assertNotIn("Grid Bug", out["montable"])
        self.assertIn("Loading release coverage", out["midSwitchCov"])
        self.assertIn("Loading", out["midSwitchCount"])
        self.assertEqual(out["rel2Sel"], "rel2def")
        self.assertEqual(out["pollFetchCalls"], 1)
        self.assertIn("v2.1.0-rc6", out["rel2Head"])
        self.assertIn("All builds", out["rel2Head"])
        self.assertIn("1 of 1", out["rel2Cov"])
        self.assertIn("1 of 1", out["allCov"])
        self.assertIn("All builds", out["allCount"])
        self.assertIn("Failed to load", out["errCov"])
        self.assertIn("Load failed", out["errCount"])

    def test_balrog_analytics_aggregates_speed_milestones_bands_cells_and_scopes(self) -> None:
        from unittest import mock
        from moria_playtest import queue as q
        from moria_playtest import records as run_records

        sample_records = [
            # Campaign game-cur: 2 wins + 2 deaths + 1 budget (with resumed run & outlier clvl5)
            {
                "id": "r1-win-shot", "queue": "balrog", "platform": "plus4-cart", "character": "human-paladin",
                "outcome": "reached", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 4000000, "wall_s": 25000.0, "clvl": 40, "max_dlvl": 50, "ended": 500.0,
                "milestones": {"clvl5": 7000, "clvl10": 27000, "clvl20": 150000, "clvl30": 500000, "clvl35": 900000, "clvl40": 3900000, "dl50": 3950000},
                "features": {"huge_ignored": list(range(500))},
            },
            {
                "id": "r2-win-resumed", "queue": "balrog", "platform": "c128", "character": "elf-mage",
                "outcome": "reached", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 4200000, "wall_s": 10000.0, "clvl": 40, "max_dlvl": 50, "ended": 600.0,
                "resumed_from": {"step": 3200000, "restores": 2},
                "milestones": {"clvl5": 8000, "clvl10": 28000, "clvl30": 600000, "clvl40": 4100000},
            },
            {
                "id": "r3-die-outlier", "queue": "balrog", "platform": "plus4-cart", "character": "dwarf-warrior",
                "outcome": "died", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 220000, "wall_s": 1375.0, "clvl": 5, "max_dlvl": 4, "ended": 400.0,
                "milestones": {"clvl5": 200000},
                "death": {"killer": "Cave Orc", "cause": "Cave Orc"},
            },
            {
                "id": "r4-die-endgame", "queue": "balrog", "platform": "c128", "character": "human-paladin",
                "outcome": "died", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 800000, "wall_s": 8000.0, "clvl": 32, "max_dlvl": 40, "ended": 450.0,
                "milestones": {"clvl5": 7000, "clvl10": 25000, "clvl30": 520000},
                "death": {"killer": "Ancient Red Dragon", "cause": "breath"},
            },
            {
                "id": "r5-budget", "queue": "balrog", "platform": "plus4-cart", "character": "elf-mage",
                "outcome": "budget", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 100000, "wall_s": 625.0, "clvl": 18, "max_dlvl": 16, "ended": 460.0,
                "milestones": {"clvl5": 6000, "clvl10": 21000},
            },
            # Older campaign record
            {
                "id": "r6-old-die", "queue": "balrog", "platform": "c128", "character": "dwarf-warrior",
                "outcome": "died", "campaign": "game-old", "build": "game-old-bot-0",
                "steps": 50000, "wall_s": 500.0, "clvl": 20, "max_dlvl": 18, "ended": 100.0,
                "milestones": {"clvl5": 7000, "clvl10": 22000},
                "death": {"killer": "Troll", "cause": "Troll"},
            },
            # Non-balrog & finding should be excluded
            {
                "id": "r7-smoke", "queue": "build", "platform": "c128", "character": "human-warrior",
                "outcome": "reached", "campaign": "game-cur", "build": "game-cur-bot-1",
                "steps": 1000, "wall_s": 10.0, "clvl": 10, "max_dlvl": 5, "ended": 700.0,
            },
        ]

        for use_sqlite in (True, False):
            with self.subTest(use_sqlite=use_sqlite), tempfile.TemporaryDirectory() as tmp:
                home = Path(tmp)
                if use_sqlite:
                    for rec in sample_records:
                        run_records.insert(rec, home)
                else:
                    (home / "runs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in sample_records))
                with mock.patch.object(dashboard, "_cache", {}):
                    res = dashboard.balrog_analytics(home, "game-cur")

                self.assertEqual(res["active_campaign"], "game-cur")
                self.assertEqual(res["default_scope"], "all")  # only 2 wins in current (<5)
                a = res["scopes"]["all"]
                c = res["scopes"]["current"]
                self.assertEqual(a["totals"]["runs"], 6)
                self.assertEqual(c["totals"]["runs"], 5)
                self.assertEqual(a["totals"]["wins"], 2)
                self.assertEqual(a["totals"]["deaths"], 3)
                self.assertEqual(a["totals"]["budgets"], 1)
                self.assertEqual(a["totals"]["completed"], 5)

                # Throughput subtracts resumed_from.step on r2-win-resumed: delta=1,000,000 wall=10,000
                # c128 total delta = 1,000,000 + 800,000 + 50,000 = 1,850,000; wall = 10,000 + 8,000 + 500 = 18,500 => 100.0 steps/s
                self.assertAlmostEqual(a["by_port"]["plus4-cart"]["steps_per_sec"], 160.0, places=2)
                self.assertAlmostEqual(a["by_port"]["c128"]["steps_per_sec"], 100.0, places=2)
                self.assertEqual(a["totals"]["fastest_port"], "plus4-cart")

                # Median (p50) is immune to the 200k clvl5 outlier: sorted [6000, 7000, 7000, 7000, 8000, 200000] => p50=7000, avg=39167
                l15 = a["global"]["bands"]["L1-5"]
                self.assertEqual(l15["p50"], 7000)
                self.assertGreater(l15["avg"], 35000)
                self.assertEqual(l15["n"], 6)
                self.assertEqual(a["global"]["bands"]["L5-10"]["p50"], 18000)
                self.assertEqual(a["global"]["bands"]["L40-Win"]["p50"], 100000)

                # Cells are lean: only BALROG_CELL_MILESTONES, no bands or survival
                cell = a["cells"]["plus4-cart/human-paladin"]
                self.assertNotIn("bands", cell)
                self.assertNotIn("survival", cell)
                self.assertNotIn("dl50", cell["milestones"])
                self.assertIn("clvl10", cell["milestones"])
                self.assertIn("clvl40", cell["milestones"])
                self.assertEqual(cell["win_steps_p50"], 4000000)
                self.assertEqual(cell["est_win_wall_p50_s"], 25000.0)

                # Deaths & killer tiers
                self.assertEqual(a["death_by_clvl"]["5"], 1)
                self.assertEqual(a["death_by_clvl"]["20"], 1)
                self.assertEqual(a["death_by_clvl"]["32"], 1)
                self.assertEqual(a["killers"]["early"][0]["name"], "Cave Orc")
                self.assertEqual(a["killers"]["mid"][0]["name"], "Troll")
                self.assertEqual(a["killers"]["endgame"][0]["name"], "Ancient Red Dragon")

                # wins_list includes est_win_wall_s and resumed flag
                wins_by_id = {w["id"]: w for w in a["wins_list"]}
                self.assertAlmostEqual(wins_by_id["r1-win-shot"]["est_win_wall_s"], 25000.0, places=1)
                self.assertFalse(wins_by_id["r1-win-shot"]["resumed"])
                self.assertTrue(wins_by_id["r2-win-resumed"]["resumed"])
                self.assertEqual(wins_by_id["r2-win-resumed"]["restores"], 2)
                self.assertAlmostEqual(wins_by_id["r2-win-resumed"]["est_win_wall_s"], 42000.0, places=1)

        # Verify split_queue and queue_section("balrog_charts") wiring
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            for rec in sample_records:
                run_records.insert(rec, home)
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                sec = dashboard.queue_section("balrog_charts")
                self.assertIn("balrog_analytics", sec)
                self.assertEqual(sec["balrog_analytics"]["scopes"]["all"]["totals"]["runs"], 6)
                slices = dashboard.split_queue(dashboard.queue())
                self.assertIn("queue-balrog-charts", slices)
                self.assertEqual(slices["queue-balrog-charts"]["balrog_analytics"]["scopes"]["all"]["totals"]["wins"], 2)

    def test_dashboard_html_renders_balrog_charts_view(self) -> None:
        import shutil
        import subprocess
        from unittest import mock
        from moria_playtest import queue as q
        from moria_playtest import records as run_records

        node = shutil.which("node")
        if not node:
            self.skipTest("node is required to execute dashboard UI script tests")

        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = self._setup_campaign(home, active="game-cur")
            recs = [
                {
                    "id": "w1", "queue": "balrog", "platform": "plus4-cart", "character": "human-paladin",
                    "outcome": "reached", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "steps": 4000000, "wall_s": 25000.0, "clvl": 40, "max_dlvl": 50, "ended": 500.0,
                    "milestones": {"clvl5": 7000, "clvl10": 27000, "clvl20": 150000, "clvl30": 500000, "clvl35": 900000, "clvl40": 3900000},
                },
                {
                    "id": "d1", "queue": "balrog", "platform": "c128", "character": "elf-mage",
                    "outcome": "died", "campaign": "game-cur", "build": "game-cur-bot-1",
                    "steps": 550000, "wall_s": 5500.0, "clvl": 30, "max_dlvl": 35, "ended": 400.0,
                    "milestones": {"clvl5": 6500, "clvl10": 22000, "clvl30": 520000},
                    "death": {"killer": "Balrog", "cause": "Balrog"},
                },
            ]
            for rec in recs:
                run_records.insert(rec, home)
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                payload = dashboard.queue_section("balrog_charts")

        page = (Path(__file__).resolve().parents[1] / "dashboard" / "index.html").read_text()
        start = page.index("<script>") + len("<script>")
        end = page.index("</script>", start)
        script = page[start:end]
        harness = """
const elems = {};
const cls = () => ({toggle(){}, remove(){}, add(){}});
const el = id => (elems[id] ||= {id, value: "all", innerHTML: "", textContent: "", title: "", hidden: false, style: {}, dataset: {}, classList: cls(), addEventListener(){}, closest(){return {classList: cls()};}, querySelector(){return null;}, querySelectorAll(){return [];}, options: []});
globalThis.window = {innerWidth: 1200};
globalThis.location = {hash: "#balrog-charts"};
globalThis.setInterval = () => 0;
globalThis.localStorage = {getItem(){return null;}, setItem(){}};
globalThis.document = {
  getElementById: el,
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener: () => {},
  body: {},
};
globalThis.history = {replaceState(){}};
const PAYLOAD = """ + json.dumps(payload) + """;
globalThis.fetch = async url => {
  if (String(url).includes("balrog_charts") || String(url).includes("balrog-charts")) {
    return {ok: true, status: 200, json: async () => PAYLOAD};
  }
  return {ok: false, status: 500, json: async () => ({})};
};
""" + script + """
setTimeout(() => {
  qdata = PAYLOAD;
  renderBalrogCharts(qdata);
  // Also switch to time + avg + cum + port to exercise alternate branches
  bcUnit = "time"; bcStat = "avg"; bcProgMode = "cum"; bcProgGroup = "port";
  renderBalrogCharts(qdata);
  console.log(JSON.stringify({
    kpis: elems["bchart-kpis"].innerHTML,
    prog: elems["bchart-progression"].innerHTML,
    hm: elems["bchart-heatmap"].innerHTML,
    speed: elems["bchart-port-speed"].innerHTML,
    pace: elems["bchart-port-pace"].innerHTML,
    chars: elems["bchart-chars"].innerHTML,
    funnel: elems["bchart-funnel"].innerHTML,
    deaths: elems["bchart-deaths"].innerHTML,
    scatter: elems["bchart-scatter"].innerHTML,
    killers: elems["bchart-killers"].innerHTML,
  }));
}, 10);
"""
        proc = subprocess.run([node], input=harness, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        out = json.loads(proc.stdout)
        self.assertIn("Plus/4 Cartridge", out["kpis"])
        self.assertIn("<svg", out["prog"])
        self.assertIn("bchart-hm", out["hm"])
        self.assertIn("Human Paladin", out["hm"])
        self.assertIn("<svg", out["speed"])
        self.assertIn("160.0/s", out["speed"])
        self.assertIn("<svg", out["pace"])
        self.assertIn("<svg", out["chars"])
        self.assertIn("CL30", out["funnel"])
        self.assertIn("<svg", out["deaths"])
        self.assertIn("<circle", out["scatter"])
        self.assertIn("Balrog", out["killers"])


class WorkerNodesDashboardTest(unittest.TestCase):
    def test_backend_exposes_sanitized_remote_workers_and_node_across_slices(self) -> None:
        from unittest import mock
        from moria_playtest import publish, queue as q
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            config = {**q.DEFAULTS, "workers": 2, "qualification_workers": 2, "platforms": [], "epoch": "e",
                      "qualification_enabled": False, "build_platforms": ["c64"], "qualification_platforms": ["c64"]}
            service = {
                "updated": 1000.0,
                "build": "abc123",
                "remote_workers": {
                    "steambox": {
                        "active": 2,
                        "last_seen": 995.0,
                        "ports": ["c64", "c128", "cpm"],
                        "fingerprints": {"vice": "3.10"},
                        "secret_path": "/home/deck/secret",
                    }
                },
            }
            running = {
                "r-local": {
                    "queue": "balrog", "platform": "c64", "character": "human-warrior", "goal": "balrog",
                    "seed": 1, "step_budget": 1000, "paused": False, "started": 900.0, "commit": "abc123",
                },
                "r-remote": {
                    "queue": "balrog", "platform": "c128", "character": "elf-mage", "goal": "balrog",
                    "seed": 2, "step_budget": 1000, "paused": False, "started": 910.0, "commit": "abc123",
                    "remote": {"node": "steambox", "slot": 0},
                },
            }
            (home / "service.json").write_text(json.dumps(service))
            (home / "running.json").write_text(json.dumps(running))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard.time, "time", return_value=1000.0), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                data = dashboard.queue()
                slices = dashboard.split_queue(data)
                qr_local = dashboard.queue_run("r-local")
                qr_remote = dashboard.queue_run("r-remote")

            self.assertEqual(data["service"]["remote_workers"], {
                "steambox": {"last_seen": 995.0, "ports": 3},
            })
            nodes_by_id = {r["id"]: r["node"] for r in data["live"]}
            self.assertEqual(nodes_by_id, {"r-local": None, "r-remote": "steambox"})
            self.assertIsNone(qr_local["run"]["node"])
            self.assertEqual(qr_remote["run"]["node"], "steambox")

            for name in ("queue-summary", "queue-live", "queue-balrog"):
                sl = slices[name]
                self.assertEqual(sl["service"]["remote_workers"], {
                    "steambox": {"last_seen": 995.0, "ports": 3},
                })
                self.assertEqual({r["id"]: r["node"] for r in sl["live"]}, nodes_by_id)
                scrubbed = publish.scrub(sl)
                self.assertEqual(scrubbed["service"]["remote_workers"], sl["service"]["remote_workers"])
                self.assertEqual({r["id"]: r["node"] for r in scrubbed["live"]}, nodes_by_id)

            # Malformed ports/last_seen types (including bool/NaN/Inf), empty key, and non-dict container must not crash _queue_data().
            service["remote_workers"][""] = {"last_seen": 995.0, "ports": 2}
            service["remote_workers"]["weird"] = {"last_seen": "bad", "ports": 12}
            service["remote_workers"]["boolish"] = {"last_seen": True, "ports": True}
            service["remote_workers"]["nonfinite"] = {"last_seen": float("inf"), "ports": float("nan")}
            (home / "service.json").write_text(json.dumps(service))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard.time, "time", return_value=1000.0), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                coerced = dashboard.queue()["service"]["remote_workers"]
            self.assertNotIn("", coerced)
            self.assertEqual(coerced["weird"], {"last_seen": None, "ports": 12})
            self.assertEqual(coerced["boolish"], {"last_seen": None, "ports": 0})
            self.assertEqual(coerced["nonfinite"], {"last_seen": None, "ports": 0})

            service["remote_workers"] = "not-a-dict"
            (home / "service.json").write_text(json.dumps(service))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard.time, "time", return_value=1000.0), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                self.assertEqual(dashboard.queue()["service"]["remote_workers"], {})

            # Malformed non-dict job["remote"] and non-str/empty node values must normalize to None in queue_live().
            running["r-bad-remote"] = {
                "queue": "balrog", "platform": "c64", "character": "human-rogue", "goal": "balrog",
                "seed": 3, "step_budget": 1000, "paused": False, "started": 920.0, "commit": "abc123",
                "remote": "steambox",
            }
            running["r-num-node"] = {
                "queue": "balrog", "platform": "c64", "character": "human-mage", "goal": "balrog",
                "seed": 4, "step_budget": 1000, "paused": False, "started": 921.0, "commit": "abc123",
                "remote": {"node": 123},
            }
            running["r-empty-node"] = {
                "queue": "balrog", "platform": "c64", "character": "dwarf-priest", "goal": "balrog",
                "seed": 5, "step_budget": 1000, "paused": False, "started": 922.0, "commit": "abc123",
                "remote": {"node": ""},
            }
            (home / "running.json").write_text(json.dumps(running))
            with mock.patch.object(dashboard, "_cache", {}), \
                    mock.patch.object(dashboard.time, "time", return_value=1000.0), \
                    mock.patch.object(q, "HOME", home), mock.patch.object(q, "load_config", return_value=config):
                bad_live = {r["id"]: r["node"] for r in dashboard.queue()["live"]}
            self.assertIsNone(bad_live["r-bad-remote"])
            self.assertIsNone(bad_live["r-num-node"])
            self.assertIsNone(bad_live["r-empty-node"])

    def test_dashboard_html_renders_worker_nodes_and_filters_and_hides_when_local_only(self) -> None:
        import shutil
        import subprocess
        node = shutil.which("node")
        if not node:
            self.skipTest("node is required to execute dashboard UI script tests")
        page = (Path(__file__).resolve().parents[1] / "dashboard" / "index.html").read_text()
        start = page.index("<script>") + len("<script>")
        end = page.index("</script>", start)
        script = page[start:end]

        multi = {
            "now": 1000.0,
            "service": {
                "up": True,
                "updated": 999.0,
                "build_state": {"playing": {"commit": "9320eb1fc02b"}, "head": "9320eb1fc02b"},
                "remote_workers": {
                    "steambox": {"last_seen": 995.0, "ports": 18},
                    "idle-stale": {"last_seen": 800.0, "ports": 10},
                    "zero-ts": {"last_seen": 0, "ports": 2},
                },
            },
            "config": {"workers": 1, "qualification_workers": 1, "balrog_workers": 1, "balrog_budget": 1000,
                       "qualification_platforms": ["c64", "c128"], "build_platforms": ["c64"]},
            "qualification_campaign": {"enabled": True, "active": True, "commit": "9320eb1fc02b",
                                       "platforms": ["c64", "c128"], "passed": 0, "total": 2, "planned_total": 2,
                                       "completed_campaigns": 0, "blocked": {}, "candidate": {"commit": "9320eb1fc02b", "smoke": {"targets": {}}}},
            "balrog": {"items": {}, "order": []},
            "balrog_summary": {"total": 2, "won": 0, "playing": 3, "blocked": 0, "winners": [], "by_port": {}},
            "smoke_summary": {"current": None, "games": 0, "reached": 0, "findings": 0, "played": 0, "combos": 0, "by_port": {}},
            "live": [
                {"id": "loc-1", "queue": "balrog", "platform": "c64", "character": "human-warrior", "goal": "balrog",
                 "node": None, "paused": False, "milestones": {}, "status": {"clvl": 10, "dlvl": 5, "hp": 50, "mhp": 50, "steps_per_s": 100}},
                {"id": "rem-1", "queue": "balrog", "platform": "c128", "character": "elf-mage", "goal": "balrog",
                 "node": "steambox", "paused": False, "milestones": {}, "status": {"clvl": 15, "dlvl": 8, "hp": 40, "mhp": 60, "steps_per_s": 150}},
                {"id": "rem-2", "queue": "balrog", "platform": "cpm", "character": "dwarf-priest", "goal": "balrog",
                 "node": "steambox", "paused": False, "milestones": {}, "status": {"clvl": 12, "dlvl": 6, "hp": 45, "mhp": 50, "steps_per_s": 120}},
                {"id": "rem-paused", "queue": "balrog", "platform": "c64", "character": "human-mage", "goal": "balrog",
                 "node": "steambox", "paused": True, "milestones": {}, "status": {"clvl": 8, "dlvl": 4, "hp": 20, "mhp": 30, "steps_per_s": 0}},
                {"id": "rem-local-name", "queue": "build", "platform": "c64", "character": "elf-rogue", "goal": "clvl10",
                 "node": "local", "paused": False, "milestones": {}, "status": {"clvl": 5, "dlvl": 2, "hp": 20, "mhp": 20, "steps_per_s": 80}},
            ],
            "subqueues": [],
            "runs": 10,
            "recent": [],
        }
        multi_healthy = {
            **multi,
            "service": {**multi["service"], "remote_workers": {"steambox": {"last_seen": 995.0, "ports": 18}}},
        }
        multi_non_camp = {
            **multi_healthy,
            "qualification_campaign": {"enabled": False},
        }
        local_only = {
            **multi,
            "service": {**multi["service"], "remote_workers": {}},
            "config": {**multi["config"], "workers": 4, "qualification_workers": 4, "balrog_workers": 4},
            "live": [dict(multi["live"][0], id="loc-only", node=None)],
        }
        local_non_camp = {
            **local_only,
            "qualification_campaign": {"enabled": False},
        }

        harness = """
const elems = {};
const cls = () => {
  const set = new Set();
  return {
    toggle(c, force){ if (force === undefined) { set.has(c) ? set.delete(c) : set.add(c); } else if (force) set.add(c); else set.delete(c); },
    remove(c){ set.delete(c); },
    add(c){ set.add(c); },
    has(c){ return set.has(c); },
  };
};
let qnodesWrites = 0, nodeSelWrites = 0;
const makeBtn = key => ({
  dataset: {node: key},
  classList: cls(),
  metaEl: {textContent: ""},
  querySelector(sel){ return sel === ".nc-meta" ? this.metaEl : null; },
});
const makeEl = id => {
  let _html = "";
  const obj = {
    id, textContent: "", title: "", hidden: false, open: true, style: {}, value: "all",
    classList: cls(), addEventListener(){}, showModal(){ this.open = true; }, close(){ this.open = false; },
    closest(){ return null; }, querySelector(){ return null; }, querySelectorAll(){ return []; }, options: [],
    _buttons: [],
  };
  Object.defineProperty(obj, "innerHTML", {
    get(){ return _html; },
    set(v){
      _html = v;
      if (id === "qnodes") {
        qnodesWrites++;
        obj._buttons = [...String(v).matchAll(/data-node="([^"]+)"/g)].map(m => makeBtn(m[1]));
      }
      if (id === "live-node-filter") {
        nodeSelWrites++;
        const opts = [...String(v).matchAll(/<option value="([^"]+)">([^<]*)<\\/option>/g)];
        obj.options = opts.map(m => ({value: m[1], textContent: m[2]}));
      }
    },
  });
  if (id === "qnodes") obj.querySelectorAll = sel => sel === "button[data-node]" ? obj._buttons : [];
  return obj;
};
const el = id => (elems[id] ||= makeEl(id));
globalThis.window = {innerWidth: 1200};
globalThis.location = {hash: ""};
globalThis.setInterval = () => 0;
globalThis.localStorage = {getItem(){return null;}, setItem(){}};
globalThis.document = {
  getElementById: el,
  querySelector: () => null,
  querySelectorAll: () => [],
  addEventListener: () => {},
  body: {},
};
globalThis.history = {replaceState(){}};
globalThis.fetch = async url => {
  const s = String(url);
  if (s.includes("worker")) {
    return {
      ok: true, status: 200,
      json: async () => ({seed: 7, clvl: 10, dlvl: 4, step: 100, hp: 20, mhp: 20, outcome: "died", rows: []}),
    };
  }
  const node = s.includes("rem-1") ? "steambox" : null;
  return {
    ok: true, status: 200,
    json: async () => ({seed: 42, clvl: 15, dlvl: 8, step: 500, hp: 40, mhp: 60, steps_per_s: 150, rows: [], run: {node}}),
  };
};
""" + script + f"""
(async () => {{
  const multi = {json.dumps(multi)};
  const multiHealthy = {json.dumps(multi_healthy)};
  const multiNonCamp = {json.dumps(multi_non_camp)};
  const localOnly = {json.dumps(local_only)};
  const localNonCamp = {json.dumps(local_non_camp)};

  qdata = multi;
  renderView("overview");
  renderLiveView(qdata);
  renderBalrog(qdata);
  watchRun("rem-1");
  await new Promise(r => setTimeout(r, 10));
  const multiOut = {{
    hworkers: elems.hworkers.textContent,
    hnodesHidden: elems.hnodes.hidden,
    hnodes: elems.hnodes.innerHTML,
    badgeLive: elems["badge-live"].textContent,
    badgeLiveTitle: elems["badge-live"].title,
    ovAlerts: elems["ov-alerts"].innerHTML,
    ovKpis: elems["ov-kpis"].innerHTML,
    ovSpotlightMeta: elems["ov-spotlight-meta"].textContent,
    ovContenders: elems["ov-contenders"].innerHTML,
    qsummary: elems.qsummary.innerHTML,
    qnodesHidden: elems.qnodes.hidden,
    qnodes: elems.qnodes.innerHTML,
    nodeSelHidden: elems["live-node-filter"].hidden,
    nodeSel: elems["live-node-filter"].innerHTML,
    qwallAll: elems.qwall.innerHTML,
    bline: elems.bline.innerHTML,
    dlgbody: elems.dlgbody.innerHTML,
  }};

  // Second poll with same node keys but changed rate/active/last_seen (including steambox becoming stale)
  // must NOT rebuild #qnodes or #live-node-filter, and must update option textContent + .stale class in place.
  const writesBefore = {{qnodes: qnodesWrites, sel: nodeSelWrites}};
  qdata = {{
    ...multi,
    now: 1200.0,
    service: {{
      ...multi.service,
      remote_workers: {{
        ...multi.service.remote_workers,
        steambox: {{last_seen: 1000.0, ports: 18}},
      }},
    }},
    live: multi.live.map(r => r.id === "rem-1" ? {{...r, status: {{...r.status, steps_per_s: 200}}}} : r),
  }};
  renderLiveView(qdata);
  renderBalrog(qdata);
  const writesAfter = {{qnodes: qnodesWrites, sel: nodeSelWrites}};
  const sbBtn = elems.qnodes._buttons.find(b => b.dataset.node === "remote:steambox");
  const updatedMeta = sbBtn.metaEl.textContent;
  const sbStaleAfter = sbBtn.classList.has("stale");
  const sbOptText = elems["live-node-filter"].options.find(o => o.value === "remote:steambox").textContent;
  const staleBalrogBline = elems.bline.innerHTML;

  // Test delegated click handler on #qnodes + in-place .on class toggle
  elems.qnodes.onclick({{target: {{closest: s => s === "button[data-node]" ? {{dataset: {{node: "remote:steambox"}}}} : null}}}});
  const clickedFilter = liveNodeFilter;
  const selValueAfterClick = elems["live-node-filter"].value;
  const sbOnAfterClick = sbBtn.classList.has("on");
  elems.qnodes.onclick({{target: {{closest: s => s === "button[data-node]" ? {{dataset: {{node: "remote:steambox"}}}} : null}}}});
  const toggledBackFilter = liveNodeFilter;
  const sbOnAfterToggleBack = sbBtn.classList.has("on");

  qdata = multiHealthy;
  renderView("overview");
  const healthyAlerts = elems["ov-alerts"].innerHTML;

  // Authoritative w.run.node === null must override stale watching.node.
  watching = {{run: "rem-1", node: "steambox", name: "Reassigned Run"}};
  const origFetch = globalThis.fetch;
  globalThis.fetch = async () => ({{
    ok: true, status: 200,
    json: async () => ({{seed: 99, clvl: 15, dlvl: 8, step: 500, hp: 40, mhp: 60, steps_per_s: 150, rows: [], run: {{node: null}}}}),
  }});
  await renderFocus();
  const reassignedDlg = elems.dlgbody.innerHTML;
  globalThis.fetch = origFetch;

  // Historical watch() modal must NOT fabricate "local ·" even when remote workers exist.
  watch("sess-1", 0);
  await new Promise(r => setTimeout(r, 10));
  const histDlg = elems.dlgbody.innerHTML;

  qdata = multiNonCamp;
  renderBalrog(qdata);
  const multiNonCampBline = elems.bline.innerHTML;

  qdata = multi;
  liveNodeFilter = "remote:steambox";
  renderLiveView(qdata);
  const filteredRemote = elems.qwall.innerHTML;
  const filteredRemoteCount = elems["live-count"].textContent;

  liveNodeFilter = "local";
  renderLiveView(qdata);
  const filteredLocal = elems.qwall.innerHTML;

  liveNodeFilter = "remote:local";
  renderLiveView(qdata);
  const filteredRemoteLocal = elems.qwall.innerHTML;

  // On #live, background summary refresh must keep full live rows (with status.rows).
  activeView = "live";
  mergeSlice("live", {{
    ...multiHealthy,
    live: [
      {{id: "old-live", queue: "balrog", platform: "c64", character: "human-warrior", goal: "balrog",
       node: null, paused: false, milestones: {{}}, status: {{clvl: 5, dlvl: 2, hp: 20, mhp: 20, steps_per_s: 50, rows: ["old"]}}}},
    ],
  }});
  mergeSlice("summary", multiHealthy);
  const keptRowsOnLive = qdata.live.length === 1 && qdata.live[0].id === "old-live" && Array.isArray(qdata.live[0].status.rows);
  // After moving to #coverage, start from distinct chrome state (localOnly) so refreshChrome() is genuinely tested,
  // verify qdata.live is replaced (no longer ["old-live"]), and verify both !res and !qdata are true no-ops.
  qdata = localOnly;
  renderView("overview");
  const chromeBeforeCov = {{
    hworkers: elems.hworkers.textContent,
    hnodesHidden: elems.hnodes.hidden,
    hnodes: elems.hnodes.innerHTML,
    badgeLive: elems["badge-live"].textContent,
  }};
  activeView = "coverage";
  mergeSlice("live", {{
    ...multiHealthy,
    live: [
      {{id: "old-live", queue: "balrog", platform: "c64", character: "human-warrior", goal: "balrog",
       node: null, paused: false, milestones: {{}}, status: {{clvl: 5, dlvl: 2, hp: 20, mhp: 20, steps_per_s: 50, rows: ["old"]}}}},
    ],
  }});
  mergeSlice("summary", multiHealthy);
  const replacedLiveOnCov = qdata.live.length === multiHealthy.live.length && qdata.live.every(r => r.id !== "old-live");
  refreshChrome(qdata);
  const chromeAfterCov = {{
    hworkers: elems.hworkers.textContent,
    hnodesHidden: elems.hnodes.hidden,
    hnodes: elems.hnodes.innerHTML,
    badgeLive: elems["badge-live"].textContent,
  }};
  qdata = localOnly;
  refreshChrome(null);
  const chromeAfterNullRes = {{
    hworkers: elems.hworkers.textContent,
    hnodesHidden: elems.hnodes.hidden,
    hnodes: elems.hnodes.innerHTML,
    badgeLive: elems["badge-live"].textContent,
  }};
  qdata = null;
  refreshChrome({{}});
  const chromeAfterNullQdata = {{
    hworkers: elems.hworkers.textContent,
    hnodesHidden: elems.hnodes.hidden,
    hnodes: elems.hnodes.innerHTML,
    badgeLive: elems["badge-live"].textContent,
  }};

  // Leave liveNodeFilter set to a disappearing remote node to verify auto-reset.
  liveNodeFilter = "remote:steambox";
  qdata = localOnly;
  renderView("overview");
  renderLiveView(qdata);
  renderBalrog(qdata);
  watchRun("loc-only");
  await new Promise(r => setTimeout(r, 10));
  const localOut = {{
    hnodesHidden: elems.hnodes.hidden,
    qnodesHidden: elems.qnodes.hidden,
    nodeSelHidden: elems["live-node-filter"].hidden,
    badgeLive: elems["badge-live"].textContent,
    qsummary: elems.qsummary.innerHTML,
    bline: elems.bline.innerHTML,
    qwall: elems.qwall.innerHTML,
    ovAlerts: elems["ov-alerts"].innerHTML,
    ovKpis: elems["ov-kpis"].innerHTML,
    dlgbody: elems.dlgbody.innerHTML,
    resetFilter: liveNodeFilter,
  }};
  qdata = localNonCamp;
  renderBalrog(qdata);
  const localNonCampBline = elems.bline.innerHTML;

  console.log(JSON.stringify({{
    multiOut, writesBefore, writesAfter, updatedMeta, sbStaleAfter, sbOptText, staleBalrogBline,
    clickedFilter, selValueAfterClick, sbOnAfterClick, toggledBackFilter, sbOnAfterToggleBack,
    healthyAlerts, reassignedDlg, histDlg, multiNonCampBline, filteredRemote, filteredRemoteCount, filteredLocal,
    filteredRemoteLocal, keptRowsOnLive, chromeBeforeCov, replacedLiveOnCov, chromeAfterCov, chromeAfterNullRes, chromeAfterNullQdata, localOut, localNonCampBline,
  }}));
}})();
"""
        proc = subprocess.run([node], input=harness, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        res = json.loads(proc.stdout)
        m = res["multiOut"]
        self.assertEqual(m["hworkers"], "4")
        self.assertFalse(m["hnodesHidden"])
        self.assertIn("local <b>1</b> · idle-stale (stale) <b>0</b> · local (remote) <b>1</b> · steambox <b>2</b> · zero-ts <b>0</b>", m["hnodes"])
        self.assertEqual(m["badgeLive"], "4")
        self.assertIn("local 1 · idle-stale (stale) 0 · local (remote) 1 · steambox 2 · zero-ts 0", m["badgeLiveTitle"])
        # Stale remote node must trigger warning alert (not "All systems nominal")!
        self.assertNotIn("All systems nominal", m["ovAlerts"])
        self.assertIn("1 stale remote node (idle-stale)", m["ovAlerts"])
        self.assertIn("All systems nominal", res["healthyAlerts"])
        self.assertIn("4 active workers (local 1 · local (remote) 1 · steambox 2)", res["healthyAlerts"])
        self.assertIn("steambox <b>2</b>", m["ovKpis"])
        self.assertIn("idle-stale (stale) <b>0</b>", m["ovKpis"])
        self.assertIn("steambox", m["ovSpotlightMeta"])
        self.assertIn('class="node-tag remote">steambox</span>', m["ovContenders"])
        self.assertIn('class="node-tag">local</span>', m["ovContenders"])
        self.assertIn("workers <b>4</b> (local 1 · idle-stale (stale) 0 · local (remote) 1 · steambox 2 · zero-ts 0) · 1 paused", m["qsummary"])
        self.assertNotIn("4/1", m["qsummary"])
        self.assertFalse(m["qnodesHidden"])
        self.assertIn('data-node="local"', m["qnodes"])
        self.assertIn('data-node="remote:steambox"', m["qnodes"])
        self.assertIn('data-node="remote:local"', m["qnodes"])
        self.assertIn("node-card remote stale", m["qnodes"])
        self.assertIn("18 ports", m["qnodes"])
        # ago(last_seen, q.now) must use q.now (995 vs 1000 -> "5 s ago"), never client Date.now()!
        self.assertIn("seen 5 s ago", m["qnodes"])
        self.assertNotIn("seen – ago", m["qnodes"])
        self.assertFalse(m["nodeSelHidden"])
        self.assertIn('value="remote:steambox"', m["nodeSel"])
        self.assertIn('data-run="loc-1"', m["qwallAll"])
        self.assertIn('data-run="rem-1"', m["qwallAll"])
        self.assertIn("<b>3</b> workers (local 1 · steambox 2) · 1 paused", m["bline"])
        self.assertNotIn("4/1", m["bline"])
        self.assertIn("steambox · 150 steps/s · live", m["dlgbody"])

        # In-place updates must not rewrite #qnodes or #live-node-filter innerHTML on metric/stale changes.
        self.assertEqual(res["writesAfter"], res["writesBefore"])
        self.assertIn("320 steps/s", res["updatedMeta"])
        self.assertTrue(res["sbStaleAfter"])
        self.assertEqual(res["sbOptText"], "steambox (stale) (2)")
        self.assertIn("steambox (stale) 2", res["staleBalrogBline"])
        self.assertEqual(res["clickedFilter"], "remote:steambox")
        self.assertEqual(res["selValueAfterClick"], "remote:steambox")
        self.assertTrue(res["sbOnAfterClick"])
        self.assertEqual(res["toggledBackFilter"], "all")
        self.assertFalse(res["sbOnAfterToggleBack"])

        # Authoritative w.run.node === null must override stale watching.node.
        self.assertNotIn("steambox ·", res["reassignedDlg"])
        self.assertIn("local · 150 steps/s · live", res["reassignedDlg"])

        # Historical watch() modal must not fabricate "local ·".
        self.assertNotIn("local ·", res["histDlg"])
        self.assertIn("<small>died</small>", res["histDlg"])

        # Non-campaign Balrog must not duplicate "workers".
        self.assertNotIn("workers <b>3</b> workers", res["multiNonCampBline"])
        self.assertIn("<b>3</b> workers (local 1 · steambox 2) · 1 paused", res["multiNonCampBline"])
        self.assertIn("<b>1</b>/4 workers", res["localNonCampBline"])
        self.assertNotIn("workers <b>1</b>/4 workers", res["localNonCampBline"])

        self.assertEqual(res["filteredRemoteCount"], "3 of 5 workers · click one to watch")
        self.assertIn('data-run="rem-1"', res["filteredRemote"])
        self.assertIn('data-run="rem-2"', res["filteredRemote"])
        self.assertIn('data-run="rem-paused"', res["filteredRemote"])
        self.assertNotIn('data-run="loc-1"', res["filteredRemote"])
        self.assertIn('data-run="loc-1"', res["filteredLocal"])
        self.assertNotIn('data-run="rem-local-name"', res["filteredLocal"])
        self.assertIn('data-run="rem-local-name"', res["filteredRemoteLocal"])
        self.assertNotIn('data-run="loc-1"', res["filteredRemoteLocal"])

        # On #live keep full live rows; on non-live views replace qdata.live and transition chrome from localOnly to multiHealthy.
        self.assertTrue(res["keptRowsOnLive"])
        self.assertEqual(res["chromeBeforeCov"]["hworkers"], "1")
        self.assertTrue(res["chromeBeforeCov"]["hnodesHidden"])
        self.assertEqual(res["chromeBeforeCov"]["badgeLive"], "1/4")
        self.assertTrue(res["replacedLiveOnCov"])
        self.assertEqual(res["chromeAfterCov"]["hworkers"], "4")
        self.assertFalse(res["chromeAfterCov"]["hnodesHidden"])
        self.assertIn("steambox <b>2</b>", res["chromeAfterCov"]["hnodes"])
        self.assertEqual(res["chromeAfterCov"]["badgeLive"], "4")
        self.assertEqual(res["chromeAfterNullRes"], res["chromeAfterCov"])
        self.assertEqual(res["chromeAfterNullQdata"], res["chromeAfterCov"])

        lo = res["localOut"]
        self.assertEqual(lo["resetFilter"], "all")
        self.assertTrue(lo["hnodesHidden"])
        self.assertTrue(lo["qnodesHidden"])
        self.assertTrue(lo["nodeSelHidden"])
        self.assertEqual(lo["badgeLive"], "1/4")
        self.assertIn("workers <b>1</b>/4", lo["qsummary"])
        self.assertIn("<b>1</b>/4 workers", lo["bline"])
        self.assertNotIn("node-tag", lo["qwall"])
        self.assertNotIn("(local", lo["ovAlerts"])
        self.assertNotIn("local <b>", lo["ovKpis"])
        self.assertNotIn("local ·", lo["dlgbody"])
        self.assertIn("150 steps/s · live", lo["dlgbody"])
