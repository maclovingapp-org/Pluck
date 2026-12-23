import Foundation

/// Removes anything that could identify a user's content from diagnostic strings.
/// Diagnostics normally contain only fixed templates, but every free-form value that
/// reaches the diagnostics store goes through this filter as a second line of defense.
enum Redactor {
    private static let rules: [(NSRegularExpression, String)] = {
        let patterns: [(String, String)] = [
            // Email addresses.
            (#"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, "<email>"),
            // URLs with any scheme, including custom schemes.
            (#"\b[A-Z][A-Z0-9+.\-]*://[^\s"'<>]+"#, "<url>"),
            (#"\b(?:mailto|tel|sms|data|javascript|file):[^\s"'<>]+"#, "<url>"),
            // Bare domains such as example.com/path.
            (#"\b(?:[A-Z0-9\-]+\.)+(?:com|net|org|io|app|dev|co|uk|de|fr|jp|edu|gov|info|me|ai)\b(?:/[^\s"'<>]*)?"#, "<url>"),
            // Absolute, home-relative and Windows-style file paths.
            (#"(?:~|\.{1,2})?/(?:[^\s/"'<>]+/?)+"#, "<path>"),
            (#"\b[A-Z]:\\[^\s"'<>]+"#, "<path>"),
            // Quoted text fragments.
            (#""[^"]*"|“[^”]*”|'[^']{2,}'"#, "<text>"),
            // Long digit runs (phone numbers, card-like values, identifiers).
            (#"\b\d[\d\s\-]{6,}\d\b"#, "<number>"),
        ]
        return patterns.compactMap { pattern, replacement in
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return (expression, replacement)
        }
    }()

    /// Maximum length kept after redaction; diagnostics never need long values.
    static let maximumLength = 160

    static func redact(_ value: String) -> String {
        var result = value
        for (expression, replacement) in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = expression.stringByReplacingMatches(in: result, range: range, withTemplate: replacement)
        }
        if result.count > maximumLength {
            result = String(result.prefix(maximumLength)) + "…"
        }
        return result
    }
}
