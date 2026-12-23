import Foundation

/// A redacted, local-only diagnostic record. Contains identifiers, timings and error
/// categories — never selected text, clipboard data, URLs, paths or window titles.
struct DiagnosticEvent: Sendable, Codable, Hashable, Identifiable {
    enum Kind: String, Sendable, Codable {
        case launch
        case permission
        case selectionPresented
        case selectionSuppressed
        case captureFailed
        case actionCompleted
        case clipboard
        case hotKey
        case configuration
        case compatibility
        case error
    }

    var id: UUID
    var date: Date
    var kind: Kind
    var bundleIdentifier: String?
    var durationMilliseconds: Double?
    var detail: String

    init(kind: Kind, bundleIdentifier: String? = nil, durationMilliseconds: Double? = nil, detail: String, date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.durationMilliseconds = durationMilliseconds
        self.detail = Redactor.redact(detail)
    }
}
