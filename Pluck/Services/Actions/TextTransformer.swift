import Foundation

/// Applies `TextTransform` values. Pure, synchronous and locale-aware; safe for any
/// Unicode input including emoji, combining marks, right-to-left and CJK text.
enum TextTransformer {
    enum Failure: Error, Equatable {
        case invalidJSON
        case notPercentEncoded
        case tooLarge
    }

    /// Transformations refuse larger inputs so a stray selection cannot stall the UI.
    static let maximumInputLength = 1_000_000

    static func apply(_ transform: TextTransform, to text: String, locale: Locale = .current) throws(Failure) -> String {
        guard text.utf16.count <= maximumInputLength else { throw .tooLarge }
        switch transform {
        case .uppercase:
            return text.uppercased(with: locale)
        case .lowercase:
            return text.lowercased(with: locale)
        case .capitalizeWords:
            return capitalizeWords(text, locale: locale)
        case .sentenceCase:
            return sentenceCase(text, locale: locale)
        case .titleCase:
            return TitleCaser.titleCase(text, locale: locale)
        case .trimWhitespace:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .collapseWhitespace:
            return collapseWhitespace(text)
        case .joinLines:
            return joinLines(text)
        case .sortLines:
            return sortLines(text, descending: false)
        case .sortLinesDescending:
            return sortLines(text, descending: true)
        case .reverseLines:
            return mapLines(text) { Array($0.reversed()) }
        case .removeDuplicateLines:
            return mapLines(text) { lines in
                var seen = Set<String>()
                return lines.filter { seen.insert($0).inserted }
            }
        case .removeBlankLines:
            return mapLines(text) { lines in
                lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
        case .wrapInQuotes:
            return wrapPreservingOuterWhitespace(text) { core in
                let open = locale.quotationBeginDelimiter ?? "“"
                let close = locale.quotationEndDelimiter ?? "”"
                return open + core + close
            }
        case .wrapInParentheses:
            return wrapPreservingOuterWhitespace(text) { "(" + $0 + ")" }
        case .markdownInlineCode:
            return markdownCode(text)
        case .markdownBold:
            return wrapPreservingOuterWhitespace(text) { "**" + $0 + "**" }
        case .urlEncode:
            return urlEncode(text)
        case .urlDecode:
            guard let decoded = urlDecode(text) else { throw .notPercentEncoded }
            return decoded
        case .shellEscape:
            return ShellEscaper.escape(text)
        case .formatJSON:
            do { return try JSONFormatter.format(text) } catch { throw .invalidJSON }
        case .minifyJSON:
            do { return try JSONFormatter.minify(text) } catch { throw .invalidJSON }
        }
    }

    static func apply(_ transforms: [TextTransform], to text: String, locale: Locale = .current) throws(Failure) -> String {
        var result = text
        for transform in transforms {
            result = try apply(transform, to: result, locale: locale)
        }
        return result
    }

    // MARK: - Case

    /// Uppercases the first letter of every word and lowercases the rest, using the
    /// system's word boundaries so punctuation and scripts without case are untouched.
    static func capitalizeWords(_ text: String, locale: Locale) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var atWordStart = true
        var previousWasLetter = false
        for character in text {
            if character.isLetter || character.isNumber {
                if atWordStart {
                    result += String(character).uppercased(with: locale)
                } else {
                    result += String(character).lowercased(with: locale)
                }
                atWordStart = false
                previousWasLetter = true
            } else {
                result.append(character)
                // Apostrophes inside words (don't, l’été) do not start a new word; an
                // opening quote ('hello) does.
                atWordStart = !((character == "'" || character == "’") && previousWasLetter)
                previousWasLetter = false
            }
        }
        return result
    }

    /// Lowercases the text and capitalizes the first letter of each sentence.
    /// The English pronoun “I” is kept uppercase when the locale is English.
    static func sentenceCase(_ text: String, locale: Locale) -> String {
        let lowered = text.lowercased(with: locale)
        var result = ""
        result.reserveCapacity(lowered.utf8.count)
        var capitalizeNext = true
        // After . ! or ? a new sentence starts only once a space follows, so example.com
        // and e.g. stay as they are.
        var endedSentence = false
        for character in lowered {
            if endedSentence {
                endedSentence = false
                if character.isWhitespace { capitalizeNext = true }
            }
            if capitalizeNext, character.isLetter {
                result += String(character).uppercased(with: locale)
                capitalizeNext = false
                continue
            }
            result.append(character)
            if ".!?".contains(character) {
                endedSentence = true
            } else if "。！？".contains(character) || character.isNewline {
                capitalizeNext = true
            } else if character.isLetter || character.isNumber {
                capitalizeNext = false
            }
        }
        if locale.language.languageCode == .english {
            result = fixEnglishPronoun(result)
        }
        return result
    }

    private static func fixEnglishPronoun(_ text: String) -> String {
        var characters = Array(text)
        for index in characters.indices where characters[index] == "i" {
            let before = index == 0 ? nil : characters[index - 1]
            let after = index + 1 < characters.count ? characters[index + 1] : nil
            let startsWord = before == nil || !(before!.isLetter || before!.isNumber)
            let endsWord = after == nil || after == "'" || after == "’" || !(after!.isLetter || after!.isNumber)
            if startsWord, endsWord {
                characters[index] = "I"
            }
        }
        return String(characters)
    }

    // MARK: - Whitespace and lines

    /// Collapses runs of horizontal whitespace to one space and strips trailing spaces
    /// from each line. Line breaks are preserved.
    static func collapseWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var previousWasSpace = false
        for character in text {
            if character.isNewline {
                // Any line ending, including CRLF (a single Character), ends the line.
                while result.last == " " { result.removeLast() }
                result.append(character)
                previousWasSpace = false
            } else if character.isWhitespace {
                if !previousWasSpace { result.append(" ") }
                previousWasSpace = true
            } else {
                result.append(character)
                previousWasSpace = false
            }
        }
        while result.last == " " { result.removeLast() }
        return result
    }

    /// Joins non-empty lines with single spaces after trimming each line.
    static func joinLines(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func sortLines(_ text: String, descending: Bool) -> String {
        mapLines(text) { lines in
            lines.sorted { lhs, rhs in
                let order = lhs.localizedStandardCompare(rhs)
                return descending ? order == .orderedDescending : order == .orderedAscending
            }
        }
    }

    /// Applies a line operation while keeping the trailing line breaks (and any blank lines
    /// at the end) where they are.
    private static func mapLines(_ text: String, _ transform: ([String]) -> [String]) -> String {
        let trailingCount = text.reversed().prefix { $0.isNewline }.count
        let body = String(text.dropLast(trailingCount))
        let trailingNewline = String(text.suffix(trailingCount))
        let separator = body.contains("\r\n") ? "\r\n" : "\n"
        let lines = body.components(separatedBy: separator)
        return transform(lines).joined(separator: separator) + trailingNewline
    }

    // MARK: - Wrapping

    /// Wraps the non-whitespace core so leading/trailing spaces stay outside the markers.
    static func wrapPreservingOuterWhitespace(_ text: String, _ wrap: (String) -> String) -> String {
        let leading = text.prefix { $0.isWhitespace }
        let trailing = String(text.reversed().prefix { $0.isWhitespace }.reversed())
        guard leading.count < text.count else { return wrap(text) }
        let core = String(text.dropFirst(leading.count).dropLast(trailing.count))
        return String(leading) + wrap(core) + trailing
    }

    /// Inline code for single lines (with enough backticks to survive embedded ones),
    /// a fenced block for multi-line selections.
    static func markdownCode(_ text: String) -> String {
        if text.contains(where: \.isNewline) {
            var fence = "```"
            while text.contains(fence) { fence += "`" }
            let body = text.last?.isNewline == true ? text : text + "\n"
            return fence + "\n" + body + fence
        }
        return wrapPreservingOuterWhitespace(text) { core in
            var longestRun = 0
            var run = 0
            for character in core {
                if character == "`" {
                    run += 1
                    longestRun = max(longestRun, run)
                } else {
                    run = 0
                }
            }
            let fence = String(repeating: "`", count: longestRun + 1)
            let needsPadding = core.hasPrefix("`") || core.hasSuffix("`")
            return needsPadding ? fence + " " + core + " " + fence : fence + core + fence
        }
    }

    static func markdownLink(text: String, url: URL) -> String {
        wrapPreservingOuterWhitespace(text) { core in
            let label = core
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            let destination = url.absoluteString
                .replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
            return "[\(label)](\(destination))"
        }
    }

    // MARK: - Encoding

    /// RFC 3986 unreserved characters pass through; everything else is percent-encoded.
    static let unreservedCharacters: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return set
    }()

    static func urlEncode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? text
    }

    /// Decodes percent escapes. Returns `nil` when the text has no valid escapes.
    static func urlDecode(_ text: String) -> String? {
        guard looksPercentEncoded(text), let decoded = text.removingPercentEncoding, decoded != text else {
            return nil
        }
        return decoded
    }

    static func looksPercentEncoded(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index + 2 < scalars.count {
            if scalars[index] == "%",
               scalars[index + 1].properties.isASCIIHexDigit,
               scalars[index + 2].properties.isASCIIHexDigit {
                return true
            }
            index += 1
        }
        return false
    }
}
