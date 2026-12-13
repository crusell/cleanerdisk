import DiskCore
import SwiftUI
import UniformTypeIdentifiers

/// The collector, its banner, and the confirm sheet, floating at the bottom centre of the map (PLAN 2.7).
struct CollectorOverlay: View {
    @Bindable var collector: Collector

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            if let banner = collector.banner { TrashBanner(collector: collector, banner: banner) }
            CollectorTray(collector: collector)
        }
        .padding(.bottom, 16)
        .padding(.horizontal, 20)
        .sheet(isPresented: $collector.confirming) { ConfirmSheet(collector: collector) }
    }
}

/// A glass capsule: tray icon, "4 items, 12.4 GB" and Move to Trash…; opens into the list of items.
struct CollectorTray: View {
    @Bindable var collector: Collector
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if collector.expanded && !collector.items.isEmpty {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(collector.items) { CollectedRow(collector: collector, item: $0) }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            summary
        }
        .frame(width: collector.items.isEmpty ? nil : 460)
        .glassEffect(.regular, in: .rect(cornerRadius: collector.expanded && !collector.items.isEmpty ? 18 : 22))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 22).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        // Not `dropDestination(for: URL.self)`: a drop reads addresses only (docs/phases/dev-space.md).
        .onDrop(of: FileDrops.types, isTargeted: $targeted) { providers in
            Task { await collector.add(urls: await FileDrops.urls(from: providers)) }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Collector")
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.full").foregroundStyle(collector.items.isEmpty ? .secondary : .primary)
            if collector.items.isEmpty {
                Text(collector.notice ?? "Drag things here to collect them")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { collector.expanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(collector.items.count == 1 ? "1 item" : "\(collector.items.count) items"), \(Format.bytes(collector.total))")
                            .monospacedDigit()
                        Image(systemName: collector.expanded ? "chevron.down" : "chevron.up")
                            .imageScale(.small).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help(collector.expanded ? "Hide the list" : "Show the list")
                if let notice = collector.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 260)
                }
                Spacer(minLength: 8)
                Button("Move to Trash…") { collector.confirming = true }
                    .disabled(collector.moving)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

private struct CollectedRow: View {
    let collector: Collector
    let item: Collector.Item

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: Icons.icon(name: item.name, flags: item.flags)).resizable().frame(width: 16, height: 16)
            Text(item.name).lineLimit(1).truncationMode(.middle).help(item.displayPath)
            if !item.notes.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .help(item.notes.joined(separator: " "))
                    .accessibilityLabel("Caution: " + item.notes.joined(separator: " "))
            }
            Spacer(minLength: 8)
            Text(Format.bytes(item.trash.bytes)).monospacedDigit().foregroundStyle(.secondary)
            Button { collector.quickLook(item) } label: { Image(systemName: "eye") }
                .disabled(item.flags.contains(.dataless))
                .help(item.flags.contains(.dataless) ? "In the cloud" : "Quick Look")
            Button { collector.reveal(item) } label: { Image(systemName: "magnifyingglass") }
                .help("Reveal in Finder")
            Button { collector.takeOut(item) } label: { Image(systemName: "xmark") }
                .help("Take out of the collector")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
    }
}

/// "Moved 12.4 GB to the Trash. The space is free once the Trash is emptied." with Undo and Show Trash.
struct TrashBanner: View {
    let collector: Collector
    let banner: Collector.Banner

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "trash").foregroundStyle(.secondary)
                Text(banner.text).lineLimit(2).layoutPriority(1)
                Spacer(minLength: 8)
                if banner.canUndo && collector.canUndo {
                    Button("Undo") { Task { await collector.undo() } }.fixedSize()
                }
                Button("Show Trash") { collector.showTrash() }.fixedSize()
                Button { collector.banner = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close")
            }
            if !banner.failed.isEmpty {
                Text(banner.failed.count == 1 ? "1 item was not moved:" : "\(banner.failed.count) items were not moved:")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(banner.failed, id: \.path) { failure in
                    Text("\(failure.path): \(failure.reason)")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 620)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

/// The items with sizes, the total, any caution notes, and the promise that nothing is erased yet.
struct ConfirmSheet: View {
    let collector: Collector

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Move \(collector.items.count == 1 ? "1 item" : "\(collector.items.count) items") to the Trash?")
                .font(.headline)
            Text("These go to the Trash. Nothing is erased until you empty it.")
                .foregroundStyle(.secondary)
            List(collector.items) { item in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Image(nsImage: Icons.icon(name: item.name, flags: item.flags)).resizable().frame(width: 16, height: 16)
                        Text(item.displayPath).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(Format.bytes(item.trash.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    ForEach(item.notes, id: \.self) { note in
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .labelStyle(CautionLabel())
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 120, maxHeight: 320)
            HStack {
                Text("Total \(Format.bytes(collector.total))").monospacedDigit()
                Spacer()
                // With a caution, Return cancels (PLAN 2.7).
                if collector.hasCaution {
                    Button("Cancel") { collector.confirming = false }.keyboardShortcut(.defaultAction)
                    Button("Move to Trash") { Task { await collector.moveToTrash() } }
                } else {
                    Button("Cancel") { collector.confirming = false }.keyboardShortcut(.cancelAction)
                    Button("Move to Trash") { Task { await collector.moveToTrash() } }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

private struct CautionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon.foregroundStyle(.yellow)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "12.4 GB collected" and "3 GB moved to the Trash" in the ledger's caption row.
struct CollectorCaption: View {
    let collector: Collector

    var body: some View {
        if !collector.items.isEmpty {
            Label("\(Format.bytes(collector.total)) collected", systemImage: "tray.full")
                .foregroundStyle(.secondary)
        }
        if collector.trashedBytes > 0 {
            Label("\(Format.bytes(collector.trashedBytes)) in the Trash", systemImage: "trash")
                .foregroundStyle(.secondary)
                .help("Still used until the Trash is emptied.")
        }
    }
}

/// Drags and drops carry an address, never a file. SwiftUI's drag source for a file URL (`draggable(URL)`, or an
/// item provider made from a URL) can copy the whole file or folder into `~/Library/Caches/com.apple.SwiftUI.Drag-*`
/// and leave it there (docs/phases/dev-space.md). So list rows drag their path as plain text, the map drags
/// through AppKit, and drops read the URL data only. `DragCopyTests` holds that.
enum FileDrops {
    static let types: [UTType] = [.fileURL, .utf8PlainText]

    /// What a list row puts on the drag: its path as text. SwiftUI has no file to copy.
    nonisolated static func provider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { done in
            done(Data(url.path.utf8), nil)
            return nil
        }
        return provider
    }

    /// The files in a drop: file URLs from Finder and the map, paths as text from the list. Only the address is
    /// read; the files themselves are never opened.
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        func data(_ provider: NSItemProvider, _ type: UTType) async -> Data? {
            guard provider.hasItemConformingToTypeIdentifier(type.identifier) else { return nil }
            return await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    done.resume(returning: data)
                }
            }
        }
        var urls: [URL] = []
        for provider in providers {
            if let data = await data(provider, .fileURL), let url = URL(dataRepresentation: data, relativeTo: nil),
               url.isFileURL {
                urls.append(url)
            } else if let data = await data(provider, .utf8PlainText) {
                let path = String(decoding: data, as: UTF8.self)
                if path.hasPrefix("/"), !path.contains("\n") { urls.append(URL(fileURLWithPath: path)) }
            }
        }
        return urls
    }
}
