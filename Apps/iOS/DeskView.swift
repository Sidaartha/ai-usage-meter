import SwiftUI
import AIUsageCore

struct DeskScreen: View {
    var snapshot: UsageSnapshot?
    var now: Date
    var night: Bool
    var online: Bool
    var statusText: String
    var settings: PhoneSettings
    var onSettings: () -> Void

    var body: some View {
        let palette = Palette.current(night: night)
        let layout = snapshot.map { DeskLayout.items(from: $0, now: now) }
        let headline = DeskHeadline.text(
            levels: snapshot?.gaugeLevels(thresholds: settings.thresholds) ?? [],
            hasError: snapshot?.hasProviderError ?? (snapshot == nil)
        )
        ZStack {
            LinearGradient(colors: [palette.cardA, palette.cardB], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [palette.glow.opacity(palette.night ? 0.10 : 0.12), .clear],
                center: UnitPoint(x: 0.18, y: 0.45),
                startRadius: 0,
                endRadius: 460
            )
            HStack(spacing: 0) {
                clockColumn(palette: palette, headline: headline)
                    .frame(maxWidth: 320)
                    .padding(.leading, 28)
                    .padding(.vertical, 22)
                Rectangle()
                    .fill(palette.edge)
                    .frame(width: 1.5)
                    .padding(.vertical, 28)
                gaugeColumn(palette: palette, layout: layout)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
            }
        }
        .ignoresSafeArea()
    }

    private func clockColumn(palette: Palette, headline: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(palette.night ? "NIGHT · DIMMED" : "DESK MODE")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(1.5)
                    .foregroundStyle(palette.sub)
                Spacer()
                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.sub)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 12)
            Text(DeskClock.time(now))
                .font(.system(size: 92, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(palette.ink)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(DeskClock.day(now))
                .font(.system(size: 18))
                .foregroundStyle(palette.sub)
                .padding(.top, 4)
            Text(headline)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.ink)
                .padding(.top, 14)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                Circle()
                    .fill(online ? palette.status : palette.sub)
                    .frame(width: 10, height: 10)
                Text(statusText)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.sub)
                    .lineLimit(2)
            }
        }
    }

    private func gaugeColumn(palette: Palette, layout: (featured: GaugeItem?, others: [GaugeItem])?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI LIMITS · USED")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(1.5)
                    .foregroundStyle(palette.sub)
                Spacer()
                Text("refreshes every \(settings.deskRefreshSeconds) s")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.sub)
            }
            if let layout, layout.featured != nil || !layout.others.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 22) {
                        if let featured = layout.featured {
                            DeskGauge(item: featured, palette: palette, settings: settings, featured: true)
                        }
                        ForEach(layout.others) { item in
                            DeskGauge(item: item, palette: palette, settings: settings, featured: false)
                        }
                    }
                    .padding(.vertical, 8)
                }
            } else {
                Spacer()
                Text("Waiting for your Mac")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Text("Pair this phone in Settings, then leave Desk mode open on the charger.")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.sub)
                Spacer()
            }
            Rectangle().fill(palette.edge).frame(height: 1.5)
            Text(palette.night
                 ? "Auto-dim from \(settings.nightStartHour):00: red palette, screen brightness lowered"
                 : "Screen stays on while this view is open · auto-dim at \(String(format: "%02d:00", settings.nightStartHour))")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.sub)
        }
    }
}

struct DeskGauge: View {
    var item: GaugeItem
    var palette: Palette
    var settings: PhoneSettings
    var featured: Bool

    var body: some View {
        let outer = ringColors(percent: item.outerPercent, providerID: item.providerID, palette: palette, thresholds: settings.thresholds)
        let inner = ringColors(percent: item.innerPercent, providerID: item.providerID, palette: palette, thresholds: settings.thresholds)
        let accent = ProviderAccent.colors(for: item.providerID)
        let captionColor: Color = {
            guard !palette.night, let percent = item.outerPercent else { return palette.sub }
            let level = settings.thresholds.level(for: percent)
            return level == .normal ? palette.sub : outer[0]
        }()
        VStack(spacing: 10) {
            ZStack {
                RingGauge(
                    percent: item.outerPercent ?? 0,
                    lineWidth: featured ? 14 : 12,
                    colors: item.outerPercent == nil ? [palette.sub, palette.sub] : outer,
                    track: palette.track
                )
                if let innerPercent = item.innerPercent {
                    RingGauge(percent: innerPercent, lineWidth: featured ? 12 : 10, colors: inner, track: palette.track)
                        .padding(featured ? 20 : 16)
                }
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(item.centerText)
                            .font(.system(size: item.centerIsPercent ? (featured ? 40 : 32) : 18, weight: .bold, design: .rounded))
                            .foregroundStyle(palette.ink)
                            .minimumScaleFactor(0.4)
                            .lineLimit(1)
                        if item.centerIsPercent {
                            Text("%")
                                .font(.system(size: featured ? 18 : 15, weight: .semibold, design: .rounded))
                                .foregroundStyle(palette.sub)
                        }
                    }
                    if let caption = item.innerCaption {
                        Text(caption)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.sub)
                    }
                }
                .padding(.horizontal, featured ? 28 : 22)
            }
            .frame(width: featured ? 156 : 120, height: featured ? 156 : 120)
            HStack(spacing: 6) {
                Circle()
                    .fill(palette.night ? palette.ink : accent[0])
                    .frame(width: 8, height: 8)
                Text(item.label)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
            }
            Text(item.caption)
                .font(.system(size: 12.5))
                .foregroundStyle(captionColor)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(width: featured ? 150 : 120)
            if item.unofficial {
                Text("unofficial")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.sub)
            }
        }
    }
}
