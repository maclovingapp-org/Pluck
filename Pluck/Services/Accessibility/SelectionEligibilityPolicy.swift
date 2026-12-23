import Foundation

/// Safety rules that apply before any action logic runs. Pure and unit-tested.
struct SelectionEligibilityPolicy: Sendable {
    /// Secure and system surfaces where Pluck must never appear, whatever the user's rules.
    static let alwaysExcludedBundleIdentifiers: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.SecurityAgent",
        "com.apple.ScreenSaver.Engine",
        "com.apple.CoreAuthUI",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane",
        "in.sinew.Enpass-Desktop",
        "org.keepassxc.keepassxc",
        "com.keepassxc.keepassxc",
        "com.nordpass.macos.NordPass",
        "com.proton.pass.electron",
    ]

    enum Decision: Sendable, Equatable {
        case allow
        case suppress(SuppressionReason)
    }

    var ownBundleIdentifier: String
    var ownProcessIdentifier: pid_t

    func evaluateSource(
        bundleIdentifier: String?,
        processIdentifier: pid_t,
        secureInputActive: Bool,
        screenLocked: Bool
    ) -> Decision {
        if screenLocked { return .suppress(.screenLocked) }
        if secureInputActive { return .suppress(.secureInput) }
        if processIdentifier == ownProcessIdentifier || bundleIdentifier == ownBundleIdentifier {
            return .suppress(.ownApplication)
        }
        if let bundleIdentifier, Self.alwaysExcludedBundleIdentifiers.contains(bundleIdentifier) {
            return .suppress(.excludedApplication)
        }
        return .allow
    }

    /// Whitespace-only selections are ignored, except that an explicit shortcut invocation
    /// with nothing selected still offers paste-style actions.
    func evaluateText(_ text: String, trigger: SelectionTrigger, maximumLength: Int) -> Decision? {
        if text.utf16.count > maximumLength { return .suppress(.tooLarge) }
        if text.isEmpty {
            return trigger == .manualInvocation ? .allow : nil
        }
        if text.allSatisfy({ $0.isWhitespace }) {
            return trigger == .manualInvocation ? .allow : nil
        }
        return .allow
    }
}
