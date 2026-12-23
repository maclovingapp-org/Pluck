import SwiftUI

/// Feedback, results and confirmations shown inside the strip in place of its actions.
struct QuickStripMessageView: View {
    @Environment(\.pluckReducesMotion) private var reducesMotion
    let feedback: ActionFeedback?
    let result: ResultCard?
    let confirmation: ConfirmationRequest?
    let followUps: [FollowUp]
    let highlightedFollowUp: Int?
    let metrics: QuickStripMetrics
    let accent: Color
    let onFollowUp: (Int) -> Void

    private var symbol: String {
        confirmation?.symbol ?? result?.symbol ?? feedback?.symbol ?? "checkmark"
    }

    private var title: String {
        confirmation?.title ?? result?.title ?? feedback?.message ?? ""
    }

    private var detail: String? {
        confirmation?.detail ?? result?.detail
    }

    private var tint: Color {
        if confirmation != nil { return .orange }
        if feedback != nil { return .green }
        switch result?.tone ?? .neutral {
        case .success: return .green
        case .warning: return .orange
        case .neutral: return accent
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: metrics.symbolSize - 1, weight: .semibold))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: metrics.labelFontSize, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                if let detail {
                    Text(detail)
                        .font(.system(size: metrics.labelFontSize - 2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            ForEach(Array(followUps.enumerated()), id: \.element.id) { index, followUp in
                FollowUpButton(
                    followUp: followUp,
                    metrics: metrics,
                    isHighlighted: highlightedFollowUp == index,
                    accent: accent
                ) {
                    onFollowUp(index)
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, followUps.isEmpty ? 12 : 2)
        .frame(height: metrics.buttonHeight)
        .transition(reducesMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
    }
}

private struct FollowUpButton: View {
    let followUp: FollowUp
    let metrics: QuickStripMetrics
    let isHighlighted: Bool
    let accent: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = followUp.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: metrics.labelFontSize - 2, weight: .semibold))
                }
                Text(followUp.title)
                    .font(.system(size: metrics.labelFontSize - 1, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: metrics.buttonHeight - 4)
            .foregroundStyle(followUp.isPrimary ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
            .contentShape(RoundedRectangle(cornerRadius: metrics.innerCornerRadius - 1, style: .continuous))
        }
        .buttonStyle(StripControlStyle(
            cornerRadius: metrics.innerCornerRadius - 1,
            isHighlighted: isHighlighted,
            isHovered: isHovered,
            accent: accent,
            prominence: followUp.isPrimary ? 1.4 : 1
        ))
        .background {
            if followUp.isPrimary {
                RoundedRectangle(cornerRadius: metrics.innerCornerRadius - 1, style: .continuous)
                    .fill(accent.opacity(0.14))
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityLabel(followUp.title)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}
