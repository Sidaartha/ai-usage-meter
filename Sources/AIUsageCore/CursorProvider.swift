import Foundation

/// Optional Cursor reading. `GET https://cursor.com/api/usage-summary` is an
/// undocumented dashboard call authenticated with a browser session cookie.
/// The cookie expires, and the response shape has changed before. Off by default.
public struct CursorSource: UsageSource {
    public init() {}

    public var id: String { ProviderID.cursor }
    public var label: String { "Cursor" }

    public func isEnabled(_ config: MeterConfig) -> Bool {
        config.providers.cursor
    }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        guard let cookie = context.secrets.cursorCookie, !cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add the Cursor session cookie", unofficial: true, source: "usage-summary")
        }
        let call = HTTPCall(
            method: "GET",
            url: "https://cursor.com/api/usage-summary",
            headers: [
                "Cookie": CursorAuth.cookieHeader(pasted: cookie),
                "Accept": "application/json",
                "User-Agent": "AIUsageMeter/1.0",
            ]
        )
        do {
            let result = try await context.http.send(call)
            guard result.status == 200 else {
                return ProviderUsage(id: id, label: label, error: "HTTP \(result.status)", unofficial: true, source: "usage-summary")
            }
            return CursorUsage.parse(result.body)
        } catch {
            return ProviderUsage(id: id, label: label, error: "usage request failed", unofficial: true, source: "usage-summary")
        }
    }
}

public enum CursorAuth {
    /// Accepts the raw `WorkosCursorSessionToken` value or a full Cookie header.
    public static func cookieHeader(pasted: String) -> String {
        var value = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("cookie:") {
            value = String(value.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespaces)
        }
        if value.lowercased().contains("workoscursorsessiontoken=") {
            return value
        }
        return "WorkosCursorSessionToken=\(value)"
    }
}

public enum CursorUsage {
    public static func parse(_ data: Data) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return failed("unrecognized Cursor usage")
        }
        let resets = JSONDates.parseReset(json["billingCycleEnd"])
        let unlimited = json["isUnlimited"]?.bool == true
        let individual = json["individualUsage"]
        let plan = individual?["plan"] ?? individual?["overall"]
        var windows: [UsageWindow] = []
        if unlimited {
            windows.append(UsageWindow(name: "month", usedPct: 0, resetsAt: resets))
        } else if let percent = planPercent(in: plan) {
            windows.append(UsageWindow(name: "month", usedPct: percent, resetsAt: resets))
        }
        if let onDemand = individual?["onDemand"], onDemand["enabled"]?.bool != false, let percent = ratio(in: onDemand) {
            windows.append(UsageWindow(name: "on-demand", usedPct: percent, resetsAt: resets))
        }
        guard !windows.isEmpty else {
            return failed("Cursor usage had no plan percentage")
        }
        return ProviderUsage(
            id: ProviderID.cursor,
            label: "Cursor",
            windows: windows,
            unofficial: true,
            note: unlimited ? "Undocumented dashboard API. Plan reports unlimited." : "Undocumented dashboard API. The session cookie expires.",
            source: "usage-summary"
        )
    }

    private static func planPercent(in json: JSON?) -> Int? {
        guard let object = json?.object else { return nil }
        for key in ["totalPercentUsed", "apiPercentUsed", "autoPercentUsed"] {
            if let value = object[key]?.double, let pct = percent(from: value) {
                return pct
            }
        }
        return ratio(in: json)
    }

    private static func ratio(in json: JSON?) -> Int? {
        guard let used = json?["used"]?.double, let limit = json?["limit"]?.double, limit > 0 else {
            return nil
        }
        return clampPercent(used / limit * 100)
    }

    private static func failed(_ message: String) -> ProviderUsage {
        ProviderUsage(id: ProviderID.cursor, label: "Cursor", error: message, unofficial: true, source: "usage-summary")
    }
}
