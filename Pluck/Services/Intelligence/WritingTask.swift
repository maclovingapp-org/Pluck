import Foundation

/// One on-device rewriting job.
enum WritingTask: Sendable, Hashable {
    case proofread
    case professional
    case friendly
    case concise
    case clarity
    /// A free-form instruction typed by the person. Empty while it is being written.
    case custom(String)

    /// Tasks offered by the tone switcher in the preview card.
    static let tones: [WritingTask] = [.professional, .friendly, .concise]

    var title: String {
        switch self {
        case .proofread: "Proofread"
        case .professional: "Professional"
        case .friendly: "Friendly"
        case .concise: "Concise"
        case .clarity: "Improve Clarity"
        case .custom: "Rewrite"
        }
    }

    var progressTitle: String {
        switch self {
        case .proofread: "Proofreading…"
        case .clarity: "Improving clarity…"
        case .custom: "Rewriting…"
        default: "Rewriting as \(title)…"
        }
    }

    var symbol: String {
        switch self {
        case .proofread: "checkmark.seal.text.page"
        case .professional: "briefcase"
        case .friendly: "face.smiling"
        case .concise: "text.line.last.and.arrowtriangle.forward"
        case .clarity: "wand.and.sparkles"
        case .custom: "apple.intelligence"
        }
    }

    /// Stable key for the style memory's tone counts.
    var memoryKey: String? {
        switch self {
        case .professional: "professional"
        case .friendly: "friendly"
        case .concise: "concise"
        case .clarity: "clarity"
        case .proofread, .custom: nil
        }
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    var customInstruction: String? {
        if case .custom(let instruction) = self { return instruction }
        return nil
    }
}

/// Personal context passed to the model. Built from the style memory; empty when memory
/// is off.
struct WritingGuidance: Sendable, Equatable {
    /// Names, brands and jargon that must be kept exactly as written.
    var personalWords: [String] = []
    /// Phrases the person often writes, used to bias predictions.
    var phrases: [String] = []
    /// The rewrite tone the person picks most, if any.
    var preferredToneKey: String?
    /// Language the text is written in, as an English name (“English”).
    var languageName: String?
    /// Misspellings the dictionary found, with its candidates, to help proofreading.
    var dictionaryHints: [(word: String, candidates: [String])] = []
    /// Fixes Harper's grammar checker suggests, to help proofreading.
    var grammarHints: [(problem: String, replacement: String)] = []

    static let none = WritingGuidance()

    static func == (lhs: WritingGuidance, rhs: WritingGuidance) -> Bool {
        lhs.personalWords == rhs.personalWords && lhs.phrases == rhs.phrases
            && lhs.preferredToneKey == rhs.preferredToneKey && lhs.languageName == rhs.languageName
            && lhs.dictionaryHints.map(\.word) == rhs.dictionaryHints.map(\.word)
            && lhs.dictionaryHints.map(\.candidates) == rhs.dictionaryHints.map(\.candidates)
            && lhs.grammarHints.map(\.problem) == rhs.grammarHints.map(\.problem)
            && lhs.grammarHints.map(\.replacement) == rhs.grammarHints.map(\.replacement)
    }
}

/// Why Apple Intelligence can't be used right now.
enum IntelligenceUnavailableReason: String, Sendable, Equatable {
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unsupportedLanguage
    case turnedOffInPluck
    case unknown

    var title: String {
        switch self {
        case .deviceNotEligible: "This Mac doesn’t support Apple Intelligence"
        case .appleIntelligenceNotEnabled: "Apple Intelligence is turned off"
        case .modelNotReady: "Apple Intelligence is getting ready"
        case .unsupportedLanguage: "Your language isn’t supported yet"
        case .turnedOffInPluck: "Turned off in Pluck"
        case .unknown: "Apple Intelligence is unavailable"
        }
    }

    var detail: String {
        switch self {
        case .deviceNotEligible: "Apple Intelligence needs a Mac with Apple silicon. Spelling keeps using the dictionary."
        case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in System Settings to use writing actions and predictions. Spelling keeps using the dictionary meanwhile."
        case .modelNotReady: "macOS is still downloading or preparing the on-device model. Pluck uses the dictionary until it’s ready."
        case .unsupportedLanguage: "Apple Intelligence doesn’t support your spelling language yet. Choose another language in Settings › General, or keep using the dictionary."
        case .turnedOffInPluck: "Turn on “Use Apple Intelligence” to enable writing actions and predictions."
        case .unknown: "Pluck uses the dictionary for now."
        }
    }

    /// Whether System Settings can fix it.
    var opensSystemSettings: Bool {
        self == .appleIntelligenceNotEnabled || self == .modelNotReady
    }
}

enum IntelligenceAvailability: Sendable, Equatable {
    case available
    case unavailable(IntelligenceUnavailableReason)

    var isAvailable: Bool { self == .available }

    var reason: IntelligenceUnavailableReason? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// Failures surfaced to the person in plain language.
enum WritingModelError: Error, Equatable {
    case unavailable(IntelligenceUnavailableReason)
    case refused
    case tooLong
    case unsupportedLanguage
    case rateLimited
    case failed

    var message: String {
        switch self {
        case .unavailable(let reason): reason.title
        case .refused: "Apple Intelligence declined to rewrite this text."
        case .tooLong: "This text is too long for Apple Intelligence."
        case .unsupportedLanguage: "Apple Intelligence doesn’t support this language yet."
        case .rateLimited: "Apple Intelligence is busy. Try again in a moment."
        case .failed: "Apple Intelligence couldn’t finish. Try again."
        }
    }
}
