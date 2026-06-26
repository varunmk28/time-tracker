import Foundation
import AppKit
import ApplicationServices

/// Extracts the active tab's URL + title from a browser.
///
/// Two strategies:
///   • Chromium family (Chrome, Brave, Edge, Arc, Vivaldi) and Safari expose the
///     active tab through AppleScript — fast and exact.
///   • Firefox family (Firefox, Zen, LibreWolf, Floorp) does NOT support AppleScript
///     tab access, so we read the address-bar text field through the Accessibility API.
final class BrowserInspector {

    struct Tab { var url: String; var title: String }

    /// Bundle ids that respond to Chromium AppleScript ("active tab of front window").
    static let chromiumBundleIds: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",   // Arc
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera"
    ]

    /// Firefox-family bundle ids handled through the Accessibility API.
    static let firefoxFamilyBundleIds: Set<String> = [
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",          // Zen
        "io.gitlab.librewolf",
        "one.ablaze.floorp",
        "org.waterfox.waterfox"
    ]

    static func isBrowser(_ bundleId: String) -> Bool {
        chromiumBundleIds.contains(bundleId) ||
        firefoxFamilyBundleIds.contains(bundleId) ||
        bundleId == "com.apple.Safari"
    }

    /// Returns the active tab for the given browser, or nil if it can't be read.
    func activeTab(bundleId: String, pid: pid_t) -> Tab? {
        if bundleId == "com.apple.Safari" {
            return safariTab()
        }
        if BrowserInspector.chromiumBundleIds.contains(bundleId) {
            return chromiumTab(appName: appProcessName(bundleId))
        }
        if BrowserInspector.firefoxFamilyBundleIds.contains(bundleId) {
            return firefoxTab(pid: pid)
        }
        return nil
    }

    // MARK: - AppleScript (Chromium + Safari)

    private func chromiumTab(appName: String) -> Tab? {
        let script = """
        tell application "\(appName)"
            if (count of windows) is 0 then return ""
            set t to active tab of front window
            return (URL of t) & "\\n" & (title of t)
        end tell
        """
        return runTabScript(script)
    }

    private func safariTab() -> Tab? {
        let script = """
        tell application "Safari"
            if (count of windows) is 0 then return ""
            set d to URL of front document
            set t to name of front document
            return d & "\\n" & t
        end tell
        """
        return runTabScript(script)
    }

    private func runTabScript(_ source: String) -> Tab? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let output = script.executeAndReturnError(&error)
        if error != nil { return nil }
        guard let raw = output.stringValue, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "\n")
        let url = parts.first ?? ""
        let title = parts.count > 1 ? parts[1...].joined(separator: " ") : ""
        if url.isEmpty { return nil }
        return Tab(url: url, title: title)
    }

    // MARK: - Accessibility API (Firefox / Zen)

    /// Pids whose accessibility we've already force-enabled.
    private var manualAXEnabled = Set<pid_t>()

    /// Firefox-based browsers don't support AppleScript tab access. Instead we read
    /// the rendered document's `AXWebArea`, which exposes the page URL via `AXURL`
    /// and the page title via `AXTitle`. This is reliable and also works for private
    /// windows (the web area exists regardless of private/incognito mode). If no web
    /// area is found we fall back to the address-bar text field, then the window title.
    private func firefoxTab(pid: pid_t) -> Tab? {
        let appElement = AXUIElementCreateApplication(pid)
        enableManualAccessibility(appElement, pid: pid)

        // Focused window (fall back to main window).
        var windowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) != .success || windowRef == nil {
            AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &windowRef)
        }
        guard let windowRef else { return nil }
        let window = windowRef as! AXUIElement

        let windowTitle = cleanFirefoxTitle(axString(window, kAXTitleAttribute))

        // Primary: the active tab's web area carries AXURL + AXTitle.
        if let web = firstElement(in: window, matchingRole: "AXWebArea", maxDepth: 50) {
            let pageTitle = axString(web, kAXTitleAttribute) ?? ""
            let title = pageTitle.isEmpty ? windowTitle : pageTitle
            if let url = axString(web, "AXURL"), looksLikeURL(url) {
                return Tab(url: normalizeURL(url), title: title)
            }
            // Web area present but URL unreadable (e.g. about: pages) — keep the title.
            if !title.isEmpty { return Tab(url: "", title: title) }
        }

        // Fallback: address-bar text field.
        if let url = findURLField(in: window, depth: 0) {
            return Tab(url: normalizeURL(url), title: windowTitle)
        }

        return windowTitle.isEmpty ? nil : Tab(url: "", title: windowTitle)
    }

    /// Firefox/Chromium build their accessibility tree lazily. Setting these
    /// attributes asks the app to expose its full tree to us. Harmless if ignored.
    private func enableManualAccessibility(_ app: AXUIElement, pid: pid_t) {
        guard !manualAXEnabled.contains(pid) else { return }
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        manualAXEnabled.insert(pid)
    }

    /// Depth-first search for the first descendant with the given AX role.
    private func firstElement(in element: AXUIElement, matchingRole role: String, maxDepth: Int, depth: Int = 0) -> AXUIElement? {
        if depth > maxDepth { return nil }
        if axString(element, kAXRoleAttribute) == role { return element }
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        for child in children {
            if let found = firstElement(in: child, matchingRole: role, maxDepth: maxDepth, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// Depth-limited search for an AXTextField whose value looks like a URL/host.
    private func findURLField(in element: AXUIElement, depth: Int) -> String? {
        if depth > 14 { return nil }

        let role = axString(element, kAXRoleAttribute)
        if role == (kAXTextFieldRole as String) {
            // The address bar exposes its current location as the value (or AXURL).
            if let urlVal = axString(element, "AXURL"), looksLikeURL(urlVal) { return urlVal }
            if let val = axString(element, kAXValueAttribute), looksLikeURL(val) { return val }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }

        for child in children {
            if let found = findURLField(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private func looksLikeURL(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return false }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return true }
        if t.hasPrefix("about:") || t.hasPrefix("file://") || t.hasPrefix("moz-extension:") { return true }
        // "github.com/foo" style address-bar text.
        if t.contains(".") && !t.contains(" ") && t.count > 3 { return true }
        return false
    }

    private func normalizeURL(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("http") || t.hasPrefix("about:") || t.hasPrefix("file:") || t.hasPrefix("moz-") {
            return t
        }
        return "https://" + t
    }

    private func cleanFirefoxTitle(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        // Strip the trailing " — Zen Browser" / " — Mozilla Firefox" suffix.
        if let range = raw.range(of: " — ", options: .backwards) {
            return String(raw[..<range.lowerBound])
        }
        return raw
    }

    // MARK: - AX helpers

    private func axString(_ element: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
              let value = ref else { return nil }
        let typeID = CFGetTypeID(value)
        if typeID == CFStringGetTypeID() {
            return (value as! CFString) as String
        }
        // AXURL comes back as a CFURL.
        if typeID == CFURLGetTypeID() {
            return ((value as! CFURL) as URL).absoluteString
        }
        return nil
    }

    private func appProcessName(_ bundleId: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
           let name = app.localizedName {
            return name
        }
        // Fall back to a known name for the AppleScript "tell application" target.
        switch bundleId {
        case "com.google.Chrome": return "Google Chrome"
        case "com.brave.Browser": return "Brave Browser"
        case "com.microsoft.edgemac": return "Microsoft Edge"
        case "company.thebrowser.Browser": return "Arc"
        case "com.vivaldi.Vivaldi": return "Vivaldi"
        case "com.operasoftware.Opera": return "Opera"
        default: return "Google Chrome"
        }
    }
}

/// Extract the registrable-ish host from a URL string.
func domainFromURL(_ urlString: String) -> String {
    guard !urlString.isEmpty else { return "" }
    if let url = URL(string: urlString), let host = url.host {
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    // Manual fallback for address-bar text without a scheme.
    var s = urlString
    if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
    if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
    if s.hasPrefix("www.") { s = String(s.dropFirst(4)) }
    return s
}
