# Phase 6, engine: exact duplicates

The engine only. The Duplicates view, the collect buttons and the compare preview are built separately on top of it.

## Built
- `DiskDupes/ExactDupes.swift`: the pipeline from PLAN 4.3.
  1. One `TreeStore.files` call lists the candidates. These are regular files at or over the smallest size. Left out: files flagged `dataless`, `hardLinkExtra`, `hidden`, `package`, `removed`, `collected`, `notRead` or `mountPoint`, and anything inside a folder with one of those flags.
  2. Candidates are grouped by logical size, and groups of one are dropped. Size groups are processed largest possible saving first, `width` at a time (4 by default; pass 2 for external disks). Each runs in a `.utility` task group.
  3. Each file gets an `lstat`. It is dropped unless it is still a regular, non-dataless file of the size the scan saw. Names with the same device and inode count as one file.
  4. Partial SHA-256 (CryptoKit) over the first, middle and last 16 KB, read with `pread`. Files up to 48 KB are hashed whole here and are then done.
  5. Full check. Pairs are compared byte by byte in 1 MB chunks, stopping at the first difference. Larger groups get a full SHA-256 in 1 MB chunks. Both read with `F_NOCACHE`.
  6. After each read, `fstat` must match the `lstat` key (device, inode, size, mtime). Otherwise the file is dropped.
- Session cache: partial and full digests, keyed by device, inode, size and mtime, kept for the life of the `ExactDupes` object.
- Keeper rule: the oldest creation date (`st_birthtime`), then the shortest path, then the path that sorts first. `keptBecause` says which of the three decided.
- Freed space: `DupeCopy.frees` is a copy's allocated size. Exceptions:
  - A clone (`mayShareBlocks`) counts its private size (`ATTR_CMNEXT_PRIVATESIZE`), and the group gets `sharesStorage`.
  - A name whose file has another hard link counts 0.
- Cloud rule (PLAN 4.7):
  - Dataless files are excluded by their tree flag and checked again with `st_flags` before any open.
  - Every open sets `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` for its thread as a second guard. The app still has to set the process-wide policy in `main`.
  - `Library/CloudStorage` and `Library/Mobile Documents` are never entered, in any home. A search folder inside one finds nothing. `~/Library` is skipped as well (also when reached through `/System/Volumes/Data`).
- Cancellation: ending the iteration, or cancelling the consuming task, cancels the producer task. Readers check `Task.isCancelled` per file and per 1 MB chunk.
- `DupesBench.run(store:minSize:partialOnly:)` returns the `--bench-dupes` JSON line.
- `DiskFixture --dupes 4g [--out]`: groups of three (every fourth a pair), 8 to 120 MB each. Writes a manifest and refuses to run with too little free space.
- DiskCore: added `FileRecord`, `Tree.files(under:minSize:excluding:enter:)` and `TreeStore.files(...)`. These are the only changes to DiskCore.

## API for the UI
```swift
let finder = ExactDupes(width: volume.isInternal ? 4 : 2)   // keep it for the session (hash cache)
let scope = ExactScope(root: nodeID, minSize: 1_000_000)     // 100 KB / 1 MB / 10 MB / 100 MB
for await group in finder.find(in: store, scope: scope) {    // cancel the task to stop
    group.copies          // [DupeCopy]: id, path, created, modified, frees; the keeper first
    group.keptBecause     // .oldest / .shortestPath / .firstByName
    group.frees(keeping: i)
    group.sharesStorage   // show "these copies share storage; removing them frees less than their size"
}
```
`find` fills the list with the largest groups first, but only roughly: the `width` size groups that are hashed at once are yielded in the order they finish.

## Tests
DiskDupesTests has 10 tests, plus `benchDupes`, which runs only when an env var is set. DiskCore has one new test, so the suite now has 47 passing tests. They cover:
- the generated sets: pairs, a triple, same size with a different tail, a different middle, a difference outside the partial samples (once as a pair, caught by the byte comparison, and once as a triple, caught by the full hash), small files hashed whole, and empty files ignored;
- hard links: a linked pair is no group; a linked pair plus a copy is a group of two, and the linked name frees 0;
- clones: they group, with `sharesStorage` set. An untouched clone frees 0. A clone partly rewritten with the same bytes frees its private blocks;
- a fake dataless flag on a real local file that has copies. The open hook proves that file is never opened;
- a fixture `Library/CloudStorage` and `Library/Mobile Documents`, holding copies of files found elsewhere. They are never opened, and neither is a hidden folder. A search folder inside `CloudStorage` finds nothing and opens nothing;
- the keeper rule, a file touched mid-search (dropped), and the session cache (a second run opens nothing);
- stopping: after the consumer is cancelled, the stream ends early, `running` drops to 0, and no more opens happen.

## Benches
Mac15,13 (M3), release build, run from a shell through `benchDupes`:
`CLEANERDISK_BENCH_DUPES=<dir> [CLEANERDISK_BENCH_STAGE=partial] [CLEANERDISK_BENCH_MIN=1] swift test -c release -Xswiftc -enable-testing --filter benchDupes`.
Microsoft Defender was running. The machine was also busy with two CI runners at about 90 % CPU each, Docker, and three other build agents.

| Row | Budget | Result |
|---|---|---|
| Sizes and partial hashes, `tree-1m`, smallest size 1 byte (900,000 candidates, 884,000 in 22,700 groups) | under 1.5 s | **missed: n/a: scanner.** Listing and size grouping took 0.59 s. Partial hashing took 584 s, about 1,500 files a second. The `find` baseline took 298 s and 122 s, against about 15 s clean, which is more than twice its clean figure. |
| Same, `tree-100k` (90,000 candidates) | | 58, 114 and 51 s. Listing took 0.06 s. Baseline `find … -print0 \| xargs -P4 cat` over the same files took 173 s, so the engine took 0.3 to 0.66 times the baseline. |
| Full hashing, `dupes-4g` (22 groups, 4.1 GB) | at least 1 GB/s | **passes once warm:** 3.4 and 2.8 GB/s. The first run, just after the files were written (Defender still scanning them), gave 0.74 GB/s. `cat` of the same files took 1.42 to 1.45 s. |

The tree-1m partial row is bound by opening files: every one of 900,000 files is opened, and each open is checked by Defender. Our CPU time is small. The row should be measured again on a machine without an on-access scanner. The fixture is also a worst case, because every file of the same size has the same contents.

## Deviations and notes
- No `--bench-dupes` flag in `Bench.swift`, because the app is being rewritten in parallel. Wiring it is one call: scan, then `print(await DupesBench.run(store:minSize:partialOnly:))`. Until then the env-gated test is the bench.
- The keeper rule and grouping live in DiskDupes, not DiskCore as PLAN 3.1 suggests. They need the creation dates, which only `lstat` gives.
- The `package` flag is not set by the scanner yet (phase 2 note), so package contents are not skipped yet. The exclusion is wired and takes effect once the flag exists.
- Reads are blocking calls inside task-group children on the cooperative pool, as PLAN 4.3 says (task group width 4). On a machine with few cores, a slow external disk could hold those threads. Move `check` to a dispatch queue if that shows up.
- PLAN.md is unchanged.
