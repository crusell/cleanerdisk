# Phase 5 core: known space, safety rules, snapshots, "What is this?"

The parts of phase 5 that are not UI, plus the safety table of phase 4. The views, badges, confirm sheet and device backup `Info.plist` reading are built by the app.

## Built
- `DiskCore`:
  - `HomeContext`: home, uid, `$TMPDIR` (resolved), tmp root, CleanerDisk's own bundle, and whether Claude runs. Patterns use `~`, `$TMPDIR`, `$TMPROOT`, `<uid>`, `*` globs and `**`.
  - `KnownPlaces.all`: every row of PLAN 1 (Known space) and 4.6 (Claude group), each with title, one sentence, comes-back flag, note and what it lists as children. `place(for:in:)` gives the innermost known place holding a path (for badges and the confirm sheet). `notes(for:in:)` adds "Quit Claude sessions first; running sessions may still write here." while Claude runs. Worktree rows carry "Afterwards run git worktree prune in the repository." `neverOffer` and `neverOfferReason` keep Claude's settings, CLAUDE.md, skills, plugins, agents, commands, hooks, memory, sign-in and sessions out. `olderVersions` keeps the newest Claude Code version. `backupSentence(device:date:)` for device backup rows.
  - `Tree.knownPlaces(rootPath:context:now:minimumSize:)` and `TreeStore.knownPlaces(...)`: rows found in the scanned tree, largest first. A path lookup by pattern; only `**/.claude/worktrees/*` walks the whole tree, comparing interned name offsets (55 ms on 2 million synthetic nodes, release). General rows from 50 MB; Claude rows whenever present. Children: largest files (scratch folders), project folders (session history), files older than a year (Downloads; the row's size is theirs only).
  - `Safety.check(path, item, volume:, context:)` → `.allowed`, `.caution([notes])` or `.refused(reason)`: every rule of PLAN 5, the cloud caution of 4.7 and the never-offer list of 4.6. `TreeStore.safety(id, rootPath:context:volume:)` fills in flags, item count and whether Claude memory is inside.
  - `LocalSnapshots.parse` for `tmutil listlocalsnapshots /` output, and the snapshot and purgeable popover texts.
  - `TextRules.problems`: em dashes, en dashes used as dashes, double spaces, a list of US spellings.
  - `Tree.modified(_:)`; `Names.find` (lookup without storing).
- `DiskScan`: `HomeContext.current()` (honours `CFFIXED_USER_HOME`), `ClaudeProcesses.anyRunning()` (executable named `claude` or `Claude`, or one in `~/.local/share/claude/versions/`), `LocalSnapshots.list()` (the only subprocess).
- `DiskExplain` (new target, FoundationModels): `FolderExplainer` with a `FolderModel` protocol; `SystemFolderModel` uses `SystemLanguageModel.default` and `LanguageModelSession(model:instructions:)`, macOS 26 API only. Path plus up to 30 child names, fixed instructions, answer labelled "Guess by Apple Intelligence, on this Mac". The app target must add `DiskExplain` to its dependencies.

## For the UI
- Add to Collector on a row: the row's path if `Safety` allows it, otherwise its children that `Safety` allows. So App caches and Logs offer what is inside them, Downloads offers its old files, and session history offers project folders without memory. The Trash row is not collectable (Show Trash).
- `rootPath` is the scan root's display path: "/" when scanning `/System/Volumes/Data`.
- Hide "What is this?" when `FolderExplainer().isAvailable` is false.

## Verify: `tmutil deletelocalsnapshots` without root
Not settled, so the popover stays explained only (PLAN 1 fallback). This Mac has no local snapshots, so nothing real could be tried, and no snapshot was made to test it. As a normal user, `tmutil deletelocalsnapshots 1999-01-01-000000` failed with POSIX error 70 ("Stale NFS file handle", meaning no such snapshot) and no permission error. The man page marks other verbs "Requires root" but not this one. Check again on a Mac with a snapshot (`tmutil localsnapshot`, then delete that date as a normal user) before adding a button.

## Foundation Models on this Mac
`SystemLanguageModel.default.availability` is `unavailable(appleIntelligenceNotEnabled)` (macOS 26, Xcode 27.2). The real model was not called; the test uses a fake model.

## Tests
52 in total, 16 new; the safety table runs as one parameterised test with 98 cases.
- `SafetyTests`: every never and caution row of PLAN 5, cloud roots and dataless items, Claude never-offer paths and folders holding them, near misses (`~/System`, `~/Documents/usr`, `/Users/Shared`).
- `KnownRulesTests`: innermost place, newest version stays, backup sentence, snapshot parser, the text check itself, and every sentence and message added here run through it.
- `KnownPlacesTests` (DiskScan): a fixture home and tmp root on disk, scanned with `DiskScanner`: `~/.claude/...` with settings and memory, `claude-<uid>` and `claude-<other uid>` in the tmp root, `$TMPDIR/claude-abc`, three Claude Code versions, `vm_bundles`, a repo with `.claude/worktrees/x`, Xcode folders, an old download. Also the tree-aware refusal of a project folder that holds memory, process path matching and `HomeContext.current()`.
- `FolderExplainerTests`: fake model, 30-name cap, label, availability, text rules.

## Deviations
- `KnownPlaces` matches against the tree's display paths with a pattern walk. The plan said a path lookup in `TreeStore`; this is that, plus `**` for worktrees.
- Never-offer also covers `~/.claude/agents`, `commands` and `hooks` (user-written, like skills) and `~/.claude.json`.
- A folder holding never-offer items is refused too: known from the path for `~/.claude` and `~/.claude/projects`, from the tree for a project folder with `memory` inside.
- Safety refuses everything inside another user's home, as well as the folder itself.
