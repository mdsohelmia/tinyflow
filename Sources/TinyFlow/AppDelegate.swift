import AVFoundation
import AppKit
import Carbon.HIToolbox
import Observation
import SpeechEngine
import TinyFlowCore
import os

@MainActor @Observable final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var isModelInstalled = false
    private(set) var isAccessibilityTrusted = AccessibilityInserter.isTrusted
    private(set) var isShortcutTaken = false
    let controller: DictationController

    @ObservationIgnored private let models = ModelStore()
    @ObservationIgnored private var panel: HUDPanel?
    @ObservationIgnored private var shortcut: HotKey?
    @ObservationIgnored private var escape: HotKey?
    @ObservationIgnored private var askedForAccessibility = false
    @ObservationIgnored private var menuObserver: (any NSObjectProtocol)?

    private static let languageKey = "language"
    private static let signposter = OSSignposter(subsystem: "dev.tinyflow.TinyFlow", category: "dictation")

    override init() {
        controller = DictationController(
            recognizer: TinyASREngine(), capture: MicrophoneCapture(), inserter: AccessibilityInserter(), models: models)
        super.init()
        if let saved = UserDefaults.standard.string(forKey: Self.languageKey).flatMap(DictationLanguage.init) {
            controller.language = saved
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = HUDPanel(content: HUDView(controller: controller, copy: { [weak self] in self?.copyHeldText() }))
        shortcut = HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in
            self?.shortcutPressed()
        }
        isShortcutTaken = shortcut == nil
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
        followState()
    }

    // MARK: Actions

    func select(_ language: DictationLanguage) {
        controller.language = language
        UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey)
        refreshStatus()
    }

    func copyLastText() {
        if let text = controller.lastText { copy(text) }
    }

    func copyHeldText() {
        guard let text = controller.heldText, copy(text) else { return }
        controller.discardHeldText()
        if case .holding = controller.state { controller.close() }
    }

    @discardableResult private func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    private func shortcutPressed() {
        let interval = Self.signposter.beginInterval("shortcutToHUD")
        controller.toggle()
        // Shown right away rather than on the next pass of the observation loop.
        updateWindows()
        Self.signposter.endInterval("shortcutToHUD", interval)
    }

    // MARK: Following the controller

    private func followState() {
        withObservationTracking {
            _ = controller.state
        } onChange: { [weak self] in
            Task { @MainActor in self?.followState() }
        }
        updateWindows()
        askForAccessibilityOnce()
        refreshStatus()
    }

    private func updateWindows() {
        if controller.state == .idle { panel?.orderOut(nil) } else { panel?.show() }

        let canCancel = controller.state == .recording || controller.state == .finalizing
        if canCancel, escape == nil {
            escape = HotKey(keyCode: UInt32(kVK_Escape), modifiers: 0) { [weak self] in self?.controller.cancel() }
        } else if !canCancel {
            escape?.unregister()
            escape = nil
        }
    }

    private func askForAccessibilityOnce() {
        guard controller.state == .recording, !askedForAccessibility, !AccessibilityInserter.isTrusted,
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        else { return }
        askedForAccessibility = true
        AccessibilityInserter.promptForTrust()
    }

    private func refreshStatus() {
        isAccessibilityTrusted = AccessibilityInserter.isTrusted
        Task { isModelInstalled = await models.files(for: controller.language) != nil }
    }
}
