import Foundation

/// What may go to the collector (PLAN 5, 4.6, 4.7). Pure: the caller supplies the facts. `Trasher` takes only
/// items that passed.
public enum Safety {
    public enum Verdict: Sendable, Equatable {
        case allowed
        /// Allowed; the confirm sheet shows the notes and Cancel becomes the default button.
        case caution([String])
        /// The drag is refused with this one-line reason.
        case refused(String)
    }

    /// Facts about the item.
    public struct Item: Sendable {
        public var flags: NodeFlags
        /// Items inside a folder, at any depth.
        public var itemCount: UInt32
        public var isRunningApp: Bool
        /// Claude settings or memory are inside (found in the tree; see `KnownPlaces.neverOffer`).
        public var holdsNeverOffer: Bool

        public init(flags: NodeFlags = [], itemCount: UInt32 = 0, isRunningApp: Bool = false,
                    holdsNeverOffer: Bool = false) {
            self.flags = flags
            self.itemCount = itemCount
            self.isRunningApp = isRunningApp
            self.holdsNeverOffer = holdsNeverOffer
        }
    }

    /// Facts about the item's volume.
    public struct Volume: Sendable {
        /// Display path of the volume's root, such as "/" or "/Volumes/Backup".
        public var root: String
        public var isSealedSystem: Bool
        public var hasTrash: Bool
        public var isReadOnly: Bool

        public init(root: String = "/", isSealedSystem: Bool = false, hasTrash: Bool = true, isReadOnly: Bool = false) {
            self.root = root
            self.isSealedSystem = isSealedSystem
            self.hasTrash = hasTrash
            self.isReadOnly = isReadOnly
        }
    }

    // Refusals.
    public static let volumeRoot = "This is the top of a disk."
    public static let mountPoint = "Another disk is mounted here."
    public static let system = "macOS needs this."
    public static let otherUser = "This belongs to another user."
    public static let homeFolder = "This is your home folder."
    public static let standardFolder = "macOS expects this folder. Open it to collect what is inside."
    public static let insideLibrary = "The library's app manages this. Collect the whole library instead."
    public static let mailData = "Mail manages this."
    public static let messagesData = "Messages manages this."
    public static let timeMachine = "This is part of a Time Machine backup."
    public static let diskIndex = "macOS keeps this to index and track the disk."
    public static let trash = "This is the Trash or already in it."
    public static let itself = "This is CleanerDisk itself, or holds it."
    public static let notRead = "CleanerDisk could not read this folder."
    public static let noTrash = "This disk has no Trash."
    public static let readOnly = "This disk is read-only."
    // Cautions.
    public static let appData = "Apps keep their data here. Removing it may reset an app."
    public static let runningApp = "Quit it first."
    public static let deviceBackup = "This is the only copy."
    public static let wholeLibrary = "This is a whole library. The app that uses it loses everything in it."
    public static let hiddenAtHome = "Hidden items here often hold settings for an app or tool."
    public static let manyItems = "This folder holds more than 10,000 items."
    public static let syncs = "This folder syncs. Moving it to the Trash removes it from your other devices and the cloud too."

    public static let messages = [
        volumeRoot, mountPoint, system, otherUser, homeFolder, standardFolder, insideLibrary, mailData, messagesData,
        timeMachine, diskIndex, trash, itself, notRead, noTrash, readOnly, appData, runningApp, deviceBackup,
        wholeLibrary, hiddenAtHome, manyItems, syncs, KnownPlaces.neverOfferReason, KnownPlaces.holdsNeverOfferReason,
    ]

    static let topFolders: Set<String> = [
        "/System", "/Library", "/Applications", "/Users", "/usr", "/bin", "/sbin", "/private", "/opt", "/cores",
        "/Volumes",
    ]
    static let systemTrees = ["/System", "/usr", "/bin", "/sbin", "/private/var/db", "/private/var/vm"]
    static let standardFolders = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
    static let libraryExtensions = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".aplibrary", ".imovielibrary"]
    static let diskIndexNames: Set<Substring> = [".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100"]

    public static func check(_ path: String, _ item: Item = Item(), volume: Volume = Volume(),
                             context: HomeContext) -> Verdict {
        if let reason = refusal(Path.trimmed(path), item, volume, context) { return .refused(reason) }
        let notes = cautions(Path.trimmed(path), item, context)
        return notes.isEmpty ? .allowed : .caution(notes)
    }

    static func refusal(_ path: String, _ item: Item, _ volume: Volume, _ context: HomeContext) -> String? {
        let parts = Path.parts(path)
        let home = context.home
        let library = home + "/Library"
        if path == "/" || path == Path.trimmed(volume.root) { return volumeRoot }
        if item.flags.contains(.mountPoint) { return mountPoint }
        if volume.isSealedSystem || item.flags.contains(.restricted) || topFolders.contains(path)
            || systemTrees.contains(where: { Path.isWithin(path, $0) }) { return system }
        if parts.count >= 2, parts[0] == "Users", parts[1] != "Shared", !Path.isWithin(home, "/Users/" + parts[1]) {
            return otherUser
        }
        if path == home { return homeFolder }
        if standardFolders.contains(where: { path == home + "/" + $0 }) { return standardFolder }
        if Path.parts(path).count == Path.parts(library).count + 1, Path.isWithin(path, library) { return standardFolder }
        if parts.dropLast().contains(where: { part in libraryExtensions.contains { part.hasSuffix($0) } }) {
            return insideLibrary
        }
        if Path.isWithin(path, library + "/Mail") { return mailData }
        if Path.isWithin(path, library + "/Messages") { return messagesData }
        if parts.contains("Backups.backupdb") || parts.contains(where: { $0.hasSuffix(".backupbundle") })
            || parts.dropLast().contains(where: { $0.hasSuffix(".sparsebundle") }) { return timeMachine }
        if parts.contains(where: diskIndexNames.contains) { return diskIndex }
        if parts.contains(".Trashes") || Path.isWithin(path, home + "/.Trash") { return trash }
        if let app = context.appPath, Path.isWithin(path, app) || Path.isWithin(app, path) { return itself }
        if item.flags.contains(.notRead) { return notRead }
        if !volume.hasTrash { return noTrash }
        if volume.isReadOnly { return readOnly }
        if let reason = KnownPlaces.neverOfferReason(path, in: context) { return reason }
        if item.holdsNeverOffer { return KnownPlaces.holdsNeverOfferReason }
        return nil
    }

    static func cautions(_ path: String, _ item: Item, _ context: HomeContext) -> [String] {
        let home = context.home
        let library = home + "/Library"
        let known = KnownPlaces.place(for: path, in: context)
        var notes: [String] = []
        if item.isRunningApp { notes.append(runningApp) }
        if known?.id == "deviceBackup" { notes.append(deviceBackup) }
        if let known { notes += KnownPlaces.notes(for: known, in: context) }
        if item.flags.contains(.dataless) || Path.isWithin(path, library + "/Mobile Documents")
            || Path.isWithin(path, library + "/CloudStorage") { notes.append(syncs) }
        if libraryExtensions.contains(where: { path.hasSuffix($0) }) { notes.append(wholeLibrary) }
        if Path.isWithin(path, library), known?.id != "deviceBackup" { notes.append(known?.sentence ?? appData) }
        if Path.parts(path).count == Path.parts(home).count + 1, Path.isWithin(path, home),
           Path.parts(path).last?.hasPrefix(".") == true { notes.append(hiddenAtHome) }
        if item.itemCount > 10_000 { notes.append(manyItems) }
        return notes
    }
}
