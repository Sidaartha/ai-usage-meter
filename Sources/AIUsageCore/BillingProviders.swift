import Foundation

public struct OpenRouterSource: UsageSource {
    public init() {}
    public var id: String { ProviderID.openRouter }
    public var label: String { "OpenRouter" }

    public func isEnabled(_ config: MeterConfig) -> Bool { config.providers.openRouter }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        guard let key = context.secrets.openRouterKey, !key.isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add an OpenRouter API key", source: "api")
        }
        let call = HTTPCall(
            method: "GET",
            url: "https://openrouter.ai/api/v1/key",
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        )
        return await BillingHTTP.get(call: call, id: id, label: label, http: context.http) { data in
            OpenRouterUsage.parse(data)
        }
    }
}

public enum OpenRouterUsage {
    /// Documented `GET /api/v1/key`. `limit` and `limit_remaining` are USD, or
    /// null when the key is unlimited. `effective_budget` is preferred when
    /// present because it is the cap that blocks requests first.
    public static func parse(_ data: Data) -> ProviderUsage {
        guard let root = JSON.parse(data), let payload = root["data"], payload.object != nil else {
            return failed("unrecognized OpenRouter key")
        }
        let budget = payload["effective_budget"]
        let limit = budget?["limit_usd"]?.double ?? payload["limit"]?.double
        let remaining = budget?["remaining_usd"]?.double ?? payload["limit_remaining"]?.double
        let usage = payload["usage"]?.double
        let daily = payload["usage_daily"]?.double
        var noteParts: [String] = []
        if let daily {
            noteParts.append("today " + usdString(daily))
        }
        if let interval = budget?["reset_interval"]?.string ?? payload["limit_reset"]?.string {
            noteParts.append(interval + " limit")
        }
        let note = noteParts.isEmpty ? nil : noteParts.joined(separator: " · ")
        if let limit, let remaining {
            let resets = JSONDates.parseReset(budget?["resets_at"])
            return ProviderUsage(
                id: ProviderID.openRouter,
                label: "OpenRouter",
                windows: [UsageWindow(name: "credit", usedPct: usedPercent(remaining: remaining, limit: limit) ?? 0, resetsAt: resets)],
                credits: Credits(remainingUsd: remaining, limitUsd: limit, spentUsd: usage),
                note: note,
                source: "api"
            )
        }
        return ProviderUsage(
            id: ProviderID.openRouter,
            label: "OpenRouter",
            credits: Credits(spentUsd: usage),
            note: note ?? "No key limit.",
            source: "api"
        )
    }

    private static func failed(_ message: String) -> ProviderUsage {
        ProviderUsage(id: ProviderID.openRouter, label: "OpenRouter", error: message, source: "api")
    }
}

public struct OpenAISource: UsageSource {
    public init() {}
    public var id: String { ProviderID.openAI }
    public var label: String { "OpenAI" }

    public func isEnabled(_ config: MeterConfig) -> Bool { config.providers.openAI }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        guard let key = context.secrets.openAIAdminKey, !key.isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add an OpenAI admin key", source: "api")
        }
        let costsCall = OpenAIAdmin.costsRequest(key: key, now: context.now)
        let usageCall = OpenAIAdmin.usageRequest(key: key, now: context.now)
        do {
            let costs = try await context.http.send(costsCall)
            guard costs.status == 200 else {
                return ProviderUsage(id: id, label: label, error: "HTTP \(costs.status)", source: "api")
            }
            var usage = OpenAIAdmin.parseCosts(costs.body, now: context.now, monthlyBudget: context.config.openAIMonthlyBudgetUSD)
            if let usageResult = try? await context.http.send(usageCall), usageResult.status == 200,
               let extra = OpenAIAdmin.usageNote(usageResult.body) {
                usage.note = [usage.note, extra].compactMap { $0 }.joined(separator: " ")
            }
            return usage
        } catch {
            return ProviderUsage(id: id, label: label, error: "cost request failed", source: "api")
        }
    }
}

public enum OpenAIAdmin {
    /// Documented Admin API. Amounts are dollars in `amount.value`, not cents.
    /// This is spend, not remaining quota, unless you set a monthly budget.
    public static func costsRequest(key: String, now: Date) -> HTTPCall {
        let month = MonthRange.current(now: now)
        let url = "https://api.openai.com/v1/organization/costs?start_time=\(Int(month.start.timeIntervalSince1970))&end_time=\(Int(month.end.timeIntervalSince1970))&bucket_width=1d&limit=31"
        return HTTPCall(method: "GET", url: url, headers: [
            "Authorization": "Bearer \(key)",
            "Accept": "application/json",
        ])
    }

    public static func usageRequest(key: String, now: Date) -> HTTPCall {
        let month = MonthRange.current(now: now)
        let url = "https://api.openai.com/v1/organization/usage/completions?start_time=\(Int(month.start.timeIntervalSince1970))&end_time=\(Int(month.end.timeIntervalSince1970))&bucket_width=1d&limit=31"
        return HTTPCall(method: "GET", url: url, headers: [
            "Authorization": "Bearer \(key)",
            "Accept": "application/json",
        ])
    }

    public static func parseCosts(_ data: Data, now: Date, monthlyBudget: Double?) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return ProviderUsage(id: ProviderID.openAI, label: "OpenAI", error: "unrecognized cost report", source: "api")
        }
        let spent = sumUSD(json)
        return spendProvider(
            id: ProviderID.openAI,
            label: "OpenAI",
            spent: spent,
            budget: monthlyBudget,
            now: now,
            note: "Spend this month. The Admin API has no remaining quota."
        )
    }

    public static func usageNote(_ data: Data) -> String? {
        guard let json = JSON.parse(data) else { return nil }
        var requests = 0
        var tokens = 0
        var saw = false
        for object in json.walkObjects() {
            if let count = object["num_model_requests"]?.int {
                requests += count
                saw = true
            }
            if let input = object["input_tokens"]?.int {
                tokens += input
                saw = true
            }
            if let output = object["output_tokens"]?.int {
                tokens += output
                saw = true
            }
        }
        guard saw else { return nil }
        if requests > 0 && tokens > 0 {
            return "\(requests) requests, \(tokens) tokens."
        }
        if requests > 0 { return "\(requests) requests." }
        if tokens > 0 { return "\(tokens) tokens." }
        return nil
    }

    static func sumUSD(_ json: JSON) -> Double {
        var total = 0.0
        var sawAggregate = false
        var aggregate = 0.0
        var breakdown = 0.0
        for bucket in json["data"]?.array ?? [] {
            for result in bucket["results"]?.array ?? [] {
                guard let amount = result["amount"], (amount["currency"]?.string ?? "usd").lowercased() == "usd" else { continue }
                let value = amount["value"]?.double ?? 0
                if result["line_item"] == nil || result["line_item"] == .null {
                    aggregate += value
                    sawAggregate = true
                } else {
                    breakdown += value
                }
            }
        }
        total = sawAggregate ? aggregate : breakdown
        return total
    }
}

public struct AnthropicSource: UsageSource {
    public init() {}
    public var id: String { ProviderID.anthropic }
    public var label: String { "Anthropic" }

    public func isEnabled(_ config: MeterConfig) -> Bool { config.providers.anthropic }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        guard let key = context.secrets.anthropicAdminKey, !key.isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add an Anthropic admin key", source: "api")
        }
        let call = AnthropicAdmin.costRequest(key: key, now: context.now)
        return await BillingHTTP.get(call: call, id: id, label: label, http: context.http) { data in
            AnthropicAdmin.parseCosts(data, now: context.now, monthlyBudget: context.config.anthropicMonthlyBudgetUSD)
        }
    }
}

public enum AnthropicAdmin {
    /// Legacy but still-supported Admin cost report.
    /// `amount` is a decimal string of USD cents. Divide by 100.
    /// Anthropic points new integrations at the analytics cost API; this report
    /// remains the documented shape an admin key can read. It is spend, not remaining quota.
    /// The cost-report examples send this version header.
    public static let apiVersion = "2026-10-21"

    public static func costRequest(key: String, now: Date) -> HTTPCall {
        let month = MonthRange.current(now: now)
        let start = MonthRange.iso(month.start)
        let end = MonthRange.iso(month.end)
        let url = "https://api.anthropic.com/v1/organizations/cost_report?starting_at=\(start)&ending_at=\(end)&bucket_width=1d&limit=31"
        return HTTPCall(method: "GET", url: url, headers: [
            "x-api-key": key,
            "anthropic-version": apiVersion,
            "Accept": "application/json",
        ])
    }

    public static func parseCosts(_ data: Data, now: Date, monthlyBudget: Double?) -> ProviderUsage {
        guard let json = JSON.parse(data) else {
            return ProviderUsage(id: ProviderID.anthropic, label: "Anthropic", error: "unrecognized cost report", source: "api")
        }
        var cents = Decimal(0)
        for bucket in json["data"]?.array ?? [] {
            for result in bucket["results"]?.array ?? [] {
                if let text = result["amount"]?.string, let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) {
                    cents += value
                } else if let number = result["amount"]?.double {
                    cents += Decimal(number)
                }
            }
        }
        let spent = NSDecimalNumber(decimal: cents / 100).doubleValue
        return spendProvider(
            id: ProviderID.anthropic,
            label: "Anthropic",
            spent: spent,
            budget: monthlyBudget,
            now: now,
            note: "Spend this month, in dollars. Cost amounts arrive as cents."
        )
    }
}

public struct XAISource: UsageSource {
    public init() {}
    public var id: String { ProviderID.xai }
    public var label: String { "xAI" }

    public func isEnabled(_ config: MeterConfig) -> Bool { config.providers.xai }

    public func collect(_ context: CollectContext) async -> ProviderUsage {
        guard let key = context.secrets.xaiManagementKey, !key.isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add an xAI management key", source: "api")
        }
        guard let team = context.secrets.xaiTeamID, !team.isEmpty else {
            return ProviderUsage(id: id, label: label, error: "add an xAI team id", source: "api")
        }
        guard let encoded = team.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return ProviderUsage(id: id, label: label, error: "xAI team id is not a valid path", source: "api")
        }
        let call = HTTPCall(
            method: "GET",
            url: "https://management-api.x.ai/v1/billing/teams/\(encoded)/prepaid/balance",
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        )
        return await BillingHTTP.get(call: call, id: id, label: label, http: context.http) { data in
            XAIBalance.parse(data)
        }
    }
}

public enum XAIBalance {
    /// Documented management API. `total.val` is a string of USD cents.
    /// The sign is negative while credit remains, so remaining dollars are `-val / 100`.
    /// An inference key cannot call this route. A team with no prepaid credit may 404.
    public static func parse(_ data: Data) -> ProviderUsage {
        guard let json = JSON.parse(data), let raw = json["total"]?["val"] else {
            return ProviderUsage(id: ProviderID.xai, label: "xAI", error: "unrecognized balance", source: "api")
        }
        let cents: Decimal?
        if let text = raw.string {
            cents = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        } else if let number = raw.double {
            cents = Decimal(number)
        } else {
            cents = nil
        }
        guard let cents else {
            return ProviderUsage(id: ProviderID.xai, label: "xAI", error: "balance was not a number", source: "api")
        }
        let remaining = NSDecimalNumber(decimal: -cents / 100).doubleValue
        return ProviderUsage(
            id: ProviderID.xai,
            label: "xAI",
            credits: Credits(remainingUsd: remaining),
            note: "Prepaid balance. The API reports cents with a negative sign.",
            source: "api"
        )
    }
}

enum MonthRange {
    static func current(now: Date) -> (start: Date, end: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        let parts = calendar.dateComponents([.year, .month], from: now)
        let start = calendar.date(from: parts) ?? now
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        return (start, end)
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

func spendProvider(id: String, label: String, spent: Double, budget: Double?, now: Date, note: String) -> ProviderUsage {
    let month = MonthRange.current(now: now)
    if let budget, budget > 0 {
        let remaining = budget - spent
        return ProviderUsage(
            id: id,
            label: label,
            windows: [UsageWindow(name: "month", usedPct: usedPercent(remaining: remaining, limit: budget) ?? 0, resetsAt: month.end)],
            credits: Credits(remainingUsd: remaining, limitUsd: budget, spentUsd: spent),
            note: note,
            source: "api"
        )
    }
    return ProviderUsage(
        id: id,
        label: label,
        credits: Credits(spentUsd: spent),
        note: note,
        source: "api"
    )
}

enum BillingHTTP {
    static func get(call: HTTPCall, id: String, label: String, http: HTTPTransport, parse: (Data) -> ProviderUsage) async -> ProviderUsage {
        do {
            let result = try await http.send(call)
            guard result.status == 200 else {
                return ProviderUsage(id: id, label: label, error: "HTTP \(result.status)", source: "api")
            }
            return parse(result.body)
        } catch {
            return ProviderUsage(id: id, label: label, error: "request failed", source: "api")
        }
    }
}
