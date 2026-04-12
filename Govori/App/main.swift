import AppKit

// In debug builds, reset stale TCC/service state so the current
// binary gets recognized after each rebuild from Xcode.
#if DEBUG
do {
    let tcc = Process()
    tcc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
    tcc.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "com.echoact.app"]
    try tcc.run()
    tcc.waitUntilExit()

    // Restart translationd so it re-validates the app's code signature
    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    kill.arguments = ["translationd"]
    try? kill.run()
    kill.waitUntilExit()
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
