import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case today = "Today"
    case timeline = "Timeline"
    case categories = "Categories"
    case apps = "Apps & Sites"
    case settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: return "square.grid.2x2.fill"
        case .timeline: return "list.bullet.rectangle"
        case .categories: return "chart.pie.fill"
        case .apps: return "app.badge.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @ObservedObject var monitor: ActivityMonitor
    @ObservedObject var ai: AICategorizationService

    @State private var tab: Tab = .today
    @State private var selectedDate = Date()
    @State private var stats = DayStats(date: Date())
    @State private var lastRevision = -1

    private let ticker = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private let cal = Calendar.current

    private var isToday: Bool { cal.isDateInToday(selectedDate) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topBar
                Divider().overlay(Theme.stroke)
                content
            }
            .background(Theme.bg)
        }
        .frame(minWidth: 940, minHeight: 640)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .onAppear(perform: reload)
        .onReceive(ticker) { _ in reloadIfNeeded() }
        .onChange(of: selectedDate) { _, _ in reload() }
        .onChange(of: monitor.revision) { _, _ in reloadIfNeeded() }
        .onChange(of: ai.lastRun) { _, _ in reload() }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent)
                        .frame(width: 30, height: 30)
                    Image(systemName: "timer").foregroundStyle(.white).font(.system(size: 15, weight: .bold))
                }
                Text("Rize").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 24)

            VStack(spacing: 4) {
                ForEach(Tab.allCases) { t in
                    Button { tab = t } label: {
                        HStack(spacing: 11) {
                            Image(systemName: t.icon).frame(width: 18).font(.system(size: 13))
                            Text(t.rawValue).font(.system(size: 13, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(tab == t ? Theme.textPrimary : Theme.textSecondary)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(tab == t ? Theme.cardHover : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            statusFooter
        }
        .frame(width: 210)
        .background(Color(hex: "#121319"))
        .overlay(Rectangle().fill(Theme.stroke).frame(width: 1), alignment: .trailing)
    }

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(Theme.stroke)
            HStack(spacing: 8) {
                Circle().fill(monitor.state.isTracking ? Theme.productive : Theme.neutral)
                    .frame(width: 8, height: 8)
                Text(monitor.state.reason).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Button {
                monitor.togglePause()
            } label: {
                HStack {
                    Image(systemName: monitor.manuallyPaused ? "play.fill" : "pause.fill")
                    Text(monitor.manuallyPaused ? "Resume tracking" : "Pause tracking")
                    Spacer()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.bottom, 16)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 14) {
            Text(tab.rawValue).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Spacer()

            // Total tracked badge
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                Text(formatDuration(stats.totalTracked)).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.card).clipShape(Capsule())

            // Date navigation
            HStack(spacing: 2) {
                navButton("chevron.left") { shiftDay(-1) }
                Text(dateLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    .frame(width: 110)
                navButton("chevron.right") { shiftDay(1) }.disabled(isToday).opacity(isToday ? 0.4 : 1)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            if !isToday {
                Button("Today") { selectedDate = Date() }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accent).font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Theme.bg)
    }

    private func navButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textSecondary).frame(width: 26, height: 24)
        }.buttonStyle(.plain)
    }

    private var dateLabel: String {
        if isToday { return "Today" }
        if cal.isDateInYesterday(selectedDate) { return "Yesterday" }
        let f = DateFormatter(); f.dateFormat = "EEE, MMM d"
        return f.string(from: selectedDate)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch tab {
        case .today:
            DashboardView(stats: stats, state: monitor.state, snapshot: monitor.snapshot, isToday: isToday)
        case .timeline:
            TimelineView(stats: stats)
        case .categories:
            CategoriesView(stats: stats)
        case .apps:
            AppsView(stats: stats, onReclassify: reload)
        case .settings:
            SettingsView(monitor: monitor, ai: ai)
        }
    }

    // MARK: Data

    private func shiftDay(_ delta: Int) {
        if let d = cal.date(byAdding: .day, value: delta, to: selectedDate) {
            if delta > 0 && d > Date() { return }
            selectedDate = d
        }
    }

    private func reload() {
        stats = Stats.dayStats(for: selectedDate)
        lastRevision = monitor.revision
    }

    private func reloadIfNeeded() {
        // Always refresh today (live); otherwise only when data changed.
        if isToday || monitor.revision != lastRevision { reload() }
    }
}
