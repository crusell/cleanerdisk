# Architecture

A short map of the code. The design and its reasons are in [PLAN.md](../PLAN.md) (sections 3 to 6); the phase notes in `docs/phases/` say what was built and measured.

## Targets

SwiftPM, Swift 6, macOS 26. One dependency: Sparkle, pinned.

| Target | Kind | What it holds |
|---|---|---|
| `DiskCore` | library, Foundation only, no I/O | `TreeStore` (the tree, snapshots, sunburst layout, hit testing), ledger arithmetic, `KnownPlaces` and `KnownSearch` rules, `Safety`, formatting, `TextRules` |
| `DiskScan` | library | `DiskScanner` (`getattrlistbulk` on worker threads), volumes and space figures, `CloudPolicy`, package names, `SystemFacts` (`tmutil listlocalsnapshots`) |
| `DiskDupes` | library | `ExactDupes` (sizes, partial hashes, full check), `SimilarPhotos` (thumbnails, Vision feature prints, difference hash), `PhotoReader`, photo sources, benches and photo fixtures |
| `DiskExplain` | library | `FolderExplainer`: "What is this?" on the on-device Foundation Models framework, behind a `FolderModel` protocol |
| `DiskApp` | library, main actor by default | Everything in the app except `main`: `AppDelegate` (window, menus), `AppModel`, `MapModel`, views (start, ledger, sunburst, list, Known space, Duplicates, collector), `Collector` and `Trasher`, `Changes` (FSEvents), `PhotoLibrary` (PhotoKit), onboarding, Settings, About, `Updater`, `Bench` |
| `CleanerDisk` | executable | `main.swift`: sets the cloud policy, then hands over to `DiskApp` |
| `UIShots` | executable, not bundled | Opens the real window in set states and saves screenshots (`docs/screens/`) |
| `DiskFixture` | executable, not bundled | Writes fixture trees for tests and the perf gate |

Tests: `DiskCoreTests`, `DiskScanTests`, `DiskDupesTests`, `DiskExplainTests`, `CleanerDiskTests` (app models with fakes). Tooling tests: `python3 -m unittest discover -s scripts/tools`.

## Data flow

1. **Scan.** `AppModel.scan` makes a `MapModel` with a fresh `TreeStore`. `DiskScanner` reads folders on plain threads and pushes batches; an ingest task appends them to the store and adds sizes up the parent chain. The startup disk is scanned from its Data volume; the sealed system volume is never walked.
2. **Snapshot.** The UI never touches the tree. `MapModel` asks `TreeStore` for a `MapSnapshot` value (arcs, list rows, breadcrumb, ledger figures, generation), at most ten times a second during a scan and on user action afterwards.
3. **Draw.** `SunburstView` (Metal, instanced arcs) draws the snapshot and draws frames only during a zoom, a fade, a hover change or a new snapshot. Hit testing runs on the snapshot. The list (`ItemList`) is a SwiftUI `Table` over the same rows.
4. **Known space.** `KnownSearch` matches the `KnownPlaces` rules against paths in the store, and finds build folders inside projects by name and sibling project file in one walk of the tree; no extra disk reads except device backup `Info.plist` and simulator `device.plist` files ([dev-space.md](phases/dev-space.md)).
5. **Duplicates.** Only after Find. File lists come from the store; `ExactDupes` and `SimilarPhotos` read contents at utility priority and stream groups to `DupesModel`. The Photos library source goes through PhotoKit with network access off.
6. **Collect and Trash.** Items pass `Safety` before the collector takes them. `Trasher` checks each item's file id against the scan, calls `FileManager.trashItem` one by one and records where each went for Undo. The store is then corrected for the affected folders.
7. **Changes.** After a scan, an FSEvents stream on the root re-reads changed folders; dropped events show a banner that offers Rescan.

## Concurrency

- `actor TreeStore` is the only owner of the tree. Scanner workers are threads (blocking system calls stay off the cooperative pool).
- `DiskApp` and the executables default to the main actor. Models are `@Observable` on the main actor; engines are `nonisolated` and run in tasks.
- Scanning runs at user-initiated priority; duplicate and photo searches at utility. Stop (⌘.) cancels a scan or a search.

## Safety rules

- Nothing is erased. The only removal is `FileManager.trashItem`, plus `PHAssetChangeRequest.deleteAssets` for Photos (which macOS confirms, into Recently Deleted). `NoEraseTests` greps the app targets for erasing calls.
- `DiskCore.Safety` decides what may be collected (system paths, volume roots, the home folder and its standard folders, the inside of library packages, Time Machine backups, the Trash, the app itself) and which items get a caution note. The UI cannot bypass it.
- Physical files only: `CloudPolicy` turns off materialising dataless files for the whole process at launch; dataless files are never opened, and duplicate and photo searches skip cloud roots.
- Drags and drops carry an address, never a file: no `draggable(URL)` or `dropDestination(for: URL.self)`, which can leave a full copy of the dragged item in `~/Library/Caches` ([dev-space.md](phases/dev-space.md)). `DragCopyTests` greps for them.
- Network: Sparkle's update check only, and only once a signing key is in `Info.plist`. One subprocess: `tmutil listlocalsnapshots /`.

## Where things live

| Looking for | File |
|---|---|
| Menus and shortcuts | `Sources/DiskApp/AppDelegate.swift` |
| Window content, pane switch, overlays | `Sources/DiskApp/MapScreen.swift` |
| Collector tray, confirm sheet, banner | `Sources/DiskApp/CollectorViews.swift`, `Collector.swift` |
| Collect rules | `Sources/DiskCore/Safety.swift` |
| Known space rules and sentences | `Sources/DiskCore/KnownPlaces.swift` |
| Ledger segments | `Sources/DiskCore/Ledger.swift`, `Sources/DiskApp/LedgerView.swift` |
| Hidden bench flags | `Sources/DiskApp/Bench.swift`, `BenchDupes.swift` |
| Build, sign, release | `scripts/bundle.sh`, `scripts/release.sh`, [RELEASING.md](RELEASING.md) |
| Perf gate | `scripts/perf-gate.sh`, `scripts/tools/perf_gate.py`, [perf-results.md](perf-results.md) |
