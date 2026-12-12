import AppKit
import SwiftUI

/// Settings: one small window, no tabs (PLAN 2.11). Full Disk Access, updates, version. Nothing else.
public enum SettingsWindow {
    private static var window: NSWindow?

    public static func show() {
        Onboarding.shared.refresh()
        if let window { return window.makeKeyAndOrderFront(nil) }
        let host = NSHostingView(rootView: SettingsView(access: Onboarding.shared))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Settings"
        w.contentView = host
        w.isReleasedWhenClosed = false
        w.initialFirstResponder = host
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    /// For UIShots.
    public static var windowNumber: Int? { window?.windowNumber }
}

/// "Version 0.1.0 (1)", or "Development build" outside a bundle.
let versionLine: String = {
    let info = Bundle.main.infoDictionary ?? [:]
    guard let short = info["CFBundleShortVersionString"] as? String else { return "Development build" }
    return "Version " + (info["CFBundleVersion"].map { "\(short) (\($0))" } ?? short)
}()

/// "Full Disk Access is on" with a green tick, or "is off". The text stays in the label colour for contrast.
struct AccessLabel: View {
    let granted: Bool

    var body: some View {
        Label {
            Text(granted ? "Full Disk Access is on" : "Full Disk Access is off")
        } icon: {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(granted ? Color.green : Color.secondary)
        }
    }
}

private struct SettingsView: View {
    let access: Onboarding
    @State private var checksAutomatically = Updater.shared?.checksAutomatically ?? false

    var body: some View {
        Form {
            Section("Full Disk Access") {
                HStack {
                    AccessLabel(granted: access.granted)
                    Spacer()
                    Button("Show guide…") { access.showGuide() }
                }
                if !access.granted {
                    Text("Without it, some folders are skipped and shown as not read.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $checksAutomatically)
                    .onChange(of: checksAutomatically) { Updater.shared?.checksAutomatically = checksAutomatically }
                HStack {
                    Text(versionLine).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Updater.shared?.checkNow() }
                }
                if Updater.shared == nil {
                    Text("This build cannot check for updates.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .disabled(Updater.shared == nil)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}
