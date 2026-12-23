import AppKit
import SwiftUI

/// Owns the single Quick Strip panel for the life of the app: positioning, sizing,
/// presentation, key focus and dismissal. The panel is created once and reused, so
/// there is nothing to leak between selections.
@MainActor
final class QuickStripPanelController {
    let model: QuickStripModel
    var keyHandler: ((NSEvent) -> Bool)? {
        didSet { panel?.keyHandler = keyHandler }
    }

    private var panel: QuickStripPanel?
    private var hostingView: QuickStripHostingView<QuickStripRootView>?
    private var shareCoordinator: SharePickerCoordinator?
    private(set) var placement: QuickStripPlacement.Result?
    /// Screen frame of the strip row (main strip plus bead), AppKit coordinates.
    private var stripFrame: CGRect = .zero
    private var canvasFrame: CGRect = .zero

    init(model: QuickStripModel) {
        self.model = model
    }

    var isVisible: Bool { panel?.isVisible ?? false }
    var isKey: Bool { panel?.isKeyWindow ?? false }
    var panelWindowNumber: Int? { panel?.windowNumber }

    func applyAppearance(_ preference: ColorSchemePreference) {
        let appearance: NSAppearance? = switch preference {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        ensurePanel().appearance = appearance
    }

    // MARK: - Presentation

    /// Positions and shows the strip for the model's current actions.
    @discardableResult
    func present(anchor: SelectionAnchor, pointer: CGPoint, preference: PlacementPreference, keyboard: Bool) -> Bool {
        let panel = ensurePanel()
        let metrics = model.metrics
        let actionCount = model.showsMessage ? 0 : model.actions.strip.count
        let suggestions = model.showsMessage ? [] : model.chipLabels
        var rowSize = QuickStripLayout.stripRowSize(actionCount: actionCount, hasOverflow: model.showsOverflow, metrics: metrics)
        model.mainStripWidth = stripWidth(actionCount: actionCount, chips: suggestions)
        rowSize.width += model.mainStripWidth - QuickStripLayout.mainStripWidth(actionCount: actionCount, metrics: metrics)
        if model.showsMessage {
            let width = messageWidth()
            model.mainStripWidth = width
            rowSize.width = width
        }

        guard let result = QuickStripPlacement().place(
            stripSize: rowSize,
            anchor: anchor,
            pointer: pointer,
            displays: DisplayEnvironment.displays,
            preference: preference
        ) else { return false }

        placement = result
        stripFrame = result.stripFrame
        model.edge = result.edge
        model.presentationID += 1
        model.hasEntered = false
        model.threadVisible = false
        model.isDismissing = false
        applyLayout()

        panel.allowsKeyboardFocus = keyboard
        Self.restoreOpacity(of: panel)
        hostingView?.layoutSubtreeIfNeeded()
        if keyboard {
            // Keystrokes are routed to the active app, so keyboard control (always an
            // explicit shortcut press) activates Pluck. Activation goes back to the
            // source app when the strip closes.
            activateForKeyboard()
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }

        let presentation = model.presentationID
        Task { @MainActor [weak self] in
            // Let the collapsed initial state render once, then play the entrance.
            await Task.yield()
            guard let self, self.model.presentationID == presentation else { return }
            self.model.threadVisible = true
            self.model.hasEntered = true
            try? await Task.sleep(for: .milliseconds(190))
            guard self.model.presentationID == presentation else { return }
            self.model.threadVisible = false
        }
        return true
    }

    /// Recomputes the panel frame after content changes (results, shelf, confirmation).
    func updateLayout(shelfExpanded: Bool? = nil) {
        guard placement != nil else { return }
        if model.showsMessage {
            model.mainStripWidth = messageWidth()
        } else {
            model.mainStripWidth = stripWidth(actionCount: model.actions.strip.count, chips: model.chipLabels)
        }
        applyLayout(shelfExpanded: shelfExpanded)
    }

    func enterKeyboardMode() {
        guard let panel else { return }
        panel.allowsKeyboardFocus = true
        activateForKeyboard()
        panel.makeKeyAndOrderFront(nil)
    }

    /// True when keyboard mode brought Pluck forward from another app, so closing the
    /// strip must hand focus back even if a Settings window is open behind that app.
    private var activatedForKeyboard = false

    private func activateForKeyboard() {
        if !NSApp.isActive { activatedForKeyboard = true }
        NSApp.activate()
    }

    /// Whether keyboard mode activated Pluck; reading it clears it.
    func consumeKeyboardActivation() -> Bool {
        defer { activatedForKeyboard = false }
        return activatedForKeyboard
    }

    /// Returns activation to the app that owns the selection.
    func returnFocus(to processIdentifier: pid_t) {
        guard processIdentifier > 0, processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        ApplicationProcessResolver.activate(processIdentifier: processIdentifier)
    }

    /// Hides the panel at once, returning keyboard focus to the source application.
    func hideImmediately() {
        guard let panel, panel.isVisible else { return }
        model.presentationID += 1
        panel.orderOut(nil)
        panel.allowsKeyboardFocus = false
    }

    /// Re-shows the panel without key focus at its last position (after an action that
    /// needed the source app to be key).
    func reshowWithoutFocus() {
        guard let panel, placement != nil else { return }
        panel.allowsKeyboardFocus = false
        model.isDismissing = false
        model.hasEntered = true
        Self.restoreOpacity(of: panel)
        applyLayout()
        panel.orderFrontRegardless()
    }

    /// Ends a window fade still in flight (a new selection arrived while closing) and shows
    /// the panel fully.
    private static func restoreOpacity(of panel: NSPanel) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
    }

    func dismiss(animated: Bool, completion: @escaping @MainActor () -> Void) {
        guard let panel, panel.isVisible else {
            completion()
            return
        }
        let presentation = model.presentationID
        model.isDismissing = true
        if animated {
            // Fading the window, not the SwiftUI content, keeps the Liquid Glass intact
            // while it goes; a view opacity would flatten the material for the fade.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = PluckMotion.dismissDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }
        }
        Task { @MainActor [weak self] in
            if animated {
                try? await Task.sleep(for: .milliseconds(Int(PluckMotion.dismissDuration * 1000)))
            }
            guard let self else { return }
            if self.model.presentationID == presentation {
                panel.orderOut(nil)
                panel.allowsKeyboardFocus = false
                self.placement = nil
            }
            completion()
        }
    }

    // MARK: - Hit testing

    /// Screen rects of visible content (strip row and shelf), for outside-click and
    /// pointer-away decisions. The transparent margin does not count.
    var contentRects: [CGRect] {
        guard isVisible else { return [] }
        let metrics = model.metrics
        var rowWidth = model.mainStripWidth
        if model.showsOverflow { rowWidth += metrics.beadSpacing + metrics.beadDiameter }
        let row = CGRect(x: stripFrame.minX, y: stripFrame.minY, width: rowWidth, height: metrics.stripHeight)
        if let rewrite = model.rewrite {
            let size = QuickStripLayout.rewriteCardSize(rewrite, metrics: metrics)
            let cardY = model.edge == .above ? row.maxY + metrics.shelfSpacing : row.minY - metrics.shelfSpacing - model.shelfHeight
            return [row, CGRect(x: stripFrame.minX, y: cardY, width: size.width, height: model.shelfHeight)]
        }
        guard model.isShelfExpanded else { return [row] }
        let shelfY = model.edge == .above ? row.maxY + metrics.shelfSpacing : row.minY - metrics.shelfSpacing - model.shelfHeight
        let shelf = CGRect(x: canvasFrame.minX, y: shelfY, width: metrics.shelfWidth, height: model.shelfHeight)
        return [row, shelf]
    }

    func contains(screenPoint point: CGPoint) -> Bool {
        contentRects.contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
    }

    func distance(from point: CGPoint) -> CGFloat {
        let rects = contentRects
        guard let first = rects.first else { return .infinity }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }
        let dx = max(union.minX - point.x, 0, point.x - union.maxX)
        let dy = max(union.minY - point.y, 0, point.y - union.maxY)
        return hypot(dx, dy)
    }

    // MARK: - Share

    func presentSharePicker(text: String, completion: @escaping @MainActor (Bool) -> Void) {
        guard let hostingView else {
            completion(false)
            return
        }
        let picker = NSSharingServicePicker(items: [text])
        let coordinator = SharePickerCoordinator { [weak self] chosen in
            self?.shareCoordinator = nil
            completion(chosen)
        }
        shareCoordinator = coordinator
        picker.delegate = coordinator
        let metrics = model.metrics
        // NSHostingView is flipped: y grows downward from the top of the panel.
        let stripTop = model.edge == .above
            ? model.panelSize.height - metrics.canvasMargin - metrics.stripHeight
            : metrics.canvasMargin
        let rect = NSRect(x: metrics.canvasMargin + model.stripOffsetX, y: stripTop, width: model.mainStripWidth, height: metrics.stripHeight)
        picker.show(relativeTo: rect, of: hostingView, preferredEdge: model.edge == .above ? .maxY : .minY)
    }

    // MARK: - Private

    private func ensurePanel() -> QuickStripPanel {
        if let panel { return panel }
        let panel = QuickStripPanel()
        let hosting = QuickStripHostingView(rootView: QuickStripRootView(model: model))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.keyHandler = keyHandler
        self.panel = panel
        self.hostingView = hosting
        return panel
    }

    private func stripWidth(actionCount: Int, chips: [String]) -> CGFloat {
        var width = QuickStripLayout.mainStripWidth(actionCount: actionCount, suggestions: chips, metrics: model.metrics)
        if model.proofreadOffer != nil, !model.showsMessage { width += QuickStripLayout.offerSymbolWidth }
        return width
    }

    private func messageWidth() -> CGFloat {
        let followUps = model.visibleFollowUps
        let title = model.confirmation?.title ?? model.result?.title ?? model.feedback?.message ?? ""
        let detail = model.confirmation?.detail ?? model.result?.detail
        return QuickStripLayout.resultWidth(title: title, detail: detail, followUps: followUps, metrics: model.metrics)
    }

    /// Sizes the panel around the strip row plus the accessory area (caption or shelf),
    /// keeping the strip fixed on screen and everything inside the visible frame.
    private func applyLayout(shelfExpanded: Bool? = nil) {
        let isShelfExpanded = shelfExpanded ?? model.isShelfExpanded
        let showsOverflow = model.actions.hasShelf && !isShelfExpanded && !model.showsMessage
        guard let placement, let panel else { return }
        let metrics = model.metrics
        let visible = placement.display.visibleFrame.insetBy(dx: 4, dy: 4)

        var rowWidth = model.mainStripWidth
        if showsOverflow { rowWidth += metrics.beadSpacing + metrics.beadDiameter }
        // Keep the row on screen if it grew (results are wider than actions).
        if stripFrame.minX + rowWidth > visible.maxX {
            stripFrame.origin.x = max(visible.minX, visible.maxX - rowWidth)
        }
        stripFrame.size.width = rowWidth

        var accessoryHeight = metrics.captionHeight
        var accessoryWidth: CGFloat = 0
        if let rewrite = model.rewrite {
            let natural = QuickStripLayout.rewriteCardSize(rewrite, metrics: metrics)
            let available = model.edge == .above
                ? visible.maxY - stripFrame.maxY - metrics.shelfSpacing
                : stripFrame.minY - metrics.shelfSpacing - visible.minY
            model.shelfHeight = max(min(natural.height, available), min(natural.height, 96))
            accessoryHeight = model.shelfHeight
            accessoryWidth = natural.width
            // The card hangs from the strip's leading edge; keep both on screen.
            if stripFrame.minX + natural.width > visible.maxX {
                stripFrame.origin.x = max(visible.minX, visible.maxX - natural.width)
            }
        } else if isShelfExpanded {
            let natural = QuickStripLayout.shelfSize(groups: model.actions.shelf, metrics: metrics)
            let available = model.edge == .above
                ? visible.maxY - stripFrame.maxY - metrics.shelfSpacing
                : stripFrame.minY - metrics.shelfSpacing - visible.minY
            model.shelfHeight = max(min(natural.height, available), min(natural.height, 120))
            accessoryHeight = model.shelfHeight
            accessoryWidth = natural.width
        }

        let canvasWidth = max(rowWidth, accessoryWidth)
        var canvasX = stripFrame.minX
        if canvasX + canvasWidth > visible.maxX {
            canvasX = max(visible.minX, visible.maxX - canvasWidth)
        }
        let canvasHeight = metrics.stripHeight + metrics.shelfSpacing + accessoryHeight
        let canvasY = model.edge == .above ? stripFrame.minY : stripFrame.maxY - canvasHeight
        canvasFrame = CGRect(x: canvasX, y: canvasY, width: canvasWidth, height: canvasHeight)
        model.stripOffsetX = stripFrame.minX - canvasX

        let margin = metrics.canvasMargin
        let frame = canvasFrame.insetBy(dx: -margin, dy: -margin)
        model.panelSize = frame.size
        panel.setFrame(frame, display: true)
    }
}
