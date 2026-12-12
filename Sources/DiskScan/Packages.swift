/// Folders that Finder shows as one item (bundles and packages), known by extension. Their inside is skipped by the
/// duplicate searches (PLAN 4.3, 4.4). A fixed list: no Launch Services lookup per folder while scanning.
enum Packages {
    static let extensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "prefpane", "saver", "qlgenerator", "mdimporter",
        "component", "vst", "vst3", "photoslibrary", "musiclibrary", "tvlibrary", "aplibrary", "imovielibrary",
        "fcpbundle", "logicx", "band", "pages", "numbers", "key", "rtfd", "xcodeproj", "xcworkspace", "playground",
        "xcarchive", "dsym", "docset", "scptd", "wdgt", "pkg", "mpkg", "sparsebundle", "backupbundle",
        "photolibrary", "lrlibrary", "lrdata", "dvdmedia", "mlmodelc",
    ]

    /// True for a folder name with a package extension, such as "Photos Library.photoslibrary".
    static func isPackage(_ name: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let dot = name.lastIndex(of: 46), dot > 0, name.count - dot - 1 <= 16 else { return false }
        let ext = String(decoding: UnsafeBufferPointer(rebasing: name[(dot + 1)...]), as: UTF8.self).lowercased()
        return extensions.contains(ext)
    }
}
