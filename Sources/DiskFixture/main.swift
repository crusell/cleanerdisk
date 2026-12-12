import Foundation

// Writes fixture trees for the scanner tests and the perf gate (PLAN 7, 8). Deterministic from the seed.
//   DiskFixture --tree 1m [--out build/fixtures/tree-1m] [--seed 1]
// A tree of N files has N/10 folders, at most 12 deep, file sizes skewed towards small. Writes <out>.json beside the
// tree with the counts, and leaves a finished tree alone.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func argument(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

/// "1m" is a million, "10k" ten thousand.
func count(_ text: String) -> Int? {
    let multiplier = ["k": 1_000, "m": 1_000_000][text.suffix(1).lowercased()]
    guard let n = Int(multiplier == nil ? text : String(text.dropLast())) else { return nil }
    let (product, overflow) = n.multipliedReportingOverflow(by: multiplier ?? 1)
    return overflow ? nil : product
}

/// Same generator as DiskCore's SyntheticTree; copied so the fixture tool stays free of the app's libraries.
struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

guard let label = argument(after: "--tree"), let files = count(label), files > 0 else {
    fail("usage: DiskFixture --tree <count, such as 1m> [--out <folder>] [--seed <n>]")
}
let out = URL(fileURLWithPath: argument(after: "--out") ?? "build/fixtures/tree-\(label)")
let manifest = out.appendingPathExtension("json")
var random = SplitMix(state: argument(after: "--seed").flatMap(UInt64.init) ?? 1)
let fm = FileManager.default
if fm.fileExists(atPath: manifest.path) {
    print("\(out.path) exists")
    exit(0)
}

try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
let free = try out.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
    .volumeAvailableCapacity ?? 0
guard free >= 20_000_000_000 else { fail("Less than 20 GB free; not writing fixtures.") }
// Without a manifest the folder is a tree left half written, or not ours at all: never delete it.
guard !fm.fileExists(atPath: out.path) else { fail("\(out.path) exists without \(manifest.lastPathComponent); remove it first.") }
try fm.createDirectory(at: out, withIntermediateDirectories: false)

// Folders: a chain twelve deep first, then each under a random earlier folder that is less than twelve deep.
let maxDepth = 12
let folderCount = max(files / 10, maxDepth)
var paths = [out.path]
var depths = [0]
var shallow = [0]  // folders that may take a subfolder
for i in 1...folderCount {
    let parent = i <= maxDepth ? i - 1 : shallow[Int(random.next() % UInt64(shallow.count))]
    paths.append(paths[parent] + "/folder \(i)")
    depths.append(depths[parent] + 1)
    if depths[i] < maxDepth { shallow.append(i) }
    guard mkdir(paths[i], 0o755) == 0 else { fail("mkdir \(paths[i]): \(String(cString: strerror(errno)))") }
}

// Files: a random folder each. One in ten empty, most up to 4 KB, a quarter up to 16 KB, a few up to 64 KB.
let sizes = (0..<files).map { _ -> Int in
    let roll = random.next() % 100
    let r = Int(random.next() % 65_536)
    switch roll {
    case 0..<10: return 0
    case 10..<70: return 1 + r % 4096
    case 70..<97: return 4097 + r % 12_288
    default: return 16_385 + r % 49_152
    }
}
let parents = (0..<files).map { _ in Int(random.next() % UInt64(paths.count)) }
let content = (0..<65_536).map { _ in UInt8(truncatingIfNeeded: random.next()) }
let folderPaths = paths
let workers = 8
DispatchQueue.concurrentPerform(iterations: workers) { worker in
    content.withUnsafeBytes { bytes in
        for i in stride(from: worker, to: files, by: workers) {
            let path = folderPaths[parents[i]] + "/file \(i).dat"
            let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
            guard fd >= 0, write(fd, bytes.baseAddress, sizes[i]) == sizes[i] else {
                fail("write \(path): \(String(cString: strerror(errno)))")
            }
            close(fd)
        }
    }
}

let summary: [String: Any] = ["files": files, "folders": folderCount, "maxDepth": depths.max()!,
                              "logicalBytes": sizes.reduce(0, +)]
try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys, .prettyPrinted]).write(to: manifest)
print("Wrote \(files) files in \(folderCount) folders to \(out.path)")
