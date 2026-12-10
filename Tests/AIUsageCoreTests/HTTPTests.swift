import Foundation
@testable import AIUsageCore
import XCTest

final class HTTPTests: XCTestCase {
    func testParseWaitsForHeaders() {
        XCTAssertNil(HTTPMessage.parseRequest(Data("GET /usage.json HTTP/1.1\r\nHost: mac.local".utf8)))
    }

    func testUsageRequiresBearerAndKeepsReasonPhrase() throws {
        let snapshot = Data(#"{"updated_at":1,"providers":[]}"#.utf8)
        let ok = request("GET /usage.json HTTP/1.1\r\nAuthorization: Bearer abcd-efgh-jkmn-pqrs-tuvw\r\n\r\n")
        let response = HTTPMessage.usageResponse(request: ok, token: "abcdefghjkmnpqrstuvw", snapshot: snapshot)
        let text = String(data: response, encoding: .utf8)!
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(text.contains("\r\n\r\n{\"updated_at\":1,\"providers\":[]}"))
        XCTAssertTrue(text.contains("Content-Length: \(snapshot.count)"))

        let denied = HTTPMessage.usageResponse(
            request: request("GET /usage.json?unused=1 HTTP/1.1\r\nAuthorization: bearer nope\r\n\r\n"),
            token: "abcdefghjkmnpqrstuvw",
            snapshot: snapshot
        )
        let deniedText = String(data: denied, encoding: .utf8)!
        XCTAssertTrue(deniedText.contains("HTTP/1.1 401 Unauthorized"))
        XCTAssertFalse(deniedText.contains("401 OK"))
        XCTAssertFalse(deniedText.contains("abcdefgh"))

        let missing = HTTPMessage.usageResponse(request: ok, token: "", snapshot: snapshot)
        XCTAssertTrue(String(data: missing, encoding: .utf8)!.contains("401 Unauthorized"))

        let other = HTTPMessage.usageResponse(
            request: request("POST /tokens HTTP/1.1\r\nAuthorization: Bearer abcd-efgh-jkmn-pqrs-tuvw\r\n\r\n"),
            token: "abcdefghjkmnpqrstuvw",
            snapshot: snapshot
        )
        XCTAssertTrue(String(data: other, encoding: .utf8)!.contains("404 Not Found"))

        let health = HTTPMessage.usageResponse(
            request: request("GET /health HTTP/1.1\r\n\r\n"),
            token: "abcdefghjkmnpqrstuvw",
            snapshot: snapshot
        )
        XCTAssertTrue(String(data: health, encoding: .utf8)!.contains("200 OK"))
        XCTAssertTrue(String(data: health, encoding: .utf8)!.contains(#"{"ok":true}"#))
    }

    func testPairingTokenAndPhoneRequest() throws {
        let source: [UInt8] = [0, 31, 10, 5, 5, 5, 5, 5]
        var index = 0
        let token = PairingToken.generate(count: 8) {
            let byte = source[index % source.count]
            index += 1
            return byte
        }
        XCTAssertEqual(token.count, 9)
        XCTAssertEqual(PairingToken.normalize("ABCD-EFGH"), PairingToken.normalize("abcd efgh"))
        XCTAssertTrue(pairingTokensMatch(presented: token, expected: PairingToken.normalize(token)))
        XCTAssertFalse(pairingTokensMatch(presented: "", expected: token))
        XCTAssertFalse(tokensMatch("short", "longer"))

        let call = UsageRequest.make(baseURL: URL(string: "http://Mac.local:8787/")!, token: "abcd-efgh-jkmn")
        XCTAssertEqual(call.url, "http://Mac.local:8787/usage.json")
        XCTAssertEqual(call.headers["Authorization"], "Bearer abcdefghjkmn")
        XCTAssertEqual(UsageRequest.timeout, 5)
    }

    private func request(_ text: String) -> ParsedHTTPRequest {
        guard let parsed = HTTPMessage.parseRequest(Data(text.utf8)) else {
            XCTFail("expected a request")
            return ParsedHTTPRequest(method: "", path: "", headers: [:])
        }
        return parsed
    }
}
