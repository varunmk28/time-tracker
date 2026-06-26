import SwiftUI

struct DashboardView: View {
    let stats: DayStats
    let state: TrackingState
    let snapshot: ActivitySnapshot
    let isToday: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isToday { liveBar }

                metricsRow

                hourlyCard

                HStack(alignment: .top, spacing: 16) {
                    categoriesCard.frame(maxWidth: .infinity)
                    topAppsCard.frame(maxWidth: .infinity)
                }

                topSitesCard
            }
            .padding(20)
        }
        .background(Theme.bg)
    }

    // MARK: live status bar

    private var liveBar: some View {
        Card(padding: 14) {
            HStack(spacing: 12) {
                Circle()
                    .fill(state.isTracking ? Theme.productive : Theme.neutral)
                    .frame(width: 9, height: 9)
                    .overlay(
                        Circle().stroke(state.isTracking ? Theme.productive.opacity(0.4) : .clear, lineWidth: 5)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.isTracking ? currentTitle : state.reason)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if state.isTracking {
                        Text(currentSubtitle).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                }
                Spacer()
                if state.isTracking && !snapshot.appBundleId.isEmpty {
                    AppIconView(bundleId: snapshot.appBundleId, name: snapshot.appName, size: 22)
                }
            }
        }
    }

    private var currentTitle: String {
        if !snapshot.title.isEmpty { return snapshot.title }
        if !snapshot.appName.isEmpty { return snapshot.appName }
        return "Active"
    }
    private var currentSubtitle: String {
        if !snapshot.domain.isEmpty { return "\(snapshot.appName) · \(snapshot.domain)" }
        return snapshot.appName
    }

    // MARK: metrics

    private var metricsRow: some View {
        HStack(spacing: 14) {
            Card(padding: 18) {
                HStack(spacing: 18) {
                    ProgressRing(progress: Double(stats.productivityScore) / 100,
                                 color: Theme.accent,
                                 label: "\(stats.productivityScore)",
                                 caption: "Score")
                        .frame(width: 108, height: 108)
                    VStack(alignment: .leading, spacing: 10) {
                        legendRow(Theme.productive, "Productive", stats.productiveTime)
                        legendRow(Theme.neutral, "Neutral", stats.neutralTime)
                        legendRow(Theme.distracting, "Distracting", stats.distractingTime)
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 14) {
                MetricTile(title: "Tracked", value: formatDuration(stats.totalTracked),
                           icon: "clock.fill", tint: Theme.accent)
                MetricTile(title: "Focus time", value: formatDuration(stats.focusTime),
                           icon: "scope", tint: Theme.productive)
            }
            .frame(width: 230)
        }
    }

    private func legendRow(_ color: Color, _ name: String, _ secs: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Dot(color: color)
            Text(name).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(formatDuration(secs)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textPrimary)
        }
    }

    // MARK: hourly chart

    private var hourlyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Activity by hour")
                let maxVal = stats.hours.map(\.total).max() ?? 1
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(stats.hours) { b in
                        VStack(spacing: 6) {
                            HourBar(bucket: b, maxSeconds: maxVal, fullHeight: 120)
                            if b.hour % 3 == 0 {
                                Text(hourLabel(b.hour)).font(.system(size: 8)).foregroundStyle(Theme.textTertiary)
                            } else {
                                Text(" ").font(.system(size: 8))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: 16) {
                    legendChip(Theme.productive, "Productive")
                    legendChip(Theme.neutral, "Neutral")
                    legendChip(Theme.distracting, "Distracting")
                }
            }
        }
    }

    private func hourLabel(_ h: Int) -> String {
        if h == 0 { return "12a" }
        if h == 12 { return "12p" }
        return h < 12 ? "\(h)a" : "\(h-12)p"
    }

    private func legendChip(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Dot(color: color); Text(text).font(.system(size: 11)).foregroundStyle(Theme.textSecondary) }
    }

    // MARK: categories

    private var categoriesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Categories")
                if stats.categories.isEmpty {
                    EmptyHint(text: "No activity yet")
                } else {
                    ForEach(stats.categories.prefix(7)) { c in
                        let frac = stats.totalTracked > 0 ? c.seconds / stats.totalTracked : 0
                        VStack(spacing: 6) {
                            HStack {
                                Dot(color: Color(hex: c.category.colorHex))
                                Text(c.category.name).font(.system(size: 12)).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text(formatDuration(c.seconds)).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ProportionBar(fraction: frac, color: Color(hex: c.category.colorHex))
                        }
                    }
                }
            }
        }
    }

    // MARK: top apps

    private var topAppsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Top apps")
                if stats.apps.isEmpty {
                    EmptyHint(text: "No activity yet")
                } else {
                    ForEach(stats.apps.prefix(7)) { a in
                        HStack(spacing: 10) {
                            AppIconView(bundleId: a.bundleId, name: a.name, size: 22)
                            Text(a.name).font(.system(size: 12)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                            Spacer()
                            Dot(color: Theme.color(for: a.productivity), size: 6)
                            Text(formatDuration(a.seconds)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: top sites

    private var topSitesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Top websites", subtitle: "Includes Zen & other browsers")
                if stats.sites.isEmpty {
                    EmptyHint(text: "No website activity tracked yet")
                } else {
                    let maxSecs = stats.sites.first?.seconds ?? 1
                    ForEach(stats.sites.prefix(8)) { s in
                        HStack(spacing: 10) {
                            SiteIconView(domain: s.domain, size: 22)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(s.domain).font(.system(size: 12)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                                    Spacer()
                                    Text(formatDuration(s.seconds)).font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                ProportionBar(fraction: s.seconds / maxSecs,
                                              color: Theme.color(for: s.productivity), height: 5)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct EmptyHint: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 16)
    }
}
