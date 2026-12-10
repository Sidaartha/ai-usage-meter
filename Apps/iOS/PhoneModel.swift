import Foundation
import AIUsageCore
import WidgetKit

@MainActor
final class PhoneModel: ObservableObject {
    @Published var snapshot: UsageSnapshot?
    @Published var history: [UsageSample] = []
    @Published var settings = PhoneSettings.standard
    @Published var macBase = ""
    @Published var pairingToken = ""
    @Published var online = false
    @Published var statusText = "Looking for your Mac"
    @Published var now = Date()
    @Published var discovered: [DiscoveredMac] = []
    @Published var focusedProvider: String?
    @Published var focusedWindow: String?

    private var levels: [String: UsageLevel] = [:]
    private var didLoad = false

    func load() {
        guard !didLoad else { return }
        didLoad = true
        settings = UsageStore.loadSettings()
        history = UsageStore.loadHistory()
        levels = UsageStore.loadLevels()
        macBase = UsageStore.macBase() ?? ""
        pairingToken = UsageStore.pairToken() ?? ""
        if let cached = UsageStore.cached() {
            snapshot = cached
            statusText = "Offline · last update \(updatedAgo(from: cached.updatedAt, now: Date()))"
        }
    }

    func noteDiscovered(_ hosts: [DiscoveredMac]) {
        discovered = hosts
        guard macBase.isEmpty, let first = hosts.first else { return }
        macBase = first.baseURL
        UsageStore.saveMacBase(macBase)
    }

    func saveConnection() {
        UsageStore.saveMacBase(macBase.trimmingCharacters(in: .whitespacesAndNewlines))
        UsageStore.savePairToken(pairingToken)
        pairingToken = UsageStore.pairToken() ?? pairingToken
    }

    func saveSettings() {
        settings = settings.normalized()
        UsageStore.saveSettings(settings)
        if settings.notifyNearLimit {
            LimitNotifications.requestAccess()
        }
    }

    func open(url: URL) {
        guard url.scheme == "aiusage" else { return }
        let pieces = url.path.split(separator: "/").map(String.init)
        if url.host == "provider" {
            focusedProvider = pieces.first
            focusedWindow = pieces.dropFirst().first
        } else if pieces.first == "provider" {
            focusedProvider = pieces.dropFirst().first
            focusedWindow = pieces.dropFirst(2).first
        }
    }

    func refresh() async {
        do {
            let fresh = try await UsageStore.fetch()
            snapshot = fresh
            online = true
            now = Date()
            statusText = "Mac on Wi-Fi · updated just now"
            history = UsageHistory.merging(existing: history, snapshot: fresh, now: now)
            UsageStore.saveHistory(history)
            let watch = ThresholdWatch.crossings(previous: levels, snapshot: fresh, thresholds: settings.thresholds)
            levels = watch.levels
            UsageStore.saveLevels(levels)
            if settings.notifyNearLimit {
                LimitNotifications.deliver(watch.events, snapshot: fresh, now: now)
            }
            WidgetCenter.shared.reloadTimelines(ofKind: "AIUsage")
        } catch {
            online = false
            if snapshot == nil {
                snapshot = UsageStore.cached()
            }
            if let snapshot {
                statusText = "Offline · last update \(updatedAgo(from: snapshot.updatedAt, now: Date()))"
            } else if error is StoreError {
                statusText = "Mac not paired yet"
            } else {
                statusText = "Mac unreachable"
            }
        }
    }
}
