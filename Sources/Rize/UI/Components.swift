import SwiftUI

/// Standard rounded card container used across the dashboard.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            if let subtitle {
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

/// The big productivity-score ring on the Today view.
struct ProgressRing: View {
    var progress: Double          // 0...1
    var lineWidth: CGFloat = 14
    var color: Color = Theme.accent
    var label: String
    var caption: String

    var body: some View {
        ZStack {
            Circle().stroke(Theme.stroke, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.0001, min(1, progress)))
                .stroke(
                    AngularGradient(gradient: Gradient(colors: [color.opacity(0.6), color]),
                                    center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: progress)
            VStack(spacing: 2) {
                Text(label).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Text(caption).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// A small headline metric (e.g. "Tracked  4h 12m").
struct MetricTile: View {
    var title: String
    var value: String
    var icon: String
    var tint: Color = Theme.accent
    var body: some View {
        Card(padding: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: icon).foregroundStyle(tint).font(.system(size: 16, weight: .semibold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(value).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    Text(title).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
        }
    }
}

/// Horizontal proportion bar (used for category / app breakdowns).
struct ProportionBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.stroke)
                Capsule().fill(color)
                    .frame(width: max(2, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

/// Colored dot used in legends/lists.
struct Dot: View {
    var color: Color
    var size: CGFloat = 9
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

/// Stacked bar for one hour in the hourly chart.
struct HourBar: View {
    var bucket: HourBucket
    var maxSeconds: TimeInterval
    var fullHeight: CGFloat

    var body: some View {
        let total = max(1, maxSeconds)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                segment(bucket.productive, total, Theme.productive)
                segment(bucket.neutral, total, Theme.neutral)
                segment(bucket.distracting, total, Theme.distracting)
            }
            .frame(maxWidth: 14)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(alignment: .bottom) {
                // Faint baseline so empty hours still read as a chart.
                if bucket.total == 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.stroke)
                        .frame(width: 14, height: 3)
                }
            }
        }
        .frame(height: fullHeight)
    }

    private func segment(_ secs: TimeInterval, _ total: TimeInterval, _ color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(height: CGFloat(secs / total) * fullHeight)
    }
}

/// App / website icon resolved from the bundle id (falls back to a letter tile).
struct AppIconView: View {
    var bundleId: String
    var name: String
    var size: CGFloat = 22

    var body: some View {
        if let icon = Self.icon(for: bundleId) {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Theme.accent.opacity(0.25))
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: size, height: size)
        }
    }

    static func icon(for bundleId: String) -> NSImage? {
        guard !bundleId.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Favicon-ish tile for a website domain.
struct SiteIconView: View {
    var domain: String
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(Color(hex: colorHex(domain)).opacity(0.9))
            Text(String(domain.prefix(1)).uppercased())
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
    private func colorHex(_ s: String) -> String {
        let palette = ["#FF6B6B", "#4ECDC4", "#5567FF", "#FFB84D", "#A66CFF", "#2ECC71", "#FF7AB6"]
        let idx = abs(s.hashValue) % palette.count
        return palette[idx]
    }
}
