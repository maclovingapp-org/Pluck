import AppKit
import SwiftUI

/// A borderless, non-activating, transient panel. It floats above the source app
/// without taking activation, never enters the window cycle or Mission Control, and
/// only becomes key when Pluck was invoked for keyboard control.
final class QuickStripPanel: NSPanel {
    /// Set only for keyboard-control mode.
    var allowsKeyboardFocus = false
    /// Receives key-down events before SwiftUI. Returns `true` when handled.
    var keyHandler: ((NSEvent) -> Bool)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        setAccessibilityRole(.popover)
        setAccessibilityLabel("Pluck")
    }

    override var canBecomeKey: Bool { allowsKeyboardFocus }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, allowsKeyboardFocus, let keyHandler, keyHandler(event) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        if let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ) {
            _ = keyHandler?(event)
        }
    }
}

/// Hosts the SwiftUI strip. Accepts the first click so actions work even though the
/// panel is never key in pointer mode.
final class QuickStripHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}
