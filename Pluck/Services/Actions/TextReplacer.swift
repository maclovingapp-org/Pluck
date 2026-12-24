import Foundation

/// Applies replacement text to the selection that produced a snapshot.
///
/// Strategy, in order:
/// 1. Local targets (Pluck's own practice field) are edited directly.
/// 2. If the element allows it, the selected-text Accessibility attribute is set and
///    read back to confirm.
/// 3. Otherwise a race-safe clipboard transaction performs a synthetic Paste after the
///    source app is confirmed frontmost, then restores the user's clipboard.
@MainActor
final class TextReplacer {
    enum Result: Equatable {
        case replaced(method: Method)
        case targetChanged
        case unsupported
        /// Replacing needs the clipboard, which holds more than Pluck can restore.
        case clipboardTooLarge
    }

    enum Method: String, Equatable {
        case local
        case accessibility
        case paste
        case keystroke
    }

    private let accessibility: AccessibilityService
    private let pasteboard: any PasteboardClient
    private let keystrokes: any KeystrokeSending
    private let localTargets: LocalTextTargetRegistry
    var onClipboardTransaction: ((PasteboardTransaction.Result) -> Void)?

    init(accessibility: AccessibilityService, pasteboard: any PasteboardClient, keystrokes: any KeystrokeSending, localTargets: LocalTextTargetRegistry) {
        self.accessibility = accessibility
        self.pasteboard = pasteboard
        self.keystrokes = keystrokes
        self.localTargets = localTargets
    }

    func replace(_ snapshot: SelectionSnapshot, with replacement: String, prepareTarget: () async -> Bool) async -> Result {
        switch snapshot.origin {
        case .preview, .clipboardFallback:
            return .unsupported
        case .local(let id):
            guard let target = localTargets.target(for: id), let current = target.currentSelection,
                  current.text == snapshot.text, let range = snapshot.range ?? Optional(current.range) else {
                return .targetChanged
            }
            return target.replaceSelection(range: range, with: replacement) ? .replaced(method: .local) : .targetChanged
        case .accessibility:
            break
        }
        guard snapshot.isEditable, let token = snapshot.elementToken else { return .unsupported }

        let verification = await accessibility.verifySelection(token: token, range: snapshot.range, text: snapshot.text)
        Log.actions.debug("Target verification: \(String(describing: verification), privacy: .public)")
        switch verification {
        case .matches: break
        case .changed, .unavailable: return .targetChanged
        }

        if snapshot.canSetSelectedText {
            let result = await accessibility.replaceSelectedText(
                token: token,
                originalRange: snapshot.range,
                originalText: snapshot.text,
                with: replacement
            )
            Log.actions.debug("Direct replacement result: \(String(describing: result), privacy: .public)")
            switch result {
            case .applied, .appliedUnverified:
                return .replaced(method: .accessibility)
            case .targetChanged:
                return .targetChanged
            case .notApplied, .notSettable, .failed:
                Log.actions.info("Direct replacement unavailable; using paste fallback")
            }
        }

        guard await prepareTarget() else { return .targetChanged }
        Log.actions.debug("Replacing through \(replacement.isEmpty ? "Delete key" : "clipboard paste", privacy: .public)")
        if replacement.isEmpty {
            await keystrokes.send(.deleteBackward)
            return .replaced(method: .keystroke)
        }
        let transaction = PasteboardTransaction(pasteboard: pasteboard)
        let outcome = await transaction.perform(temporaryText: replacement) { [keystrokes] in
            await keystrokes.send(.paste)
        }
        onClipboardTransaction?(outcome)
        return outcome == .clipboardTooLarge ? .clipboardTooLarge : .replaced(method: .paste)
    }
}
