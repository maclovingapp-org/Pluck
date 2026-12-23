import SwiftUI

/// A static rendering of the Quick Strip for Settings previews. Uses the same metrics
/// and surfaces as the live strip but never runs actions.
struct QuickStripPreview: View {
    let actions: ResolvedActions
    var metrics: QuickStripMetrics = .standard
    var accent: Color = .accentColor
    var highlightedIndex: Int?

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: metrics.beadSpacing) {
                HStack(spacing: metrics.buttonSpacing) {
                    if actions.strip.isEmpty {
                        Text("No actions for this text")
                            .font(.system(size: metrics.labelFontSize - 1))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: metrics.buttonHeight)
                    }
                    ForEach(Array(actions.strip.enumerated()), id: \.element.id) { index, action in
                        Image(systemName: action.descriptor.symbol)
                            .font(.system(size: metrics.symbolSize, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: metrics.buttonWidth, height: metrics.buttonHeight)
                            .background {
                                if highlightedIndex == index {
                                    RoundedRectangle(cornerRadius: metrics.innerCornerRadius, style: .continuous)
                                        .strokeBorder(accent, lineWidth: 2)
                                }
                            }
                            .help(action.descriptor.title)
                            .accessibilityLabel(action.descriptor.title)
                    }
                }
                .padding(metrics.inset)
                .frame(height: metrics.stripHeight)
                .pluckSurface(RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))

                if actions.hasShelf {
                    Image(systemName: "ellipsis")
                        .font(.system(size: metrics.symbolSize - 1, weight: .bold))
                        .frame(width: metrics.beadDiameter, height: metrics.beadDiameter)
                        .pluckSurface(Circle())
                        .accessibilityLabel("More actions: \(actions.shelfActions.count)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Strip preview")
    }
}
