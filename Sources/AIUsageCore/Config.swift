import Foundation

public struct ProviderToggles: Codable, Equatable, Sendable {
    public var claudeStatusLine: Bool
    public var claudeOAuth: Bool
    public var codexLocal: Bool
    public var codexAPI: Bool
    public var cursor: Bool
    public var openRouter: Bool
    public var openAI: Bool
    public var anthropic: Bool
    public var xai: Bool

    public init(
        claudeStatusLine: Bool = true,
        claudeOAuth: Bool = false,
        codexLocal: Bool = true,
        codexAPI: Bool = false,
        cursor: Bool = false,
        openRouter: Bool = false,
        openAI: Bool = false,
        anthropic: Bool = false,
        xai: Bool = false
    ) {
        self.claudeStatusLine = claudeStatusLine
        self.claudeOAuth = claudeOAuth
        self.codexLocal = codexLocal
        self.codexAPI = codexAPI
        self.cursor = cursor
        self.openRouter = openRouter
        self.openAI = openAI
        self.anthropic = anthropic
        self.xai = xai
    }

    /// Local, documented reads on. Undocumented endpoints and key-based APIs off
    /// until you turn them on and store a key.
    public static let recommended = ProviderToggles()
}

public struct MeterConfig: Codable, Equatable, Sendable {
    public var providers: ProviderToggles
    public var pollIntervalSeconds: Int
    public var port: Int
    public var claudeStatusLinePath: String
    public var claudeCredentialsPath: String
    public var codexAuthPath: String
    public var codexSessionsDirectory: String
    public var openAIMonthlyBudgetUSD: Double?
    public var anthropicMonthlyBudgetUSD: Double?
    public var preventIdleSleep: Bool
    public var startAtLogin: Bool

    public init(
        providers: ProviderToggles = .recommended,
        pollIntervalSeconds: Int = 90,
        port: Int = 8787,
        claudeStatusLinePath: String = "~/.usage-meter/claude.json",
        claudeCredentialsPath: String = "~/.claude/.credentials.json",
        codexAuthPath: String = "~/.codex/auth.json",
        codexSessionsDirectory: String = "~/.codex/sessions",
        openAIMonthlyBudgetUSD: Double? = nil,
        anthropicMonthlyBudgetUSD: Double? = nil,
        preventIdleSleep: Bool = true,
        startAtLogin: Bool = false
    ) {
        self.providers = providers
        self.pollIntervalSeconds = pollIntervalSeconds
        self.port = port
        self.claudeStatusLinePath = claudeStatusLinePath
        self.claudeCredentialsPath = claudeCredentialsPath
        self.codexAuthPath = codexAuthPath
        self.codexSessionsDirectory = codexSessionsDirectory
        self.openAIMonthlyBudgetUSD = openAIMonthlyBudgetUSD
        self.anthropicMonthlyBudgetUSD = anthropicMonthlyBudgetUSD
        self.preventIdleSleep = preventIdleSleep
        self.startAtLogin = startAtLogin
    }

    public func normalized() -> MeterConfig {
        var copy = self
        copy.pollIntervalSeconds = clampedPollInterval(pollIntervalSeconds)
        if copy.port < 1 || copy.port > 65535 {
            copy.port = 8787
        }
        return copy
    }

    public func expanded(home: String) -> MeterConfig {
        var copy = normalized()
        copy.claudeStatusLinePath = expandHome(claudeStatusLinePath, home: home)
        copy.claudeCredentialsPath = expandHome(claudeCredentialsPath, home: home)
        copy.codexAuthPath = expandHome(codexAuthPath, home: home)
        copy.codexSessionsDirectory = expandHome(codexSessionsDirectory, home: home)
        return copy
    }
}

public struct ProviderSecrets: Equatable, Sendable {
    public var openRouterKey: String?
    public var openAIAdminKey: String?
    public var anthropicAdminKey: String?
    public var xaiManagementKey: String?
    public var xaiTeamID: String?
    public var cursorCookie: String?
    /// Optional override. When nil, the collector reads Claude Code's credentials file.
    public var claudeOAuthToken: String?

    public init(
        openRouterKey: String? = nil,
        openAIAdminKey: String? = nil,
        anthropicAdminKey: String? = nil,
        xaiManagementKey: String? = nil,
        xaiTeamID: String? = nil,
        cursorCookie: String? = nil,
        claudeOAuthToken: String? = nil
    ) {
        self.openRouterKey = openRouterKey
        self.openAIAdminKey = openAIAdminKey
        self.anthropicAdminKey = anthropicAdminKey
        self.xaiManagementKey = xaiManagementKey
        self.xaiTeamID = xaiTeamID
        self.cursorCookie = cursorCookie
        self.claudeOAuthToken = claudeOAuthToken
    }

    public var redactionList: [String] {
        [openRouterKey, openAIAdminKey, anthropicAdminKey, xaiManagementKey, xaiTeamID, cursorCookie, claudeOAuthToken]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
    }
}

public struct CollectContext {
    public var now: Date
    public var config: MeterConfig
    public var secrets: ProviderSecrets
    public var files: FileReading
    public var http: HTTPTransport

    public init(now: Date, config: MeterConfig, secrets: ProviderSecrets, files: FileReading, http: HTTPTransport) {
        self.now = now
        self.config = config
        self.secrets = secrets
        self.files = files
        self.http = http
    }
}
