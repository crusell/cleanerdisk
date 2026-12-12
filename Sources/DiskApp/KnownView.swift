import AppKit
import DiskCore
import DiskExplain
import DiskScan
import SwiftUI

/// Known space (PLAN 2.5): places whose purpose is known, largest first, with the Claude group (PLAN 4.6).
/// Nothing is ticked and there is no total.
struct KnownView: View {
    let app: AppModel
    let map: MapModel

    var body: some View {
        let known = map.known
        Group {
            if !known.loaded {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Known places are listed when the scan is done.").foregroundStyle(.secondary)
                }
            } else if known.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(.tertiary)
                    Text(KnownModel.emptyText).foregroundStyle(.secondary)
                }
            } else {
                List {
                    ForEach(known.sections) { section in
                        Section(section.title) {
                            ForEach(section.rows) { match in KnownRow(app: app, map: map, match: match) }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct KnownRow: View {
    let app: AppModel
    let map: MapModel
    let match: KnownMatch
    @State private var collecting = false
    /// Runaway task output is the likely culprit (PLAN 4.6), so those files show at once.
    @State private var expanded: Bool

    init(app: AppModel, map: MapModel, match: KnownMatch) {
        self.app = app
        self.map = map
        self.match = match
        _expanded = State(initialValue: match.place.children == .largestFiles)
    }

    var body: some View {
        let known = map.known
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: Icons.icon(name: (match.path as NSString).lastPathComponent, flags: .folder))
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(match.place.title).font(.headline)
                    Spacer()
                    Text(Format.bytes(match.size)).font(.headline.monospacedDigit())
                }
                Text(known.shortPath(match.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(known.sentence(match)).fixedSize(horizontal: false, vertical: true)
                ForEach(known.notes(match), id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                HStack(spacing: 8) {
                    if match.place.children != .filesOlderThanAYear {
                        Button("Show in Map") {
                            app.pane = .map
                            map.open(match.node)
                        }
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: match.path)])
                    }
                    if match.place.collectable {
                        Button("Add to Collector") {
                            guard let add = KnownModel.addToCollector else { return }
                            collecting = true
                            Task {
                                add(map, await known.collectable(match))
                                collecting = false
                            }
                        }
                        .disabled(KnownModel.addToCollector == nil || collecting)
                    }
                }
                .controlSize(.small)
                .padding(.top, 2)
                if !match.children.isEmpty { children }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var childrenTitle: String {
        switch match.place.children {
        case .largestFiles: "Largest files"
        case .folders: "Projects"
        case .filesOlderThanAYear: "Files"
        case .none: ""
        }
    }

    @ViewBuilder private var children: some View {
        Button {
            expanded.toggle()
        } label: {
            Label("\(childrenTitle) (\(match.children.count))", systemImage: expanded ? "chevron.down" : "chevron.right")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .font(.callout)
        if expanded {
            ForEach(match.children, id: \.id) { item in
                HStack {
                    Text(item.path.hasPrefix(match.path + "/") ? String(item.path.dropFirst(match.path.count + 1)) : item.path)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.leading, 18)
                .contextMenu {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                    }
                }
            }
        }
    }
}

/// The answer to "What is this?", floating over the map until closed (PLAN 4.8).
struct ExplainCard: View {
    let known: KnownModel

    var body: some View {
        if let explanation = known.explanation {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("What is \(explanation.name)?").font(.headline).lineLimit(1)
                    Spacer()
                    Button { known.explanation = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Close")
                }
                ExplainAnswer(answer: explanation.answer)
            }
            .padding(14)
            .frame(width: 340, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .padding(16)
        }
    }
}

/// An answer in the card or the hover card.
struct ExplainAnswer: View {
    let answer: KnownModel.Answer

    var body: some View {
        switch answer {
        case .asking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Asking Apple Intelligence on this Mac…").foregroundStyle(.secondary)
            }
        case .guess(let guess):
            Text(guess.text).fixedSize(horizontal: false, vertical: true)
            Text(guess.label).font(.caption).foregroundStyle(.secondary)
        case .known(let title, let sentence):
            Text(sentence).fixedSize(horizontal: false, vertical: true)
            Text("Part of \(title) in Known space").font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
        }
    }
}

/// Local Time Machine snapshots for the ledger's popovers (PLAN 2.3). `tmutil` runs once the popover opens.
struct SnapshotDates: View {
    @State private var dates: [Date]?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let dates {
                Text(dates.isEmpty ? LocalSnapshots.noSnapshotsText : LocalSnapshots.snapshotsText)
                ForEach(dates, id: \.self) { Text(LocalSnapshots.snapshotLine($0)).font(.caption).foregroundStyle(.secondary) }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task { dates = await Task.detached { LocalSnapshots.list() }.value }
    }
}
