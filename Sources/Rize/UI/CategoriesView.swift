import SwiftUI

struct CategoriesView: View {
    let stats: DayStats

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader(title: "Time by category")
                        if stats.categories.isEmpty {
                            EmptyHint(text: "No activity yet")
                        } else {
                            ForEach(stats.categories) { c in
                                let frac = stats.totalTracked > 0 ? c.seconds / stats.totalTracked : 0
                                VStack(spacing: 8) {
                                    HStack {
                                        Dot(color: Color(hex: c.category.colorHex), size: 11)
                                        Text(c.category.name).font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Theme.textPrimary)
                                        Spacer()
                                        Text("\(Int(frac * 100))%").font(.system(size: 12))
                                            .foregroundStyle(Theme.textTertiary)
                                        Text(formatDuration(c.seconds)).font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Theme.textPrimary).frame(width: 70, alignment: .trailing)
                                    }
                                    ProportionBar(fraction: frac, color: Color(hex: c.category.colorHex), height: 10)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
    }
}

struct AppsView: View {
    let stats: DayStats
    var onReclassify: () -> Void

    private let allCategories = Array(Categorizer.palette.keys).sorted()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Applications", subtitle: "Click a category or rating to reclassify")
                        if stats.apps.isEmpty {
                            EmptyHint(text: "No activity yet")
                        } else {
                            ForEach(stats.apps) { a in
                                RowEditor(
                                    icon: AnyView(AppIconView(bundleId: a.bundleId, name: a.name, size: 26)),
                                    title: a.name,
                                    seconds: a.seconds,
                                    category: a.category,
                                    productivity: a.productivity,
                                    categories: allCategories,
                                    onPick: { cat, prod in
                                        Categorizer.shared.setOverride(forApp: a.bundleId, category: cat, productivity: prod)
                                        onReclassify()
                                    }
                                )
                            }
                        }
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Websites")
                        if stats.sites.isEmpty {
                            EmptyHint(text: "No website activity yet")
                        } else {
                            ForEach(stats.sites) { s in
                                RowEditor(
                                    icon: AnyView(SiteIconView(domain: s.domain, size: 26)),
                                    title: s.domain,
                                    seconds: s.seconds,
                                    category: s.category,
                                    productivity: s.productivity,
                                    categories: allCategories,
                                    onPick: { cat, prod in
                                        Categorizer.shared.setOverride(forDomain: s.domain, category: cat, productivity: prod)
                                        onReclassify()
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.bg)
    }
}

private struct RowEditor: View {
    let icon: AnyView
    let title: String
    let seconds: TimeInterval
    let category: String
    let productivity: Productivity
    let categories: [String]
    let onPick: (String, Productivity) -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.textPrimary).lineLimit(1)
            Spacer()

            Menu {
                ForEach(categories, id: \.self) { cat in
                    Button(cat) { onPick(cat, productivity) }
                }
            } label: {
                HStack(spacing: 5) {
                    Dot(color: Color(hex: Categorizer.shared.color(for: category)), size: 7)
                    Text(category).font(.system(size: 11))
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .foregroundStyle(Theme.textSecondary)

            Menu {
                ForEach(Productivity.allCases, id: \.self) { p in
                    Button(p.label) { onPick(category, p) }
                }
            } label: {
                Text(productivity.label).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.color(for: productivity))
            }
            .menuStyle(.borderlessButton).fixedSize()

            Text(formatDuration(seconds)).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary).frame(width: 66, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }
}
