import Foundation

/// Productivity rating for an app or website.
enum Productivity: Int, Codable, CaseIterable {
    case distracting = -1
    case neutral = 0
    case productive = 1

    var label: String {
        switch self {
        case .distracting: return "Distracting"
        case .neutral: return "Neutral"
        case .productive: return "Productive"
        }
    }
}

/// A high-level category an activity belongs to (Rize-style).
struct Category: Hashable, Codable {
    var name: String
    var colorHex: String
    var productivity: Productivity

    static let uncategorized = Category(name: "Uncategorized", colorHex: "#8E8E93", productivity: .neutral)
}

/// A contiguous block of time spent on one app/title/url.
/// This is the atomic unit persisted to the database.
struct Segment: Identifiable, Hashable {
    var id: Int64 = 0
    var start: Date
    var end: Date
    var appBundleId: String
    var appName: String
    var title: String       // window title or browser tab title
    var url: String         // full url if a browser tab, else ""
    var domain: String      // host of url, else ""
    var category: String
    var productivity: Productivity
    var intent: String = ""          // AI-derived "what you were doing"
    var confidence: Double = 0       // 0...1 from the classifier
    var source: String = "rule"      // "rule" | "ai" | "user"

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// A stable key identifying "the same activity" for merging adjacent samples.
    var mergeKey: String { "\(appBundleId)|\(title)|\(url)" }
}

/// Fixed intent taxonomy. Intent captures *what you were doing*, independent of the
/// app — so the same app/site can land in different intents over time. Productivity
/// is derived from intent (a YouTube tutorial is Learning/Productive; a meme reel is
/// Entertainment/Distracting).
enum Intent {
    static let all = [
        "Building", "Learning", "Researching", "Communicating", "Planning",
        "Designing", "Entertainment", "Social", "Personal", "Browsing"
    ]

    /// Default productivity for each intent (used unless the model overrides it).
    static func productivity(for intent: String) -> Productivity {
        switch intent {
        case "Building", "Learning", "Researching", "Planning", "Designing":
            return .productive
        case "Entertainment", "Social":
            return .distracting
        default: // Communicating, Personal, Browsing, unknown
            return .neutral
        }
    }
}

/// A live snapshot of what the user is doing right now.
struct ActivitySnapshot: Equatable {
    var appBundleId: String
    var appName: String
    var title: String
    var url: String
    var domain: String
    var timestamp: Date

    var mergeKey: String { "\(appBundleId)|\(title)|\(url)" }

    static let none = ActivitySnapshot(appBundleId: "", appName: "", title: "", url: "", domain: "", timestamp: .distantPast)
}

/// Why tracking might be paused.
enum TrackingState: Equatable {
    case active
    case idle          // user present at machine but no input for a while
    case asleep        // system sleep
    case locked        // screen locked
    case screensaver
    case displayOff

    var isTracking: Bool { self == .active }

    var reason: String {
        switch self {
        case .active: return "Tracking"
        case .idle: return "Idle — paused"
        case .asleep: return "Asleep — paused"
        case .locked: return "Locked — paused"
        case .screensaver: return "Screensaver — paused"
        case .displayOff: return "Display off — paused"
        }
    }
}

// MARK: - Aggregated view models used by the dashboard

struct CategoryStat: Identifiable {
    var id: String { category.name }
    var category: Category
    var seconds: TimeInterval
}

struct AppStat: Identifiable {
    var id: String { bundleId.isEmpty ? name : bundleId }
    var bundleId: String
    var name: String
    var seconds: TimeInterval
    var category: String
    var productivity: Productivity
}

struct SiteStat: Identifiable {
    var id: String { domain }
    var domain: String
    var seconds: TimeInterval
    var category: String
    var productivity: Productivity
}

struct HourBucket: Identifiable {
    var id: Int { hour }
    var hour: Int                 // 0...23
    var productive: TimeInterval
    var neutral: TimeInterval
    var distracting: TimeInterval
    var total: TimeInterval { productive + neutral + distracting }
}

/// Everything the Today dashboard needs for one day.
struct DayStats {
    var date: Date
    var totalTracked: TimeInterval = 0
    var focusTime: TimeInterval = 0          // longest uninterrupted productive work
    var productiveTime: TimeInterval = 0
    var neutralTime: TimeInterval = 0
    var distractingTime: TimeInterval = 0
    var categories: [CategoryStat] = []
    var apps: [AppStat] = []
    var sites: [SiteStat] = []
    var hours: [HourBucket] = []
    var segments: [Segment] = []

    /// Productivity score 0...100 like Rize: weighted by productive vs distracting.
    var productivityScore: Int {
        let denom = productiveTime + neutralTime + distractingTime
        guard denom > 0 else { return 0 }
        let score = (productiveTime + neutralTime * 0.5) / denom
        return Int((score * 100).rounded())
    }
}
