import Foundation

/// Wire format shared with a LAN client such as an ESP32.
/// Unknown keys are ignored. Nil fields are left out of the JSON.
public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var updatedAt: Date
    public var providers: [ProviderUsage]

    public init(updatedAt: Date, providers: [ProviderUsage]) {
        self.updatedAt = updatedAt
        self.providers = providers
    }

    public static func decode(_ data: Data) throws -> UsageSnapshot {
        try JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

public struct ProviderUsage: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var windows: [UsageWindow]?
    public var credits: Credits?
    public var error: String?
    /// True when the numbers came from an undocumented endpoint.
    public var unofficial: Bool?
    public var note: String?
    /// `statusline`, `oauth`, `session-log`, `wham`, `usage-summary`, or `api`.
    public var source: String?

    public init(
        id: String,
        label: String,
        windows: [UsageWindow]? = nil,
        credits: Credits? = nil,
        error: String? = nil,
        unofficial: Bool? = nil,
        note: String? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.label = label
        self.windows = windows
        self.credits = credits
        self.error = error
        self.unofficial = unofficial
        self.note = note
        self.source = source
    }
}

public struct UsageWindow: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var usedPct: Int
    public var resetsAt: Date?

    public var id: String { name }

    public init(name: String, usedPct: Int, resetsAt: Date?) {
        self.name = name
        self.usedPct = usedPct
        self.resetsAt = resetsAt
    }
}

public struct Credits: Codable, Equatable, Sendable {
    public var remainingUsd: Double?
    public var limitUsd: Double?
    public var spentUsd: Double?

    public init(remainingUsd: Double? = nil, limitUsd: Double? = nil, spentUsd: Double? = nil) {
        self.remainingUsd = remainingUsd
        self.limitUsd = limitUsd
        self.spentUsd = spentUsd
    }

    public var usedPercent: Int? {
        guard let remainingUsd, let limitUsd, limitUsd > 0, remainingUsd.isFinite, limitUsd.isFinite else { return nil }
        return clampPercent((limitUsd - remainingUsd) / limitUsd * 100)
    }
}

public enum ProviderID {
    public static let claude = "claude"
    public static let codex = "codex"
    public static let cursor = "cursor"
    public static let openRouter = "openrouter"
    public static let openAI = "openai"
    public static let anthropic = "anthropic"
    public static let xai = "xai"
}

extension UsageSnapshot {
    private enum CodingKeys: String, CodingKey {
        case updatedAt = "updated_at"
        case providers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let epoch = try container.decode(FlexibleEpoch.self, forKey: .updatedAt)
        updatedAt = epoch.date
        providers = try container.decode([ProviderUsage].self, forKey: .providers)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Int(updatedAt.timeIntervalSince1970.rounded()), forKey: .updatedAt)
        try container.encode(providers, forKey: .providers)
    }
}

extension ProviderUsage {
    private enum CodingKeys: String, CodingKey {
        case id, label, windows, credits, error, unofficial, note, source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        windows = try container.decodeIfPresent([UsageWindow].self, forKey: .windows)
        credits = try container.decodeIfPresent(Credits.self, forKey: .credits)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        unofficial = try container.decodeIfPresent(Bool.self, forKey: .unofficial)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        source = try container.decodeIfPresent(String.self, forKey: .source)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encodeIfPresent(windows, forKey: .windows)
        try container.encodeIfPresent(credits, forKey: .credits)
        try container.encodeIfPresent(error, forKey: .error)
        if unofficial == true {
            try container.encode(true, forKey: .unofficial)
        }
        try container.encodeIfPresent(note, forKey: .note)
        try container.encodeIfPresent(source, forKey: .source)
    }
}

extension UsageWindow {
    private enum CodingKeys: String, CodingKey {
        case name
        case usedPct = "used_pct"
        case resetsAt = "resets_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        usedPct = try container.decode(FlexibleEpoch.self, forKey: .usedPct).asInt
        resetsAt = try container.decodeIfPresent(FlexibleEpoch.self, forKey: .resetsAt)?.date
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(usedPct, forKey: .usedPct)
        if let resetsAt {
            try container.encode(Int(resetsAt.timeIntervalSince1970.rounded()), forKey: .resetsAt)
        }
    }
}

extension Credits {
    private enum CodingKeys: String, CodingKey {
        case remainingUsd = "remaining_usd"
        case limitUsd = "limit_usd"
        case spentUsd = "spent_usd"
    }
}

struct FlexibleEpoch: Decodable {
    var date: Date
    var asInt: Int

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let number: Double
        if let int = try? container.decode(Int.self) {
            number = Double(int)
        } else if let double = try? container.decode(Double.self) {
            number = double
        } else if let string = try? container.decode(String.self), let double = Double(string) {
            number = double
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a number")
        }
        asInt = Int(number.rounded())
        date = Date(timeIntervalSince1970: number)
    }
}

public func usedPercent(remaining: Double, limit: Double) -> Int? {
    guard limit > 0, remaining.isFinite, limit.isFinite else { return nil }
    return clampPercent((limit - remaining) / limit * 100)
}

public func usdString(_ value: Double) -> String {
    guard value.isFinite else { return "$0.00" }
    if value < 0 {
        return "-$" + String(format: "%.2f", -value)
    }
    return "$" + String(format: "%.2f", value)
}

public extension ProviderUsage {
    /// Prefer the 5-hour window, then the fullest window.
    func primaryWindow() -> UsageWindow? {
        guard let windows, !windows.isEmpty else { return nil }
        if let fiveHour = windows.first(where: { $0.name == "5h" }) {
            return fiveHour
        }
        return windows.max { $0.usedPct < $1.usedPct }
    }

    func window(named name: String) -> UsageWindow? {
        windows?.first { $0.name == name }
    }

    func gaugePercent() -> Int? {
        if let window = primaryWindow() {
            return window.usedPct
        }
        return credits?.usedPercent
    }
}

public extension UsageSnapshot {
    static var sample: UsageSnapshot {
        let now = Date(timeIntervalSince1970: 1_765_350_000)
        return UsageSnapshot(updatedAt: now, providers: [
            ProviderUsage(
                id: ProviderID.claude,
                label: "Claude Code",
                windows: [
                    UsageWindow(name: "5h", usedPct: 34, resetsAt: now.addingTimeInterval(3 * 3600 + 12 * 60)),
                    UsageWindow(name: "7d", usedPct: 21, resetsAt: now.addingTimeInterval(4 * 86400 + 6 * 3600)),
                ],
                source: "statusline"
            ),
            ProviderUsage(
                id: ProviderID.codex,
                label: "Codex",
                windows: [
                    UsageWindow(name: "7d", usedPct: 19, resetsAt: now.addingTimeInterval(5 * 86400 + 2 * 3600)),
                ],
                source: "session-log"
            ),
            ProviderUsage(
                id: ProviderID.cursor,
                label: "Cursor",
                windows: [
                    UsageWindow(name: "month", usedPct: 42, resetsAt: now.addingTimeInterval(17 * 86400)),
                ],
                unofficial: true,
                source: "usage-summary"
            ),
            ProviderUsage(
                id: ProviderID.openRouter,
                label: "OpenRouter",
                windows: [
                    UsageWindow(name: "credit", usedPct: 26, resetsAt: nil),
                ],
                credits: Credits(remainingUsd: 18.50, limitUsd: 25),
                source: "api"
            ),
        ])
    }

    func gaugeLevels(thresholds: Thresholds) -> [UsageLevel] {
        providers.compactMap { provider in
            guard provider.error == nil, let percent = provider.gaugePercent() else { return nil }
            return thresholds.level(for: percent)
        }
    }

    var hasProviderError: Bool {
        providers.contains { $0.error != nil }
    }
}
