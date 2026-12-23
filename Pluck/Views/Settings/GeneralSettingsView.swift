import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        Form {
            Section {
                Toggle("Enable Pluck", isOn: store.binding(\.general.isEnabled))
                Toggle(isOn: store.binding(\.general.appearsAutomatically)) {
                    Text("Appear automatically")
                    Text("Show the Quick Strip after you select text with the pointer. When off, use the shortcut.")
                }
                .disabled(!store.configuration.general.isEnabled)

                LabeledContent {
                    ShortcutRecorder(
                        combination: store.configuration.general.hotKey,
                        displayString: environment.shortcutDisplayString,
                        onChange: { combination in store.update { $0.general.hotKey = combination } },
                        onRecordingChange: { recording in
                            if recording { environment.suspendHotKey() } else { environment.registerHotKey() }
                        },
                        conflicts: [
                            (store.configuration.intelligence.acceptAllHotKey, "Accept suggestion"),
                            (store.configuration.intelligence.acceptWordHotKey, "Accept next word only"),
                        ].compactMap { combination, name in combination.map { ($0, name) } }
                    )
                } label: {
                    Text("Shortcut")
                    Text(shortcutStatus)
                }
            }

            Section {
                Toggle(isOn: Binding(
                    get: { environment.launchAtLogin.isEnabled },
                    set: { environment.setOpensAtLogin($0) }
                )) {
                    Text("Open at login")
                    Text("Status: \(environment.launchAtLogin.status.title)")
                }
                if environment.launchAtLogin.status == .requiresApproval {
                    Button("Approve in Login Items…") { environment.launchAtLogin.openLoginItemsSettings() }
                }
                if let error = environment.launchAtLogin.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                Toggle(isOn: store.binding(\.general.showsDockIcon)) {
                    Text("Show Dock icon")
                    Text("When off, Pluck stays out of the Dock and ⌘Tab; the icon appears only while Settings is open and hides again when you close it.")
                }
                Toggle(isOn: store.binding(\.general.showsMenuBarIcon)) {
                    Text("Show menu-bar icon")
                    Text("When hidden, open Pluck from the Applications folder to return to Settings.")
                }
            }

            Section("Quick Strip") {
                Picker("Placement", selection: store.binding(\.general.placement)) {
                    ForEach(PlacementPreference.allCases) { Text($0.title).tag($0) }
                }
                Picker(selection: store.binding(\.general.pointerAwayDismissal)) {
                    ForEach(PointerAwayDismissal.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Hide when the pointer moves away")
                    Text("The strip always hides when you click elsewhere, scroll or start typing.")
                }
                Picker("Interface size", selection: store.binding(\.general.interfaceSize)) {
                    ForEach(InterfaceSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Picker("Search engine", selection: store.binding(\.general.searchEngine)) {
                    ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                }
                if store.configuration.general.searchEngine == .custom {
                    TextField("Search URL", text: store.binding(\.general.customSearchTemplate), prompt: Text("https://example.com/search?q={selection}"))
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                    if let error = URLTemplate(store.configuration.general.customSearchTemplate).validate(requiresPlaceholder: true) {
                        Label(error.description, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Search Web")
            } footer: {
                Text("Search opens your default browser. Text is sent only when you choose Search.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Spelling language", selection: store.binding(\.general.spellingLanguage)) {
                    Text("System (\(Self.languageName(Self.systemSpellingLanguage)))").tag(String?.none)
                    Divider()
                    ForEach(Self.spellingLanguages, id: \.self) { code in
                        Text(Self.languageName(code)).tag(String?.some(code))
                    }
                }
            } header: {
                Text("Spelling")
            } footer: {
                Text("A misspelled word in editable text shows up to three corrections at the start of the Quick Strip. Words are checked in this language on your Mac.")
                    .foregroundStyle(.secondary)
            }

            if store.isPaused, let until = store.configuration.pausedUntil {
                Section {
                    LabeledContent("Paused until \(until.formatted(date: .omitted, time: .shortened))") {
                        Button("Resume Now") { store.resume() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 580, minHeight: 460, idealHeight: 640)
    }

    static var systemSpellingLanguage: String {
        NSSpellChecker.shared.userPreferredLanguages.first ?? NSSpellChecker.shared.language()
    }

    static var spellingLanguages: [String] {
        NSSpellChecker.shared.availableLanguages.sorted { languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending }
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private var shortcutStatus: String {
        switch environment.hotKeyState {
        case .registered:
            "Shows the strip for the current selection and enters keyboard control."
        case .failed:
            "This shortcut is in use by another app. Choose a different one."
        case .none:
            "No shortcut. Use Show Quick Strip in the menu bar instead."
        }
    }
}
