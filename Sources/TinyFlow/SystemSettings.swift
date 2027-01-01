import AppKit

enum SystemSettings {
    static func openAccessibility() { open("Privacy_Accessibility") }
    static func openMicrophone() { open("Privacy_Microphone") }

    private static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
