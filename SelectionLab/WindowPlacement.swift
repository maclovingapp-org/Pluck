import AppKit

/// Moves the Selection Lab window between displays and to visible-frame edges so the
/// strip's clamping can be exercised on any arrangement.
@MainActor
enum WindowPlacement {
    enum Corner {
        case topLeft, topRight, bottomLeft, bottomRight, center
    }

    static var window: NSWindow? {
        NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey }
    }

    static func moveToNextDisplay() {
        guard let window, let current = window.screen, NSScreen.screens.count > 1,
              let index = NSScreen.screens.firstIndex(of: current) else { return }
        let next = NSScreen.screens[(index + 1) % NSScreen.screens.count]
        var frame = window.frame
        frame.origin.x = next.visibleFrame.midX - frame.width / 2
        frame.origin.y = next.visibleFrame.midY - frame.height / 2
        window.setFrame(frame, display: true, animate: true)
    }

    static func snap(to corner: Corner) {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        switch corner {
        case .topLeft: frame.origin = CGPoint(x: visible.minX, y: visible.maxY - frame.height)
        case .topRight: frame.origin = CGPoint(x: visible.maxX - frame.width, y: visible.maxY - frame.height)
        case .bottomLeft: frame.origin = CGPoint(x: visible.minX, y: visible.minY)
        case .bottomRight: frame.origin = CGPoint(x: visible.maxX - frame.width, y: visible.minY)
        case .center: frame.origin = CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        }
        window.setFrame(frame, display: true, animate: true)
    }

    static var displaySummary: String {
        NSScreen.screens.enumerated().map { index, screen in
            let f = screen.frame
            return "Display \(index + 1): \(Int(f.width))×\(Int(f.height)) at (\(Int(f.minX)), \(Int(f.minY))) @\(Int(screen.backingScaleFactor))x"
        }.joined(separator: "   ")
    }
}
