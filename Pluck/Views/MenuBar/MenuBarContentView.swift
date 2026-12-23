import MaclovingKit
import SwiftUI

/// The menu-bar menu. Built from standard menu items; no custom menu framework.
struct MenuBarContentView: View {
    @Environment(AppEnvironment.self) private var environment

    private var configurationStore: ConfigurationStore { environment.configurationStore }
    private var general: GeneralPreferences { configurationStore.configuration.general }

    var body: some View {
        Text(statusTitle)

        if !environment.permissionStore.isGranted {
            Button("Accessibility Access Needed…", systemImage: "exclamationmark.triangle") {
                environment.navigator.showAccessibilityHelp()
            }
        }

        Divider()

        Button("Show Quick Strip") {
            environment.showQuickStripFromMenu()
        }
        .disabled(!general.isEnabled || !environment.permissionStore.isGranted)

        if configurationStore.isPaused {
            Button("Resume Now") { configurationStore.resume() }
        } else {
            Button("Pause for 15 Minutes") { configurationStore.pause(for: 15 * 60) }
                .disabled(!general.isEnabled)
        }

        if let app = environment.currentApplication, app.bundleIdentifier != nil {
            Toggle("Pause in \(app.name)", isOn: Binding(
                get: { configurationStore.isExcluded(app.bundleIdentifier) },
                set: { _ in environment.togglePause(in: app) }
            ))
        }

        if let host = environment.currentWebsiteHost {
            Toggle("Pause on \(host)", isOn: Binding(
                get: { configurationStore.isExcludedWebsite(host: host) },
                set: { _ in configurationStore.toggleWebsitePause(host: host) }
            ))
        }

        Divider()

        Button("Settings…") { environment.navigator.showSettings() }
            .keyboardShortcut(",")
        if let macloving = environment.macloving {
            Button("Check for Updates…") { macloving.updates.checkForUpdates() }
        }
        Button("About Pluck") { MaclovingAbout.show() }

        Divider()

        Button("Quit Pluck") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusTitle: String {
        if !general.isEnabled { return "Pluck is Off" }
        if !environment.permissionStore.isGranted { return "Pluck Needs Access" }
        if let until = configurationStore.configuration.pausedUntil, configurationStore.isPaused {
            return "Pluck is Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if !general.appearsAutomatically { return "Pluck is On · Shortcut Only" }
        return "Pluck is On"
    }
}

/// Menu-bar icon: the Quick Strip glyph, with variants for paused and attention.
struct MenuBarStatusLabel: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let configurationStore = environment.configurationStore
        let needsAttention = !environment.permissionStore.isGranted
        let isQuiet = !configurationStore.configuration.general.isEnabled || configurationStore.isPaused
        Image(needsAttention ? "MenuBarGlyphAttention" : (isQuiet ? "MenuBarGlyphPaused" : "MenuBarGlyph"))
            .renderingMode(.template)
            .accessibilityLabel(needsAttention ? "Pluck, needs access" : (isQuiet ? "Pluck, paused" : "Pluck"))
    }
}
