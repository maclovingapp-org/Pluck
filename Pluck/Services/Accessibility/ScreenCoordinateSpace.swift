import CoreGraphics

/// Converts between the two global coordinate systems macOS uses.
///
/// * Accessibility and Core Graphics (Quartz display services, `CGEvent`) use a
///   top-left origin at the primary display’s top-left corner, with Y growing downward.
/// * AppKit (`NSScreen`, `NSWindow`, `NSEvent.mouseLocation`) uses a bottom-left origin
///   at the primary display’s bottom-left corner, with Y growing upward.
///
/// Both share the same X axis and unit (points), so conversion only flips Y around the
/// primary display’s height. Secondary displays above or left of the primary display
/// simply have negative coordinates in one or both systems; the flip still holds.
/// This is the only place in Pluck that performs this conversion.
struct ScreenCoordinateSpace: Sendable, Equatable {
    /// Height of the primary display (the one containing the menu bar), in points.
    var primaryDisplayHeight: CGFloat

    func appKitRect(fromAccessibility rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryDisplayHeight - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    func accessibilityRect(fromAppKit rect: CGRect) -> CGRect {
        // The transform is its own inverse.
        appKitRect(fromAccessibility: rect)
    }

    func appKitPoint(fromAccessibility point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    func accessibilityPoint(fromAppKit point: CGPoint) -> CGPoint {
        appKitPoint(fromAccessibility: point)
    }
}

/// A display's geometry in AppKit coordinates.
struct DisplayGeometry: Sendable, Equatable {
    var frame: CGRect
    var visibleFrame: CGRect
    var backingScaleFactor: CGFloat
}
