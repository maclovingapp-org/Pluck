import Foundation

/// How well an application exposes selections, as observed at runtime.
enum CompatibilityLevel: String, Sendable, Codable, CaseIterable {
    /// Text and accurate range bounds are exposed.
    case full
    /// Text is exposed but bounds require pointer anchoring.
    case partial
    /// Selection is only reachable through the explicit shortcut fallback.
    case manualOnly
    /// Neither a usable selection nor a safe fallback.
    case unsupported

    var title: String {
        switch self {
        case .full: "Fully supported"
        case .partial: "Partially supported"
        case .manualOnly: "Shortcut only"
        case .unsupported: "Unsupported"
        }
    }

    var detail: String {
        switch self {
        case .full: "Pluck reads the selection and its exact position."
        case .partial: "Pluck reads the selection but places the strip near the pointer."
        case .manualOnly: "Use the shortcut; Pluck briefly copies the selection to read it."
        case .unsupported: "This app does not share its selection with assistive technology."
        }
    }
}
