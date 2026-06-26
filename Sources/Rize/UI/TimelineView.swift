import SwiftUI

struct TimelineView: View {
    let stats: DayStats

    /// Merge adjacent segments of the same activity for a cleaner timeline,
    /// and drop very short blips.
    private var blocks: [Segment] {
        let sorted = stats.segments.sorted { $0.start < $1.start }
        var merged: [Segment] = []
        for seg in sorted {
            if var last = merged.last,
               last.mergeKey == seg.mergeKey,
               seg.start.timeIntervalSince(last.end) < 60 {
                last.end = seg.end
                merged[merged.count - 1] = last
            } else {
                merged.append(seg)
            }
        }
        return merged.filter { $0.duration >= 5 }.reversed()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if blocks.isEmpty {
                    Card { EmptyHint(text: "Nothing tracked for this day yet") }.padding(20)
                } else {
                    ForEach(blocks) { seg in
                        TimelineRow(seg: seg)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                }
            }
            .padding(.vertical, 16)
        }
        .background(Theme.bg)
    }
}

private struct TimelineRow: View {
    let seg: Segment
    var prod: Productivity { seg.productivity }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // Time gutter
            VStack(alignment: .trailing, spacing: 2) {
                Text(formatTime(seg.start)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                Text(formatDuration(seg.duration)).font(.system(size: 10)).foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 74, alignment: .trailing)

            // Rail
            VStack(spacing: 0) {
                Circle().fill(Theme.color(for: prod)).frame(width: 10, height: 10)
                Rectangle().fill(Theme.stroke).frame(width: 2).frame(maxHeight: .infinity)
            }
            .frame(width: 10)

            // Content
            Card(padding: 12) {
                HStack(spacing: 10) {
                    if !seg.domain.isEmpty {
                        SiteIconView(domain: seg.domain, size: 26)
                    } else {
                        AppIconView(bundleId: seg.appBundleId, name: seg.appName, size: 26)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textPrimary).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(seg.appName).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            if !seg.category.isEmpty {
                                Text("·").foregroundStyle(Theme.textTertiary)
                                Text(seg.category).font(.system(size: 11))
                                    .foregroundStyle(Color(hex: Categorizer.shared.color(for: seg.category)))
                            }
                            if !seg.intent.isEmpty {
                                Text("·").foregroundStyle(Theme.textTertiary)
                                Text(seg.intent).font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                if seg.source == "ai" {
                                    Image(systemName: "sparkles").font(.system(size: 8))
                                        .foregroundStyle(Theme.accent.opacity(0.8))
                                }
                            }
                        }
                    }
                    Spacer()
                }
            }
            .padding(.bottom, 8)
        }
    }

    private var displayTitle: String {
        if !seg.title.isEmpty { return seg.title }
        if !seg.domain.isEmpty { return seg.domain }
        return seg.appName
    }
}
