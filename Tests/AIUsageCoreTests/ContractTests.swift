import Foundation
@testable import AIUsageCore
import XCTest

final class ContractTests: XCTestCase {
    func testPlanJSONRoundTrip() throws {
        let raw = """
        {
          "updated_at": 1765350000,
          "providers": [
            { "id": "claude", "label": "Claude",
              "windows": [
                { "name": "5h", "used_pct": 34, "resets_at": 1765362000 },
                { "name": "7d", "used_pct": 12, "resets_at": 1765800000 } ] },
            { "id": "codex", "label": "Codex",
              "windows": [ { "name": "7d", "used_pct": 19, "resets_at": 1765900000 } ] },
            { "id": "openrouter", "label": "OpenRouter",
              "credits": { "remaining_usd": 18.4, "limit_usd": 25 } },
            { "id": "xai", "label": "xAI", "error": "timeout" }
          ]
        }
        """.data(using: .utf8)!
        let snapshot = try UsageSnapshot.decode(raw)
        XCTAssertEqual(snapshot.updatedAt, Date(timeIntervalSince1970: 1_765_350_000))
        XCTAssertEqual(snapshot.providers.count, 4)
        XCTAssertEqual(snapshot.providers[0].windows?.map(\.usedPct), [34, 12])
        XCTAssertEqual(snapshot.providers[2].credits?.remainingUsd ?? 0, 18.4, accuracy: 0.001)
        XCTAssertEqual(snapshot.providers[3].error, "timeout")
        XCTAssertNil(snapshot.providers[3].windows)

        let again = try UsageSnapshot.decode(try snapshot.encode())
        XCTAssertEqual(again, snapshot)
        let text = String(data: try snapshot.encode(), encoding: .utf8)!
        XCTAssertTrue(text.contains("\"updated_at\""))
        XCTAssertTrue(text.contains("\"used_pct\""))
        XCTAssertTrue(text.contains("\"remaining_usd\""))
        XCTAssertFalse(text.contains("updatedAt"))
        XCTAssertFalse(text.contains("\"unofficial\""))
    }

    func testSampleEncodesOptionalReset() throws {
        let data = try UsageSnapshot.sample.encode()
        let decoded = try UsageSnapshot.decode(data)
        XCTAssertEqual(decoded.providers.first?.window(named: "5h")?.usedPct, 34)
        let text = String(data: data, encoding: .utf8)!
        XCTAssertTrue(text.contains("\"unofficial\":true"))
    }

    func testThresholdsAndWords() {
        let thresholds = Thresholds.standard
        XCTAssertEqual(thresholds.level(for: 74), .normal)
        XCTAssertEqual(thresholds.level(for: 75), .warn)
        XCTAssertEqual(thresholds.level(for: 89), .warn)
        XCTAssertEqual(thresholds.level(for: 90), .alert)
        XCTAssertEqual(UsageLevel.normal.word, "")
        XCTAssertEqual(UsageLevel.warn.word, "running low")
        XCTAssertEqual(UsageLevel.alert.word, "almost out")
        XCTAssertEqual(Thresholds(warnPercent: 95, alertPercent: 80).normalized(), Thresholds(warnPercent: 80, alertPercent: 95))
    }

    func testCrossingsOnlyMoveUp() {
        let snapshot = UsageSnapshot.sample
        let first = ThresholdWatch.crossings(previous: [:], snapshot: snapshot, thresholds: .standard)
        XCTAssertTrue(first.events.isEmpty)
        var high = snapshot
        high.providers[0].windows?[0].usedPct = 91
        let second = ThresholdWatch.crossings(previous: first.levels, snapshot: high, thresholds: .standard)
        XCTAssertEqual(second.events.map(\.level), [.alert])
        XCTAssertEqual(second.events.first?.window, "5h")
        let third = ThresholdWatch.crossings(previous: second.levels, snapshot: high, thresholds: .standard)
        XCTAssertTrue(third.events.isEmpty)
        high.providers[0].windows?[0].usedPct = 10
        let down = ThresholdWatch.crossings(previous: second.levels, snapshot: high, thresholds: .standard)
        XCTAssertTrue(down.events.isEmpty)
    }

    func testNightWindowWraps() {
        XCTAssertFalse(NightWindow.isNight(hour: 21))
        XCTAssertTrue(NightWindow.isNight(hour: 22))
        XCTAssertTrue(NightWindow.isNight(hour: 23))
        XCTAssertTrue(NightWindow.isNight(hour: 0))
        XCTAssertTrue(NightWindow.isNight(hour: 6))
        XCTAssertFalse(NightWindow.isNight(hour: 7))
        XCTAssertTrue(NightWindow.isNight(hour: 9, start: 9, end: 17))
        XCTAssertFalse(NightWindow.isNight(hour: 8, start: 9, end: 17))
        XCTAssertFalse(NightWindow.isNight(hour: 17, start: 9, end: 17))
        XCTAssertFalse(NightWindow.isNight(hour: 12, start: 8, end: 8))
    }

    func testPaceHistoryAndFreshness() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let start = now.addingTimeInterval(-9_000)
        let resets = start.addingTimeInterval(18_000)
        XCTAssertEqual(PaceEstimate.pace(usedPct: 40, windowSeconds: 18_000, resetsAt: resets, now: now), .onPace)
        XCTAssertEqual(PaceEstimate.pace(usedPct: 80, windowSeconds: 18_000, resetsAt: resets, now: now), .likelyToRunOut)
        XCTAssertEqual(PaceEstimate.pace(usedPct: 60, windowSeconds: 18_000, resetsAt: resets, now: now), .ahead)
        XCTAssertEqual(PaceEstimate.windowSeconds(named: "5h"), 18_000)
        XCTAssertEqual(PaceEstimate.windowSeconds(named: "7d"), 604_800)

        var snapshot = UsageSnapshot.sample
        snapshot.updatedAt = now
        let once = UsageHistory.merging(existing: [], snapshot: snapshot, now: now, minGap: 15 * 60)
        let twice = UsageHistory.merging(existing: once, snapshot: snapshot, now: now.addingTimeInterval(60), minGap: 15 * 60)
        XCTAssertEqual(once.count, twice.count)
        snapshot.providers[0].windows?[0].usedPct = 40
        let changed = UsageHistory.merging(existing: twice, snapshot: snapshot, now: now.addingTimeInterval(120), minGap: 15 * 60)
        XCTAssertEqual(changed.count, twice.count + 1)
        let series = UsageHistory.series(providerID: "claude", window: "5h", samples: changed)
        XCTAssertEqual(series.last?.usedPct, 40)

        XCTAssertFalse(Freshness.isStale(updatedAt: now, now: now.addingTimeInterval(Freshness.listStale), after: Freshness.listStale))
        XCTAssertTrue(Freshness.isStale(updatedAt: now, now: now.addingTimeInterval(Freshness.listStale + 1), after: Freshness.listStale))
        XCTAssertEqual(resetCountdown(from: now, until: now.addingTimeInterval(3 * 3600 + 12 * 60)), "3h 12m")
        XCTAssertEqual(resetCountdown(from: now, until: now.addingTimeInterval(4 * 86_400 + 6 * 3600)), "4d 6h")
        XCTAssertEqual(resetCountdown(from: now, until: now.addingTimeInterval(-5)), "now")
        XCTAssertEqual(updatedAgo(from: now, now: now.addingTimeInterval(12)), "12 s ago")
        XCTAssertEqual(DeskHeadline.text(levels: [.normal, .warn], hasError: false), "One limit running low")
        XCTAssertEqual(DeskHeadline.text(levels: [.alert], hasError: false), "One limit almost out")
        XCTAssertEqual(DeskHeadline.text(levels: [], hasError: true), "No usage data")
        XCTAssertEqual(DeskHeadline.text(levels: [.normal], hasError: true), "All limits comfortable")
    }

    func testDeskLayoutMatchesSample() {
        let now = UsageSnapshot.sample.updatedAt
        let layout = DeskLayout.items(from: .sample, now: now)
        XCTAssertEqual(layout.featured?.providerID, "claude")
        XCTAssertEqual(layout.featured?.outerPercent, 34)
        XCTAssertEqual(layout.featured?.innerPercent, 21)
        XCTAssertEqual(layout.featured?.innerCaption, "5h · 7d 21%")
        XCTAssertEqual(layout.featured?.caption, "5h · 3h 12m")
        XCTAssertEqual(layout.others.map(\.providerID), ["codex", "cursor", "openrouter"])
        XCTAssertEqual(layout.others[2].caption, "credit · $18.50 left")
        let rows = SnapshotRows.listRows(snapshot: .sample, now: now)
        XCTAssertEqual(rows.first?.window, "5h")
        XCTAssertTrue(rows.contains { $0.providerID == "cursor" && $0.unofficial })
    }

    func testSettingsAndPaths() {
        XCTAssertEqual(clampedPollInterval(10), 60)
        XCTAssertEqual(clampedPollInterval(90), 90)
        XCTAssertEqual(clampedPollInterval(500), 120)
        XCTAssertEqual(clampedDeskRefresh(5), 15)
        XCTAssertEqual(PhoneSettings(thresholds: Thresholds(warnPercent: 99, alertPercent: 10)).normalized().thresholds.alertPercent, 99)
        XCTAssertEqual(expandHome("~/.codex/auth.json", home: "/Users/ada"), "/Users/ada/.codex/auth.json")
        XCTAssertEqual(expandHome("/tmp/x", home: "/Users/ada"), "/tmp/x")
        XCTAssertEqual(windowName(seconds: 18_000), "5h")
        XCTAssertEqual(windowName(seconds: 604_800), "7d")
        XCTAssertEqual(windowName(minutes: 300), "5h")
        XCTAssertEqual(windowName(minutes: 10_080), "7d")
        XCTAssertEqual(usdString(18.4), "$18.40")
        XCTAssertEqual(usdString(-2), "-$2.00")
        XCTAssertEqual(usedPercent(remaining: 18.5, limit: 25), 26)
    }

    func testRedaction() {
        XCTAssertEqual(redact("bad sk-live-secret-token", secrets: ["sk-live-secret-token"]), "bad •••")
        let long = String(repeating: "a", count: 200)
        XCTAssertEqual(redact(long, secrets: []).count, 80)
    }
}
