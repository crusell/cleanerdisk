import DiskCore
import SwiftUI
import UniformTypeIdentifiers

/// The window's content: the start screen or the map.
struct RootView: View {
    let app: AppModel

    var body: some View {
        Group {
            if let map = app.map {
                // A new scan gets new views, so nothing of the last map carries over.
                MapScreen(app: app, map: map).id(map.id)
            } else {
                StartView(app: app)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}

/// Ledger, progress, sunburst and list (PLAN 2.4).
struct MapScreen: View {
    @Bindable var app: AppModel
    @Bindable var map: MapModel
    @State private var listShown: Bool

    init(app: AppModel, map: MapModel) {
        self.app = app
        self.map = map
        _listShown = State(initialValue: app.showList && app.pane == .map)
    }

    var body: some View {
        VStack(spacing: 0) {
            LedgerView(map: map, app: app)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)
            if map.scanning { ScanProgress(map: map).padding(.horizontal, 20).padding(.bottom, 6) }
            if map.droppedChanges { ChangesBanner(app: app).padding(.horizontal, 20).padding(.bottom, 6) }
            ZStack {
                switch app.pane {
                case .map:
                    ZStack(alignment: .topLeading) {
                        SunburstMap(model: map, snapshot: map.snapshot, selection: map.selection)
                        CentreLabel(map: map).allowsHitTesting(false).frame(maxWidth: .infinity, maxHeight: .infinity)
                        HoverCard(map: map).allowsHitTesting(false)
                        // Top left, so it never meets the collector or its banner at the bottom.
                        ExplainCard(known: map.known)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Room below the last row for the collector, which floats over every pane.
                case .known: KnownView(app: app, map: map).contentMargins(.bottom, 72, for: .scrollContent)
                case .duplicates: DuplicatesView(map: map).contentMargins(.bottom, 72, for: .scrollContent)
                }
                // The Known space and Duplicates buttons add to it too, so it shows in every pane, centred.
                CollectorOverlay(collector: app.collector).frame(maxWidth: .infinity)
            }
        }
        .inspector(isPresented: $listShown) {
            ItemList(map: map)
                .inspectorColumnWidth(min: 280, ideal: 380, max: 640)
        }
        // The list belongs to the map. A computed binding here leaves the inspector closed, so it is kept in step.
        .onAppear { listShown = app.showList && app.pane == .map }  // the pane may change before the first draw
        .onChange(of: app.pane) { listShown = app.showList && app.pane == .map }
        .onChange(of: app.showList) { listShown = app.showList && app.pane == .map }
        .onChange(of: listShown) { if app.pane == .map { app.showList = listShown } }
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { app.close() } label: { Label("All disks", systemImage: "internaldrive") }
                    .help("All disks")
                Button { map.back() } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(map.backStack.isEmpty)
                Button { map.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(map.forwardStack.isEmpty)
            }
            ToolbarItem(placement: .principal) { Breadcrumb(map: map) }
            ToolbarItem(placement: .primaryAction) {
                Picker("View", selection: $app.pane) {
                    ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Map, Known space or Duplicates (⌘1, ⌘2, ⌘3)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if map.scanning {
                    Button { map.stop() } label: { Label("Stop", systemImage: "stop.fill") }.help("Stop the scan")
                } else {
                    Button { app.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }.help("Scan again")
                }
            }
        }
    }
}

/// "1,234,567 items, 3 s" and Stop, so a stall looks like a stall.
private struct ScanProgress: View {
    let map: MapModel

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().progressViewStyle(.linear).controlSize(.small)
            Text("\(map.entries.formatted()) items, \(map.seconds) s")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Button("Stop") { map.stop() }.controlSize(.small)
        }
    }
}

private struct Breadcrumb: View {
    let map: MapModel

    var body: some View {
        HStack(spacing: 2) {
            let crumbs = map.snapshot?.breadcrumb ?? []
            ForEach(Array(crumbs.enumerated()), id: \.element.id) { i, crumb in
                if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                Button(map.displayName(crumb)) { map.open(crumb.id) }
                    .buttonStyle(.plain)
                    .fontWeight(i == crumbs.count - 1 ? .semibold : .regular)
                    .foregroundStyle(i == crumbs.count - 1 ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 480)
    }
}

/// Name and size of the current folder in the centre disc; "Nothing here" when it is empty.
private struct CentreLabel: View {
    let map: MapModel

    var body: some View {
        if let snapshot = map.snapshot {
            let diameter = snapshot.geometry.centreRadius * 2 * 0.82
            VStack(spacing: 3) {
                if map.focusFlags.contains(.notRead) {
                    Text("Not read").font(.headline)
                    Text("macOS did not let CleanerDisk read this folder.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if snapshot.childCount == 0 {
                    Text("Nothing here").font(.headline).foregroundStyle(.secondary)
                } else {
                    Text(snapshot.breadcrumb.last.map(map.displayName) ?? "")
                        .font(.headline)
                        .lineLimit(2)
                    Text(Format.bytes(snapshot.focusSize))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.7)
            .frame(width: max(diameter, 40))
        }
    }
}

/// A small glass card near the pointer: icon, name, size, share of the current folder.
private struct HoverCard: View {
    let map: MapModel

    var body: some View {
        GeometryReader { proxy in
            if let arc = map.hover.arc, let snapshot = map.snapshot {
                let point = map.hover.point
                HStack(spacing: 10) {
                    if arc.isSmallerItems {
                        Image(systemName: "square.grid.3x3.fill").font(.title2).foregroundStyle(.secondary)
                    } else {
                        Image(nsImage: Icons.icon(name: map.hover.name, flags: arc.flags))
                            .resizable().frame(width: 32, height: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(arc.isSmallerItems ? "Smaller items" : map.hover.name)
                            .font(.headline).lineLimit(1)
                        Text("\(Format.bytes(arc.size)), \(Format.percent(arc.size, of: snapshot.focusSize)) of \(snapshot.breadcrumb.last.map(map.displayName) ?? "")")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        let badges = Badge.titles(arc.flags) + map.known.label(arc.id)
                        if !badges.isEmpty {
                            Text(badges.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                        if !arc.isSmallerItems { HoverExplain(known: map.known, arc: arc) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: 300, alignment: .leading)
                .fixedSize()
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
                .position(x: min(max(point.x + 130, 150), proxy.size.width - 150),
                          y: min(max(point.y + 44, 34), proxy.size.height - 34))
            }
        }
    }
}

/// "What is this?" in the hover card: the answer once asked, otherwise where to ask (PLAN 4.8).
private struct HoverExplain: View {
    let known: KnownModel
    let arc: Arc

    var body: some View {
        if let answer = known.answer(for: arc.id) {
            VStack(alignment: .leading, spacing: 2) { ExplainAnswer(answer: answer) }
                .font(.caption)
                .frame(width: 240, alignment: .leading)
                .padding(.top, 4)
        } else if known.canExplain(arc.id, flags: arc.flags) {
            Text("Right-click for What is this?").font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// Labels in the list and the hover card (PLAN 2.4).
enum Badge {
    private static let all: [(NodeFlags, String)] = [
        (.dataless, "In the cloud"), (.notRead, "Not read"), (.hardLinkExtra, "Hard link"),
        (.cloneExtra, "Shares storage"), (.mountPoint, "Another disk"),
    ]

    static func titles(_ flags: NodeFlags) -> [String] { all.filter { flags.contains($0.0) }.map(\.1) }
}

/// Icons without touching the disk: by kind and file name extension, cached.
enum Icons {
    private static var cache: [String: NSImage] = [:]

    static func icon(name: String, flags: NodeFlags) -> NSImage {
        let ext = (name as NSString).pathExtension.lowercased()
        let key = flags.contains(.dataless) ? "cloud" : flags.isFolder && ext.isEmpty ? "/" : flags.isFolder ? "/" + ext : ext
        if let icon = cache[key] { return icon }
        let icon: NSImage
        if flags.contains(.dataless) {
            icon = NSImage(systemSymbolName: "icloud", accessibilityDescription: "In the cloud")!
        } else if flags.isFolder {
            let type = ext.isEmpty ? nil : UTType(filenameExtension: ext, conformingTo: .package)
            // A made-up type for an unknown ending ("com.apple.SwiftUI.Drag-1A2B") is still a plain folder.
            icon = NSWorkspace.shared.icon(for: type.flatMap { $0.isDeclared && $0.conforms(to: .package) ? $0 : nil } ?? .folder)
        } else {
            icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        }
        cache[key] = icon
        return icon
    }
}
