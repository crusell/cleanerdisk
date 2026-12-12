# Review of v0.1

Independent review of `main` at ed2d4ba against PLAN.md and the hard rules (no cloud download, nothing erased,
start-use-quit, Swift 6 concurrency). Tests for the fixes: `Tests/CleanerDiskTests/ReviewTests.swift`,
`knownPlacesSkipTrashedNodes` in `Tests/DiskCoreTests/KnownRulesTests.swift`.

No hard-rule violation was found. `CloudPolicy.apply()` is the first line of `main`; the only ways out are
`trashItem` and `deleteAssets`; PhotoKit never allows network access; dupes and photos skip cloud roots by path
segment; the window's close quits; no menu bar item or login item. Every path into the collector (map, list, Known
space, Duplicates by URL) ends in `TreeStore.safety`, so the never-collect list holds.

| # | Severity | Where | Scenario | Status |
|---|---|---|---|---|
| 1 | High | Collector.swift:81, AppModel.swift:20 | Known space "Add to Collector" went through `add(ids)`, which refuses any id the map's current snapshot does not show. Known places such as `~/Library/Caches/*` are deep in the tree, so the button failed with "CleanerDisk does not know enough about this yet" unless the map happened to be focused on them. | Fixed: Known space passes `fromKnownSpace: true`, which skips the snapshot check only; `Safety` still runs per id. |
| 2 | High | MapModel.swift:161 (`followReread`) | A change anywhere in the focus's parent re-reads the parent and gives every folder below it new nodes. The focus, history and selection kept the old (removed) ids, so the map went empty while viewing e.g. `~/Downloads/foo` when a file landed in `~/Downloads`. | Fixed: after a re-read the focus moves to its folder's new node (or the nearest one still there); history and selection drop removed nodes. |
| 3 | Medium | Tree.swift:113 (`setRemoved`) | Trash `X/a`, FSEvents re-reads `X`, then Undo: `setRemoved(a, false)` added `a`'s size back to `X` and up although `a` was no longer in the tree, and the re-read after the put back added it again: double count. Same when an ancestor of `a` was re-read. | Fixed: Undo leaves a node out when it is no longer a child of its parent or an ancestor is removed; the re-read that follows the put back brings it in. |
| 4 | Medium | Tree.swift:276 (`node(at:)`), KnownSearch.swift:80 (`find`, `files(under:)`, `.folders`) | Trashed nodes stay in their parent's children run. `node(at:)` could return a trashed node, so a re-read for a recreated folder of the same name was skipped; Known space kept listing trashed places and children, with sizes. | Fixed: both skip `removed`. |
| 5 | Medium | Collector.swift:163, 183 | After Move to Trash and Undo the map refreshed only the snapshot: the total (`found`), cloud bytes, volume figures and Known space stayed stale until a rescan or FSEvents. | Fixed: calls `treeChanged()`, which also reloads Known space once it has loaded. |
| 6 | Low (hardening, rule 1) | QuickLook.swift:13 | Quick Look runs in another process, outside the app's IOPOL policy, and the dataless check used scan-time flags. A file evicted to iCloud after the scan would be downloaded by Quick Look. | Fixed: `show` drops anything that is dataless (or gone) now, by `lstat`. |
| 7 | Low | Changes.swift:67, MapModel.swift `finish` | If the map is closed after the scan completes but before `finish` reaches `watchChanges()`, a stream starts for a closed map. It is released when the map deallocates (`isolated deinit`), so nothing outlives it. | Not fixed: narrow window, self-healing. |
| 8 | Low | Collector items after a re-read | Collected items keep ids that a re-read made stale; the move is path based with a device/inode re-check, so it is safe, but the new nodes lose the "collected" tint until the move. | Not fixed: cosmetic. |
