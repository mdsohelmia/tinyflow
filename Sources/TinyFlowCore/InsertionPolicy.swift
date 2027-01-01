import Foundation

/// Where the user was typing at one moment. A nil element means the app did not say.
public struct TargetSnapshot<Element: Equatable>: Equatable {
    public let pid: pid_t
    public let element: Element?

    public init(pid: pid_t, element: Element?) {
        self.pid = pid
        self.element = element
    }
}

extension TargetSnapshot: Sendable where Element: Sendable {}

/// Decides whether finished text may be inserted, and whether an insertion worked.
public enum InsertionPolicy {
    /// Nil means go ahead. Anything unknown counts as a changed target: the same app can hold another window or chat.
    public static func holdReason<Element>(
        trusted: Bool, start: TargetSnapshot<Element>?, now: TargetSnapshot<Element>?, secure: Bool
    ) -> HoldReason? {
        guard trusted else { return .noAccessibility }
        guard !secure else { return .secureField }
        guard let start, let now, start.element != nil, start == now else { return .targetChanged }
        return nil
    }

    /// Where the inserted text should be, in the UTF-16 units Accessibility uses.
    public static func expectedRange(selectionStart: Int, text: String) -> NSRange {
        NSRange(location: selectionStart, length: text.utf16.count)
    }

    /// `==` on strings treats different encodings of the same Bangla letter as equal.
    public static func confirm(expected: String, readBack: String?) -> InsertionResult {
        readBack == expected ? .inserted : .held(.unconfirmed)
    }
}
