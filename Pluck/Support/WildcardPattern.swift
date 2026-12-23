import Foundation

/// Case-insensitive whole-string wildcard matching used by window-title rules.
///
/// * `*` matches any run of characters, including none.
/// * `?` matches exactly one character.
/// * Every other character matches itself. There is no escaping; rules are meant to be simple.
///
/// To match a title that merely contains a word, write `*word*`.
struct WildcardPattern: Sendable, Hashable {
    let pattern: String
    private let tokens: [Character]

    init(_ pattern: String) {
        self.pattern = pattern
        self.tokens = Array(pattern.lowercased())
    }

    var isEmpty: Bool { pattern.trimmingCharacters(in: .whitespaces).isEmpty }

    func matches(_ candidate: String) -> Bool {
        let text = Array(candidate.lowercased())
        var textIndex = 0
        var patternIndex = 0
        var starIndex: Int?
        var matchAfterStar = 0

        while textIndex < text.count {
            // `*` is always a wildcard, even where the title has a literal `*` (editors mark
            // unsaved documents that way), so it is checked before a literal match.
            if patternIndex < tokens.count, tokens[patternIndex] == "*" {
                starIndex = patternIndex
                matchAfterStar = textIndex
                patternIndex += 1
            } else if patternIndex < tokens.count, tokens[patternIndex] == "?" || tokens[patternIndex] == text[textIndex] {
                textIndex += 1
                patternIndex += 1
            } else if let star = starIndex {
                patternIndex = star + 1
                matchAfterStar += 1
                textIndex = matchAfterStar
            } else {
                return false
            }
        }
        while patternIndex < tokens.count, tokens[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == tokens.count
    }
}
