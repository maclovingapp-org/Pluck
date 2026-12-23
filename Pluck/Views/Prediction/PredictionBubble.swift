import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class PredictionBubbleModel {
    var text = ""
    var acceptHint = ""
    var accent: AccentChoice = .system
    var isVisible = false
    var onAccept: (() -> Void)?
}

/// The suggestion bubble shown under the insertion point. It never takes focus, so
/// typing continues in the app; a click or the accept shortcut inserts the words.
@MainActor
final class PredictionBubbleController {
    static let height: CGFloat = 26
    private static let margin: CGFloat = 8

    let model = PredictionBubbleModel()
    private var panel: QuickStripPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Shows the bubble below `caret` (AppKit coordinates), or above it near the bottom of
    /// the screen.
    func show(text: String, acceptHint: String, caret: CGRect, accent: AccentChoice, appearance: ColorSchemePreference) {
        let panel = ensurePanel()
        model.text = text
        model.acceptHint = acceptHint
        model.accent = accent
        panel.appearance = switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }

        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let hintFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let width = ceil(22 + TextMeasurement.width(of: text, font: font) + 10 + TextMeasurement.width(of: acceptHint, font: hintFont) + 16 + 12)
        let size = CGSize(width: min(width, 420), height: Self.height)

        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: caret.midX, y: caret.midY)) } ?? NSScreen.main
        let visible = (screen?.visibleFrame ?? .zero).insetBy(dx: 4, dy: 4)
        var origin = CGPoint(x: caret.minX - 10, y: caret.minY - 4 - size.height)
        if origin.y < visible.minY { origin.y = caret.maxY + 4 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)

        let frame = CGRect(origin: origin, size: size).insetBy(dx: -Self.margin, dy: -Self.margin)
        panel.setFrame(frame, display: true)
        if !panel.isVisible {
            model.isVisible = false
            panel.orderFrontRegardless()
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.model.isVisible = true
            }
        }
        panel.setAccessibilityLabel("Prediction: \(text)")
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        model.isVisible = false
        panel.orderOut(nil)
    }

    private func ensurePanel() -> QuickStripPanel {
        if let panel { return panel }
        let panel = QuickStripPanel()
        let hosting = QuickStripHostingView(rootView: PredictionBubbleView(model: model))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setAccessibilityRole(.popover)
        self.panel = panel
        return panel
    }
}

struct PredictionBubbleView: View {
    @Bindable var model: PredictionBubbleModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            model.onAccept?()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "apple.intelligence")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 11))
                    .accessibilityHidden(true)
                Text(model.text)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(model.acceptHint)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .accessibilityLabel("Press \(model.acceptHint) to accept")
            }
            .padding(.horizontal, 10)
            .frame(height: PredictionBubbleController.height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pluckSurface(Capsule())
        .help("Insert this suggestion")
        .opacity(model.isVisible ? 1 : 0)
        .offset(y: model.isVisible || reduceMotion ? 0 : -3)
        .animation(.easeOut(duration: 0.12), value: model.isVisible)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
