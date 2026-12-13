import AppKit

MainActor.assumeIsolated {
    if let path = ProcessInfo.processInfo.environment["LP_ICON"] {
        AppIcon.writePNG(to: path)
        exit(0)
    }
    if let path = ProcessInfo.processInfo.environment["LP_SNAPSHOT"] {
        LPSnapshot.write(to: path)
        exit(0)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
