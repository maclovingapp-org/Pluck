import Foundation

/// Every action Pluck ships with. Raw values are persisted; never rename them.
enum BuiltInAction: String, Sendable, Codable, CaseIterable {
    // Core
    case copy
    case cut
    case paste
    case pastePlainText
    case replaceWithClipboard
    case delete
    case searchWeb
    case lookUp
    case share
    case copyPlainText
    case textStatistics

    // Editing transformations
    case uppercase
    case lowercase
    case capitalizeWords
    case sentenceCase
    case titleCase
    case trimWhitespace
    case collapseWhitespace
    case joinLines
    case sortLines
    case wrapInQuotes
    case wrapInParentheses
    case markdownInlineCode
    case markdownBold
    case markdownLink

    // Contextual
    case openLink
    case openAllLinks
    case composeEmail
    case revealInFinder
    case openInMaps
    case formatJSON
    case minifyJSON
    case urlEncode
    case urlDecode
    case copyShellEscaped
    case calculate
    case checkSpelling

    // Apple Intelligence (on-device)
    case proofread
    case rewriteProfessional
    case rewriteFriendly
    case rewriteConcise
    case improveClarity
    case customInstruction
    case learnWord

    var actionID: ActionID { .builtIn(self) }

    var title: String {
        switch self {
        case .copy: "Copy"
        case .cut: "Cut"
        case .paste: "Paste"
        case .pastePlainText: "Paste as Plain Text"
        case .replaceWithClipboard: "Replace with Clipboard"
        case .delete: "Delete"
        case .searchWeb: "Search Web"
        case .lookUp: "Look Up"
        case .share: "Share"
        case .copyPlainText: "Copy as Plain Text"
        case .textStatistics: "Count"
        case .uppercase: "Uppercase"
        case .lowercase: "Lowercase"
        case .capitalizeWords: "Capitalize Words"
        case .sentenceCase: "Sentence Case"
        case .titleCase: "Title Case"
        case .trimWhitespace: "Trim Whitespace"
        case .collapseWhitespace: "Collapse Whitespace"
        case .joinLines: "Join Lines"
        case .sortLines: "Sort Lines"
        case .wrapInQuotes: "Wrap in Quotes"
        case .wrapInParentheses: "Wrap in Parentheses"
        case .markdownInlineCode: "Markdown Code"
        case .markdownBold: "Markdown Bold"
        case .markdownLink: "Markdown Link"
        case .openLink: "Open Link"
        case .openAllLinks: "Open All Links"
        case .composeEmail: "Compose Email"
        case .revealInFinder: "Reveal in Finder"
        case .openInMaps: "Open in Maps"
        case .formatJSON: "Format JSON"
        case .minifyJSON: "Minify JSON"
        case .urlEncode: "URL Encode"
        case .urlDecode: "URL Decode"
        case .copyShellEscaped: "Copy Shell-Escaped"
        case .calculate: "Calculate"
        case .checkSpelling: "Spelling"
        case .proofread: "Proofread"
        case .rewriteProfessional: "Professional"
        case .rewriteFriendly: "Friendly"
        case .rewriteConcise: "Concise"
        case .improveClarity: "Improve Clarity"
        case .customInstruction: "Ask to Rewrite…"
        case .learnWord: "Learn Word"
        }
    }

    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .paste: "doc.on.clipboard"
        case .pastePlainText: "doc.plaintext"
        case .replaceWithClipboard: "arrow.triangle.2.circlepath.doc.on.clipboard"
        case .delete: "delete.left"
        case .searchWeb: "magnifyingglass"
        case .lookUp: "character.book.closed"
        case .share: "square.and.arrow.up"
        case .copyPlainText: "doc.plaintext"
        case .textStatistics: "number"
        case .uppercase: "textformat.size.larger"
        case .lowercase: "textformat.size.smaller"
        case .capitalizeWords: "textformat"
        case .sentenceCase: "text.alignleft"
        case .titleCase: "textformat.alt"
        case .trimWhitespace: "arrow.left.and.right.text.vertical"
        case .collapseWhitespace: "text.word.spacing"
        case .joinLines: "arrow.triangle.merge"
        case .sortLines: "arrow.up.arrow.down"
        case .wrapInQuotes: "quote.opening"
        case .wrapInParentheses: "parentheses"
        case .markdownInlineCode: "chevron.left.forwardslash.chevron.right"
        case .markdownBold: "bold"
        case .markdownLink: "link.badge.plus"
        case .openLink: "safari"
        case .openAllLinks: "rectangle.stack"
        case .composeEmail: "envelope"
        case .revealInFinder: "folder"
        case .openInMaps: "map"
        case .formatJSON: "curlybraces"
        case .minifyJSON: "arrow.down.right.and.arrow.up.left"
        case .urlEncode: "percent"
        case .urlDecode: "link"
        case .copyShellEscaped: "terminal"
        case .calculate: "equal"
        case .checkSpelling: "textformat.abc.dottedunderline"
        case .proofread: "checkmark.seal.text.page"
        case .rewriteProfessional: "briefcase"
        case .rewriteFriendly: "face.smiling"
        case .rewriteConcise: "text.line.last.and.arrowtriangle.forward"
        case .improveClarity: "wand.and.sparkles"
        case .customInstruction: "apple.intelligence"
        case .learnWord: "character.book.closed.fill"
        }
    }

    /// One short sentence explaining what the action does. Used for tooltips and inspectors.
    var summary: String {
        switch self {
        case .copy: "Copy the selection."
        case .cut: "Cut the selection to the clipboard."
        case .paste: "Paste the clipboard at the insertion point."
        case .pastePlainText: "Paste the clipboard without formatting."
        case .replaceWithClipboard: "Replace the selection with the clipboard."
        case .delete: "Delete the selection."
        case .searchWeb: "Search the web for the selection in your browser."
        case .lookUp: "Look up the selection in Dictionary."
        case .share: "Share the selection with the system share menu."
        case .copyPlainText: "Copy the selection without formatting."
        case .textStatistics: "Count words, characters and lines."
        case .uppercase: "Make every letter uppercase."
        case .lowercase: "Make every letter lowercase."
        case .capitalizeWords: "Capitalize the first letter of each word."
        case .sentenceCase: "Capitalize only the start of each sentence."
        case .titleCase: "Apply headline-style Title Case."
        case .trimWhitespace: "Remove spaces and line breaks at both ends."
        case .collapseWhitespace: "Reduce runs of spaces and tabs to one space."
        case .joinLines: "Join all lines into a single line."
        case .sortLines: "Sort lines alphabetically."
        case .wrapInQuotes: "Surround the selection with quotation marks."
        case .wrapInParentheses: "Surround the selection with parentheses."
        case .markdownInlineCode: "Format the selection as Markdown code."
        case .markdownBold: "Format the selection as Markdown bold."
        case .markdownLink: "Make a Markdown link using a URL from the selection or clipboard."
        case .openLink: "Open the link in your browser."
        case .openAllLinks: "Open every link in the selection."
        case .composeEmail: "Start a new email to this address."
        case .revealInFinder: "Show this file or folder in Finder."
        case .openInMaps: "Find this address in Maps."
        case .formatJSON: "Indent JSON for reading."
        case .minifyJSON: "Remove insignificant whitespace from JSON."
        case .urlEncode: "Percent-encode the selection for use in a URL."
        case .urlDecode: "Decode percent-encoded text."
        case .copyShellEscaped: "Copy the selection quoted for a POSIX shell. Nothing is run."
        case .calculate: "Evaluate an arithmetic expression locally."
        case .checkSpelling: "Suggest spelling corrections for the word."
        case .proofread: "Fix spelling, grammar and punctuation with Apple Intelligence, without changing your meaning."
        case .rewriteProfessional: "Rewrite in a polished, professional tone with Apple Intelligence."
        case .rewriteFriendly: "Rewrite in a warm, friendly tone with Apple Intelligence."
        case .rewriteConcise: "Make the text shorter and tighter with Apple Intelligence."
        case .improveClarity: "Smooth awkward sentences, repetition and run-ons with Apple Intelligence."
        case .customInstruction: "Describe a change, such as “make this a bullet list”, and Apple Intelligence rewrites the text."
        case .learnWord: "Add the word to your personal words so it is never flagged again."
        }
    }

    /// Short note describing when the action appears.
    var availabilityNote: String {
        switch self {
        case .copy, .searchWeb, .lookUp, .share, .copyPlainText, .textStatistics:
            "Any selection."
        case .paste, .pastePlainText:
            "Editable text with no selection, when the clipboard has text."
        case .replaceWithClipboard:
            "Editable selections, when the clipboard has text."
        case .cut, .delete, .uppercase, .lowercase, .capitalizeWords, .sentenceCase, .titleCase,
             .trimWhitespace, .collapseWhitespace, .joinLines, .sortLines, .wrapInQuotes,
             .wrapInParentheses, .markdownInlineCode, .markdownBold:
            "Editable selections."
        case .markdownLink: "Editable selections with a URL in the selection or clipboard."
        case .openLink: "Selections containing one web link."
        case .openAllLinks: "Selections containing several web links. Asks first."
        case .composeEmail: "A single email address."
        case .revealInFinder: "A path to an existing file or folder."
        case .openInMaps: "Text that looks like a postal address."
        case .formatJSON, .minifyJSON: "Valid JSON objects or arrays. Copies the result when read-only."
        case .urlEncode: "Short selections. Copies the result when read-only."
        case .urlDecode: "Percent-encoded text. Copies the result when read-only."
        case .copyShellEscaped: "Any selection on a single line or a few lines."
        case .calculate: "A plain arithmetic expression such as (12 + 30) × 2."
        case .checkSpelling: "A single misspelled word in editable text."
        case .proofread, .rewriteProfessional, .rewriteFriendly, .rewriteConcise, .improveClarity:
            "Text of a few words or more, when Apple Intelligence is available. Read-only text gets a Copy button."
        case .customInstruction: "Any text, when Apple Intelligence is available."
        case .learnWord: "A single misspelled word, when style memory is on."
        }
    }

    /// Actions that send the selection outside Pluck (browser, Maps, Mail, share targets).
    var leavesDevice: Bool {
        switch self {
        case .searchWeb, .openInMaps, .share: true
        default: false
        }
    }

    var isDestructive: Bool {
        switch self {
        case .cut, .delete: true
        default: false
        }
    }

    /// The on-device writing task this action starts, if any.
    var writingTask: WritingTask? {
        switch self {
        case .proofread: .proofread
        case .rewriteProfessional: .professional
        case .rewriteFriendly: .friendly
        case .rewriteConcise: .concise
        case .improveClarity: .clarity
        case .customInstruction: .custom("")
        default: nil
        }
    }

    /// Actions that need Apple Intelligence.
    static let intelligenceActions: [BuiltInAction] = [
        .proofread, .rewriteProfessional, .rewriteFriendly, .rewriteConcise, .improveClarity, .customInstruction,
    ]

    /// Transformation used when the action rewrites the selection.
    var transform: TextTransform? {
        switch self {
        case .uppercase: .uppercase
        case .lowercase: .lowercase
        case .capitalizeWords: .capitalizeWords
        case .sentenceCase: .sentenceCase
        case .titleCase: .titleCase
        case .trimWhitespace: .trimWhitespace
        case .collapseWhitespace: .collapseWhitespace
        case .joinLines: .joinLines
        case .sortLines: .sortLines
        case .wrapInQuotes: .wrapInQuotes
        case .wrapInParentheses: .wrapInParentheses
        case .markdownInlineCode: .markdownInlineCode
        case .markdownBold: .markdownBold
        case .formatJSON: .formatJSON
        case .minifyJSON: .minifyJSON
        case .urlEncode: .urlEncode
        case .urlDecode: .urlDecode
        default: nil
        }
    }
}
