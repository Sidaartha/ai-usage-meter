import SwiftUI
import AIUsageCore

struct PortraitShell: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var browser: MacBrowser
    @Binding var path: [Route]

    var body: some View {
        let palette = Palette.current(night: false)
        NavigationStack(path: $path) {
            ProviderListView(model: model, palette: palette)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .provider(let id):
                        DetailView(model: model, providerID: id, palette: palette)
                    case .settings:
                        SettingsView(model: model, browser: browser)
                    }
                }
        }
        .tint(palette.ink)
    }
}

struct ProviderListView: View {
    @ObservedObject var model: PhoneModel
    var palette: Palette

    var body: some View {
        let rows = model.snapshot.map { SnapshotRows.listRows(snapshot: $0, now: model.now) } ?? []
        let stale = model.snapshot.map {
            Freshness.isStale(updatedAt: $0.updatedAt, now: model.now, after: Freshness.listStale)
        } ?? false
        ZStack {
            palette.cardB.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Usage")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        Text(model.snapshot.map { DeskClock.time($0.updatedAt) } ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.sub)
                    }
                    if stale {
                        Text("Stale · \(model.statusText)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFFA928))
                    }
                    if rows.isEmpty {
                        Text("No readings yet. Pull to refresh once the Mac is paired.")
                            .foregroundStyle(palette.sub)
                            .padding(.top, 24)
                    }
                    ForEach(rows) { row in
                        NavigationLink(value: Route.provider(row.providerID)) {
                            listCard(row)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .refreshable { await model.refresh() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.settings) {
                    Image(systemName: "gearshape")
                }
            }
        }
        .toolbarBackground(palette.cardB, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    private func listCard(_ row: ListRow) -> some View {
        let color = ringColors(percent: row.percent, providerID: row.providerID, palette: palette, thresholds: model.settings.thresholds)[0]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(row.label) · \(row.window)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Spacer()
                if let percent = row.percent {
                    Text("\(percent)%")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(model.settings.thresholds.level(for: percent) == .normal ? palette.ink : color)
                } else if row.error == nil {
                    Text(row.right)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.ink)
                }
            }
            if let percent = row.percent {
                UsageBar(percent: percent, color: color, track: palette.track)
            }
            if row.percent != nil && !row.right.isEmpty {
                Text(row.right)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.sub)
            }
            if let error = row.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.sub)
            }
        }
        .padding(14)
        .background(palette.night ? palette.cardA : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct DetailView: View {
    @ObservedObject var model: PhoneModel
    var providerID: String
    var palette: Palette

    var body: some View {
        let provider = model.snapshot?.providers.first { $0.id == providerID }
        let windowName = model.focusedWindow ?? provider?.primaryWindow()?.name
        let window = provider?.windows?.first { $0.name == windowName } ?? provider?.primaryWindow()
        let series = UsageHistory.series(providerID: providerID, window: window?.name ?? "", samples: model.history)
        let colors = ringColors(percent: window?.usedPct, providerID: providerID, palette: palette, thresholds: model.settings.thresholds)
        ZStack {
            palette.cardB.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    if let provider {
                        Text(provider.label)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(palette.ink)
                        if let window {
                            Text(window.name + " window")
                                .foregroundStyle(palette.sub)
                            ZStack {
                                RingGauge(percent: window.usedPct, lineWidth: 12, colors: colors, track: palette.track)
                                Text("\(window.usedPct)%")
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                    .foregroundStyle(palette.ink)
                            }
                            .frame(width: 160, height: 160)
                            if let resets = window.resetsAt {
                                Text("resets in \(resetCountdown(from: model.now, until: resets))")
                                    .foregroundStyle(palette.sub)
                                if let seconds = PaceEstimate.windowSeconds(named: window.name) {
                                    Text(PaceEstimate.pace(usedPct: window.usedPct, windowSeconds: seconds, resetsAt: resets, now: model.now).rawValue)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.ink)
                                }
                            }
                        } else if let credits = provider.credits {
                            Text(credits.remainingUsd.map { usdString($0) + " left" } ?? credits.spentUsd.map { usdString($0) + " spent" } ?? "No balance")
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(palette.ink)
                        }
                        if provider.unofficial == true {
                            Text("Unofficial source. It can change or stop without notice.")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.sub)
                                .multilineTextAlignment(.center)
                        }
                        if let note = provider.note {
                            Text(note)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.sub)
                                .multilineTextAlignment(.center)
                        }
                        if let error = provider.error {
                            Text(error)
                                .foregroundStyle(Color(hex: 0xFFA928))
                        }
                        sparkline(series: series, color: colors[0])
                        if let windows = provider.windows, windows.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(windows) { item in
                                    HStack {
                                        Text(item.name).foregroundStyle(palette.ink)
                                        Spacer()
                                        Text("\(item.usedPct)%").foregroundStyle(palette.sub)
                                    }
                                }
                            }
                            .padding(14)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    } else {
                        Text("That provider is not in the latest snapshot.")
                            .foregroundStyle(palette.sub)
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle(provider?.label ?? "Detail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(palette.cardB, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    private func sparkline(series: [UsageSample], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Last 7 days")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.ink)
            if series.count < 2 {
                Text("History builds while the app is open and fetching.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.sub)
            } else {
                Sparkline(values: series.map(\.usedPct), color: color)
                    .frame(height: 96)
                    .padding(8)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Sparkline: View {
    var values: [Int]
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(values.max() ?? 1, 1)
            let step = values.count > 1 ? geo.size.width / CGFloat(values.count - 1) : 0
            Path { path in
                for (index, value) in values.enumerated() {
                    let x = CGFloat(index) * step
                    let y = geo.size.height - (CGFloat(value) / CGFloat(maxValue)) * geo.size.height
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: PhoneModel
    @ObservedObject var browser: MacBrowser

    var body: some View {
        let palette = Palette.day
        Form {
            Section("Mac") {
                Text(browser.stateDescription)
                if browser.hosts.isEmpty {
                    Text("None found yet")
                        .foregroundStyle(.secondary)
                }
                ForEach(browser.hosts) { host in
                    Button(host.baseURL) {
                        model.macBase = host.baseURL
                        model.saveConnection()
                    }
                }
                TextField("Mac URL", text: $model.macBase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Pairing key", text: $model.pairingToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save pairing") { model.saveConnection() }
                Text(model.statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Desk mode") {
                Stepper("Refresh every \(model.settings.deskRefreshSeconds) s", value: $model.settings.deskRefreshSeconds, in: 15...120, step: 15)
                Stepper("Night dim from \(model.settings.nightStartHour):00", value: $model.settings.nightStartHour, in: 0...23)
                Stepper("Morning at \(model.settings.nightEndHour):00", value: $model.settings.nightEndHour, in: 0...23)
                Toggle("Preview night appearance", isOn: $model.settings.previewNight)
            }
            Section("Thresholds") {
                Stepper("Warn at \(model.settings.thresholds.warnPercent)%", value: $model.settings.thresholds.warnPercent, in: 1...100)
                Stepper("Alert at \(model.settings.thresholds.alertPercent)%", value: $model.settings.thresholds.alertPercent, in: 1...100)
                Toggle("Notify near limit", isOn: $model.settings.notifyNearLimit)
            }
            Section("Widget storage") {
                Text(UsageStore.appGroupStatus)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.cardB)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    model.saveSettings()
                    model.saveConnection()
                    dismiss()
                }
            }
        }
        .onAppear {
            if model.settings.notifyNearLimit {
                LimitNotifications.requestAccess()
            }
        }
        .onDisappear { model.saveSettings(); model.saveConnection() }
        .onChange(of: model.settings.notifyNearLimit) { _, enabled in
            if enabled { LimitNotifications.requestAccess() }
        }
    }
}
