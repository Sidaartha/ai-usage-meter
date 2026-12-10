import SwiftUI

@main
struct MacMeterApp: App {
    @StateObject private var model = HelperModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Text(model.menuTitle)
        }
        .menuBarExtraStyle(.window)
    }
}
