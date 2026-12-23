import AppKit

/// Measures single-line labels so panel geometry can be computed before SwiftUI lays out.
enum TextMeasurement {
    @MainActor
    static func width(of text: String, font: NSFont) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        return ceil((text as NSString).size(withAttributes: attributes).width)
    }
}
