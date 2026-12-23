import Foundation

/// A strict, allocation-light arithmetic evaluator. It accepts only numbers, the
/// operators + − × ÷ * / % ^, parentheses and an optional trailing “=”. Nothing is
/// ever passed to a shell, `NSExpression`, or any other interpreter.
///
/// Grammar (precedence from low to high):
///
///     expression := term (("+" | "-") term)*
///     term       := power (("*" | "/" | "%") power)*
///     power      := unary ("^" power)?          // right-associative
///     unary      := ("+" | "-") unary | primary
///     primary    := number | "(" expression ")"
enum ArithmeticEvaluator {
    enum Failure: Error, Equatable {
        case empty
        case tooLong
        case tooDeep
        case unexpectedCharacter
        case malformed
        case divisionByZero
        case notFinite
        case notAnExpression
    }

    static let maximumLength = 256
    static let maximumDepth = 32
    static let maximumExponent: Double = 1_000

    /// Returns a formatted result when the text is a genuine arithmetic expression
    /// (at least one binary operator) and evaluates to a finite number.
    static func evaluateForDisplay(_ text: String, locale: Locale = .current) -> (value: Double, formatted: String)? {
        guard isLikelyExpression(text), let value = try? evaluate(text) else { return nil }
        return (value, format(value, locale: locale))
    }

    static func evaluate(_ text: String) throws(Failure) -> Double {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("=") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { throw .empty }
        guard trimmed.count <= maximumLength else { throw .tooLong }
        var parser = Parser(tokens: try tokenize(trimmed))
        let value = try parser.parseExpression()
        guard parser.isAtEnd else { throw .malformed }
        guard value.isFinite else { throw .notFinite }
        return value
    }

    /// Filters out text that parses as arithmetic but is almost certainly something else:
    /// dates (2024-05-01, 5/1/24), phone numbers, version numbers and lone numbers.
    static func isLikelyExpression(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("=") { trimmed.removeLast() }
        guard !trimmed.isEmpty, trimmed.count <= maximumLength else { return false }
        guard let tokens = try? tokenize(trimmed) else { return false }

        let binaryOperators = tokens.enumerated().filter { index, token in
            guard case .operator(let symbol) = token else { return false }
            if symbol == "+" || symbol == "-" {
                // Unary when first or after another operator / opening parenthesis.
                guard index > 0 else { return false }
                switch tokens[index - 1] {
                case .number, .closeParen: return true
                default: return false
                }
            }
            return true
        }.map { $0.element }
        guard !binaryOperators.isEmpty else { return false }

        // Numbers with leading zeros look like dates, codes or identifiers.
        for token in tokens {
            if case .number(let literal) = token, literal.count > 1, literal.hasPrefix("0"), !literal.hasPrefix("0.") {
                return false
            }
        }
        // Only “-” or “/” between digit groups with no spaces or parentheses: dates and phone numbers.
        let hasSpaces = trimmed.contains(" ")
        let hasParens = tokens.contains { $0 == .openParen }
        let onlyDashOrSlash = binaryOperators.allSatisfy { $0 == .operator("-") || $0 == .operator("/") }
        if onlyDashOrSlash, !hasSpaces, !hasParens, binaryOperators.count >= 2 {
            return false
        }
        if onlyDashOrSlash, !hasSpaces, !hasParens {
            let groups = trimmed.split(whereSeparator: { $0 == "-" || $0 == "/" })
            if groups.contains(where: { $0.count >= 3 }), groups.count == 2, binaryOperators == [.operator("-")] {
                return false
            }
        }
        // One unspaced "-" or "/" between two whole numbers: a range (10-20, 3-4) when the
        // first is smaller, or a month/day date (12/25). 10-3 and 3/4 stay arithmetic.
        if !hasSpaces, !hasParens, tokens.count == 3,
           case .number(let left) = tokens[0], case .number(let right) = tokens[2],
           let lhs = Int(left), let rhs = Int(right) {
            if tokens[1] == .operator("-"), lhs < rhs { return false }
            if tokens[1] == .operator("/"), (1...12).contains(lhs), (13...31).contains(rhs) { return false }
        }
        // Dotted version numbers such as 1.2.3.
        if trimmed.filter({ $0 == "." }).count >= 2, !hasSpaces, binaryOperators.isEmpty {
            return false
        }
        return true
    }

    static func format(_ value: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        if abs(value) >= 1e15 || (abs(value) < 1e-6 && value != 0) {
            formatter.numberStyle = .scientific
            formatter.maximumSignificantDigits = 10
            formatter.usesSignificantDigits = true
        } else {
            formatter.maximumFractionDigits = 10
            formatter.minimumFractionDigits = 0
            // Round away binary floating-point noise such as 0.30000000000000004.
            let rounded = (value * 1e10).rounded() / 1e10
            return formatter.string(from: NSNumber(value: rounded == 0 ? 0 : rounded)) ?? String(value)
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Plain machine-readable form used when inserting the result into text.
    static func plainString(_ value: Double) -> String {
        // Very large and very small results keep their significant digits (1e+299,
        // 4.856935749e-15) instead of overflowing to "inf" or rounding to "0".
        if abs(value) >= 1e15 || (abs(value) < 1e-6 && value != 0) {
            return String(format: "%.10g", value)
        }
        let rounded = (value * 1e10).rounded() / 1e10
        if rounded == rounded.rounded(), abs(rounded) < 1e15 {
            return String(Int64(rounded))
        }
        var text = String(format: "%.10f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    // MARK: - Lexer

    enum Token: Equatable {
        case number(String)
        case `operator`(Character)
        case openParen
        case closeParen
    }

    static func tokenize(_ text: String) throws(Failure) -> [Token] {
        var tokens: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            switch character {
            case " ", "\t":
                index = text.index(after: index)
            case "0"..."9", ".":
                var literal = ""
                var sawDot = false
                while index < text.endIndex {
                    let current = text[index]
                    if current == "." {
                        if sawDot { throw .malformed }
                        sawDot = true
                        literal.append(current)
                    } else if current.isASCII, current.isNumber {
                        literal.append(current)
                    } else if current == ",", tokens.last != nil || !literal.isEmpty {
                        // Thousands separators in the form 1,234 are allowed only between digit triples.
                        let next = text[text.index(after: index)...].prefix(4)
                        let digits = next.prefix { $0.isASCII && $0.isNumber }
                        guard digits.count == 3, !sawDot else { throw .unexpectedCharacter }
                    } else {
                        break
                    }
                    index = text.index(after: index)
                }
                guard literal != "." else { throw .malformed }
                tokens.append(.number(literal))
            case "+", "-", "−", "*", "×", "·", "/", "÷", "%", "^":
                let normalized: Character = switch character {
                case "−": "-"
                case "×", "·": "*"
                case "÷": "/"
                default: character
                }
                tokens.append(.operator(normalized))
                index = text.index(after: index)
            case "(":
                tokens.append(.openParen)
                index = text.index(after: index)
            case ")":
                tokens.append(.closeParen)
                index = text.index(after: index)
            default:
                throw .unexpectedCharacter
            }
        }
        return tokens
    }

    // MARK: - Parser

    private struct Parser {
        let tokens: [Token]
        var position = 0
        var depth = 0

        var isAtEnd: Bool { position == tokens.count }

        mutating func parseExpression() throws(Failure) -> Double {
            try enter()
            defer { depth -= 1 }
            var value = try parseTerm()
            while let token = peek(), case .operator(let symbol) = token, symbol == "+" || symbol == "-" {
                position += 1
                let rhs = try parseTerm()
                value = symbol == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func parseTerm() throws(Failure) -> Double {
            var value = try parseUnary()
            while let token = peek(), case .operator(let symbol) = token, "*/%".contains(symbol) {
                position += 1
                let rhs = try parseUnary()
                switch symbol {
                case "*": value *= rhs
                case "/":
                    guard rhs != 0 else { throw .divisionByZero }
                    value /= rhs
                default:
                    guard rhs != 0 else { throw .divisionByZero }
                    value = value.truncatingRemainder(dividingBy: rhs)
                }
            }
            return value
        }

        /// `^` binds tighter than a leading minus, as in written maths: -2^2 is -4. The
        /// exponent may carry its own sign (2^-1) and groups to the right (2^3^2 = 2^9).
        private mutating func parsePower() throws(Failure) -> Double {
            let base = try parsePrimary()
            if let token = peek(), token == .operator("^") {
                position += 1
                try enter()
                defer { depth -= 1 }
                let exponent = try parseUnary()
                guard abs(exponent) <= ArithmeticEvaluator.maximumExponent else { throw .notFinite }
                let result = pow(base, exponent)
                guard result.isFinite else { throw .notFinite }
                return result
            }
            return base
        }

        private mutating func parseUnary() throws(Failure) -> Double {
            if let token = peek(), case .operator(let symbol) = token, symbol == "+" || symbol == "-" {
                position += 1
                try enter()
                defer { depth -= 1 }
                let value = try parseUnary()
                return symbol == "-" ? -value : value
            }
            return try parsePower()
        }

        private mutating func parsePrimary() throws(Failure) -> Double {
            guard let token = peek() else { throw .malformed }
            switch token {
            case .number(let literal):
                position += 1
                guard let value = Double(literal) else { throw .malformed }
                return value
            case .openParen:
                position += 1
                let value = try parseExpression()
                guard peek() == .closeParen else { throw .malformed }
                position += 1
                return value
            default:
                throw .malformed
            }
        }

        private func peek() -> Token? {
            position < tokens.count ? tokens[position] : nil
        }

        private mutating func enter() throws(Failure) {
            depth += 1
            guard depth <= ArithmeticEvaluator.maximumDepth else { throw .tooDeep }
        }
    }
}
