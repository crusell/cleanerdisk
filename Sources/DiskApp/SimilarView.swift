import AppKit
import DiskCore
import DiskDupes
import SwiftUI

/// Similar photos (PLAN 2.6, 4.4, 4.10): from the Photos library or from folders of the scan.
struct SimilarTab: View {
    let dupes: DupesModel

    var body: some View {
        @Bindable var similar = dupes.similar
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Picker("Source", selection: Binding(get: { similar.source ?? .folders },
                                                    set: { source in Task { await similar.select(source) } })) {
                    ForEach(SimilarModel.Source.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if similar.source == .folders { ScopeLine(dupes: dupes) }
                Spacer()
                Picker("Match", selection: Binding(get: { similar.match },
                                                   set: { match in Task { await similar.change(match: match) } })) {
                    Text("Stricter").tag(Match.stricter)
                    Text("Balanced").tag(Match.balanced)
                    Text("Looser").tag(Match.looser)
                }
                .fixedSize()
                .help("How alike photos must be to be grouped")
                FindButton(running: similar.isRunning, enabled: canFind(similar),
                           find: { dupes.exactScope().map { similar.start(scope: $0) } }, stop: similar.stop)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            status(similar)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
            content(similar)
        }
        .onAppear { similar.opened() }
        .sheet(item: $similar.comparing) { item in
            if let group = similar.groups.first(where: { $0.id == item.group }) {
                CompareSheet(similar: similar, group: group, member: item.member) { similar.comparing = nil }
            }
        }
    }

    private func canFind(_ similar: SimilarModel) -> Bool {
        similar.source == .library ? similar.access == .granted : dupes.scope != nil
    }

    @ViewBuilder private func status(_ similar: SimilarModel) -> some View {
        let count = similar.groups.count
        let groups = count == 1 ? "1 group" : "\(count) groups"
        let library = similar.source == .library
        switch similar.state {
        case .idle where library && similar.access != .granted:
            EmptyView()
        case .idle:
            Text(library ? "Compares the small previews Photos keeps on this Mac. Nothing is downloaded from iCloud."
                : "Photos libraries are skipped here. Choose Photos library to look in yours.")
        case .listing: Text(library ? "Listing photos…" : "Listing photos in the folder…")
        case .reading(let done, let total): Text("Reading photos… \(done) of \(total)")
        case .done, .stopped:
            HStack(spacing: 4) {
                if similar.state == .stopped { Text("Stopped.") }
                Text(library ? "\(groups)." : "\(groups). \(Format.bytes(similar.groups.reduce(0) { $0 + $1.frees })) can be freed.")
                if library && similar.iCloudOnly > 0 {
                    Text(similar.iCloudOnly == 1 ? "1 photo is only in iCloud and was not compared."
                        : "\(similar.iCloudOnly) photos are only in iCloud and were not compared.")
                }
            }
        }
    }

    @ViewBuilder private func content(_ similar: SimilarModel) -> some View {
        if similar.source == .library && similar.access == .denied {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled").font(.largeTitle).foregroundStyle(.tertiary)
                Text("CleanerDisk has no access to your Photos library.").foregroundStyle(.secondary)
                Text("You can allow it in System Settings › Privacy & Security › Photos.").foregroundStyle(.secondary)
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if similar.source == .library && similar.access == .notDetermined {
            DupesMessage(symbol: "photo.on.rectangle.angled", text: "Waiting for access to Photos…")
        } else if let failure = similar.failure {
            DupesMessage(symbol: "exclamationmark.triangle", text: failure)
        } else if similar.groups.isEmpty {
            switch similar.state {
            case .idle:
                DupesMessage(symbol: "photo.stack", text: "To compare photos, CleanerDisk has to read them. "
                    + "It does that on this Mac and only when you press Find.")
            case .listing, .reading: DupesMessage(symbol: "hourglass", text: "Comparing photos…")
            case .done, .stopped: DupesMessage(symbol: "checkmark.circle", text: "No similar photos found here.")
            }
        } else {
            // One vertical scroll; each group wraps its photos into rows instead of scrolling sideways, which a mouse
            // wheel cannot do and which caught the list's own scrolling.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(similar.groups) { group in
                        SimilarGroupRow(dupes: dupes, group: group) { similar.comparing = .init(group: group.id, member: $0) }
                            .padding(.horizontal, 16)
                        Divider().padding(.leading, 16)
                    }
                }
            }
        }
    }
}

private struct SimilarGroupRow: View {
    let dupes: DupesModel
    let group: SimilarModel.Group
    let compare: (Int) -> Void
    @State private var confirmDelete = false

    var body: some View {
        let similar = dupes.similar
        let library = similar.source == .library
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(group.members.count) photos").font(.headline)
                Text(group.keeperReason).foregroundStyle(.secondary)
                Spacer()
                if !library { Text("frees \(Format.bytes(group.frees))").monospacedDigit() }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 124, maximum: 124), spacing: 10, alignment: .top)],
                      alignment: .leading, spacing: 10) {
                ForEach(Array(group.members.enumerated()), id: \.element.id) { index, member in
                    Button { compare(index) } label: {
                        PhotoTile(similar: similar, member: member, isKeeper: index == group.keeper)
                    }
                    .buttonStyle(.plain)
                    .help(index == group.keeper ? group.keeperReason : "Compare with the kept photo")
                }
            }
            HStack {
                if library {
                    Button("Move the others to Recently Deleted…") { confirmDelete = true }
                        .disabled(group.others.isEmpty)
                } else {
                    Button("Add the others to the collector") { Task { await dupes.collect(group.others.map(\.id)) } }
                        .disabled(!dupes.canCollect || group.others.isEmpty)
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 12)
        .alert("Move \(group.others.count) photos to Recently Deleted?", isPresented: $confirmDelete) {
            Button("Continue") { Task { await similar.moveToRecentlyDeleted(group) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(similar.iCloudNote) They stay in Recently Deleted in Photos for 30 days.")
        }
    }
}

/// A thumbnail with its pixel size and the Keep mark.
private struct PhotoTile: View {
    let similar: SimilarModel
    let member: SimilarModel.Member
    let isKeeper: Bool

    var body: some View {
        VStack(spacing: 4) {
            Thumbnail(similar: similar, member: member, side: 120)
                .overlay(alignment: .topLeading) {
                    if isKeeper {
                        Text("Keep").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.tint, in: .capsule).foregroundStyle(.white).padding(4)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(isKeeper ? Color.accentColor : .clear, lineWidth: 2)
                }
            Text("\(member.photo.pixelWidth) × \(member.photo.pixelHeight)").font(.caption).monospacedDigit()
            if let kept = member.alwaysKept {
                Text(kept).font(.caption2).foregroundStyle(.secondary)
            } else if member.asset == nil {
                Text(Format.bytes(member.photo.size)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 124)
    }
}

/// A thumbnail made off the main thread.
struct Thumbnail: View {
    let similar: SimilarModel
    let member: SimilarModel.Member
    let side: CGFloat
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: 6))
        .task(id: member.id) { image = await similar.thumbnail(member, side: Int(side * scale)) }
    }
}

/// Keeper and selection side by side (PLAN 2.6).
private struct CompareSheet: View {
    let similar: SimilarModel
    let group: SimilarModel.Group
    let member: Int
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                side(group.keeper, title: "Kept")
                if member != group.keeper { side(member, title: "This one") }
            }
            HStack {
                Text(group.keeperReason).foregroundStyle(.secondary)
                Spacer()
                if member != group.keeper {
                    Button("Keep This One Instead") {
                        similar.keep(member, in: group.id)
                        close()
                    }
                }
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
    }

    private func side(_ index: Int, title: String) -> some View {
        let m = group.members[index]
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Thumbnail(similar: similar, member: m, side: 420)
            Text("\(m.photo.pixelWidth) × \(m.photo.pixelHeight) pixels"
                + (m.asset == nil ? " · \(Format.bytes(m.photo.size))" : "")).monospacedDigit()
            Text(m.photo.captureDate.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
            if m.asset == nil {
                Text((m.id as NSString).lastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else if let kept = m.alwaysKept {
                Text(kept).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 420)
    }
}
