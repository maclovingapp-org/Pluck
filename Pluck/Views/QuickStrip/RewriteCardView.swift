import SwiftUI

/// The Apple Intelligence preview: the rewritten text with changes highlighted, a tone
/// switcher for tone rewrites, or the instruction field for “Ask to Rewrite”. The
/// buttons (Replace, Copy, Try Again) live in the strip row above it.
struct RewriteCardView: View {
    @Bindable var model: QuickStripModel
    let preview: RewritePreview
    let metrics: QuickStripMetrics
    let accent: Color

    @FocusState private var instructionFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if preview.isComposingInstruction {
                composer
            } else {
                content
            }
        }
        .padding(QuickStripLayout.rewriteCardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apple Intelligence preview")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Label {
                Text(preview.isComposingInstruction ? "Ask Apple Intelligence" : preview.engine.label)
                    .font(.system(size: metrics.labelFontSize, weight: .semibold))
            } icon: {
                Image(systemName: preview.engine.symbol)
                    .symbolRenderingMode(.multicolor)
            }
            .labelStyle(.titleAndIcon)
            if preview.isStreaming, !preview.isComposingInstruction {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Writing")
            }
            Spacer(minLength: 4)
            if WritingTask.tones.contains(preview.task), !preview.isComposingInstruction {
                HStack(spacing: 2) {
                    ForEach(WritingTask.tones, id: \.self) { tone in
                        ToneButton(
                            title: tone.title,
                            isSelected: tone == preview.task,
                            metrics: metrics,
                            accent: accent
                        ) {
                            model.intents?.switchWritingTask(tone)
                        }
                    }
                }
            } else if preview.isFinished {
                Text(changeSummary)
                    .font(.system(size: metrics.labelFontSize - 2))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: QuickStripLayout.rewriteHeaderHeight - 8)
    }

    private var changeSummary: String {
        switch preview.changeCount {
        case 0: "No changes"
        case 1: "1 change"
        default: "\(preview.changeCount) changes"
        }
    }

    // MARK: - Content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(attributedText)
                    .font(Font(QuickStripLayout.rewriteFont(metrics)))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.interpolate)
                if let error = preview.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: metrics.labelFontSize - 1))
                        .foregroundStyle(.orange)
                }
            }
        }
        .scrollIndicators(.automatic)
        .accessibilityLabel(preview.isStreaming ? "Writing" : "Suggested text")
        .accessibilityValue(preview.output)
    }

    private var attributedText: AttributedString {
        guard preview.isFinished, !preview.segments.isEmpty else {
            var text = AttributedString(preview.output.isEmpty ? preview.original : preview.output)
            if preview.output.isEmpty { text.foregroundColor = .secondary }
            return text
        }
        var result = AttributedString()
        let segments = preview.segments
        for (index, segment) in segments.enumerated() {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same:
                break
            case .inserted:
                piece.backgroundColor = accent.opacity(0.2)
                piece.underlineStyle = Text.LineStyle(pattern: .solid, color: accent)
            case .removed:
                piece.strikethroughStyle = Text.LineStyle(pattern: .solid, color: .secondary)
                piece.foregroundColor = .secondary
            }
            result += piece
            // Keep a struck-out word visually apart from its replacement.
            if segment.kind == .removed, index + 1 < segments.count, segments[index + 1].kind == .inserted,
               segment.text.last?.isWhitespace == false {
                result += AttributedString(" ")
            }
        }
        return result
    }

    // MARK: - Composer

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Describe the change, e.g. “make it a bullet list”", text: $model.instructionDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: metrics.labelFontSize))
                .focused($instructionFocused)
                .onSubmit { model.intents?.submitInstruction() }
                .accessibilityLabel("Instruction for Apple Intelligence")
            Button("Rewrite") { model.intents?.submitInstruction() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.instructionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear { instructionFocused = true }
    }
}

private struct ToneButton: View {
    let title: String
    let isSelected: Bool
    let metrics: QuickStripMetrics
    let accent: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: metrics.labelFontSize - 2, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
                .background {
                    Capsule().fill(isSelected ? accent.opacity(0.16) : (isHovered ? Color.primary.opacity(0.08) : .clear))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// “Fix N issues” chip offered after a background proofread.
struct ProofreadOfferChip: View {
    let offer: ProofreadOffer
    let metrics: QuickStripMetrics
    let hasEntered: Bool
    let accent: Color
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 4) {
                Image(systemName: offer.engine.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: metrics.labelFontSize - 1))
                Text(offer.label)
                    .font(.system(size: metrics.labelFontSize + 1, weight: .medium))
                    .fixedSize()
            }
            .padding(.horizontal, QuickStripLayout.suggestionHorizontalPadding)
            .frame(height: metrics.buttonHeight)
            .contentShape(RoundedRectangle(cornerRadius: metrics.innerCornerRadius, style: .continuous))
        }
        .buttonStyle(StripControlStyle(cornerRadius: metrics.innerCornerRadius, isHighlighted: false, isHovered: isHovered, accent: accent))
        .onHover { isHovered = $0 }
        .opacity(hasEntered ? 1 : 0)
        .help(offer.engine == .grammarChecker ? "Review the grammar fixes" : "Review Apple Intelligence’s proofreading")
        .accessibilityLabel("\(offer.label). Opens the proofreading preview.")
    }
}
