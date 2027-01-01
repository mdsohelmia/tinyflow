import SpeechEngine
import SwiftUI
import TinyFlowCore

struct MenuView: View {
    let app: AppDelegate

    private var controller: DictationController { app.controller }

    var body: some View {
        Button(controller.state == .recording ? "Stop Dictation" : "Start Dictation", action: controller.toggle)
            .disabled(controller.state == .finalizing || controller.state == .inserting)
        if app.isShortcutTaken {
            Text("Option+Space is used by another app")
        } else {
            Text("Shortcut: Option+Space")
        }
        Divider()
        Picker("Language", selection: Binding(get: { controller.language }, set: app.select)) {
            ForEach(DictationLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.inline)
        Text("Speech model: \(modelStatus)")
        Divider()
        Button("Copy Last Dictation", action: app.copyLastText).disabled(controller.lastText == nil)
        if controller.heldText != nil {
            Button("Copy Text That Wasn't Inserted", action: app.copyHeldText)
        }
        if app.isAccessibilityTrusted {
            Text("Accessibility: On")
        } else {
            Button("Accessibility: Off. Open Settings…", action: SystemSettings.openAccessibility)
        }
        Divider()
        Button("Quit TinyFlow") { NSApplication.shared.terminate(nil) }
    }

    private var modelStatus: String {
        if !app.isModelInstalled { return "Not downloaded" }
        return controller.isModelLoaded ? "Loaded" : "Ready"
    }
}
