import SwiftUI

@main struct TinyFlowApp: App {
    @NSApplicationDelegateAdaptor private var app: AppDelegate

    var body: some Scene {
        MenuBarExtra("TinyFlow", systemImage: app.controller.state.isBusy ? "waveform.circle.fill" : "waveform.and.mic") {
            MenuView(app: app)
        }
    }
}
