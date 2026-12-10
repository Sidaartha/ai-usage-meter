import Foundation

/// Codex limits from local session logs, with the undocumented wham usage
/// endpoint as an optional fallback. The log shape is observed, not a public
/// file format. The HTTP endpoint is an internal ChatGPT API and can change.
public struct CodexSource: UsageSource {
    public init() {}

    public var id: String { ProviderID.codex }
    public var label: String { "Codex" }

    public func isEnabled(_ config: MeterConfig) -> Bool {
        config.providers.codexLocal || config.providers.codexAPI
    }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        let local = context.config.providers.codexLocal ? readLocal(context) : nil
        if context.config.providers.codexAPI {
            let remote = await readAPI(context)
            if remote.windows?.isEmpty == false || remote.credits != nil {
                return remote
            }
            if let local, local.error == nil {
                return local
            }
            if let local {
                return ProviderUsage(
                    id: id,
                    label: label,
                    error: "api: \(remote.error ?? "failed"); logs: \(local.error ?? "failed")",
                    unofficial: true,
                    source: "wham"
                )
            }
            return remote
        }
        return local ?? ProviderUsage(id: id, label: label, error: "Codex is not configured")
    }

    private func readLocal(_ context: CollectContext) -> ProviderUsage {
        do {
            let files = try context.files.listFiles(directory: context.config.codexSessionsDirectory, pathExtension: "jsonl")
            let newest = files.sorted { $0.modified > $1.modified }.prefix(4)
            for file in newest {
                let data = try context.files.tail(path: file.path, maxBytes: 256 * 1024)
                guard let text = String(data: data, encoding: .utf8) else { continue }
                if let usage = CodexLimits.parseSessionLog(text, now: context.now) {
                    var copy = usage
                    let age = context.now.timeIntervalSince(file.modified)
                    if age > 6 * 3600 {
                        copy.note = "Local log is \(Int(age / 3600))h old."
                    }
                    return copy
                }
            }
            return ProviderUsage(id: id, label: label, error: "no rate limits in Codex logs", source: "session-log")
        } catch {
            return ProviderUsage(id: id, label: label, error: "no Codex session logs yet", source: "session-log")
        }
    }

    private func readAPI(_ context: CollectContext) async -> ProviderUsage {
        guard let data = try? context.files.read(path: context.config.codexAuthPath),
              let credentials = CodexAuth.parse(data) else {
            return ProviderUsage(id: id, label: label, error: "no Codex auth file", unofficial: true, source: "wham")
        }
        var headers = [
            "Authorization": "Bearer \(credentials.accessToken)",
            "User-Agent": "codex-cli",
            "Accept": "application/json",
        ]
        if let accountID = credentials.accountID, !accountID.isEmpty {
            headers["ChatGPT-Account-Id"] = accountID
        }
        let call = HTTPCall(
            method: "GET",
            url: "https://chatgpt.com/backend-api/wham/usage",
            headers: headers
        )
        do {
            let result = try await context.http.send(call)
            guard result.status == 200 else {
                return ProviderUsage(id: id, label: label, error: "HTTP \(result.status)", unofficial: true, source: "wham")
            }
            return CodexLimits.parseUsageAPI(result.body)
        } catch {
            return ProviderUsage(id: id, label: label, error: "usage request failed", unofficial: true, source: "wham")
        }
    }
}

public struct CodexCredentials: Equatable, Sendable {
    public var accessToken: String
    public var accountID: String?

    public init(accessToken: String, accountID: String?) {
        self.accessToken = accessToken
        self.accountID = accountID
    }
}

public enum CodexAuth {
    public static func parse(_ data: Data) -> CodexCredentials? {
        guard let json = JSON.parse(data) else { return nil }
        let tokens = json["tokens"]
        let token = tokens?["access_token"]?.string ?? json["access_token"]?.string
        let account = tokens?["account_id"]?.string ?? json["account_id"]?.string
        guard let token, !token.isEmpty else { return nil }
        return CodexCredentials(accessToken: token, accountID: account)
    }
}

public enum CodexLimits {
    /// Observed session JSONL. Windows are labelled by `window_minutes`
    /// (300 = 5h, 10080 = 7d), not by primary versus secondary.
    /// Snapshots whose `limit_id` is something other than `codex` are ignored
    /// so a later empty "premium" record does not wipe a real reading.
    public static func parseSessionLog(_ text: String, now: Date) -> ProviderUsage? {
        var last: ProviderUsage?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let json = JSON.parse(Data(String(line).utf8)) else { continue }
            let lineDate = json["timestamp"]?.string.flatMap(JSONDates.parseISO8601) ?? now
            for object in json.walkObjects() {
                guard let usage = snapshot(from: object, lineDate: lineDate, source: "session-log", unofficial: false) else {
                    continue
                }
                last = usage
            }
        }
        return last
    }

    /// Undocumented `GET https://chatgpt.com/backend-api/wham/usage`.
    /// Identify windows with `limit_window_seconds` (18000 = 5h, 604800 = 7d).
    public static func parseUsageAPI(_ data: Data) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return ProviderUsage(id: ProviderID.codex, label: "Codex", error: "unrecognized Codex usage", unofficial: true, source: "wham")
        }
        var windows: [UsageWindow] = []
        if let rate = json["rate_limit"]?.object {
            append(apiWindow: rate["primary_window"], to: &windows)
            append(apiWindow: rate["secondary_window"], to: &windows)
        }
        if let extra = json["additional_rate_limits"]?.array {
            for item in extra {
                guard let object = item.object else { continue }
                let title = object["title"]?.string ?? object["id"]?.string ?? "extra"
                append(apiWindow: object["primary_window"], to: &windows, prefix: title)
            }
        }
        let credits = credits(from: json["credits"])
        guard !windows.isEmpty || credits != nil else {
            return ProviderUsage(id: ProviderID.codex, label: "Codex", error: "Codex usage had no windows", unofficial: true, source: "wham")
        }
        return ProviderUsage(
            id: ProviderID.codex,
            label: "Codex",
            windows: windows.isEmpty ? nil : windows,
            credits: credits,
            unofficial: true,
            note: "Undocumented ChatGPT usage endpoint.",
            source: "wham"
        )
    }

    private static func snapshot(from object: [String: JSON], lineDate: Date, source: String, unofficial: Bool) -> ProviderUsage? {
        let limitID = object["limit_id"]?.string
        if let limitID, limitID != "codex" { return nil }
        let hasSlots = object["primary"] != nil || object["secondary"] != nil
            || object["primary_window"] != nil || object["secondary_window"] != nil
        guard hasSlots else { return nil }
        var windows: [UsageWindow] = []
        append(logWindow: object["primary"] ?? object["primary_window"], lineDate: lineDate, to: &windows)
        append(logWindow: object["secondary"] ?? object["secondary_window"], lineDate: lineDate, to: &windows)
        guard !windows.isEmpty else { return nil }
        return ProviderUsage(
            id: ProviderID.codex,
            label: "Codex",
            windows: windows,
            credits: credits(from: object["credits"]),
            unofficial: unofficial ? true : nil,
            source: source
        )
    }

    private static func append(logWindow json: JSON?, lineDate: Date, to windows: inout [UsageWindow]) {
        guard let object = json?.object, let used = object["used_percent"]?.double ?? object["usedPercent"]?.double else {
            return
        }
        guard let pct = percent(from: used) else { return }
        let seconds = object["limit_window_seconds"]?.int ?? object["window_minutes"]?.int.map { $0 * 60 }
        var resets = JSONDates.parseReset(object["resets_at"] ?? object["reset_at"])
        if resets == nil, let remaining = object["resets_in_seconds"]?.int ?? object["reset_after_seconds"]?.int {
            resets = lineDate.addingTimeInterval(TimeInterval(remaining))
        }
        let name = seconds.map(windowName(seconds:)) ?? "limit"
        windows.append(UsageWindow(name: unique(name, in: windows), usedPct: pct, resetsAt: resets))
    }

    private static func append(apiWindow json: JSON?, to windows: inout [UsageWindow], prefix: String? = nil) {
        guard let object = json?.object, let used = object["used_percent"]?.double, let pct = percent(from: used) else {
            return
        }
        let seconds = object["limit_window_seconds"]?.int
        var name = seconds.map(windowName(seconds:)) ?? "limit"
        if let prefix, !prefix.isEmpty {
            name = prefix + " " + name
        }
        let resets = JSONDates.parseReset(object["reset_at"] ?? object["resets_at"])
        windows.append(UsageWindow(name: unique(name, in: windows), usedPct: pct, resetsAt: resets))
    }

    private static func unique(_ name: String, in windows: [UsageWindow]) -> String {
        guard windows.contains(where: { $0.name == name }) else { return name }
        var index = 2
        while windows.contains(where: { $0.name == "\(name) \(index)" }) {
            index += 1
        }
        return "\(name) \(index)"
    }

    private static func credits(from json: JSON?) -> Credits? {
        guard let object = json?.object else { return nil }
        guard object["has_credits"]?.bool != false else { return nil }
        if let number = object["balance"]?.double {
            return Credits(remainingUsd: number)
        }
        if let text = object["balance"]?.string {
            let cleaned = text.replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces)
            if let number = Double(cleaned) {
                return Credits(remainingUsd: number)
            }
        }
        return nil
    }
}
