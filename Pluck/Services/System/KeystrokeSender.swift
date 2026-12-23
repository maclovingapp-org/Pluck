import AppKit
import Carbon.HIToolbox

/// Standard editing commands Pluck may send to the frontmost application.
enum StandardEditCommand: Sendable {
    case copy
    case cut
    case paste
    case deleteBackward

    var character: Character? {
        switch self {
        case .copy: "c"
        case .cut: "x"
        case .paste: "v"
        case .deleteBackward: nil
        }
    }
}

@MainActor
protocol KeystrokeSending: AnyObject {
    /// Sends a command to the frontmost app. Waits for physical modifier keys to be
    /// released first so the user’s held shortcut keys cannot combine with it.
    func send(_ command: StandardEditCommand) async
}

/// Posts synthetic key events with public Core Graphics APIs. Requires Accessibility.
/// Marker stored in synthetic events so Pluck’s own monitors can ignore them.
enum SyntheticEventMarker {
    static let value: Int64 = 0x504C_434B
}

@MainActor
final class SystemKeystrokeSender: KeystrokeSending {
    private let resolver: KeyCodeResolver

    init(resolver: KeyCodeResolver) {
        self.resolver = resolver
    }

    func send(_ command: StandardEditCommand) async {
        await waitForModifierRelease()
        let keyCode: CGKeyCode
        var flags: CGEventFlags = []
        if let character = command.character {
            keyCode = resolver.keyCode(for: character)
            flags = .maskCommand
        } else {
            keyCode = CGKeyCode(kVK_Delete)
        }
        Log.actions.debug("Sending \(String(describing: command), privacy: .public) as key code \(keyCode, privacy: .public)")
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            Log.actions.error("Could not create synthetic key events")
            return
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: SyntheticEventMarker.value)
        up.setIntegerValueField(.eventSourceUserData, value: SyntheticEventMarker.value)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func waitForModifierRelease(timeout: Duration = .milliseconds(800)) async {
        let relevant: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        var waited: Duration = .zero
        while !CGEventSource.flagsState(.combinedSessionState).intersection(relevant).isEmpty, waited < timeout {
            try? await Task.sleep(for: .milliseconds(15))
            waited += .milliseconds(15)
        }
    }
}
