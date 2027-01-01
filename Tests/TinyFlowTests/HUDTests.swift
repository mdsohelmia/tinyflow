import AppKit
import SwiftUI
import Testing
import TinyFlowCore
@testable import TinyFlow

@MainActor @Suite struct HUDTests {
    @Test func panelNeverTakesTheKeyboard() {
        let panel = HUDPanel(content: EmptyView())
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
    }

    @Test func downloadButtonNamesLanguageAndSize() {
        #expect(HUDText.download(.banglaMixed, bytes: 37_771_243) == "Download Bangla / mixed model (38 MB)")
    }

    @Test func unconfirmedInsertionWarnsAboutPastingTwice() {
        #expect(HUDText.message(HoldReason.unconfirmed) == "The text may already have been inserted. Check before pasting.")
    }
}
