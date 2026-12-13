import AppKit
import QuickLookUI
import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    public private(set) var window: NSWindow!
    public let model = AppModel()

    public override init() { super.init() }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        _ = SunburstRenderer.shared  // compiles the shader in the background while the window comes up
        NSApp.mainMenu = makeMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "CleanerDisk"
        window.contentMinSize = NSSize(width: 900, height: 600)
        let host = NSHostingView(rootView: RootView(app: model))
        host.sceneBridgingOptions = [.toolbars]
        window.contentView = host
        window.toolbarStyle = .unified
        if !window.setFrameUsingName("Main") { window.center() }
        window.setFrameAutosaveName("Main")
        window.makeKeyAndOrderFront(nil)
        // Closing the map window quits, even with the welcome or Settings open (PLAN 1.5).
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        NSApp.activate()
        Bench.launched(window, model: model)
        // Phase 8: the welcome asks for access before the first scan (PLAN risk 3).
        Onboarding.shared.onChange = { [model] in model.refresh() }
        if Onboarding.shared.shouldShowAtLaunch { Onboarding.shared.showWelcome(page: Onboarding.shared.launchPage) }
        _ = Updater.shared
    }

    public func applicationWillTerminate(_ notification: Notification) { model.close() }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    public func applicationDidBecomeActive(_ notification: Notification) {
        if model.map == nil { model.refresh() }
        Onboarding.shared.refresh()
        if let map = model.map { Task { await map.applyChanges() } }
    }

    // MARK: Quick Look panel

    nonisolated public override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    nonisolated public override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = QuickLook.shared }
    }
    nonisolated public override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil }
    }

    // MARK: Menu

    private var map: MapModel? { model.map }

    @objc private func chooseFolder(_ sender: Any?) { model.chooseFolder() }
    @objc private func rescan(_ sender: Any?) { model.rescan() }
    @objc private func stop(_ sender: Any?) {
        map?.stop()
        map?.dupes.stop()
    }
    @objc private func showDisks(_ sender: Any?) { model.close() }
    @objc private func quickLook(_ sender: Any?) { map.map { $0.quickLook($0.selection) } }
    @objc private func reveal(_ sender: Any?) { map.map { $0.reveal($0.selection) } }
    @objc private func copyPath(_ sender: Any?) { map.map { $0.copyPath($0.selection) } }
    @objc private func back(_ sender: Any?) { map?.back() }
    @objc private func forward(_ sender: Any?) { map?.forward() }
    @objc private func up(_ sender: Any?) { map?.up() }
    @objc private func toggleList(_ sender: Any?) { model.showList.toggle() }
    @objc private func showAbout(_ sender: Any?) { About.show() }
    @objc private func showSettings(_ sender: Any?) { SettingsWindow.show() }
    @objc private func showWelcome(_ sender: Any?) { Onboarding.shared.showWelcome() }
    @objc private func showGuide(_ sender: Any?) { Onboarding.shared.showGuide() }
    @objc private func openWebsite(_ sender: Any?) { NSWorkspace.shared.open(About.website) }
    @objc private func showPane(_ sender: NSMenuItem) { model.pane = Pane.allCases[sender.tag] }
    @objc private func collect(_ sender: Any?) {
        guard let selection = map?.selection else { return }
        Task { await model.collector.add(selection) }
    }
    @objc private func moveToTrash(_ sender: Any?) { model.collector.confirming = true }
    @objc private func undoTrash(_ sender: Any?) { Task { await model.collector.undo() } }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(rescan(_:)), #selector(showDisks(_:)), #selector(toggleList(_:)): return map != nil
        case #selector(showPane(_:)):
            item.state = model.pane == Pane.allCases[item.tag] ? .on : .off
            return map != nil
        case #selector(stop(_:)): return map?.scanning == true || map?.dupes.isSearching == true
        case #selector(quickLook(_:)): return map.map { $0.canQuickLook($0.selection) } ?? false
        case #selector(reveal(_:)), #selector(copyPath(_:)): return map?.selection.isEmpty == false
        case #selector(back(_:)): return map?.backStack.isEmpty == false
        case #selector(forward(_:)): return map?.forwardStack.isEmpty == false
        case #selector(up(_:)): return map?.canGoUp == true
        case #selector(collect(_:)): return map?.selection.isEmpty == false
        case #selector(moveToTrash(_:)): return !model.collector.items.isEmpty && !model.collector.moving
        case #selector(undoTrash(_:)): return model.collector.canUndo
        default: return true
        }
    }

    private func makeMenu() -> NSMenu {
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let submenu = NSMenu(title: title)
            items.forEach(submenu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            return item
        }
        /// Without a target, the item goes down the responder chain.
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let backspace = String(Character(UnicodeScalar(NSBackspaceCharacter)!))
        let main = NSMenu()
        main.addItem(menu("CleanerDisk", [
            item("About CleanerDisk", #selector(showAbout(_:)), target: self),
            Updater.menuItem(),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", target: self),
            .separator(),
            item("Hide CleanerDisk", #selector(NSApplication.hide(_:)), "h", target: NSApp),
            .separator(),
            item("Quit CleanerDisk", #selector(NSApplication.terminate(_:)), "q", target: NSApp),
        ]))
        main.addItem(menu("File", [
            item("Choose Folder…", #selector(chooseFolder(_:)), "o", target: self),
            item("Rescan", #selector(rescan(_:)), "r", target: self),
            item("Stop", #selector(stop(_:)), ".", target: self),
            item("All Disks", #selector(showDisks(_:)), target: self),
            .separator(),
            item("Quick Look", #selector(quickLook(_:)), target: self),
            item("Reveal in Finder", #selector(reveal(_:)), "r", [.command, .shift], target: self),
            item("Copy Path", #selector(copyPath(_:)), "c", [.command, .option], target: self),
            .separator(),
            item("Add to Collector", #selector(collect(_:)), backspace, target: self),
            item("Move to Trash…", #selector(moveToTrash(_:)), backspace, [.command, .shift], target: self),
            .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ]))
        // Standard edit actions go down the responder chain.
        main.addItem(menu("Edit", [item("Undo Move to Trash", #selector(undoTrash(_:)), "z", target: self),
                                   .separator(),
                                   item("Copy", #selector(NSText.copy(_:)), "c"),
                                   item("Select All", #selector(NSText.selectAll(_:)), "a")]))
        let panes = Pane.allCases.enumerated().map { i, pane in
            let paneItem = item(pane.rawValue, #selector(showPane(_:)), String(i + 1), target: self)
            paneItem.tag = i
            return paneItem
        }
        main.addItem(menu("View", panes + [.separator(),
                                           item("Show or Hide List", #selector(toggleList(_:)), "s", [.command, .control], target: self)]))
        main.addItem(menu("Go", [
            item("Back", #selector(back(_:)), "[", target: self),
            item("Forward", #selector(forward(_:)), "]", target: self),
            item("Enclosing Folder", #selector(self.up(_:)), up, target: self),
        ]))
        let window = menu("Window", [item("Minimise", #selector(NSWindow.performMiniaturize(_:)), "m"),
                                     item("Zoom", #selector(NSWindow.performZoom(_:)), "", [])])
        main.addItem(window)
        NSApp.windowsMenu = window.submenu
        let help = menu("Help", [
            item("Welcome to CleanerDisk", #selector(showWelcome(_:)), target: self),
            item("Full Disk Access Guide", #selector(showGuide(_:)), target: self),
            .separator(),
            item("CleanerDisk Website", #selector(openWebsite(_:)), target: self),
        ])
        main.addItem(help)
        NSApp.helpMenu = help.submenu
        return main
    }
}

// MARK: Used by UIShots

extension AppDelegate {
    /// Puts the pointer, as far as the map knows, on the largest slice of a ring.
    public func hoverLargestSlice(ring: Int) {
        guard let view = window.contentView?.firstSubview(of: SunburstView.self), let snapshot = view.snapshot,
              let arc = snapshot.arcs(ring: ring).filter({ !$0.isSmallerItems }).max(by: { $0.size < $1.size }) else { return }
        let angle = (arc.start + arc.end) / 2, r = snapshot.geometry.midRadius(ring: ring)
        view.hover(at: CGPoint(x: view.bounds.midX + sin(angle) * r, y: view.bounds.midY - cos(angle) * r))
    }
}

extension AppDelegate {
    /// Puts the pointer on the ring 1 slice of the focus's child with this name.
    public func hoverSlice(named name: String) {
        guard let view = window.contentView?.firstSubview(of: SunburstView.self), let snapshot = view.snapshot,
              let row = snapshot.rows.first(where: { $0.name == name }),
              let arc = snapshot.arcs(ring: 1).first(where: { $0.id == row.id }) else { return }
        let angle = (arc.start + arc.end) / 2, r = snapshot.geometry.midRadius(ring: 1)
        view.hover(at: CGPoint(x: view.bounds.midX + sin(angle) * r, y: view.bounds.midY - cos(angle) * r))
    }

    /// Scrolls the first scroll view in the window, such as Known space's list, to its end.
    public func scrollToEnd() {
        guard let scroll = window.contentView?.firstSubview(of: NSScrollView.self), let document = scroll.documentView
        else { return }
        document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.maxY : 0))
    }

    /// Scrolls Known space so the first row with this title is at the top.
    public func scrollKnown(toRow title: String) {
        guard let table = window.contentView?.firstSubview(of: NSTableView.self),
              let rows = model.map?.known.sections.flatMap({ [nil] + $0.rows.map(Optional.some) }),
              let row = rows.firstIndex(where: { $0?.place.title == title }) else { return }
        table.scroll(table.rect(ofRow: min(row, table.numberOfRows - 1)).origin)
    }

    /// "What is this?" for the focus's child with this name.
    public func explain(childNamed name: String) {
        guard let map = model.map, let row = map.snapshot?.rows.first(where: { $0.name == name }) else { return }
        map.known.explain(row.id, name: row.name)
    }
}

private extension NSView {
    func firstSubview<T: NSView>(of type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T ?? view.firstSubview(of: type) { return match }
        }
        return nil
    }
}
