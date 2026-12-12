import AppKit
import DiskCore
import DiskScan

/// Hidden flags that measure the app, print one JSON line and exit (PLAN 7).
///   --bench-launch               process start to the window's first frame
///   --bench-snapshot [--nodes N] layout for 1,000 random folders of an in-memory tree (default 10 million nodes)
///   --bench-hit                  hit tests at a million random points on a map of thousands of slices
///   --bench-scan <path> [--workers N] [--readdir]  (for the startup disk pass /System/Volumes/Data)
///                                scans a folder or volume: time, entries per second, first slices, memory, not read;
///                                for a volume root also the ledger
enum Bench {
    private static let arguments = CommandLine.arguments

    /// Benchmarks that need no window run before the app starts.
    static func runWithoutWindow() {
        if arguments.contains("--bench-snapshot") {
            snapshot(nodes: argument(after: "--nodes").flatMap(Int.init) ?? 10_000_000)
        }
        if arguments.contains("--bench-hit") { hit() }
        if let path = argument(after: "--bench-scan") {
            let options = DiskScanner.Options(workers: argument(after: "--workers").flatMap(Int.init) ?? DiskScanner.internalWorkers,
                                          forceReaddir: arguments.contains("--readdir"))
            Task.detached { await scan(path, options: options) }
            dispatchMain()
        }
    }

    private static func argument(after flag: String) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    nonisolated private static func finish(_ result: [String: Any], ok: Bool = true) -> Never {
        let data = try! JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
        print(String(decoding: data, as: UTF8.self))
        exit(ok ? 0 : 1)
    }

    nonisolated private static func ms(since start: ContinuousClock.Instant) -> Double {
        (ContinuousClock.now - start) / .milliseconds(1)
    }

    private static func percentile(_ sorted: [Double], _ p: Int) -> Double { sorted[(sorted.count - 1) * p / 100] }

    // MARK: Launch

    /// Called once the window is ordered front. The first display link callback comes with the first frame.
    static func launched(_ window: NSWindow) {
        guard arguments.contains("--bench-launch"), let view = window.contentView else { return }
        let link = view.displayLink(target: FrameWatcher.shared, selector: #selector(FrameWatcher.frame))
        link.add(to: .main, forMode: .common)
        // A locked screen or a hidden window draws no frames.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(["bench": "launch", "presented": false], ok: false) }
    }

    private final class FrameWatcher: NSObject {
        static let shared = FrameWatcher()
        @objc func frame() {
            let ms = Date.now.timeIntervalSince(processStart()) * 1000
            finish(["bench": "launch", "ms": ms, "presented": true], ok: ms < 200)
        }
    }

    private static func processStart() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1e6)
    }

    // MARK: Tree

    nonisolated private static func footprint() -> Double {
        var info = rusage_info_v4()
        withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return Double(info.ri_phys_footprint) / 1_048_576
    }

    private static func snapshot(nodes: Int) -> Never {
        let before = footprint()
        let start = ContinuousClock.now
        let tree = SyntheticTree.make(nodes: nodes)
        let buildMs = ms(since: start)
        let mbPerMillion = (footprint() - before) / (Double(nodes) / 1_000_000)
        let folders = (0..<NodeID(tree.count)).filter { tree.flags($0).isFolder }
        let geometry = SunburstGeometry(radius: 400)
        var random = SystemRandomNumberGenerator()
        var times: [Double] = [], arcs = 0
        for _ in 0..<1000 {
            let focus = folders.randomElement(using: &random)!
            let t0 = ContinuousClock.now
            let snapshot = tree.snapshot(focus: focus, geometry: geometry)
            times.append(ms(since: t0))
            arcs = max(arcs, snapshot.arcs.count)
        }
        times.sort()
        let t0 = ContinuousClock.now
        let root = tree.snapshot(focus: 0, geometry: geometry)
        let rootMs = ms(since: t0)
        let p95 = percentile(times, 95)
        finish(["bench": "snapshot", "nodes": tree.count, "build_ms": buildMs, "mb_per_million": mbPerMillion,
                "median_ms": percentile(times, 50), "p95_ms": p95, "max_ms": times.last!, "max_arcs": arcs,
                "root_ms": rootMs, "root_arcs": root.arcs.count],
               ok: p95 < 4 && mbPerMillion < 64)
    }

    /// On a broad tree, so the map has thousands of slices: six folders deep, four entries in each folder.
    private static func hit() -> Never {
        var random = SystemRandomNumberGenerator()
        let tree = Tree(rootName: "Broad")
        var level: [NodeID] = [0]
        for depth in 1...6 {
            var next: [NodeID] = []
            for folder in level {
                var batch = DirBatch(parent: folder)
                for i in 0..<4 {
                    if depth < 6 {
                        batch.append(name: "folder \(i)", flags: .folder)
                    } else {
                        batch.append(name: "file \(i)", flags: [], allocated: UInt64.random(in: 4096...10_000_000, using: &random))
                    }
                }
                next += tree.append(batch)
            }
            level = next
        }
        let geometry = SunburstGeometry(radius: 400)
        let snapshot = tree.snapshot(focus: 0, geometry: geometry)
        let points = (0..<1_000_000).map { _ in
            (Double.random(in: -420...420, using: &random), Double.random(in: -420...420, using: &random))
        }
        var times = [Double](repeating: 0, count: points.count)
        var hits = 0
        for (i, (x, y)) in points.enumerated() {
            let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            if snapshot.hit(x: x, y: y) != nil { hits += 1 }
            times[i] = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1000
        }
        times.sort()
        let p99 = percentile(times, 99)
        finish(["bench": "hit", "arcs": snapshot.arcs.count, "points": points.count, "hits": hits,
                "median_us": percentile(times, 50), "p99_us": p99, "max_us": times.last!], ok: p99 < 50)
    }
}

// MARK: Scan

extension Bench {
    nonisolated private static func scan(_ path: String, options: DiskScanner.Options) async -> Never {
        let before = footprint()
        let resolved = realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } ?? path
        let store = TreeStore(rootName: resolved)
        let scanner: DiskScanner
        do { scanner = try DiskScanner(root: path, store: store, options: options) } catch {
            finish(["bench": "scan", "error": String(cString: strerror(error.errno))], ok: false)
        }
        let start = ContinuousClock.now
        let cpuStart = cpuSeconds()
        // As the map would: ask for snapshots while the scan runs, and note when the first slices appear.
        let firstSlices = Task.detached { () -> Double? in
            while !Task.isCancelled {
                if await !store.snapshot(focus: 0, geometry: SunburstGeometry(radius: 400)).arcs.isEmpty {
                    return ms(since: start)
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return nil
        }
        let result = await scanner.run()
        let seconds = ms(since: start) / 1000
        let cpu = cpuSeconds() - cpuStart
        firstSlices.cancel()
        let firstMs = await firstSlices.value
        let entries = result.entries
        let mbPerMillion = (footprint() - before) / max(Double(entries) / 1_000_000, 1e-9)
        let paths = DisplayPaths()
        var notRead: [String] = []
        for item in result.notRead.prefix(20) {
            notRead.append(paths.display(await store.path(item.id)) + ": " + String(cString: strerror(item.error)))
        }
        var output: [String: Any] = [
            "bench": "scan", "root": scanner.root, "workers": options.workers, "readdir": result.usedReaddir,
            "entries": entries, "seconds": seconds, "cpu_seconds": cpu, "entries_per_second": Double(entries) / seconds,
            "allocated_bytes": result.allocated, "first_slices_ms": firstMs ?? -1, "mb_per_million": mbPerMillion,
            "not_read_count": result.notRead.count, "not_read_first": notRead,
        ]
        if let volume = Volumes.list().first(where: { $0.scanRoot == scanner.root }) {
            let ledger = Ledger(volume: volume.figures, scanned: result.allocated)
            let ledgerJSON: [String: Any] = [
                "capacity": ledger.capacity, "found": ledger.found, "not_read": ledger.notRead,
                "other_volumes": ledger.otherVolumes, "free": ledger.free, "purgeable": ledger.purgeable,
                "counted_twice": ledger.countedTwice, "sums_to_capacity": ledger.total == ledger.capacity,
            ]
            output["ledger"] = ledgerJSON
        }
        finish(output)
    }

    /// User and system time of the whole process: the scan's own work, without time spent waiting on the disk.
    nonisolated private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
