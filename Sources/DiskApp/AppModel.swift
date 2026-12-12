import AppKit
import DiskScan
import Observation

/// The window's state: the start screen's volumes, or the map of one scan.
@Observable public final class AppModel {
    private(set) var volumes: [Volume] = []
    private(set) var fullDiskAccess = false
    /// Set directly only by the benches, to show a tree built in memory.
    public internal(set) var map: MapModel? {
        didSet { collector.attach(map) }
    }
    private(set) var error: String?
    var showList = true
    /// Map, Known space or Duplicates; kept across scans.
    public var pane: Pane = .map
    let collector = Collector()

    public init() {
        KnownModel.addToCollector = { map, ids in Task { await map.collector?.add(ids, fromKnownSpace: true) } }
        refresh()
    }

    func refresh() {
        volumes = Volumes.list()
        fullDiskAccess = FullDiskAccess.isGranted()
    }

    func scan(_ volume: Volume) { start(root: volume.scanRoot, title: volume.name, isVolume: true) }

    /// Scans a folder; also used by UIShots and the benches.
    public func scan(folder path: String) {
        start(root: path, title: FileManager.default.displayName(atPath: path), isVolume: false)
    }

    private func start(root: String, title: String, isVolume: Bool) {
        map?.close()
        do {
            map = try MapModel(root: root, title: title, isVolume: isVolume)
            error = nil
        } catch {
            map = nil
            self.error = "\(error.path): \(String(cString: strerror(error.errno)))"
        }
    }

    func rescan() {
        guard let map else { return }
        start(root: map.root, title: map.title, isVolume: map.isVolume)
    }

    /// Back to the start screen.
    public func close() {
        map?.close()
        map = nil
        refresh()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scan(folder: url.path)
    }

    /// "Allow full access…" opens the guide (PLAN 2.2).
    func openFullDiskAccessSettings() { Onboarding.shared.showGuide() }
}
