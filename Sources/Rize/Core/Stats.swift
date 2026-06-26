import Foundation

/// Aggregates raw segments into the numbers the dashboard shows.
enum Stats {

    static func dayStats(for date: Date) -> DayStats {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: date)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let segments = Database.shared.segments(from: dayStart, to: dayEnd)
        return aggregate(segments, dayStart: dayStart, dayEnd: dayEnd, date: dayStart)
    }

    /// Aggregate, clipping each segment to the [dayStart, dayEnd] window so a
    /// segment spanning midnight is counted on the correct day.
    static func aggregate(_ rawSegments: [Segment], dayStart: Date, dayEnd: Date, date: Date) -> DayStats {
        var stats = DayStats(date: date)

        var catSeconds: [String: TimeInterval] = [:]
        var appSeconds: [String: (name: String, secs: TimeInterval, cat: String, prod: Productivity)] = [:]
        var siteSeconds: [String: (secs: TimeInterval, cat: String, prod: Productivity)] = [:]
        var hours: [Int: HourBucket] = [:]
        var clipped: [Segment] = []

        let cal = Calendar.current

        for seg in rawSegments {
            let s = max(seg.start, dayStart)
            let e = min(seg.end, dayEnd)
            let dur = e.timeIntervalSince(s)
            guard dur > 0 else { continue }

            var c = seg
            c.start = s; c.end = e
            clipped.append(c)

            stats.totalTracked += dur
            switch seg.productivity {
            case .productive: stats.productiveTime += dur
            case .neutral: stats.neutralTime += dur
            case .distracting: stats.distractingTime += dur
            }

            catSeconds[seg.category, default: 0] += dur

            var a = appSeconds[seg.appBundleId] ?? (seg.appName, 0, seg.category, seg.productivity)
            a.secs += dur; a.name = seg.appName
            appSeconds[seg.appBundleId] = a

            if !seg.domain.isEmpty {
                var st = siteSeconds[seg.domain] ?? (0, seg.category, seg.productivity)
                st.secs += dur
                siteSeconds[seg.domain] = st
            }

            // Distribute across hour buckets the segment touches.
            distributeIntoHours(start: s, end: e, productivity: seg.productivity, into: &hours, cal: cal, dayStart: dayStart)
        }

        stats.segments = clipped

        stats.categories = catSeconds.map { name, secs in
            CategoryStat(category: Category(name: name,
                                            colorHex: Categorizer.shared.color(for: name),
                                            productivity: .neutral),
                         seconds: secs)
        }.sorted { $0.seconds > $1.seconds }

        stats.apps = appSeconds.map { bundle, v in
            AppStat(bundleId: bundle, name: v.name, seconds: v.secs, category: v.cat, productivity: v.prod)
        }.sorted { $0.seconds > $1.seconds }

        stats.sites = siteSeconds.map { domain, v in
            SiteStat(domain: domain, seconds: v.secs, category: v.cat, productivity: v.prod)
        }.sorted { $0.seconds > $1.seconds }

        stats.hours = (0..<24).map { hours[$0] ?? HourBucket(hour: $0, productive: 0, neutral: 0, distracting: 0) }

        stats.focusTime = focusTime(from: clipped)
        return stats
    }

    private static func distributeIntoHours(start: Date, end: Date, productivity: Productivity,
                                            into hours: inout [Int: HourBucket], cal: Calendar, dayStart: Date) {
        var cursor = start
        while cursor < end {
            let hour = cal.component(.hour, from: cursor)
            let nextHour = cal.date(bySettingHour: hour, minute: 59, second: 59, of: cursor)!.addingTimeInterval(1)
            let chunkEnd = min(end, nextHour)
            let dur = chunkEnd.timeIntervalSince(cursor)
            var b = hours[hour] ?? HourBucket(hour: hour, productive: 0, neutral: 0, distracting: 0)
            switch productivity {
            case .productive: b.productive += dur
            case .neutral: b.neutral += dur
            case .distracting: b.distracting += dur
            }
            hours[hour] = b
            cursor = chunkEnd
        }
    }

    /// "Focus time" = total time inside focus sessions. A focus session is a run of
    /// predominantly-productive segments, tolerating brief (<2 min) interruptions,
    /// that lasts at least 15 minutes overall.
    private static func focusTime(from segments: [Segment]) -> TimeInterval {
        let sorted = segments.sorted { $0.start < $1.start }
        var total: TimeInterval = 0

        var runStart: Date?
        var runEnd: Date?
        var runProductive: TimeInterval = 0

        func flush() {
            if let s = runStart, let e = runEnd {
                let span = e.timeIntervalSince(s)
                if span >= 15 * 60 && runProductive >= span * 0.6 {
                    total += runProductive
                }
            }
            runStart = nil; runEnd = nil; runProductive = 0
        }

        for seg in sorted {
            if let e = runEnd, seg.start.timeIntervalSince(e) > 5 * 60 {
                flush()   // gap too large -> session ended
            }
            if seg.productivity == .distracting && seg.duration > 2 * 60 {
                flush()   // long distraction breaks focus
                continue
            }
            if runStart == nil { runStart = seg.start }
            runEnd = seg.end
            if seg.productivity == .productive { runProductive += seg.duration }
        }
        flush()
        return total
    }
}
