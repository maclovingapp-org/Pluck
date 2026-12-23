import AppKit

/// Geometry for ghost text drawn right after the cursor. Pure, so it is unit-tested.
enum InlineSuggestionLayout {
    static let hintGap: CGFloat = 6
    static let trailingMargin: CGFloat = 4

    /// The app's reported font size when plausible, otherwise an estimate from the
    /// cursor's height (a line is about 1.22 × the font size).
    static func fontSize(reported: CGFloat?, caretHeight: CGFloat) -> CGFloat {
        if let reported, (6...96).contains(reported) { return reported }
        return min(max((caretHeight / 1.22).rounded(), 9), 40)
    }

    /// The longest prefix of whole words that fits `available` points, or nil when not
    /// even the first word fits. Leading spaces are kept: they are part of the insertion.
    static func fitting(_ text: String, available: CGFloat, measure: (String) -> CGFloat) -> String? {
        if measure(text) <= available { return text }
        let leading = String(text.prefix { $0 == " " })
        var words = text.dropFirst(leading.count).split(separator: " ").map(String.init)
        while words.count > 1 {
            words.removeLast()
            let candidate = leading + words.joined(separator: " ")
            if measure(candidate) <= available { return candidate }
        }
        return nil
    }
}

/// Shows a prediction as grey “ghost” text inside the text field, after the cursor. Pluck
/// can't draw inside another app, so a transparent, click-through panel sits exactly at
/// the cursor, sized to the field's font.
@MainActor
final class InlineSuggestionController {
    private var panel: QuickStripPanel?
    private let ghostView = GhostTextView()

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Draws `text` after `caret` (AppKit coordinates). Returns false when it doesn't fit
    /// on the line, so the caller can fall back to the bubble.
    func show(text: String, hint: String, caret: CGRect, field: CGRect?, fontName: String?, fontSize: CGFloat?) -> Bool {
        guard caret.height >= 8, caret.height <= 200 else { return false }
        let size = InlineSuggestionLayout.fontSize(reported: fontSize, caretHeight: caret.height)
        let font = fontName.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        let hintFont = NSFont.systemFont(ofSize: max(size * 0.68, 8.5), weight: .semibold)

        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: caret.midX, y: caret.midY)) } ?? NSScreen.main
        var rightEdge = (screen?.visibleFrame.maxX ?? caret.maxX + 600) - InlineSuggestionLayout.trailingMargin
        if let field, field.width > 40, field.maxX > caret.maxX { rightEdge = min(rightEdge, field.maxX - InlineSuggestionLayout.trailingMargin) }
        let originX = caret.maxX + 1
        let hintWidth = hint.isEmpty ? 0 : GhostTextView.hintWidth(hint, font: hintFont) + InlineSuggestionLayout.hintGap
        let measure: (String) -> CGFloat = { TextMeasurement.width(of: $0, font: font) }
        guard let fitted = InlineSuggestionLayout.fitting(text, available: rightEdge - originX - hintWidth, measure: measure) else { return false }

        let width = ceil(measure(fitted) + hintWidth + 2)
        let frame = CGRect(x: originX, y: caret.minY, width: width, height: caret.height)
        let panel = ensurePanel()
        ghostView.text = fitted
        ghostView.hint = hint
        ghostView.font = font
        ghostView.hintFont = hintFont
        ghostView.needsDisplay = true
        panel.setFrame(frame, display: true)
        panel.setAccessibilityLabel("Suggestion: \(fitted.trimmingCharacters(in: .whitespaces))")
        if !panel.isVisible { panel.orderFrontRegardless() }
        return true
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func ensurePanel() -> QuickStripPanel {
        if let panel { return panel }
        let panel = QuickStripPanel()
        panel.ignoresMouseEvents = true
        panel.contentView = ghostView
        self.panel = panel
        return panel
    }
}

/// Draws the ghost text and a small key hint, vertically centred in the cursor's line.
final class GhostTextView: NSView {
    var text = ""
    var hint = ""
    var font = NSFont.systemFont(ofSize: 13)
    var hintFont = NSFont.systemFont(ofSize: 9, weight: .semibold)

    /// A mid grey reads on both light and dark fields, whatever the app's own theme.
    private static let ghostColor = NSColor(white: 0.55, alpha: 0.85)

    static func hintWidth(_ hint: String, font: NSFont) -> CGFloat {
        TextMeasurement.width(of: hint, font: font) + 8
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let textHeight = font.ascender - font.descender
        let baseline = (bounds.height - textHeight) / 2 - font.descender
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Self.ghostColor]
        let string = NSAttributedString(string: text, attributes: attributes)
        string.draw(at: CGPoint(x: 0, y: baseline + font.descender))

        guard !hint.isEmpty else { return }
        let textWidth = string.size().width
        let hintWidth = Self.hintWidth(hint, font: hintFont)
        let hintHeight = min(bounds.height - 2, hintFont.ascender - hintFont.descender + 4)
        let hintRect = CGRect(x: textWidth + InlineSuggestionLayout.hintGap, y: (bounds.height - hintHeight) / 2, width: hintWidth, height: hintHeight)
        let path = NSBezierPath(roundedRect: hintRect, xRadius: 3.5, yRadius: 3.5)
        Self.ghostColor.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()
        let hintString = NSAttributedString(string: hint, attributes: [.font: hintFont, .foregroundColor: Self.ghostColor])
        let hintSize = hintString.size()
        hintString.draw(at: CGPoint(x: hintRect.midX - hintSize.width / 2, y: hintRect.midY - hintSize.height / 2))
    }
}
