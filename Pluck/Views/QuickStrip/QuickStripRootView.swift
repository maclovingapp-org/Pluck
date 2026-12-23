import SwiftUI

/// Root of the floating panel. All related glass shapes live in one
/// `GlassEffectContainer`. Glass that appears or disappears (the overflow bead, the shelf,
/// the rewrite card, the caption) materializes in place rather than fading, and the panel
/// closes with a window fade so the glass is never flattened by a view opacity.
struct QuickStripRootView: View {
    @Bindable var model: QuickStripModel
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var metrics: QuickStripMetrics { model.metrics }
    private var accent: Color { model.accent.color }
    private var reducesMotion: Bool { systemReduceMotion || model.reducesMotion || DeveloperOverrides.reduceMotion }

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            VStack(alignment: .leading, spacing: metrics.shelfSpacing) {
                if model.edge == .above {
                    accessory
                    stripRow
                } else {
                    stripRow
                    accessory
                }
            }
        }
        .padding(metrics.canvasMargin)
        .frame(
            width: model.panelSize.width,
            height: model.panelSize.height,
            alignment: model.edge == .above ? .bottomLeading : .topLeading
        )
        .scaleEffect(model.isDismissing && !reducesMotion ? 0.98 : 1, anchor: model.edge == .above ? .bottom : .top)
        .animation(.easeIn(duration: PluckMotion.dismissDuration), value: model.isDismissing)
        .environment(\.pluckReducesMotion, reducesMotion)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pluck actions")
    }

    // MARK: - Strip row

    private var stripRow: some View {
        HStack(spacing: metrics.beadSpacing) {
            mainStrip
            if model.showsOverflow {
                overflowBead
            }
        }
        .padding(.leading, model.stripOffsetX)
        .frame(height: metrics.stripHeight)
    }

    private var threadAnchor: UnitPoint { model.edge == .above ? .bottom : .top }

    private var mainStrip: some View {
        HStack(spacing: metrics.buttonSpacing) {
            if model.showsMessage {
                QuickStripMessageView(
                    feedback: model.feedback,
                    result: model.result,
                    confirmation: model.confirmation,
                    followUps: model.visibleFollowUps,
                    highlightedFollowUp: highlightedFollowUpIndex,
                    metrics: metrics,
                    accent: accent
                ) { index in
                    runFollowUp(at: index)
                }
            } else {
                if let offer = model.proofreadOffer {
                    ProofreadOfferChip(offer: offer, metrics: metrics, hasEntered: model.hasEntered, accent: accent) {
                        model.intents?.openProofreadOffer()
                    }
                }
                ForEach(Array(model.actions.suggestions.enumerated()), id: \.offset) { index, word in
                    SuggestionChip(
                        word: word,
                        index: index,
                        metrics: metrics,
                        isHighlighted: model.isKeyboardMode && model.highlight == .suggestion(index),
                        isDimmed: model.executingActionID != nil,
                        hasEntered: model.hasEntered,
                        reducesMotion: reducesMotion,
                        edge: model.edge,
                        accent: accent,
                        onApply: { model.intents?.applySuggestion(word) },
                        onHover: { hovering in
                            model.intents?.pointerHovered(hovering ? .suggestion(index) : nil)
                        }
                    )
                }
                if model.actions.hasUncorrectableMisspelling {
                    Text(ResolvedActions.noSuggestionsTitle)
                        .font(.system(size: metrics.labelFontSize + 1, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.horizontal, QuickStripLayout.suggestionHorizontalPadding + 1)
                        .frame(height: metrics.buttonHeight)
                        .accessibilityLabel("Misspelled word, no suggestions")
                        .opacity(model.hasEntered ? 1 : 0)
                }
                if !model.chipLabels.isEmpty, !model.actions.strip.isEmpty {
                    Capsule()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 1, height: metrics.buttonHeight * 0.5)
                        .padding(.horizontal, (QuickStripLayout.suggestionDividerWidth - 1) / 2)
                        .accessibilityHidden(true)
                        .opacity(model.hasEntered ? 1 : 0)
                }
                ForEach(Array(model.actions.strip.enumerated()), id: \.element.id) { index, action in
                    QuickStripButton(
                        action: action,
                        index: index + model.actions.suggestions.count,
                        metrics: metrics,
                        isHighlighted: model.isKeyboardMode && model.highlight == .strip(index),
                        isBusy: model.executingActionID == action.id,
                        isDimmed: model.executingActionID != nil && model.executingActionID != action.id,
                        hasEntered: model.hasEntered,
                        reducesMotion: reducesMotion,
                        edge: model.edge,
                        accent: accent,
                        onPerform: { model.intents?.perform(action) },
                        onHover: { hovering in
                            model.intents?.pointerHovered(hovering ? .strip(index) : nil)
                        }
                    )
                }
            }
        }
        .padding(metrics.inset)
        .frame(minWidth: model.mainStripWidth, alignment: .leading)
        .frame(height: metrics.stripHeight)
        .pluckSurface(RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous))
        .glassEffectID("strip", in: glassNamespace)
        .overlay(alignment: model.edge == .above ? .bottom : .top) {
            if !reducesMotion {
                SelectionThreadView(isVisible: model.threadVisible, accent: accent)
                    .padding(.horizontal, metrics.cornerRadius * 0.6)
                    .offset(y: model.edge == .above ? 0.5 : -0.5)
                    .animation(.easeOut(duration: model.threadVisible ? 0.09 : 0.22), value: model.threadVisible)
            }
        }
        // The pill materializes from the thread: a short vertical unfold, no bounce.
        .scaleEffect(x: 1, y: model.hasEntered || reducesMotion ? 1 : 0.16, anchor: threadAnchor)
        .opacity(model.hasEntered ? 1 : 0)
        .animation(
            reducesMotion ? .easeOut(duration: 0.1) : .timingCurve(0.22, 0.9, 0.28, 1, duration: 0.16).delay(0.02),
            value: model.hasEntered
        )
        .animation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout, value: model.showsMessage)
        .animation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout, value: model.mainStripWidth)
    }

    private var overflowBead: some View {
        Button {
            model.intents?.toggleShelf()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: metrics.symbolSize - 1, weight: .bold))
                .frame(width: metrics.beadDiameter, height: metrics.beadDiameter)
                .contentShape(Circle())
        }
        .buttonStyle(StripControlStyle(
            cornerRadius: metrics.beadDiameter / 2,
            isHighlighted: model.isKeyboardMode && model.highlight == .overflow,
            isHovered: model.hovered == .overflow,
            accent: accent
        ))
        .onHover { hovering in model.intents?.pointerHovered(hovering ? .overflow : nil) }
        .pluckSurface(Circle(), interactive: true)
        .glassEffectID("bead", in: glassNamespace)
        .glassEffectTransition(.materialize)
        .help("More Actions")
        .accessibilityLabel("More actions")
        .accessibilityHint("Opens the Action Shelf with every available action.")
        .accessibilityAddTraits(model.isKeyboardMode && model.highlight == .overflow ? .isSelected : [])
        .opacity(model.hasEntered ? 1 : 0)
        .scaleEffect(model.hasEntered || reducesMotion ? 1 : 0.5, anchor: threadAnchor)
        .animation(reducesMotion ? .easeOut(duration: 0.1) : .timingCurve(0.2, 0.85, 0.3, 1, duration: 0.15).delay(0.05), value: model.hasEntered)
    }

    // MARK: - Accessory (shelf or caption)

    @ViewBuilder
    private var accessory: some View {
        if let rewrite = model.rewrite {
            let size = QuickStripLayout.rewriteCardSize(rewrite, metrics: metrics)
            RewriteCardView(model: model, preview: rewrite, metrics: metrics, accent: accent)
                .frame(width: size.width, height: model.shelfHeight)
                .pluckSurface(RoundedRectangle(cornerRadius: metrics.shelfCornerRadius, style: .continuous))
                .glassEffectID("rewrite", in: glassNamespace)
                .glassEffectTransition(.materialize)
                .transition(.identity)
                .padding(.leading, model.stripOffsetX)
        } else if model.isShelfExpanded {
            ActionShelfView(
                groups: model.actions.shelf,
                metrics: metrics,
                edge: model.edge,
                highlight: model.isKeyboardMode ? model.highlight : nil,
                executingActionID: model.executingActionID,
                accent: accent,
                onPerform: { model.intents?.perform($0) },
                onCollapse: { model.intents?.toggleShelf() }
            )
            .frame(width: metrics.shelfWidth, height: model.shelfHeight)
            .pluckSurface(RoundedRectangle(cornerRadius: metrics.shelfCornerRadius, style: .continuous))
            .glassEffectID("shelf", in: glassNamespace)
            // The bead leaves the row as the shelf opens, so there's no partner to morph
            // from at the same time; both materialize in place instead.
            .glassEffectTransition(.materialize)
            .transition(.identity)
        } else {
            caption
                .frame(height: metrics.captionHeight)
        }
    }

    @ViewBuilder
    private var caption: some View {
        if let text = model.captionText {
            Text(text)
                .font(.system(size: metrics.labelFontSize - 1, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: metrics.captionHeight)
                .pluckSurface(Capsule())
                .glassEffectID("caption", in: glassNamespace)
                .glassEffectTransition(.materialize)
                .transition(.identity)
                .padding(.leading, model.stripOffsetX + metrics.inset)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 1)
        }
    }

    // MARK: - Helpers

    private var highlightedFollowUpIndex: Int? {
        if case .followUp(let index) = model.highlight, model.isKeyboardMode { return index }
        return nil
    }

    private func runFollowUp(at index: Int) {
        if model.confirmation != nil {
            if index == 0 {
                model.intents?.cancelPendingAction()
            } else {
                model.intents?.confirmPendingAction()
            }
            return
        }
        let followUps = model.visibleFollowUps
        guard followUps.indices.contains(index) else { return }
        model.intents?.runFollowUp(followUps[index])
    }
}
