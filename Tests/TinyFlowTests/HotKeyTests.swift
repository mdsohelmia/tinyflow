import Carbon.HIToolbox
import Testing
@testable import TinyFlow

@MainActor @Suite struct HotKeyTests {
    @Test func canBeReleasedAndTakenAgain() throws {
        // A combination nobody uses.
        let modifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)
        let first = try #require(HotKey(keyCode: UInt32(kVK_F19), modifiers: modifiers) {})
        first.unregister()
        let second = try #require(HotKey(keyCode: UInt32(kVK_F19), modifiers: modifiers) {})
        second.unregister()
    }
}
