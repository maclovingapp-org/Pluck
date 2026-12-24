import Foundation

/// Strict JSON validation and whitespace-only reformatting.
///
/// Formatting works at the token level so the original key order, number spelling and
/// string escapes are preserved exactly — only insignificant whitespace changes.
enum JSONFormatter {
    enum Failure: Error, Equatable {
        case tooLarge
        case tooDeep
        case invalid
        case notContainer
    }

    static let maximumInputLength = 1_000_000
    static let maximumDepth = 256

    private enum Token: Equatable {
        case beginObject, endObject, beginArray, endArray, colon, comma
        case literal(Substring)
    }

    /// Returns `true` for a syntactically valid JSON object or array.
    static func isValidContainer(_ text: String) -> Bool {
        (try? tokens(for: text)) != nil
    }

    static func format(_ text: String, indent: String = "  ") throws(Failure) -> String {
        let tokens = try tokens(for: text)
        var output = ""
        output.reserveCapacity(text.utf8.count * 2)
        var depth = 0
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            switch token {
            case .beginObject, .beginArray:
                let closing: Token = token == .beginObject ? .endObject : .endArray
                output += token == .beginObject ? "{" : "["
                if index + 1 < tokens.count, tokens[index + 1] == closing {
                    output += token == .beginObject ? "}" : "]"
                    index += 1
                } else {
                    depth += 1
                    output += "\n" + String(repeating: indent, count: depth)
                }
            case .endObject, .endArray:
                depth -= 1
                output += "\n" + String(repeating: indent, count: depth) + (token == .endObject ? "}" : "]")
            case .colon:
                output += ": "
            case .comma:
                output += ",\n" + String(repeating: indent, count: depth)
            case .literal(let value):
                output += value
            }
            index += 1
        }
        return output
    }

    static func minify(_ text: String) throws(Failure) -> String {
        let tokens = try tokens(for: text)
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for token in tokens {
            switch token {
            case .beginObject: output += "{"
            case .endObject: output += "}"
            case .beginArray: output += "["
            case .endArray: output += "]"
            case .colon: output += ":"
            case .comma: output += ","
            case .literal(let value): output += value
            }
        }
        return output
    }

    // MARK: - Lexing and validation

    private static func tokens(for text: String) throws(Failure) -> [Token] {
        guard text.utf8.count <= maximumInputLength else { throw .tooLarge }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[" else { throw .notContainer }
        var lexer = Lexer(text: Substring(trimmed))
        var tokens: [Token] = []
        while let token = try lexer.next() {
            tokens.append(token)
        }
        var parser = Validator(tokens: tokens)
        try parser.validateDocument()
        return tokens
    }

    private struct Lexer {
        let text: Substring
        var index: Substring.Index

        init(text: Substring) {
            self.text = text
            self.index = text.startIndex
        }

        mutating func next() throws(Failure) -> Token? {
            skipWhitespace()
            guard index < text.endIndex else { return nil }
            let character = text[index]
            switch character {
            case "{": advance(); return .beginObject
            case "}": advance(); return .endObject
            case "[": advance(); return .beginArray
            case "]": advance(); return .endArray
            case ":": advance(); return .colon
            case ",": advance(); return .comma
            case "\"": return .literal(try string())
            case "-", "0"..."9": return .literal(try number())
            case "t": return .literal(try keyword("true"))
            case "f": return .literal(try keyword("false"))
            case "n": return .literal(try keyword("null"))
            default: throw .invalid
            }
        }

        private mutating func advance() {
            index = text.index(after: index)
        }

        private mutating func skipWhitespace() {
            while index < text.endIndex {
                switch text[index] {
                case " ", "\n", "\r", "\t", "\r\n": advance()
                default: return
                }
            }
        }

        private mutating func keyword(_ word: String) throws(Failure) -> Substring {
            let start = index
            for expected in word {
                guard index < text.endIndex, text[index] == expected else { throw .invalid }
                advance()
            }
            return text[start..<index]
        }

        private mutating func string() throws(Failure) -> Substring {
            let start = index
            advance()
            while index < text.endIndex {
                let character = text[index]
                if character == "\"" {
                    advance()
                    return text[start..<index]
                }
                if character == "\\" {
                    advance()
                    guard index < text.endIndex else { throw .invalid }
                    let escape = text[index]
                    if escape == "u" {
                        for _ in 0..<4 {
                            advance()
                            guard index < text.endIndex, text[index].isHexDigit else { throw .invalid }
                        }
                    } else if !"\"\\/bfnrt".contains(escape) {
                        throw .invalid
                    }
                    advance()
                    continue
                }
                if let scalar = character.unicodeScalars.first, scalar.value < 0x20 {
                    throw .invalid
                }
                advance()
            }
            throw .invalid
        }

        private mutating func number() throws(Failure) -> Substring {
            let start = index
            if text[index] == "-" { advance() }
            guard index < text.endIndex else { throw .invalid }
            if text[index] == "0" {
                advance()
            } else if text[index].isASCII, text[index].isNumber {
                while index < text.endIndex, text[index].isASCII, text[index].isNumber { advance() }
            } else {
                throw .invalid
            }
            if index < text.endIndex, text[index] == "." {
                advance()
                let digitsStart = index
                while index < text.endIndex, text[index].isASCII, text[index].isNumber { advance() }
                guard index > digitsStart else { throw .invalid }
            }
            if index < text.endIndex, text[index] == "e" || text[index] == "E" {
                advance()
                if index < text.endIndex, text[index] == "+" || text[index] == "-" { advance() }
                let digitsStart = index
                while index < text.endIndex, text[index].isASCII, text[index].isNumber { advance() }
                guard index > digitsStart else { throw .invalid }
            }
            return text[start..<index]
        }
    }

    private struct Validator {
        let tokens: [Token]
        var position = 0
        var depth = 0

        mutating func validateDocument() throws(Failure) {
            try value()
            guard position == tokens.count else { throw .invalid }
        }

        private mutating func value() throws(Failure) {
            guard position < tokens.count else { throw .invalid }
            switch tokens[position] {
            case .beginObject: try object()
            case .beginArray: try array()
            case .literal: position += 1
            default: throw .invalid
            }
        }

        private mutating func object() throws(Failure) {
            depth += 1
            guard depth <= JSONFormatter.maximumDepth else { throw .tooDeep }
            position += 1
            if position < tokens.count, tokens[position] == .endObject {
                position += 1
                depth -= 1
                return
            }
            while true {
                guard position < tokens.count, case .literal(let key) = tokens[position], key.first == "\"" else {
                    throw .invalid
                }
                position += 1
                guard position < tokens.count, tokens[position] == .colon else { throw .invalid }
                position += 1
                try value()
                guard position < tokens.count else { throw .invalid }
                if tokens[position] == .comma {
                    position += 1
                    continue
                }
                guard tokens[position] == .endObject else { throw .invalid }
                position += 1
                depth -= 1
                return
            }
        }

        private mutating func array() throws(Failure) {
            depth += 1
            guard depth <= JSONFormatter.maximumDepth else { throw .tooDeep }
            position += 1
            if position < tokens.count, tokens[position] == .endArray {
                position += 1
                depth -= 1
                return
            }
            while true {
                try value()
                guard position < tokens.count else { throw .invalid }
                if tokens[position] == .comma {
                    position += 1
                    continue
                }
                guard tokens[position] == .endArray else { throw .invalid }
                position += 1
                depth -= 1
                return
            }
        }
    }
}
