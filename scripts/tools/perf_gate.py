"""Release perf gate (PLAN 7): runs the app's hidden --bench-* flags, judges them against the budgets and writes a
Markdown report. Run through scripts/perf-gate.sh.

Usage: perf_gate.py APP FIXTURES REPORT.md [--runs N] [--granted] [--machine TEXT] [--signing TEXT]
  APP       the .app to measure; FIXTURES holds tree-1m (and dupes-4g, photos-2k once DiskFixture writes them)
  --granted also scan the home folder through `open` (the app needs Full Disk Access); otherwise that row is skipped

A bench whose flag is not in Sources/ (run from the repository root), or whose fixture is missing, is skipped: no pass, but no failure either.
Exit status 1 only if a row fails; a bench that is in the binary but prints nothing fails.
"""
import argparse
import datetime
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys
import tempfile
import time

# Clean figure for `find` over tree-1m, warm cache, no on-access scanner: 1.5 s on tree-100k (docs/phases/2.md)
# times ten. Replace with a measured value from a machine without an on-access scanner.
CLEAN_FIND_SECONDS = 15.0
# No scheduled update check, and no Sparkle window, during a bench.
QUIET = ["-SUEnableAutomaticChecks", "NO"]
PASS, FAIL, SCANNER = "pass", "**FAIL**", "n/a: scanner"


class Skip(str):
    """A bench that was not run, with the reason."""


def last_json(text):
    for line in reversed(text.splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                return json.loads(line)
            except json.JSONDecodeError:
                pass
    return None


def fixture_ready(path):
    """DiskFixture writes <out>.json last: without it the tree is missing or half written."""
    return pathlib.Path(str(path) + ".json").exists()


def has_flag(flag, sources="Sources"):
    """Whether the app's sources handle a flag. The gate builds from the same checkout, so this is the binary's
    answer too. (Searching the binary misses flags of 15 bytes or less: Swift stores those inline in the code.)"""
    return any(f'"{flag}"' in f.read_text(errors="replace") for f in pathlib.Path(sources).rglob("*.swift"))


def run(binary, args, timeout=900):
    """One bench run: its last JSON line plus `exit`, or None if it printed none."""
    try:
        p = subprocess.run([binary, *args, *QUIET], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None
    data = last_json(p.stdout)
    if data is not None:
        data["exit"] = p.returncode
    return data


def runs(binary, flag, args=(), n=1, timeout=900, fixture=None, sources="Sources"):
    """n runs of a bench, or Skip. Runs that printed nothing are kept as None, so the judge sees them."""
    if not has_flag(flag, sources):
        return Skip(f"{flag} not in this build")
    if fixture is not None and not fixture_ready(fixture):
        return Skip(f"no fixture {pathlib.Path(fixture).name}")
    return [run(binary, [flag, *args], timeout) for _ in range(n)]


def idle_footprint(binary):
    """phys_footprint in MB, 5 s after a plain launch."""
    p = subprocess.Popen([binary, *QUIET], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(5)
        out = subprocess.run(["footprint", "-p", str(p.pid)], capture_output=True, text=True).stdout
    finally:
        p.terminate()
        p.wait()
    m = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", out)
    return {"mb": float(m[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m[2]]} if m else None


def timed_find(path):
    start = time.monotonic()
    subprocess.run(["find", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return time.monotonic() - start


def measure(app, fixtures, n, granted):
    app = pathlib.Path(app)
    binary = str(app / "Contents/MacOS/CleanerDisk")
    tree = str(pathlib.Path(fixtures) / "tree-1m")
    r = {}
    if has_flag("--bench-launch"):
        run(binary, ["--bench-launch"], 30)  # the first launch is a cold one
    r["launch"] = runs(binary, "--bench-launch", n=10, timeout=30)
    r["footprint"] = [idle_footprint(binary)]
    if fixture_ready(tree):
        timed_find(tree)  # warms the cache
        r["find"], r["scan"] = [], []
        for _ in range(n):  # the baseline in the same minute as each scan
            r["find"].append(timed_find(tree))
            r["scan"].append(run(binary, ["--bench-scan", tree]))
    else:
        r["scan"] = Skip("no fixture tree-1m")
    if granted:
        with tempfile.NamedTemporaryFile(suffix=".jsonl") as out:
            subprocess.run(["open", "-n", "-g", "-W", "--stdout", out.name, str(app),
                            "--args", "--bench-scan", os.path.expanduser("~"), *QUIET])
            r["home"] = [last_json(pathlib.Path(out.name).read_text())]
    else:
        r["home"] = Skip("needs Full Disk Access: run perf-gate.sh --granted from a granted session")
    r["snapshot"] = runs(binary, "--bench-snapshot", n=n)
    r["hit"] = runs(binary, "--bench-hit", n=n)
    r["frames"] = runs(binary, "--bench-frames")
    r["idle"] = runs(binary, "--bench-idle", ["30"], timeout=120)
    r["dupes_partial"] = runs(binary, "--bench-dupes", [tree, "--stage", "partial"], fixture=tree)
    dupes = str(pathlib.Path(fixtures) / "dupes-4g")
    r["dupes"] = runs(binary, "--bench-dupes", [dupes], fixture=dupes)
    photos = str(pathlib.Path(fixtures) / "photos-2k")
    r["photos"] = runs(binary, "--bench-photos", [photos], fixture=photos)
    r["trash"] = runs(binary, "--bench-trash")
    du = subprocess.run(["du", "-sk", str(app)], capture_output=True, text=True).stdout.split()[0]
    r["bundle"] = [{"kb": int(du)}]
    dmg = app.parent / "CleanerDisk.dmg"
    r["dmg"] = [{"bytes": dmg.stat().st_size}] if dmg.exists() else Skip("no DMG was built")
    return r


def med(values):
    return statistics.median(values)


def own_verdict(data):
    """For benches that judge themselves (exit 0 within budget): the numbers they print and their exit status."""
    d = data[0]
    shown = ", ".join(f"{k} {round(v, 2) if isinstance(v, float) else v}" for k, v in sorted(d.items())
                      if k not in ("bench", "exit") and isinstance(v, (int, float)) and not isinstance(v, bool))
    return shown or "done", d["exit"] == 0


def judge(r, clean_find=CLEAN_FIND_SECONDS):
    """Rows of (metric, budget, measured, result)."""
    rows = []
    scan = r.get("scan")
    finds = r.get("find") or []
    scanner_busy = bool(finds) and med(finds) > 2 * clean_find

    def row(metric, budget, data, check, absolute=False):
        """check turns the data into (measured text, within budget). absolute: n/a while a scanner is busy."""
        if isinstance(data, Skip):
            rows.append((metric, budget, "", "skipped: " + data))
            return
        try:
            if not data or any(d is None for d in data):
                raise ValueError
            measured, ok = check(data)
        except (KeyError, TypeError, ValueError, IndexError, statistics.StatisticsError):
            rows.append((metric, budget, "no data", FAIL))
            return
        if not ok and absolute and scanner_busy:
            rows.append((metric, budget, measured + f"; find took {med(finds):.1f} s", SCANNER))
            return
        rows.append((metric, budget, measured, PASS if ok else FAIL))

    launch = r.get("launch")
    if isinstance(launch, list) and launch and all(d and d.get("presented") is False for d in launch):
        launch = Skip("no frame drawn (screen locked?)")
    row("Launch to start screen drawn", "median of 10 < 200 ms", launch,
        lambda d: (f"{med([x['ms'] for x in d]):.0f} ms ({min(x['ms'] for x in d):.0f} to {max(x['ms'] for x in d):.0f})",
                   len(d) == 10 and med([x["ms"] for x in d]) < 200))
    row("Scan tree-1m", "< 2.0 s and >= 500,000 entries/s", scan,
        lambda d: (f"{med([x['seconds'] for x in d]):.2f} s, {med([x['entries_per_second'] for x in d]):,.0f} entries/s",
                   med([x["seconds"] for x in d]) < 2 and med([x["entries_per_second"] for x in d]) >= 500_000),
        absolute=True)
    row("First slices on screen", "< 300 ms after scan start", scan,
        lambda d: (f"{med([x['first_slices_ms'] for x in d]):.0f} ms",
                   all(x["first_slices_ms"] >= 0 for x in d) and med([x["first_slices_ms"] for x in d]) < 300))
    row("Scanner against find, same fixture", "<= 1.2 x find", scan,
        lambda d: (f"{med([x['seconds'] for x in d]):.2f} s against find {med(finds):.2f} s "
                   f"({med([x['seconds'] for x in d]) / med(finds):.2f} x)",
                   med([x["seconds"] for x in d]) <= 1.2 * med(finds)))
    row("Memory per million nodes, after tree-1m", "< 64 MB", scan,
        lambda d: (f"{med([x['mb_per_million'] for x in d]):.1f} MB", med([x["mb_per_million"] for x in d]) < 64))
    row("Scan of the home folder", ">= 250,000 entries/s", r.get("home"),
        lambda d: (f"{d[0]['entries']:,} entries, {d[0]['seconds']:.1f} s, {d[0]['entries_per_second']:,.0f} entries/s, "
                   f"{d[0]['not_read_count']} not read", d[0]["entries_per_second"] >= 250_000), absolute=True)
    row("Memory idle, start screen", "< 60 MB, 5 s after launch", r.get("footprint"),
        lambda d: (f"{d[0]['mb']:.1f} MB", d[0]["mb"] < 60))
    row("Snapshot for a new focus, tree-10m", "p95 < 4 ms", r.get("snapshot"),
        lambda d: (f"p95 {med([x['p95_ms'] for x in d]):.2f} ms", med([x["p95_ms"] for x in d]) < 4))
    row("Frame time during zoom, 4,000 arcs", "no frame > 8.3 ms, CPU p95 < 1.0 ms", r.get("frames"), own_verdict)
    row("Hit test", "p99 < 50 µs", r.get("hit"),
        lambda d: (f"p99 {med([x['p99_us'] for x in d]):.2f} µs", med([x["p99_us"] for x in d]) < 50))
    row("Idle with a map open", "< 0.1 % CPU over 30 s, 0 frames", r.get("idle"), own_verdict)
    row("Exact duplicates, sizes and partial hashes, tree-1m", "< 1.5 s", r.get("dupes_partial"), own_verdict)
    row("Exact duplicates, full hashing, dupes-4g", ">= 1 GB/s", r.get("dupes"), own_verdict)
    row("Similar photos, photos-2k", ">= 100 photos/s, groups as expected", r.get("photos"), own_verdict)
    row("Trash round trip, 1,000 files", "all back by Undo, none lost", r.get("trash"), own_verdict)
    row("App bundle, universal", "< 12 MB", r.get("bundle"),
        lambda d: (f"{d[0]['kb'] / 1024:.1f} MB", d[0]["kb"] < 12 * 1024))
    row("Download (DMG)", "< 6 MB", r.get("dmg"), lambda d: (f"{d[0]['bytes'] / 1e6:.2f} MB", d[0]["bytes"] < 6e6))
    return rows


def report(rows, machine, signing, runs_count):
    failed = any(row[3] == FAIL for row in rows)
    skipped = sum(row[3].startswith("skipped") for row in rows)
    head = f"""# Performance results

Written by `scripts/perf-gate.sh` on {datetime.date.today()}. {machine}. Release build, signed: {signing}.
Medians of {runs_count} runs (launch: 10). "n/a: scanner": over budget while `find` over the same fixture took more
than twice its clean figure ({CLEAN_FIND_SECONDS:.0f} s), so an on-access scanner is slowing every file open.

**{"Fail" if failed else "Pass"}**, {skipped} of {len(rows)} rows skipped. A skipped row was not measured.

| Metric | Budget | Measured | Result |
|---|---|---|---|
"""
    return head + "".join(f"| {' | '.join(row)} |\n" for row in rows), failed


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument("app")
    p.add_argument("fixtures")
    p.add_argument("report")
    p.add_argument("--runs", type=int, default=5)
    p.add_argument("--granted", action="store_true")
    p.add_argument("--machine", default="")
    p.add_argument("--signing", default="")
    a = p.parse_args(argv)
    text, failed = report(judge(measure(a.app, a.fixtures, a.runs, a.granted)), a.machine, a.signing, a.runs)
    pathlib.Path(a.report).write_text(text)
    print(text)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
