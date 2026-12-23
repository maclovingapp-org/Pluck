import CoreGraphics

/// Turns raw Accessibility geometry into a trustworthy anchor in AppKit coordinates.
/// Rejects bounds that applications commonly get wrong: zero rects, rects at the origin
/// placeholder, rects that do not touch any display, and absurdly large rects.
struct SelectionGeometryResolver: Sendable {
    var coordinateSpace: ScreenCoordinateSpace
    var displays: [DisplayGeometry]

    /// Raw bounds in Accessibility coordinates as reported by the target application.
    struct RawGeometry: Sendable, Equatable {
        var selectionBounds: CGRect?
        var firstLineBounds: CGRect?
        var lastLineBounds: CGRect?
        var caretBounds: CGRect?
    }

    func anchor(for raw: RawGeometry, pointer: CGPoint) -> SelectionAnchor {
        if let bounds = raw.selectionBounds.flatMap(validated) {
            return .selection(
                bounds: bounds,
                firstLine: raw.firstLineBounds.flatMap(validated),
                lastLine: raw.lastLineBounds.flatMap(validated)
            )
        }
        if let caret = raw.caretBounds.flatMap({ validated($0, allowZeroWidth: true) }) {
            return .caret(caret)
        }
        return .pointer(pointer)
    }

    /// Returns the AppKit rect if the Accessibility rect is believable.
    func validated(_ rect: CGRect) -> CGRect? {
        validated(rect, allowZeroWidth: false)
    }

    func validated(_ rect: CGRect, allowZeroWidth: Bool) -> CGRect? {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite else { return nil }
        guard rect.height > 0.5, rect.width >= 0, allowZeroWidth || rect.width > 0.5 else { return nil }
        // Many apps report {0,0,0,0} or a stub at the origin when bounds are unknown.
        if rect.origin == .zero, rect.width < 2 || rect.height < 2 { return nil }
        let converted = coordinateSpace.appKitRect(fromAccessibility: rect)
        guard let display = displays.first(where: { $0.frame.intersects(converted.insetBy(dx: -1, dy: -1)) }) else {
            return nil
        }
        // A selection taller than its display is almost certainly bogus (whole document bounds).
        guard converted.height <= display.frame.height * 1.5, converted.width <= display.frame.width * 1.5 else {
            return nil
        }
        return converted
    }
}
