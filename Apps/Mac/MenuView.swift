import AppKit
import SwiftUI
import AIUsageCore

struct MenuView: View {
    @ObservedObject var model: HelperModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                providerLines
                connection
                toggles
                secrets
                if let lastError = model.lastError {
                    Text(lastError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 420, height: 640)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AI Usage Meter")
                .font(.headline)
            Text(model.busy ? "Reading sources…" : model.status)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let updated = model.snapshot?.updatedAt {
                Text("Snapshot \(updatedAgo(from: updated, now: Date()))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var providerLines: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let providers = model.snapshot?.providers, !providers.isEmpty {
                ForEach(providers) { provider in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(provider.label).font(.subheadline.weight(.semibold))
                            if provider.unofficial == true {
                                Text("unofficial").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let percent = provider.gaugePercent() {
                                Text("\(percent)%").monospacedDigit()
                            }
                        }
                        if let error = provider.error {
                            Text(error).font(.caption).foregroundStyle(.orange)
                        } else if let windows = provider.windows {
                            Text(windows.map { "\($0.name) \($0.usedPct)%" }.joined(separator: "  ·  "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let credits = provider.credits {
                            Text(creditLine(credits))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Text("No providers enabled yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(model.baseURL).font(.system(.caption, design: .monospaced))
            Text("Pairing key  \(model.pairingToken)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            HStack {
                Button("Copy key", action: model.copyToken)
                Button("Copy URL", action: model.copyURL)
                Button("New key", action: model.regenerateToken)
            }
            if let seen = model.lastPhoneFetch {
                Text("Phone fetched \(updatedAgo(from: seen, now: Date()))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No phone has fetched yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var toggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Sources").font(.subheadline.weight(.semibold))
            toggle("Claude status line", \.claudeStatusLine)
            toggle("Claude OAuth usage (undocumented)", \.claudeOAuth)
            toggle("Codex session logs", \.codexLocal)
            toggle("Codex usage API (undocumented)", \.codexAPI)
            toggle("Cursor cookie (undocumented)", \.cursor)
            toggle("OpenRouter", \.openRouter)
            toggle("OpenAI admin spend", \.openAI)
            toggle("Anthropic admin spend", \.anthropic)
            toggle("xAI prepaid balance", \.xai)
            Stepper("Refresh every \(model.config.pollIntervalSeconds) s", value: pollBinding, in: 60...120, step: 30)
            Toggle("Start at login", isOn: Binding(
                get: { model.config.startAtLogin },
                set: { model.setLogin($0) }
            ))
            Toggle("Prevent idle sleep", isOn: Binding(
                get: { model.config.preventIdleSleep },
                set: { model.setSleep($0) }
            ))
        }
    }

    private var secrets: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Keys stay in the Keychain").font(.subheadline.weight(.semibold))
            Text("Nothing here is sent to the phone.")
                .font(.caption)
                .foregroundStyle(.secondary)
            secret("OpenRouter API key", KeychainStore.openRouter)
            secret("OpenAI admin key", KeychainStore.openAI)
            secret("Anthropic admin key", KeychainStore.anthropic)
            secret("xAI management key", KeychainStore.xaiKey)
            secret("xAI team id", KeychainStore.xaiTeam, secure: false)
            secret("Cursor session cookie", KeychainStore.cursor)
            secret("Claude OAuth token override", KeychainStore.claudeOverride)
            TextField("OpenAI monthly budget USD, 0 for none", value: budget(\.openAIMonthlyBudgetUSD), format: .number)
            TextField("Anthropic monthly budget USD, 0 for none", value: budget(\.anthropicMonthlyBudgetUSD), format: .number)
            Text("Leave a budget blank to show spend only. The admin APIs do not report remaining quota.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var pollBinding: Binding<Int> {
        Binding(
            get: { model.config.pollIntervalSeconds },
            set: {
                model.config.pollIntervalSeconds = $0
                model.saveConfig()
            }
        )
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<ProviderToggles, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { model.config.providers[keyPath: key] },
            set: { model.setProvider(key, $0) }
        ))
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func secret(_ title: String, _ account: String, secure: Bool = true) -> some View {
        SecretRow(
            title: title,
            saved: model.hasSecret(account),
            secure: secure,
            onSave: { model.saveSecret($0, account: account) },
            onDelete: { model.deleteSecret(account) }
        )
    }

    private func budget(_ key: WritableKeyPath<MeterConfig, Double?>) -> Binding<Double> {
        Binding(
            get: { model.config[keyPath: key] ?? 0 },
            set: {
                model.config[keyPath: key] = $0 > 0 ? $0 : nil
                model.saveConfig()
            }
        )
    }

    private func creditLine(_ credits: Credits) -> String {
        if let remaining = credits.remainingUsd, let limit = credits.limitUsd {
            return "\(usdString(remaining)) left of \(usdString(limit))"
        }
        if let remaining = credits.remainingUsd { return "\(usdString(remaining)) left" }
        if let spent = credits.spentUsd { return "\(usdString(spent)) spent" }
        return ""
    }
}

private struct SecretRow: View {
    var title: String
    var saved: Bool
    var secure: Bool
    var onSave: (String) -> Void
    var onDelete: () -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                if saved { Text("saved").font(.caption2).foregroundStyle(.secondary) }
            }
            HStack {
                if secure {
                    SecureField(saved ? "Replace" : "Paste", text: $draft)
                } else {
                    TextField(saved ? "Replace" : "Paste", text: $draft)
                }
                Button("Save") {
                    onSave(draft)
                    draft = ""
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if saved {
                    Button("Remove", action: onDelete)
                }
            }
        }
    }
}
