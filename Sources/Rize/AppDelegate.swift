import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let monitor = ActivityMonitor()
    let aiService = AICategorizationService()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var statusTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyPersistedSettings()
        setupStatusItem()
        monitor.start()
        aiService.start()
        showDashboard()

        // Keep the menu-bar title (today's tracked time) fresh.
        statusTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateStatusTitle() }
        }
        updateStatusTitle()
    }

    private func applyPersistedSettings() {
        let d = UserDefaults.standard
        if d.object(forKey: "idleThreshold") != nil {
            monitor.idleThreshold = d.double(forKey: "idleThreshold")
        }
        if d.object(forKey: "sampleInterval") != nil {
            let v = d.double(forKey: "sampleInterval")
            if v >= 2 { monitor.sampleInterval = v }
        }
    }

    // MARK: Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "Rize")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusTitle() {
        let stats = Stats.dayStats(for: Date())
        statusItem.button?.title = "  " + formatDuration(stats.totalTracked)
    }

    // Rebuild the menu each time it opens so it shows live numbers.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let stats = Stats.dayStats(for: Date())

        let header = NSMenuItem(title: monitor.state.isTracking ? nowPlayingTitle() : monitor.state.reason,
                                action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        addInfo(menu, "Tracked today", formatDuration(stats.totalTracked))
        addInfo(menu, "Focus time", formatDuration(stats.focusTime))
        addInfo(menu, "Productivity", "\(stats.productivityScore)%")
        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open Dashboard", action: #selector(showDashboard), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)

        let pause = NSMenuItem(title: monitor.manuallyPaused ? "Resume Tracking" : "Pause Tracking",
                               action: #selector(togglePause), keyEquivalent: "p")
        pause.target = self
        menu.addItem(pause)

        if AICategorizationService.isEnabled {
            let cat = NSMenuItem(title: aiService.isRunning ? "Categorizing…" : "Categorize Now",
                                 action: #selector(categorizeNow), keyEquivalent: "")
            cat.target = self
            cat.isEnabled = !aiService.isRunning
            menu.addItem(cat)
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Rize", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func nowPlayingTitle() -> String {
        let s = monitor.snapshot
        if !s.domain.isEmpty { return "● \(s.domain)" }
        if !s.appName.isEmpty { return "● \(s.appName)" }
        return "● Tracking"
    }

    private func addInfo(_ menu: NSMenu, _ label: String, _ value: String) {
        let item = NSMenuItem(title: "\(label):  \(value)", action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @objc private func togglePause() { monitor.togglePause() }
    @objc private func categorizeNow() { aiService.categorizeNow() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Dashboard window

    @objc func showDashboard() {
        if window == nil {
            let hosting = NSHostingController(rootView: RootView(monitor: monitor, ai: aiService))
            let win = NSWindow(contentViewController: hosting)
            win.title = "Rize"
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isMovableByWindowBackground = true
            win.setContentSize(NSSize(width: 1100, height: 720))
            win.center()
            win.isReleasedWhenClosed = false
            window = win
        }
        NSApp.setActivationPolicy(.regular)        // show in dock while window is open
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDashboard()
        return true
    }
}
