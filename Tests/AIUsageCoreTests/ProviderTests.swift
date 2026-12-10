import Foundation
@testable import AIUsageCore
import XCTest

final class ProviderTests: XCTestCase {
    func testClaudeStatusLineAndOAuth() throws {
        let status = """
        {"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41.2,"resets_at":1738857600},"spend_limit":{"used_percentage":62.8,"used_usd":314.12,"limit_usd":500,"resets_at":1740787200}}}
        """.data(using: .utf8)!
        let parsed = ClaudeUsage.parseStatusLine(status)
        XCTAssertEqual(parsed.windows?.map(\.name), ["5h", "7d", "spend"])
        XCTAssertEqual(parsed.windows?.first?.usedPct, 24)
        XCTAssertEqual(parsed.credits?.limitUsd ?? 0, 500, accuracy: 0.01)
        XCTAssertEqual(parsed.source, "statusline")
        XCTAssertNil(parsed.unofficial)

        let missingWindow = ClaudeUsage.parseStatusLine("""
        {"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":1738425600}}}
        """.data(using: .utf8)!)
        XCTAssertEqual(missingWindow.windows?.map(\.name), ["5h"])

        let notYet = ClaudeUsage.parseStatusLine("{\"cwd\":\"/tmp\"}".data(using: .utf8)!)
        XCTAssertEqual(notYet.error, "no rate limits yet")

        let oauth = """
        {"five_hour":{"utilization":54.0,"resets_at":"2026-01-14T07:00:00.248722+00:00"},"seven_day":{"utilization":1.0,"resets_at":"2026-01-19T03:00:00Z"},"seven_day_opus":null,"seven_day_sonnet":{"utilization":0.54,"resets_at":"2026-01-19T03:00:00Z"}}
        """.data(using: .utf8)!
        let oauthUsage = ClaudeUsage.parseOAuth(oauth)
        XCTAssertEqual(oauthUsage.windows?.map(\.name), ["5h", "7d", "7d sonnet"])
        XCTAssertEqual(oauthUsage.windows?.map(\.usedPct), [54, 1, 54])
        XCTAssertNotNil(oauthUsage.windows?.first?.resetsAt)
        XCTAssertEqual(oauthUsage.unofficial, true)

        let merged = ClaudeUsage.merge(file: parsed, network: oauthUsage, label: "Claude Code")
        XCTAssertEqual(merged.window(named: "5h")?.usedPct, 54)
        XCTAssertNotNil(merged.window(named: "spend"))
        XCTAssertEqual(merged.unofficial, true)

        let credentials = ClaudeCredentials.accessToken(from: """
        {"claudeAiOauth":{"accessToken":"oauth-token-value","refreshToken":"nope"}}
        """.data(using: .utf8)!)
        XCTAssertEqual(credentials, "oauth-token-value")
    }

    func testCodexLogsAPIAndAuth() throws {
        let older = """
        {"timestamp":"2026-09-24T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":9,"window_minutes":300,"resets_at":1790000000},"secondary":{"used_percent":19,"window_minutes":10080,"resets_at":1790500000}}}}
        {"timestamp":"2026-09-24T11:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"premium","primary":null,"secondary":null}}}
        """
        let local = CodexLimits.parseSessionLog(older, now: Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertEqual(local?.windows?.map(\.name), ["5h", "7d"])
        XCTAssertEqual(local?.windows?.map(\.usedPct), [9, 19])
        XCTAssertNil(local?.unofficial)
        XCTAssertEqual(local?.source, "session-log")

        let api = """
        {"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":15,"reset_at":1735401600,"limit_window_seconds":18000},"secondary_window":null},"credits":{"has_credits":true,"unlimited":false,"balance":"4.20"}}
        """.data(using: .utf8)!
        let remote = CodexLimits.parseUsageAPI(api)
        XCTAssertEqual(remote.windows?.map(\.name), ["5h"])
        XCTAssertEqual(remote.credits?.remainingUsd ?? 0, 4.2, accuracy: 0.001)
        XCTAssertEqual(remote.unofficial, true)
        XCTAssertEqual(remote.source, "wham")

        let auth = CodexAuth.parse("""
        {"OPENAI_API_KEY":null,"tokens":{"access_token":"secret-access-token","account_id":"acct_123"}}
        """.data(using: .utf8)!)
        XCTAssertEqual(auth?.accessToken, "secret-access-token")
        XCTAssertEqual(auth?.accountID, "acct_123")
        let encoded = try JSONEncoder().encode(remote)
        XCTAssertFalse(String(data: encoded, encoding: .utf8)!.contains("secret-access-token"))
    }

    func testCursorShapes() {
        let modern = """
        {"billingCycleEnd":"2026-05-02T14:11:55Z","isUnlimited":false,"individualUsage":{"plan":{"used":10,"limit":100,"totalPercentUsed":42,"apiPercentUsed":7},"onDemand":{"enabled":true,"used":5,"limit":10}}}
        """.data(using: .utf8)!
        let parsed = CursorUsage.parse(modern)
        XCTAssertEqual(parsed.windows?.map(\.name), ["month", "on-demand"])
        XCTAssertEqual(parsed.windows?.first?.usedPct, 42)
        XCTAssertEqual(parsed.windows?.last?.usedPct, 50)
        XCTAssertEqual(parsed.unofficial, true)
        XCTAssertNotNil(parsed.windows?.first?.resetsAt)

        let unlimited = CursorUsage.parse(#"{"isUnlimited":true,"individualUsage":{"plan":{"totalPercentUsed":80}}}"#.data(using: .utf8)!)
        XCTAssertEqual(unlimited.windows?.first?.usedPct, 0)
        XCTAssertTrue(unlimited.note?.contains("unlimited") == true)

        let legacy = CursorUsage.parse(#"{"individualUsage":{"overall":{"used":25,"limit":50}}}"#.data(using: .utf8)!)
        XCTAssertEqual(legacy.windows?.first?.usedPct, 50)

        XCTAssertEqual(
            CursorAuth.cookieHeader(pasted: "Cookie: WorkosCursorSessionToken=abc"),
            "WorkosCursorSessionToken=abc"
        )
        XCTAssertEqual(CursorAuth.cookieHeader(pasted: "user::jwt"), "WorkosCursorSessionToken=user::jwt")
        XCTAssertEqual(CursorUsage.parse(Data("nope".utf8)).error != nil, true)
    }

    func testOpenRouterOpenAIAnthropicAndXAI() throws {
        let router = """
        {"data":{"limit":100,"limit_remaining":90,"usage":12,"usage_daily":1.5,"limit_reset":"weekly","effective_budget":{"limit_usd":25,"remaining_usd":18.4,"spend_usd":6.6,"reset_interval":"weekly","resets_at":"2026-11-23T00:00:00Z"}}}
        """.data(using: .utf8)!
        let openRouter = OpenRouterUsage.parse(router)
        XCTAssertEqual(openRouter.credits?.remainingUsd ?? 0, 18.4, accuracy: 0.001)
        XCTAssertEqual(openRouter.credits?.limitUsd ?? 0, 25, accuracy: 0.001)
        XCTAssertEqual(openRouter.windows?.first?.usedPct, usedPercent(remaining: 18.4, limit: 25))
        XCTAssertTrue(openRouter.note?.contains("today $1.50") == true)

        let unlimited = OpenRouterUsage.parse(#"{"data":{"limit":null,"limit_remaining":null,"usage":3.5}}"#.data(using: .utf8)!)
        XCTAssertNil(unlimited.windows)
        XCTAssertEqual(unlimited.credits?.spentUsd ?? 0, 3.5, accuracy: 0.001)

        let costs = """
        {"data":[{"results":[{"amount":{"value":0.06,"currency":"usd"},"line_item":null},{"amount":{"value":9,"currency":"usd"},"line_item":"should-not-double"}]},{"results":[]}]}
        """.data(using: .utf8)!
        let now = Date(timeIntervalSince1970: 1_765_350_000)
        let openAI = OpenAIAdmin.parseCosts(costs, now: now, monthlyBudget: nil)
        XCTAssertEqual(openAI.credits?.spentUsd ?? 0, 0.06, accuracy: 0.0001)
        XCTAssertNil(openAI.windows)
        XCTAssertTrue(openAI.note?.contains("no remaining quota") == true)
        let budgeted = OpenAIAdmin.parseCosts(costs, now: now, monthlyBudget: 1)
        XCTAssertEqual(budgeted.windows?.first?.name, "month")
        XCTAssertEqual(budgeted.windows?.first?.usedPct, 6)

        let note = OpenAIAdmin.usageNote(#"{"data":[{"results":[{"input_tokens":100,"output_tokens":25,"num_model_requests":2}]}]}"#.data(using: .utf8)!)
        XCTAssertEqual(note, "2 requests, 125 tokens.")
        let request = OpenAIAdmin.costsRequest(key: "sk-admin-secret", now: now)
        XCTAssertFalse(request.url.contains("sk-admin-secret"))
        XCTAssertEqual(request.headers["Authorization"], "Bearer sk-admin-secret")
        XCTAssertTrue(request.url.contains("start_time="))

        let anthropic = """
        {"data":[{"results":[{"amount":"123.78912","currency":"USD"},{"amount":"100","currency":"USD"}]},{"results":[{"amount":"50"}]}]}
        """.data(using: .utf8)!
        let parsedAnthropic = AnthropicAdmin.parseCosts(anthropic, now: now, monthlyBudget: nil)
        XCTAssertEqual(parsedAnthropic.credits?.spentUsd ?? 0, 2.7378912, accuracy: 0.000001)
        let anthropicCall = AnthropicAdmin.costRequest(key: "sk-ant-admin", now: now)
        XCTAssertEqual(anthropicCall.headers["x-api-key"], "sk-ant-admin")
        XCTAssertEqual(anthropicCall.headers["anthropic-version"], AnthropicAdmin.apiVersion)
        XCTAssertTrue(anthropicCall.url.contains("/v1/organizations/cost_report"))
        XCTAssertFalse(anthropicCall.url.contains("sk-ant-admin"))

        let xai = XAIBalance.parse(#"{"changes":[],"total":{"val":"-2317"}}"#.data(using: .utf8)!)
        XCTAssertEqual(xai.credits?.remainingUsd ?? 0, 23.17, accuracy: 0.0001)
        XCTAssertNil(xai.windows)
        let positive = XAIBalance.parse(#"{"total":{"val":"1000"}}"#.data(using: .utf8)!)
        XCTAssertEqual(positive.credits?.remainingUsd ?? 0, -10, accuracy: 0.001)
        XCTAssertNotNil(XAIBalance.parse(#"{"total":{}}"#.data(using: .utf8)!).error)
    }

    func testBuilderIsolatesFailuresAndSkipsDisabledSources() async throws {
        let files = MemoryFiles()
        files.files["/Users/meter/.usage-meter/claude.json"] = #"{"rate_limits":{"five_hour":{"used_percentage":34,"resets_at":1765362000}}}"#.data(using: .utf8)
        files.missingDirectories.insert("/Users/meter/.codex/sessions")
        var config = MeterConfig()
        config.providers.claudeStatusLine = true
        config.providers.codexLocal = true
        config.providers.openRouter = true
        config.providers.cursor = true
        config.providers.xai = false
        let http = ScriptedHTTP { call in
            if call.url.contains("cursor.com") {
                return HTTPResult(status: 401, body: Data(#"{"error":"not_authenticated"}"#.utf8))
            }
            throw URLError(.timedOut)
        }
        let (ctx, _, _) = context(
            config: config,
            secrets: ProviderSecrets(openRouterKey: "sk-or-secret-value", cursorCookie: "cookie-value"),
            files: files,
            http: http
        )
        let snapshot = await SnapshotBuilder().build(ctx)
        let ids = snapshot.providers.map(\.id)
        XCTAssertEqual(ids, ["claude", "codex", "cursor", "openrouter"])
        XCTAssertEqual(snapshot.providers[0].windows?.first?.usedPct, 34)
        XCTAssertNotNil(snapshot.providers[1].error)
        XCTAssertEqual(snapshot.providers[2].error, "HTTP 401")
        XCTAssertEqual(snapshot.providers[3].error, "request failed")
        let encoded = String(data: try snapshot.encode(), encoding: .utf8)!
        XCTAssertFalse(encoded.contains("sk-or-secret-value"))
        XCTAssertFalse(encoded.contains("cookie-value"))

        let leaking = ProviderUsage(id: "openrouter", label: "OpenRouter", error: "rejected sk-or-secret-value")
        let cleaned = sanitize(leaking, secrets: ["sk-or-secret-value"])
        XCTAssertEqual(cleaned.error, "rejected •••")
    }

    func testCodexAPIFallsBackToLogsAndClaudeOAuthIsOptional() async throws {
        let files = MemoryFiles()
        let log = #"{"type":"event_msg","payload":{"rate_limits":{"limit_id":"codex","primary":{"used_percent":12,"window_minutes":10080,"resets_at":1790500000},"secondary":null}}}"#
        files.files["/tmp/session.jsonl"] = Data(log.utf8)
        files.listed = [FileEntry(path: "/tmp/session.jsonl", modified: Date(timeIntervalSince1970: 1_765_350_000), size: log.count)]
        files.files["/Users/meter/.codex/auth.json"] = #"{"tokens":{"access_token":"codex-token","account_id":"acct"}}"#.data(using: .utf8)
        var config = MeterConfig()
        config.providers.claudeStatusLine = false
        config.providers.claudeOAuth = false
        config.providers.codexLocal = true
        config.providers.codexAPI = true
        config.codexSessionsDirectory = "/tmp"
        let http = ScriptedHTTP { call in
            XCTAssertEqual(call.headers["Authorization"], "Bearer codex-token")
            XCTAssertEqual(call.headers["ChatGPT-Account-Id"], "acct")
            XCTAssertEqual(call.url, "https://chatgpt.com/backend-api/wham/usage")
            return HTTPResult(status: 500, body: Data("no".utf8))
        }
        let (ctx, _, scripted) = context(config: config, files: files, http: http)
        let snapshot = await CodexSource().collect(ctx)
        XCTAssertEqual(snapshot.source, "session-log")
        XCTAssertEqual(snapshot.windows?.first?.usedPct, 12)
        XCTAssertEqual(scripted.calls.count, 1)
        let encoded = String(data: try JSONEncoder().encode(snapshot), encoding: .utf8)!
        XCTAssertFalse(encoded.contains("codex-token"))

        var claudeConfig = MeterConfig()
        claudeConfig.providers.claudeStatusLine = true
        claudeConfig.providers.claudeOAuth = true
        let claudeFiles = MemoryFiles()
        claudeFiles.files["/Users/meter/.usage-meter/claude.json"] = #"{"rate_limits":{"seven_day":{"used_percentage":8,"resets_at":1765800000}}}"#.data(using: .utf8)
        claudeFiles.files["/Users/meter/.claude/.credentials.json"] = #"{"claudeAiOauth":{"accessToken":"claude-oauth-secret"}}"#.data(using: .utf8)
        let claudeHTTP = ScriptedHTTP { call in
            XCTAssertEqual(call.headers["anthropic-beta"], "oauth-2025-04-20")
            XCTAssertTrue(call.headers["User-Agent"]?.hasPrefix("claude-code/") == true)
            XCTAssertFalse(call.url.contains("claude-oauth-secret"))
            return HTTPResult(status: 429, body: Data())
        }
        let (claudeContext, _, _) = context(config: claudeConfig, files: claudeFiles, http: claudeHTTP)
        let claude = await ClaudeSource().collect(claudeContext)
        XCTAssertEqual(claude.source, "statusline")
        XCTAssertEqual(claude.windows?.first?.usedPct, 8)
        XCTAssertNil(claude.unofficial)
    }

    func testLocalFileReaderRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aiusage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("2026/12", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = nested.appendingPathComponent("rollout.jsonl")
        let body = String(repeating: "x", count: 50) + "\n{\"ok\":true}\n"
        try body.write(to: file, atomically: true, encoding: .utf8)
        let reader = LocalFileReader()
        let tail = try reader.tail(path: file.path, maxBytes: 20)
        XCTAssertTrue(String(data: tail, encoding: .utf8)!.contains("ok"))
        let listed = try reader.listFiles(directory: root.path, pathExtension: "jsonl")
        XCTAssertEqual(
            listed.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
            [file.resolvingSymlinksInPath().path]
        )
        XCTAssertThrowsError(try reader.read(path: root.appendingPathComponent("missing").path))
    }
}
