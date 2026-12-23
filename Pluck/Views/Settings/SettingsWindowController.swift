import AppKit
import SwiftUI

/// Hosts Settings: a persistent category sidebar with search on the left and the selected
/// pane on the right (the Macloving Settings layout). The window keeps one size while you
/// switch categories. AppKit hosts it so it can be opened from the menu bar, the shortcut or
/// a relaunch without an app-level SwiftUI scene.
@MainActor
final class SettingsWindowController: NSWindowController {
    private static let lastPaneKey = "SettingsLastPane"

    private let navigation: SettingsNavigation

    init(environment: AppEnvironment, navigator: AppNavigator) {
        navigation = navigator.navigation
        let stored = UserDefaults.standard.string(forKey: Self.lastPaneKey).flatMap(SettingsPane.init(rawValue:))
        navigation.selectedPane = stored ?? .general

        let root = SettingsRootView()
            .environment(environment)
            .environment(navigator.navigation)
            .environment(\.settingsUndoManager, navigator.settingsUndoManager)
        let hosting = NSHostingController(rootView: root)
        // SwiftUI supplies the minimum size; the window keeps its own size across panes.
        hosting.sizingOptions = [.minSize]

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsMetrics.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        window.setContentSize(SettingsMetrics.windowSize)
        // The sidebar runs up under the traffic lights; the title stays for the Window menu
        // and VoiceOver, but isn't drawn.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.title = "Pluck Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenNone]
        window.tabbingMode = .disallowed
        window.setFrameAutosaveName("PluckSettingsWindow")
        super.init(window: window)
        if !window.setFrameUsingName("PluckSettingsWindow") { window.center() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var selectedPane: SettingsPane { navigation.selectedPane }

    func select(_ pane: SettingsPane) {
        navigation.selectedPane = pane
        UserDefaults.standard.set(pane.rawValue, forKey: Self.lastPaneKey)
    }
}

private struct SettingsUndoManagerKey: EnvironmentKey {
    static let defaultValue: UndoManager? = nil
}

extension EnvironmentValues {
    /// The Settings window's undo manager, shared with the Edit menu.
    var settingsUndoManager: UndoManager? {
        get { self[SettingsUndoManagerKey.self] }
        set { self[SettingsUndoManagerKey.self] = newValue }
    }
}

/// Routes a pane identifier to its SwiftUI view.
struct SettingsPaneView: View {
    let pane: SettingsPane

    var body: some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .actionDeck: ActionDeckSettingsView()
        case .profiles: ProfilesSettingsView()
        case .intelligence: IntelligenceSettingsView()
        case .appearance: AppearanceSettingsView()
        case .privacy: PrivacySettingsView()
        case .about: AboutSettingsView()
        }
    }
}
