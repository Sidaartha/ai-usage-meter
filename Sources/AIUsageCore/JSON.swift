import Foundation

/// A small JSON tree. Bool is decoded before numbers so `true` never becomes `1`.
indirect enum JSON: Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSON])
    case array([JSON])
    case null

    static func parse(_ data: Data) -> JSON? {
        try? JSONDecoder().decode(JSON.self, from: data)
    }

    var object: [String: JSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var array: [JSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var double: Double? {
        switch self {
        case .number(let value):
            return value.isFinite ? value : nil
        case .string(let value):
            return Double(value)
        default:
            return nil
        }
    }

    var int: Int? {
        guard let double, double.isFinite else { return nil }
        return Int(double.rounded())
    }

    subscript(key: String) -> JSON? {
        object?[key]
    }

    func walkObjects() -> [[String: JSON]] {
        var found: [[String: JSON]] = []
        walkObjects(into: &found)
        return found
    }

    private func walkObjects(into found: inout [[String: JSON]]) {
        switch self {
        case .object(let object):
            found.append(object)
            for value in object.values {
                value.walkObjects(into: &found)
            }
        case .array(let array):
            for value in array {
                value.walkObjects(into: &found)
            }
        default:
            break
        }
    }
}

extension JSON: Decodable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .number(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([String: JSON].self) {
            self = .object(value)
            return
        }
        if let value = try? container.decode([JSON].self) {
            self = .array(value)
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
    }
}

enum JSONDates {
    static func parseReset(_ json: JSON?) -> Date? {
        guard let json else { return nil }
        if let number = json.double {
            if number > 1_000_000_000_000 {
                return Date(timeIntervalSince1970: number / 1000)
            }
            if number > 1_000_000_000 {
                return Date(timeIntervalSince1970: number)
            }
            return nil
        }
        if let string = json.string {
            return parseISO8601(string)
        }
        return nil
    }

    /// Accepts `2026-01-14T07:00:00Z` and fractional forms such as
    /// `2026-01-14T07:00:00.248722+00:00`.
    static func parseISO8601(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) {
            return date
        }
        if let dot = string.firstIndex(of: ".") {
            var stripped = string
            var end = string.index(after: dot)
            while end < stripped.endIndex, stripped[end].isNumber {
                end = stripped.index(after: end)
            }
            stripped.removeSubrange(dot..<end)
            return formatter.date(from: stripped)
        }
        return nil
    }
}

func clampPercent(_ value: Double) -> Int {
    guard value.isFinite else { return 0 }
    return Int(min(100, max(0, value.rounded())))
}

func percent(from value: Double) -> Int? {
    guard value.isFinite else { return nil }
    // OAuth samples from 2026 report utilization on a 0...100 scale (1.0 means 1%).
    // A value strictly between 0 and 1 is treated as a fraction (0.54 means 54%)
    // so an older payload still reads correctly.
    if value > 0 && value < 1 {
        return clampPercent(value * 100)
    }
    return clampPercent(value)
}
