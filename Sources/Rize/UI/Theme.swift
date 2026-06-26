import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: s).scanHexInt64(&rgb)
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((rgb >> 24) & 0xFF) / 255
            g = Double((rgb >> 16) & 0xFF) / 255
            b = Double((rgb >> 8) & 0xFF) / 255
            a = Double(rgb & 0xFF) / 255
        } else {
            r = Double((rgb >> 16) & 0xFF) / 255
            g = Double((rgb >> 8) & 0xFF) / 255
            b = Double(rgb & 0xFF) / 255
            a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

enum Theme {
    static let bg = Color(hex: "#0E0F13")
    static let card = Color(hex: "#1A1C22")
    static let cardHover = Color(hex: "#22252D")
    static let stroke = Color(hex: "#2A2D36")
    static let textPrimary = Color(hex: "#F2F3F5")
    static let textSecondary = Color(hex: "#9AA0AB")
    static let textTertiary = Color(hex: "#646B78")

    static let accent = Color(hex: "#6C5CE7")        // Rize-ish purple
    static let productive = Color(hex: "#34C759")
    static let neutral = Color(hex: "#8E8E93")
    static let distracting = Color(hex: "#FF453A")

    static func color(for p: Productivity) -> Color {
        switch p {
        case .productive: return productive
        case .neutral: return neutral
        case .distracting: return distracting
        }
    }
}

/// Format seconds as "2h 14m", "47m", "38s".
func formatDuration(_ seconds: TimeInterval, style: DurationStyle = .compact) -> String {
    let s = Int(seconds.rounded())
    let h = s / 3600
    let m = (s % 3600) / 60
    let sec = s % 60
    switch style {
    case .compact:
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        if m > 0 { return "\(m)m" }
        return "\(sec)s"
    case .hm:
        return String(format: "%d:%02d", h, m)
    case .clock:
        return String(format: "%d:%02d:%02d", h, m, sec)
    }
}

enum DurationStyle { case compact, hm, clock }

func formatTime(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "h:mm a"
    return f.string(from: date)
}
