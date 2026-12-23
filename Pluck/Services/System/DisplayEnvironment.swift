import AppKit

/// Snapshot of the current display arrangement, read from `NSScreen`.
@MainActor
enum DisplayEnvironment {
    static var displays: [DisplayGeometry] {
        NSScreen.screens.map {
            DisplayGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame, backingScaleFactor: $0.backingScaleFactor)
        }
    }

    /// `NSScreen.screens[0]` is always the primary display (the one with the menu bar).
    static var coordinateSpace: ScreenCoordinateSpace {
        ScreenCoordinateSpace(primaryDisplayHeight: NSScreen.screens.first?.frame.height ?? 0)
    }

    static var geometryResolver: SelectionGeometryResolver {
        SelectionGeometryResolver(coordinateSpace: coordinateSpace, displays: displays)
    }
}
