import AppKit

/// Deterministic sizes for strip, shelf and result content, computed before SwiftUI
/// renders so the panel can be positioned and clamped precisely.
enum QuickStripLayout {
    static func mainStripWidth(actionCount: Int, metrics: QuickStripMetrics) -> CGFloat {
        let count = max(actionCount, 1)
        return metrics.inset * 2 + CGFloat(count) * metrics.buttonWidth + CGFloat(count - 1) * metrics.buttonSpacing
    }

    /// Width of the strip row: the main strip plus the overflow bead when present.
    static func stripRowSize(actionCount: Int, hasOverflow: Bool, metrics: QuickStripMetrics) -> CGSize {
        var width = mainStripWidth(actionCount: actionCount, metrics: metrics)
        if hasOverflow {
            width += metrics.beadSpacing + metrics.beadDiameter
        }
        return CGSize(width: width, height: metrics.stripHeight)
    }

    /// Hairline between spelling suggestions and icon actions, including its padding.
    static let suggestionDividerWidth: CGFloat = 7
    static let suggestionHorizontalPadding: CGFloat = 11

    @MainActor
    static func suggestionFont(_ metrics: QuickStripMetrics) -> NSFont {
        NSFont.systemFont(ofSize: metrics.labelFontSize + 1, weight: .medium)
    }

    /// Width of the suggestion buttons, including the spacing between them.
    @MainActor
    static func suggestionsWidth(_ suggestions: [String], metrics: QuickStripMetrics) -> CGFloat {
        guard !suggestions.isEmpty else { return 0 }
        let font = suggestionFont(metrics)
        let chips = suggestions.reduce(CGFloat(0)) { $0 + TextMeasurement.width(of: $1, font: font) + suggestionHorizontalPadding * 2 + 2 }
        return chips + CGFloat(suggestions.count - 1) * metrics.buttonSpacing
    }

    /// Main strip width for suggestions followed by icon actions.
    @MainActor
    static func mainStripWidth(actionCount: Int, suggestions: [String], metrics: QuickStripMetrics) -> CGFloat {
        guard !suggestions.isEmpty else { return mainStripWidth(actionCount: actionCount, metrics: metrics) }
        let chips = suggestionsWidth(suggestions, metrics: metrics)
        guard actionCount > 0 else { return metrics.inset * 2 + chips }
        return mainStripWidth(actionCount: actionCount, metrics: metrics) + chips + metrics.buttonSpacing * 2 + suggestionDividerWidth
    }

    static let shelfHeaderHeight: CGFloat = 30

    /// Extra width of the proofread offer chip's symbol.
    static let offerSymbolWidth: CGFloat = 18

    static let rewriteCardWidth: CGFloat = 460
    static let rewriteCardPadding: CGFloat = 14
    static let rewriteHeaderHeight: CGFloat = 30
    static let rewriteMaximumHeight: CGFloat = 320

    @MainActor
    static func rewriteFont(_ metrics: QuickStripMetrics) -> NSFont {
        NSFont.systemFont(ofSize: metrics.labelFontSize + 1)
    }

    /// Size of the preview card for its current text.
    @MainActor
    static func rewriteCardSize(_ preview: RewritePreview, metrics: QuickStripMetrics) -> CGSize {
        let width = rewriteCardWidth
        if preview.isComposingInstruction {
            return CGSize(width: width, height: rewriteHeaderHeight + rewriteCardPadding * 2 + 34)
        }
        let text = preview.output.isEmpty ? preview.original : preview.output
        let attributed = NSAttributedString(string: text, attributes: [.font: rewriteFont(metrics)])
        let bounds = attributed.boundingRect(
            with: CGSize(width: width - rewriteCardPadding * 2 - 6, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let errorHeight: CGFloat = preview.error == nil ? 0 : 22
        let height = rewriteHeaderHeight + rewriteCardPadding * 2 + ceil(bounds.height) + 4 + errorHeight
        return CGSize(width: width, height: min(max(height, 96), rewriteMaximumHeight))
    }

    static func shelfSize(groups: [ShelfGroup], metrics: QuickStripMetrics) -> CGSize {
        let rowSpacing: CGFloat = 2
        let groupSpacing: CGFloat = 6
        var height = metrics.shelfPadding * 2 + shelfHeaderHeight
        for (index, group) in groups.enumerated() {
            let rows = Int(ceil(Double(group.actions.count) / Double(metrics.shelfColumns)))
            height += metrics.groupHeaderHeight
            height += CGFloat(rows) * metrics.shelfRowHeight + CGFloat(max(rows - 1, 0)) * rowSpacing
            if index < groups.count - 1 { height += groupSpacing }
        }
        return CGSize(width: metrics.shelfWidth, height: min(height, metrics.shelfMaximumHeight))
    }

    /// Width needed to show a result or confirmation inside the strip. Mirrors the
    /// paddings, spacings and fonts used by `QuickStripMessageView`.
    @MainActor
    static func resultWidth(title: String, detail: String?, followUps: [FollowUp], metrics: QuickStripMetrics) -> CGFloat {
        let titleFont = NSFont.systemFont(ofSize: metrics.labelFontSize, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: metrics.labelFontSize - 2)
        let buttonFont = NSFont.systemFont(ofSize: metrics.labelFontSize - 1, weight: .medium)
        let spacing: CGFloat = 8
        let textWidth = min(max(
            TextMeasurement.width(of: title, font: titleFont),
            detail.map { TextMeasurement.width(of: $0, font: detailFont) } ?? 0
        ), 380)
        let buttons = followUps.reduce(CGFloat(0)) { partial, followUp in
            let symbol: CGFloat = followUp.symbol == nil ? 0 : metrics.labelFontSize + 4
            return partial + spacing + 20 + symbol + TextMeasurement.width(of: followUp.title, font: buttonFont)
        }
        // strip inset · leading padding · symbol · spacing · text · spacer · buttons · trailing padding
        let width = metrics.inset * 2 + 8 + 18 + spacing + textWidth + (4 + spacing) + buttons + (followUps.isEmpty ? 12 : 4) + 6 + CGFloat(followUps.count) * 6
        return ceil(max(width, metrics.stripHeight * 2.5))
    }
}
