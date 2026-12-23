import Foundation

/// How the user is operating the strip.
enum QuickStripMode: Sendable, Equatable {
    case pointer
    case keyboard
}

/// Every state the Quick Strip can be in. Modelled explicitly instead of loose flags so
/// that delayed callbacks cannot resurrect a strip for a selection that is gone.
enum QuickStripState: Sendable, Equatable {
    case hidden
    case awaitingStableSelection(generation: UInt64)
    case presenting(generation: UInt64, mode: QuickStripMode)
    case visiblePointerMode
    case visibleKeyboardMode
    case expandedShelf(mode: QuickStripMode)
    case executingAction(mode: QuickStripMode)
    case showingResult(mode: QuickStripMode)
    case dismissing
    case suspended
    case permissionBlocked

    var isOnScreen: Bool {
        switch self {
        case .presenting, .visiblePointerMode, .visibleKeyboardMode, .expandedShelf, .executingAction, .showingResult:
            true
        case .hidden, .awaitingStableSelection, .dismissing, .suspended, .permissionBlocked:
            false
        }
    }

    var mode: QuickStripMode? {
        switch self {
        case .presenting(_, let mode), .expandedShelf(let mode), .executingAction(let mode), .showingResult(let mode):
            mode
        case .visiblePointerMode:
            .pointer
        case .visibleKeyboardMode:
            .keyboard
        default:
            nil
        }
    }

    var isShelfExpanded: Bool {
        if case .expandedShelf = self { return true }
        return false
    }
}

/// Why the strip is going away. Used for state rules and redacted diagnostics.
enum DismissReason: String, Sendable, Equatable {
    case selectionCleared
    case selectionChanged
    case focusChanged
    case applicationChanged
    case clickOutside
    case scroll
    case escape
    case typing
    case pointerAway
    case targetDisappeared
    case anchorInvalidated
    case actionCompleted
    case resultExpired
    case superseded
    case disabled
    case screenLocked
}

/// Inputs to the state machine.
enum QuickStripEvent: Sendable, Equatable {
    case selectionStarted(generation: UInt64)
    case selectionReady(generation: UInt64, mode: QuickStripMode)
    case selectionUnavailable(generation: UInt64)
    case presentationFinished
    case switchToKeyboard
    case expandShelf
    case collapseShelf
    case actionStarted
    case actionFinished(showsResult: Bool)
    case dismissRequested(DismissReason)
    case dismissalFinished
    case suspend
    case resume
    case permissionRevoked
    case permissionGranted
}
