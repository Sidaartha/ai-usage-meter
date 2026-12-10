import SwiftUI
import AIUsageCore

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

struct Palette {
    var ink: Color
    var sub: Color
    var track: Color
    var cardA: Color
    var cardB: Color
    var edge: Color
    var glow: Color
    var night: Bool
    var status: Color

    static let day = Palette(
        ink: Color(hex: 0xF4F5F7),
        sub: Color(hex: 0x9A9EA8),
        track: Color.white.opacity(0.10),
        cardA: Color(hex: 0x1D1E25),
        cardB: Color(hex: 0x0F1014),
        edge: Color.white.opacity(0.09),
        glow: Color(hex: 0x8B9BFF),
        night: false,
        status: Color(hex: 0x2EC4A0)
    )

    static let night = Palette(
        ink: Color(hex: 0xFF6B57),
        sub: Color(hex: 0xFF6B57, opacity: 0.62),
        track: Color(hex: 0xFF6B57, opacity: 0.16),
        cardA: Color(hex: 0x150605),
        cardB: Color(hex: 0x080202),
        edge: Color(hex: 0xFF6B57, opacity: 0.16),
        glow: Color(hex: 0xFF5A45),
        night: true,
        status: Color(hex: 0xFF6B57)
    )

    static func current(night: Bool) -> Palette {
        night ? .night : .day
    }
}

enum ProviderAccent {
    static func colors(for providerID: String) -> [Color] {
        switch providerID {
        case ProviderID.claude:
            return [Color(hex: 0xE8825A), Color(hex: 0xF7B08F)]
        case ProviderID.codex:
            return [Color(hex: 0x2EC4A0), Color(hex: 0x8BE8CF)]
        case ProviderID.cursor:
            return [Color(hex: 0x8B9BFF), Color(hex: 0xC6CEFF)]
        case ProviderID.openRouter:
            return [Color(hex: 0xB58CFF), Color(hex: 0xDBC6FF)]
        case ProviderID.openAI:
            return [Color(hex: 0x10A37F), Color(hex: 0x7DDFC3)]
        case ProviderID.anthropic:
            return [Color(hex: 0xD4A574), Color(hex: 0xF0D7B5)]
        case ProviderID.xai:
            return [Color(hex: 0xE8E8EA), Color(hex: 0xFFFFFF)]
        default:
            return [Color(hex: 0x9A9EA8), Color(hex: 0xD0D3DA)]
        }
    }
}

func ringColors(percent: Int?, providerID: String, palette: Palette, thresholds: Thresholds) -> [Color] {
    if palette.night {
        return [Color(hex: 0xFF5A45), Color(hex: 0xFF8E78)]
    }
    guard let percent else { return [palette.sub, palette.sub] }
    switch thresholds.level(for: percent) {
    case .alert:
        return [Color(hex: 0xFF4D5E), Color(hex: 0xFF9A9A)]
    case .warn:
        return [Color(hex: 0xFFA928), Color(hex: 0xFFD27A)]
    case .normal:
        return ProviderAccent.colors(for: providerID)
    }
}

enum DeskClock {
    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEEE, d MMMM"
        return formatter.string(from: date)
    }
}
