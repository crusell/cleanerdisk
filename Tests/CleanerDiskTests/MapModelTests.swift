import AppKit
import DiskCore
import Foundation
import Testing
@testable import DiskApp

/// root/
///   Movies/ (a.mov 600, b.mov 200)
///     Old/ (c.mov 100)
///   Music/ (d.mp3 50, cloud.m4a in the cloud)
///   notes.txt 40
///   Locked/ (not read)
func sampleStore() -> TreeStore {
    let tree = Tree(rootName: "/Volumes/Sample")
    var top = DirBatch(parent: 0)
    top.append(name: "Movies", flags: .folder)
    top.append(name: "Music", flags: .folder)
    top.append(name: "notes.txt", flags: [], allocated: 40, logical: 30)
    top.append(name: "Locked", flags: [.folder, .notRead])
    tree.append(top)  // Movies 1, Music 2, notes 3, Locked 4
    var movies = DirBatch(parent: 1)
    movies.append(name: "a.mov", flags: [], allocated: 600, logical: 600)
    movies.append(name: "b.mov", flags: [], allocated: 200, logical: 200)
    movies.append(name: "Old", flags: .folder)
    tree.append(movies)  // a 5, b 6, Old 7
    var music = DirBatch(parent: 2)
    music.append(name: "d.mp3", flags: [], allocated: 50, logical: 50)
    music.append(name: "cloud.m4a", flags: .dataless, allocated: 0, logical: 9_000)
    tree.append(music)  // d 8, cloud 9
    var old = DirBatch(parent: 7)
    old.append(name: "c.mov", flags: [], allocated: 100, logical: 100)
    tree.append(old)  // c 10
    return TreeStore(tree: tree)
}

func sampleMap() async -> MapModel {
    let map = MapModel(store: sampleStore(), root: "/Volumes/Sample", title: "Sample", isVolume: false, scanner: nil)
    map.radius = 300
    await map.settled()
    return map
}

@MainActor @Suite struct MapModelTests {
    @Test func firstSnapshotListsTheRootLargestFirst() async {
        let map = await sampleMap()
        #expect(map.snapshot?.rows.map(\.name) == ["Movies", "Music", "notes.txt", "Locked"])
        #expect(map.snapshot?.focusSize == 990)
        #expect(map.snapshot.map { $0.breadcrumb.map(map.displayName) } == ["Sample"])
    }

    @Test func navigationKeepsHistory() async {
        let map = await sampleMap()
        map.open(1)
        await map.settled()
        #expect(map.focus == 1 && map.snapshot?.focus == 1)
        map.open(7)
        await map.settled()
        #expect(map.snapshot.map { $0.breadcrumb.map(map.displayName) } == ["Sample", "Movies", "Old"])
        map.back()
        await map.settled()
        #expect(map.focus == 1)
        #expect(map.forwardStack == [7])
        map.forward()
        await map.settled()
        #expect(map.focus == 7)
        map.up()
        await map.settled()
        // Going up selects the folder that was the centre.
        #expect(map.focus == 1 && map.selection == [7])
        #expect(map.forwardStack.isEmpty)
        map.up()
        await map.settled()
        #expect(map.focus == 0 && !map.canGoUp)
        map.up()
        #expect(map.focus == 0)
    }

    @Test func openingTheCentreAgainChangesNothing() async {
        let map = await sampleMap()
        map.open(0)
        #expect(map.backStack.isEmpty)
    }

    @Test func notReadFolderIsTheFocusFlag() async {
        let map = await sampleMap()
        await map.openChild(named: "Locked")
        #expect(map.focusFlags.contains(.notRead))
        #expect(map.snapshot?.childCount == 0)
    }

    @Test func cloudFilesAreNeverQuickLooked() async {
        let map = await sampleMap()
        await map.openChild(named: "Music")
        #expect(!map.canQuickLook([9]))
        #expect(!map.canQuickLook([123]))  // not in the snapshot: not known, so not shown
        #expect(map.canQuickLook([8]))
        #expect(map.canQuickLook([8, 9]))
        #expect(await map.store.cloudBytes() == 9_000)
        // Not counted in what is on this Mac.
        #expect(map.snapshot?.focusSize == 50)
    }

    @Test func activateOpensFolders() async {
        let map = await sampleMap()
        map.activate(1)
        #expect(map.focus == 1)
    }

    @Test func ledgerPartsAddUpToCapacity() {
        let figures = VolumeFigures(capacity: 1000, available: 300, availableForImportantUsage: 350, used: 500)
        for found: UInt64 in [0, 100, 500, 900] {
            for isVolume in [true, false] {
                let parts = LedgerPart.parts(figures: figures, found: found, isVolume: isVolume)
                #expect(parts.reduce(0) { $0 + $1.bytes } == 1000)
                #expect(parts.last?.kind == .free && parts.last?.bytes == 300)
            }
        }
        let folder = LedgerPart.parts(figures: figures, found: 100, isVolume: false)
        #expect(folder.map(\.kind) == [.found, .elsewhere, .free])
        #expect(folder[1].bytes == 600)
    }
}

@MainActor @Suite struct SunburstTests {
    let geometry = SunburstGeometry(radius: 300)

    @Test func zoomInStartsInsideTheClickedSlice() async {
        let store = sampleStore()
        let root = await store.snapshot(focus: 0, geometry: geometry)
        let movies = await store.snapshot(focus: 1, geometry: geometry)
        #expect(Transition.kind(from: root, to: movies, reduceMotion: false) == .zoomIn)
        #expect(Transition.kind(from: movies, to: root, reduceMotion: false) == .zoomOut)
        #expect(Transition.kind(from: root, to: movies, reduceMotion: true) == .fade)
        #expect(Transition.kind(from: root, to: root, reduceMotion: false) == .none)

        let slice = root.arcs.first { $0.id == 1 }!
        let instances = Transition.instances(from: root, to: movies, kind: .zoomIn) { _ in .one }
        #expect(instances.count == root.arcs.count + movies.arcs.count)
        for new in instances.suffix(movies.arcs.count) {
            #expect(new.from.x >= Float(slice.start) - 1e-4 && new.from.y <= Float(slice.end) + 1e-4)
            #expect(new.from.z >= 1)  // starts outside the old ring of Movies
        }
        // Ends exactly where the new snapshot puts them; the old slices fade out.
        #expect(zip(instances.suffix(movies.arcs.count), movies.arcs).allSatisfy { $0.to == Transition.geometry($1) })
        #expect(instances.prefix(root.arcs.count).allSatisfy { $0.alpha == [1, 0] && $0.index == ArcInstance.none })
    }

    @Test func zoomOutShrinksTheOldMapIntoItsSlice() async {
        let store = sampleStore()
        let root = await store.snapshot(focus: 0, geometry: geometry)
        let movies = await store.snapshot(focus: 1, geometry: geometry)
        let slice = root.arcs.first { $0.id == 1 }!
        let instances = Transition.instances(from: movies, to: root, kind: .zoomOut) { _ in .one }
        for old in instances.prefix(movies.arcs.count) {
            #expect(old.to.x >= Float(slice.start) - 1e-4 && old.to.y <= Float(slice.end) + 1e-4)
        }
    }

    @Test func accessibilityChildrenMatchTheFirstRing() async {
        let map = await sampleMap()
        let view = SunburstView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        view.model = map
        view.update(snapshot: map.snapshot, selection: [])
        let snapshot = try! #require(map.snapshot)
        let ring = Array(snapshot.arcs(ring: 1))
        let children = view.accessibilityChildren() as? [SliceElement] ?? []
        #expect(view.accessibilityLabel() == "Disk map of Sample")
        #expect(children.count == ring.count)
        #expect(children.map { $0.accessibilityLabel() } == [
            "Movies, folder, \(Format.bytes(900)), 91 per cent, 1 of 3",
            "Music, folder, \(Format.bytes(50)), 5 per cent, 2 of 3",
            "notes.txt, file, \(Format.bytes(40)), 4 per cent, 3 of 3",
        ])
        #expect(children.allSatisfy { $0.accessibilityRole() == .button && $0.index < ring.count })
        // Pressing a folder slice goes into it.
        _ = children.first?.accessibilityPerformPress()
        #expect(map.focus == 1)
    }

    @Test func arrowKeysWalkTheRing() async {
        let map = await sampleMap()
        let view = SunburstView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        view.model = map
        view.update(snapshot: map.snapshot, selection: [])
        func press(_ key: Int) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                         context: nil, characters: String(UnicodeScalar(key)!),
                                         charactersIgnoringModifiers: String(UnicodeScalar(key)!), isARepeat: false,
                                         keyCode: 0)!
            view.keyDown(with: event)
        }
        press(NSRightArrowFunctionKey)
        #expect(map.selection == [1])  // nothing selected: the first slice
        press(NSRightArrowFunctionKey)
        #expect(map.selection == [2])
        press(NSLeftArrowFunctionKey)
        press(NSLeftArrowFunctionKey)
        #expect(map.selection == [3])  // wraps round
        press(NSLeftArrowFunctionKey)
        press(NSDownArrowFunctionKey)
        #expect(map.focus == 2)
    }

    @Test func coloursGetLighterOutwardAndGreyForSmallerItems() async {
        let snapshot = await sampleStore().snapshot(focus: 0, geometry: SunburstGeometry(radius: 2000))
        let movies = snapshot.arcs.first { $0.id == 1 }!, old = snapshot.arcs.first { $0.id == 7 }!
        #expect(old.ring == 2 && old.colour == movies.colour)
        let inner: Float = Palette.colour(for: movies, dark: false).sum()
        let outer: Float = Palette.colour(for: old, dark: false).sum()
        #expect(outer > inner)
        var smaller = movies
        smaller.colour = Arc.grey
        let grey = Palette.colour(for: smaller, dark: true)
        #expect(grey.x == grey.y)
        #expect(grey.y == grey.z)
    }
}

@Suite struct CloudPolicyTests {
    /// The app sets the process-wide policy before anything else runs (PLAN 4.7).
    @Test func appSetsThePolicyAtLaunch() throws {
        // The app is built next to the test bundle (…/debug/CleanerDiskPackageTests.xctest/Contents/MacOS/…).
        var info = Dl_info()
        try #require(dladdr(#dsohandle, &info) != 0)
        var folder = URL(fileURLWithPath: String(cString: info.dli_fname))
        while folder.pathExtension != "xctest", folder.path != "/" { folder.deleteLastPathComponent() }
        let process = Process()
        process.executableURL = folder.deletingLastPathComponent().appendingPathComponent("CleanerDisk")
        process.arguments = ["--bench-cloud-policy"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(output.contains("\"applied\":true"))
        #expect(process.terminationStatus == 0)
    }
}
