import DiskCore
import SwiftUI

/// One part of the bar. The parts of a bar always add up to the disk's capacity (PLAN 2.3).
struct LedgerPart: Identifiable, Equatable {
    enum Kind: Equatable { case found, notRead, otherVolumes, free, elsewhere }
    var kind: Kind
    var bytes: UInt64
    var id: Kind { kind }

    static func parts(figures: VolumeFigures, found: UInt64, isVolume: Bool) -> [LedgerPart] {
        if isVolume {
            let l = Ledger(volume: figures, scanned: found)
            return [.init(kind: .found, bytes: l.found), .init(kind: .notRead, bytes: l.notRead),
                    .init(kind: .otherVolumes, bytes: l.otherVolumes), .init(kind: .free, bytes: l.free)]
        }
        let free = min(figures.available, figures.capacity)
        let folder = min(found, figures.capacity - free)
        return [.init(kind: .found, bytes: folder), .init(kind: .elsewhere, bytes: figures.capacity - free - folder),
                .init(kind: .free, bytes: free)]
    }
}

struct LedgerView: View {
    let map: MapModel
    let app: AppModel
    /// The caption whose explanation is open.
    @State private var shown: Topic?

    enum Topic: Equatable { case part(LedgerPart.Kind), purgeable, cloud }

    var body: some View {
        let parts = map.figures.map { LedgerPart.parts(figures: $0, found: map.found, isVolume: map.isVolume) } ?? []
        let purgeable = map.isVolume ? map.figures.map { min(Ledger(volume: $0, scanned: map.found).purgeable, map.found) } ?? 0 : 0
        let capacity = max(parts.reduce(0) { $0 + $1.bytes }, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        let width = proxy.size.width * CGFloat(part.bytes) / CGFloat(capacity)
                        segment(part, purgeable: purgeable)
                            .frame(width: max(width - 1, 0))
                            .onTapGesture { shown = .part(part.kind) }
                            .help(title(part.kind))
                    }
                }
                .background(Color.secondary.opacity(0.12))
                .clipShape(Capsule())
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                ForEach(parts) { part in
                    caption("\(title(part.kind)) \(Format.bytes(part.bytes))", topic: .part(part.kind), bytes: part.bytes) {
                        swatch(part.kind).frame(width: 8, height: 8)
                    }
                }
                if purgeable > 0 {
                    caption("of which macOS can free \(Format.bytes(purgeable)) when needed", topic: .purgeable,
                            bytes: purgeable) { EmptyView() }
                }
                Spacer(minLength: 0)
                CollectorCaption(collector: app.collector)
                if map.cloudBytes > 0 {
                    caption("In the cloud: at least \(Format.bytes(map.cloudBytes)), not on this Mac", topic: .cloud,
                            bytes: map.cloudBytes) {
                        Image(systemName: "icloud").imageScale(.small).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.caption)
        }
    }

    @ViewBuilder private func segment(_ part: LedgerPart, purgeable: UInt64) -> some View {
        switch part.kind {
        case .found:
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Color.accentColor
                    Color.accentColor.opacity(0.45)
                        .frame(width: part.bytes == 0 ? 0 : proxy.size.width * CGFloat(purgeable) / CGFloat(part.bytes))
                }
            }
        case .notRead: Stripes()
        case .otherVolumes, .elsewhere: Color.secondary.opacity(0.45)
        case .free: Color.clear
        }
    }

    @ViewBuilder private func swatch(_ kind: LedgerPart.Kind) -> some View {
        switch kind {
        case .found: Circle().fill(Color.accentColor)
        case .notRead: Stripes().clipShape(Circle())
        case .otherVolumes, .elsewhere: Circle().fill(Color.secondary.opacity(0.45))
        case .free: Circle().strokeBorder(Color.secondary.opacity(0.5))
        }
    }

    /// A caption that opens a popover explaining its part.
    private func caption(_ text: String, topic: Topic, bytes: UInt64, @ViewBuilder swatch: () -> some View) -> some View {
        Button { shown = topic } label: {
            HStack(spacing: 5) {
                swatch()
                Text(text).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(get: { shown == topic }, set: { if !$0 { shown = nil } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                explanation(topic)
                Text("\(bytes.formatted()) bytes").foregroundStyle(.secondary).monospacedDigit()
                if topic == .part(.notRead) { notReadList }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(width: 320, alignment: .leading)
        }
    }

    private func title(_ kind: LedgerPart.Kind) -> String {
        switch kind {
        case .found: map.isVolume ? "Files found" : "This folder"
        case .notRead: map.stopped ? "Stopped: the rest is not read" : map.scanning ? "Not read yet" : "Not read"
        case .otherVolumes: "macOS and other volumes"
        case .free: "Free"
        case .elsewhere: "Elsewhere on this disk"
        }
    }

    private func explanation(_ topic: Topic) -> Text {
        switch topic {
        case .purgeable:
            Text("macOS keeps some things it can fetch or make again, such as files that are also in iCloud. It removes them by itself when space is needed, so this space counts as used until then.")
        case .cloud:
            Text("Files that are in iCloud or another cloud service and not downloaded to this Mac. They take no space here, so they are not part of the bar. CleanerDisk never downloads them, so it cannot know what is inside folders that are only in the cloud.")
        case .part(.found):
            Text(map.isVolume
                 ? "The space taken by everything CleanerDisk read on this disk. A file with two names is counted once."
                 : "The space this folder takes on the disk. A file with two names is counted once.")
        case .part(.notRead):
            Text(map.scanning
                 ? "Space this disk uses that the scan has not reached yet."
                 : "Space this disk uses that is not in the map: folders CleanerDisk may not read, and Time Machine snapshots.")
        case .part(.otherVolumes):
            Text("The macOS system volume, virtual memory, recovery and other volumes that share this disk.")
        case .part(.elsewhere):
            Text("Everything else on this disk, outside the folder you scanned.")
        case .part(.free):
            Text("Space you can use now.")
        }
    }

    @ViewBuilder private var notReadList: some View {
        if !map.notRead.isEmpty {
            Text(map.notRead.count == 1 ? "1 folder was skipped:" : "\(map.notRead.count) folders were skipped:")
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(map.notRead.prefix(200).enumerated()), id: \.offset) { _, item in
                        Text(item.path).lineLimit(1).truncationMode(.middle).help(item.reason)
                    }
                }
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
        }
        if !app.fullDiskAccess {
            Button("Allow full access…") { app.openFullDiskAccessSettings() }.buttonStyle(.link)
        }
    }
}

/// Diagonal stripes for what was not read.
struct Stripes: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.25)))
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 4
            }
            context.stroke(path, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
        }
    }
}
