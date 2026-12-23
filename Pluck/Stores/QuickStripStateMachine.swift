import Foundation

/// Pure transition logic for the Quick Strip. The coordinator feeds events in and reacts
/// to the resulting state; nothing here touches AppKit, so every rule is unit-tested.
struct QuickStripStateMachine: Sendable {
    private(set) var state: QuickStripState = .hidden
    /// Highest selection generation seen. Older generations are stale by definition.
    private(set) var latestGeneration: UInt64 = 0

    init(state: QuickStripState = .hidden) {
        self.state = state
    }

    /// Applies an event. Returns `true` when the state changed.
    @discardableResult
    mutating func handle(_ event: QuickStripEvent) -> Bool {
        switch event {
        case .selectionStarted(let generation), .selectionReady(let generation, _):
            if generation < latestGeneration { return false }
        default:
            break
        }
        guard let next = nextState(for: event) else { return false }
        switch event {
        case .selectionStarted(let generation), .selectionReady(let generation, _):
            latestGeneration = max(latestGeneration, generation)
        default:
            break
        }
        let changed = next != state
        state = next
        return changed
    }

    // swiftlint:disable:next cyclomatic_complexity
    func nextState(for event: QuickStripEvent) -> QuickStripState? {
        // Permission and suspension gate everything else.
        switch (state, event) {
        case (.permissionBlocked, .permissionGranted):
            return .hidden
        case (.permissionBlocked, _):
            return nil
        case (_, .permissionRevoked):
            return .permissionBlocked
        case (.suspended, .resume):
            return .hidden
        case (.suspended, _):
            return nil
        case (_, .suspend):
            return .suspended
        case (_, .resume), (_, .permissionGranted):
            return nil
        default:
            break
        }

        switch event {
        case .selectionStarted(let generation):
            if case .executingAction = state { return nil }
            return .awaitingStableSelection(generation: generation)

        case .selectionReady(let generation, let mode):
            switch state {
            case .awaitingStableSelection(let awaited):
                return generation >= awaited ? .presenting(generation: generation, mode: mode) : nil
            case .executingAction:
                return nil
            default:
                return .presenting(generation: generation, mode: mode)
            }

        case .selectionUnavailable(let generation):
            if case .awaitingStableSelection(let awaited) = state, awaited == generation {
                return .hidden
            }
            return nil

        case .presentationFinished:
            if case .presenting(_, let mode) = state {
                return mode == .keyboard ? .visibleKeyboardMode : .visiblePointerMode
            }
            return nil

        case .switchToKeyboard:
            switch state {
            case .visiblePointerMode: return .visibleKeyboardMode
            case .expandedShelf(.pointer): return .expandedShelf(mode: .keyboard)
            case .showingResult(.pointer): return .showingResult(mode: .keyboard)
            case .presenting(let generation, .pointer): return .presenting(generation: generation, mode: .keyboard)
            default: return nil
            }

        case .expandShelf:
            switch state {
            case .visiblePointerMode: return .expandedShelf(mode: .pointer)
            case .visibleKeyboardMode: return .expandedShelf(mode: .keyboard)
            default: return nil
            }

        case .collapseShelf:
            if case .expandedShelf(let mode) = state {
                return mode == .keyboard ? .visibleKeyboardMode : .visiblePointerMode
            }
            return nil

        case .actionStarted:
            switch state {
            case .visiblePointerMode: return .executingAction(mode: .pointer)
            case .visibleKeyboardMode: return .executingAction(mode: .keyboard)
            case .expandedShelf(let mode), .showingResult(let mode): return .executingAction(mode: mode)
            default: return nil
            }

        case .actionFinished(let showsResult):
            if case .executingAction(let mode) = state {
                return showsResult ? .showingResult(mode: mode) : .dismissing
            }
            return nil

        case .dismissRequested(let reason):
            return stateAfterDismissRequest(reason)

        case .dismissalFinished:
            return state == .dismissing ? .hidden : nil

        case .suspend, .resume, .permissionGranted, .permissionRevoked:
            return nil
        }
    }

    private func stateAfterDismissRequest(_ reason: DismissReason) -> QuickStripState? {
        switch state {
        case .hidden, .dismissing, .suspended, .permissionBlocked:
            return nil
        case .awaitingStableSelection:
            return .hidden
        case .executingAction:
            // Short local work finishes before the strip reacts, except when the
            // environment itself makes continuing unsafe.
            switch reason {
            case .screenLocked, .disabled, .targetDisappeared: return .dismissing
            default: return nil
            }
        case .showingResult(let mode):
            // Our own replacement changes the selection; that must not hide the result.
            if reason == .selectionCleared || reason == .selectionChanged { return nil }
            if mode == .keyboard, reason == .typing || reason == .pointerAway { return nil }
            return .dismissing
        case .presenting(_, let mode), .expandedShelf(let mode):
            return isProtected(reason, in: mode) ? nil : .dismissing
        case .visiblePointerMode:
            return isProtected(reason, in: .pointer) ? nil : .dismissing
        case .visibleKeyboardMode:
            return isProtected(reason, in: .keyboard) ? nil : .dismissing
        }
    }

    /// Keyboard navigation owns input, so typing and pointer drift do not dismiss it.
    private func isProtected(_ reason: DismissReason, in mode: QuickStripMode) -> Bool {
        guard mode == .keyboard else { return false }
        switch reason {
        case .typing, .pointerAway, .selectionChanged: return true
        default: return false
        }
    }
}
