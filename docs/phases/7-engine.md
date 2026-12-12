# Phase 7 (engine): similar photos

The engine only. The Similar tab, thumbnails in the UI, the side-by-side compare, the Match control and the
`--bench-photos` flag in the app's `Bench.swift` come with the UI work.

## Built
All in `DiskDupes`, new files only:
- `SimilarPhotos.swift`: the API, scope rules, the reading pool, candidate pairs, grouping and the keeper rule.
- `PhotoReader.swift`: one photo to a `Photo`: thumbnail (`CGImageSourceCreateThumbnailAtIndex`, 448 px, with
  transform), pixel size and EXIF capture date from the same source (file creation date if absent), 64-bit dHash
  (9 × 8 greyscale), Vision feature print (`GenerateImageFeaturePrintRequest`, revision 2 pinned) stored as
  `QuantisedPrint` (768 `Int8` and a scale).
- `PhotoFixture.swift`: the drawn photo set and its `expected.json` (docs/similar-photos.md).
- `PhotoBench.swift`: `run(folder:)` for `--bench-photos` and `calibrate(folder:)`.
- `Package.swift`: the `DiskDupesTests` target.

## API for the UI
```swift
let files = SimilarPhotos.files(in: root)          // or PhotoFile(path:size:flags:) built from TreeStore
let photos = try await SimilarPhotos.analyse(files) { done in … }   // slow: reads every photo; cancel the task to stop
let groups = SimilarPhotos.group(photos, match: .balanced)          // fast (20 ms for 2,000): call again on Match change
// PhotoGroup: photos (keeper first), keeperReason (.mostPixels, .largestFile, .earliestCapture, .shortestPath), frees
```
- Keep `photos` for the session; that is the print cache of 4.4, without a key on file id and time.
- `analyse` runs at QoS utility, `activeProcessorCount - 2` readers (at least 2), and drops files it cannot read.
- Bench wiring for the app: `--bench-photos <folder>` prints `try await PhotoBench.run(folder:)` as one JSON line.

## Cloud and scope rules (PLAN 4.7)
- `isEligible`: a file, not flagged dataless or package, at least 50 KB, an image type by extension, not in a cloud root,
  not inside a `.photoslibrary`.
- Cloud roots match by path segment, `/Library/Mobile Documents` and `/Library/CloudStorage`, under any prefix. The first
  version compared against the home folder and missed `/private/var/…` paths, so it would also have missed
  `/System/Volumes/Data/Users/…`.
- `files(in:)` checks a folder before listing it (cloud root, `SF_DATALESS`), skips hidden items, packages and links.
- Just before opening, every file is checked again with `lstat`: regular file and not `SF_DATALESS`.
- The process policy `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` is set by `files` and `analyse` as well as (planned) in
  `main`.

## Benches
Mac15,13 (M3), release build, run as a release test (`CLEANERDISK_BENCH_PHOTOS=<folder> swift test -c release
-Xswiftc -enable-testing --filter benchPhotos`). The machine was busy, load average 15 to 31.

| Row | Budget | Result |
|---|---|---|
| Similar photos, `photos-2k` (2048 × 1536 JPEG and HEIC) | at least 100 photos/s | **passes:** 266, 272, 275 photos/s (7.2 to 7.5 s for 2,000) |
| Groups equal the expected file at Balanced | equal | **passes:** 300 of 300, none extra |
| Memory for 100,000 synthetic prints | under 150 MB | **passes:** 68 to 72 MB (`phys_footprint` delta, debug test) |

Real photos of 12 to 48 megapixels decode more slowly than the 3-megapixel fixture; expect a lower rate.

## Tests
9 Swift Testing tests in `DiskDupesTests/PhotosTests.swift` (8 run; the bench is skipped unless its variable is set):
revision guard, fixture groups at Balanced, dataless never opened (fake flag, recording reader), cloud roots, Photos
library, hidden folder, small file and link skipped, cancellation, chain split at the keeper, keeper rule order,
memory for 100,000 prints. The suite is serialized so the memory figure is its own.

## Deviations
- Fixture generation lives in `DiskDupes` (`PhotoFixture`), not `DiskFixture --photos`: the tests and the bench need it,
  and an executable cannot be imported. `PhotoBench.run` makes `photos-2k` when the folder has no `expected.json`.
- No print cache keyed by file id, size and time: the UI keeps the `[Photo]` from `analyse`.
- Results do not stream; `analyse` reports progress, and grouping needs every print anyway.
- Cloud roots are found by path only, not by asking File Provider.
- The thresholds are on the 8-bit distance, not Vision's own `distance(to:)`.

## Open
- The Balanced margin on the drawn set is narrow (0.341 against 0.367). Check on a real photo folder with bursts.
- Exact copies among photos are still grouped here; the UI should drop groups the Exact tab already reports (4.4).
