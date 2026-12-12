import AppKit

Bench.runWithoutWindow()
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
