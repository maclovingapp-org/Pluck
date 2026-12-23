import Foundation

/// Word, character and line counts that match what people expect from a text editor.
struct TextStatistics: Sendable, Equatable {
    var words: Int
    /// User-perceived characters (grapheme clusters), so 👍🏽 counts as one.
    var characters: Int
    var charactersExcludingSpaces: Int
    var lines: Int

    init(_ text: String) {
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            words += 1
        }
        self.words = words
        self.characters = text.count
        self.charactersExcludingSpaces = text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
        if text.isEmpty {
            self.lines = 0
        } else {
            var lines = 0
            text.enumerateLines { _, _ in lines += 1 }
            self.lines = max(lines, 1)
        }
    }

    var summary: String {
        let wordLabel = words == 1 ? "word" : "words"
        let characterLabel = characters == 1 ? "character" : "characters"
        let lineLabel = lines == 1 ? "line" : "lines"
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        func format(_ value: Int) -> String { formatter.string(from: NSNumber(value: value)) ?? "\(value)" }
        return "\(format(words)) \(wordLabel) · \(format(characters)) \(characterLabel) · \(format(lines)) \(lineLabel)"
    }
}
