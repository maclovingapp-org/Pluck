import Testing
@testable import Pluck

@Suite("Quick Strip state machine")
struct QuickStripStateMachineTests {
    @Test func pointerSelectionLifecycle() {
        var machine = QuickStripStateMachine()
        let changed1 = machine.handle(.selectionStarted(generation: 1))
        #expect(changed1)
        #expect(machine.state == .awaitingStableSelection(generation: 1))
        let changed2 = machine.handle(.selectionReady(generation: 1, mode: .pointer))
        #expect(changed2)
        #expect(machine.state == .presenting(generation: 1, mode: .pointer))
        machine.handle(.presentationFinished)
        #expect(machine.state == .visiblePointerMode)
        machine.handle(.dismissRequested(.clickOutside))
        #expect(machine.state == .dismissing)
        machine.handle(.dismissalFinished)
        #expect(machine.state == .hidden)
    }

    @Test func staleGenerationsCannotReopenTheStrip() {
        var machine = QuickStripStateMachine()
        machine.handle(.selectionStarted(generation: 1))
        machine.handle(.selectionStarted(generation: 2))
        let changed3 = machine.handle(.selectionReady(generation: 1, mode: .pointer))
        #expect(!changed3)
        #expect(machine.state == .awaitingStableSelection(generation: 2))
        let changed4 = machine.handle(.selectionUnavailable(generation: 1))
        #expect(!changed4)
        let changed5 = machine.handle(.selectionUnavailable(generation: 2))
        #expect(changed5)
        #expect(machine.state == .hidden)
        // A late result for generation 2 arriving after a newer generation 3 was presented.
        machine.handle(.selectionReady(generation: 3, mode: .pointer))
        let changed6 = machine.handle(.selectionReady(generation: 2, mode: .pointer))
        #expect(!changed6)
        #expect(machine.state == .presenting(generation: 3, mode: .pointer))
    }

    @Test func actionsAreProtectedFromDismissalWhileRunning() {
        var machine = QuickStripStateMachine(state: .visiblePointerMode)
        machine.handle(.actionStarted)
        #expect(machine.state == .executingAction(mode: .pointer))
        let changed7 = machine.handle(.dismissRequested(.clickOutside))
        #expect(!changed7)
        let changed8 = machine.handle(.dismissRequested(.selectionCleared))
        #expect(!changed8)
        let changed9 = machine.handle(.selectionStarted(generation: 9))
        #expect(!changed9)
        machine.handle(.actionFinished(showsResult: true))
        #expect(machine.state == .showingResult(mode: .pointer))
        // Our own replacement changes the selection; the result stays.
        let changed10 = machine.handle(.dismissRequested(.selectionCleared))
        #expect(!changed10)
        let changed11 = machine.handle(.dismissRequested(.clickOutside))
        #expect(changed11)
        #expect(machine.state == .dismissing)
    }

    @Test func screenLockInterruptsEvenARunningAction() {
        var machine = QuickStripStateMachine(state: .executingAction(mode: .pointer))
        let changed12 = machine.handle(.dismissRequested(.screenLocked))
        #expect(changed12)
        #expect(machine.state == .dismissing)
    }

    @Test func keyboardModeIgnoresTypingAndPointerDrift() {
        var machine = QuickStripStateMachine()
        machine.handle(.selectionReady(generation: 1, mode: .keyboard))
        machine.handle(.presentationFinished)
        #expect(machine.state == .visibleKeyboardMode)
        let changed13 = machine.handle(.dismissRequested(.typing))
        #expect(!changed13)
        let changed14 = machine.handle(.dismissRequested(.pointerAway))
        #expect(!changed14)
        let changed15 = machine.handle(.dismissRequested(.escape))
        #expect(changed15)
    }

    @Test func pointerModeDismissesOnTypingAndScrolling() {
        var machine = QuickStripStateMachine(state: .visiblePointerMode)
        let changed16 = machine.handle(.dismissRequested(.typing))
        #expect(changed16)
        machine = QuickStripStateMachine(state: .visiblePointerMode)
        let changed17 = machine.handle(.dismissRequested(.scroll))
        #expect(changed17)
        machine = QuickStripStateMachine(state: .visiblePointerMode)
        let changed18 = machine.handle(.dismissRequested(.pointerAway))
        #expect(changed18)
    }

    @Test func shelfExpansionAndSwitchingToKeyboard() {
        var machine = QuickStripStateMachine(state: .visiblePointerMode)
        machine.handle(.expandShelf)
        #expect(machine.state == .expandedShelf(mode: .pointer))
        machine.handle(.switchToKeyboard)
        #expect(machine.state == .expandedShelf(mode: .keyboard))
        machine.handle(.collapseShelf)
        #expect(machine.state == .visibleKeyboardMode)
        machine.handle(.expandShelf)
        machine.handle(.actionStarted)
        #expect(machine.state == .executingAction(mode: .keyboard))
        machine.handle(.actionFinished(showsResult: false))
        #expect(machine.state == .dismissing)
    }

    @Test func suspensionAndPermissionGates() {
        var machine = QuickStripStateMachine(state: .visiblePointerMode)
        machine.handle(.permissionRevoked)
        #expect(machine.state == .permissionBlocked)
        let changed19 = machine.handle(.selectionReady(generation: 5, mode: .pointer))
        #expect(!changed19)
        let changed20 = machine.handle(.resume)
        #expect(!changed20)
        machine.handle(.permissionGranted)
        #expect(machine.state == .hidden)
        machine.handle(.suspend)
        #expect(machine.state == .suspended)
        let changed21 = machine.handle(.selectionStarted(generation: 6))
        #expect(!changed21)
        machine.handle(.resume)
        #expect(machine.state == .hidden)
    }

    @Test func dismissingWhileAwaitingReturnsToHidden() {
        var machine = QuickStripStateMachine()
        machine.handle(.selectionStarted(generation: 1))
        machine.handle(.dismissRequested(.applicationChanged))
        #expect(machine.state == .hidden)
        let changed22 = machine.handle(.dismissRequested(.escape))
        #expect(!changed22)
    }
}

@Suite("Selection generations")
struct SelectionGenerationGateTests {
    @Test func advancingInvalidatesEarlierWork() {
        var gate = SelectionGenerationGate()
        let first = gate.advance()
        #expect(gate.isCurrent(first))
        let second = gate.advance()
        #expect(!gate.isCurrent(first))
        #expect(gate.isCurrent(second))
        #expect(second > first)
    }
}
