import CoreGraphics
import Observation

/// Something in the strip that can be highlighted with the keyboard.
enum QuickStripHighlight: Hashable, Sendable {
    case suggestion(Int)
    case strip(Int)
    case overflow
    case shelf(Int)
    case followUp(Int)
}

/// What produced a rewrite.
enum WritingEngine: Equatable {
    case appleIntelligence
    /// Harper, the offline grammar checker.
    case grammarChecker

    var label: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .grammarChecker: "Grammar check"
        }
    }

    var symbol: String {
        switch self {
        case .appleIntelligence: "apple.intelligence"
        case .grammarChecker: "checkmark.circle"
        }
    }
}

/// The preview card under the strip.
struct RewritePreview: Equatable {
    var task: WritingTask
    var engine: WritingEngine = .appleIntelligence
    var original: String
    var output = ""
    var isStreaming = true
    var error: String?
    /// Replace is offered only when the selection can be edited.
    var canReplace: Bool
    /// The custom-instruction field is showing and nothing has run yet.
    var isComposingInstruction = false
    var segments: [TextDiff.Segment] = []
    var changeCount = 0

    var isFinished: Bool { !isStreaming && error == nil && !isComposingInstruction }
    var hasChanges: Bool { isFinished && output.trimmingCharacters(in: .whitespacesAndNewlines) != original.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A proofread that finished in the background (Automatic mode), offered as a chip.
struct ProofreadOffer: Equatable {
    var output: String
    var changeCount: Int
    var engine: WritingEngine = .appleIntelligence

    var label: String { changeCount == 1 ? "Fix 1 issue" : "Fix \(changeCount) issues" }
}

/// User intents raised by the Quick Strip views.
@MainActor
protocol QuickStripIntents: AnyObject {
    func perform(_ action: ResolvedAction)
    func applySuggestion(_ word: String)
    func toggleShelf()
    func runFollowUp(_ followUp: FollowUp)
    func confirmPendingAction()
    func cancelPendingAction()
    func pointerHovered(_ highlight: QuickStripHighlight?)
    func switchWritingTask(_ task: WritingTask)
    func submitInstruction()
    func openProofreadOffer()
}

/// Presentation state for the floating strip. Owned by the coordinator, rendered by
/// SwiftUI. Contains no selection text beyond what is needed for display.
@MainActor
@Observable
final class QuickStripModel {
    var actions: ResolvedActions = .empty
    var state: QuickStripState = .hidden
    var edge: QuickStripPlacement.Edge = .above
    var metrics: QuickStripMetrics = .standard
    var accent: AccentChoice = .system
    var reducesMotion = false

    /// Size of the whole panel content, including transparent margins.
    var panelSize: CGSize = .zero
    /// Horizontal offset of the strip row inside the canvas (when the shelf is wider).
    var stripOffsetX: CGFloat = 0
    var shelfHeight: CGFloat = 0
    /// Minimum width of the main strip (grows for results and confirmations).
    var mainStripWidth: CGFloat = 0

    var highlight: QuickStripHighlight?
    var hovered: QuickStripHighlight?
    /// Hover target whose caption is shown, updated after a short tooltip delay.
    var captionHighlight: QuickStripHighlight?
    var feedback: ActionFeedback?
    var result: ResultCard?
    var confirmation: ConfirmationRequest?
    var executingActionID: ActionID?
    var rewrite: RewritePreview?
    var instructionDraft = ""
    var proofreadOffer: ProofreadOffer?

    /// Drives the entrance: false while the panel is ordered in, true right after.
    var hasEntered = false
    var threadVisible = false
    var isDismissing = false
    /// Incremented on every presentation so views can restart their entrance.
    var presentationID = 0

    @ObservationIgnored weak var intents: (any QuickStripIntents)?

    var isShelfExpanded: Bool { state.isShelfExpanded }
    var isKeyboardMode: Bool { state.mode == .keyboard }
    var showsMessage: Bool { feedback != nil || result != nil || confirmation != nil }
    var showsOverflow: Bool { actions.hasShelf && !isShelfExpanded && !showsMessage }
    var showsRewrite: Bool { rewrite != nil }

    /// Labels in the leading chip area, for sizing.
    var chipLabels: [String] {
        actions.spellingLabels + (proofreadOffer.map { [$0.label] } ?? [])
    }

    /// Follow-up buttons currently visible, in keyboard order.
    var visibleFollowUps: [FollowUp] {
        if let confirmation {
            return [
                FollowUp(id: "cancel", title: "Cancel", symbol: nil, command: .dismiss),
                FollowUp(id: "confirm", title: confirmation.confirmTitle, symbol: nil, command: .dismiss, isPrimary: true),
            ]
        }
        return result?.followUps ?? []
    }

    /// Title shown in the caption for the hovered or keyboard-highlighted item.
    var captionText: String? {
        guard !isShelfExpanded, !showsMessage else { return nil }
        let target = isKeyboardMode ? highlight : captionHighlight
        switch target {
        case .strip(let index):
            return actions.strip.indices.contains(index) ? actions.strip[index].descriptor.title : nil
        case .overflow:
            return "More Actions"
        case .suggestion(let index):
            return actions.suggestions.indices.contains(index) ? "Replace with “\(actions.suggestions[index])”" : nil
        default:
            return nil
        }
    }

    func reset() {
        actions = .empty
        highlight = nil
        hovered = nil
        captionHighlight = nil
        feedback = nil
        result = nil
        confirmation = nil
        executingActionID = nil
        rewrite = nil
        instructionDraft = ""
        proofreadOffer = nil
        hasEntered = false
        threadVisible = false
        isDismissing = false
    }
}
