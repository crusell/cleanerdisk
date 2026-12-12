"""Tests for perf_gate.py. Run: python3 -m unittest discover -s scripts/tools"""
import os
import pathlib
import stat
import tempfile
import unittest

import perf_gate as g


def scan(seconds=1.5, eps=700_000, first=8, mb=50):
    return {"seconds": seconds, "entries_per_second": eps, "first_slices_ms": first, "mb_per_million": mb, "exit": 0}


def passing():
    return {
        "launch": [{"ms": 150, "presented": True, "exit": 0}] * 10,
        "footprint": [{"mb": 40}],
        "find": [3.0] * 5,
        "scan": [scan()] * 5,
        "home": g.Skip("needs Full Disk Access"),
        "snapshot": [{"p95_ms": 2.0, "exit": 0}] * 5,
        "hit": [{"p99_us": 10.0, "exit": 0}] * 5,
        "frames": g.Skip("--bench-frames not in this build"),
        "idle": [{"bench": "idle", "cpu_percent": 0.01, "frames": 0, "exit": 0}],
        "dupes_partial": g.Skip("--bench-dupes not in this build"),
        "dupes": g.Skip("no fixture dupes-4g"),
        "photos": g.Skip("no fixture photos-2k"),
        "trash": g.Skip("--bench-trash not in this build"),
        "bundle": [{"kb": 9000}],
        "dmg": [{"bytes": 4_500_000}],
    }


def results(rows):
    return {metric: result for metric, _, _, result in rows}


class JudgeTests(unittest.TestCase):
    def test_all_within_budget_passes_and_skips_do_not_fail(self):
        rows = g.judge(passing())
        text, failed = g.report(rows, "Mac", "ad hoc", 5)
        self.assertFalse(failed)
        self.assertIn("**Pass**", text)
        self.assertEqual(results(rows)["Exact duplicates, full hashing, dupes-4g"], "skipped: no fixture dupes-4g")
        self.assertEqual(results(rows)["Idle with a map open"], g.PASS)

    def test_median_ignores_one_slow_run(self):
        r = passing()
        r["launch"] = [{"ms": 150, "presented": True, "exit": 0}] * 9 + [{"ms": 900, "presented": True, "exit": 1}]
        self.assertEqual(results(g.judge(r))["Launch to start screen drawn"], g.PASS)

    def test_over_budget_fails(self):
        r = passing()
        r["hit"] = [{"p99_us": 80.0, "exit": 1}] * 5
        rows = g.judge(r)
        self.assertEqual(results(rows)["Hit test"], g.FAIL)
        self.assertTrue(g.report(rows, "", "", 5)[1])

    def test_bench_in_build_that_prints_nothing_fails(self):
        r = passing()
        r["snapshot"] = [None]
        self.assertEqual(results(g.judge(r))["Snapshot for a new focus, tree-10m"], g.FAIL)

    def test_self_judging_bench_uses_exit_status(self):
        r = passing()
        r["idle"] = [{"cpu_percent": 0.5, "exit": 1}]
        rows = g.judge(r)
        self.assertEqual(results(rows)["Idle with a map open"], g.FAIL)
        self.assertIn("cpu_percent 0.5", [m for metric, _, m, _ in rows if metric == "Idle with a map open"][0])

    def test_busy_scanner_marks_absolute_rows_but_not_the_baseline(self):
        r = passing()
        r["find"] = [100.0] * 5  # more than twice the clean figure
        r["scan"] = [scan(seconds=20, eps=55_000)] * 5
        rows = results(g.judge(r, clean_find=15))
        self.assertEqual(rows["Scan tree-1m"], g.SCANNER)
        self.assertEqual(rows["Scanner against find, same fixture"], g.PASS)
        self.assertFalse(g.report(g.judge(r, clean_find=15), "", "", 5)[1])

    def test_slow_scan_with_quiet_find_fails(self):
        r = passing()
        r["scan"] = [scan(seconds=5, eps=200_000)] * 5
        rows = results(g.judge(r, clean_find=15))
        self.assertEqual(rows["Scan tree-1m"], g.FAIL)
        self.assertEqual(rows["Scanner against find, same fixture"], g.FAIL)

    def test_locked_screen_skips_launch(self):
        r = passing()
        r["launch"] = [{"presented": False, "exit": 1}] * 10
        self.assertTrue(results(g.judge(r))["Launch to start screen drawn"].startswith("skipped"))


class RunTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.bin = pathlib.Path(self.dir.name) / "fake"
        self.sources = pathlib.Path(self.dir.name) / "Sources"
        (self.sources / "App").mkdir(parents=True)
        # The app knows --bench-hit only; anything else would open its window, so it must never be run.
        (self.sources / "App/Bench.swift").write_text('if arguments.contains("--bench-hit") { hit() }\n')
        self.bin.write_text('#!/bin/sh\necho noise\necho \'{"bench":"hit","p99_us":3}\'\nexit 0\n')
        self.bin.chmod(self.bin.stat().st_mode | stat.S_IEXEC)

    def tearDown(self):
        self.dir.cleanup()

    def test_flag_missing_from_binary_is_skipped_without_running(self):
        result = g.runs(str(self.bin), "--bench-frames", sources=self.sources)
        self.assertIsInstance(result, g.Skip)

    def test_missing_fixture_is_skipped(self):
        result = g.runs(str(self.bin), "--bench-hit", fixture=os.path.join(self.dir.name, "photos-2k"),
                        sources=self.sources)
        self.assertEqual(result, "no fixture photos-2k")

    def test_runs_parse_the_last_json_line(self):
        self.assertEqual(g.runs(str(self.bin), "--bench-hit", n=2, sources=self.sources), [{"bench": "hit", "p99_us": 3, "exit": 0}] * 2)

    def test_last_json_skips_garbage(self):
        self.assertEqual(g.last_json('{"a": 1}\n{broken\nplain'), {"a": 1})
        self.assertIsNone(g.last_json("nothing"))


if __name__ == "__main__":
    unittest.main()
