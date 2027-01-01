import AppKit
import ApplicationServices
import Carbon.HIToolbox
import TinyFlowCore

/// Inserts text into the focused field of another app through Accessibility.
@MainActor final class AccessibilityInserter: TextInserting {
    private var target: Task<TargetSnapshot<AXElement>?, Never>?

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system's request, which links to System Settings.
    static func promptForTrust() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 does not accept as a global variable.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func rememberTarget() {
        let pid = Self.frontmostApp
        target = Task.detached(priority: .userInitiated) { Self.snapshot(of: pid) }
    }

    func insert(_ text: String) async -> InsertionResult {
        let start = await target?.value
        let pid = Self.frontmostApp
        return await Task.detached(priority: .userInitiated) {
            let now = Self.snapshot(of: pid)
            let secure = IsSecureEventInputEnabled() || now?.element?.isSecureField == true
            if let reason = InsertionPolicy.holdReason(
                trusted: AXIsProcessTrusted(), start: start, now: now, secure: secure)
            {
                return .held(reason)
            }
            guard let element = now?.element else { return .held(.targetChanged) }
            return await element.replaceSelection(with: text)
        }.value
    }

    /// Nil when TinyFlow itself is in front.
    private static var frontmostApp: pid_t? {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return pid == ProcessInfo.processInfo.processIdentifier ? nil : pid
    }

    private nonisolated static func snapshot(of pid: pid_t?) -> TargetSnapshot<AXElement>? {
        guard let pid else { return nil }
        return TargetSnapshot(pid: pid, element: AXElement.focused(in: pid))
    }
}

/// An element of another app. Calls can block for up to the timeout, so they stay off the main thread.
private struct AXElement: Equatable, @unchecked Sendable {
    private let element: AXUIElement

    private init(_ element: AXUIElement) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, 1)
    }

    static func == (left: AXElement, right: AXElement) -> Bool { CFEqual(left.element, right.element) }

    static func focused(in pid: pid_t) -> AXElement? {
        let app = AXElement(AXUIElementCreateApplication(pid))
        guard let value = app.value(of: kAXFocusedUIElementAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return AXElement(value as! AXUIElement)
    }

    var isSecureField: Bool { value(of: kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole }

    func replaceSelection(with text: String) async -> InsertionResult {
        var settable = DarwinBoolean(false)
        let attribute = kAXSelectedTextAttribute as CFString
        guard AXUIElementIsAttributeSettable(element, attribute, &settable) == .success, settable.boolValue,
            let selection = selectedRange
        else { return .held(.unsupported) }

        switch AXUIElementSetAttributeValue(element, attribute, text as CFString) {
        case .success: break
        // The app did not answer in time. It may still insert the text.
        case .cannotComplete: return .held(.unconfirmed)
        default: return .held(.unsupported)
        }

        let range = InsertionPolicy.expectedRange(selectionStart: selection.location, text: text)
        // Some apps apply the change a moment after answering.
        for _ in 0..<5 {
            if InsertionPolicy.confirm(expected: text, readBack: string(in: range)) == .inserted { return .inserted }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return .held(.unconfirmed)
    }

    private var selectedRange: CFRange? {
        guard let value = value(of: kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    private func string(in range: NSRange) -> String? {
        var range = CFRange(location: range.location, length: range.length)
        var result: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
            AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &result) == .success
        else { return nil }
        return result as? String
    }

    private func value(of attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}
