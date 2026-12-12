import AppKit
import DiskApp
import DiskScan

// Before anything can touch a file (PLAN 4.7).
CloudPolicy.apply()
Bench.runWithoutWindow()
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
