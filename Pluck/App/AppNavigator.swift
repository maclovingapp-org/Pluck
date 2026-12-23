import AppKit
import MaclovingOnboarding
import Observation
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case actionDeck
    case profiles
    case intelligence
    case appearance
    case privacy
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .actionDeck: "Action Deck"
        case .profiles: "Profiles"
        case .intelligence: "Intelligence"
        case .appearance: "Appearance"
        case .privacy: "Privacy"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .actionDeck: "square.stack"
        case .profiles: "macwindow"
        case .intelligence: "apple.intelligence"
        case .appearance: "paintpalette"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }
}

/// Navigation state shared between AppKit window controllers and SwiftUI views.
@MainActor
@Observable
final class SettingsNavigation {
    var isShowingHelp = false
    var selectedPane: SettingsPane = .general
}

/// Opens and closes Settings and onboarding, and switches the app between accessory
/// (menu-bar only) and regular activation while those windows are visible.
@MainActor
final class AppNavigator: NSObject, NSWindowDelegate {
    private unowned let environment: AppEnvironment
    let navigation = SettingsNavigation()
    let settingsUndoManager = UndoManager()

    private var settingsController: SettingsWindowController?

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func showSettings(pane: SettingsPane? = nil, showingHelp: Bool = false) {
        let controller = settingsController ?? SettingsWindowController(environment: environment, navigator: self)
        settingsController = controller
        controller.window?.delegate = self
        if let pane { controller.select(pane) }
        present(controller.window)
        if showingHelp {
            navigation.isShowingHelp = true
        }
    }

    /// Opens the shared onboarding (Help › Welcome to Pluck, and the first launch).
    func showOnboarding() {
        NSApp.setActivationPolicy(.regular)
        environment.permissionStore.wantsFrequentUpdates = true
        let environment = environment
        MaclovingOnboarding.show(version: PluckOnboarding.version, pages: { PluckOnboarding.pages(environment: environment) }) { [weak self] _ in
            // Finished, skipped or closed: it doesn't come back at launch.
            environment.configurationStore.update { $0.hasCompletedOnboarding = true }
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.returnToAccessoryIfNeeded()
            }
        }
    }

    /// Shows onboarding on first launch only.
    func showOnboardingIfNeeded() {
        guard !environment.configurationStore.configuration.hasCompletedOnboarding else { return }
        showOnboarding()
    }

    /// Where to go when Pluck needs Accessibility: Settings › Privacy shows the live status
    /// and the fixes.
    func showAccessibilityHelp() {
        showSettings(pane: .privacy)
    }

    var settingsWindow: NSWindow? { settingsController?.window }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Activation can be declined when Pluck wasn’t launched by a click; make sure the
        // window is at least visible above other apps.
        window.orderFrontRegardless()
    }

    // MARK: - NSWindowDelegate

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        window === settingsController?.window ? settingsUndoManager : nil
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object is NSWindow else { return }
        Task { @MainActor [weak self] in
            // Wait until the window is actually gone before deciding.
            await Task.yield()
            self?.returnToAccessoryIfNeeded()
        }
    }

    private func returnToAccessoryIfNeeded() {
        environment.permissionStore.wantsFrequentUpdates = settingsController?.window?.isVisible == true || MaclovingOnboarding.isShowing
        applyDockIconPolicy()
    }

    /// Shows the Dock icon when the person wants it, and always while Settings or
    /// onboarding is open so those windows can be found with ⌘Tab and the Dock.
    func applyDockIconPolicy() {
        let managedVisible = settingsController?.window?.isVisible == true || MaclovingOnboarding.isShowing
        let wanted: NSApplication.ActivationPolicy =
            environment.configurationStore.configuration.general.showsDockIcon || managedVisible ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        // Keep Settings' state (selected pane, undo history) when dropping to the menu bar.
        NSApp.setActivationPolicy(wanted)
    }
}
