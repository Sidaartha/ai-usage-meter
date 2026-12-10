import WidgetKit
import SwiftUI
import AIUsageCore

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot?
    let isStale: Bool
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), snapshot: .sample, isStale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(UsageEntry(date: Date(), snapshot: UsageStore.cached() ?? .sample, isStale: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        Task {
            let fresh = try? await UsageStore.fetch()
            let snapshot = fresh ?? UsageStore.cached()
            let stale: Bool
            if let fresh {
                stale = Freshness.isStale(updatedAt: fresh.updatedAt, now: Date(), after: Freshness.widgetStale)
            } else {
                stale = true
            }
            let entry = UsageEntry(date: Date(), snapshot: snapshot, isStale: stale)
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
        }
    }
}

struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AIUsage", provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetCardBackground(night: widgetNight)
                }
        }
        .configurationDisplayName("AI usage")
        .description("Claude, Codex, Cursor and the other meters at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }

    private var widgetNight: Bool {
        let settings = UsageStore.loadSettings()
        let hour = Calendar.current.component(.hour, from: Date())
        return NightWindow.isNight(hour: hour, start: settings.nightStartHour, end: settings.nightEndHour)
    }
}

struct WidgetCardBackground: View {
    var night: Bool

    var body: some View {
        let palette = Palette.current(night: night)
        LinearGradient(colors: [palette.cardA, palette.cardB], startPoint: .top, endPoint: .bottom)
    }
}

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    var entry: UsageEntry

    var body: some View {
        let settings = UsageStore.loadSettings()
        let night = NightWindow.isNight(
            hour: Calendar.current.component(.hour, from: entry.date),
            start: settings.nightStartHour,
            end: settings.nightEndHour
        )
        let palette = Palette.current(night: night)
        Group {
            if family == .systemMedium {
                MediumUsageWidget(entry: entry, palette: palette, settings: settings)
            } else {
                SmallUsageWidget(entry: entry, palette: palette, settings: settings, showsBackground: showsBackground)
            }
        }
        .widgetURL(URL(string: widgetLink))
    }

    private var widgetLink: String {
        guard let snapshot = entry.snapshot else { return "aiusage://provider/\(ProviderID.claude)" }
        let layout = DeskLayout.items(from: snapshot, now: entry.date)
        let id = layout.featured?.providerID ?? layout.others.first?.providerID ?? ProviderID.claude
        return "aiusage://provider/\(id)"
    }
}

struct SmallUsageWidget: View {
    var entry: UsageEntry
    var palette: Palette
    var settings: PhoneSettings
    var showsBackground: Bool

    var body: some View {
        let item = entry.snapshot.flatMap { DeskLayout.items(from: $0, now: entry.date).featured }
            ?? entry.snapshot.flatMap { DeskLayout.items(from: $0, now: entry.date).others.first }
        let line: CGFloat = showsBackground ? 10 : 14
        VStack(spacing: 4) {
            if let item {
                ZStack {
                    RingGauge(
                        percent: item.outerPercent ?? 0,
                        lineWidth: line,
                        colors: ringColors(percent: item.outerPercent, providerID: item.providerID, palette: palette, thresholds: settings.thresholds),
                        track: palette.track
                    )
                    if let inner = item.innerPercent {
                        RingGauge(
                            percent: inner,
                            lineWidth: line,
                            colors: ringColors(percent: inner, providerID: item.providerID, palette: palette, thresholds: settings.thresholds),
                            track: palette.track
                        )
                        .padding(showsBackground ? 14 : 18)
                    }
                    VStack(spacing: 0) {
                        Text(item.centerIsPercent ? item.centerText + "%" : item.centerText)
                            .font(.system(size: showsBackground ? 22 : 34, weight: .bold, design: .rounded))
                            .foregroundStyle(palette.ink)
                            .minimumScaleFactor(0.5)
                        if let inner = item.innerCaption {
                            Text(inner)
                                .font(.system(size: 9))
                                .foregroundStyle(palette.sub)
                        }
                    }
                }
                Text(item.label)
                    .font(.system(size: showsBackground ? 12 : 15, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text(caption(item))
                    .font(.system(size: 10))
                    .foregroundStyle(captionColor(item))
                    .lineLimit(1)
            } else {
                Text("No data")
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                Text("Open AI Usage")
                    .font(.caption)
                    .foregroundStyle(palette.sub)
            }
            if entry.isStale {
                Text("stale")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.sub)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func caption(_ item: GaugeItem) -> String {
        guard let percent = item.outerPercent else { return item.caption }
        let word = settings.thresholds.level(for: percent).word
        if word.isEmpty { return item.caption }
        return word + " · " + item.caption
    }

    private func captionColor(_ item: GaugeItem) -> Color {
        guard !palette.night, let percent = item.outerPercent else { return palette.sub }
        let level = settings.thresholds.level(for: percent)
        if level == .normal { return palette.sub }
        return ringColors(percent: percent, providerID: item.providerID, palette: palette, thresholds: settings.thresholds)[0]
    }
}

struct MediumUsageWidget: View {
    var entry: UsageEntry
    var palette: Palette
    var settings: PhoneSettings

    var body: some View {
        let rows = entry.snapshot.map { Array(SnapshotRows.listRows(snapshot: $0, now: entry.date).prefix(5)) } ?? []
        VStack(alignment: .leading, spacing: 3) {
            if rows.isEmpty {
                Text("No usage yet")
                    .foregroundStyle(palette.ink)
            }
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Circle()
                        .fill(palette.night ? palette.ink : ProviderAccent.colors(for: row.providerID)[0])
                        .frame(width: 7, height: 7)
                    Text(row.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Text(row.window)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.sub)
                    Spacer(minLength: 4)
                    if let percent = row.percent {
                        UsageBar(
                            percent: percent,
                            color: ringColors(percent: percent, providerID: row.providerID, palette: palette, thresholds: settings.thresholds)[0],
                            track: palette.track
                        )
                        .frame(width: 54)
                        Text("\(percent)%")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(percentColor(row))
                            .frame(width: 36, alignment: .trailing)
                    }
                    Text(row.right)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.sub)
                        .lineLimit(1)
                        .frame(width: 52, alignment: .trailing)
                }
            }
            HStack {
                Spacer()
                Text(entry.isStale ? "stale" : "updated \(DeskClock.time(entry.snapshot?.updatedAt ?? entry.date))")
                    .font(.system(size: 9))
                    .foregroundStyle(palette.sub)
            }
        }
    }

    private func percentColor(_ row: ListRow) -> Color {
        guard !palette.night, let percent = row.percent else { return palette.ink }
        let level = settings.thresholds.level(for: percent)
        if level == .normal { return palette.ink }
        return ringColors(percent: percent, providerID: row.providerID, palette: palette, thresholds: settings.thresholds)[0]
    }
}

@main
struct UsageWidgetBundle: WidgetBundle {
    var body: some Widget {
        UsageWidget()
    }
}
