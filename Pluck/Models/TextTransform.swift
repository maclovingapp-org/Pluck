import Foundation

/// Local, deterministic text transformations. Used by built-in actions and by
/// user-composed "Transform Text" actions. Raw values are persisted; never rename them.
enum TextTransform: String, Sendable, Codable, CaseIterable, Identifiable {
    case uppercase
    case lowercase
    case capitalizeWords
    case sentenceCase
    case titleCase
    case trimWhitespace
    case collapseWhitespace
    case joinLines
    case sortLines
    case sortLinesDescending
    case reverseLines
    case removeDuplicateLines
    case removeBlankLines
    case wrapInQuotes
    case wrapInParentheses
    case markdownInlineCode
    case markdownBold
    case urlEncode
    case urlDecode
    case shellEscape
    case formatJSON
    case minifyJSON

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uppercase: "Uppercase"
        case .lowercase: "Lowercase"
        case .capitalizeWords: "Capitalize Words"
        case .sentenceCase: "Sentence Case"
        case .titleCase: "Title Case"
        case .trimWhitespace: "Trim Whitespace"
        case .collapseWhitespace: "Collapse Whitespace"
        case .joinLines: "Join Lines"
        case .sortLines: "Sort Lines A→Z"
        case .sortLinesDescending: "Sort Lines Z→A"
        case .reverseLines: "Reverse Lines"
        case .removeDuplicateLines: "Remove Duplicate Lines"
        case .removeBlankLines: "Remove Blank Lines"
        case .wrapInQuotes: "Wrap in Quotes"
        case .wrapInParentheses: "Wrap in Parentheses"
        case .markdownInlineCode: "Markdown Code"
        case .markdownBold: "Markdown Bold"
        case .urlEncode: "URL Encode"
        case .urlDecode: "URL Decode"
        case .shellEscape: "Shell Escape"
        case .formatJSON: "Format JSON"
        case .minifyJSON: "Minify JSON"
        }
    }
}
