import Foundation

/// Claude Code's documented status-line JSON, plus the optional undocumented
/// OAuth usage endpoint. OAuth is off unless `providers.claudeOAuth` is set.
/// The OAuth call is undocumented and can change or start failing without notice.
public struct ClaudeSource: UsageSource {
    public init() {}

    public var id: String { ProviderID.claude }
    public var label: String { "Claude Code" }

    public func isEnabled(_ config: MeterConfig) -> Bool {
        config.providers.claudeStatusLine || config.providers.claudeOAuth
    }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        let file = context.config.providers.claudeStatusLine ? readStatusLine(context) : nil
        let network: ProviderUsage?
        if context.config.providers.claudeOAuth {
            network = await readOAuth(context)
        } else {
            network = nil
        }
        return ClaudeUsage.merge(file: file, network: network, label: label)
    }

    private func readStatusLine(_ context: CollectContext) -> ProviderUsage {
        do {
            let data = try context.files.read(path: context.config.claudeStatusLinePath)
            return ClaudeUsage.parseStatusLine(data)
        } catch {
            return ProviderUsage(id: id, label: label, error: "no Claude status line file yet", source: "statusline")
        }
    }

    private func readOAuth(_ context: CollectContext) async -> ProviderUsage {
        let token = context.secrets.claudeOAuthToken ?? ClaudeCredentials.accessToken(at: context.config.claudeCredentialsPath, files: context.files)
        guard let token, !token.isEmpty else {
            return ProviderUsage(
                id: id,
                label: label,
                error: "no Claude OAuth token",
                unofficial: true,
                source: "oauth"
            )
        }
        let call = HTTPCall(
            method: "GET",
            url: "https://api.anthropic.com/api/oauth/usage",
            headers: [
                "Authorization": "Bearer \(token)",
                "anthropic-beta": "oauth-2025-04-20",
                "User-Agent": "claude-code/2.1.0",
                "Accept": "application/json",
            ]
        )
        do {
            let result = try await context.http.send(call)
            guard result.status == 200 else {
                return ProviderUsage(id: id, label: label, error: "HTTP \(result.status)", unofficial: true, source: "oauth")
            }
            return ClaudeUsage.parseOAuth(result.body)
        } catch {
            return ProviderUsage(id: id, label: label, error: "oauth request failed", unofficial: true, source: "oauth")
        }
    }
}

public enum ClaudeCredentials {
    public static func accessToken(from data: Data) -> String? {
        let trimmed = data.trimmingWhitespace()
        if let json = JSON.parse(trimmed), let token = token(in: json) {
            return token
        }
        if let text = String(data: trimmed, encoding: .utf8) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, !value.hasPrefix("{"), !value.contains("\n") {
                return value
            }
        }
        return nil
    }

    public static func accessToken(at path: String, files: FileReading) -> String? {
        guard let data = try? files.read(path: path) else { return nil }
        return accessToken(from: data)
    }

    private static func token(in json: JSON) -> String? {
        let oauth = json["claudeAiOauth"]
        let candidates = [
            oauth?["accessToken"]?.string,
            oauth?["access_token"]?.string,
            json["accessToken"]?.string,
            json["access_token"]?.string,
        ]
        return candidates.compactMap { $0 }.first { !$0.isEmpty }
    }
}

public enum ClaudeUsage {
    public static func parseStatusLine(_ data: Data) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return ProviderUsage(id: ProviderID.claude, label: "Claude Code", error: "status line file is not JSON", source: "statusline")
        }
        guard let limits = json["rate_limits"]?.object else {
            return ProviderUsage(
                id: ProviderID.claude,
                label: "Claude Code",
                error: "no rate limits yet",
                note: "The status line adds rate_limits after the first reply in a session.",
                source: "statusline"
            )
        }
        var windows: [UsageWindow] = []
        if let window = window(named: "5h", in: limits["five_hour"]) {
            windows.append(window)
        }
        if let window = window(named: "7d", in: limits["seven_day"]) {
            windows.append(window)
        }
        var credits: Credits?
        if let spend = limits["spend_limit"]?.object {
            let used = spend["used_usd"]?.double
            let limit = spend["limit_usd"]?.double
            if used != nil || limit != nil {
                let remaining = used.flatMap { spent in limit.map { $0 - spent } }
                credits = Credits(remainingUsd: remaining, limitUsd: limit, spentUsd: used)
            }
            if let window = window(named: "spend", in: limits["spend_limit"]) {
                windows.append(window)
            }
        }
        guard !windows.isEmpty || credits != nil else {
            return ProviderUsage(id: ProviderID.claude, label: "Claude Code", error: "no rate limits yet", source: "statusline")
        }
        return ProviderUsage(
            id: ProviderID.claude,
            label: "Claude Code",
            windows: windows.isEmpty ? nil : windows,
            credits: credits,
            source: "statusline"
        )
    }

    /// Undocumented `GET https://api.anthropic.com/api/oauth/usage`.
    /// Captured responses use `utilization` as a 0...100 percentage and `resets_at` as ISO-8601.
    /// Any bucket may be null. This endpoint is not a public API.
    public static func parseOAuth(_ data: Data) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return ProviderUsage(id: ProviderID.claude, label: "Claude Code", error: "unrecognized oauth usage", unofficial: true, source: "oauth")
        }
        let buckets: [(String, String)] = [
            ("5h", "five_hour"),
            ("7d", "seven_day"),
            ("7d opus", "seven_day_opus"),
            ("7d sonnet", "seven_day_sonnet"),
        ]
        var windows: [UsageWindow] = []
        for (name, key) in buckets {
            if let window = oauthWindow(named: name, json: json[key]) {
                windows.append(window)
            }
        }
        guard !windows.isEmpty else {
            return ProviderUsage(id: ProviderID.claude, label: "Claude Code", error: "oauth usage had no windows", unofficial: true, source: "oauth")
        }
        return ProviderUsage(
            id: ProviderID.claude,
            label: "Claude Code",
            windows: windows,
            unofficial: true,
            note: "Undocumented OAuth usage endpoint.",
            source: "oauth"
        )
    }

    public static func merge(file: ProviderUsage?, network: ProviderUsage?, label: String) -> ProviderUsage {
        let networkWindows = network?.windows ?? []
        let fileWindows = file?.windows ?? []
        if !networkWindows.isEmpty {
            var byName: [String: UsageWindow] = [:]
            for window in fileWindows { byName[window.name] = window }
            for window in networkWindows { byName[window.name] = window }
            let order = ["5h", "7d", "7d opus", "7d sonnet", "spend"]
            let windows = byName.values.sorted { lhs, rhs in
                let left = order.firstIndex(of: lhs.name) ?? 99
                let right = order.firstIndex(of: rhs.name) ?? 99
                if left != right { return left < right }
                return lhs.name < rhs.name
            }
            return ProviderUsage(
                id: ProviderID.claude,
                label: label,
                windows: windows,
                credits: network?.credits ?? file?.credits,
                unofficial: true,
                note: network?.note,
                source: fileWindows.isEmpty ? "oauth" : "oauth"
            )
        }
        if !fileWindows.isEmpty || file?.credits != nil {
            return file ?? ProviderUsage(id: ProviderID.claude, label: label, error: "no Claude data")
        }
        if let network, network.error != nil, let file, file.error != nil {
            return ProviderUsage(
                id: ProviderID.claude,
                label: label,
                error: "status line: \(file.error ?? "failed"); oauth: \(network.error ?? "failed")",
                unofficial: network.unofficial,
                source: "oauth"
            )
        }
        return network ?? file ?? ProviderUsage(id: ProviderID.claude, label: label, error: "Claude is not configured")
    }

    private static func window(named name: String, in json: JSON?) -> UsageWindow? {
        guard let object = json?.object, let used = object["used_percentage"]?.double, let pct = percent(from: used) else {
            return nil
        }
        return UsageWindow(name: name, usedPct: pct, resetsAt: JSONDates.parseReset(object["resets_at"]))
    }

    private static func oauthWindow(named name: String, json: JSON?) -> UsageWindow? {
        guard let object = json?.object else { return nil }
        let raw = object["utilization"]?.double ?? object["used_percentage"]?.double
        guard let raw, let pct = percent(from: raw) else { return nil }
        return UsageWindow(name: name, usedPct: pct, resetsAt: JSONDates.parseReset(object["resets_at"]))
    }
}

private extension Data {
    func trimmingWhitespace() -> Data {
        var copy = self
        let whitespace = Data(" \n\r\t".utf8)
        while let first = copy.first, whitespace.contains(first) {
            copy.removeFirst()
        }
        while let last = copy.last, whitespace.contains(last) {
            copy.removeLast()
        }
        return copy
    }
}
