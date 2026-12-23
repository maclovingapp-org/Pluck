import SwiftUI

extension AccentChoice {
    /// Semantic system colors only, so contrast adapts to appearance automatically.
    var color: Color {
        switch self {
        case .system: .accentColor
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .graphite: .gray
        }
    }
}

/// Liquid Glass for Pluck's floating surfaces, with an opaque, high-contrast fallback
/// when Reduce Transparency is on. Only Pluck-specific floating chrome uses this.
struct PluckSurface<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    var isInteractive = false

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.colorScheme) private var colorScheme

    private var reduceTransparency: Bool { systemReduceTransparency || DeveloperOverrides.reduceTransparency }
    private var contrast: ColorSchemeContrast { DeveloperOverrides.increaseContrast ? .increased : systemContrast }

    private var glass: Glass {
        isInteractive ? .regular.interactive() : .regular
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(shape.fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.65 : 0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
        } else {
            content
                // In Dark appearance a light translucent scrim keeps white symbols legible
                // when the glass samples a bright document. The material still shows through.
                .background {
                    if colorScheme == .dark {
                        shape.fill(Color.black.opacity(0.3))
                    }
                }
                // Drawn as part of the glass content so it sits above the material.
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5)
                    }
                }
                .glassEffect(glass, in: shape)
        }
    }
}

extension View {
    func pluckSurface<S: InsettableShape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(PluckSurface(shape: shape, isInteractive: interactive))
    }
}

/// Launch-environment switches used to verify accessibility fallbacks without changing
/// the user's system-wide settings. Not exposed in the interface.
enum DeveloperOverrides {
    static let reduceTransparency = ProcessInfo.processInfo.environment["PLUCK_FORCE_REDUCE_TRANSPARENCY"] == "1"
    static let increaseContrast = ProcessInfo.processInfo.environment["PLUCK_FORCE_INCREASED_CONTRAST"] == "1"
    static let reduceMotion = ProcessInfo.processInfo.environment["PLUCK_FORCE_REDUCE_MOTION"] == "1"
}
