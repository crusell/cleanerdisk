import Foundation

/// One Known space row found in a scanned tree. Sizes only; contents are never read.
public struct KnownMatch: Sendable, Identifiable {
    public struct Item: Sendable, Equatable {
        public var id: NodeID
        public var path: String
        public var size: UInt64
    }

    public var place: KnownPlace
    public var node: NodeID
    public var path: String
    /// Allocated bytes; for `.filesOlderThanAYear` the old files only.
    public var size: UInt64
    /// What the row lists under itself (`KnownPlace.children`), largest first.
    public var children: [Item]

    public var id: NodeID { node }
}

extension Tree {
    /// Every known place in the tree. `rootPath` is the display path of the root node, such as "/" for the
    /// startup disk's Data volume. General rows under `minimumSize` are left out; Claude rows are kept when present.
    public func knownPlaces(rootPath: String, context: HomeContext, now: Date = Date(),
                            minimumSize: UInt64 = KnownPlaces.minimumSize, childLimit: Int = 20) -> [KnownMatch] {
        let rootPath = Path.trimmed(rootPath)
        let cutoff = UInt32(clamping: max(0, Int(now.timeIntervalSinceReferenceDate) - 365 * 86_400))
        var found: [KnownMatch] = []
        for place in KnownPlaces.all {
            var ids = place.patterns.flatMap { find(context.expand($0), rootPath: rootPath) }
            if place.id == "claudeVersions" {
                let keep = Set(KnownPlaces.olderVersions(ids.map(name)))
                ids.removeAll { !keep.contains(name($0)) }
            }
            for id in Set(ids) {
                let path = displayPath(id, rootPath: rootPath)
                var match = KnownMatch(place: place, node: id, path: path, size: allocated(id), children: [])
                switch place.children {
                case .none: break
                case .folders:
                    match.children = children(id).filter { flags($0).isFolder && !flags($0).contains(.removed) }.map(item)
                case .largestFiles:
                    match.children = files(under: id).map(item)
                case .filesOlderThanAYear:
                    match.children = files(under: id).filter { modified($0) < cutoff }.map(item)
                    match.size = match.children.reduce(0) { $0 + $1.size }
                }
                match.children.sort { $0.size > $1.size }
                match.children = Array(match.children.prefix(childLimit))
                if place.group == .claude || match.size >= minimumSize {
                    found.append(match)
                }

                func item(_ child: NodeID) -> KnownMatch.Item {
                    KnownMatch.Item(id: child, path: displayPath(child, rootPath: rootPath), size: allocated(child))
                }
            }
        }
        return found.sorted { $0.size != $1.size ? $0.size > $1.size : $0.path < $1.path }
    }

    func displayPath(_ id: NodeID, rootPath: String) -> String {
        let relative = ancestors(id).dropLast().map(name).reversed().joined(separator: "/")
        return relative.isEmpty ? rootPath : rootPath == "/" ? "/" + relative : rootPath + "/" + relative
    }

    private func files(under id: NodeID) -> [NodeID] {
        var result: [NodeID] = [], stack = [id]
        while let next = stack.popLast() {
            for child in children(next) where !flags(child).contains(.removed) {
                if flags(child).isFolder { stack.append(child) } else if flags(child).kind == .file { result.append(child) }
            }
        }
        return result
    }

    /// Nodes at or below `start` whose display path matches an absolute pattern, walking only the folders the
    /// pattern can still match.
    func find(_ pattern: String, rootPath: String, from start: NodeID = 0) -> [NodeID] {
        let p = Pattern(pattern)
        // Literal parts compare interned name offsets, so a `**` walk over a large tree decodes no names.
        let offsets = p.parts.map { names.find(String($0)) }
        let first = p.states(after: Path.parts(displayPath(start, rootPath: rootPath)))
        var result: [NodeID] = []
        var stack: [(NodeID, Pattern.States)] = first == 0 ? [] : [(start, first)]
        while let (folder, states) = stack.popLast() {
            if p.complete(states) { result.append(folder) }
            for child in children(folder) where !flags(child).contains(.removed) {
                var decoded: Substring?
                let next = p.step(states) { i in
                    if !p.isGlob[i] { return offsets[i] == nameOffset(child) }
                    if decoded == nil { decoded = Substring(name(child)) }
                    return Path.glob(p.parts[i], decoded!)
                }
                if next == 0 { continue }
                if flags(child).isFolder {
                    stack.append((child, next))
                } else if p.complete(next) {
                    result.append(child)
                }
            }
        }
        return result
    }

    /// Something inside the node is Claude's settings or memory (PLAN 4.6).
    func holdsNeverOffer(_ id: NodeID, rootPath: String, context: HomeContext) -> Bool {
        KnownPlaces.neverOffer.contains { find(context.expand($0), rootPath: rootPath, from: id).contains { $0 != id } }
    }
}
