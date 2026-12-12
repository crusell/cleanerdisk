import Foundation

/// Who is running the app and where their places are: the inputs to `KnownPlaces` and `Safety`.
/// All paths are display paths (such as "/Users/anna", "/private/var/folders/xy/T"), with no trailing "/".
public struct HomeContext: Sendable {
    public var home: String
    public var uid: UInt32
    /// `$TMPDIR` with symlinks resolved.
    public var tmpDir: String
    /// Where `claude-<uid>` scratch folders live.
    public var tmpRoot: String
    /// CleanerDisk's own bundle, when it runs from one.
    public var appPath: String?
    /// A `claude` process or the Claude app is running (PLAN 4.6).
    public var claudeRunning: Bool

    public init(home: String, uid: UInt32, tmpDir: String, tmpRoot: String = "/private/tmp", appPath: String? = nil,
                claudeRunning: Bool = false) {
        self.home = Path.trimmed(home)
        self.uid = uid
        self.tmpDir = Path.trimmed(tmpDir)
        self.tmpRoot = Path.trimmed(tmpRoot)
        self.appPath = appPath.map(Path.trimmed)
        self.claudeRunning = claudeRunning
    }

    /// A pattern with `~`, `$TMPDIR`, `$TMPROOT` and `<uid>` replaced.
    func expand(_ pattern: String) -> String {
        var p = pattern
        if p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() }
        return p.replacingOccurrences(of: "$TMPDIR", with: tmpDir)
            .replacingOccurrences(of: "$TMPROOT", with: tmpRoot)
            .replacingOccurrences(of: "<uid>", with: String(uid))
    }
}

/// A compiled path pattern. Positions are bits (patterns are short): bit `i` set means part `i` is next to match,
/// and bit `parts.count` means the whole pattern matched.
struct Pattern {
    typealias States = UInt64
    let parts: [Substring]
    let isGlob: [Bool]
    private let deep: [Int]
    private let deepMask: States

    init(_ pattern: String) {
        let parts = Path.parts(pattern)
        self.parts = parts
        isGlob = parts.map(Path.isGlob)
        deep = parts.indices.filter { parts[$0] == "**" }
        deepMask = deep.reduce(0) { $0 | 1 << $1 }
    }

    /// Adds the positions reachable by letting `**` match nothing.
    func closure(_ states: States) -> States {
        var all = states
        for i in deep where all & (1 << i) != 0 { all |= 1 << (i + 1) }
        return all
    }

    func complete(_ states: States) -> Bool { closure(states) & (1 << parts.count) != 0 }

    /// The positions reachable after one more part. `matches(i)` says whether the part matches part `i`.
    func step(_ states: States, _ matches: (Int) -> Bool) -> States {
        var next: States = 0
        var rest = closure(states)
        while rest != 0 {
            let i = rest.trailingZeroBitCount
            rest &= rest - 1
            guard i < parts.count else { continue }
            if deepMask & (1 << i) != 0 { next |= 1 << i } else if matches(i) { next |= 1 << (i + 1) }
        }
        return next
    }

    func states(after path: [Substring]) -> States {
        path.reduce(1) { states, part in step(states) { Path.glob(parts[$0], part) } }
    }
}

/// Path patterns: absolute, split on "/". A part may hold `*` and `?` globs; a part of `**` matches any number of parts.
enum Path {
    static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    static func parts(_ path: String) -> [Substring] {
        path.split(separator: "/", omittingEmptySubsequences: true)
    }

    static func glob(_ pattern: Substring, _ name: Substring) -> Bool {
        if !pattern.contains("*") && !pattern.contains("?") { return pattern == name }
        return fnmatch(String(pattern), String(name), 0) == 0
    }

    /// Whole path against whole pattern.
    static func matches(_ path: String, _ pattern: String) -> Bool {
        let p = Pattern(pattern)
        return p.complete(p.states(after: parts(path)))
    }

    static func isGlob(_ part: Substring) -> Bool { part.contains("*") || part.contains("?") }

    /// The path is above whatever the pattern matches, judged by the pattern's parts before its first glob.
    /// Deeper paths need the tree to tell (`Tree.holdsNeverOffer`).
    static func holds(_ path: String, _ pattern: String) -> Bool {
        let p = parts(pattern)
        let fixed = p.prefix { !isGlob($0) }
        let q = parts(path)
        return q.count <= fixed.count && q.count < p.count && fixed.starts(with: q)
    }

    /// The path, its parent and so on up to "/".
    static func selfAndAncestors(_ path: String) -> [String] {
        var result = [trimmed(path)]
        while let last = result.last, last != "/", let cut = last.lastIndex(of: "/") {
            result.append(cut == last.startIndex ? "/" : String(last[..<cut]))
        }
        return result
    }

    /// `path` equals `folder` or is inside it.
    static func isWithin(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }
}
