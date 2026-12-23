import AppKit

enum LabSamples {
    static let singleLine = "Quick brown foxes pluck ripe words"

    static let multiline = """
    First line of editable text.
    second line starts lowercase.
      Indented line with   extra   spaces.
    banana
    apple
    cherry
    """

    static let readOnly = "This paragraph is read-only. You can select it, copy it, search it or look it up, but editing actions should never appear here."

    static let urls = "Visit https://www.apple.com/macos/ for details.\nTwo links: https://example.com/a and https://example.org/b?x=1&y=2\nUnsafe: javascript:alert(1)  file:///etc/hosts  ftp://example.com"

    static let emails = "Write to hello@example.com\nmailto:support@example.org\nnot-an-email@ local"

    static let paths = "/Applications/Safari.app\n~/Documents\n/etc/hosts\n/definitely/not/a/real/path.txt"

    static let json = """
    {"name":"Pluck","version":1,"tags":["mac","text"],"nested":{"ok":true,"value":null}}
    """

    static let prettyJSON = """
    {
      "array": [1, 2, 3],
      "empty": {}
    }
    """

    static let arithmetic = "(12 + 30) × 2\n2^10 - 24\n10 / 4\n2024-01-05\n555-1234\n1.2.3"

    static let misspelled = "Recieve the definately seperate accomodation."

    static let address = "1 Infinite Loop, Cupertino, CA 95014"

    static let international = """
    Emoji: 👍🏽 👨‍👩‍👧‍👦 🇯🇵 🧵
    Combining: Cafe\u{301} vs Café · n\u{303}
    Accented: élan ÆØÅ ñandú Straße İstanbul
    RTL Arabic: مرحبا بالعالم
    RTL Hebrew: שלום עולם
    CJK: 日本語のテキスト 中文文本 한국어 텍스트
    Mixed: The word «pluck» — em dash · ellipsis…
    """

    @MainActor
    static var rich: NSAttributedString {
        let text = NSMutableAttributedString(string: "Rich text with ")
        text.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]))
        text.append(NSAttributedString(string: ", "))
        text.append(NSAttributedString(string: "italic", attributes: [.font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: 14), toHaveTrait: .italicFontMask)]))
        text.append(NSAttributedString(string: ", "))
        text.append(NSAttributedString(string: "colored", attributes: [.foregroundColor: NSColor.systemPink]))
        text.append(NSAttributedString(string: " and a "))
        text.append(NSAttributedString(string: "link", attributes: [.link: URL(string: "https://www.apple.com")!]))
        text.append(NSAttributedString(string: ". Copy keeps formatting; transformations replace plain text."))
        text.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: 15))
        return text
    }

    static let scrolling: String = (1...60).map { "Line \($0): scroll this view while the strip is open to check dismissal." }.joined(separator: "\n")

    static let veryLong: String = {
        let sentence = "Very long text keeps going so Pluck's size limits can be exercised safely. "
        return String(repeating: sentence, count: 900)
    }()
}
