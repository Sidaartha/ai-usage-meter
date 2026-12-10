import Foundation
import AppKit
import ServiceManagement
import AIUsageCore

@MainActor
final class HelperModel: ObservableObject {
    @Published var config: MeterConfig
    @Published var snapshot: UsageSnapshot?
    @Published var status = "Starting"
    @Published var lastPhoneFetch: Date?
    @Published var pairingToken: String
    @Published var lastError: String?
    @Published var busy = false

    private let server = LanServer()
    private var timer: Timer?
    private var sleepActivity: NSObjectProtocol?
    private let files = LocalFileReader()
    private let http = URLSessionTransport()

    init() {
        let loaded = ConfigStore.load()
        config = loaded
        if let existing = KeychainStore.get(KeychainStore.pairingAccount), !existing.isEmpty {
            pairingToken = PairingToken.grouped(existing)
        } else {
            let generated = PairingToken.normalize(PairingToken.generate())
            pairingToken = PairingToken.grouped(generated)
            try? KeychainStore.set(generated, account: KeychainStore.pairingAccount)
        }
        server.onState = { [weak self] text in
            Task { @MainActor in self?.status = text }
        }
        server.onAuthorizedFetch = { [weak self] in
            Task { @MainActor in self?.lastPhoneFetch = Date() }
        }
        startServing()
        updateSleep()
        if config.startAtLogin {
            try? SMAppService.mainApp.register()
        }
        Task { await refresh() }
        schedule()
    }

    var menuTitle: String {
        if let worst = snapshot?.providers.compactMap({ $0.gaugePercent() }).max() {
            return "AI \(worst)%"
        }
        return "AI"
    }

    var baseURL: String {
        "http://\(LocalHost.bonjourHost):\(config.normalized().port)"
    }

    func refresh() async {
        busy = true
        defer { busy = false }
        let expanded = config.expanded(home: NSHomeDirectory())
        let context = CollectContext(
            now: Date(),
            config: expanded,
            secrets: secrets(),
            files: files,
            http: http
        )
        let built = await SnapshotBuilder().build(context)
        snapshot = built
        if let data = try? built.encode() {
            server.update(token: PairingToken.normalize(pairingToken), snapshot: data)
        }
    }

    func saveConfig() {
        config = config.normalized()
        ConfigStore.save(config)
        startServing()
        updateSleep()
        schedule()
        Task { await refresh() }
    }

    func setLogin(_ enabled: Bool) {
        config.startAtLogin = enabled
        if enabled {
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
        saveConfig()
    }

    func setSleep(_ enabled: Bool) {
        config.preventIdleSleep = enabled
        saveConfig()
    }

    func setProvider(_ keyPath: WritableKeyPath<ProviderToggles, Bool>, _ value: Bool) {
        config.providers[keyPath: keyPath] = value
        saveConfig()
    }

    func saveSecret(_ value: String, account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try KeychainStore.set(trimmed, account: account)
            lastError = nil
            Task { await refresh() }
        } catch {
            lastError = "Keychain could not store that value."
        }
    }

    func deleteSecret(_ account: String) {
        KeychainStore.delete(account)
        Task { await refresh() }
    }

    func hasSecret(_ account: String) -> Bool {
        KeychainStore.has(account)
    }

    func regenerateToken() {
        let generated = PairingToken.normalize(PairingToken.generate())
        pairingToken = PairingToken.grouped(generated)
        try? KeychainStore.set(generated, account: KeychainStore.pairingAccount)
        Task { await refresh() }
    }

    func copyToken() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pairingToken, forType: .string)
    }

    func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(baseURL, forType: .string)
    }

    private func startServing() {
        let port = UInt16(config.normalized().port)
        server.start(port: port, serviceName: LocalHost.serviceName, host: LocalHost.bonjourHost)
        if let data = try? snapshot?.encode() {
            server.update(token: PairingToken.normalize(pairingToken), snapshot: data)
        } else {
            server.update(token: PairingToken.normalize(pairingToken), snapshot: Data(#"{"updated_at":0,"providers":[]}"#.utf8))
        }
    }

    private func schedule() {
        timer?.invalidate()
        let interval = TimeInterval(config.normalized().pollIntervalSeconds)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    private func updateSleep() {
        if let sleepActivity {
            ProcessInfo.processInfo.endActivity(sleepActivity)
            self.sleepActivity = nil
        }
        if config.preventIdleSleep {
            sleepActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled],
                reason: "Serving AI usage on the local network"
            )
        }
    }

    private func secrets() -> ProviderSecrets {
        var secrets = ProviderSecrets(
            openRouterKey: KeychainStore.get(KeychainStore.openRouter),
            openAIAdminKey: KeychainStore.get(KeychainStore.openAI),
            anthropicAdminKey: KeychainStore.get(KeychainStore.anthropic),
            xaiManagementKey: KeychainStore.get(KeychainStore.xaiKey),
            xaiTeamID: KeychainStore.get(KeychainStore.xaiTeam),
            cursorCookie: KeychainStore.get(KeychainStore.cursor),
            claudeOAuthToken: KeychainStore.get(KeychainStore.claudeOverride)
        )
        if config.providers.claudeOAuth, secrets.claudeOAuthToken == nil {
            let path = expandHome(config.claudeCredentialsPath, home: NSHomeDirectory())
            if ClaudeCredentials.accessToken(at: path, files: files) == nil {
                secrets.claudeOAuthToken = KeychainStore.claudeCodeToken()
            }
        }
        return secrets
    }
}

struct URLSessionTransport: HTTPTransport {
    func send(_ request: HTTPCall) async throws -> HTTPResult {
        guard let url = URL(string: request.url) else { throw URLError(.badURL) }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = 20
        for (key, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return HTTPResult(status: status, body: data)
    }
}

enum ConfigStore {
    static func fileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".usage-meter/config.json")
    }

    static func load() -> MeterConfig {
        guard let data = try? Data(contentsOf: fileURL()),
              let config = try? JSONDecoder().decode(MeterConfig.self, from: data) else {
            return MeterConfig()
        }
        return config.normalized()
    }

    static func save(_ config: MeterConfig) {
        let url = fileURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config.normalized()) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
