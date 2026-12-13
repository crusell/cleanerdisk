# CleanerDisk: the story

Rules for all of this text: UK English, sentence case, short and plain. No hype, no em dashes, no "not X but Y", no slogans in threes, no other app or product named, no numbers that were not measured. Places marked [after release] are filled with real figures then, or the sentence is dropped.

## The one idea: it adds up

A disk has a fixed size, so an honest account of it must sum to that size. CleanerDisk shows a bar as long as the whole disk and names every part of it: the files it found, what it could not read, what macOS keeps, what is free. Nothing is left over and nothing is hidden in a rounding. The same thinking runs through the rest: sizes are what a file really occupies, a file with two names is counted once, and space is called free only when it is.

Everything user-facing leans on this: the welcome, the ledger bar in the app, and a website page that accounts for its own bytes.

## (a) In-app welcome: four screens

Window 560 × 420. Each screen: a drawn illustration (SwiftUI shapes, no images) above a heading, a short text, and the buttons. Back is available from screen 2. Page dots at the bottom.

### Screen 1
Illustration: a ring of slices that draws itself once, largest slice first.

**Where did the space go?**

CleanerDisk reads a disk and draws it as a ring. The biggest things get the biggest slices. Click a slice to go inside it.

Button: Continue

### Screen 2
Illustration: the ledger bar filling in, segment by segment, each with its label, ending exactly at the right edge.

**It adds up**

Above the map is a bar as long as the whole disk. Every part of it has a name: the files that were found, what could not be read, what macOS keeps for itself, and what is free. The parts always add up to the size of the disk. If something is missing from the map, the bar tells you how much.

Button: Continue

### Screen 3
Illustration: the ring with a few striped slices; when access is granted the stripes fill with colour.

**Let it read the whole disk**

macOS protects some folders, such as Mail and Messages. Without Full Disk Access they are skipped and shown as not read. CleanerDisk reads names and sizes. It opens files only when you ask it to look for copies, and nothing about your files leaves the Mac.

Status line (live): Full Disk Access is off · Full Disk Access is on

Buttons: Open System Settings · Continue without it
After pressing Open System Settings, a line appears: Turn on CleanerDisk in the list, then come back here.
When granted and macOS has not asked to reopen: button Quit and reopen.

### Screen 4
Illustration: a slice dragged from the ring into a tray at the bottom; the tray shows a size.

**Nothing is deleted here**

Drag what you do not need to the collector at the bottom of the window. When you are ready, CleanerDisk moves it to the Trash and tells you how much that was. You can put it all back. The space is yours again when you empty the Trash.

Button: Choose a disk

### Other fixed strings (same voice)
- Start screen hint without access: Some folders will be skipped. Allow full access…
- Collector, empty: Drag things here to collect them
- Confirm sheet: These go to the Trash. Nothing is erased until you empty it.
- After moving: Moved 12.4 GB to the Trash. The space is free once the Trash is emptied.
- Refused drag: macOS needs this, so it stays. · This is inside your Photos library, which Photos looks after. · This disk has no Trash, so CleanerDisk will not remove things from it.
- Purgeable popover: macOS keeps some things it can fetch or make again, such as files that are also in iCloud. It removes them by itself when space is needed, so this space counts as used until then.
- Snapshots popover: Time Machine keeps recent snapshots on this disk so you can go back a few hours. macOS removes them by itself, usually within a day or when space is needed.
- Duplicates, before searching: To find copies, CleanerDisk has to read the files. It does that on this Mac and only when you press Find.
- Similar photos, scope note: Similar photos can also look in your Photos library, through Photos itself and only from previews already on the Mac. Photos you remove go to Recently Deleted in Photos.

## (b) README intro

```markdown
<p align="center"><img src="design/icon/logo@2x.png" width="160" alt="CleanerDisk icon"></p>

# CleanerDisk

**See what fills your disk, and decide what can go.**
A small app for macOS 26 and later. It draws a disk as a ring you can click into, finds copies of files and photos that look alike, and moves what you choose to the Trash.

It adds up: a bar as long as the disk names every part of it, including what could not be read and what macOS keeps for itself. Nothing is deleted by the app. Things go to the Trash, and you can put them back.

**[⬇ Download CleanerDisk for macOS](https://github.com/crusell/cleanerdisk/releases/latest/download/CleanerDisk.dmg)** · notarised, universal, macOS 26+ · [cleanerapps.dev/disk](https://cleanerapps.dev/disk/) · [Buy me a coffee](https://buymeacoffee.com/crusell)
```

README sections after the intro, in this order: The map · The bar that adds up · Known space · Copies and similar photos · The collector and the Trash · Shortcuts · Full Disk Access (what works without it) · Privacy · Left out on purpose · Honest limits · Build from source.

## (c) Website page draft: cleanerapps.dev/disk/

Title: CleanerDisk: see what fills your disk
Description: A disk map, a duplicate finder and a collector that uses the Trash. Free, open source, for macOS 26 and later.

Page idea, followed through: **the page accounts for itself.** At the top, where a hero would be, sits a ring drawn in SVG: this page as a disk map, one slice per file it loads (the HTML, the stylesheet, the font, the icon, the script), sized by real bytes. Under it a bar as wide as the column, the same slices in a row, ending in a total that equals the page weight. Hovering or focusing a slice names the file and its size. Clicking the ring's largest slice "goes inside" it as the app would (for the font: its glyph ranges, or simply a second ring of the HTML's sections by bytes). The figures are written by hand from the built files and must be re-measured whenever the page changes; a line under the bar says "Measured on [date]". Works without JavaScript as a static ring with a table beside it. No screenshots presented as real; the ring is a drawing and says what it is.

Copy:

---

# CleanerDisk

See what fills your disk, and decide what can go.

[Download for macOS] [size] MB · macOS 26 or later · free and open source

*Caption under the ring:* This is a map of the page you are reading. Each slice is a file your browser fetched, sized by its bytes. CleanerDisk draws your disk the same way.

## It adds up

A disk has a fixed size, so an honest account of it has to reach that size. Above the map, CleanerDisk shows a bar as long as the whole disk. Each part has a name: the files it found, the folders it could not read, what macOS and other volumes use, and what is free. The parts sum to the disk. When something is not in the map, the bar says how much, and why.

Sizes are what a file takes up on the disk. A file with two names is counted once. Files that are only in iCloud are shown as taking no space, because they take none.

*Under the page's own bar:* The same bar for this page: [n] KB in [n] files. Measured on [date].

## The map

The disk is drawn as a ring. The centre is the folder you are in, and each ring further out is one level deeper. Bigger things get bigger slices. Point at a slice to see what it is. Click it to go inside. A list beside the map shows the same folder sorted by size, and works fully with VoiceOver and the keyboard.

Press Space to look at anything with Quick Look, or show it in Finder, before you decide.

## Known space

Some folders have names that explain nothing. CleanerDisk knows a short list of them and says in a sentence what each one is and whether it comes back by itself: caches, logs, developer build files, old device backups, the Trash. It lists them with their sizes. It does not tick them for you, and it has no button that cleans.

It also explains two things macOS does on its own: space it can free when needed, and the recent snapshots Time Machine keeps on the disk.

## Copies and similar photos

CleanerDisk finds files that are exact copies of each other. It compares sizes first, then small parts of the files, and reads whole files only when it must.

It also finds photos that look alike: a burst of the same moment, or one picture saved again at another size. This runs on the Mac. In each group it suggests one to keep and tells you the rule it used, such as the oldest copy or the photo with the most pixels. You can pick another. One copy in a group always stays.

Similar photos can also look in your Photos library, through Photos itself and only from previews already on the Mac. Photos you remove go to Recently Deleted in Photos.

## Nothing is deleted here

Drag what you do not need to the collector at the bottom of the window. It keeps count. When you are ready, CleanerDisk shows the list once more and moves it to the Trash. You can undo that, or put things back from the Trash yourself.

Space in the Trash is still used space, and CleanerDisk says so. It becomes free when you empty the Trash, which is yours to do.

Some things cannot be collected at all: what macOS needs to run, the inside of a Photos library, Time Machine backups, and anything on a disk that has no Trash.

## Full Disk Access

macOS protects some folders, such as Mail and Messages. CleanerDisk works without access to them: it scans what it may read, shows the rest as not read, and the bar still adds up. A short guide in the app shows how to allow full access if you want the whole picture.

## Yours stays yours

CleanerDisk reads names and sizes. It opens files only when you ask it to find copies. Nothing about your files leaves the Mac. The only time it uses the network is to check for a new version. No account, no tracking.

## Shortcuts

| Keys | Action |
|---|---|
| ← → | Move around the ring |
| ↓ or Return | Go into a folder |
| ↑ or Escape | Go up |
| Space | Quick Look |
| ⇧⌘R | Show in Finder |
| ⌘⌫ | Add to the collector |
| ⇧⌘⌫ | Move the collector to the Trash |
| ⌘Z | Undo the move |
| ⌘R | Scan again |
| ⌘1 ⌘2 ⌘3 | Map, Known space, Duplicates |

## Left out on purpose

- Cleaning by itself, on a schedule or with one button. You decide each time.
- Lists of "junk" and warnings about your Mac. The map shows facts.
- Erasing files for good, and emptying the Trash. The Trash is your way back.
- Asking for an administrator password.
- Anything that runs when the app is closed.
- Saved scans and history. Scanning again is quick enough. [keep the second sentence only if the measured scan time supports it]
- Uninstalling apps, managing startup items, memory tools. Other jobs.

## Honest limits

- Not sandboxed: an app that reads a whole disk cannot be. It is notarised by Apple and the source is open.
- Without Full Disk Access some folders are not read, and macOS may ask about Desktop, Documents and Downloads one by one.
- Files that share storage on the disk (copies macOS made without using more space) free less than their size when removed. CleanerDisk says "at least" for those.
- Similar photos is a judgement. Look before you collect.
- Network disks are slow to read.
- Time Machine snapshots are explained and listed; CleanerDisk does not remove them.

## The details

Version [x.y.z] · [size] MB download · macOS 26 or later · universal · MIT licence · updates itself through signed updates
Source: github.com/crusell/cleanerdisk

---

Facts list for the website session (fill at release): version, date, DMG size in decimal MB, release notes one sentence each, measured scan figures only if the perf gate ran with access on the release build, and whether snapshot removal and Finder's Put Back made it in. `releases.json` entry: `{"page":"disk","name":"CleanerDisk","repo":"cleanerdisk","size":"X.X MB","releases":[…]}`. The start page is built for four apps; adding a fifth is the website session's design change to take to Cristoffer.

## (d) Icon concept

Fifth vivid glass tile, drawn by `design/icon/render.swift` copied from CleanerSnap's and changed only in colours and glyph (same squircle 824 in 1024, radius 185.4, drop shadow, top-left glow, bottom shade, rim light, 64-unit white strokes, one glass pane, one glossy accent). Family rule: a flat colour field, a white drawing, and one live object in a contrasting colour.

- **Field: teal.** Flat value for the website `#0A7C86` (contrast with white about 4.9:1, passes AA). Icon body gradient, top left to bottom right: `#0FA3A3`, `#0A7C86`, `#075E73`. Shadow fill `#064A5A`, bottom shade `#03303C`. Taken fields are blue `#2b62f3`, coral `#f2503b`, green `#10a562`, violet `#6f1dcb`; teal sits apart from both the blue and the green.
- **White drawing: the ring.** A thick white ring (outer radius about 290, stroke 64) centred slightly low, with a gap of about 70 degrees at the upper right where a slice has been taken out. A small white dot or short inner arc at the centre hints at a second level without adding detail.
- **Live object: the slice, in orange.** One ring segment that fits the gap exactly, lifted out along its radius by about 60 units and turned a few degrees, in glossy orange (`#FF8A1F`, gradient `#FFB04A` to `#FF7A1A`, same specular highlight and rim as the siblings' accents). It is the thing you found and are about to move. Accents already used: red, blue, purple, yellow, ink.
- **Glass pane:** a soft rounded tray shape low in the tile, behind the ring's lower edge: the collector.
- At 16 and 32 px: ring with gap and the orange slice only, bolder stroke, no pane.
- Outputs: `AppIcon.icns`, `preview.png`, `logo.png`, `logo@2x.png`, plus a 512 px PNG for the website session. Read `preview.png` after rendering and compare with the four sibling previews.

Why it fits the idea: the slice fits its gap exactly. Take it out and the ring is visibly short by that much. The picture adds up.
