import Darwin
import DiskCore
import Foundation

extension HomeContext {
    /// The running user's context. `CFFIXED_USER_HOME` overrides the home folder, as it does for Foundation.
    public static func current(appPath: String? = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : nil)
        -> HomeContext {
        // realpath keeps "/private"; URL.resolvingSymlinksInPath strips it, and Foundation gives a
        // `CFFIXED_USER_HOME` in /private/tmp as /tmp. `$TMPDIR` is what Claude sessions use, when it is set.
        func resolved(_ path: String) -> String {
            realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } ?? path
        }
        let tmp = resolved(ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory())
        return HomeContext(home: resolved(FileManager.default.homeDirectoryForCurrentUser.path), uid: getuid(), tmpDir: tmp,
                           appPath: appPath, claudeRunning: ClaudeProcesses.anyRunning())
    }
}

public enum ClaudeProcesses {
    /// A Claude Code process or the Claude app runs (PLAN 4.6). Matched by executable path: a file named `claude`
    /// (the app's main executable is `Claude`) or one inside `~/.local/share/claude/versions/`.
    public static func anyRunning() -> Bool {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(found, 0))) where pid > 0 {
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            if length > 0, isClaude(String(decoding: buffer.prefix(Int(length)), as: UTF8.self)) { return true }
        }
        return false
    }

    static func isClaude(_ path: String) -> Bool {
        (path as NSString).lastPathComponent.lowercased() == "claude" || path.contains("/.local/share/claude/versions/")
    }
}

extension LocalSnapshots {
    /// Runs `tmutil listlocalsnapshots /`, the app's only subprocess (PLAN 6). Empty if it fails.
    public static func list() -> [Date] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? parse(String(decoding: data, as: UTF8.self)) : []
    }
}
