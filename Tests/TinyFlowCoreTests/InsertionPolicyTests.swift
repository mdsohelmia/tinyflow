import Foundation
import Testing
@testable import TinyFlowCore

@Suite struct InsertionPolicyTests {
    private let field = TargetSnapshot(pid: 1, element: "field")

    private func reason(
        trusted: Bool = true, start: TargetSnapshot<String>?, now: TargetSnapshot<String>?, secure: Bool = false
    ) -> HoldReason? {
        InsertionPolicy.holdReason(trusted: trusted, start: start, now: now, secure: secure)
    }

    @Test func sameFieldGoesAhead() {
        #expect(reason(start: field, now: field) == nil)
    }

    @Test func anyDoubtAboutTheTargetHolds() {
        #expect(reason(start: field, now: TargetSnapshot(pid: 2, element: "field")) == .targetChanged)
        #expect(reason(start: field, now: TargetSnapshot(pid: 1, element: "other")) == .targetChanged)
        #expect(reason(start: nil, now: field) == .targetChanged)
        #expect(reason(start: field, now: nil) == .targetChanged)
        #expect(reason(start: nil, now: nil) == .targetChanged)
        let unknown = TargetSnapshot<String>(pid: 1, element: nil)
        #expect(reason(start: unknown, now: unknown) == .targetChanged)
    }

    @Test func permissionIsReportedFirstThenPasswordFields() {
        #expect(reason(trusted: false, start: nil, now: nil, secure: true) == .noAccessibility)
        #expect(reason(start: field, now: field, secure: true) == .secureField)
    }

    @Test func rangesCountUTF16Units() {
        let range = InsertionPolicy.expectedRange(selectionStart: 4, text: "ক্ষমা 👍")
        #expect(range == NSRange(location: 4, length: 8))
    }

    @Test func confirmsOnlyMatchingText() {
        #expect(InsertionPolicy.confirm(expected: "আমি", readBack: "আমি") == .inserted)
        // The same letter as one code point and as two.
        #expect(InsertionPolicy.confirm(expected: "\u{09DC}", readBack: "\u{09A1}\u{09BC}") == .inserted)
        #expect(InsertionPolicy.confirm(expected: "আমি", readBack: nil) == .held(.unconfirmed))
        #expect(InsertionPolicy.confirm(expected: "আমি", readBack: "তুমি") == .held(.unconfirmed))
    }
}
