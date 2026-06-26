import Foundation
import AppKit
import IOKit

/// Tracks whether the machine is in a state where we should be counting time.
/// This is the heart of "never track while the Mac is asleep / locked / idle".
///
/// We use THREE independent safeguards so a single missed event can't leak fake time:
///   1. Explicit OS notifications for sleep / wake / screen-lock / screensaver.
///   2. Hardware idle time (seconds since last keyboard/mouse input).
///   3. A wall-clock gap guard in the sampler (see ActivityMonitor): if far more
///      time passed between samples than the sample interval, the gap is discarded.
final class SystemState {
    /// Idle threshold in seconds. After this much input inactivity we stop counting.
    var idleThreshold: TimeInterval = 120

    private(set) var isAsleep = false
    private(set) var isLocked = false
    private(set) var isScreensaverActive = false

    var onChange: (() -> Void)?

    init() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)

        // Screen lock / unlock + screensaver come through the distributed center.
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(self, selector: #selector(screenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dc.addObserver(self, selector: #selector(screenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        dc.addObserver(self, selector: #selector(screensaverStarted), name: NSNotification.Name("com.apple.screensaver.didstart"), object: nil)
        dc.addObserver(self, selector: #selector(screensaverStopped), name: NSNotification.Name("com.apple.screensaver.didstop"), object: nil)
    }

    // MARK: - Idle

    /// Seconds since the last HID (keyboard/mouse) event, system-wide.
    var idleSeconds: TimeInterval {
        var iterator: io_iterator_t = 0
        defer { if iterator != 0 { IOObjectRelease(iterator) } }
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOHIDSystem"),
                                           &iterator) == KERN_SUCCESS else { return 0 }
        let entry = IOIteratorNext(iterator)
        defer { if entry != 0 { IOObjectRelease(entry) } }
        guard entry != 0 else { return 0 }

        var dict: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &dict, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = dict?.takeRetainedValue() as? [String: Any],
              let idle = props["HIDIdleTime"] as? UInt64 else { return 0 }
        // HIDIdleTime is in nanoseconds.
        return TimeInterval(idle) / 1_000_000_000.0
    }

    var isIdle: Bool { idleSeconds >= idleThreshold }

    /// The single source of truth for "should we be tracking right now?".
    func currentState() -> TrackingState {
        if isAsleep { return .asleep }
        if isLocked { return .locked }
        if isScreensaverActive { return .screensaver }
        if isIdle { return .idle }
        return .active
    }

    // MARK: - Notification handlers

    @objc private func willSleep()        { isAsleep = true;  onChange?() }
    @objc private func didWake()          { isAsleep = false; onChange?() }
    @objc private func screensDidSleep()  { isAsleep = true;  onChange?() }   // display sleep ~ away
    @objc private func screensDidWake()   { isAsleep = false; onChange?() }
    @objc private func screenLocked()     { isLocked = true;  onChange?() }
    @objc private func screenUnlocked()   { isLocked = false; onChange?() }
    @objc private func screensaverStarted() { isScreensaverActive = true;  onChange?() }
    @objc private func screensaverStopped() { isScreensaverActive = false; onChange?() }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
}
