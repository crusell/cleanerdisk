import AppKit
import Sparkle

/// Sparkle updates (PLAN 1.5, 9): checks the GitHub appcast only while the app runs (a scheduled check, never a
/// background download), verifies the EdDSA signature, installs on request and relaunches.
final class Updater {
    /// Nil while the build has no `SUPublicEDKey` (scripts/Info.plist): Sparkle would refuse every update and may show
    /// an error at launch, so it is not started at all. Also nil outside a bundle (`swift run`, tests, UIShots).
    static let shared: Updater? = isConfigured ? Updater() : nil

    static var isConfigured: Bool {
        !((Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) ?? "").isEmpty
    }

    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    private init() {
        controller.updater.automaticallyDownloadsUpdates = false
    }

    /// Stored by Sparkle in the app's defaults.
    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkNow() { controller.checkForUpdates(nil) }

    /// "Check for Updates…" for the app menu. The controller is its target and disables it while a check runs.
    /// Without an updater the item has no target and is disabled.
    static func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…",
                              action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = shared?.controller
        if shared == nil { item.action = nil }
        return item
    }
}
