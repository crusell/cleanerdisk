<p align="center"><img src="design/icon/logo@2x.png" width="160" alt="CleanerDisk icon"></p>

# CleanerDisk

**See what fills your disk, and decide what can go.**
A small native app for macOS 26 and later. It draws a disk as a ring you can click into, finds copies of files and photos that look alike, and moves what you choose to the Trash.

It adds up: a bar as long as the disk names every part of it, including what could not be read and what macOS keeps for itself. Nothing is deleted by the app. Things go to the Trash, and you can put them back.

> **Status:** in development. The first version is being built; there is no download yet. · [cleanerapps.dev](https://cleanerapps.dev/) · [Buy me a coffee](https://buymeacoffee.com/crusell)

## The map
The disk is drawn as a ring. The centre is the folder you are in, and each ring further out is one level deeper. Point at a slice to see what it is, click to go inside. A list beside the map shows the same folder sorted by size and works fully with VoiceOver and the keyboard. Press Space for Quick Look, or show anything in Finder, before you decide.

## The bar that adds up
Above the map, a bar as long as the whole disk: the files found, the folders that could not be read, what macOS and other volumes use, and what is free. The parts sum to the disk. Sizes are what a file takes up on the disk. A file with two names is counted once.

## Known space
Some folders have names that explain nothing. CleanerDisk knows a short list and says in a sentence what each one is and whether it comes back by itself: caches, logs, Xcode build files, old device backups, the Trash, and the scratch files, transcripts, old versions and worktrees that Claude Code and the Claude app leave behind. It lists them with sizes. It never ticks them for you and has no button that cleans.

It also explains purgeable space and the local snapshots Time Machine keeps on the disk.

## Copies and similar photos
Exact copies: sizes first, then small parts of the files, whole files only when needed. Similar photos (bursts, the same picture saved again at another size) are found on the Mac with Apple's Vision framework. Each group suggests one to keep and says the rule it used; one copy always stays. The Photos library is not searched.

## Physical files only
CleanerDisk never makes anything download from iCloud Drive, OneDrive, Dropbox, Google Drive, ownCloud, Nextcloud or any other sync service. Files that live only in the cloud are shown by their size from metadata, are never opened, and do not count as space on the Mac. Copy and photo searches skip synced folders. Moving something from a synced folder to the Trash warns first that it also leaves your other devices.

## The collector and the Trash
Drag what you do not need to the collector. When you are ready, CleanerDisk shows the list once more and moves it to the Trash, with Undo. Space in the Trash is still used until you empty it, which is yours to do. What macOS needs to run, the inside of a Photos library and Time Machine backups cannot be collected.

## Full Disk Access
Optional. Without it, CleanerDisk scans what it may read, shows the rest as not read, and the bar still adds up. A short guide in the app shows how to allow it.

## Privacy
Names and sizes are read; files are opened only to find copies. Nothing about your files leaves the Mac. The network is used only to check for updates. No account, no tracking.

## Left out on purpose
Cleaning by itself or with one button. "Junk" lists and warnings. Erasing files for good or emptying the Trash. Administrator passwords. Anything running while the app is closed. Uninstalling apps, startup items, memory tools.

## Honest limits
- Not sandboxed: an app that reads a whole disk cannot be. It will be notarised by Apple and the source is open.
- Without Full Disk Access, some folders are not read and macOS may ask about Desktop, Documents and Downloads.
- Files that share storage (APFS clones) free less than their size; CleanerDisk says "at least".
- Similar photos is a judgement. Look before you collect.

## Build from source
Requires macOS 26 and Xcode 26 or later.
```bash
swift build
swift test
scripts/bundle.sh
```

## Licence
MIT. See [LICENSE](LICENSE).
