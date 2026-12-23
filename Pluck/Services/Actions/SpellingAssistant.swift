import AppKit

/// Local spelling checks. Abstracted so the resolver can be tested without NSSpellChecker.
@MainActor
protocol SpellingChecking: AnyObject {
    func isMisspelled(_ word: String) -> Bool
    func suggestions(for word: String) -> [String]
}

/// Uses the system spell checker entirely on-device.
///
/// Checks run against one explicit language — the user's choice in Settings, or their
/// primary spelling language. Letting the checker identify the language of a lone word
/// is unreliable: with many languages enabled, typos such as “Gemeni” or “teh” are real
/// words somewhere and would never be flagged.
@MainActor
final class SystemSpellingChecker: SpellingChecking {
    private let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private let preferredLanguage: () -> String?

    init(preferredLanguage: @escaping () -> String? = { nil }) {
        self.preferredLanguage = preferredLanguage
    }

    /// The language used for checks.
    var language: String {
        let checker = NSSpellChecker.shared
        if let chosen = preferredLanguage(), checker.availableLanguages.contains(chosen) { return chosen }
        return checker.userPreferredLanguages.first ?? checker.language()
    }

    func isMisspelled(_ word: String) -> Bool {
        let range = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: tag, wordCount: nil)
        return range.location != NSNotFound
    }

    func suggestions(for word: String) -> [String] {
        let checker = NSSpellChecker.shared
        let range = NSRange(location: 0, length: (word as NSString).length)
        var results = checker.guesses(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: tag) ?? []
        if let correction = checker.correction(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: tag),
           !results.contains(correction) {
            results.insert(correction, at: 0)
        }
        return results
    }
}
