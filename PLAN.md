# CleanerDisk: product design and implementation plan

What fills my disk, and what can go. An interactive map of a disk, a duplicate finder (exact files and similar photos), and a collector that moves things to the Trash. macOS 26 and later, native Swift, MIT, free, notarised DMG, updated through Sparkle. Not sandboxed.

This plan is decided. Where it says "verify", the implementer checks a named assumption and follows the stated fallback; nothing else is open. Phases are sequential. Read `primer.md` and `docs/sibling-lessons.md` first; update `primer.md` at the end of every phase (never commit it, nor this file, nor `.cctop-ignore`).

Text rules for everything a user reads (UI, README, docs, repo description, website): UK English, sentence case, short and plain, no hype, no em dashes, no "not X but Y", no slogans in threes, no invented numbers, and never name or allude to another app or product. macOS and its parts (Finder, Quick Look, Trash, Time Machine, Spotlight, Photos) are fine. This file is the only place that names DaisyDisk, Gemini and OnyX. Copy none of their assets, wording or look.

## 1. Goal and principles

One job: show where the space went, and let the user free it safely.

1. **It adds up.** The app accounts for the whole disk. A capacity bar (the ledger) always sums to the disk's size, and every part is named, including what was not read and what macOS holds back. No unexplained remainder. This is the app's own idea; the story builds on it (STORY.md).
2. **Nothing is deleted here.** Things go to the Trash, after a confirmation that lists them. The app says truthfully that space is free only once the Trash is emptied. It never empties the Trash, never asks for an admin password, never runs anything as root.
3. **Fast enough to not think about.** First slices on screen within 300 ms of starting a scan; a million files in about two seconds; every frame under 8.3 ms.
4. **Small.** One window, three views, one dependency (Sparkle). No database, no helper, no background agent.
5. **Start, use, quit (user rule).** A regular Dock app with one window. No menu bar item, no launch at login, no login item, no helper, no background agent, nothing left running. Closing the window quits the app (`applicationShouldTerminateAfterLastWindowClosed` = true). Scans, searches and FSEvents stop with the window. Sparkle checks only while the app is open (scheduled check at launch, no background download).
6. **Honest sizes.** Allocated size on disk is the number shown and summed. Hard links count once. Clones, purgeable space, snapshots and files that live in iCloud are labelled as what they are.

### In v0.1.0
| Feature | Why it earns its place |
|---|---|
| Start screen: volumes with capacity bars, Choose Folder, drop a folder | The entry point; a folder scan is the same code |
| Parallel scanner on `getattrlistbulk` | The product is only as good as its speed |
| The ledger bar | Principle 1 |
| Sunburst map: drill down, hover, breadcrumb, list beside it | The core view |
| Quick Look, Reveal in Finder | Deciding what a thing is before removing it |
| Collector tray, Move to Trash, Undo | The only way anything leaves the disk |
| Known space view (from OnyX, see below) | Answers "what can go" for things a user cannot judge by name |
| Exact duplicates | Second most common cause of lost space |
| Similar photos | Bursts and re-exports; needs content, so only on request |
| Full Disk Access guide, welcome, Settings, Sparkle | Family standard |
| Update changed folders through FSEvents | Keeps the map true after trashing and while working; cut if it costs more than phase 8 allows |

### Taken from OnyX (maintenance utility), and left there
Taken, because they are about space and can be explained in one sentence each:
- **Known space**: a short, fixed list of places whose purpose the app knows, with what each is, whether it comes back by itself, and its size. Entries (only shown if present and over 50 MB): user caches (`~/Library/Caches`), logs (`~/Library/Logs`, `/Library/Logs`, `/private/var/log`), Xcode DerivedData, Xcode Archives, Xcode device support files (`~/Library/Developer/Xcode/*DeviceSupport`), simulator devices and caches (`~/Library/Developer/CoreSimulator`), old iPhone and iPad backups (`~/Library/Application Support/MobileSync/Backup`, one row per backup with device name and date read from its `Info.plist`), the Trash, Downloads older than a year (listed as files, never as a block), Mail downloads. Each row has Show in Map and Add to Collector. The same labels appear as a badge in the list and in the hover text of the map.
- **Local Time Machine snapshots and purgeable space explained**: a popover on the ledger. Snapshots are listed with dates through the system's own tool (`/usr/bin/tmutil listlocalsnapshots /`). The text says macOS removes them itself when space is needed. No delete button: verify whether `tmutil deletelocalsnapshots` works without root on macOS 26; if it does, add a "Remove snapshot…" button with confirmation that runs exactly that command; if it needs root, leave it explained only.

Left out on purpose: rebuilding Spotlight or Launch Services (not about space; can cost the user hours of indexing), maintenance scripts, system and font cache deletion (needs root, comes back, can break things), DNS and memory "cleaning", hidden system settings, disk verification (Disk Utility does it), any one-click "clean" button, any pre-ticked list, any headline total of "junk".

### Out, on purpose (goes in README and the website)
| Left out | Why |
|---|---|
| Automatic or scheduled cleaning | The user decides, each time |
| "System junk" lists and warnings | No scare numbers; the map and Known space show facts |
| Permanent delete, emptying the Trash | The Trash is the undo |
| Admin password, privileged helper | Nothing the app does needs root |
| Background agent, menu bar monitor, notifications | Quiet when closed |
| Accounts, telemetry, licence keys | No network use except the update check |
| Saved scans, history, growth over time | A scan is fast enough to redo |
| App uninstaller, startup items, memory tools | Other jobs |
| Looking inside the Photos library for duplicates | Photos manages those files; touching them corrupts the library |
| Duplicate folders, similar videos, similar music | Each is its own engine; later if asked for |
| Search and filters in the map | The list sorts by size; Finder searches |
| Treemap or other chart types | One map |

## 2. UX

### 2.1 Window
One main window (min 900 × 600, restored at saved size). Toolbar: back/forward, breadcrumb (path control; each part clickable, drop target for nothing), view switch `Map | Known space | Duplicates` (segmented, ⌘1 ⌘2 ⌘3), Rescan. Below the toolbar: the ledger. Bottom centre, floating: the collector. Liquid Glass only where the system gives it or where something floats over content: toolbar (automatic), collector (`glassEffect`), hover card. Map and lists sit on the plain window background. No custom chrome.

### 2.2 Start screen
Shown at launch and when no scan is open. A list of mounted volumes: icon, name, a small capacity bar, "212 GB free of 994 GB", Scan button. Internal first, then external, then network. Below: "Choose folder…" (⌘O) and the hint "or drop a folder here". If Full Disk Access is off, one quiet line: "Some folders will be skipped. Allow full access…" opening the guide. Return scans the selected row.

The startup disk is one row. Scanning it scans the Data volume (4.1); the user never sees `/System/Volumes/Data`.

### 2.3 The ledger
A bar the width of the window, 10 pt high, with a caption row. Segments, left to right, always summing to the disk's capacity:

| Segment | Meaning | Look |
|---|---|---|
| Files found | Allocated size of everything in the map | Accent colour |
| Not read | Used on this volume but not in the map: folders the app may not read, and snapshots | Diagonal stripes, neutral |
| macOS and other volumes | The system volume, virtual memory, recovery, other volumes sharing the disk | Neutral grey |
| Free | Available now | Empty track |

Purgeable space is drawn as a lighter tail inside "Files found" with the caption "of which macOS can free 18 GB when needed". Clicking any segment opens a popover with one plain paragraph on what it is, the exact bytes, and for "Not read" the list of skipped folders (with "Allow full access…"), for purgeable and snapshots the explanation and the snapshot dates. For a folder scan the bar shows the folder's size against its volume. While scanning, "Files found" grows and "Not read" is labelled "Not read yet". Numbers use Finder's units (decimal, `ByteCountFormatStyle` `.file`).

### 2.4 Map view
Left: the sunburst. Right: the list (320 pt, resizable, collapsible ⌃⌘S). 

Sunburst:
- Centre disc: name and size of the current folder. Click it (or ⌘↑, or Escape) to go up one level.
- Six rings outward from the current folder. A slice's angle is its share of the current folder's allocated size. Slices under 1.5 pt of arc at their mid radius are merged per parent into one neutral "smaller items" slice (click selects the parent in the list, sorted, scrolled to them).
- Colour: the current folder's children take hues from a fixed palette of eight by size rank; descendants keep the hue and get lighter per ring. Files are slightly desaturated compared with folders. "Smaller items" is grey. Not-read folders are striped. Colour is never the only carrier: hover card, list and VoiceOver say everything.
- Hover: the slice brightens, its ancestors get a thin white outline, and a small glass card near the pointer shows icon, name, size, share of the current folder and any Known space label. The matching list row highlights.
- Click a folder slice: it becomes the centre, with a 250 ms zoom (angles and radii interpolate; Reduce Motion: cross-fade 120 ms). Click a file slice: select it. Double-click: Quick Look. Right-click: Quick Look, Reveal in Finder, Add to Collector, Copy Path.
- Drag a slice or list rows to the collector. Dragging out to Finder or other apps gives file URLs.
- While scanning: slices appear and grow, refreshed at most 10 times a second; a thin progress line under the ledger with "1.2 million files, 3 s" and Stop. Drill-down works during the scan.

List: children of the current folder, sorted by size (columns: name with icon and badges, size, share bar, item count). Click selects (and highlights the slice), double-click or Return opens a folder or Quick Looks a file. Multiple selection for dragging. Badges: Known space label, "in iCloud" (dataless, takes no space), "hard link" (counted elsewhere), "shares storage" (clone), "not read".

Packages (apps, libraries) open like folders, because the space inside them is often the answer. Items inside managed libraries can be seen but not collected (5).

### 2.5 Known space view
A plain list sorted by size: icon, name, one sentence, size, Show in Map, Add to Collector. Sentence pattern: what it is, then what happens if it goes. Examples: "Build files Xcode makes again when a project is next built." "A backup of Anna's iPhone from 3 March 2025. This is the only copy; it cannot be made again without the device." "Files apps keep to start faster. Apps make them again; some will be slower the first time." Nothing is ticked. No total at the top.

### 2.6 Duplicates view
Two tabs: Exact copies, Similar photos. Each starts with a scope line ("Looking in: your home folder", Change…) and a Find button; nothing runs until pressed, because this reads file contents. Scope defaults to the scanned root limited to the home folder if it contains it; `~/Library`, hidden folders and the inside of packages are skipped.

Results: groups sorted by space that can be freed. A group row shows count and "frees 1.2 GB"; opened, it lists the copies with path, dates and (photos) a thumbnail strip with pixel size. One copy is marked Keep (rule in 4.3 and 4.4, shown in a tooltip: "Kept because it is the oldest copy"). The user can change the keeper. Buttons per group: Collect the others. Above the list: Collect the others in all groups (asks once, states count and size). At least one copy in a group can never be collected. Space on a group previews the selected copy; photos get a side-by-side compare of keeper and selection. Exact tab has one control: Smallest size (100 KB, 1 MB default, 10 MB, 100 MB). Similar tab has one control: Match (Stricter, Balanced default, Looser).

### 2.7 Collector
A glass capsule at bottom centre: tray icon, "4 items, 12.4 GB", and Move to Trash…. Empty state: "Drag things here to collect them". Click to expand into a list (remove with ×, Reveal, Quick Look). Collected items are dimmed and hatched in the map and their size is shown in the ledger caption as "12.4 GB collected". Collecting a folder and then one of its children keeps only the folder. The collector survives view switches and is cleared on rescan of a different root.

Move to Trash… opens a sheet: the items with sizes, total, any caution notes (5), and the text "These go to the Trash. Nothing is erased until you empty it." Buttons: Cancel and Move to Trash. The default button is Cancel when a caution note is present, Move to Trash otherwise. After: a banner "Moved 12.4 GB to the Trash. The space is free once the Trash is emptied." with Undo (⌘Z) and Show Trash. Failures are listed with their reason; nothing is retried with more force.

### 2.8 Keyboard
| Keys | Action |
|---|---|
| ← → | Previous or next slice in the ring (list: ↑ ↓) |
| ↓ or Return | Go into the selected folder |
| ↑, ⌘↑ or Escape | Up one level |
| ⌘[ ⌘] | Back, forward |
| Space | Quick Look |
| ⌘⇧R | Reveal in Finder |
| ⌘⌫ | Add selection to the collector |
| ⌘⇧⌫ | Move collector to the Trash… |
| ⌘Z | Undo the last move to the Trash |
| ⌘R | Rescan |
| ⌘O | Choose folder |
| ⌘1 ⌘2 ⌘3 | Map, Known space, Duplicates |
| ⌘. | Stop a scan or a duplicate search |

Tab moves between map, list and collector. Everything is in the menu bar menus too. No global shortcuts.

### 2.9 Empty and error states
- No Full Disk Access: scan runs; skipped folders are striped in the map and counted in "Not read". One line in the ledger popover, never a blocking alert.
- macOS asks for Desktop, Documents, Downloads and similar while scanning without full access: expected; a denied folder becomes "not read". The app does not ask again.
- Empty folder or volume: centre disc with "Nothing here".
- Volume unmounted during a scan or afterwards: banner "The disk was disconnected", map dimmed, collector items on it removed.
- Scan stopped: the map stays, the ledger says "Stopped: the rest is not read".
- Network or slow volume: works, with a note "Network disks are slow to read".
- Duplicates: none found says "No copies found in your home folder over 1 MB." A file that cannot be read is skipped and counted in a footer line.
- Trash not available on that volume: the item is refused with "This disk has no Trash, so CleanerDisk will not remove things from it."

### 2.10 Accessibility
- The list is a real SwiftUI `Table` and is the complete, first-class way to use the app with VoiceOver: every row reads name, size, share, kind, badges, position.
- The sunburst (a Metal view) exposes accessibility children built from the current snapshot: role outline-like group "Disk map of Macintosh HD", then one element per slice in the first ring (up to 60) with label "Movies, folder, 212 GB, 31 per cent, 3 of 23", frame = the slice's bounding box, actions: press (go in), Quick Look, Reveal in Finder, Add to Collector. The rotor moves ring by ring. Hover and keyboard selection post `selectedChildrenChanged`; a completed drill-down posts a layout change announcement "Now in Movies, 212 GB".
- Full keyboard use (2.8); visible focus ring on the selected slice (2 pt white plus 1 pt dark outline).
- Increase Contrast: 1 pt dark separators between slices, stripes with stronger contrast. Reduce Motion: no zoom, cross-fade. Reduce Transparency: glass becomes solid (system does this). Differentiate Without Colour: stripes and badges already carry state.
- Dynamic Type is not on macOS; the list respects the system's sidebar/text size setting. All text has AA contrast in light and dark.

### 2.11 Welcome, guide, settings
- Welcome: four screens, copy in STORY.md. Shown at first launch (`onboardingSeen`), and from Help. `-onboardingSeen YES` skips it in tests.
- Full Disk Access guide (also screen 3 of the welcome): what is skipped without it; a button that first touches a protected path so the app appears in the list, then opens `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles`; live status re-checked once a second while the window is open and on app activation; when granted, "Quit and reopen" if macOS has not already asked. The window drops its floating level after opening System Settings.
- Settings: one small window, no tabs. Full Disk Access status with the guide button; Check for updates automatically, Check Now, version. Nothing else in v0.1.0. Set `initialFirstResponder`.

## 3. Architecture

### 3.1 Targets
SwiftPM, tools 6.2, `.macOS(.v26)`, Swift 6 language mode, Sparkle `exact: "2.10.1"` the only dependency. Bundle id `org.cleanerdisk.CleanerDisk`. Repo `github.com/crusell/cleanerdisk` (public). Version 0.1.0, build 1. No Xcode-27-only APIs: CI has Xcode 26.x.

| Target | Role |
|---|---|
| `DiskCore` (library; Foundation only, no I/O) | Tree storage, aggregation, snapshots and sunburst layout, ledger arithmetic, hit testing, known-space rules, safety rules, collector model, duplicate grouping logic, keeper rules, formatting. Most tests live here |
| `DiskScan` (library; Darwin) | `getattrlistbulk` scanner, worker pool, volume list and space figures, display paths, FSEvents watcher, Full Disk Access probe |
| `DiskDupes` (library; CryptoKit, Vision, ImageIO) | Exact pipeline (hashing I/O), photo pipeline (thumbnails, feature prints, perceptual hash) |
| `CleanerDisk` (executable, `.defaultIsolation(MainActor.self)`) | AppKit `main.swift` and `AppDelegate`, one `NSWindow` hosting SwiftUI, `SunburstView` (Metal), views, Quick Look, drag and drop, `Trasher`, `Onboarding`, `Settings`, `Updater`, `SystemSettings`, `Bench` |
| `DiskFixture` (executable, not bundled) | Generates fixture trees and photo sets (7) |
| `DiskCoreTests`, `DiskScanTests`, `DiskDupesTests`, `CleanerDiskTests` | Swift Testing |

AppKit owns launch and the window (as the siblings: measured, controllable cold start); everything inside the window is SwiftUI with `@Observable` models. Copy from siblings, renaming only: `Updater.swift`, `SystemSettings.swift`, `Onboarding.swift` structure, `bundle.sh`, `release.sh`, `Info.plist`, `RELEASING.md`, `perf-gate.sh`, `measure.sh`, `perf_gate.py`, `ci.yml`, `.gitignore`, `design/icon/render.swift`. Do not edit any sibling repo.

### 3.2 Data model: the tree
Sized for 20 million nodes. Node id is a `UInt32` index. Columns are separate chunked buffers (chunks of 2^18 entries, allocated when reached, never moved or reallocated), so growth has no copy spike.

Per node, 30 bytes:
| Column | Type | Content |
|---|---|---|
| `parent` | UInt32 | Parent node |
| `name` | UInt32 | Offset into the name arena |
| `allocated` | UInt64 | File: bytes on disk as counted (0 for a later hard link). Folder: sum of descendants |
| `logical` | UInt64 | File: length. Folder: sum |
| `aux` | UInt32 | Folder: slot in the directory table. File: modification time, seconds since 2001 |
| `flags` | UInt16 | kind (file, folder, symlink, other), package, hardLinkExtra, mayShareBlocks, dataless, notRead, mountPoint, restricted (SIP), hidden, collected, removed |

Directory table, 12 bytes per folder: `firstChild` UInt32, `childCount` UInt32, `descendants` UInt32. A folder's children are one contiguous run, because a folder arrives from the scanner as one batch.

Name arena: UTF-8 bytes as the file system returned them, length-prefixed (one byte, names are at most 255 bytes), in 4 MB chunks. Names are interned: an open-addressing table of `UInt32` offsets keyed by the name's hash, so `Info.plist`, `index.js` and `Contents` are stored once. Paths are never stored; a path is built by walking `parent`.

Side tables (sparse): hard links seen (`fileID → node`, only for link count over 1), clone ids (4.1), private size for files that may share blocks.

Expected: about 50 MB per million nodes (30 fixed, around 12 for names after interning, 12 per folder, tables). Budget 64 MB (6).

No sorting in storage. A snapshot sorts the child ids of the folders it shows.

### 3.3 Concurrency
- `actor TreeStore` (in `DiskCore`) is the only owner of the tree. Nothing else reads or writes the columns. Swift 6 strict concurrency holds without `@unchecked` outside the buffer type itself.
- Scanner workers are plain threads (blocking syscalls do not belong on the cooperative pool). They push `DirBatch` values (parent node id, packed entries, name bytes) into a lock-protected queue. One ingest task on `TreeStore` drains the queue in slices of up to 256 batches, appends nodes, adds sizes up the parent chain, then yields so snapshot requests interleave.
- The UI never touches the tree. It asks `TreeStore.snapshot(focus:rings:size:)` and gets a `MapSnapshot` value: the arcs (id, ring, start and end angle, colour index, flags), the list rows for the focus (first 500 sorted; more on scroll), the breadcrumb, the ledger figures and a generation number. Budget 4 ms at 10 million nodes; it visits only the shown subtree and prunes below the pixel threshold.
- During a scan a timer on the main actor requests a snapshot at most every 100 ms and only if the generation changed. After the scan, snapshots are requested only on user action or a tree change.
- Hit testing, hover and the zoom animation use the snapshot on the main actor only.
- Duplicate search, known-space lookup and the collector ask `TreeStore` for plain value lists (paths, sizes, ids). Tree edits after a trash or rescan go through `TreeStore` and bump the generation.
- Metal device, shader library and pipeline state are created on a background thread at launch and handed to the view when ready (CleanerEdit's cold-start lesson).

### 3.4 Rendering the sunburst: Metal
Decided: one `CAMetalLayer`-backed `NSView` in an `NSViewRepresentable`, instanced drawing, frames only when something changed.

Why not the others. `Canvas` re-tessellates and fills several thousand paths on the main thread every frame of a zoom; at 120 Hz on a large window that is the whole frame budget, and it grows with slice count. Core Animation would need a layer per slice: thousands of layers, slow to build on every drill-down, and memory per layer. With Metal the CPU does nothing per frame except set one uniform; the cost does not depend on slice count in any range we draw.

How:
- One instance per arc: from-geometry and to-geometry (start angle, end angle, inner and outer radius, each twice), colour, flags, id. One draw call of a 34-vertex triangle strip per instance; the vertex shader places the vertices along the arc, interpolating from to to with a uniform `t` (eased on the CPU). Arcs entering or leaving fade through alpha in the same interpolation.
- MSAA 4x for edges. Separators are a 0.5 pt inset of each arc in the vertex shader, so no extra draw. Stripes (not read, collected) and the hover brightening are in the fragment shader from flags and a `hoveredID` uniform.
- Instance buffer rebuilt only when a new snapshot arrives (a few thousand entries, well under 1 ms). Cap 8,192 arcs; the pixel threshold in 2.4 keeps typical maps under 4,000.
- Frames: the view schedules its own draws (a `CAMetalLayer` view gets no `updateLayer`; CleanerEdit's bug). A `CADisplayLink` from the view runs only during a zoom or fade and stops itself; hover and new snapshots draw one frame. Idle draws nothing.
- Shader source is a Swift string compiled with `makeLibrary(source:)` on the background thread at launch, because `swift build` does not compile `.metal` files. Verify it fits the cold-start budget; if not, `bundle.sh` precompiles with `xcrun metal` into `default.metallib` in Resources and the string stays for tests.
- Hit testing on the CPU: pointer to polar, ring from radius, binary search by angle within the ring. Budget 50 µs.
- Text (centre label, hover card) is SwiftUI laid over the view. Screenshots in UI tests: `screencapture -l <windowNumber>` (`cacheDisplay` is blank for glass and Metal).

## 4. Engines

### 4.1 Scanner
- **Root.** A volume or a folder. For the startup disk the root is `/System/Volumes/Data` (the Data volume), so everything the user owns is reached once, with no firmlink to follow and nothing seen twice. The sealed system volume is not walked; its size comes from its own volume figures and lands in "macOS and other volumes". Display paths strip the `/System/Volumes/Data` prefix when the short path resolves to the same device and file id (checked once per top-level folder, cached); otherwise the full path is shown.
- **Reading.** Per folder: `open(O_RDONLY | O_DIRECTORY | O_NOFOLLOW)`, then `getattrlistbulk` into a 256 KB buffer per worker until it returns 0. Attributes: `ATTR_CMN_RETURNED_ATTRS`, `ATTR_CMN_ERROR`, `ATTR_CMN_NAME`, `ATTR_CMN_DEVID`, `ATTR_CMN_OBJTYPE`, `ATTR_CMN_MODTIME`, `ATTR_CMN_FLAGS`, `ATTR_CMN_FILEID`; `ATTR_FILE_LINKCOUNT`, `ATTR_FILE_TOTALSIZE`, `ATTR_FILE_ALLOCSIZE`; `ATTR_DIR_MOUNTSTATUS`; and with `FSOPT_ATTR_CMN_EXTENDED`: `ATTR_CMNEXT_EXT_FLAGS`, `ATTR_CMNEXT_PRIVATESIZE`, `ATTR_CMNEXT_CLONEID`. Options `FSOPT_NOFOLLOW | FSOPT_PACK_INVAL_ATTRS`. No `stat` per file, no `URL`, no `FileManager`. Verify that the three extended attributes come back from the bulk call on APFS; fallback: request them with `getattrlist` only for files whose link count or flags make them interesting, and without them skip the clone refinement (the ledger still balances, see below).
- **Fallback.** If `getattrlistbulk` fails with `ENOTSUP` or `EINVAL` (some network and FUSE volumes): `readdir` plus `fstatat(AT_SYMLINK_NOFOLLOW)` for that volume.
- **Paths.** A work item is a folder's node id plus its path bytes (parent path plus name, built by the worker that read the parent). Paths over `PATH_MAX` are opened step by step with `openat`.
- **Parallelism.** A fixed pool of threads sharing a lock-protected stack of folders (depth first, so memory in flight stays small and file descriptors stay few). Start with `min(activeProcessorCount, 8)` workers; phase 2 benches 2, 4, 8 and 12 on the fixture and fixes the best number for internal disks. External and network volumes: 2. QoS user-initiated. A worker holds one descriptor at a time.
- **Boundaries.** An entry whose device id differs from the root's, or whose mount status says mount point, is recorded as a leaf flagged `mountPoint` and not entered. Symlinks are leaves and never followed. The scan never leaves the root volume.
- **Sizes.** `allocated` = `ATTR_FILE_ALLOCSIZE` (all forks, what the file occupies), `logical` = `ATTR_FILE_TOTALSIZE`. Folders themselves count zero. Sparse and compressed files are right by construction: allocated is the truth.
- **Hard links.** For link count over 1, key on file id: the first seen keeps its size; later ones get `hardLinkExtra`, allocated 0, and a badge. Which one is first depends on scan order; the badge on the others says "counted at <path>".
- **Clones.** Files flagged as possibly sharing blocks keep their full allocated size in the map (that is what Finder shows) and store their private size. Verify whether clones of one file report the same clone id: if yes, the second and later members of a clone id count only their private size, like hard links, with the badge "shares storage"; if no, nothing is subtracted. In both cases the collector's reclaim figure for such files uses private size and reads "frees at least".
- **In iCloud.** Dataless files (`SF_DATALESS`) have allocated 0, logical size kept, badge "in iCloud". The scanner and the duplicate finders never open them (opening would download them).
- **Errors.** `EPERM` or `EACCES` on a folder: flagged `notRead`, listed in the ledger popover. Other errors: same, with the errno text. A vanished folder is dropped silently.
- **The ledger arithmetic** (in `DiskCore`, pure, unit tested). Inputs: container capacity and available bytes (`volumeTotalCapacity`, `volumeAvailableCapacity`), important-usage available (`volumeAvailableCapacityForImportantUsage`), this volume's used bytes (`ATTR_VOL_SPACEUSED`), the scan's allocated sum. Then: free = available; purgeable = important-usage available minus available, floored at 0; found = min(scanned sum, volume used); not read = volume used minus found; other volumes = capacity minus free minus volume used, floored at 0. If the scanned sum exceeds volume used (clones not fully recognised), the popover says how much was counted more than once. The four segments sum to capacity by construction.
- **Progress.** Entries and bytes so far, shown as counts. No percentage: the total is unknown, and a guess would be a made-up number. The "Files found" segment growing towards the volume's used size is the progress indicator.
- **Stop.** A flag checked per folder; workers finish their current folder.

### 4.2 Changes after the scan (FSEvents)
One `FSEventStream` on the root, folder-level events (no file events), latency 2 s, started when the scan finishes, stopped when the window closes or the root changes. Changed folders collect in a set. When the app is active and no scan runs, each is re-read (one level; recursive only if the event says must scan subdirectories). `TreeStore.replaceChildren(of:)` appends the new run of children, marks the old run `removed`, moves subtrees of unchanged child folders across by file id, and corrects sizes up the chain. When removed nodes pass 25 % of the tree, the next rescan is a full one. After a move to the Trash the same path runs at once for the affected folders, so the map and the ledger are right without a rescan. If the stream reports dropped events, a banner offers Rescan.

### 4.3 Exact duplicates
Input from `TreeStore`: regular files in scope, at or over the smallest size, not dataless, not `hardLinkExtra`, not inside a package, a hidden folder or `~/Library`.
1. **Size.** Group by logical size (already in memory, no I/O). Drop groups of one.
2. **Same file.** Within a group, files with the same file id are one file (hard links): keep one.
3. **Partial hash.** SHA-256 (CryptoKit, hardware accelerated) over the first 16 KB, the last 16 KB and 16 KB from the middle, read with `pread`. Files up to 48 KB are hashed whole here and are done. Regroup; drop groups of one.
4. **Full check.** Groups of exactly two: compare both files in 1 MB chunks and stop at the first difference. Larger groups: full SHA-256, streaming 1 MB chunks, `F_NOCACHE` so a long search does not push everything else out of the file cache. Regroup.
5. **Result.** Group, freed bytes = sum of allocated sizes of all but the keeper; for files that share storage, private size and the note "these copies share storage; removing them frees less than their size".

I/O: a task group of width 4 on internal disks, 2 elsewhere; largest groups first so the list fills with what matters; results stream to the UI. Hashes are kept in memory for the session keyed by file id, size and modification time. A file that changes size or time between steps is dropped. Stop (⌘.) cancels the group.

Keeper rule, in order: the oldest creation date; then the shortest path; then the path that sorts first. Shown as "Kept because it is the oldest copy". The suggestion only marks; nothing is collected until the user presses a Collect button.

### 4.4 Similar photos
Input: files in scope whose type conforms to `public.image` (JPEG, HEIC, PNG, TIFF, raw formats ImageIO reads), at least 50 KB, not dataless, not inside a package. The Photos library is a package and is therefore never entered; the view says so in one line.
1. **Thumbnail.** `CGImageSourceCreateThumbnailAtIndex`, longest side 448 px, with transform, off the main actor. Also read pixel size and capture date (EXIF; file creation date if absent) from the same source.
2. **Feature print.** Vision's Swift API `GenerateImageFeaturePrintRequest` on the thumbnail (if a newer request exists in the macOS 26 SDK, use it; `VNGenerateImageFeaturePrintRequest` is the fallback). Stored quantised to 8 bits per element to hold memory near 1 KB per photo. Verify the element count and that quantised distance orders pairs the same as the original on the fixture set; fallback: `Float16`.
3. **Perceptual hash.** A 64-bit difference hash from the same thumbnail (9 × 8 greyscale).
4. **Candidate pairs**, so the work is not every photo against every photo:
   - by time: photos taken within 10 minutes of each other, compared with their next 30 neighbours by capture date (bursts, retakes);
   - by look: hashes indexed in four 16-bit bands; pairs sharing a band and within Hamming distance 10 (resized, re-encoded, lightly cropped copies taken at any time).
5. **Confirm.** A candidate pair is similar if the feature print distance is under the threshold for the chosen Match step. The three thresholds are constants found in phase 7 by calibration on the fixture set (same photo resized, recompressed, cropped 5 %, exposure shifted, versus different photos of the same scene and unrelated photos) and recorded with the precision and recall measured in `docs/similar-photos.md`. Balanced must give no false groups on the fixture set.
6. **Group.** Union of confirmed pairs, then each group is checked so every member is within the threshold of the keeper; members that are not are split off. This stops chains (A like B, B like C, A unlike C).

Keeper rule, in order: most pixels; then largest file; then earliest capture date; then shortest path. Shown as "Kept because it has the most pixels". Exact copies among photos are reported in the Exact tab only.

Width: thumbnails and requests in a task group of `activeProcessorCount` minus 2, at least 2. Results stream. Prints are kept for the session keyed like the hashes.

### 4.5 Known space
`DiskCore.KnownPlaces`: a table of rules (path pattern relative to home or root, title, sentence, comes-back flag, caution text). Matching is a path lookup in `TreeStore`, no scanning of its own. iPhone and iPad backup rows read `Info.plist` (device name, last backup date) in the app target. Adding a rule is one table entry and one test.

### 4.6 Claude space (user request, 2026-12-12)
Claude Code and the Claude desktop app can quietly fill a disk (the user lost 250 GB on one Mac to temporary files). A "Claude" group in Known space, shown only when any path exists, one row per place with size and one sentence. Rows (`~` = home; `<uid>` = numeric user id):
- `/private/tmp/claude-<uid>/` and `$TMPDIR/claude*`: session scratch folders and background task output. Output files of long-running background commands can grow without limit; this is the likely 250 GB culprit, so list the largest files inside as children.
- `~/.claude/projects/`: session transcripts and saved tool results (per project folder as children).
- `~/.claude/file-history/`, `~/.claude/shell-snapshots/`, `~/.claude/debug/`, `~/.claude/telemetry/`, `~/.claude/cache/`, `~/.claude/downloads/`, `~/.claude/backups/`: checkpoints, snapshots, logs, caches.
- `~/.local/share/claude/versions/`: installed Claude Code versions; every version except the newest is collectable.
- `~/Library/Application Support/Claude/vm_bundles/`: the desktop app's virtual machine images (11 GB on the dev Mac). `claude-code*` folders there: bundled CLI copies. `Cache`, `Code Cache`, `GPUCache`: app caches.
- `~/Library/Logs/Claude/`: logs.
- `<any scanned folder>/.claude/worktrees/*`: git worktrees made by sessions, each a full checkout (often with build output and node_modules). Found by the scanner during a normal scan, not a fixed path.
Safety: never offer `~/.claude/settings*.json`, `CLAUDE.md`, `skills/`, `plugins/`, `projects/*/memory/`, credentials or `sessions/` state. Caution note on every row while any `claude` process or the Claude app runs ("Quit Claude sessions first; running sessions may still write here"). Worktree rows add: "Afterwards run git worktree prune in the repository." Sizes only; file contents are never read. In-app text may name Claude (Apple-style exception like Xcode); the website page asks the user before naming it.
Built in phase 5 with the rest of Known space; rule tests use a fixture home folder.

### 4.6b Developer space (added 2026-12-13, docs/phases/dev-space.md)
A "Developer" group in Known space, from a real 97% full developer disk. Build folders inside projects (`target` beside `Cargo.toml`, `.build` beside `Package.swift`, `node_modules` beside `package.json`, `.gradle`, `DerivedData`) are found in the scanned tree by name and sibling project file: one in-memory walk from the home folder, skipping hidden folders, packages and `~/Library`; no second disk walk. Fixed rows: one per simulator (name and system from `device.plist`, and whether the system is still installed), Android, the Docker disk (explained, never offered), runner work folders, package manager caches (the tool's own clean command is named as the better way). Clones: a row that is mostly files sharing blocks says less comes back. A row never collects a known place inside it that does not come back.
Drag and drop never use SwiftUI's file transfer (`draggable(URL)`, `dropDestination(for: URL.self)`): it left a 38.5 GB copy in `~/Library/Caches/com.apple.SwiftUI.Drag-*`. List rows drag their path as text; the map drags through AppKit; drops read the address only. Such leftovers are a Known space row.

### 4.7 Cloud files: physical files only (user rule, 2026-12-12, overrides anything else here)
CleanerDisk must never cause a download from iCloud Drive, OneDrive, Dropbox, ownCloud/Nextcloud, Google Drive, Box or any other sync provider. Only files physically on the Mac are read.
- Process-wide, first thing in `main`: `setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)`, so any accidental open of a dataless file or folder fails instead of downloading. Thread-level setting stays as a second guard. A test proves the process policy is set at launch.
- Dataless (`SF_DATALESS`) files and folders: sizes come from metadata only; folders are never listed; files are never opened, hashed, thumbnailed, Quick Looked or fed to Vision. In the map they show as "In the cloud" with their logical size, outside the "on this Mac" total (the ledger shows them as their own part, not counted against capacity).
- Cloud roots, detected by path and by File Provider: `~/Library/Mobile Documents`, `~/Library/CloudStorage/*` (OneDrive, Dropbox, Google Drive, Box, ownCloud, Nextcloud and other File Provider apps), plus legacy sync folders that resolve into those. Duplicates and similar photos skip cloud roots entirely, even for local copies, by default.
- Quick Look, thumbnails and the compare preview are disabled for dataless items (button shows "In the cloud").
- Collecting an item inside a cloud root shows a caution in the confirm sheet: "This folder syncs. Moving it to the Trash removes it from your other devices and the cloud too." Dataless items can still be collected (moving does not download), with the same caution.
- Phase checks: phase 2 (scanner, done) re-checked against the process policy; phase 3 (Quick Look); phase 4 (caution); phases 6-7 (skip cloud roots and dataless, tested with a fake dataless flag and a fixture `CloudStorage` folder).

### 4.8 "What is this?" with Apple Intelligence (user decision, 2026-12-12)
For a folder that Known space does not recognise, the hover card and context menu offer "What is this?". It uses the on-device Foundation Models framework (`SystemLanguageModel.default`, macOS 26): input is the folder's display path and the names of up to 30 of its largest children (names only, never contents), plus a fixed instruction: one or two plain sentences on what likely made the folder and whether it comes back if removed; say "Not sure" when unsure. The answer is labelled "Guess by Apple Intelligence, on this Mac" and never changes safety rules or badges. Hidden when `SystemLanguageModel.default.availability` is not `.available`. No network, no caching beyond the session. One small type, one test with a fake model. Built in phase 5.

### 4.9 Cores (QoS)
Scanning runs at `.userInitiated` (performance cores, the user is waiting). Duplicate and similar-photo searches run at `.utility` so long searches use efficiency cores and keep the Mac quiet; the UI never blocks on them. Phases 6 and 7.

### 4.10 Similar photos in the Photos library (user decision, 2026-12-12)
Most photos live in Photos, so the Similar tab offers two sources: "Photos library" (default when access is granted) and "Folders".
- Access only through PhotoKit (`PHPhotoLibrary`, `PHAsset`, `PHImageManager`). The files inside `*.photoslibrary` are never read, listed for hashing, or collected; the map still shows the library's size as one item.
- Permission: `NSPhotoLibraryUsageDescription`; asked only when the user opens the Photos source, never at launch. Denied: the source says so and links to System Settings › Privacy › Photos.
- Local only (4.7 applies): every request sets `isNetworkAccessAllowed = false`. With iCloud Photos and "Optimize Mac Storage" the originals are not on the Mac, but Photos keeps local previews: feature prints are made from a local preview of about 448 px (`PHImageRequestOptions` `.fastFormat`/`.opportunistic` off-network). An asset with no local image is skipped and counted ("12 photos are only in iCloud and were not compared").
- Candidates: assets of type image, grouped by capture-time windows like the folder path; bursts (`burstIdentifier`) count as candidates together. Same Vision revision and thresholds as 4.4.
- Removing: "Move to Recently Deleted" via `PHAssetChangeRequest.deleteAssets`; macOS shows its own confirmation; items stay in Photos' Recently Deleted for 30 days. With iCloud Photos on, the confirm sheet first says: "This also removes them from your other devices." No undo of our own; Photos' Recently Deleted is the way back. Favourites and photos in shared albums are never auto-picked for removal.
- Keeper rule as 4.4 (favourite first, then most pixels, then oldest), stated in the UI.
- Photos' own Duplicates album exists; ours adds look-alikes (bursts, edits, resized copies). The UI does not mention it.
- Built with the Duplicates view (phase 6/7 UI). Tests use a protocol over PhotoKit with a fake library; one manual check on the real library.

## 5. Trash and safety rules

All in `DiskCore.Safety` as pure functions over (path, flags, volume facts), unit tested with a table of cases. The UI cannot bypass them: `Trasher` takes only items that passed.

**Never collectable** (drag is refused with a one-line reason):
- the root of any volume, a mount point, anything on the sealed system volume, anything flagged restricted (SIP);
- `/System`, `/Library`, `/Applications`, `/Users`, `/usr`, `/bin`, `/sbin`, `/private`, `/opt`, `/cores`, `/Volumes` themselves, and anything under `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/private/var/vm`;
- another user's home folder; the user's home folder itself and its standard folders themselves (Desktop, Documents, Downloads, Library, Movies, Music, Pictures, Public), and the direct children of `~/Library` themselves (their contents are a caution case);
- anything inside a managed library package (`.photoslibrary`, `.musiclibrary`, `.tvlibrary`, `.aplibrary`, `.imovielibrary`) or inside Mail's or Messages' data folders; the package as a whole is allowed with a caution;
- Time Machine backups (`Backups.backupdb`, `.backupbundle`, `.sparsebundle` contents) and `.Spotlight-V100`, `.fseventsd`, `.DocumentRevisions-V100`, `.Trashes`, the Trash itself and things already in it;
- CleanerDisk itself; items flagged not read; items on a volume with no Trash; items on read-only volumes.

**Caution** (allowed; the sheet shows the note and Cancel becomes the default button): anything under `~/Library` (the Known space sentence if there is one, else "Apps keep their data here. Removing it may reset an app."); an app that is running ("Quit it first"); a device backup ("This is the only copy"); a whole library package; hidden items at the top of the home folder; a folder holding more than 10,000 items.

**Moving.** `FileManager.trashItem(at:resultingItemURL:)` per item, off the main actor, in list order. Before each item: `lstat` the path and compare file id with the scanned one; a mismatch or a missing file is skipped and reported ("changed since the scan"). Symlinks are trashed as links. No fallback to `unlink`, ever; no shell `rm`; no privilege escalation. The result per item is kept: original path and where it went.

**Undo.** ⌘Z and the banner's Undo move the last batch back from the recorded Trash URLs to the original paths (skipping any whose place is now taken, with a report). Kept for the session. Verify that Finder's Put Back also works for items trashed this way on macOS 26; say so in the README only if it does.

**Reclaimed space.** The figure is the sum of allocated sizes moved (private sizes for files that share storage, then worded "at least"). The banner and the ledger caption say it is in the Trash; the ledger does not count it as free, because it is not. The Trash's own size is a Known space row with Show Trash (opens the Trash in Finder). Emptying is the user's act in Finder.

**Content is read only** by the duplicate finders, only after Find is pressed, and never for dataless files. Nothing is written anywhere except the app's own defaults.

## 6. Permissions and privacy
- No entitlements beyond hardened runtime. Usage strings in `Info.plist` for Desktop, Documents, Downloads, removable volumes, network volumes and file provider domains, each one sentence ("CleanerDisk reads names and sizes here to draw the map.").
- Full Disk Access is optional. Detection (no API exists): try to open `~/Library/Application Support/com.apple.TCC/TCC.db` and `/Library/Preferences/com.apple.TimeMachine.plist` for reading; either succeeding means granted. Checked at launch, on activation, and once a second while the guide is open.
- Without it: the scan runs, macOS may ask per folder, denied folders are "not read", the ledger still adds up. Nothing nags.
- TCC grants follow the signature and path: test Developer ID builds from `/Applications`; `tccutil reset SystemPolicyAllFiles org.cleanerdisk.CleanerDisk` when stuck. Dev and release teams differ.
- Network: Sparkle's update check only (feed `https://github.com/crusell/cleanerdisk/releases/latest/download/appcast.xml`, no system profile sent). No other request, ever. A test greps the binary's imports and sources for URL session use outside `Updater`.
- `tmutil listlocalsnapshots` is the only subprocess (plus `deletelocalsnapshots` under the verify in section 1).

## 7. Performance budgets and the gate

`scripts/perf-gate.sh` builds the release bundle, generates fixtures with `DiskFixture` if missing (in `build/fixtures`, on the internal APFS disk), runs `scripts/measure.sh`, and `scripts/tools/perf_gate.py` writes `docs/perf-results.md` with pass, fail or skipped per row. Hidden flags in `Bench.swift` print JSON lines and exit. Reference machine: Apple M3 laptop (Mac15,13), internal disk, warm file cache unless stated. Medians of five runs (launch: ten). Budgets may be tightened after phase 9, not loosened without a note in `docs/perf-results.md`.

| Metric | Budget | Flag and method | Needs |
|---|---|---|---|
| Launch to start screen drawn | under 200 ms | `--bench-launch`: process start (`kinfo_proc`) to first frame of the window | |
| Scan fixture `tree-1m` (1,000,000 files, 100,000 folders, depth 12) | under 2.0 s, and at least 500,000 entries per second | `--bench-scan <path>`: wall time from start to tree complete; also prints worker count | |
| First slices on screen | under 300 ms after scan start | `--bench-scan --first-snapshot` | |
| Scan of the home folder | at least 250,000 entries per second; reports entries, seconds, not-read count | `--bench-scan ~`, started with `open -n -g -W --stdout` on the signed app | Full Disk Access; else skipped |
| Scanner against a baseline | at most 1.2 × the time of `find` over the same fixture (see note) | `measure.sh` runs both in the same minute | |
| Memory per million nodes | under 64 MB `phys_footprint` above the idle figure, after scanning `tree-1m` | `--bench-scan --hold 3` then `footprint -p` | |
| Memory idle, start screen | under 60 MB | `footprint -p` 5 s after launch | |
| Snapshot for a new focus | under 4 ms p95 on `tree-10m` (synthetic, built in memory, no disk) | `--bench-snapshot`: 1,000 random folders | |
| Frame time during zoom, 4,000 arcs | no frame over 8.3 ms; CPU per frame p95 under 1.0 ms | `--bench-frames`: 200 zooms on the real view, GPU completion times | screen unlocked; else rendered offscreen and marked so |
| Hit test | under 50 µs p99 | `--bench-hit`: one million random points | |
| Idle with a map open | under 0.1 % CPU over 30 s, 0 frames drawn | `--bench-idle 30`: `proc_pid_rusage` delta and frame counter | |
| Exact duplicates, sizes and partial hashes on `tree-1m` | under 1.5 s | `--bench-dupes <path> --stage partial` | |
| Exact duplicates, full hashing | at least 1 GB per second on fixture `dupes-4g` | `--bench-dupes` | |
| Similar photos | at least 100 photos per second on fixture `photos-2k`; groups equal the expected file | `--bench-photos` | |
| Trash round trip | 1,000 fixture files to the Trash and back by Undo, all present, none lost | `--bench-trash` with `CFFIXED_USER_HOME` unset and a fixture folder inside the home folder; cleans up | |
| App bundle | under 12 MB universal | `du` | |
| Download | DMG under 6 MB | `stat` after `release.sh --no-notarize` | |

Notes:
- Baseline row: on-access scanners (Microsoft Defender on this Mac) skew file timings. `measure.sh` times `find <fixture> | wc -l` alongside each scan; the row passes if the app's scan takes no longer than 1.2 times the baseline, and the absolute rows are marked "n/a: scanner" when the baseline itself is more than twice its recorded clean value. As CleanerEdit's find-in-files row.
- A locked screen gives empty frame benches: detect it (`CGSessionCopyCurrentDictionary`), render offscreen, mark the row.
- Grant-needing rows run through `open -n -g -W --stdout` on the signed app in `/Applications`-equivalent path; a bare shell has no Full Disk Access. Skipped is reported as skipped, never as a pass, and does not fail the gate.

## 8. Testing

- **DiskCore (pure, the bulk).** Tree append and aggregation; interning; `replaceChildren`; snapshot layout (angles sum to the full turn, pixel threshold, "smaller items", ring count); hit testing against layout; ledger arithmetic (sums to capacity for every combination, including scanned sum over volume used); safety table (every never and caution case, plus near misses such as `/Users/x/System`); collector (parent swallows child, keeper cannot be collected); known-space rules; keeper rules; grouping with chains; formatting.
- **DiskScan.** `DiskFixture` builds small trees in a temp folder: nested folders, empty folders, long names, non-ASCII and decomposed names, a path past `PATH_MAX`, hard links (two and three names), clones (`clonefile`), a sparse file, a symlink loop, a symlink out of the root, an unreadable folder (`chmod 000`), a mounted disk image inside the tree (mount point; skipped on CI if `hdiutil` is unavailable). Assertions: node count, total allocated equal to `du -sk` within one block per file, hard link counted once, clone flags, nothing followed, not-read listed. The `readdir` fallback runs over the same trees and must give the same result. FSEvents: create, delete, rename, then the tree equals a fresh scan.
- **DiskDupes.** Generated sets: identical files in different folders, same size and same head but different tail, same head and tail but different middle, a hard-linked pair (one file), a clone pair (duplicates that free little), a file changing during the search, zero-length files ignored. Photos: `DiskFixture --photos` draws images with Core Graphics and writes variants (resized, recompressed, cropped, exposure) plus an expected-groups file; the test compares groups.
- **CleanerDiskTests.** `Trasher` against a temp folder inside the home folder (moves, mismatch skip, undo, name collision on undo). Onboarding state. View models with a fake store. UI smoke test built from sources minus `main.swift` with a small test main, `CFFIXED_USER_HOME` set, Sparkle off, screenshots by `screencapture -l` for the implementer to look at: start screen, map, hover, collector open, confirm sheet, duplicates, each in light and dark and with Increase Contrast.
- **Fixtures for the gate** (`DiskFixture --tree 1m`, `--dupes 4g`, `--photos 2k`): deterministic from a seed, sizes drawn from a fixed skewed distribution, generated once into `build/fixtures` and reused. `tree-1m` uses small files (about 6 GB on disk); the gate refuses to generate if free space is under 20 GB.
- **Text check.** A script greps README, docs (not this file), Sources and the welcome copy for other apps' names and em dashes; run in CI.
- CI: build, test, ad hoc bundle on `macos-26` with the newest Xcode there; the runner's screen is 1x, so no pixel-exact assertions. Keep a flaky-test list in `primer.md`.

## 9. Release and CI (reuse)
- `scripts/Info.plist` (edit with `sed`, not `plutil`): bundle id, `LSMinimumSystemVersion` 26.0, `SUFeedURL`, `SUPublicEDKey`, usage strings, version and build in one place. Bump both every release.
- `scripts/bundle.sh`: universal build, copy Sparkle, sign inside out (Downloader.xpc with preserved entitlements, Autoupdate, Updater.app, framework, app) with `-o runtime --timestamp`, end with `codesign --verify --strict --deep`. Not sandboxed: no `SUEnableInstallerLauncherService`.
- `scripts/release.sh`: fail on `get-task-allow`; notarise and staple app and DMG (identity "Developer ID Application: Cristoffer Crusell (W6GD3S4634)", profile `cshot-notary`); versioned and unversioned DMG and zip; `generate_appcast --account cleanerdisk`; `spctl` the DMG.
- Sparkle key: made once by the lead session (`generate_keys --account cleanerdisk`), backed up at once. Implementers never run `generate_keys`. Until the key exists, `SUPublicEDKey` is empty and automatic checks are off.
- Release checklist as CleanerSharing's: bump, test, perf gate with the screen unlocked, commit, `release.sh`, push main and tag, `gh release create` with the five files, download both public URLs and compare size and hash, tell the website session (version, notes, DMG size in decimal MB, the facts list in STORY.md).
- Per phase: implement, `/simplify`, `/code-review high`, tests, merge. Notes in `docs/phases/`. Implementers push, tag and release nothing; the lead session does.
- Repo hygiene: `.gitignore` covers keys, `.claude`, `primer.md`, `PLAN.md`, `build`; `docs/SECURITY.md` from phase 1; README, `docs/ARCHITECTURE.md` current.
- Repo description: `See what fills a Mac's disk and free space safely: a disk map, duplicate finder and a collector that uses the Trash.` Topics: `macos`, `swift`, `disk-usage`, `disk-space`, `duplicate-finder`, `sunburst`, `metal`, `sparkle`, `open-source`.

## 10. Phases

Each phase is sized for one agent, ends with `swift build`, `swift test` and its own checks green, a feature branch merged to `main`, `docs/phases/N.md` and `primer.md` updated.

### Phase 1: skeleton, tree, fixtures, icon, CI
- Scope: `Package.swift`, all targets as stubs, `DiskCore` tree storage with interning, aggregation, `TreeStore`, snapshot layout and hit testing, ledger arithmetic, formatting; `DiskFixture --tree`; an app that opens an empty window; `bundle.sh`, `Info.plist`, `.gitignore`, `ci.yml`, `docs/SECURITY.md`; icon renderer and outputs (STORY.md, icon section); `Bench.swift` with `--bench-launch`, `--bench-snapshot`, `--bench-hit`.
- Done when: tests for tree, layout, hit test and ledger pass; `--bench-snapshot` on an in-memory 10 million node tree is under 4 ms p95 and memory under 64 MB per million; `--bench-launch` under 200 ms; bundle verifies; `preview.png` rendered and compared with the four siblings.

### Phase 2: scanner
- Scope: `DiskScan`: bulk reader, worker pool, boundaries, hard links, clones, dataless, errors, `readdir` fallback, volume list and space figures, display paths, Full Disk Access probe; ingest into `TreeStore`; `--bench-scan`; the three "verify" items of 4.1 answered in `docs/phases/2.md`.
- Done when: every fixture case of section 8 passes on both read paths; `tree-1m` under 2.0 s and within 1.2 × baseline; worker count chosen from a bench table; total equals `du` on the fixture; scanning `/System/Volumes/Data` from the shell (no full access) finishes, lists not-read folders and the ledger sums to capacity exactly.

### Phase 3: map view
- Scope: Metal `SunburstView`, snapshot-driven drawing, zoom, hover card, list, breadcrumb, back and forward, start screen, ledger bar with popovers, progressive display during a scan, Stop, Quick Look (`QLPreviewPanel`), Reveal in Finder, context menu, keyboard of 2.8 except collector keys, accessibility of 2.10, `--bench-frames`, `--bench-idle`.
- Done when: frame, idle and first-snapshot rows pass; view-model tests pass; screenshots of start, scanning, map, hover, a not-read folder and an empty folder exist in light and dark and were looked at; VoiceOver elements listed by an accessibility dump test match the snapshot.
- By hand: 120 Hz feel on a ProMotion display, VoiceOver walk-through, trackpad gestures.

### Phase 4: collector and Trash
- Scope: `Safety`, collector model and tray UI, drag and drop from map, list and out to Finder, confirm sheet, `Trasher`, undo, banner, tree update after a move, collected look in the map, `--bench-trash`.
- Done when: the safety table passes (every row of section 5); trash round trip passes; a test proves `Trasher` has no code path to `removeItem` or `unlink` (source grep in CI); mismatch skip tested; the Put Back verify is answered.
- By hand: trash and undo real folders; external disk; a disk without Trash.

### Phase 5: known space and the ledger explanations
- Scope: `KnownPlaces` rules and view including the Claude group (4.6) and "What is this?" (4.8), badges in list and hover, device backup rows, snapshot list through `tmutil`, purgeable and snapshot popover texts, caution notes wired into the confirm sheet; the snapshot delete verify.
- Done when: rule tests pass against a fixture home folder; every sentence follows the text rules (text check); with no matching folders the view shows its empty state "Nothing known here. The map shows everything."

### Phase 6: exact duplicates
- Scope: `DiskDupes` exact pipeline, session cache, streaming results, Duplicates view (Exact tab), keeper rule, collect buttons, compare preview, `--bench-dupes`.
- Done when: all generated sets group correctly; partial stage on `tree-1m` under 1.5 s; full hashing at least 1 GB per second; no dataless file is ever opened (test with a fake flag); stopping mid-search leaves no task running.

### Phase 7: similar photos
- Scope: photo pipeline, calibration and `docs/similar-photos.md`, Similar tab, thumbnails, side-by-side compare, Match control, `--bench-photos`.
- Done when: fixture groups equal the expected file at Balanced with no false group; at least 100 photos per second; memory for 100,000 synthetic prints under 150 MB; the two verify items of 4.4 answered.
- By hand: a real photo folder with bursts; judge the three Match steps.

### Phase 8: welcome, guide, settings, updates, changes
- Scope: `Onboarding` with the STORY.md copy, Full Disk Access guide, Settings, `Updater`, About, Help menu; then FSEvents (4.2). If FSEvents is not green by the end of the phase, ship without it: keep only the immediate re-read after a move to the Trash and note it under limits.
- Done when: onboarding state tests pass; guide screenshots looked at; fresh defaults launch is clean; FSEvents test (changes then tree equals fresh scan) passes or the cut is recorded.
- By hand: the guide from a clean state with a Developer ID build in `/Applications`; grant, revoke; an update from a test feed.

### Phase 9: gate, docs, release rehearsal
- Scope: `measure.sh`, `perf-gate.sh`, `perf_gate.py`, `docs/perf-results.md`, README (from STORY.md), `docs/ARCHITECTURE.md`, `docs/RELEASING.md`, `release.sh`, text check in CI.
- Done when: the gate exits 0 with every ungranted row passing and granted rows passing or skipped; `release.sh --no-notarize` gives DMG, zip and appcast if key and certificate are usable, else an ad hoc bundle measured and marked; text check clean.
- By hand (lead and user): gate from a session with Full Disk Access and the screen unlocked; full release; tag `v0.1.0`; five files; website session told.

## 11. Risks
1. **Extended attributes in the bulk call.** If clone id or private size do not come back from `getattrlistbulk`, clone handling drops to flags only. The ledger still balances; the "frees at least" figure gets weaker. Decided in phase 2.
2. **Scan scaling.** APFS takes locks per folder tree; eight threads may not be four times one. The 2.0 s budget assumes about three times; if the fixture shows less, the budget row is reviewed with the baseline figure beside it, in writing.
3. **Privacy prompts.** Without Full Disk Access a home scan can raise several macOS prompts in a row. The welcome puts the access step before the first scan to avoid it; it cannot be removed.
4. **Similar photo thresholds.** Distances differ by Vision revision and are not documented as stable. Thresholds are tied to the request revision in code; a new revision fails a test until recalibrated.
5. **Trash behaviour.** Put Back for items trashed by API, and Trash on external or network volumes, vary. The app's own Undo does not depend on Finder; volumes without Trash are refused.
6. **Full Disk Access probe.** The probe paths are conventions, not API. Two paths are tried; a wrong "off" only shows the hint, it never blocks.
7. **Shader compile at launch.** If compiling from source costs too much, precompile in `bundle.sh` (3.4).
8. **Stale tree.** Between scan and trash the disk changes. Every move re-checks the file id; FSEvents narrows the window; the cut version (no FSEvents) still re-checks.
9. **Nobody can grant access overnight.** Home folder rows and the guide are verified by hand; expect fixes after the first manual session, as with CleanerSnap.
10. **Naming in Known space.** Rows name Xcode, iPhone and iPad, which are Apple's. If the user wants even these unnamed on the website, the page says "developer build files and old device backups" (as STORY.md does).
