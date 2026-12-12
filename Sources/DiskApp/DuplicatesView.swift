import AppKit
import DiskCore
import DiskDupes
import SwiftUI

/// Duplicates (PLAN 2.6): Exact copies and Similar photos. Nothing runs until Find is pressed.
struct DuplicatesView: View {
    let map: MapModel

    var body: some View {
        @Bindable var dupes = map.dupes
        VStack(spacing: 0) {
            Picker("Duplicates", selection: $dupes.tab) {
                ForEach(DupesModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.bottom, 10)
            switch dupes.tab {
            case .exact: ExactTab(dupes: dupes)
            case .similar: SimilarTab(dupes: dupes)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await dupes.loadScope() }
    }
}

/// "Looking in: your home folder" and Change… (PLAN 2.6).
struct ScopeLine: View {
    let dupes: DupesModel

    var body: some View {
        HStack(spacing: 6) {
            Text("Looking in:").foregroundStyle(.secondary)
            Text(dupes.scope?.title ?? "…").lineLimit(1)
            Button("Change…") { dupes.chooseScope() }.controlSize(.small).disabled(dupes.isSearching)
        }
    }
}

/// Find or Stop.
struct FindButton: View {
    let running: Bool
    let enabled: Bool
    let find: () -> Void
    let stop: () -> Void

    var body: some View {
        if running {
            Button("Stop", action: stop).keyboardShortcut(".", modifiers: .command)
        } else {
            Button("Find", action: find).buttonStyle(.borderedProminent).disabled(!enabled)
        }
    }
}

/// A centred message for the empty states.
struct DupesMessage: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Exact copies

private struct ExactTab: View {
    let dupes: DupesModel
    @State private var confirmAll = false

    var body: some View {
        let exact = dupes.exact
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ScopeLine(dupes: dupes)
                Spacer()
                Picker("Smallest size", selection: Binding(get: { exact.minSize }, set: { exact.minSize = $0 })) {
                    ForEach(ExactModel.sizes, id: \.bytes) { Text($0.title).tag($0.bytes) }
                }
                .fixedSize()
                .disabled(exact.state == .running)
                FindButton(running: exact.state == .running, enabled: dupes.scope != nil,
                           find: { dupes.exactScope().map(exact.start) }, stop: exact.stop)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            HStack {
                status(exact)
                Spacer()
                if !exact.groups.isEmpty {
                    Button("Add the others in all groups…") { confirmAll = true }
                        .controlSize(.small)
                        .disabled(!dupes.canCollect)
                        .help(dupes.canCollect ? "" : "The collector is not available")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 6)
            if exact.groups.isEmpty {
                switch exact.state {
                case .idle:
                    DupesMessage(symbol: "square.on.square", text: "To find copies, CleanerDisk has to read the files. "
                        + "It does that on this Mac and only when you press Find.")
                case .running: DupesMessage(symbol: "hourglass", text: "Comparing files…")
                case .done, .stopped: DupesMessage(symbol: "checkmark.circle", text: "No copies found here.")
                }
            } else {
                List(exact.groups) { group in ExactGroupRow(dupes: dupes, group: group) }
                    .listStyle(.inset)
            }
        }
        .confirmationDialog("Add \(exact.otherCount) copies, \(Format.bytes(exact.frees)), to the collector?",
                            isPresented: $confirmAll) {
            Button("Add to Collector") { Task { await dupes.collect(exact.groups.flatMap { $0.others.map(\.path) }) } }
        } message: {
            Text("One copy in each group stays.")
        }
    }

    @ViewBuilder private func status(_ exact: ExactModel) -> some View {
        let count = exact.groups.count
        let groups = count == 1 ? "1 group" : "\(count) groups"
        Group {
            switch exact.state {
            case .idle: Text("Skips ~/Library, hidden folders, the inside of packages and files in iCloud.")
            case .running: Text("Reading files… \(groups) so far, \(Format.bytes(exact.frees)) can be freed.")
            case .done: Text("\(groups). \(Format.bytes(exact.frees)) can be freed.")
            case .stopped: Text("Stopped. \(groups), \(Format.bytes(exact.frees)) can be freed.")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

private struct ExactGroupRow: View {
    let dupes: DupesModel
    let group: ExactModel.Group

    var body: some View {
        let expanded = dupes.exact.expanded.contains(group.id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if expanded { dupes.exact.expanded.remove(group.id) } else { dupes.exact.expanded.insert(group.id) }
            } label: {
                HStack {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 12).foregroundStyle(.secondary)
                    Image(nsImage: Icons.icon(name: (group.group.copies[group.keeper].path as NSString).lastPathComponent,
                                              flags: []))
                        .resizable().frame(width: 20, height: 20)
                    Text((group.group.copies[group.keeper].path as NSString).lastPathComponent).lineLimit(1)
                    Text("\(group.group.copies.count) copies of \(Format.bytes(group.group.size))").foregroundStyle(.secondary)
                    Spacer()
                    Text("frees \(group.group.sharesStorage ? "at least " : "")\(Format.bytes(group.frees))")
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(Array(group.group.copies.enumerated()), id: \.element.id) { index, copy in
                    CopyRow(dupes: dupes, group: group, index: index, copy: copy)
                }
                if group.group.sharesStorage {
                    Text("These copies share storage; removing them frees less than their size.")
                        .font(.callout).foregroundStyle(.secondary).padding(.leading, 18)
                }
                Button("Add the others to the collector") { Task { await dupes.collect(group.others.map(\.path)) } }
                    .controlSize(.small)
                    .disabled(!dupes.canCollect)
                    .padding(.leading, 18)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CopyRow: View {
    let dupes: DupesModel
    let group: ExactModel.Group
    let index: Int
    let copy: DupeCopy

    var body: some View {
        let isKeeper = index == group.keeper
        let local = LocalFile.isLocal(copy.path)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if isKeeper {
                Label("Keep", systemImage: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.tint, in: .capsule)
                    .help(group.reason)
                    .frame(width: 92)
            } else {
                Button("Keep instead") { dupes.exact.keep(index, in: group.id) }.controlSize(.small).frame(width: 92)
                    .help("Keep this copy instead")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(dupes.shortPath(copy.path)).lineLimit(1).truncationMode(.middle)
                Text("Created \(copy.created.formatted(date: .abbreviated, time: .shortened)) · "
                    + "Modified \(copy.modified.formatted(date: .abbreviated, time: .shortened))"
                    + (isKeeper ? " · \(group.reason)" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(local ? "Compare" : "In the cloud") {
                let keeper = group.group.copies[group.keeper].path
                QuickLook.shared.show((isKeeper ? [copy.path] : [keeper, copy.path]).map { URL(fileURLWithPath: $0) })
            }
            .controlSize(.small)
            .disabled(!local)
            .help("Quick Look the kept copy and this one")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: copy.path)])
            } label: { Image(systemName: "magnifyingglass") }
                .controlSize(.small)
                .help("Reveal in Finder")
        }
        .padding(.leading, 18)
    }
}
