import AppKit
import Sparkle

/// Sparkle updates (PLAN 1.5, 9): checks the GitHub appcast only while the app runs (a scheduled check, never a
/// background download), verifies the EdDSA signature, installs on request and relaunches.
final class Updater {
    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    init() {
        controller.updater.automaticallyDownloadsUpdates = false
    }

    /// "Check for Updates…" for the app menu. The controller is its target and disables it while a check runs.
    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…",
                              action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
    }
}
