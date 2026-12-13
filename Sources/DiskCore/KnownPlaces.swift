import Foundation

/// A place whose purpose the app knows (PLAN 4.5, 4.6). Patterns use `~`, `$TMPDIR`, `$TMPROOT`, `<uid>`, globs and `**`.
public struct KnownPlace: Sendable, Hashable, Identifiable {
    public enum Group: Sendable { case general, developer, claude }

    /// What the row lists under itself.
    public enum Children: Sendable {
        case none
        /// The largest files anywhere inside, such as runaway task output.
        case largestFiles
        /// The folders directly inside, largest first.
        case folders
        /// Files anywhere inside last changed more than a year ago; the row's size is theirs only.
        case filesOlderThanAYear
    }

    public let id: String
    public let group: Group
    public let patterns: [String]
    /// A build folder found by name anywhere in the scan, when a project file lies beside it
    /// (docs/phases/dev-space.md). Such a place has no patterns.
    public let folder: String?
    /// The project files, as globs; one of them must be next to `folder`.
    public let beside: [String]
    public let title: String
    /// What it is, then what happens if it goes (PLAN 2.5).
    public let sentence: String
    /// macOS or an app makes it again by itself.
    public let comesBack: Bool
    /// A fixed note for the confirm sheet.
    public let note: String?
    public let children: Children
    /// The row can go to the collector (the Trash row cannot).
    public let collectable: Bool

    init(_ id: String, _ group: Group, _ patterns: [String] = [], folder: String? = nil, beside: [String] = [],
         title: String, sentence: String, comesBack: Bool,
         note: String? = nil, children: Children = .none, collectable: Bool = true) {
        self.id = id
        self.group = group
        self.patterns = patterns
        self.folder = folder
        self.beside = beside
        self.title = title
        self.sentence = sentence
        self.comesBack = comesBack
        self.note = note
        self.children = children
        self.collectable = collectable
    }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum KnownPlaces {
    /// General rows are shown only from this size (PLAN 1); Claude rows whenever present (PLAN 4.6).
    public static let minimumSize: UInt64 = 50_000_000

    public static let claudeRunningNote = "Quit Claude sessions first; running sessions may still write here."
    public static let worktreeNote = "Afterwards run git worktree prune in the repository."
    public static let neverOfferReason = "Claude keeps your settings, memory or sign-in here."
    public static let holdsNeverOfferReason = "This holds Claude settings or memory. Collect what is inside instead."

    public static let all: [KnownPlace] = [
        // PLAN 1, "Known space".
        KnownPlace("caches", .general, ["~/Library/Caches"], title: "App caches",
                   sentence: "Files apps keep to start faster. Apps make them again; some will be slower the first time.",
                   comesBack: true),
        KnownPlace("logs", .general, ["~/Library/Logs"], title: "Logs",
                   sentence: "Records apps keep of what they did. Apps start new ones; old ones only help to report a problem.",
                   comesBack: true),
        KnownPlace("systemLogs", .general, ["/Library/Logs", "/private/var/log"], title: "System logs",
                   sentence: "Records macOS keeps of what it did. macOS starts new ones; old ones only help to report a problem.",
                   comesBack: true),
        KnownPlace("deviceBackup", .general, ["~/Library/Application Support/MobileSync/Backup/*"],
                   title: "iPhone or iPad backup",
                   sentence: "A backup of an iPhone or iPad. This is the only copy; it cannot be made again without the device.",
                   comesBack: false),
        KnownPlace("trash", .general, ["~/.Trash"], title: "Trash",
                   sentence: "Things you moved to the Trash. The space is free once you empty the Trash in Finder.",
                   comesBack: false, collectable: false),
        KnownPlace("oldDownloads", .general, ["~/Downloads"], title: "Downloads older than a year",
                   sentence: "Files you downloaded more than a year ago. They come back only if you download them again.",
                   comesBack: false, children: .filesOlderThanAYear),
        KnownPlace("mailDownloads", .general,
                   ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"], title: "Mail downloads",
                   sentence: "Copies of attachments you opened in Mail. The messages keep the originals.", comesBack: true),
        KnownPlace("dragCopy", .general, ["~/Library/Caches/com.apple.SwiftUI.Drag-*"], title: "Leftover drag copy",
                   sentence: "A copy macOS made while something was being dragged. Nothing uses it after the drag, but look first: it may be the only copy left if the original is gone.",
                   comesBack: false),
        KnownPlace("codeSignClones", .general, ["/private/var/folders/*/*/X/*.code_sign_clone"],
                   title: "Browser copies of itself",
                   sentence: "Copies a browser makes of its own app while it runs. They share the app's space, so they take little; the browser removes them when it restarts.",
                   comesBack: true, collectable: false),

        // docs/phases/dev-space.md, the Developer group. Build folders inside projects first.
        KnownPlace("cargoTarget", .developer, folder: "target", beside: ["Cargo.toml"], title: "Rust build folder",
                   sentence: "Build files Cargo makes again when the project is next built. That build takes longer.",
                   comesBack: true),
        KnownPlace("swiftBuild", .developer, folder: ".build", beside: ["Package.swift"], title: "Swift package build folder",
                   sentence: "Build files Swift makes again when the package is next built. That build takes longer.",
                   comesBack: true),
        KnownPlace("nodeModules", .developer, folder: "node_modules", beside: ["package.json"], title: "Node packages",
                   sentence: "Packages a project downloaded. They come back only when you run the project's install command.",
                   comesBack: false),
        KnownPlace("gradleProject", .developer, folder: ".gradle",
                   beside: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"],
                   title: "Gradle project cache",
                   sentence: "Build files Gradle makes again when the project is next built.", comesBack: true),
        KnownPlace("projectDerivedData", .developer, folder: "DerivedData",
                   beside: ["*.xcodeproj", "*.xcworkspace", "Package.swift"], title: "Xcode build files in a project",
                   sentence: "Build files Xcode makes again when the project is next built.", comesBack: true),

        KnownPlace("derivedData", .developer, ["~/Library/Developer/Xcode/DerivedData"], title: "Xcode build files",
                   sentence: "Build files Xcode makes again when a project is next built.", comesBack: true),
        KnownPlace("archives", .developer, ["~/Library/Developer/Xcode/Archives"], title: "Xcode archives",
                   sentence: "Builds you archived in Xcode. They do not come back, and crash reports from those builds need them.",
                   comesBack: false),
        KnownPlace("deviceSupport", .developer, ["~/Library/Developer/Xcode/*DeviceSupport"], title: "Device support files",
                   sentence: "Debug files Xcode copies from a connected device. Xcode copies them again when that device is next connected.",
                   comesBack: true),
        KnownPlace("simulator", .developer, ["~/Library/Developer/CoreSimulator/Devices/*"], title: "Simulator",
                   sentence: "A simulated device for Xcode. The apps and data in it are lost; Xcode can make a new one.",
                   comesBack: false),
        KnownPlace("simulatorCaches", .developer, ["~/Library/Developer/CoreSimulator/Caches"], title: "Simulator caches",
                   sentence: "Files the simulators keep to start faster. They are made again when a simulator next starts.",
                   comesBack: true),
        KnownPlace("androidDevice", .developer, ["~/.android/avd/*.avd"], title: "Android emulator device",
                   sentence: "An emulated Android device. The apps and data in it are lost; Android Studio can make a new one.",
                   comesBack: false),
        KnownPlace("androidSystemImages", .developer, ["~/Library/Android/sdk/system-images"],
                   title: "Android system images",
                   sentence: "Android versions for the emulator. Emulator devices that use them will not start until Android Studio downloads them again.",
                   comesBack: false),
        KnownPlace("androidNDK", .developer, ["~/Library/Android/sdk/ndk/*"], title: "Android NDK version",
                   sentence: "One version of the Android tools for native code. Projects that use it will not build until Android Studio downloads it again.",
                   comesBack: false),
        KnownPlace("docker", .developer, ["~/Library/Containers/com.docker.docker/Data/vms"], title: "Docker disk",
                   sentence: "The disk that holds Docker's images, containers and volumes. Removing images does not shrink it; use Clean up in Docker's Troubleshoot menu.",
                   comesBack: false, collectable: false),
        KnownPlace("runnerWork", .developer, ["~/actions-runner/_work", "~/actions-runner/*/_work"],
                   title: "GitHub Actions runner work folder",
                   sentence: "Checkouts and build files of a runner on this Mac. The runner makes them again for the next job; a job running now fails.",
                   comesBack: true),
        KnownPlace("sparkleAppcast", .developer, ["~/Library/Caches/Sparkle_generate_appcast"],
                   title: "Sparkle appcast cache",
                   sentence: "Unpacked app archives the Sparkle appcast tool keeps. The tool makes them again when it next runs.",
                   comesBack: true),
        KnownPlace("cleanerDiskFixtures", .developer, ["~/Library/Caches/CleanerDiskFixtures"],
                   title: "CleanerDisk test folders",
                   sentence: "Test folders made while working on CleanerDisk itself. Its tests make them again.",
                   comesBack: true),

        // Package manager caches (docs/phases/dev-space.md). The tool's own clean command is named where it has one.
        KnownPlace("homebrewCache", .developer, ["~/Library/Caches/Homebrew"], title: "Homebrew downloads",
                   sentence: "Downloads Homebrew keeps of what it installed. Homebrew downloads them again when needed; brew cleanup is the better way to clear them.",
                   comesBack: true),
        KnownPlace("homebrewOldVersion", .developer, ["/opt/homebrew/Cellar/*/*", "/usr/local/Cellar/*/*"], title: "Older Homebrew package version",
                   sentence: "An older version of a package Homebrew installed; the newest stays. Run brew cleanup to remove it, which also tidies Homebrew's links.",
                   comesBack: false, collectable: false),
        KnownPlace("npmCache", .developer, ["~/.npm/_cacache"], title: "npm cache",
                   sentence: "Packages npm keeps so it need not download them twice. npm downloads them again when needed; npm cache clean --force is the better way.",
                   comesBack: true),
        KnownPlace("pnpmStore", .developer, ["~/Library/pnpm/store", "~/.pnpm-store"], title: "pnpm store",
                   sentence: "Packages pnpm keeps once for all projects. pnpm downloads them again when needed; pnpm store prune is the better way, as it keeps what projects still use.",
                   comesBack: true),
        KnownPlace("yarnCache", .developer, ["~/Library/Caches/Yarn", "~/.yarn/berry/cache"], title: "Yarn cache",
                   sentence: "Packages Yarn keeps so it need not download them twice. Yarn downloads them again when needed; yarn cache clean is the better way.",
                   comesBack: true),
        KnownPlace("bunCache", .developer, ["~/.bun/install/cache"], title: "Bun cache",
                   sentence: "Packages Bun keeps so it need not download them twice. Bun downloads them again when needed; bun pm cache rm is the better way.",
                   comesBack: true),
        KnownPlace("pipCache", .developer, ["~/Library/Caches/pip"], title: "pip cache",
                   sentence: "Python packages pip keeps so it need not download them twice. pip downloads them again when needed; pip cache purge is the better way.",
                   comesBack: true),
        KnownPlace("uvCache", .developer, ["~/.cache/uv"], title: "uv cache",
                   sentence: "Python packages uv keeps so it need not download them twice. uv downloads them again when needed; uv cache clean is the better way.",
                   comesBack: true),
        KnownPlace("cargoRegistry", .developer, ["~/.cargo/registry"], title: "Cargo registry",
                   sentence: "Rust packages Cargo downloaded. Cargo downloads them again when a project needs them; cargo cache, if you have it, is the better way.",
                   comesBack: true),
        KnownPlace("goModules", .developer, ["~/go/pkg/mod"], title: "Go modules",
                   sentence: "Go packages downloaded for your projects. Go downloads them again when needed; go clean -modcache is the better way, as the files are read-only.",
                   comesBack: true),
        KnownPlace("gradleCaches", .developer, ["~/.gradle/caches"], title: "Gradle caches",
                   sentence: "Packages and build files Gradle keeps for all projects. Gradle downloads and makes them again when a project is next built.",
                   comesBack: true),
        KnownPlace("mavenRepository", .developer, ["~/.m2/repository"], title: "Maven repository",
                   sentence: "Java packages Maven downloaded, and any you installed there yourself. Maven downloads the rest again when a project is next built.",
                   comesBack: false),
        KnownPlace("cocoaPodsCache", .developer, ["~/Library/Caches/CocoaPods"], title: "CocoaPods cache",
                   sentence: "Packages CocoaPods keeps so it need not download them twice. CocoaPods downloads them again when needed; pod cache clean --all is the better way.",
                   comesBack: true),
        KnownPlace("swiftPMCache", .developer, ["~/Library/Caches/org.swift.swiftpm"], title: "Swift package cache",
                   sentence: "Packages Swift downloaded for your projects. Swift downloads them again when a project is next built.",
                   comesBack: true),
        KnownPlace("nodeGyp", .developer, ["~/Library/Caches/node-gyp", "~/.node-gyp"], title: "node-gyp files",
                   sentence: "Node headers kept for building native packages. node-gyp downloads them again when needed.",
                   comesBack: true),

        // PLAN 4.6, the Claude group.
        KnownPlace("claudeScratch", .claude, ["$TMPROOT/claude-<uid>", "$TMPDIR/claude*"], title: "Claude scratch files",
                   sentence: "Scratch files and background task output from Claude sessions. Sessions make new ones; output of a running task is lost.",
                   comesBack: true, children: .largestFiles),
        KnownPlace("claudeProjects", .claude, ["~/.claude/projects"], title: "Claude session history",
                   sentence: "Transcripts and saved tool output of past Claude sessions. They do not come back, and those sessions can no longer be resumed.",
                   comesBack: false, children: .folders),
        KnownPlace("claudeFileHistory", .claude, ["~/.claude/file-history"], title: "Claude checkpoints",
                   sentence: "Copies of files from before Claude edited them. Without them, past sessions cannot be rewound.",
                   comesBack: false),
        KnownPlace("claudeShellSnapshots", .claude, ["~/.claude/shell-snapshots"], title: "Claude shell snapshots",
                   sentence: "Shell settings Claude saves when a session starts. Sessions save them again.", comesBack: true),
        KnownPlace("claudeDebug", .claude, ["~/.claude/debug"], title: "Claude debug logs",
                   sentence: "Debug logs from Claude sessions. Sessions write new ones.", comesBack: true),
        KnownPlace("claudeTelemetry", .claude, ["~/.claude/telemetry"], title: "Claude usage records",
                   sentence: "Usage records Claude keeps before sending them. Claude starts new ones.", comesBack: true),
        KnownPlace("claudeCache", .claude, ["~/.claude/cache"], title: "Claude cache",
                   sentence: "Files Claude keeps to start faster. Claude makes them again.", comesBack: true),
        KnownPlace("claudeDownloads", .claude, ["~/.claude/downloads"], title: "Claude downloads",
                   sentence: "Files Claude downloaded, such as updates. Claude downloads them again when needed.", comesBack: true),
        KnownPlace("claudeBackups", .claude, ["~/.claude/backups"], title: "Claude backups",
                   sentence: "Backup copies of Claude's settings. Claude makes new ones; older copies do not come back.",
                   comesBack: false),
        KnownPlace("claudeVersions", .claude, ["~/.local/share/claude/versions/*"], title: "Older Claude Code version",
                   sentence: "An older installed version of Claude Code. The newest version stays and keeps working.",
                   comesBack: false),
        KnownPlace("claudeVMBundles", .claude, ["~/Library/Application Support/Claude/vm_bundles"],
                   title: "Claude virtual machine images",
                   sentence: "Disk images the Claude app uses to run code in a virtual machine. The app downloads them again when needed.",
                   comesBack: true),
        KnownPlace("claudeBundledCLI", .claude, ["~/Library/Application Support/Claude/claude-code*"],
                   title: "Claude Code bundled with the app",
                   sentence: "A copy of Claude Code that comes with the Claude app. The app installs it again when needed.",
                   comesBack: true),
        KnownPlace("claudeAppCache", .claude, ["~/Library/Application Support/Claude/Cache",
                                               "~/Library/Application Support/Claude/Code Cache",
                                               "~/Library/Application Support/Claude/GPUCache"],
                   title: "Claude app cache", sentence: "Files the Claude app keeps to start faster. The app makes them again.",
                   comesBack: true),
        KnownPlace("claudeUpdate", .claude, ["~/Library/Caches/com.anthropic.claudefordesktop.ShipIt"],
                   title: "Claude app update files",
                   sentence: "Files left from updating the Claude app. The app downloads the next update by itself.",
                   comesBack: true),
        KnownPlace("claudeLogs", .claude, ["~/Library/Logs/Claude"], title: "Claude app logs",
                   sentence: "Logs from the Claude app. The app writes new ones.", comesBack: true),
        KnownPlace("claudeWorktree", .claude, ["**/.claude/worktrees/*"], title: "Claude worktree",
                   sentence: "A git worktree a Claude session made, with a full copy of the repository's files. Changes not committed in it are lost.",
                   comesBack: false, note: worktreeNote),
    ]

    /// Claude's own settings and memory: never offered, nor any folder holding them (PLAN 4.6).
    public static let neverOffer = [
        "~/.claude/settings*.json", "~/.claude/CLAUDE.md", "~/.claude/skills", "~/.claude/plugins",
        "~/.claude/agents", "~/.claude/commands", "~/.claude/hooks", "~/.claude/projects/*/memory",
        "~/.claude/.credentials.json", "~/.claude/sessions", "~/.claude.json",
    ]

    /// The known place that is `path` or holds it; the innermost wins.
    public static func place(for path: String, in context: HomeContext) -> KnownPlace? {
        for p in Path.selfAndAncestors(path) {
            if let place = all.first(where: { $0.patterns.contains { Path.matches(p, context.expand($0)) } }) {
                return place
            }
        }
        return nil
    }

    /// The notes the confirm sheet shows for a known place.
    public static func notes(for place: KnownPlace, in context: HomeContext) -> [String] {
        var notes = place.note.map { [$0] } ?? []
        if place.group == .claude && context.claudeRunning { notes.insert(claudeRunningNote, at: 0) }
        return notes
    }

    /// Why a path must not be offered, if it is Claude's settings or memory, inside them, or holds them.
    public static func neverOfferReason(_ path: String, in context: HomeContext) -> String? {
        let patterns = neverOffer.map(context.expand)
        if Path.selfAndAncestors(path).contains(where: { p in patterns.contains { Path.matches(p, $0) } }) {
            return neverOfferReason
        }
        return patterns.contains { Path.holds(path, $0) } ? holdsNeverOfferReason : nil
    }

    /// Places where the newest version in a folder stays and only the older ones are rows.
    static let newestStays: Set<String> = ["claudeVersions", "homebrewOldVersion"]

    /// Version folder names minus the newest, which stays (PLAN 4.6).
    public static func olderVersions(_ names: [String]) -> [String] {
        guard let newest = names.max(by: versionLess) else { return [] }
        return names.filter { $0 != newest }
    }

    static func versionLess(_ a: String, _ b: String) -> Bool {
        let x = a.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let y = b.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return x != y ? x.lexicographicallyPrecedes(y) : a < b
    }

    /// "iOS 18.2" from "com.apple.CoreSimulator.SimRuntime.iOS-18-2"; nil when it does not look like one.
    public static func simulatorSystem(_ runtime: String) -> String? {
        let parts = runtime.split(separator: ".").last?.split(separator: "-") ?? []
        guard let platform = parts.first, runtime.contains("SimRuntime") else { return nil }
        let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }
        return version.isEmpty ? String(platform) : platform + " " + version.joined(separator: ".")
    }

    /// The sentence for one simulator, from its `device.plist` (read in the app). `installed` is false when the
    /// system it runs is no longer on this Mac.
    public static func simulatorSentence(name: String, runtime: String, installed: Bool) -> String {
        let system = simulatorSystem(runtime).map { " with \($0)" } ?? ""
        return installed
            ? "The \(name) simulator\(system). The apps and data in it are lost; Xcode can make a new one."
            : "The \(name) simulator\(system), which is no longer installed, so it cannot start. The apps and data in it are lost."
    }

    /// Shown under a row that is mostly clones: the number is true on disk, but not all of it comes back.
    public static func sharedNote(_ bytes: UInt64) -> String {
        "Up to \(Format.bytes(bytes)) here may share space with other copies on this disk, so less comes back."
    }

    /// The sentence for one device backup, from its `Info.plist` (read in the app).
    public static func backupSentence(device: String, date: Date, locale: Locale = .current) -> String {
        let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale))
        return "A backup of \(device) from \(day). This is the only copy; it cannot be made again without the device."
    }
}
