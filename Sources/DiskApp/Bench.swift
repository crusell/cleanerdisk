import AppKit
import DiskCore
import DiskScan
import Metal
import Synchronization

/// Hidden flags that measure the app, print one JSON line and exit (PLAN 7).
///   --bench-launch               process start to the window's first frame
///   --bench-snapshot [--nodes N] layout for 1,000 random folders of an in-memory tree (default 10 million nodes)
///   --bench-hit                  hit tests at a million random points on a map of thousands of slices
///   --bench-scan <path> [--workers N] [--readdir]  (for the startup disk pass /System/Volumes/Data)
///                                scans a folder or volume: time, entries per second, first slices, memory, not read;
///                                for a volume root also the ledger
///   --bench-scan <path> --first-snapshot  the app scans the folder; time from scan start to the first frame with slices
///   --bench-frames               200 zooms on the real view, a broad in-memory tree of about 4,000 slices
///   --bench-idle <seconds>       CPU and frames with a map open and nothing happening
///   --bench-dupes [<folder>] [--min N] [--partial], --bench-photos <folder>   (BenchDupes.swift)
///   --bench-cloud-policy         whether the process-wide "never download from the cloud" policy is set (PLAN 4.7)
///   --bench-trash                1,000 files in a folder in the home folder to the Trash and back by Undo (PLAN 7)
public enum Bench {
    private static let arguments = CommandLine.arguments

    /// Benchmarks that need no window run before the app starts.
    public static func runWithoutWindow() {
        DupesBenchFlags.run(arguments)  // --bench-dupes, --bench-photos (BenchDupes.swift)
        if arguments.contains("--bench-cloud-policy") {
            finish(["bench": "cloud-policy", "applied": CloudPolicy.isApplied], ok: CloudPolicy.isApplied)
        }
        if arguments.contains("--bench-snapshot") {
            snapshot(nodes: argument(after: "--nodes").flatMap(Int.init) ?? 10_000_000)
        }
        if arguments.contains("--bench-hit") { hit() }
        if arguments.contains("--bench-trash") {
            Task { await trash() }
            dispatchMain()
        }
        if let path = argument(after: "--bench-scan"), !arguments.contains("--first-snapshot") {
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
    static func launched(_ window: NSWindow, model: AppModel) {
        if let path = argument(after: "--bench-scan"), arguments.contains("--first-snapshot") { firstSnapshot(path, model: model) }
        if arguments.contains("--bench-frames") { Task { await frames(window: window, model: model) } }
        if let seconds = argument(after: "--bench-idle").flatMap(Double.init) { Task { await idle(seconds, model: model) } }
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
        let tree = broadTree(fanouts: [4, 4, 4, 4, 4, 4], sizes: 4096...10_000_000)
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

// MARK: Map view

extension Bench {
    private static func firstSnapshot(_ path: String, model: AppModel) {
        model.scan(folder: path)
        guard let map = model.map else { finish(["bench": "first-snapshot", "error": model.error ?? ""], ok: false) }
        SunburstView.onFrame = { _, _, arcs in
            guard arcs > 0 else { return }
            let ms = (ContinuousClock.now - map.started) / .milliseconds(1)
            finish(["bench": "first-snapshot", "ms": ms, "arcs": arcs], ok: ms < 300)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { finish(["bench": "first-snapshot", "presented": false], ok: false) }
    }

    /// Folders `fanouts.count - 1` deep, files of random sizes at the last level.
    static func broadTree(fanouts: [Int], sizes: ClosedRange<UInt64>) -> Tree {
        var random = SystemRandomNumberGenerator()
        let tree = Tree(rootName: "Broad")
        var level: [NodeID] = [0]
        for (depth, fanout) in fanouts.enumerated() {
            var next: [NodeID] = []
            for folder in level {
                var batch = DirBatch(parent: folder)
                for i in 0..<fanout {
                    if depth < fanouts.count - 1 {
                        batch.append(name: "folder \(i)", flags: .folder)
                    } else {
                        batch.append(name: "file \(i)", flags: [], allocated: UInt64.random(in: sizes, using: &random))
                    }
                }
                next += tree.append(batch)
            }
            level = next
        }
        return tree
    }

    private static func showBenchMap(_ tree: sending Tree, window: NSWindow?, model: AppModel) async -> MapModel {
        window?.setContentSize(NSSize(width: 1600, height: 1000))
        model.showList = false
        let map = MapModel(store: TreeStore(tree: tree), root: "Bench", title: "Bench", isVolume: false, scanner: nil)
        model.map = map
        await map.settled()
        try? await Task.sleep(for: .milliseconds(500))
        return map
    }

    private static func screenLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private static func frames(window: NSWindow, model: AppModel) async {
        // About 4,000 slices at the bench window's size: near-equal sizes, so few merge into "smaller items".
        let map = await showBenchMap(broadTree(fanouts: [38, 3, 3, 2, 2, 1], sizes: 1_950_000...2_050_000),
                                     window: window, model: model)
        guard let root = map.snapshot, let child = root.arcs(ring: 1).first(where: { $0.flags.isFolder }) else {
            finish(["bench": "frames", "error": "no map"], ok: false)
        }
        var cpu: [Double] = [], gpu: [Double] = []
        let gpuTimes = Mutex<[Double]>([])
        var onscreen = !screenLocked()
        if onscreen {
            SunburstView.onFrame = { seconds, buffer, _ in
                cpu.append(seconds * 1000)
                buffer.addCompletedHandler { b in gpuTimes.withLock { $0.append((b.gpuEndTime - b.gpuStartTime) * 1000) } }
            }
            for i in 0..<200 {
                let before = SunburstView.framesDrawn
                if i % 2 == 0 { map.open(child.id) } else { map.up() }
                await map.settled()
                // Wait for the zoom to finish: no new frame for 100 ms.
                var last = -1
                while SunburstView.framesDrawn != last {
                    last = SunburstView.framesDrawn
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if i == 0, SunburstView.framesDrawn - before < 5 { onscreen = false; break }
            }
            SunburstView.onFrame = nil
            try? await Task.sleep(for: .milliseconds(200))
            gpu = gpuTimes.withLock { $0 }
        }
        if !onscreen {
            guard let renderer = await SunburstRenderer.shared.value else { finish(["bench": "frames", "error": "no Metal"], ok: false) }
            let inner = await map.store.snapshot(focus: child.id, geometry: root.geometry)
            (cpu, gpu) = await Task.detached { offscreenFrames(renderer, root, inner) }.value
        }
        cpu.sort(); gpu.sort()
        guard !cpu.isEmpty, !gpu.isEmpty else { finish(["bench": "frames", "error": "no frames"], ok: false) }
        let worst = max(gpu.last!, cpu.last!)
        finish(["bench": "frames", "rendered": onscreen ? "screen" : "offscreen", "arcs": root.arcs.count,
                "frames": cpu.count, "cpu_p95_ms": percentile(cpu, 95), "cpu_max_ms": cpu.last!,
                "gpu_p95_ms": percentile(gpu, 95), "gpu_p99_ms": percentile(gpu, 99), "gpu_max_ms": gpu.last!,
                "frames_over_8_3_ms": zip(cpu, gpu).filter { max($0, $1) >= 8.3 }.count],
               ok: worst < 8.3 && percentile(cpu, 95) < 1.0)
    }

    /// No display (a locked screen): the same zooms rendered into a texture of the view's size, one frame at a time.
    nonisolated private static func offscreenFrames(_ renderer: SunburstRenderer, _ root: MapSnapshot, _ inner: MapSnapshot)
        -> (cpu: [Double], gpu: [Double]) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: SunburstRenderer.pixelFormat,
                                                                  width: 3200, height: 2000, mipmapped: false)
        descriptor.usage = .renderTarget
        let texture = renderer.device.makeTexture(descriptor: descriptor)!
        var cpu: [Double] = [], gpu: [Double] = []
        for i in 0..<200 {
            let (a, b) = i % 2 == 0 ? (root, inner) : (inner, root)
            // As the view: instances once per change of focus, then one uniform per frame.
            let t0 = CACurrentMediaTime()
            let list = Transition.instances(from: a, to: b, kind: Transition.kind(from: a, to: b, reduceMotion: false)) {
                Palette.colour(for: $0, dark: false)
            }
            let instances = list.withUnsafeBytes {
                renderer.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
            }
            var setup = CACurrentMediaTime() - t0
            for f in 0...30 {
                let t1 = CACurrentMediaTime()
                var u = Uniforms(viewSize: [1600, 1000], scale: 2, t: Float(f) / 30)
                u.centreRadius = Float(b.geometry.centreRadius)
                u.ringWidth = Float(b.geometry.ringWidth)
                let command = renderer.queue.makeCommandBuffer()!
                renderer.encode(command, texture: texture, instances: instances, count: list.count, uniforms: u)
                cpu.append((CACurrentMediaTime() - t1 + setup) * 1000)
                setup = 0
                command.commit()
                command.waitUntilCompleted()
                gpu.append((command.gpuEndTime - command.gpuStartTime) * 1000)
            }
        }
        return (cpu, gpu)
    }

    private static func idle(_ seconds: Double, model: AppModel) async {
        _ = await showBenchMap(SyntheticTree.make(nodes: 100_000), window: nil, model: model)
        try? await Task.sleep(for: .seconds(2))
        let frames = SunburstView.framesDrawn
        let start = cpuSeconds()
        try? await Task.sleep(for: .seconds(seconds))
        let cpuPercent = (cpuSeconds() - start) / seconds * 100
        let drawn = SunburstView.framesDrawn - frames
        finish(["bench": "idle", "seconds": seconds, "cpu_percent": cpuPercent, "frames": drawn],
               ok: cpuPercent < 0.1 && drawn == 0)
    }

    // MARK: Trash

    /// All 1,000 must come back. Cleans up without erasing anything: the fixture folder ends in the temporary folder,
    /// which macOS clears by itself.
    private static func trash() async {
        let files = FileManager.default
        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cleanerdisk-bench-trash-\(getpid())")
        try! files.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = HomeContext.current()
        var items: [Trasher.Item] = []
        for i in 0..<1000 {
            let path = folder.appendingPathComponent("file \(i).txt").path
            try! Data("\(i)".utf8).write(to: URL(fileURLWithPath: path))
            let identity = Trasher.identity(path)!
            if let item = Trasher.Item(id: NodeID(i), path: path, bytes: 4096, device: identity.device,
                                       inode: identity.inode, verdict: Safety.check(path, context: context)) {
                items.append(item)
            }
        }
        let start = ContinuousClock.now
        let out = await Trasher.move(items)
        let toTrash = ms(since: start)
        let back = await Trasher.putBack(out.moved)
        let total = ms(since: start)
        let present = (0..<1000).filter {
            (try? String(contentsOf: folder.appendingPathComponent("file \($0).txt"), encoding: .utf8)) == "\($0)"
        }.count
        try? files.moveItem(at: folder, to: files.temporaryDirectory.appendingPathComponent(folder.lastPathComponent))
        finish(["bench": "trash", "files": 1000, "moved": out.moved.count, "restored": back.restored.count,
                "present": present, "failed": out.failed.count + back.failed.count, "to_trash_ms": toTrash,
                "total_ms": total],
               ok: out.moved.count == 1000 && back.restored.count == 1000 && present == 1000)
    }
}
