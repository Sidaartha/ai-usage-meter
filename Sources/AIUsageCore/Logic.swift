import Foundation

public struct Thresholds: Codable, Equatable, Sendable {
    public var warnPercent: Int
    public var alertPercent: Int

    public init(warnPercent: Int, alertPercent: Int) {
        self.warnPercent = warnPercent
        self.alertPercent = alertPercent
    }

    public static let standard = Thresholds(warnPercent: 75, alertPercent: 90)

    public func normalized() -> Thresholds {
        var warn = min(100, max(1, warnPercent))
        var alert = min(100, max(1, alertPercent))
        if alert < warn {
            swap(&warn, &alert)
        }
        return Thresholds(warnPercent: warn, alertPercent: alert)
    }

    public func level(for percent: Int) -> UsageLevel {
        let thresholds = normalized()
        if percent >= thresholds.alertPercent { return .alert }
        if percent >= thresholds.warnPercent { return .warn }
        return .normal
    }
}

public enum UsageLevel: String, Codable, Equatable, Sendable {
    case normal
    case warn
    case alert

    /// Empty when the gauge should stay on the provider colour.
    public var word: String {
        switch self {
        case .normal: return ""
        case .warn: return "running low"
        case .alert: return "almost out"
        }
    }

    var rank: Int {
        switch self {
        case .normal: return 0
        case .warn: return 1
        case .alert: return 2
        }
    }
}

public struct ThresholdCrossing: Equatable, Sendable {
    public var providerID: String
    public var providerLabel: String
    public var window: String
    public var level: UsageLevel
    public var usedPct: Int

    public init(providerID: String, providerLabel: String, window: String, level: UsageLevel, usedPct: Int) {
        self.providerID = providerID
        self.providerLabel = providerLabel
        self.window = window
        self.level = level
        self.usedPct = usedPct
    }
}

public enum ThresholdWatch {
    public static func key(providerID: String, window: String) -> String {
        providerID + "/" + window
    }

    /// Returns crossings where the level moved up into warn or alert.
    public static func crossings(
        previous: [String: UsageLevel],
        snapshot: UsageSnapshot,
        thresholds: Thresholds
    ) -> (events: [ThresholdCrossing], levels: [String: UsageLevel]) {
        var levels: [String: UsageLevel] = [:]
        var events: [ThresholdCrossing] = []
        for provider in snapshot.providers where provider.error == nil {
            for window in provider.windows ?? [] {
                let level = thresholds.level(for: window.usedPct)
                let key = key(providerID: provider.id, window: window.name)
                levels[key] = level
                let before = previous[key] ?? .normal
                if level.rank > before.rank && level != .normal {
                    events.append(ThresholdCrossing(
                        providerID: provider.id,
                        providerLabel: provider.label,
                        window: window.name,
                        level: level,
                        usedPct: window.usedPct
                    ))
                }
            }
        }
        return (events, levels)
    }
}

public enum DeskHeadline {
    public static func text(levels: [UsageLevel], hasError: Bool) -> String {
        if levels.contains(.alert) { return "One limit almost out" }
        if levels.contains(.warn) { return "One limit running low" }
        if levels.isEmpty && hasError { return "No usage data" }
        return "All limits comfortable"
    }
}

public enum NightWindow {
    /// Night runs from `start` inclusive to `end` exclusive, wrapping past midnight.
    /// 22 and 7 match 22:00–07:00: 22:00 is night and 07:00 is morning.
    public static func isNight(hour: Int, start: Int = 22, end: Int = 7) -> Bool {
        let hour = normalize(hour)
        let start = normalize(start)
        let end = normalize(end)
        if start == end { return false }
        if start < end {
            return hour >= start && hour < end
        }
        return hour >= start || hour < end
    }

    private static func normalize(_ hour: Int) -> Int {
        ((hour % 24) + 24) % 24
    }
}

public enum Pace: String, Equatable, Sendable {
    case onPace = "On pace"
    case ahead = "Ahead of pace"
    case likelyToRunOut = "Likely to run out"
}

public enum PaceEstimate {
    /// Compares used percent with the fraction of the window already elapsed.
    /// Up to 15% ahead of that line is "On pace". Faster than that, but under
    /// 1.5x, is "Ahead of pace". 1.5x or more is "Likely to run out".
    /// The first 10% of a window stays "On pace" so one early request does not alarm.
    public static func pace(usedPct: Int, windowSeconds: Int, resetsAt: Date, now: Date) -> Pace {
        let total = Double(windowSeconds)
        guard total > 0 else { return .onPace }
        let remaining = resetsAt.timeIntervalSince(now)
        let elapsed = total - remaining
        guard elapsed >= max(60, total * 0.1) else { return .onPace }
        let expected = elapsed / total * 100
        guard expected > 0 else { return .onPace }
        let ratio = Double(usedPct) / expected
        if ratio >= 1.5 { return .likelyToRunOut }
        if ratio > 1.15 { return .ahead }
        return .onPace
    }

    public static func windowSeconds(named name: String) -> Int? {
        switch name {
        case "5h":
            return 18_000
        case "7d", "7d opus", "7d sonnet":
            return 604_800
        case "month", "credit":
            return 30 * 86_400
        default:
            return nil
        }
    }
}

public enum Freshness {
    public static let listStale: TimeInterval = 5 * 60
    public static let widgetStale: TimeInterval = 15 * 60

    public static func isStale(updatedAt: Date, now: Date, after seconds: TimeInterval) -> Bool {
        now.timeIntervalSince(updatedAt) > seconds
    }
}

public func resetCountdown(from now: Date, until resetsAt: Date) -> String {
    let seconds = Int(resetsAt.timeIntervalSince(now).rounded(.down))
    if seconds <= 0 { return "now" }
    let days = seconds / 86_400
    let hours = (seconds % 86_400) / 3600
    let minutes = (seconds % 3600) / 60
    if days > 0 { return "\(days)d \(hours)h" }
    if hours > 0 { return "\(hours)h \(minutes)m" }
    return "\(minutes)m"
}

public func updatedAgo(from updated: Date, now: Date) -> String {
    let seconds = Int(now.timeIntervalSince(updated).rounded(.down))
    if seconds < 5 { return "just now" }
    if seconds < 60 { return "\(seconds) s ago" }
    if seconds < 3600 { return "\(seconds / 60) m ago" }
    if seconds < 86_400 { return "\(seconds / 3600) h ago" }
    return "\(seconds / 86_400) d ago"
}

public func windowName(seconds: Int) -> String {
    switch seconds {
    case 18_000:
        return "5h"
    case 604_800:
        return "7d"
    default:
        if seconds > 0, seconds % 86_400 == 0 { return "\(seconds / 86_400)d" }
        if seconds > 0, seconds % 3600 == 0 { return "\(seconds / 3600)h" }
        if seconds > 0 { return "\(max(1, seconds / 60))m" }
        return "limit"
    }
}

public func windowName(minutes: Int) -> String {
    windowName(seconds: minutes * 60)
}

public struct UsageSample: Codable, Equatable, Sendable {
    public var at: Date
    public var providerID: String
    public var window: String
    public var usedPct: Int

    public init(at: Date, providerID: String, window: String, usedPct: Int) {
        self.at = at
        self.providerID = providerID
        self.window = window
        self.usedPct = usedPct
    }
}

public enum UsageHistory {
    public static func merging(
        existing: [UsageSample],
        snapshot: UsageSnapshot,
        now: Date,
        minGap: TimeInterval = 15 * 60,
        retention: TimeInterval = 8 * 86_400
    ) -> [UsageSample] {
        var samples = existing.filter { now.timeIntervalSince($0.at) <= retention }
        for provider in snapshot.providers where provider.error == nil {
            for window in provider.windows ?? [] {
                let last = samples.last { $0.providerID == provider.id && $0.window == window.name }
                if let last, now.timeIntervalSince(last.at) < minGap, last.usedPct == window.usedPct {
                    continue
                }
                samples.append(UsageSample(
                    at: now,
                    providerID: provider.id,
                    window: window.name,
                    usedPct: window.usedPct
                ))
            }
        }
        return samples
    }

    public static func series(providerID: String, window: String, samples: [UsageSample]) -> [UsageSample] {
        samples
            .filter { $0.providerID == providerID && $0.window == window }
            .sorted { $0.at < $1.at }
    }
}

public struct ListRow: Equatable, Sendable, Identifiable {
    public var providerID: String
    public var label: String
    public var window: String
    public var percent: Int?
    public var right: String
    public var error: String?
    public var unofficial: Bool

    public var id: String { providerID + "/" + window }

    public init(
        providerID: String,
        label: String,
        window: String,
        percent: Int?,
        right: String,
        error: String? = nil,
        unofficial: Bool = false
    ) {
        self.providerID = providerID
        self.label = label
        self.window = window
        self.percent = percent
        self.right = right
        self.error = error
        self.unofficial = unofficial
    }
}

public enum SnapshotRows {
    public static func listRows(snapshot: UsageSnapshot, now: Date) -> [ListRow] {
        snapshot.providers.flatMap { rows(for: $0, now: now) }
    }

    static func rows(for provider: ProviderUsage, now: Date) -> [ListRow] {
        if let error = provider.error, (provider.windows ?? []).isEmpty {
            return [ListRow(
                providerID: provider.id,
                label: provider.label,
                window: "status",
                percent: nil,
                right: error,
                error: error,
                unofficial: provider.unofficial == true
            )]
        }
        var rows: [ListRow] = (provider.windows ?? []).map { window in
            ListRow(
                providerID: provider.id,
                label: provider.label,
                window: window.name,
                percent: window.usedPct,
                right: window.resetsAt.map { resetCountdown(from: now, until: $0) } ?? "",
                unofficial: provider.unofficial == true
            )
        }
        if rows.isEmpty, let credits = provider.credits {
            let right: String
            if let remaining = credits.remainingUsd {
                right = usdString(remaining) + " left"
            } else if let spent = credits.spentUsd {
                right = usdString(spent) + " spent"
            } else {
                right = ""
            }
            rows.append(ListRow(
                providerID: provider.id,
                label: provider.label,
                window: credits.spentUsd != nil && credits.remainingUsd == nil ? "spend" : "credit",
                percent: credits.usedPercent,
                right: right,
                unofficial: provider.unofficial == true
            ))
        }
        return rows
    }
}

public struct GaugeItem: Equatable, Sendable, Identifiable {
    public var providerID: String
    public var label: String
    public var outerPercent: Int?
    public var innerPercent: Int?
    public var innerCaption: String?
    public var centerText: String
    public var centerIsPercent: Bool
    public var caption: String
    public var error: String?
    public var unofficial: Bool

    public var id: String { providerID }

    public init(
        providerID: String,
        label: String,
        outerPercent: Int?,
        innerPercent: Int?,
        innerCaption: String?,
        centerText: String,
        centerIsPercent: Bool,
        caption: String,
        error: String?,
        unofficial: Bool
    ) {
        self.providerID = providerID
        self.label = label
        self.outerPercent = outerPercent
        self.innerPercent = innerPercent
        self.innerCaption = innerCaption
        self.centerText = centerText
        self.centerIsPercent = centerIsPercent
        self.caption = caption
        self.error = error
        self.unofficial = unofficial
    }
}

public enum DeskLayout {
    public static func items(from snapshot: UsageSnapshot, now: Date) -> (featured: GaugeItem?, others: [GaugeItem]) {
        let items = snapshot.providers.map { item(for: $0, now: now) }
        let featured = items.first { $0.providerID == ProviderID.claude }
        let others = items.filter { $0.providerID != ProviderID.claude }
        return (featured, others)
    }

    public static func item(for provider: ProviderUsage, now: Date) -> GaugeItem {
        if let error = provider.error, provider.gaugePercent() == nil {
            return GaugeItem(
                providerID: provider.id,
                label: provider.label,
                outerPercent: nil,
                innerPercent: nil,
                innerCaption: nil,
                centerText: "—",
                centerIsPercent: false,
                caption: error,
                error: error,
                unofficial: provider.unofficial == true
            )
        }
        let outer = provider.primaryWindow()
        let inner = provider.window(named: "7d").flatMap { window -> UsageWindow? in
            guard window.name != outer?.name else { return nil }
            return window
        }
        let percent = outer?.usedPct ?? provider.credits?.usedPercent
        let centerIsPercent = percent != nil
        let center: String
        if let percent {
            center = "\(percent)"
        } else if let remaining = provider.credits?.remainingUsd {
            center = usdString(remaining)
        } else if let spent = provider.credits?.spentUsd {
            center = usdString(spent)
        } else {
            center = "—"
        }
        let caption = caption(provider: provider, outer: outer, now: now)
        let innerCaption: String?
        if let inner {
            innerCaption = "\(outer?.name ?? "5h") · 7d \(inner.usedPct)%"
        } else {
            innerCaption = nil
        }
        return GaugeItem(
            providerID: provider.id,
            label: provider.label,
            outerPercent: percent,
            innerPercent: inner?.usedPct,
            innerCaption: innerCaption,
            centerText: center,
            centerIsPercent: centerIsPercent,
            caption: caption,
            error: provider.error,
            unofficial: provider.unofficial == true
        )
    }

    private static func caption(provider: ProviderUsage, outer: UsageWindow?, now: Date) -> String {
        if let remaining = provider.credits?.remainingUsd, outer != nil || provider.credits?.limitUsd != nil {
            let name = outer?.name ?? "credit"
            return name + " · " + usdString(remaining) + " left"
        }
        if let outer, let resetsAt = outer.resetsAt {
            return outer.name + " · " + resetCountdown(from: now, until: resetsAt)
        }
        if let outer {
            return outer.name
        }
        if let spent = provider.credits?.spentUsd, provider.credits?.remainingUsd == nil {
            return "spent " + usdString(spent)
        }
        if let remaining = provider.credits?.remainingUsd {
            return usdString(remaining) + " left"
        }
        return ""
    }
}

public struct PhoneSettings: Codable, Equatable, Sendable {
    public var deskRefreshSeconds: Int
    public var nightStartHour: Int
    public var nightEndHour: Int
    public var thresholds: Thresholds
    public var notifyNearLimit: Bool
    public var previewNight: Bool

    public init(
        deskRefreshSeconds: Int = 30,
        nightStartHour: Int = 22,
        nightEndHour: Int = 7,
        thresholds: Thresholds = .standard,
        notifyNearLimit: Bool = true,
        previewNight: Bool = false
    ) {
        self.deskRefreshSeconds = deskRefreshSeconds
        self.nightStartHour = nightStartHour
        self.nightEndHour = nightEndHour
        self.thresholds = thresholds
        self.notifyNearLimit = notifyNearLimit
        self.previewNight = previewNight
    }

    public static let standard = PhoneSettings()

    public func normalized() -> PhoneSettings {
        var copy = self
        copy.deskRefreshSeconds = clampedDeskRefresh(deskRefreshSeconds)
        copy.nightStartHour = ((nightStartHour % 24) + 24) % 24
        copy.nightEndHour = ((nightEndHour % 24) + 24) % 24
        copy.thresholds = thresholds.normalized()
        return copy
    }
}

public func clampedPollInterval(_ seconds: Int) -> Int {
    min(120, max(60, seconds))
}

public func clampedDeskRefresh(_ seconds: Int) -> Int {
    min(120, max(15, seconds))
}

public func expandHome(_ path: String, home: String) -> String {
    if path == "~" { return home }
    if path.hasPrefix("~/") {
        return home + path.dropFirst(1)
    }
    return path
}

public func redact(_ message: String, secrets: [String], limit: Int = 80) -> String {
    var text = message.replacingOccurrences(of: "\n", with: " ")
    text = text.replacingOccurrences(of: "\r", with: " ")
    for secret in secrets where secret.count >= 4 {
        text = text.replacingOccurrences(of: secret, with: "•••")
    }
    if text.count > limit {
        let end = text.index(text.startIndex, offsetBy: limit - 1)
        text = String(text[..<end]) + "…"
    }
    return text
}
