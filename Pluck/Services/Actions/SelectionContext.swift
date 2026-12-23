import Foundation

/// What Pluck knows about the clipboard without reading its payload into logs.
struct ClipboardSummary: Sendable, Equatable {
    var hasText: Bool
    var hasRichContent: Bool
    /// A safe web URL when the clipboard holds exactly one.
    var webURL: URL?

    static let empty = ClipboardSummary(hasText: false, hasRichContent: false, webURL: nil)
}

/// What the Apple Intelligence features can do for this selection.
struct IntelligenceFlags: Sendable, Equatable {
    /// The on-device model can be used now.
    var isAvailable = false
    /// The style memory can learn words.
    var learnsWords = false

    static let none = IntelligenceFlags()
}

/// Lazily computed facts about a selection, shared by every eligibility check so each
/// detector runs at most once per selection. Lives only for one resolution pass.
@MainActor
final class SelectionContext {
    /// Detectors that are cheap on short text but not on huge selections stop here.
    static let detailedAnalysisLimit = 5_000

    let text: String
    let isEditable: Bool
    let clipboard: ClipboardSummary
    let intelligence: IntelligenceFlags
    /// Spelling suggestions decided elsewhere (Apple Intelligence), replacing the
    /// dictionary's. A non-empty list also marks the word as wrong.
    private let suggestionOverride: [String]?
    private let spelling: (any SpellingChecking)?
    private let fileExists: (String) -> Bool

    init(
        text: String,
        isEditable: Bool,
        clipboard: ClipboardSummary,
        spelling: (any SpellingChecking)?,
        intelligence: IntelligenceFlags = .none,
        suggestionOverride: [String]? = nil,
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.text = text
        self.isEditable = isEditable
        self.clipboard = clipboard
        self.intelligence = intelligence
        self.suggestionOverride = suggestionOverride
        self.spelling = spelling
        self.fileExists = fileExists
    }

    var isEmpty: Bool { text.isEmpty }
    var length: Int { text.utf16.count }
    var isShort: Bool { length <= Self.detailedAnalysisLimit }

    lazy var trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
    lazy var containsNewline: Bool = text.contains(where: \.isNewline)
    lazy var hasCasedLetters: Bool = isShort ? text.lowercased() != text.uppercased() : true

    lazy var webLinks: [URL] = LinkDetector.webLinks(in: text)
    lazy var standaloneLink: URL? = LinkDetector.standaloneWebLink(in: text)
    lazy var emailAddress: String? = EmailDetector.standaloneAddress(in: text)
    lazy var existingPath: String? = FilePathDetector.existingPath(in: text, fileExists: fileExists)
    lazy var isAddress: Bool = emailAddress == nil && webLinks.isEmpty && !containsNewlineHeavy && AddressDetector.isPlausibleAddress(text)
    lazy var isJSONContainer: Bool = length <= JSONFormatter.maximumInputLength && JSONFormatter.isValidContainer(text)
    lazy var arithmetic: (value: Double, formatted: String)? = ArithmeticEvaluator.evaluateForDisplay(text)
    lazy var isPercentEncoded: Bool = length <= 20_000 && TextTransformer.urlDecode(text) != nil

    lazy var singleWord: String? = {
        let candidate = trimmed
        guard !candidate.isEmpty, candidate.count <= 45,
              candidate.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { return nil }
        return candidate
    }()

    /// Flagged by the dictionary (ignoring any Apple Intelligence override).
    lazy var isDictionaryMisspelling: Bool = {
        guard let word = singleWord, let spelling else { return false }
        return spelling.isMisspelled(word)
    }()

    lazy var isMisspelledWord: Bool = {
        if let suggestionOverride, !suggestionOverride.isEmpty, singleWord != nil { return true }
        return isDictionaryMisspelling
    }()

    /// Up to three corrections for a misspelled single word, best first.
    lazy var spellingSuggestions: [String] = {
        if let suggestionOverride, let word = singleWord {
            return Array(suggestionOverride.filter { $0 != word }.prefix(3))
        }
        guard isMisspelledWord, let word = singleWord, let spelling else { return [] }
        return Array(spelling.suggestions(for: word).filter { $0 != word }.prefix(3))
    }()

    lazy var wordCount: Int = isShort ? text.split(whereSeparator: \.isWhitespace).count : Int.max
    lazy var hasLetters: Bool = text.contains(where: \.isLetter)

    private var containsNewlineHeavy: Bool {
        text.filter(\.isNewline).count > 4
    }

    /// Whether applying a transformation would change the text. Large selections are
    /// assumed to change so the check never becomes expensive.
    func transformChangesText(_ transform: TextTransform) -> Bool {
        guard isShort else { return true }
        guard let result = try? TextTransformer.apply(transform, to: text) else { return false }
        return result != text
    }
}
