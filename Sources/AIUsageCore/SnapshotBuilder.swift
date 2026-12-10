import Foundation

public protocol UsageSource {
    var id: String { get }
    var label: String { get }
    func isEnabled(_ config: MeterConfig) -> Bool
    func collect(_ context: CollectContext) async -> ProviderUsage
}

public enum UsageSources {
    public static func all() -> [any UsageSource] {
        [
            ClaudeSource(),
            CodexSource(),
            CursorSource(),
            OpenRouterSource(),
            OpenAISource(),
            AnthropicSource(),
            XAISource(),
        ]
    }
}

public struct SnapshotBuilder {
    public var sources: [any UsageSource]

    public init(sources: [any UsageSource]? = nil) {
        self.sources = sources ?? UsageSources.all()
    }

    /// Each source is isolated: a failure becomes that provider's `error`
    /// and the other providers are still returned.
    public func build(_ context: CollectContext) async -> UsageSnapshot {
        var providers: [ProviderUsage] = []
        for source in sources where source.isEnabled(context.config) {
            let usage = await source.collect(context)
            providers.append(sanitize(usage, secrets: context.secrets.redactionList))
        }
        return UsageSnapshot(updatedAt: context.now, providers: providers)
    }
}

func sanitize(_ usage: ProviderUsage, secrets: [String]) -> ProviderUsage {
    var copy = usage
    if let error = copy.error {
        copy.error = redact(error, secrets: secrets)
    }
    if let note = copy.note {
        copy.note = redact(note, secrets: secrets, limit: 160)
    }
    return copy
}
