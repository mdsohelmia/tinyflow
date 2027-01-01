import AppKit
import SwiftUI

/// Floats above other windows without ever taking the keyboard focus from them.
final class HUDPanel: NSPanel {
    private static let size = NSSize(width: 500, height: 240)

    init(content: some View) {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // The content sits at the bottom. The clear area above it lets clicks through.
        contentView = FirstClickHostingView(rootView: content.frame(maxHeight: .infinity, alignment: .bottom))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Near the bottom centre of the screen the pointer is on.
    func show() {
        if !isVisible, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? .main {
            let area = screen.visibleFrame
            setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.minY + 40))
        }
        orderFrontRegardless()
    }
}

/// Buttons work on the first click, although the panel is never the active window.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
