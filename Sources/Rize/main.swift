import AppKit

// Entry point. We use the AppKit lifecycle (rather than the SwiftUI App lifecycle)
// because it is the most reliable way to run a menu-bar app built with swiftc
// outside of a full Xcode project.
//
// At process start the main thread is the main actor's executor, so it is safe to
// assume main-actor isolation here; this lets us construct the @MainActor AppDelegate.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // menu-bar app; promoted to .regular when the window opens
    app.run()
}
