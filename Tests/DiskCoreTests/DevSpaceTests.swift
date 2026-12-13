import DiskCore
import Foundation
import Testing

/// A tree from file paths below `root`; folders are made on the way. A size of 0 with a name ending in "/" is an
/// empty folder. `flags` are for the files named.
private func tree(root: String, _ files: [String: UInt64], flags: [String: NodeFlags] = [:]) -> Tree {
    final class Folder { var folders: [String: Folder] = [:]; var files: [(String, UInt64, NodeFlags)] = [] }
    let top = Folder()
    for (path, size) in files.sorted(by: { $0.key < $1.key }) {
        var folder = top
        let parts = path.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            if folder.folders[part] == nil { folder.folders[part] = Folder() }
            folder = folder.folders[part]!
        }
        folder.files.append((parts.last!, size, flags[path] ?? []))
    }
    let tree = Tree(rootName: root)
    var queue: [(NodeID, Folder)] = [(0, top)]
    while !queue.isEmpty {
        let (id, folder) = queue.removeFirst()
        var batch = DirBatch(parent: id)
        let names = folder.folders.keys.sorted()
        names.forEach { batch.append(name: $0, flags: $0.hasSuffix(".app") ? [.folder, .package] : .folder) }
        folder.files.forEach { batch.append(name: $0.0, flags: $0.2, allocated: $0.1) }
        let range = tree.append(batch)
        for (offset, name) in names.enumerated() { queue.append((range.lowerBound + NodeID(offset), folder.folders[name]!)) }
    }
    return tree
}

/// docs/phases/dev-space.md: the Developer group.
@Suite struct DevSpaceTests {
    let context = HomeContext(home: "/Users/anna", uid: 501, tmpDir: "/private/var/folders/xy/T")

    func rows(_ files: [String: UInt64], root: String = "/Users/anna", flags: [String: NodeFlags] = [:]) -> [KnownMatch] {
        tree(root: root, files, flags: flags).knownPlaces(rootPath: root, context: context, minimumSize: 0)
    }

    func paths(_ rows: [KnownMatch], _ id: String) -> [String] { rows.filter { $0.place.id == id }.map(\.path).sorted() }

    @Test func buildFoldersNeedTheirProjectFile() {
        let found = rows([
            "Code/ftak/Cargo.toml": 1, "Code/ftak/target/debug/a.o": 900,
            "Code/ftak/fuzz/Cargo.toml": 1, "Code/ftak/fuzz/target/x": 50,
            "Code/app/src-tauri/Cargo.toml": 1, "Code/app/src-tauri/target/x": 70,
            "Code/app/package.json": 1, "Code/app/node_modules/react/index.js": 30,
            // Inside a build folder nothing more is looked for.
            "Code/app/node_modules/react/package.json": 1, "Code/app/node_modules/react/node_modules/x.js": 5,
            "Code/disk/Package.swift": 1, "Code/disk/.build/debug/x": 40,
            "Code/ios/App.xcodeproj/project.pbxproj": 1, "Code/ios/DerivedData/x": 20,
            "Code/droid/build.gradle.kts": 1, "Code/droid/.gradle/8.0/x": 10,
            // No project file beside them: left alone.
            "Documents/target/letter.txt": 500, "Code/notes/node_modules/x": 5, "Code/notes/DerivedData/x": 5,
            // Hidden folders, apps and ~/Library are not entered.
            ".nvm/lib/package.json": 1, ".nvm/lib/node_modules/npm/x": 60,
            "Applications/Chat.app/Contents/package.json": 1, "Applications/Chat.app/Contents/node_modules/x": 60,
            "Library/Tool/package.json": 1, "Library/Tool/node_modules/x": 60,
        ])
        #expect(paths(found, "cargoTarget") == ["/Users/anna/Code/app/src-tauri/target", "/Users/anna/Code/ftak/fuzz/target",
                                                 "/Users/anna/Code/ftak/target"])
        #expect(paths(found, "nodeModules") == ["/Users/anna/Code/app/node_modules"])
        #expect(paths(found, "swiftBuild") == ["/Users/anna/Code/disk/.build"])
        #expect(paths(found, "projectDerivedData") == ["/Users/anna/Code/ios/DerivedData"])
        #expect(paths(found, "gradleProject") == ["/Users/anna/Code/droid/.gradle"])
        #expect(found.first { $0.place.id == "cargoTarget" }?.size == 900)
    }

    @Test func aWholeDiskScanLooksOnlyInTheHomeFolder() {
        let found = rows([
            "Users/anna/Code/web/package.json": 1, "Users/anna/Code/web/node_modules/x": 30,
            "Users/anna/Library/Tool/package.json": 1, "Users/anna/Library/Tool/node_modules/x": 30,
            "opt/tool/package.json": 1, "opt/tool/node_modules/x": 30,
            "Users/ben/Code/web/package.json": 1, "Users/ben/Code/web/node_modules/x": 30,
        ], root: "/")
        #expect(paths(found, "nodeModules") == ["/Users/anna/Code/web/node_modules"])
        // Another folder or disk is looked through from its top.
        let other = rows(["src/Cargo.toml": 1, "src/target/x": 9], root: "/Volumes/Work")
        #expect(paths(other, "cargoTarget") == ["/Volumes/Work/src/target"])
    }

    @Test func fixedDeveloperPlaces() {
        let found = rows([
            "Library/Developer/CoreSimulator/Devices/AAAA/data/x": 10,
            "Library/Developer/CoreSimulator/Devices/BBBB/data/x": 20,
            "Library/Developer/CoreSimulator/Caches/dyld/x": 5,
            ".android/avd/Pixel_9.avd/userdata.img": 30, ".android/avd/Pixel_9.ini": 1,
            "Library/Android/sdk/ndk/27.0.1/x": 8, "Library/Android/sdk/system-images/android-35/x": 9,
            "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw": 100,
            "actions-runner/disk/_work/repo/x": 7, "actions-runner/disk/config.sh": 1,
            "Library/Caches/Sparkle_generate_appcast/x": 4, "Library/Caches/CleanerDiskFixtures/x": 4,
            "Library/Caches/com.apple.SwiftUI.Drag-1234/Server/disk.vdi": 400,
            "Library/Caches/com.anthropic.claudefordesktop.ShipIt/update.zip": 6,
            "Library/Caches/Homebrew/downloads/x": 3, ".npm/_cacache/x": 3, "Library/pnpm/store/v3/x": 3,
            "Library/Caches/Yarn/x": 3, ".bun/install/cache/x": 3, "Library/Caches/pip/x": 3, ".cache/uv/x": 3,
            ".cargo/registry/cache/x": 3, "go/pkg/mod/x": 3, ".gradle/caches/x": 3, ".m2/repository/x": 3,
            "Library/Caches/CocoaPods/x": 3, "Library/Caches/org.swift.swiftpm/x": 3, "Library/Caches/node-gyp/x": 3,
        ])
        #expect(paths(found, "simulator").count == 2)
        for id in ["simulatorCaches", "androidDevice", "androidNDK", "androidSystemImages", "docker", "runnerWork",
                   "sparkleAppcast", "cleanerDiskFixtures", "dragCopy", "claudeUpdate", "homebrewCache", "npmCache",
                   "pnpmStore", "yarnCache", "bunCache", "pipCache", "uvCache", "cargoRegistry", "goModules",
                   "gradleCaches", "mavenRepository", "cocoaPodsCache", "swiftPMCache", "nodeGyp"] {
            #expect(paths(found, id).count == 1, "\(id)")
        }
        #expect(paths(found, "androidDevice") == ["/Users/anna/.android/avd/Pixel_9.avd"])
        // The Docker disk and old Homebrew versions are explained, never offered.
        #expect(found.first { $0.place.id == "docker" }?.place.collectable == false)
        // A drag copy may be the only copy left, and says so.
        let drag = KnownPlaces.all.first { $0.id == "dragCopy" }!
        #expect(!drag.comesBack && drag.sentence.contains("only copy"))
        // The innermost place labels a path.
        #expect(KnownPlaces.place(for: "/Users/anna/Library/Caches/com.apple.SwiftUI.Drag-1234/Server", in: context)?.id
                == "dragCopy")
    }

    @Test func olderHomebrewVersionsOnly() {
        let found = rows(["opt/homebrew/Cellar/node/22.1.0/x": 5, "opt/homebrew/Cellar/node/23.0.0/x": 5,
                          "opt/homebrew/Cellar/git/2.47.0/x": 5, "Users/anna/x": 1], root: "/")
        #expect(paths(found, "homebrewOldVersion") == ["/opt/homebrew/Cellar/node/22.1.0"])
        #expect(found.first { $0.place.id == "homebrewOldVersion" }?.place.collectable == false)
    }

    /// PLAN 1.6: a row that is mostly clones says how much may be shared; later clones count their private size
    /// only, as the scanner gives them.
    @Test func clonesAreNamed() {
        let clone = "private/var/folders/ab/cd/X/com.example.browser.code_sign_clone/code_sign_clone.1/Browser"
        let found = rows([clone: 300, "private/var/folders/ab/cd/X/com.example.browser.code_sign_clone/code_sign_clone.2/Browser": 2,
                          "Users/anna/Code/a/Cargo.toml": 1, "Users/anna/Code/a/target/x": 100],
                         root: "/", flags: [clone: .mayShareBlocks])
        let row = found.first { $0.place.id == "codeSignClones" }!
        #expect(row.size == 302 && row.shared == 300)
        #expect(!row.place.collectable)
        #expect(found.first { $0.place.id == "cargoTarget" }?.shared == 0)
        #expect(TextRules.problems(KnownPlaces.sharedNote(300_000_000)).isEmpty)
    }

    @Test func simulatorSentences() {
        #expect(KnownPlaces.simulatorSystem("com.apple.CoreSimulator.SimRuntime.iOS-18-2") == "iOS 18.2")
        #expect(KnownPlaces.simulatorSystem("com.apple.CoreSimulator.SimRuntime.watchOS-11-0") == "watchOS 11.0")
        #expect(KnownPlaces.simulatorSystem("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2")
        #expect(KnownPlaces.simulatorSystem("nonsense") == nil)
        let here = KnownPlaces.simulatorSentence(name: "iPhone 17", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-18-2",
                                                 installed: true)
        #expect(here.hasPrefix("The iPhone 17 simulator with iOS 18.2. "))
        let gone = KnownPlaces.simulatorSentence(name: "iPhone 12", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-15-0",
                                                 installed: false)
        #expect(gone.contains("iOS 15.0, which is no longer installed"))
        #expect(TextRules.problems(here + gone).isEmpty)
    }

    /// One sentence or two, plain, and no other app is named.
    @Test func developerRowsNameNoOtherCleaner() {
        for place in KnownPlaces.all {
            for word in ["DaisyDisk", "Gemini", "OnyX"] { #expect(!(place.title + place.sentence).contains(word)) }
            #expect(place.folder == nil || place.patterns.isEmpty)
        }
    }
}
