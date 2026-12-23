import MaclovingKit
import SwiftUI

@main
struct PluckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let environment = AppEnvironment.shared

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarIconInserted) {
            MenuBarContentView()
                .environment(environment)
        } label: {
            MenuBarStatusLabel()
                .environment(environment)
        }
        .menuBarExtraStyle(.menu)
        .commands {
            MaclovingAboutCommand()
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { environment.navigator.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("Pluck Help") { environment.navigator.showSettings(pane: .about, showingHelp: true) }
                Button("Welcome to Pluck") { environment.navigator.showOnboarding() }
            }
        }
    }

    private var menuBarIconInserted: Binding<Bool> {
        Binding(
            get: { !environment.isRunningTests && environment.configurationStore.configuration.general.showsMenuBarIcon },
            set: { inserted in
                environment.configurationStore.update { $0.general.showsMenuBarIcon = inserted }
            }
        )
    }
}
