# Performance results

Written by `scripts/perf-gate.sh` on 2026-12-12. Mac15,13 (Apple M3), macOS 26.7.3. Release build, signed: Developer ID, not notarised.
Medians of 3 runs (launch: 10). "n/a: scanner": over budget while `find` over the same fixture took more
than twice its clean figure (15 s), so an on-access scanner is slowing every file open.

**Fail**, 2 of 17 rows skipped. A skipped row was not measured.

| Metric | Budget | Measured | Result |
|---|---|---|---|
| Launch to start screen drawn | median of 10 < 200 ms | 481 ms (343 to 975) | **FAIL** |
| Scan tree-1m | < 2.0 s and >= 500,000 entries/s | 34.91 s, 31,514 entries/s; find took 195.4 s | n/a: scanner |
| First slices on screen | < 300 ms after scan start | 8 ms | pass |
| Scanner against find, same fixture | <= 1.2 x find | 34.91 s against find 195.36 s (0.18 x) | pass |
| Memory per million nodes, after tree-1m | < 64 MB | 69.7 MB | **FAIL** |
| Scan of the home folder | >= 250,000 entries/s |  | skipped: needs Full Disk Access: run perf-gate.sh --granted from a granted session |
| Memory idle, start screen | < 60 MB, 5 s after launch | 26.0 MB | pass |
| Snapshot for a new focus, tree-10m | p95 < 4 ms | p95 0.03 ms | pass |
| Frame time during zoom, 4,000 arcs | no frame > 8.3 ms, CPU p95 < 1.0 ms | arcs 3914, cpu_max_ms 0.89, cpu_p95_ms 0.12, frames 6200, frames_over_8_3_ms 0, gpu_max_ms 8.27, gpu_p95_ms 4.29, gpu_p99_ms 7.37 | pass |
| Hit test | p99 < 50 µs | p99 0.12 µs | pass |
| Idle with a map open | < 0.1 % CPU over 30 s, 0 frames | cpu_percent 0.04, frames 0, seconds 30 | pass |
| Exact duplicates, sizes and partial hashes, tree-1m | < 1.5 s | bytes_in_groups 0, candidates 0, copies 0, gb_per_second 0.0, groups 0, list_seconds 0.38, seconds 0.32 | pass |
| Exact duplicates, full hashing, dupes-4g | >= 1 GB/s | bytes_in_groups 4123000832, candidates 61, copies 61, gb_per_second 3.23, groups 22, list_seconds 0.0, seconds 1.28 | pass |
| Similar photos, photos-2k | >= 100 photos/s, groups as expected |  | skipped: no fixture photos-2k |
| Trash round trip, 1,000 files | all back by Undo, none lost | failed 0, files 1000, moved 1000, present 1000, restored 1000, to_trash_ms 1649.25, total_ms 5172.19 | pass |
| App bundle, universal | < 12 MB | 12.8 MB | **FAIL** |
| Download (DMG) | < 6 MB | 5.36 MB | pass |

## Conditions and notes (written by hand)

- **Machine state:** Microsoft Defender real-time protection on (`mdatp health`: `real_time_protection_enabled true`). Screen locked during the whole run, so the frame bench rendered offscreen. Load average 291 at the start (other agents building, a simulator, CI runner, Docker) and 21 at the end. On AC power. Fixtures in `~/Library/Caches/CleanerDiskFixtures` (internal disk), linked as `build/fixtures`. Measured on `ed2d4ba`, before the code-review fixes (`feb1ba2`); those small changes (Tree, MapModel, Collector, KnownSearch, QuickLook) were not measured again.
- **`find` baseline, measured:** `find tree-1m` took a median of **195.4 s** (three runs, each right before a scan) behind Defender. The 15 s clean figure in `perf_gate.py` is still an estimate: no run without the on-access scanner was possible here, so it was not replaced. The scanner took 34.9 s, 0.18 x `find`.
- **Launch (FAIL):** 481 ms median under load 291. Ten extra launches by hand right after the gate, load 24: median **206 ms** (194 to 1,036). Still just over the 200 ms budget on this machine.
- **Memory per million nodes (FAIL):** 69.7 MB against 64 MB. Not investigated.
- **App bundle (FAIL):** 12.8 MB universal against 12 MB (executable 8.6 MB for two architectures, Sparkle 2.9 MB, resources 1.3 MB). The phase 9 rehearsal measured 5.1 MB before the Duplicates view, Photos library and Known space merges. The DMG, 5.36 MB, passes.
- **Similar photos (skipped by the gate):** `photos-2k` has no `photos-2k.json` manifest, so the gate skipped it. Run by hand on the same release build: **178 photos/s**, 2,000 photos, groups equal to the expected file at Balanced. Within the budget of 100 photos/s, not counted by the gate.
- **Home folder scan:** skipped; needs `--granted` from a session with Full Disk Access.
- Budgets were not changed. The misses are recorded, not retried.
