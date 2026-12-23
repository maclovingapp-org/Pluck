import SwiftUI

/// Settings › Profiles: per-app decks, excluded apps, window-title rules and pausing.
struct ProfilesSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager
    @State private var editingProfile: AppProfile?

    private var store: ConfigurationStore { environment.configurationStore }
    private var configuration: PluckConfiguration { store.configuration }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Edit in Action Deck") { environment.navigator.showSettings(pane: .actionDeck) }
                } label: {
                    Text("Default Deck")
                    Text("Used in every app that doesn’t have its own deck.")
                }
            }

            Section {
                if configuration.profiles.isEmpty {
                    Text("No app decks yet. Give an app its own actions and order.")
                        .foregroundStyle(.secondary)
                }
                ForEach(configuration.profiles) { profile in
                    HStack(spacing: 10) {
                        AppIconView(bundleIdentifier: profile.bundleIdentifier, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.displayName)
                            Text(profile.bundleIdentifier).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Use this deck", isOn: Binding(
                            get: { profile.isEnabled },
                            set: { enabled in
                                store.updateUndoably(enabled ? "Enable Profile" : "Disable Profile", undoManager: undoManager) { configuration in
                                    guard let index = configuration.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
                                    configuration.profiles[index].isEnabled = enabled
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        Button("Edit Deck…") { editingProfile = profile }
                        Button("Remove", systemImage: "minus.circle") {
                            store.removeProfile(profile.id, undoManager: undoManager)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Remove \(profile.displayName)'s deck")
                    }
                }
                AddApplicationMenu(title: "Add App Deck", currentApplication: environment.currentApplication) { bundle, name in
                    let id = store.addProfile(bundleIdentifier: bundle, displayName: name, undoManager: undoManager)
                    editingProfile = store.configuration.profiles.first { $0.id == id }
                }
            } header: {
                Text("App Decks")
            } footer: {
                Text("An app deck starts as a copy of the Default Deck and then changes independently.")
                    .foregroundStyle(.secondary)
            }

            Section {
                if configuration.excludedApplications.isEmpty {
                    Text("Pluck appears in every app except secure and system surfaces.")
                        .foregroundStyle(.secondary)
                }
                ForEach(configuration.excludedApplications) { app in
                    HStack(spacing: 10) {
                        AppIconView(bundleIdentifier: app.bundleIdentifier, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.displayName)
                            Text(app.bundleIdentifier).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") {
                            store.setExcluded(false, bundleIdentifier: app.bundleIdentifier, displayName: app.displayName, undoManager: undoManager)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Show Pluck in \(app.displayName) again")
                    }
                }
                AddApplicationMenu(title: "Exclude App", currentApplication: environment.currentApplication) { bundle, name in
                    store.setExcluded(true, bundleIdentifier: bundle, displayName: name, undoManager: undoManager)
                }
            } header: {
                Text("Excluded Apps")
            } footer: {
                Text("Pluck never appears in password managers, login and authentication prompts, or secure text fields, whatever these settings say.")
                    .foregroundStyle(.secondary)
            }

            ExcludedWebsitesSection()

            WindowRulesSection()

            Section {
                if store.isPaused, let until = configuration.pausedUntil {
                    LabeledContent("Paused until \(until.formatted(date: .abbreviated, time: .shortened))") {
                        Button("Resume Now") { store.resume() }
                    }
                } else {
                    HStack {
                        Button("Pause 15 Minutes") { store.pause(for: 15 * 60) }
                        Button("Pause 1 Hour") { store.pause(for: 60 * 60) }
                        Button("Pause Until Tomorrow") { store.pauseUntilTomorrow() }
                    }
                }
            } header: {
                Text("Temporary Pause")
            } footer: {
                Text("While paused the strip doesn’t appear on its own. The shortcut still works.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 480, idealHeight: 660)
        .sheet(item: $editingProfile) { profile in
            ProfileDeckSheet(profile: profile)
                .environment(environment)
                .environment(\.settingsUndoManager, undoManager)
        }
        // Undoing "Add App Deck" removes the profile being edited; close its sheet rather
        // than show the Default Deck under the app's name.
        .onChange(of: store.configuration.profiles.map(\.id)) { _, ids in
            if let editing = editingProfile, !ids.contains(editing.id) { editingProfile = nil }
        }
    }
}

/// Menu offering the current app or any app chosen from disk.
struct AddApplicationMenu: View {
    let title: String
    let currentApplication: SourceApplication?
    let onAdd: (String, String) -> Void

    var body: some View {
        Menu(title) {
            if let app = currentApplication, let bundle = app.bundleIdentifier {
                Button("Current App: \(app.name)") { onAdd(bundle, app.name) }
                Divider()
            }
            Button("Choose App…") {
                if let chosen = ApplicationPicker.chooseApplication() {
                    onAdd(chosen.bundleIdentifier, chosen.name)
                }
            }
        }
        .fixedSize()
    }
}

/// Sites where the strip never appears, in any browser.
private struct ExcludedWebsitesSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager
    @State private var newDomain = ""
    @State private var isInvalid = false

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        Section {
            if store.configuration.excludedWebsites.isEmpty {
                Text("Pluck appears on every website.")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.configuration.excludedWebsites) { website in
                HStack(spacing: 10) {
                    Toggle("Exclude \(website.domain)", isOn: Binding(
                        get: { website.isEnabled },
                        set: { store.setExcludedWebsite(website.id, enabled: $0, undoManager: undoManager) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    Image(systemName: "globe")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: website.domain)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        store.removeExcludedWebsite(website.id, undoManager: undoManager)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Show Pluck on \(website.domain) again")
                }
            }
            HStack(spacing: 8) {
                TextField("Website", text: $newDomain, prompt: Text(verbatim: "example.com"))
                    .labelsHidden()
                    .onSubmit(add)
                    .onChange(of: newDomain) { isInvalid = false }
                Button("Add Website", action: add)
                    .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                if let host = environment.currentWebsiteHost, !store.isExcludedWebsite(host: host) {
                    Button("Add \(host)") { store.addExcludedWebsite(host, undoManager: undoManager) }
                }
            }
            if isInvalid {
                Text("Enter a domain such as example.com or a full address.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Excluded Websites")
        } footer: {
            Text(verbatim: "Works in Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera, Firefox and other browsers. A domain covers its subdomains, so example.com also hides the strip on mail.example.com. You can also choose Pause on <site> from the menu-bar icon while the site is open. Pluck reads only the page’s host name — to apply these rules, and when you open the menu-bar menu in a browser to offer Pause on <site> — and never saves or logs it.")
                .foregroundStyle(.secondary)
        }
        .onAppear { environment.refreshCurrentWebsiteHost() }
    }

    private func add() {
        if store.addExcludedWebsite(newDomain, undoManager: undoManager) {
            newDomain = ""
        } else {
            isInvalid = true
        }
    }
}

/// Window-title rules with clear wildcard semantics.
private struct WindowRulesSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        Section {
            ForEach(store.configuration.windowTitleRules) { rule in
                WindowRuleRow(rule: rule)
            }
            Button("Add Rule") {
                store.updateUndoably("Add Window Rule", undoManager: undoManager) {
                    $0.windowTitleRules.append(WindowTitleRule(pattern: "*Private*"))
                }
            }
        } header: {
            Text("Window Title Rules")
        } footer: {
            Text(verbatim: "Hide the strip when the focused window’s title matches. * matches any text and ? matches one character. Patterns match the whole title and ignore case, so use *word* for titles containing a word. Titles are checked only when a rule exists and are never saved.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct WindowRuleRow: View {
    let rule: WindowTitleRule

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager
    @State private var pattern = ""

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Rule enabled", isOn: Binding(
                get: { rule.isEnabled },
                set: { value in update { $0.isEnabled = value } }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            TextField("Pattern", text: $pattern, prompt: Text("*Private*"))
                .onSubmit { update { $0.pattern = pattern } }
                .onDisappear { if pattern != rule.pattern { update { $0.pattern = pattern } } }
            Menu(rule.applicationName ?? "Any App") {
                Button("Any App") { update { $0.bundleIdentifier = nil; $0.applicationName = nil } }
                if let app = environment.currentApplication, let bundle = app.bundleIdentifier {
                    Button(app.name) { update { $0.bundleIdentifier = bundle; $0.applicationName = app.name } }
                }
                Button("Choose App…") {
                    if let chosen = ApplicationPicker.chooseApplication() {
                        update { $0.bundleIdentifier = chosen.bundleIdentifier; $0.applicationName = chosen.name }
                    }
                }
            }
            .fixedSize()
            Button("Remove", systemImage: "minus.circle") {
                store.updateUndoably("Remove Window Rule", undoManager: undoManager) { configuration in
                    configuration.windowTitleRules.removeAll { $0.id == rule.id }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .onAppear { pattern = rule.pattern }
        .onChange(of: rule.pattern) { pattern = rule.pattern }
    }

    private func update(_ change: @escaping (inout WindowTitleRule) -> Void) {
        store.updateUndoably("Edit Window Rule", undoManager: undoManager) { configuration in
            guard let index = configuration.windowTitleRules.firstIndex(where: { $0.id == rule.id }) else { return }
            change(&configuration.windowTitleRules[index])
        }
    }
}

/// Sheet hosting the full organizer for one app's deck.
private struct ProfileDeckSheet: View {
    let profile: AppProfile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AppIconView(bundleIdentifier: profile.bundleIdentifier, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(profile.displayName) Deck").font(.headline)
                    Text("Changes apply only in \(profile.displayName).").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
            Divider()
            ActionDeckEditor(scope: .profile(profile.id))
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 640)
    }
}
