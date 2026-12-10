import Foundation

public struct HTTPCall: Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [String: String]

    public init(method: String, url: String, headers: [String: String] = [:]) {
        self.method = method
        self.url = url
        self.headers = headers
    }
}

public struct HTTPResult: Equatable, Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

public protocol HTTPTransport {
    func send(_ request: HTTPCall) async throws -> HTTPResult
}

public struct ParsedHTTPRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    public var headers: [String: String]

    public init(method: String, path: String, headers: [String: String]) {
        self.method = method
        self.path = path
        self.headers = headers
    }
}

public enum PairingToken {
    public static let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")

    public static func generate(count: Int = 20, randomByte: () -> UInt8 = { UInt8.random(in: 0...255) }) -> String {
        let raw = String((0..<count).map { _ in alphabet[Int(randomByte()) % alphabet.count] })
        return grouped(raw)
    }

    public static func grouped(_ raw: String) -> String {
        let normalized = normalize(raw)
        var pieces: [String] = []
        var index = normalized.startIndex
        while index < normalized.endIndex {
            let next = normalized.index(index, offsetBy: 4, limitedBy: normalized.endIndex) ?? normalized.endIndex
            pieces.append(String(normalized[index..<next]))
            index = next
        }
        return pieces.joined(separator: "-")
    }

    public static func normalize(_ raw: String) -> String {
        raw.lowercased().filter { alphabet.contains($0) }
    }
}

public func tokensMatch(_ presented: String, _ expected: String) -> Bool {
    let left = Array(presented.utf8)
    let right = Array(expected.utf8)
    if left.isEmpty || right.isEmpty { return false }
    var diff: UInt8 = left.count == right.count ? 0 : 1
    let count = max(left.count, right.count)
    for index in 0..<count {
        let a: UInt8 = index < left.count ? left[index] : 0
        let b: UInt8 = index < right.count ? right[index] : 0
        diff |= a ^ b
    }
    return diff == 0
}

public func pairingTokensMatch(presented: String, expected: String) -> Bool {
    tokensMatch(PairingToken.normalize(presented), PairingToken.normalize(expected))
}

public enum HTTPMessage {
    /// Returns nil until a full header block (`\r\n\r\n`) has arrived.
    public static func parseRequest(_ data: Data) -> ParsedHTTPRequest? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        guard let range = text.range(of: "\r\n\r\n") else { return nil }
        let head = text[..<range.lowerBound]
        let lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                headers[name] = value
            }
        }
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        return ParsedHTTPRequest(method: String(parts[0]).uppercased(), path: path, headers: headers)
    }

    public static func bearerToken(from headers: [String: String]) -> String? {
        guard let value = headers["authorization"] else { return nil }
        let parts = value.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return String(parts[1]).trimmingCharacters(in: .whitespaces)
    }

    public static func response(status: Int, reason: String, json: Data) -> Data {
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(json.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        var data = Data(head.utf8)
        data.append(json)
        return data
    }

    /// LAN routes: `GET /health` is open. `GET /usage.json` needs the pairing token.
    public static func usageResponse(request: ParsedHTTPRequest, token: String, snapshot: Data) -> Data {
        if request.method == "GET", request.path == "/health" {
            return response(status: 200, reason: "OK", json: Data(#"{"ok":true}"#.utf8))
        }
        if request.method == "GET", request.path == "/usage.json" {
            let presented = bearerToken(from: request.headers) ?? ""
            guard pairingTokensMatch(presented: presented, expected: token) else {
                return response(status: 401, reason: "Unauthorized", json: Data(#"{"error":"unauthorized"}"#.utf8))
            }
            return response(status: 200, reason: "OK", json: snapshot)
        }
        return response(status: 404, reason: "Not Found", json: Data(#"{"error":"not_found"}"#.utf8))
    }
}

public enum UsageRequest {
    public static func make(baseURL: URL, token: String, timeout: TimeInterval = 5) -> HTTPCall {
        var root = baseURL.absoluteString
        while root.hasSuffix("/") {
            root.removeLast()
        }
        return HTTPCall(
            method: "GET",
            url: root + "/usage.json",
            headers: [
                "Authorization": "Bearer \(PairingToken.normalize(token))",
                "Accept": "application/json",
            ]
        )
    }

    public static let timeout: TimeInterval = 5
}
