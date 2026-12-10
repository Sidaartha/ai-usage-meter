import Foundation
@testable import AIUsageCore
import XCTest

final class CodexAPIShapeTests: XCTestCase {
    /// Shape returned by wham/usage for a ChatGPT plan with a single weekly window.
    private let weeklyOnly = """
    {"user_id":"user-1","account_id":"acct-1","email":"a@example.com","plan_type":"plus",
     "rate_limit":{"allowed":true,"limit_reached":false,
       "primary_window":{"used_percent":0,"limit_window_seconds":604800,"reset_after_seconds":604081,"reset_at":1797521190},
       "secondary_window":null},
     "code_review_rate_limit":null,"additional_rate_limits":null,"model_usage":null,
     "credits":null,"spend_control":null,"rate_limit_reached_type":null,"promo":null,
     "rate_limit_reset_credits":null}
    """

    func testWeeklyOnlyResponseWithNulls() {
        let usage = CodexLimits.parseUsageAPI(Data(weeklyOnly.utf8))
        XCTAssertNil(usage.error)
        XCTAssertEqual(usage.windows?.map(\.name), ["7d"])
        XCTAssertEqual(usage.windows?.first?.usedPct, 0)
        XCTAssertEqual(usage.windows?.first?.resetsAt, Date(timeIntervalSince1970: 1_797_521_190))
    }

    func testSourceShowsAPIWindowWhenLogsAreMissing() async {
        let files = MemoryFiles()
        files.files["/Users/meter/.codex/auth.json"] = #"{"tokens":{"access_token":"codex-token","account_id":"acct"}}"#.data(using: .utf8)
        var config = MeterConfig()
        config.providers.codexLocal = true
        config.providers.codexAPI = true
        let http = ScriptedHTTP { _ in HTTPResult(status: 200, body: Data(self.weeklyOnly.utf8)) }
        let (ctx, _, _) = context(config: config, files: files, http: http)
        let usage = await CodexSource().collect(ctx)
        XCTAssertNil(usage.error)
        XCTAssertEqual(usage.windows?.first?.usedPct, 0)
        XCTAssertEqual(usage.gaugePercent(), 0)
    }
}
