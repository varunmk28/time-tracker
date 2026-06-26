import Foundation
import AppKit
import ApplicationServices
import Combine

/// The sampling engine. Every `sampleInterval` it observes the frontmost app
/// (and browser tab), decides whether the system is in a trackable state, and
/// maintains one "open" segment in the database that it extends in place.
@MainActor
final class ActivityMonitor: ObservableObject {

    // Live state for the UI.
    @Published private(set) var state: TrackingState = .active
    @Published private(set) var snapshot: ActivitySnapshot = .none
    @Published private(set) var manuallyPaused = false
    /// Bumped whenever data is written, so views can refresh.
    @Published private(set) var revision = 0

    var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    // Tunables (persisted via Settings).
    var sampleInterval: TimeInterval = 4 {
        didSet { if timer != nil { restartTimer() } }
    }
    var idleThreshold: TimeInterval {
        get { systemState.idleThreshold }
        set { systemState.idleThreshold = newValue }
    }
    /// If a tick arrives this much later than expected, the gap is discarded.
    private var maxGap: TimeInterval { sampleInterval * 3 }

    private let db = Database.shared
    private let categorizer = Categorizer.shared
    private let inspector = BrowserInspector()
    private let systemState = SystemState()

    private var timer: Timer?
    private var lastTickTime = Date()

    // The single segment currently being accumulated, plus its DB row id.
    private var openSegment: Segment?
    private var openRowId: Int64?
    private let minSegmentDuration: TimeInterval = 1

    init() {
        systemState.onChange = { [weak self] in
            // System state changed (sleep/lock/etc.) — react immediately rather
            // than waiting for the next tick.
            Task { @MainActor in self?.tick(reason: .systemEvent) }
        }
    }

    func start() {
        lastTickTime = Date()
        restartTimer()
        tick(reason: .normal)
    }

    func stop() {
        timer?.invalidate(); timer = nil
        closeOpenSegment()
    }

    func togglePause() {
        manuallyPaused.toggle()
        if manuallyPaused {
            closeOpenSegment()
            state = .idle
            snapshot = .none
        } else {
            lastTickTime = Date()
            tick(reason: .normal)
        }
        objectWillChange.send()
    }

    func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        let opts = [key: kCFBooleanTrue as Any] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: sampleInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(reason: .normal) }
        }
        // .common so it keeps firing during menu interaction etc.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private enum TickReason { case normal, systemEvent }

    private func tick(reason: TickReason) {
        let now = Date()
        let prev = lastTickTime
        lastTickTime = now
        let elapsed = now.timeIntervalSince(prev)
        let gap = elapsed > maxGap

        // 1) Decide if we should be tracking at all.
        let live = manuallyPaused ? .idle : systemState.currentState()
        if state != live { state = live }

        guard live.isTracking else {
            // Not tracking: finalize whatever was open and clear the live snapshot.
            closeOpenSegment()
            if snapshot != .none { snapshot = .none }
            return
        }

        // 2) Read what the user is doing right now.
        guard let snap = readSnapshot(now: now) else {
            closeOpenSegment()
            if snapshot != .none { snapshot = .none }
            return
        }
        snapshot = snap

        let c = categorizer.classify(bundleId: snap.appBundleId, domain: snap.domain, title: snap.title)

        // 3) Extend the open segment, or start a new one.
        if let open = openSegment, !gap, open.mergeKey == snap.mergeKey {
            var updated = open
            updated.end = now
            openSegment = updated
            if let id = openRowId { db.updateSegmentEnd(id: id, end: now) }
        } else {
            let directChange = (openSegment != nil) && !gap
            closeOpenSegment()
            let start = directChange ? prev : now
            var seg = Segment(start: start, end: now,
                              appBundleId: snap.appBundleId, appName: snap.appName,
                              title: snap.title, url: snap.url, domain: snap.domain,
                              category: c.category, productivity: c.productivity,
                              intent: c.intent, confidence: c.confidence, source: c.source)
            // Persist immediately so the live dashboard reflects it; we keep the row
            // id and extend the same row on subsequent ticks.
            let id = db.insertSegmentReturningId(seg)
            seg.id = id
            openSegment = seg
            openRowId = id
            revision &+= 1
        }
    }

    /// Finalize the open segment. If it ended up too short, delete it.
    private func closeOpenSegment() {
        defer { openSegment = nil; openRowId = nil }
        guard let open = openSegment, let id = openRowId else { return }
        if open.duration < minSegmentDuration {
            db.deleteSegment(id: id)
        } else {
            db.updateSegmentEnd(id: id, end: open.end)
        }
        revision &+= 1
    }

    // MARK: - Reading the frontmost activity

    private func readSnapshot(now: Date) -> ActivitySnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleId = app.bundleIdentifier else { return nil }
        let name = app.localizedName ?? bundleId
        let pid = app.processIdentifier

        var title = ""
        var url = ""
        var domain = ""

        if BrowserInspector.isBrowser(bundleId) {
            if let tab = inspector.activeTab(bundleId: bundleId, pid: pid) {
                url = tab.url
                title = tab.title
                domain = domainFromURL(url)
            } else {
                title = frontWindowTitle(pid: pid) ?? ""
            }
        } else {
            title = frontWindowTitle(pid: pid) ?? ""
        }

        return ActivitySnapshot(appBundleId: bundleId, appName: name, title: title,
                                url: url, domain: domain, timestamp: now)
    }

    /// Focused window title for any app via the Accessibility API (best-effort).
    private func frontWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appEl = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { return nil }
        let win = winRef as! AXUIElement
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success,
              let t = titleRef as? String else { return nil }
        return t
    }
}
