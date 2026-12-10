import Foundation
import AIUsageCore

enum StoreError: LocalizedError {
    case notPaired
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .notPaired: return "Add the Mac address and pairing key."
        case .http(let status): return "The Mac replied HTTP \(status)."
        }
    }
}

enum UsageStore {
    static let snapshotKey = "lastSnapshot"
    static let macBaseKey = "macBase"
    static let pairKey = "pairKey"
    static let settingsKey = "phoneSettings"
    static let historyKey = "history"
    static let levelsKey = "levels"

    static var groupDefaults: UserDefaults? {
        guard FallbackConfig.useAppGroup else { return nil }
        return UserDefaults(suiteName: FallbackConfig.appGroupID)
    }

    static func macBase() -> String? {
        stored(macBaseKey, fallback: FallbackConfig.macBaseURL)
    }

    static func pairToken() -> String? {
        stored(pairKey, fallback: FallbackConfig.pairingToken)
    }

    static func saveMacBase(_ value: String) {
        groupDefaults?.set(value, forKey: macBaseKey)
    }

    static func savePairToken(_ value: String) {
        groupDefaults?.set(PairingToken.normalize(value), forKey: pairKey)
    }

    static func saveSnapshot(_ data: Data) {
        groupDefaults?.set(data, forKey: snapshotKey)
    }

    static func cached() -> UsageSnapshot? {
        guard let data = groupDefaults?.data(forKey: snapshotKey) else { return nil }
        return try? UsageSnapshot.decode(data)
    }

    static func loadSettings() -> PhoneSettings {
        let data = groupDefaults?.data(forKey: settingsKey) ?? UserDefaults.standard.data(forKey: settingsKey)
        guard let data, let settings = try? JSONDecoder().decode(PhoneSettings.self, from: data) else {
            return .standard
        }
        return settings.normalized()
    }

    static func saveSettings(_ settings: PhoneSettings) {
        guard let data = try? JSONEncoder().encode(settings.normalized()) else { return }
        groupDefaults?.set(data, forKey: settingsKey)
        UserDefaults.standard.set(data, forKey: settingsKey)
    }

    static func loadHistory() -> [UsageSample] {
        let data = groupDefaults?.data(forKey: historyKey) ?? UserDefaults.standard.data(forKey: historyKey)
        guard let data, let samples = try? JSONDecoder().decode([UsageSample].self, from: data) else { return [] }
        return samples
    }

    static func saveHistory(_ samples: [UsageSample]) {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        groupDefaults?.set(data, forKey: historyKey)
        UserDefaults.standard.set(data, forKey: historyKey)
    }

    static func loadLevels() -> [String: UsageLevel] {
        let data = groupDefaults?.data(forKey: levelsKey) ?? UserDefaults.standard.data(forKey: levelsKey)
        guard let data, let levels = try? JSONDecoder().decode([String: UsageLevel].self, from: data) else { return [:] }
        return levels
    }

    static func saveLevels(_ levels: [String: UsageLevel]) {
        guard let data = try? JSONEncoder().encode(levels) else { return }
        groupDefaults?.set(data, forKey: levelsKey)
        UserDefaults.standard.set(data, forKey: levelsKey)
    }

    static func fetch() async throws -> UsageSnapshot {
        guard let base = macBase(), let token = pairToken(), let url = URL(string: base) else {
            throw StoreError.notPaired
        }
        let call = UsageRequest.make(baseURL: url, token: token)
        guard let requestURL = URL(string: call.url) else { throw StoreError.notPaired }
        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = UsageRequest.timeout
        for (key, value) in call.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw StoreError.http(status) }
        let snapshot = try UsageSnapshot.decode(data)
        saveSnapshot(data)
        return snapshot
    }

    static var appGroupStatus: String {
        guard FallbackConfig.useAppGroup else {
            return "Compiled fallback. The widget reads the Mac URL in FallbackConfig.swift."
        }
        guard groupDefaults != nil else {
            return "App Group unavailable. Set useAppGroup to false in FallbackConfig.swift."
        }
        return "App Group \(FallbackConfig.appGroupID). After a fetch, the widget should show the same time."
    }

    private static func stored(_ key: String, fallback: String) -> String? {
        if let value = groupDefaults?.string(forKey: key), !value.isEmpty {
            return value
        }
        return fallback.isEmpty ? nil : fallback
    }
}
