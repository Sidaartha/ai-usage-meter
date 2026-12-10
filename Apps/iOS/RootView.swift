import SwiftUI
import AIUsageCore

enum Route: Hashable {
    case provider(String)
    case settings
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = PhoneModel()
    @StateObject private var browser = MacBrowser()
    @State private var path: [Route] = []
    @State private var showSettings = false
    @State private var landscape = false
    @State private var dayBrightness: CGFloat = 0.6
    @State private var nightApplied = false

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height + 40
            Group {
                if isLandscape {
                    DeskScreen(
                        snapshot: model.snapshot,
                        now: model.now,
                        night: nightNow,
                        online: model.online,
                        statusText: model.statusText,
                        settings: model.settings,
                        onSettings: { showSettings = true }
                    )
                } else {
                    PortraitShell(model: model, browser: browser, path: $path)
                }
            }
            .onChange(of: isLandscape) { _, value in
                landscape = value
                if value {
                    applyDeskChrome()
                } else {
                    restoreDisplay()
                }
            }
            .onAppear {
                landscape = isLandscape
                if isLandscape { applyDeskChrome() }
            }
        }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(landscape ? .hidden : .automatic)
        .statusBarHidden(landscape)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView(model: model, browser: browser)
            }
        }
        .onAppear {
            model.load()
            browser.start()
        }
        .onChange(of: browser.hosts) { _, hosts in
            model.noteDiscovered(hosts)
        }
        .onChange(of: model.focusedProvider) { _, provider in
            guard let provider else { return }
            path = [.provider(provider)]
            model.focusedProvider = nil
        }
        .onOpenURL { model.open(url: $0) }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                restoreDisplay()
            } else if landscape {
                applyDeskChrome()
            }
        }
        .task(id: "\(scenePhase)-\(model.settings.deskRefreshSeconds)") {
            guard scenePhase == .active else { return }
            await model.refresh()
            while !Task.isCancelled {
                let seconds = UInt64(model.settings.normalized().deskRefreshSeconds)
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                if Task.isCancelled { return }
                await model.refresh()
            }
        }
        .task {
            while !Task.isCancelled {
                model.now = Date()
                applyDeskChrome()
                let second = Calendar.current.component(.second, from: Date())
                let wait = UInt64(max(1, 60 - second))
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
    }

    private var nightNow: Bool {
        if model.settings.previewNight { return true }
        let hour = Calendar.current.component(.hour, from: model.now)
        return NightWindow.isNight(hour: hour, start: model.settings.nightStartHour, end: model.settings.nightEndHour)
    }

    private func applyDeskChrome() {
        guard landscape, scenePhase == .active else { return }
        DeskDisplay.setIdleTimerDisabled(true)
        let night = NightWindow.isNight(
            hour: Calendar.current.component(.hour, from: Date()),
            start: model.settings.nightStartHour,
            end: model.settings.nightEndHour
        )
        if night && !nightApplied {
            dayBrightness = DeskDisplay.brightness
            DeskDisplay.brightness = 0.15
            nightApplied = true
        } else if !night && nightApplied {
            DeskDisplay.brightness = dayBrightness
            nightApplied = false
        }
    }

    private func restoreDisplay() {
        DeskDisplay.setIdleTimerDisabled(false)
        if nightApplied {
            DeskDisplay.brightness = dayBrightness
            nightApplied = false
        }
    }
}
