import Foundation

/// The typed result of running an action.
enum ActionOutcome: Sendable, Equatable {
    /// Completed; show brief feedback in the strip, then dismiss.
    case success(ActionFeedback)
    /// Completed with something to read (counts, a calculation, suggestions).
    case information(ResultCard)
    /// The action needs an explicit yes before it continues.
    case needsConfirmation(ConfirmationRequest)
    /// Starts an on-device rewrite shown in the preview card.
    case startWriting(WritingTask)
    /// The action opens the system share picker for this text.
    case presentShare(String)
    /// Handed off to another app (browser, Finder, Mail). Dismiss immediately.
    case handedOff
    /// Not possible for this selection or app.
    case unsupported(String)
    /// Accessibility or another permission is missing.
    case permissionFailure(String)
    /// The selection or focused element changed before the action could apply.
    case targetChanged
    /// Something failed but Pluck remains healthy.
    case recoverableError(String)

    var diagnosticName: String {
        switch self {
        case .success: "success"
        case .information: "information"
        case .needsConfirmation: "needsConfirmation"
        case .startWriting: "writing"
        case .presentShare: "share"
        case .handedOff: "handedOff"
        case .unsupported: "unsupported"
        case .permissionFailure: "permissionFailure"
        case .targetChanged: "targetChanged"
        case .recoverableError: "recoverableError"
        }
    }
}

struct ActionFeedback: Sendable, Equatable {
    var message: String
    var symbol: String = "checkmark"
}

/// A card displayed in place of the strip's actions.
struct ResultCard: Sendable, Equatable {
    enum Tone: Sendable, Equatable {
        case neutral
        case success
        case warning
    }

    var symbol: String
    var title: String
    var detail: String?
    var tone: Tone = .neutral
    var followUps: [FollowUp] = []
}

/// A secondary button shown with a result card.
struct FollowUp: Sendable, Equatable, Identifiable {
    enum Command: Sendable, Equatable {
        case copyText(String)
        case replaceSelection(String)
        case correctSpelling(String)
        /// Preview card commands, handled by the coordinator.
        case applyRewrite
        case copyRewrite
        case retryRewrite
        case dismiss
    }

    var id: String
    var title: String
    var symbol: String?
    var command: Command
    var isPrimary: Bool = false
}

/// A question Pluck asks inside the strip before continuing.
struct ConfirmationRequest: Sendable, Equatable {
    var actionID: ActionID
    var symbol: String
    var title: String
    var detail: String
    var confirmTitle: String
}
