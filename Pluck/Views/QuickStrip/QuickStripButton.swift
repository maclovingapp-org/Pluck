import SwiftUI

/// Visual states shared by every control inside Pluck's floating surfaces.
struct StripControlStyle: ButtonStyle {
    var cornerRadius: CGFloat
    var isHighlighted: Bool
    var isHovered: Bool
    var isDimmed = false
    var accent: Color
    var prominence: Double = 1

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pluckReducesMotion) private var reducesMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .foregroundStyle(isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .background {
                shape.fill(fill(pressed: configuration.isPressed))
            }
            .overlay {
                if isHighlighted {
                    shape.strokeBorder(accent, lineWidth: contrast == .increased ? 2.5 : 2)
                }
            }
            // Under Reduce Motion the press shows as the fill alone, without the scale.
            .scaleEffect(configuration.isPressed && !reducesMotion ? 0.93 : 1)
            .animation(PluckMotion.press, value: configuration.isPressed)
            .animation(PluckMotion.hover, value: isHovered)
    }

    private func fill(pressed: Bool) -> Color {
        if pressed { return Color.primary.opacity(0.16 * prominence) }
        if isHighlighted { return accent.opacity(0.16) }
        if isHovered { return Color.primary.opacity(0.09 * prominence) }
        return .clear
    }
}

/// One icon-only action in the compact strip.
struct QuickStripButton: View {
    let action: ResolvedAction
    let index: Int
    let metrics: QuickStripMetrics
    let isHighlighted: Bool
    let isBusy: Bool
    let isDimmed: Bool
    let hasEntered: Bool
    let reducesMotion: Bool
    let edge: QuickStripPlacement.Edge
    let accent: Color
    let onPerform: () -> Void
    let onHover: (Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onPerform) {
            ZStack {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: action.descriptor.symbol)
                        .font(.system(size: metrics.symbolSize, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .imageScale(.medium)
                }
            }
            .frame(width: metrics.buttonWidth, height: metrics.buttonHeight)
            .contentShape(RoundedRectangle(cornerRadius: metrics.innerCornerRadius, style: .continuous))
        }
        .buttonStyle(StripControlStyle(
            cornerRadius: metrics.innerCornerRadius,
            isHighlighted: isHighlighted,
            isHovered: isHovered,
            isDimmed: isDimmed,
            accent: accent
        ))
        .disabled(isDimmed)
        .onHover { hovering in
            isHovered = hovering
            onHover(hovering)
        }
        .help(action.descriptor.title)
        .accessibilityLabel(action.descriptor.title)
        .accessibilityHint(action.descriptor.accessibilityHint)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        // Signature entrance: icons gather out of the selection thread.
        .opacity(hasEntered ? 1 : 0)
        .scaleEffect(hasEntered || reducesMotion ? 1 : 0.72, anchor: edge == .above ? .bottom : .top)
        .offset(y: hasEntered || reducesMotion ? 0 : (edge == .above ? 5 : -5))
        .animation(
            reducesMotion ? .easeOut(duration: 0.1) : .timingCurve(0.2, 0.85, 0.3, 1, duration: 0.15).delay(0.02 + Double(index) * 0.012),
            value: hasEntered
        )
    }
}

/// A labeled action row in the Action Shelf.
struct ShelfItemButton: View {
    let action: ResolvedAction
    let metrics: QuickStripMetrics
    let isHighlighted: Bool
    let isBusy: Bool
    let accent: Color
    let onPerform: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onPerform) {
            HStack(spacing: 7) {
                Group {
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: action.descriptor.symbol)
                            .font(.system(size: metrics.labelFontSize - 0.5, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                .frame(width: 18)
                Text(action.descriptor.title)
                    .font(.system(size: metrics.labelFontSize - 0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if action.descriptor.leavesDevice {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: metrics.shelfRowHeight)
            .contentShape(RoundedRectangle(cornerRadius: metrics.shelfItemCornerRadius, style: .continuous))
        }
        .buttonStyle(StripControlStyle(
            cornerRadius: metrics.shelfItemCornerRadius,
            isHighlighted: isHighlighted,
            isHovered: isHovered,
            accent: accent
        ))
        .onHover { isHovered = $0 }
        .help(action.descriptor.summary)
        .accessibilityLabel(action.descriptor.title)
        .accessibilityHint(action.descriptor.accessibilityHint)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}

/// A spelling correction shown as a word at the front of the strip. Choosing it replaces
/// the misspelled selection.
struct SuggestionChip: View {
    let word: String
    let index: Int
    let metrics: QuickStripMetrics
    let isHighlighted: Bool
    let isDimmed: Bool
    let hasEntered: Bool
    let reducesMotion: Bool
    let edge: QuickStripPlacement.Edge
    let accent: Color
    let onApply: () -> Void
    let onHover: (Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onApply) {
            Text(word)
                .font(.system(size: metrics.labelFontSize + 1, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, QuickStripLayout.suggestionHorizontalPadding)
                .frame(height: metrics.buttonHeight)
                .contentShape(RoundedRectangle(cornerRadius: metrics.innerCornerRadius, style: .continuous))
        }
        .buttonStyle(StripControlStyle(
            cornerRadius: metrics.innerCornerRadius,
            isHighlighted: isHighlighted,
            isHovered: isHovered,
            isDimmed: isDimmed,
            accent: accent
        ))
        .disabled(isDimmed)
        .onHover { hovering in
            isHovered = hovering
            onHover(hovering)
        }
        .help("Replace with “\(word)”")
        .accessibilityLabel("Replace with \(word)")
        .accessibilityHint("Spelling suggestion. Corrects the selected word.")
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .opacity(hasEntered ? 1 : 0)
        .scaleEffect(hasEntered || reducesMotion ? 1 : 0.72, anchor: edge == .above ? .bottom : .top)
        .offset(y: hasEntered || reducesMotion ? 0 : (edge == .above ? 5 : -5))
        .animation(
            reducesMotion ? .easeOut(duration: 0.1) : .timingCurve(0.2, 0.85, 0.3, 1, duration: 0.15).delay(0.02 + Double(index) * 0.012),
            value: hasEntered
        )
    }
}
