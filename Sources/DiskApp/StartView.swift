import DiskCore
import DiskScan
import SwiftUI
import UniformTypeIdentifiers

/// Shown at launch and when no scan is open (PLAN 2.2).
struct StartView: View {
    let app: AppModel
    @State private var selected: String?
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Choose a disk to look at")
                .font(.title2.weight(.semibold))
            List(app.volumes, id: \.path, selection: $selected) { volume in
                VolumeRow(volume: volume) { app.scan(volume) }
                    .padding(.vertical, 6)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(width: 560, height: CGFloat(min(max(app.volumes.count, 1), 5)) * 62 + 12)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onKeyPress(.return) {
                guard let volume = app.volumes.first(where: { $0.path == selected }) else { return .ignored }
                app.scan(volume)
                return .handled
            }
            HStack(spacing: 10) {
                Button("Choose folder…") { app.chooseFolder() }
                Text("or drop a folder here").foregroundStyle(.secondary)
            }
            if !app.fullDiskAccess {
                Button("Some folders will be skipped. Allow full access…") { app.openFullDiskAccessSettings() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            if let error = app.error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if dropping { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: 2).padding(12) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.hasDirectoryPath else { return }
                Task { @MainActor in app.scan(folder: url.path) }
            }
            return true
        }
        .onAppear { selected = app.volumes.first?.path }
    }
}

private struct VolumeRow: View {
    let volume: Volume
    let scan: () -> Void

    var body: some View {
        let f = volume.figures
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: volume.path))
                .resizable()
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 5) {
                Text(volume.name).font(.headline)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(Color.accentColor)
                            .frame(width: proxy.size.width * CGFloat(f.capacity - min(f.available, f.capacity))
                                / CGFloat(max(f.capacity, 1)))
                    }
                }
                .frame(height: 5)
                Text("\(Format.bytes(f.available)) free of \(Format.bytes(f.capacity))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Scan", action: scan)
        }
    }
}
