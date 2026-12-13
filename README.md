<p align="center"><img src="design/icon/logo@2x.png" width="160" alt="CleanerDisk icon"></p>

<p align="center">
  <a href="https://github.com/crusell/cleanerdisk/releases/latest"><img src="https://img.shields.io/github/v/release/crusell/cleanerdisk?label=release&color=0A7C86" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/status-beta-orange" alt="Beta">
  <img src="https://img.shields.io/badge/macOS-26%2B-0A7C86?logo=apple" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555" alt="Universal">
  <a href="https://github.com/crusell/cleanerdisk/actions/workflows/ci.yml"><img src="https://github.com/crusell/cleanerdisk/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="https://github.com/crusell/cleanerdisk/releases"><img src="https://img.shields.io/github/downloads/crusell/cleanerdisk/total?color=555" alt="Downloads"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/crusell/cleanerdisk?color=555" alt="MIT licence"></a>
</p>

# CleanerDisk

**See what fills your disk, and decide what can go.**
A small native app for macOS 26 and later. It draws a disk as a ring you can click into, finds copies of files and photos that look alike, and moves what you choose to the Trash.

It adds up: a bar as long as the disk names every part of it, including what could not be read and what macOS keeps for itself. Nothing is deleted by the app. Things go to the Trash, and you can put them back.

> **Status:** beta. Version 0.1.0 works, but has had little use outside its maker's Macs yet. · **[Download CleanerDisk (DMG, 5.4 MB)](https://github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg)** · [cleanerapps.dev/disk](https://cleanerapps.dev/disk/) · [Buy me a coffee](https://buymeacoffee.com/crusell)

## Install
[Download the DMG](https://github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg), open it and drag CleanerDisk to Applications. It needs macOS 26 or later and runs on Apple silicon and Intel Macs. It is signed and notarised by Apple. While it runs, it checks for a new version and asks before installing one.

This is a beta. If something looks wrong, [open an issue](https://github.com/crusell/cleanerdisk/issues).

## The map
The disk is drawn as a ring. The centre is the folder you are in, and each ring further out is one level deeper. Point at a slice to see what it is, click to go inside. A list beside the map shows the same folder sorted by size and works fully with VoiceOver and the keyboard. Press Space for Quick Look, or show anything in Finder, before you decide.

## The bar that adds up
Above the map, a bar as long as the whole disk: the files found, the folders that could not be read, what macOS and other volumes use, and what is free. The parts sum to the disk. Sizes are what a file takes up on the disk. A file with two names is counted once.

## Known space
Some folders have names that explain nothing. CleanerDisk knows a short list and says in a sentence what each one is and whether it comes back by itself: caches, logs, old device backups, downloads older than a year, the Trash. It lists them with sizes. It never ticks them for you and has no button that cleans.

A Developer group finds what building software leaves behind: build folders inside your projects (Rust `target`, Swift `.build`, `node_modules`, Gradle, Xcode), found by their name and the project file beside them; Xcode build files and archives; each simulator with its name and system, and whether that system is still installed; Android emulator devices and system images; the Docker disk; GitHub Actions runner work folders; and the caches of Homebrew, npm, pnpm, Yarn, Bun, pip, uv, Cargo, Go, Gradle, Maven, CocoaPods and Swift packages. Where a tool has its own clean command, the row names it as the better way. Some rows only explain and are never offered, such as the Docker disk.

Sizes stay honest: files that share their space with a copy elsewhere (clones) are counted once, and a row that is mostly such files says that less will come back.

A Claude group lists the scratch files, background task output, session history, checkpoints, old versions, virtual machine images and worktrees that Claude Code and the Claude app leave behind, shown only when they exist. While Claude runs, each row says to quit it first.

For a folder it does not know, right-click and choose What is this? Apple Intelligence makes a guess on the Mac from the folder's path and the names inside it, and the answer is labelled as a guess. The option is hidden when Apple Intelligence is not available.

The bar also explains purgeable space and the local snapshots Time Machine keeps on the disk. Snapshots are explained, not removed.

## Copies and similar photos
Nothing is read until you press Find. Exact copies: sizes first, then small parts of the files, whole files only when needed. Similar photos (bursts, the same picture saved again at another size) are found on the Mac with Apple's Vision framework. Each group suggests one to keep and says the rule it used; you can pick another, and one copy always stays. `~/Library`, hidden folders and the inside of packages are skipped.

Similar photos can look in folders or in your Photos library. The Photos library is read through Photos itself, never by opening the files inside it, and only from previews already on the Mac; photos that are only in iCloud are counted and left out. Access is asked for the first time you choose the Photos library. Favourites and photos in shared albums are always kept. Photos from the library go to Photos' Recently Deleted, after a confirmation from macOS.

## Physical files only
CleanerDisk never makes anything download from iCloud Drive, OneDrive, Dropbox, Google Drive, ownCloud, Nextcloud or any other sync service. Files that live only in the cloud are shown by their size from metadata, are never opened, and do not count as space on the Mac. Copy and photo searches skip synced folders. Moving something from a synced folder to the Trash warns first that it also leaves your other devices.

## The collector and the Trash
Drag what you do not need to the collector. When you are ready, CleanerDisk shows the list once more and moves it to the Trash, with Undo. Space in the Trash is still used until you empty it, which is yours to do. What macOS needs to run, the inside of a Photos library and Time Machine backups cannot be collected.

## Shortcuts
| Keys | Action |
|---|---|
| ← → | Previous or next slice in the ring (list: ↑ ↓) |
| ↓ or Return | Go into the selected folder |
| ↑ or Escape | Up one level |
| ⌘↑ | Enclosing folder |
| ⌘[ ⌘] | Back, forward |
| Space | Quick Look |
| ⇧⌘R | Reveal in Finder |
| ⌥⌘C | Copy path |
| ⌘⌫ | Add the selection to the collector |
| ⇧⌘⌫ | Move the collector to the Trash… |
| ⌘Z | Undo the move to the Trash |
| ⌘O | Choose a folder |
| ⌘R | Scan again |
| ⌘. | Stop a scan or a duplicate search |
| ⌘1 ⌘2 ⌘3 | Map, Known space, Duplicates |
| ⌃⌘S | Show or hide the list |
| ⌘, | Settings |

## Full Disk Access
Optional. Without it, CleanerDisk scans what it may read, shows the rest as not read, and the bar still adds up. A short guide in the app shows how to allow it.

## Privacy
Names and sizes are read; files are opened only to find copies, after you press Find. Nothing about your files leaves the Mac, and What is this? runs on the Mac too. The network is used only to check for updates. No account, no tracking.

## Left out on purpose
Cleaning by itself or with one button. "Junk" lists and warnings. Erasing files for good or emptying the Trash. Administrator passwords. Anything running while the app is closed. Uninstalling apps, startup items, memory tools.

## Honest limits
- Not sandboxed: an app that reads a whole disk cannot be. It will be notarised by Apple and the source is open.
- Without Full Disk Access, some folders are not read and macOS may ask about Desktop, Documents and Downloads.
- Files that share storage (APFS clones) free less than their size; CleanerDisk says "at least".
- Similar photos is a judgement. Look before you collect.
- Photos library groups show no space figure: Photos does not say how big a photo is without reading it.
- Time Machine snapshots are explained, not removed.
- Network disks are slow to read.

## Build from source
Requires macOS 26 and Xcode 26 or later.
```bash
swift build
swift test
scripts/bundle.sh
```

## Licence
MIT. See [LICENSE](LICENSE).
