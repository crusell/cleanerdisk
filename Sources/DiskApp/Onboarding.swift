import AppKit
import DiskScan
import SwiftUI

/// The welcome (four screens, copy in STORY.md) and the Full Disk Access guide, which is screen 3 on its own
/// (PLAN 2.11). The welcome shows at launch until it has been closed once; `-onboardingSeen YES` skips it.
@Observable public final class Onboarding: NSObject, NSWindowDelegate {
    /// Replaced by UIShots, to draw both access states.
    public static var shared = Onboarding()
    static let seenKey = "onboardingSeen"
    /// Set by "Quit and reopen", so the reopened welcome goes on after the access screen.
    static let pageKey = "onboardingPage"
    static let pageCount = 4
    static let accessPage = 2
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let probe: () -> Bool
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored public private(set) var window: NSWindow?

    var page = 0
    /// Only the access screen, from the start screen, the ledger, Settings or Help.
    private(set) var guideOnly = false
    private(set) var granted: Bool
    /// "Open System Settings" was pressed.
    public var requested = false
    /// Access was turned on while the app ran: macOS may want the app reopened.
    private(set) var grantedNow = false
    /// Called when access changes, so the start screen's hint follows.
    @ObservationIgnored var onChange: () -> Void = {}

    public init(defaults: UserDefaults = .standard, probe: @escaping () -> Bool = FullDiskAccess.isGranted) {
        self.defaults = defaults
        self.probe = probe
        granted = probe()
    }

    /// At launch: never closed. Benches never see it.
    var shouldShowAtLaunch: Bool {
        !defaults.bool(forKey: Self.seenKey) && !CommandLine.arguments.contains { $0.hasPrefix("--bench") }
    }

    /// Checked once a second while the window is open, and on app activation (nothing tells the app).
    public func refresh() {
        let now = probe()
        guard now != granted else { return }
        if now && !granted { grantedNow = true }
        granted = now
        onChange()
    }

    // MARK: Actions

    func next() { page = min(page + 1, Self.pageCount - 1) }
    func back() { page = max(page - 1, 0) }

    func openSystemSettings() {
        _ = probe()  // touching a protected file puts the app in the list
        requested = true
        window?.level = .normal
        NSWorkspace.shared.open(Self.settingsURL)
    }

    /// The last button, or Done in the guide: closes the window. Closing the welcome marks it seen.
    public func finish() { window?.performClose(nil) }

    func quitAndReopen() {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return NSApp.terminate(nil) }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = guideOnly ? [] : ["-\(Self.pageKey)", String(Self.accessPage + 1)]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            // Quit only once the new one is up; otherwise the app would just disappear.
            guard error == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    // MARK: Window

    public func showWelcome(page: Int = 0) { show(guideOnly: false, page: page) }
    public func showGuide() { show(guideOnly: true, page: Self.accessPage) }

    /// The page "Quit and reopen" asked for, if any.
    var launchPage: Int { min(max(defaults.integer(forKey: Self.pageKey), 0), Self.pageCount - 1) }

    private func show(guideOnly: Bool, page: Int) {
        self.guideOnly = guideOnly
        self.page = page
        requested = false
        refresh()
        startPolling()
        if let window {
            window.title = title
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: OnboardingView(model: self))
        w.delegate = self
        w.level = .floating  // above the main window until System Settings opens
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    private var title: String { guideOnly ? "Full Disk Access" : "Welcome to CleanerDisk" }

    private func startPolling() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !guideOnly { defaults.set(true, forKey: Self.seenKey) }
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window = nil
    }
}

// MARK: Screens

private struct OnboardingView: View {
    @Bindable var model: Onboarding

    var body: some View {
        VStack(spacing: 0) {
            illustration
                .frame(height: 150)
                .padding(.top, 34)
                .id(model.page)
            VStack(spacing: 10) {
                Text(heading).font(.title2.weight(.semibold))
                Text(text)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.page == Onboarding.accessPage { AccessStatus(model: model) }
            }
            .padding(.horizontal, 36)
            .padding(.top, 14)
            Spacer(minLength: 8)
            buttons.padding(.horizontal, 24)
            dots.padding(.top, 12).padding(.bottom, 14)
        }
        .frame(width: 560, height: 420)
        .animation(.snappy, value: model.granted)
        .animation(.snappy, value: model.requested)
    }

    @ViewBuilder private var illustration: some View {
        switch model.page {
        case 0: RingDrawing()
        case 1: LedgerDrawing()
        case 2: AccessDrawing(granted: model.granted)
        default: CollectorDrawing()
        }
    }

    private var heading: String {
        ["Where did the space go?", "It adds up", "Let it read the whole disk", "Nothing is deleted here"][model.page]
    }

    private var text: String {
        [
            "CleanerDisk reads a disk and draws it as a ring. The biggest things get the biggest slices. Click a slice to go inside it.",
            "Above the map is a bar as long as the whole disk. Every part of it has a name: the files that were found, what could not be read, what macOS keeps for itself, and what is free. The parts always add up to the size of the disk. If something is missing from the map, the bar tells you how much.",
            "macOS protects some folders, such as Mail and Messages. Without Full Disk Access they are skipped and shown as not read. CleanerDisk reads names and sizes. It opens files only when you ask it to look for copies, and nothing about your files leaves the Mac.",
            "Drag what you do not need to the collector at the bottom of the window. When you are ready, CleanerDisk moves it to the Trash and tells you how much that was. You can put it all back. The space is yours again when you empty the Trash.",
        ][model.page]
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if model.page > 0 && !model.guideOnly {
                Button("Back") { model.back() }
            }
            Spacer()
            switch model.page {
            case Onboarding.accessPage:
                if !model.granted {
                    Button(model.guideOnly ? "Done" : "Continue without it") { advance() }
                    Button("Open System Settings") { model.openSystemSettings() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    if model.grantedNow { Button("Quit and reopen") { model.quitAndReopen() } }
                    Button(model.guideOnly ? "Done" : "Continue") { advance() }.keyboardShortcut(.defaultAction)
                }
            case Onboarding.pageCount - 1:
                Button("Choose a disk") { model.finish() }.keyboardShortcut(.defaultAction)
            default:
                Button("Continue") { model.next() }.keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private func advance() { model.guideOnly ? model.finish() : model.next() }

    @ViewBuilder private var dots: some View {
        HStack(spacing: 8) {
            ForEach(0..<Onboarding.pageCount, id: \.self) { i in
                Circle()
                    .fill(i == model.page ? Color.primary.opacity(0.7) : Color.primary.opacity(0.18))
                    .frame(width: 7, height: 7)
            }
        }
        .opacity(model.guideOnly ? 0 : 1)
        .accessibilityElement()
        .accessibilityLabel("Page \(model.page + 1) of \(Onboarding.pageCount)")
    }
}

/// The live line on the access screen.
private struct AccessStatus: View {
    let model: Onboarding

    var body: some View {
        VStack(spacing: 6) {
            AccessLabel(granted: model.granted)
                .font(.callout.weight(.medium))
                .contentTransition(.opacity)
            if model.requested && !model.granted {
                Text("Turn on CleanerDisk in the list, then come back here.")
                    .font(.callout)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: Drawings (shapes only, no images)

/// Slice colours of the welcome: the map's first hues.
private let hues: [Color] = [
    Color(red: 0.09, green: 0.55, blue: 0.60), Color(red: 0.93, green: 0.56, blue: 0.22),
    Color(red: 0.29, green: 0.50, blue: 0.85), Color(red: 0.56, green: 0.42, blue: 0.82),
    Color(red: 0.30, green: 0.64, blue: 0.42), Color(red: 0.84, green: 0.38, blue: 0.55),
    Color(red: 0.80, green: 0.66, blue: 0.24),
]
/// Largest first, clockwise from the top.
private let shares: [Double] = [0.32, 0.22, 0.16, 0.11, 0.09, 0.06, 0.04]

/// Runs a 0 to 1 animation once when it appears; with Reduce Motion it starts at 1.
private struct Appear<Content: View>: View {
    var duration = 1.2
    var delay = 0.0
    @ViewBuilder var content: (Double) -> Content
    @State private var t = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content(t).onAppear {
            if reduceMotion { t = 1 } else { withAnimation(.easeInOut(duration: duration).delay(delay)) { t = 1 } }
        }
    }
}

private func sector(centre: CGPoint, inner: Double, outer: Double, from a: Double, to b: Double) -> Path {
    // Angles in turns, 0 at the top, clockwise.
    func angle(_ turns: Double) -> Angle { .radians(turns * 2 * .pi - .pi / 2) }
    var path = Path()
    path.addArc(center: centre, radius: outer, startAngle: angle(a), endAngle: angle(b), clockwise: false)
    path.addArc(center: centre, radius: inner, startAngle: angle(b), endAngle: angle(a), clockwise: true)
    path.closeSubpath()
    return path
}

/// Diagonal stripes over a shape: the map's mark for "not read".
private func stripes(_ context: inout GraphicsContext, in path: Path, colour: Color) {
    var copy = context
    copy.clip(to: path)
    let box = path.boundingRect
    var lines = Path()
    var x = box.minX - box.height
    while x < box.maxX {
        lines.move(to: CGPoint(x: x, y: box.maxY))
        lines.addLine(to: CGPoint(x: x + box.height, y: box.minY))
        x += 6
    }
    copy.stroke(lines, with: .color(colour), lineWidth: 2)
}

/// The ring and its slices. `progress` is how much of the turn is drawn; `filled` turns stripes into colour;
/// `lift` moves the second slice down into the tray.
private struct Ring: View, Animatable {
    var progress = 1.0
    var striped: Set<Int> = []
    var filled = 0.0
    var lift = 0.0
    var radius = 62.0

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(progress, AnimatablePair(filled, lift)) }
        set { progress = newValue.first; filled = newValue.second.first; lift = newValue.second.second }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: radius + 4)
            var start = 0.0
            for (i, share) in shares.enumerated() {
                let end = min(start + share, progress)
                defer { start += share }
                guard end > start else { continue }
                let path = sector(centre: centre, inner: radius * 0.5, outer: radius,
                                  from: start + 0.003, to: max(end - 0.003, start + 0.003))
                if i == 1 && lift > 0 {
                    // Leaves its gap empty and travels to the tray.
                    let box = path.boundingRect, scale = 1 - 0.7 * lift
                    let to = CGPoint(x: size.width / 2 - 52, y: size.height - 15)
                    let at = CGPoint(x: box.midX + (to.x - box.midX) * lift, y: box.midY + (to.y - box.midY) * lift)
                    let move = CGAffineTransform(translationX: at.x, y: at.y).scaledBy(x: scale, y: scale)
                        .translatedBy(x: -box.midX, y: -box.midY)
                    context.fill(path.applying(move), with: .color(hues[i]))
                    context.stroke(path, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else if striped.contains(i) {
                    context.fill(path, with: .color(.gray.opacity(0.35)))
                    stripes(&context, in: path, colour: .gray.opacity(0.55))
                    context.fill(path, with: .color(hues[i].opacity(filled)))
                } else {
                    context.fill(path, with: .color(hues[i]))
                }
            }
        }
    }
}

private struct RingDrawing: View {
    var body: some View {
        Appear(duration: 1.4) { t in Ring(progress: t) }
            .accessibilityHidden(true)
    }
}

private struct AccessDrawing: View {
    let granted: Bool

    var body: some View {
        Ring(striped: [1, 4, 6], filled: granted ? 1 : 0)
            .animation(.easeInOut(duration: 0.8), value: granted)
            .accessibilityHidden(true)
    }
}

private struct CollectorDrawing: View {
    var body: some View {
        Appear(duration: 1.1, delay: 0.4) { t in
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(.quaternary)
                    .overlay(Capsule().strokeBorder(.separator))
                    .frame(width: 170, height: 30)
                    .overlay(alignment: .trailing) {
                        Text("12.4 GB").font(.callout.weight(.semibold)).monospacedDigit()
                            .padding(.trailing, 14).opacity(t)
                    }
                Ring(lift: t, radius: 50)
            }
        }
        .frame(width: 300)
        .accessibilityHidden(true)
    }
}

/// The bar fills part by part and ends at the right edge, under a bracket for the whole disk.
private struct LedgerDrawing: View {
    private let parts: [(name: String, share: Double, colour: Color, striped: Bool)] = [
        ("Files found", 0.56, hues[0], false), ("Not read", 0.08, .gray, true),
        ("macOS", 0.14, hues[3], false), ("Free", 0.22, .gray.opacity(0.25), false),
    ]
    private let width = 440.0

    var body: some View {
        Appear(duration: 1.6, delay: 0.2) { t in
            VStack(spacing: 10) {
                bracket
                Bar(parts: parts.map { ($0.share, $0.colour, $0.striped) }, progress: t)
                    .frame(width: width, height: 22)
                HStack(spacing: 14) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        let shown = t >= parts[...i].map(\.share).reduce(0, +) - 0.001
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(part.colour).frame(width: 10, height: 10)
                            Text(part.name).font(.callout)
                        }
                        .opacity(shown ? 1 : 0)
                    }
                }
            }
            .padding(.top, 22)
        }
        .accessibilityHidden(true)
    }

    private var bracket: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 0.5, y: 10)); p.addLine(to: CGPoint(x: 0.5, y: 4))
                p.addLine(to: CGPoint(x: width - 0.5, y: 4)); p.addLine(to: CGPoint(x: width - 0.5, y: 10))
            }
            .stroke(.secondary, lineWidth: 1)
            Text("The whole disk").font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 6).background(.background).offset(y: -2)
        }
        .frame(width: width, height: 12)
    }

    private struct Bar: View, Animatable {
        let parts: [(share: Double, colour: Color, striped: Bool)]
        var progress: Double
        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            Canvas { context, size in
                context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 5))
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.primary.opacity(0.06)))
                var x = 0.0
                for part in parts {
                    let w = max(0, min(part.share, progress - x)) * size.width
                    let rect = Path(CGRect(x: x * size.width, y: 0, width: w, height: size.height))
                    context.fill(rect, with: .color(part.striped ? part.colour.opacity(0.35) : part.colour))
                    if part.striped { stripes(&context, in: rect, colour: part.colour.opacity(0.6)) }
                    x += part.share
                }
            }
        }
    }
}
