import Foundation

/// Maps an app bundle id or a website domain to a category + productivity rating.
/// Ships with sensible defaults (like Rize's built-in catalog) and layers
/// user-defined overrides from the database on top.
final class Categorizer {
    static let shared = Categorizer()

    // name -> color, so the UI can color categories consistently.
    static let palette: [String: String] = [
        "Software Development": "#34C759",
        "Design": "#AF52DE",
        "Communication": "#5AC8FA",
        "Meetings": "#0A84FF",
        "Email": "#64D2FF",
        "Writing & Docs": "#30D158",
        "Productivity": "#32D74B",
        "Utilities": "#8E8E93",
        "Learning": "#FFD60A",
        "Social Media": "#FF375F",
        "Entertainment": "#FF453A",
        "Shopping": "#FF9F0A",
        "News": "#FF9500",
        "Uncategorized": "#8E8E93"
    ]

    // Default app rules keyed by bundle id.
    private let defaultBundleRules: [String: (String, Productivity)] = [
        // Dev
        "com.microsoft.VSCode": ("Software Development", .productive),
        "com.apple.dt.Xcode": ("Software Development", .productive),
        "com.googlecode.iterm2": ("Software Development", .productive),
        "com.apple.Terminal": ("Software Development", .productive),
        "dev.warp.Warp-Stable": ("Software Development", .productive),
        "com.jetbrains.intellij": ("Software Development", .productive),
        "com.todesktop.230313mzl4w4u92": ("Software Development", .productive), // Cursor
        "com.figma.Desktop": ("Design", .productive),
        "com.bohemiancoding.sketch3": ("Design", .productive),
        // Comms
        "com.tinyspeck.slackmacgap": ("Communication", .neutral),
        "com.hnc.Discord": ("Communication", .neutral),
        "us.zoom.xos": ("Meetings", .productive),
        "com.microsoft.teams2": ("Meetings", .productive),
        "com.apple.MobileSMS": ("Communication", .neutral),
        "ru.keepcoder.Telegram": ("Communication", .neutral),
        "net.whatsapp.WhatsApp": ("Communication", .neutral),
        // Email & docs
        "com.apple.mail": ("Email", .neutral),
        "com.microsoft.Outlook": ("Email", .neutral),
        "com.apple.iWork.Pages": ("Writing & Docs", .productive),
        "com.microsoft.Word": ("Writing & Docs", .productive),
        "notion.id": ("Writing & Docs", .productive),
        "md.obsidian": ("Writing & Docs", .productive),
        "com.apple.Notes": ("Writing & Docs", .productive),
        // Productivity / utilities
        "com.apple.iCal": ("Productivity", .productive),
        "com.flexibits.fantastical2.mac": ("Productivity", .productive),
        "com.apple.finder": ("Utilities", .neutral),
        "com.apple.systempreferences": ("Utilities", .neutral),
        "com.1password.1password": ("Utilities", .neutral),
        // Entertainment
        "com.spotify.client": ("Entertainment", .neutral),
        "com.apple.Music": ("Entertainment", .neutral),
        "com.apple.TV": ("Entertainment", .distracting)
    ]

    // Default website rules keyed by registrable domain fragment.
    private let defaultDomainRules: [String: (String, Productivity)] = [
        "github.com": ("Software Development", .productive),
        "gitlab.com": ("Software Development", .productive),
        "stackoverflow.com": ("Software Development", .productive),
        "developer.apple.com": ("Software Development", .productive),
        "developer.mozilla.org": ("Software Development", .productive),
        "localhost": ("Software Development", .productive),
        "figma.com": ("Design", .productive),
        "notion.so": ("Writing & Docs", .productive),
        "docs.google.com": ("Writing & Docs", .productive),
        "google.com": ("Productivity", .neutral),
        "mail.google.com": ("Email", .neutral),
        "outlook.office.com": ("Email", .neutral),
        "calendar.google.com": ("Productivity", .productive),
        "linear.app": ("Productivity", .productive),
        "atlassian.net": ("Productivity", .productive),
        "trello.com": ("Productivity", .productive),
        "claude.ai": ("Software Development", .productive),
        "chat.openai.com": ("Software Development", .productive),
        "chatgpt.com": ("Software Development", .productive),
        "meet.google.com": ("Meetings", .productive),
        "zoom.us": ("Meetings", .productive),
        // Learning
        "youtube.com": ("Entertainment", .distracting),
        "coursera.org": ("Learning", .productive),
        "udemy.com": ("Learning", .productive),
        "wikipedia.org": ("Learning", .neutral),
        // Social / distractions
        "twitter.com": ("Social Media", .distracting),
        "x.com": ("Social Media", .distracting),
        "reddit.com": ("Social Media", .distracting),
        "instagram.com": ("Social Media", .distracting),
        "facebook.com": ("Social Media", .distracting),
        "tiktok.com": ("Social Media", .distracting),
        "linkedin.com": ("Social Media", .neutral),
        "netflix.com": ("Entertainment", .distracting),
        "twitch.tv": ("Entertainment", .distracting),
        // Shopping / news
        "amazon.com": ("Shopping", .distracting),
        "amazon.in": ("Shopping", .distracting),
        "nytimes.com": ("News", .neutral),
        "news.ycombinator.com": ("News", .neutral)
    ]

    private var userBundleRules: [String: (String, Productivity)] = [:]
    private var userDomainRules: [String: (String, Productivity)] = [:]
    private var aiCache: [String: (category: String, intent: String, productivity: Productivity, confidence: Double)] = [:]

    private init() { reload() }

    func reload() {
        let rules = Database.shared.loadRules()
        userBundleRules = rules.bundle
        userDomainRules = rules.domain
        aiCache = Database.shared.loadAICache()
    }

    /// Pull just the AI cache back into memory (after a categorization run).
    func reloadAICache() {
        aiCache = Database.shared.loadAICache()
    }

    /// Stable key used for the AI cache and for matching segments. Web content is
    /// keyed per page (domain + title) so intent can vary per page; apps are keyed
    /// per bundle id (one classification per app).
    func signature(bundleId: String, domain: String, title: String) -> String {
        if !domain.isEmpty {
            return "web|\(domain)|\(normalizeTitle(title))"
        }
        return "app|\(bundleId)"
    }

    private func normalizeTitle(_ title: String) -> String {
        let collapsed = title.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(collapsed.prefix(140))
    }

    func setOverride(forApp bundleId: String, category: String, productivity: Productivity) {
        Database.shared.upsertRule(kind: "bundle", pattern: bundleId, category: category, productivity: productivity)
        Database.shared.applyUserOverride(isBundle: true, pattern: bundleId, category: category, productivity: productivity)
        userBundleRules[bundleId] = (category, productivity)
    }

    func setOverride(forDomain domain: String, category: String, productivity: Productivity) {
        Database.shared.upsertRule(kind: "domain", pattern: domain, category: category, productivity: productivity)
        Database.shared.applyUserOverride(isBundle: false, pattern: domain, category: category, productivity: productivity)
        userDomainRules[domain] = (category, productivity)
    }

    func color(for categoryName: String) -> String {
        Categorizer.palette[categoryName] ?? "#8E8E93"
    }

    typealias Classification = (category: String, intent: String, productivity: Productivity, confidence: Double, source: String)

    /// Resolve category + intent + productivity for an activity.
    /// Order: user override → AI cache (by signature) → static defaults → Uncategorized.
    func classify(bundleId: String, domain: String, title: String) -> Classification {
        // 1) User overrides always win.
        if !domain.isEmpty {
            if let r = userDomainRules[domain] { return (r.0, "", r.1, 1, "user") }
            for (pattern, r) in userDomainRules where domain == pattern || domain.hasSuffix("." + pattern) {
                return (r.0, "", r.1, 1, "user")
            }
        } else if let r = userBundleRules[bundleId] {
            return (r.0, "", r.1, 1, "user")
        }

        // 2) AI cache, keyed by signature.
        let sig = signature(bundleId: bundleId, domain: domain, title: title)
        if let a = aiCache[sig] {
            return (a.category, a.intent, a.productivity, a.confidence, "ai")
        }

        // 3) Static defaults.
        if !domain.isEmpty {
            if let r = defaultDomainRules[domain] { return (r.0, "", r.1, 0, "rule") }
            for (pattern, r) in defaultDomainRules where domain == pattern || domain.hasSuffix("." + pattern) {
                return (r.0, "", r.1, 0, "rule")
            }
            return ("Uncategorized", "", .neutral, 0, "rule")
        }
        if let r = defaultBundleRules[bundleId] { return (r.0, "", r.1, 0, "rule") }
        return ("Uncategorized", "", .neutral, 0, "rule")
    }
}
