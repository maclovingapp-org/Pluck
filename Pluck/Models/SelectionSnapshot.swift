import CoreGraphics
import Foundation

/// A UTF-16 based range, matching the units used by the Accessibility API and `NSString`.
struct SelectionRange: Sendable, Hashable, Codable {
    var location: Int
    var length: Int

    var isEmpty: Bool { length == 0 }
    var upperBound: Int { location + length }
}

/// Identifies the application that owns a selection.
struct SourceApplication: Sendable, Hashable {
    var processIdentifier: pid_t
    var name: String
    var bundleIdentifier: String?
}

/// Opaque handle to a focused element retained inside the Accessibility actor.
/// It is only meaningful for the lifetime of the selection that produced it.
struct ElementToken: Sendable, Hashable {
    var processIdentifier: pid_t
    var generation: UInt64
}

/// Where a snapshot came from. Determines how replacement actions reach the text.
enum SelectionOrigin: Sendable, Hashable {
    /// Read through the Accessibility API from another application.
    case accessibility
    /// Read by sending Copy to the frontmost app after an explicit shortcut invocation.
    case clipboardFallback
    /// A text view inside Pluck itself (onboarding practice field).
    case local(LocalTextTargetID)
    /// Settings previews. Actions are never executed for previews.
    case preview
}

struct LocalTextTargetID: Sendable, Hashable {
    var rawValue: String
}

/// What caused Pluck to look at the selection.
enum SelectionTrigger: Sendable, Hashable {
    case pointerSelection
    case manualInvocation
    case localPractice
}

/// Immutable description of the current selection. Contains only what actions need.
/// Never persisted and never logged.
struct SelectionSnapshot: Sendable, Equatable {
    var generation: UInt64
    var text: String
    var range: SelectionRange?
    var anchor: SelectionAnchor
    var source: SourceApplication
    var elementToken: ElementToken?
    var isEditable: Bool
    var canSetSelectedText: Bool
    /// Pointer location in AppKit global coordinates when the selection was captured.
    var pointerLocation: CGPoint
    var capturedAt: Date
    var origin: SelectionOrigin
    var trigger: SelectionTrigger
    /// True when the focused element advertises attributed content for the selection.
    var hasAttributedContent: Bool
    /// Focused window title, read only when a window rule needs it. Never stored or logged.
    var windowTitle: String? = nil
    /// Host of the web page containing the selection, when website rules need it.
    var websiteHost: String? = nil

    var isEmpty: Bool { text.isEmpty }
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Geometry used to position the Quick Strip, already converted to AppKit coordinates.
enum SelectionAnchor: Sendable, Equatable {
    /// Accurate selection bounds. `firstLine` and `lastLine` refine multi-line selections.
    case selection(bounds: CGRect, firstLine: CGRect?, lastLine: CGRect?)
    /// Insertion point bounds for an empty selection.
    case caret(CGRect)
    /// No reliable geometry: anchor near the pointer.
    case pointer(CGPoint)

    var isPointerFallback: Bool {
        if case .pointer = self { return true }
        return false
    }
}
