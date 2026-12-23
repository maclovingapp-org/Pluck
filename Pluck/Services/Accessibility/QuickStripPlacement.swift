import CoreGraphics

/// Chooses where the Quick Strip goes. All inputs and outputs are AppKit coordinates.
struct QuickStripPlacement: Sendable {
    enum Edge: Sendable, Equatable {
        /// Strip sits above the selection; the shelf grows upward, away from the text.
        case above
        /// Strip sits below the selection; the shelf grows downward.
        case below
    }

    struct Result: Sendable, Equatable {
        var stripFrame: CGRect
        var edge: Edge
        var display: DisplayGeometry
    }

    /// Clearance between the selection and the strip.
    var gap: CGFloat = 8
    /// Minimum distance from the display’s visible edges.
    var margin: CGFloat = 6

    func place(
        stripSize: CGSize,
        anchor: SelectionAnchor,
        pointer: CGPoint,
        displays: [DisplayGeometry],
        preference: PlacementPreference
    ) -> Result? {
        let referencePoint: CGPoint
        let aboveReference: CGRect
        let belowReference: CGRect

        switch anchor {
        case .selection(let bounds, let firstLine, let lastLine):
            aboveReference = firstLine ?? bounds
            belowReference = lastLine ?? bounds
            referencePoint = CGPoint(x: bounds.midX, y: bounds.midY)
        case .caret(let rect):
            aboveReference = rect
            belowReference = rect
            referencePoint = CGPoint(x: rect.midX, y: rect.midY)
        case .pointer(let point):
            // Leave room for the pointer itself so the strip never sits under it.
            let pointerBox = CGRect(x: point.x - 1, y: point.y - 12, width: 2, height: 24)
            aboveReference = pointerBox
            belowReference = pointerBox
            referencePoint = point
        }

        guard let display = Self.display(containing: referencePoint, in: displays)
            ?? Self.display(containing: pointer, in: displays)
            ?? displays.first else { return nil }
        let visible = display.visibleFrame.insetBy(dx: margin, dy: margin)

        // Horizontal position: follow the pointer across a wide selection, otherwise center.
        let horizontalSpan: CGRect = aboveReference
        var centerX = horizontalSpan.midX
        if case .selection = anchor, horizontalSpan.width > stripSize.width,
           pointer.x >= horizontalSpan.minX, pointer.x <= horizontalSpan.maxX {
            centerX = pointer.x
        }
        var x = centerX - stripSize.width / 2
        x = Self.clamp(x, lower: visible.minX, upper: visible.maxX - stripSize.width)

        let aboveY = aboveReference.maxY + gap
        let belowY = belowReference.minY - gap - stripSize.height
        let fitsAbove = aboveY + stripSize.height <= visible.maxY
        let fitsBelow = belowY >= visible.minY

        let edge: Edge
        switch preference {
        case .automatic, .above:
            edge = fitsAbove || !fitsBelow ? .above : .below
        case .below:
            edge = fitsBelow || !fitsAbove ? .below : .above
        }

        var y = edge == .above ? aboveY : belowY
        y = Self.clamp(y, lower: visible.minY, upper: visible.maxY - stripSize.height)
        let frame = CGRect(x: x, y: y, width: stripSize.width, height: stripSize.height)
        return Result(stripFrame: Self.pixelAligned(frame, scale: display.backingScaleFactor), edge: edge, display: display)
    }

    static func display(containing point: CGPoint, in displays: [DisplayGeometry]) -> DisplayGeometry? {
        displays.first { $0.frame.contains(point) }
    }

    static func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard upper >= lower else { return lower }
        return min(max(value, lower), upper)
    }

    /// Snaps the origin to the display’s pixel grid so hairlines stay crisp.
    static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let factor = max(scale, 1)
        return CGRect(
            x: (rect.origin.x * factor).rounded() / factor,
            y: (rect.origin.y * factor).rounded() / factor,
            width: rect.width,
            height: rect.height
        )
    }

    /// Frame for the panel when the shelf is shown, keeping the strip fixed on screen.
    /// Returns the strip's offset within the expanded canvas.
    static func expandedCanvas(
        stripFrame: CGRect,
        shelfSize: CGSize,
        spacing: CGFloat,
        edge: Edge,
        visibleFrame: CGRect
    ) -> (canvas: CGRect, stripOrigin: CGPoint) {
        let width = max(stripFrame.width, shelfSize.width)
        var canvasX = stripFrame.minX
        if canvasX + width > visibleFrame.maxX {
            canvasX = max(visibleFrame.minX, visibleFrame.maxX - width)
        }
        let height = stripFrame.height + spacing + shelfSize.height
        let canvasY = edge == .above ? stripFrame.minY : stripFrame.maxY - height
        let canvas = CGRect(x: canvasX, y: canvasY, width: width, height: height)
        // Strip origin inside the canvas, in a top-left oriented (SwiftUI) space.
        let stripX = stripFrame.minX - canvasX
        let stripY = edge == .above ? height - stripFrame.height : 0
        return (canvas, CGPoint(x: stripX, y: stripY))
    }
}
