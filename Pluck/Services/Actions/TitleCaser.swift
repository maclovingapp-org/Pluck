import Foundation

/// Headline-style Title Case with a small, documented local rule set:
///
/// 1. The first and last words are always capitalized.
/// 2. These minor words stay lowercase elsewhere: a, an, and, as, at, but, by, en, for,
///    if, in, nor, of, off, on, or, per, so, the, to, up, via, vs, v, yet.
/// 3. A word that follows a colon, em dash, en dash, or opening punctuation such as
///    a quotation mark starts a new phrase and is capitalized.
/// 4. Words that already contain an interior capital (iPhone, macOS, McDonald) or are
///    all capitals of two or more letters (NASA, USB) are left untouched.
/// 5. Words containing digits, `@`, `/`, `\`, `.` between letters, or `_` are left
///    untouched so identifiers, URLs, emails and paths survive.
/// 6. Hyphenated compounds capitalize each part, applying rule 2 to later parts.
///
/// Whitespace, including line breaks, is preserved exactly.
enum TitleCaser {
    static let minorWords: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "en", "for", "if", "in", "nor", "of", "off",
        "on", "or", "per", "so", "the", "to", "up", "via", "vs", "v", "yet",
    ]

    static func titleCase(_ text: String, locale: Locale = .current) -> String {
        // Split into alternating whitespace / non-whitespace runs so spacing is preserved.
        var tokens: [(text: String, isWord: Bool)] = []
        var buffer = ""
        var bufferIsWord: Bool?
        for character in text {
            let isWord = !character.isWhitespace
            if bufferIsWord == nil || bufferIsWord == isWord {
                buffer.append(character)
            } else {
                tokens.append((buffer, bufferIsWord ?? false))
                buffer = String(character)
            }
            bufferIsWord = isWord
        }
        if !buffer.isEmpty { tokens.append((buffer, bufferIsWord ?? false)) }

        let wordIndices = tokens.indices.filter { tokens[$0].isWord }
        guard let firstWord = wordIndices.first, let lastWord = wordIndices.last else { return text }

        var startsPhrase = true
        for index in wordIndices {
            let isEdge = index == firstWord || index == lastWord
            let original = tokens[index].text
            tokens[index].text = transformWord(original, forceCapital: isEdge || startsPhrase, locale: locale)
            if let last = original.last {
                startsPhrase = ":—–".contains(last) || original.hasSuffix(".") && original.count > 2 && !original.dropLast().contains(".")
            } else {
                startsPhrase = false
            }
        }
        return tokens.map(\.text).joined()
    }

    private static func transformWord(_ word: String, forceCapital: Bool, locale: Locale) -> String {
        // Separate leading and trailing punctuation from the core word.
        let leading = word.prefix { !$0.isLetter && !$0.isNumber }
        let remainder = word.dropFirst(leading.count)
        let trailing = String(remainder.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
        let core = String(remainder.dropLast(trailing.count))
        guard !core.isEmpty else { return word }

        // An opening quote or bracket starts a phrase.
        let capitalizeCore = forceCapital || leading.contains(where: { "\"“‘'([{".contains($0) })

        if shouldPreserve(core) {
            return String(leading) + core + trailing
        }

        let parts = core.split(separator: "-", omittingEmptySubsequences: false)
        let transformed = parts.enumerated().map { offset, part -> String in
            let piece = String(part)
            if piece.isEmpty || shouldPreserve(piece) { return piece }
            let lower = piece.lowercased(with: locale)
            if offset == 0 {
                if !capitalizeCore, minorWords.contains(lower) { return lower }
                return capitalizeFirst(lower, locale: locale)
            }
            return minorWords.contains(lower) ? lower : capitalizeFirst(lower, locale: locale)
        }
        return String(leading) + transformed.joined(separator: "-") + trailing
    }

    private static func shouldPreserve(_ word: String) -> Bool {
        if word.contains(where: { $0.isNumber || "@/\\_".contains($0) }) { return true }
        let letters = word.filter(\.isLetter)
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return true }
        if letters.dropFirst().contains(where: \.isUppercase) { return true }
        // Dotted identifiers such as example.com or e.g. keep their shape.
        if let dot = word.firstIndex(of: "."), dot != word.startIndex, word.index(after: dot) != word.endIndex {
            return true
        }
        return false
    }

    static func capitalizeFirst(_ word: String, locale: Locale) -> String {
        guard let first = word.first else { return word }
        return String(first).uppercased(with: locale) + word.dropFirst()
    }
}
