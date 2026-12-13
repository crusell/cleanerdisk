# Developer space and the drag copy fix

Built on `feat/dev-space` from an analysis of a developer's Mac (494 GB disk, 97% full). Two parts: a bug that could cost tens of gigabytes, and a Developer group in Known space.

## 1. Dragging could copy what was dragged

**Found.** `~/Library/Caches/com.apple.SwiftUI.Drag-<UUID>/` held a full copy of a 41 GB virtual machine folder, made in under a second (an APFS clone: new file ids, the original's dates). It cost nothing while the original was there. A minute later the original was trashed and the Trash emptied, and the copy became 38.5 GB of real space that no app would ever remove.

**Cause.** SwiftUI treats a file URL on a drag as a file to transfer. Its drag source (`TableRow.draggable(URL)`, and equally `.itemProvider { NSItemProvider(object: url as NSURL) }`) can copy the item into that Caches folder and leaves it there. The list rows in `ItemList.swift` used `draggable(URL)`.

**How it was checked.** A small test app (a SwiftUI `Table` beside a drop target, a 6 byte fixture file) took the pasteboard writer SwiftUI makes for a row, put it on the drag pasteboard and called the drop target's `NSDraggingDestination` methods with a stand-in `NSDraggingInfo`. No real mouse drag could be made from the command line.

| Drag source | Runs of 80 s or more | Copy appeared |
|---|---|---|
| `TableRow.draggable(URL)` | 4 | 2 |
| `TableRow.itemProvider { NSItemProvider(object: NSURL) }` | 2 | 1 |
| AppKit `NSURL` pasteboard writer (as the map uses, as Finder sends) | 1 | 0 |
| Item provider with the URL as data only | 3 | 0 |
| Item provider with the path as plain text, or a private type | 2 | 0 |

The copy came 50 to 60 seconds after the row was put on the pasteboard, whichever drop target was used (`dropDestination(for: URL.self)` or `onDrop`), and not on every run. What sets it off was not pinned down, and the runs are few. So: the source side is confirmed as the cause; the drop side was never seen to copy but is changed too, since it is the same SwiftUI file transfer.

**Fix.** No SwiftUI file transfer anywhere in the app (`FileDrops` in `CollectorViews.swift`):
- List rows drag their path as plain text. SwiftUI has no file to copy.
- The collector takes drops with `onDrop` and reads the URL data (or the path text) only; no file is opened.
- The map already dragged through AppKit with an `NSURL` writer and is unchanged.

**Cost.** A list row can no longer be dragged out to Finder (it drops as text). Slices of the map still can. Kept that way until a real drag session can be tested by hand.

**Tests.** `DragCopyTests`: the app sources hold no `draggable(`, `dropDestination(`, `NSItemProvider(object:` or file representation; a row's provider holds plain text only; a drop gives back the same paths and the fixture folder is unchanged.

**Hand check for the user.** Drag a large folder from the list to the collector and from the map to Finder, wait two minutes, and look for a new `~/Library/Caches/com.apple.SwiftUI.Drag-*` folder. There should be none.

**Leftovers.** Known space now lists such folders as "Leftover drag copy" and says the copy may be the only one left. The "App caches" row never takes one along (below).

## 2. The Developer group

Known space has three groups: Apps and macOS, Developer, Claude. Developer rows follow the general rule (shown from 50 MB, largest first, nothing ticked, no total, no clean-all).

### Build folders inside projects
Found anywhere in the scan by folder name plus a project file beside it. One row per folder, so the path says which project.

| Folder | Beside it | Row | Sentence |
|---|---|---|---|
| `target` | `Cargo.toml` | Rust build folder | Build files Cargo makes again when the project is next built. That build takes longer. |
| `.build` | `Package.swift` | Swift package build folder | Build files Swift makes again when the package is next built. That build takes longer. |
| `node_modules` | `package.json` | Node packages | Packages a project downloaded. They come back only when you run the project's install command. |
| `.gradle` | `build.gradle(.kts)`, `settings.gradle(.kts)` | Gradle project cache | Build files Gradle makes again when the project is next built. |
| `DerivedData` | `*.xcodeproj`, `*.xcworkspace`, `Package.swift` | Xcode build files in a project | Build files Xcode makes again when the project is next built. |

How (`Tree.buildFolders` in `KnownSearch.swift`): one walk over the folders already in the tree, comparing interned name offsets; names are decoded only for the siblings of a candidate. No disk reads, no second scan. To leave installed tools and apps alone the walk starts at the home folder when the scan holds it, and never enters hidden folders, packages, other disks or `~/Library`. Nothing is looked for inside a build folder it found. A scan of another folder or disk is walked from its top.

### Fixed places
| Place | Row | Notes |
|---|---|---|
| `~/Library/Developer/CoreSimulator/Devices/*` | Simulator | One row each. The sentence names the device and system from `device.plist` ("The iPhone 17 simulator with iOS 26.2."). When `/Library/Developer/CoreSimulator/Images/images.plist` can be read and does not hold the system: "…which is no longer installed, so it cannot start." |
| `~/Library/Developer/CoreSimulator/Caches` | Simulator caches | |
| DerivedData, Archives, DeviceSupport | as before | moved from Apps and macOS |
| `~/.android/avd/*.avd` | Android emulator device | data is lost |
| `~/Library/Android/sdk/system-images`, `ndk/*` | Android system images, Android NDK version | say what stops working until downloaded again |
| `~/Library/Containers/com.docker.docker/Data/vms` | Docker disk | Explained only, never offered: trashing it loses every image and volume, and removing images does not shrink it. Points to Clean up in Docker's Troubleshoot menu. |
| `~/actions-runner/_work`, `~/actions-runner/*/_work` | GitHub Actions runner work folder | a job running now fails |
| `~/Library/Caches/Sparkle_generate_appcast` | Sparkle appcast cache | |
| `~/Library/Caches/CleanerDiskFixtures` | CleanerDisk test folders | our own |

### Package manager caches
One row each, shown only when present. All come back when the tool next needs them; where the tool has its own clean command the sentence names it as the better way. The app still only moves to the Trash.

| Place | Row | Command named |
|---|---|---|
| `~/Library/Caches/Homebrew` | Homebrew downloads | `brew cleanup` |
| `/opt/homebrew/Cellar/*/*`, `/usr/local/Cellar/*/*`, all but the newest per package | Older Homebrew package version | `brew cleanup`; explained only, never offered (Homebrew's links would be left dangling) |
| `~/.npm/_cacache` | npm cache | `npm cache clean --force` |
| `~/Library/pnpm/store`, `~/.pnpm-store` | pnpm store | `pnpm store prune` |
| `~/Library/Caches/Yarn`, `~/.yarn/berry/cache` | Yarn cache | `yarn cache clean` |
| `~/.bun/install/cache` | Bun cache | `bun pm cache rm` |
| `~/Library/Caches/pip` | pip cache | `pip cache purge` |
| `~/.cache/uv` | uv cache | `uv cache clean` |
| `~/.cargo/registry` | Cargo registry | `cargo cache` (a separate tool: "if you have it") |
| `~/go/pkg/mod` | Go modules | `go clean -modcache` (the files are read-only) |
| `~/.gradle/caches` | Gradle caches | |
| `~/.m2/repository` | Maven repository | does not all come back: holds what you installed there yourself |
| `~/Library/Caches/CocoaPods` | CocoaPods cache | `pod cache clean --all` |
| `~/Library/Caches/org.swift.swiftpm` | Swift package cache | |
| `~/Library/Caches/node-gyp`, `~/.node-gyp` | node-gyp files | |

### Other new rows
- Apps and macOS: "Leftover drag copy" (`~/Library/Caches/com.apple.SwiftUI.Drag-*`), "Browser copies of itself" (`/private/var/folders/*/*/X/*.code_sign_clone`, explained only: the browser removes them when it restarts).
- Claude: "Claude app update files" (`~/Library/Caches/com.anthropic.claudefordesktop.ShipIt`). The existing rows already cover `vm_bundles` and the scratch folders in `/private/tmp/claude-<uid>`.

## 3. Honest sizes
- **Hard links** count once in the scan, so a pnpm store and the projects linked to it are not counted twice.
- **Clones.** The scanner counts a clone it meets later at its private size only, so 25 code-signing clones of a browser show as one app's worth or less, not the 41.7 GB `du` reports. The tree keeps flags, not clone ids, so it cannot say which other file shares the space. `KnownMatch.shared` is the bytes in a row held by files that may share blocks; when that is half the row or more the row adds: "Up to 1.6 GB here may share space with other copies on this disk, so less comes back."
- **A row inside a row.** There is no total, so nesting is not double counting. But "App caches" says apps make them again, which is false for a drag copy inside it. Add to Collector on a row therefore leaves out anything inside it that is a known place that does not come back, and offers the rest of its contents. The drag copy is collected from its own row only.

## 4. Left out on purpose
- One row per kind with the folders as children ("Rust build folders, 56 GB"): shorter, but every row would need several nodes. One row per folder fits the existing model, Show in Map and the badges.
- Gradle `build` and other generic names (`dist`, `out`, `build`): too easy to be the user's own folder.
- `~/Library/Android/sdk/emulator` and other tools themselves: programs, not caches.
- Running `xcrun simctl`, `brew`, `docker` or any other tool: the app runs one subprocess (`tmutil`) and stays that way. The sentences name the command instead.
- Checking that a `target` folder really is Cargo's (`CACHEDIR.TAG`): the project file beside it is the test.
- Clone ids in the tree (8 bytes a node) to say exactly what a row frees.

## 5. Tests and screenshots
- `DiskCoreTests/DevSpaceTests`: build folders need their project file; hidden folders, apps, `~/Library` and other users are not searched; every fixed place and cache; older Homebrew versions only; clone bytes; simulator sentences.
- `CleanerDiskTests`: three sections; the caches row leaves a drag copy out; the Docker disk is not offered; simulator sentence from a `device.plist` in a temporary folder; `DragCopyTests`.
- Screenshots in `docs/phases/dev-space/`, from a fixture home (`CFFIXED_USER_HOME=/private/tmp/CleanerDiskHome-devspace`), as in phase 5.
