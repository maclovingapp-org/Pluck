import CoreGraphics
import SwiftUI

/// Every dimension of the Quick Strip, derived from the interface size setting.
/// Corner radii are concentric: inner shapes use the outer radius minus the inset.
struct QuickStripMetrics: Sendable, Equatable {
    var stripHeight: CGFloat
    var buttonWidth: CGFloat
    var inset: CGFloat
    var buttonSpacing: CGFloat
    var symbolSize: CGFloat
    var cornerRadius: CGFloat
    var beadDiameter: CGFloat
    var beadSpacing: CGFloat
    var shelfWidth: CGFloat
    var shelfRowHeight: CGFloat
    var shelfSpacing: CGFloat
    var shelfCornerRadius: CGFloat
    var shelfPadding: CGFloat
    var groupHeaderHeight: CGFloat
    var captionHeight: CGFloat
    var labelFontSize: CGFloat
    /// Transparent margin around content that leaves room for the glass shadow.
    var canvasMargin: CGFloat

    var buttonHeight: CGFloat { stripHeight - inset * 2 }
    var innerCornerRadius: CGFloat { max(cornerRadius - inset, 4) }
    var shelfItemCornerRadius: CGFloat { max(shelfCornerRadius - shelfPadding, 4) }
    var shelfColumns: Int { 2 }
    var shelfMaximumHeight: CGFloat { 380 }

    static func forSize(_ size: InterfaceSize) -> QuickStripMetrics {
        switch size {
        case .compact:
            QuickStripMetrics(
                stripHeight: 40, buttonWidth: 36, inset: 4, buttonSpacing: 1, symbolSize: 14,
                cornerRadius: 13, beadDiameter: 32, beadSpacing: 6, shelfWidth: 332, shelfRowHeight: 28,
                shelfSpacing: 8, shelfCornerRadius: 16, shelfPadding: 6, groupHeaderHeight: 22,
                captionHeight: 22, labelFontSize: 12, canvasMargin: 16
            )
        case .standard:
            QuickStripMetrics(
                stripHeight: 44, buttonWidth: 40, inset: 4, buttonSpacing: 2, symbolSize: 15,
                cornerRadius: 14, beadDiameter: 36, beadSpacing: 6, shelfWidth: 360, shelfRowHeight: 30,
                shelfSpacing: 8, shelfCornerRadius: 18, shelfPadding: 6, groupHeaderHeight: 24,
                captionHeight: 24, labelFontSize: 13, canvasMargin: 18
            )
        case .comfortable:
            QuickStripMetrics(
                stripHeight: 48, buttonWidth: 44, inset: 4, buttonSpacing: 2, symbolSize: 17,
                cornerRadius: 16, beadDiameter: 40, beadSpacing: 7, shelfWidth: 400, shelfRowHeight: 34,
                shelfSpacing: 9, shelfCornerRadius: 20, shelfPadding: 7, groupHeaderHeight: 26,
                captionHeight: 26, labelFontSize: 14, canvasMargin: 20
            )
        }
    }

    static let standard = forSize(.standard)
}

/// Pluck's named motion, so the same interaction animates the same way everywhere. Every
/// trigger in the strip is a click or a key press, so springs are critically damped
/// (no overshoot); nothing here is thrown with momentum.
enum PluckMotion {
    /// Press feedback on a control.
    static let press: Animation = .smooth(duration: 0.12)
    /// Hover fills and highlight colour changes.
    static let hover: Animation = .easeOut(duration: 0.12)
    /// Content and width changes inside the strip: a result replacing the actions, a busy
    /// state, the rewrite card growing as text streams in.
    static let layout: Animation = .smooth(duration: 0.22)
    /// Opening and closing the Action Shelf.
    static let shelf: Animation = .smooth(duration: 0.3)
    /// The Reduce Motion substitute: a short fade or resize, no travel and no scale.
    static let reduced: Animation = .easeOut(duration: 0.1)
    /// Closing the strip (window fade).
    static let dismissDuration: TimeInterval = 0.11
}

private struct PluckReducesMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when the system's Reduce Motion or Pluck's own "Reduce Pluck animations" is on.
    var pluckReducesMotion: Bool {
        get { self[PluckReducesMotionKey.self] }
        set { self[PluckReducesMotionKey.self] = newValue }
    }
}
