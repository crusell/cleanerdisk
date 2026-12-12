import AppKit
import DiskCore
import DiskExplain
import QuickLookUI

/// Quick Look through the shared panel. The app delegate takes control of the panel and hands it to this data source.
final class QuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var urls: [URL] = []

    /// Quick Look runs in another process, which the app's no-download policy does not cover: anything in the cloud
    /// now, even if it was on this Mac when scanned, is left out (PLAN 4.7).
    func show(_ urls: [URL]) {
        self.urls = urls.filter { !Self.isDataless($0.path) }
        guard !self.urls.isEmpty else { NSSound.beep(); return }
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated static func isDataless(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 || info.st_flags & UInt32(SF_DATALESS) != 0
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { urls[index] as NSURL }
}

/// Right-click menu for map slices.
enum ItemMenu {
    static func make(for ids: Set<NodeID>, model: MapModel) -> NSMenu {
        let menu = NSMenu()
        let cloud = !model.canQuickLook(ids)
        menu.addItem(item(cloud ? "In the cloud" : "Quick Look", enabled: !cloud) { model.quickLook(ids) })
        menu.addItem(item("Reveal in Finder") { model.reveal(ids) })
        menu.addItem(item("Copy Path") { model.copyPath(ids) })
        if ids.count == 1, let id = ids.first, let flags = model.flags(of: id), model.known.canExplain(id, flags: flags) {
            menu.addItem(.separator())
            menu.addItem(item(FolderExplainer.menuTitle) {
                Task { model.known.explain(id, name: await model.store.name(id)) }
            })
        }
        menu.addItem(.separator())
        menu.addItem(item("Add to Collector") { Task { await model.collector?.add(ids) } })
        return menu
    }

    private static func item(_ title: String, enabled: Bool = true, run: @escaping () -> Void) -> NSMenuItem {
        let action = Action(run)
        let item = NSMenuItem(title: title, action: enabled ? #selector(Action.fire) : nil, keyEquivalent: "")
        item.target = action
        item.representedObject = action  // the item holds its target
        return item
    }

    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }
}
