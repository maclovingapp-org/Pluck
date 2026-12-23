import AppKit
import SwiftUI

/// A real NSTextView so selections behave exactly like other Cocoa apps.
struct LabTextView: NSViewRepresentable {
    enum Content {
        case plain(String)
        case rich(NSAttributedString)
    }

    let content: Content
    var isEditable = true
    var identifier: String
    var font: NSFont = .systemFont(ofSize: 14)

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        switch content {
        case .plain(let text):
            textView.isRichText = false
            textView.font = font
            textView.string = text
        case .rich(let text):
            textView.isRichText = true
            textView.textStorage?.setAttributedString(text)
        }
        textView.setAccessibilityIdentifier(identifier)
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

/// A selectable, non-editable label for window-edge tests.
struct EdgeLabel: NSViewRepresentable {
    let text: String
    let identifier: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.isSelectable = true
        field.font = .systemFont(ofSize: 12)
        field.setAccessibilityIdentifier(identifier)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {}
}
