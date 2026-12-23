import SwiftUI

/// The signature detail: a fine luminous line that the actions appear to gather out of.
/// It draws across the strip edge nearest the selection and fades once the strip lands.
struct SelectionThreadView: View {
    let isVisible: Bool
    let accent: Color

    var body: some View {
        Capsule()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: accent.opacity(0), location: 0),
                        .init(color: accent.opacity(0.85), location: 0.22),
                        .init(color: .white.opacity(0.95), location: 0.5),
                        .init(color: accent.opacity(0.85), location: 0.78),
                        .init(color: accent.opacity(0), location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1.5)
            .scaleEffect(x: isVisible ? 1 : 0.08, y: 1, anchor: .center)
            .opacity(isVisible ? 1 : 0)
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
