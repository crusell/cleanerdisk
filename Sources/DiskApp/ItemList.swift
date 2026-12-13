import DiskCore
import DiskExplain
import SwiftUI

extension ListRow: Identifiable {}

/// The focus's children, largest first (PLAN 2.4). The full way to use the map with VoiceOver and the keyboard.
struct ItemList: View {
    @Bindable var map: MapModel

    var body: some View {
        let rows = map.snapshot?.rows ?? []
        let total = map.snapshot?.focusSize ?? 0
        Table(of: ListRow.self, selection: $map.selection) {
            TableColumn("Name") { row in
                HStack(spacing: 6) {
                    Image(nsImage: Icons.icon(name: row.name, flags: row.flags)).resizable().frame(width: 16, height: 16)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(row.flags.contains(.dataless) ? .secondary : .primary)
                        .layoutPriority(1)
                    ForEach(Badge.titles(row.flags) + map.known.label(row.id), id: \.self) { badge in
                        Text(badge)
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)  // the name keeps its width first
                    }
                }
                .accessibilityElement(children: .combine)
            }
            TableColumn("Size") { row in
                Group {
                    if row.flags.contains(.dataless) {
                        // Not on this Mac: the length it would take once downloaded, set apart (PLAN 4.7). A folder
                        // in the cloud was never listed, so its size is not known.
                        Text(row.flags.isFolder ? "In the cloud" : Format.bytes(row.logical)).foregroundStyle(.tertiary)
                            .help("In the cloud. Takes no space on this Mac.")
                    } else {
                        Text(Format.bytes(row.allocated))
                    }
                }
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(72)
            TableColumn("Share") { row in
                ShareBar(fraction: total == 0 ? 0 : Double(row.allocated) / Double(total))
                    .accessibilityLabel(Format.percent(row.allocated, of: total))
            }
            .width(44)
            TableColumn("Items") { row in
                Text(row.flags.isFolder ? row.items.formatted() : "")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(52)
        } rows: {
            // Dragged to the collector as a path in plain text. Not as a file URL: SwiftUI can then copy the file
            // itself (docs/phases/dev-space.md). The map still drags out to Finder.
            ForEach(rows) { row in TableRow(row).itemProvider { FileDrops.provider(for: map.url(ofRow: row)) } }
        }
        .contextMenu(forSelectionType: NodeID.self) { ids in
            if !ids.isEmpty {
                Button(map.canQuickLook(ids) ? "Quick Look" : "In the cloud") { map.quickLook(ids) }
                    .disabled(!map.canQuickLook(ids))
                Button("Reveal in Finder") { map.reveal(ids) }
                Button("Copy Path") { map.copyPath(ids) }
                if ids.count == 1, let id = ids.first, let row = map.snapshot?.rows.first(where: { $0.id == id }),
                   map.known.canExplain(id, flags: row.flags) {
                    Divider()
                    Button(FolderExplainer.menuTitle) { map.known.explain(id, name: row.name) }
                }
                Divider()
                Button("Add to Collector") { Task { await map.collector?.add(ids) } }
            }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { map.activate(id) } else { map.quickLook(ids) }
        }
        .onKeyPress(.space) {
            map.quickLook(map.selection)
            return .handled
        }
        .overlay {
            if let snapshot = map.snapshot, snapshot.rows.isEmpty {
                Text(map.focusFlags.contains(.notRead) ? "Not read" : "Nothing here").foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(Color.accentColor.opacity(0.8)).frame(width: max(proxy.size.width * fraction, fraction > 0 ? 2 : 0))
            }
        }
        .frame(height: 5)
    }
}
