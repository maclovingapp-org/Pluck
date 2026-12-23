import SwiftUI

/// Settings › Intelligence: Apple Intelligence writing actions, next-word prediction and
/// the on-device style memory.
struct IntelligenceSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    private var store: ConfigurationStore { environment.configurationStore }
    private var preferences: IntelligencePreferences { store.configuration.intelligence }
    private var intelligence: IntelligenceService { environment.intelligence }

    var body: some View {
        Form {
            StatusSection()
            GrammarSection()
            WritingSection()
            PredictionSection()
            StyleMemorySection()
        }
        .formStyle(.grouped)
        .frame(minWidth: 580, idealWidth: 660, minHeight: 520, idealHeight: 740)
        .onAppear { intelligence.refresh() }
    }
}

// MARK: - Status

private struct StatusSection: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let intelligence = environment.intelligence
        let system = intelligence.systemAvailability
        Section {
            LabeledContent {
                if system.isAvailable {
                    Label("Available", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                } else {
                    Label("Unavailable", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .labelStyle(.titleAndIcon)
                }
            } label: {
                Text("Apple Intelligence")
                Text(system.reason?.detail ?? "Runs on this Mac. Text you check, rewrite or type is processed on-device and never sent anywhere.")
            }
            if let reason = system.reason, reason.opensSystemSettings {
                Button("Open Apple Intelligence Settings…") { intelligence.openSystemSettings() }
            }
            Toggle(isOn: environment.configurationStore.binding(\.intelligence.isEnabled)) {
                Text("Use Apple Intelligence in Pluck")
                Text("When off, spelling uses the dictionary only and the writing actions and predictions are hidden.")
            }
        } header: {
            Text("Status")
        }
    }
}

// MARK: - Grammar

private struct GrammarSection: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let store = environment.configurationStore
        let language = SystemSpellingChecker(preferredLanguage: { store.configuration.general.spellingLanguage }).language
        Section {
            Toggle(isOn: store.binding(\.intelligence.grammarCheckEnabled)) {
                Text("Check grammar with Harper")
                Text("Instant, offline grammar checking from Harper, an open-source checker that ships inside Pluck. Selecting a sentence offers “Fix N issues”; a flagged word gets its fix as a chip; and Proofread passes Harper’s findings to Apple Intelligence. Works without Apple Intelligence.")
            }
            if store.configuration.intelligence.grammarCheckEnabled, GrammarDialect(language: language) == nil {
                Label("Harper checks English only. Your spelling language is \(Locale.current.localizedString(forIdentifier: language) ?? language).", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Grammar Checking")
        } footer: {
            Text("Harper follows your spelling language’s English variant (US, UK, Canadian, Australian or Indian). Licensed under Apache 2.0; nothing leaves this Mac.")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Writing

private struct WritingSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    private var store: ConfigurationStore { environment.configurationStore }

    private static let actions: [BuiltInAction] = BuiltInAction.intelligenceActions + [.learnWord]

    var body: some View {
        Section {
            Picker(selection: store.binding(\.intelligence.checkMode)) {
                ForEach(WritingCheckMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                Text("Check writing")
                Text(store.configuration.intelligence.checkMode.summary)
            }
            .pickerStyle(.segmented)

            ForEach(Self.actions, id: \.self) { action in
                Toggle(isOn: Binding(
                    get: { store.configuration.defaultDeck.slot(for: action.actionID)?.isEnabled ?? false },
                    set: { enabled in
                        store.editDeck(.defaultDeck, actionName: enabled ? "Enable Action" : "Disable Action", undoManager: undoManager) { deck in
                            deck.updateSlot(action.actionID) { $0.isEnabled = enabled }
                        }
                    }
                )) {
                    Label {
                        Text(action.title)
                        Text(action.summary)
                    } icon: {
                        Image(systemName: action.symbol)
                    }
                }
            }
            Button("Arrange in Action Deck…") { environment.navigator.showSettings(pane: .actionDeck) }
        } header: {
            Text("Writing")
        } footer: {
            Text("Proofread joins the strip for editable text; the tone rewrites live in the Writing stack of the Action Shelf. Results open in a preview — nothing changes until you click Replace.")
                .foregroundStyle(.secondary)
        }
        .disabled(!store.configuration.intelligence.isEnabled)
    }
}

// MARK: - Prediction

private struct PredictionSection: View {
    @Environment(AppEnvironment.self) private var environment

    private var store: ConfigurationStore { environment.configurationStore }
    private var preferences: IntelligencePreferences { store.configuration.intelligence }

    var body: some View {
        Section {
            Toggle(isOn: store.binding(\.intelligence.predictionEnabled)) {
                Text("Predict next words while I type")
                Text("Shows up to three words in grey right after the cursor when you pause, in any app’s editable text — or in a small bubble where an app can’t show them inline. Never in password fields, excluded apps or excluded websites.")
            }
            Group {
                Picker(selection: store.binding(\.intelligence.predictionEngine)) {
                    ForEach(PredictionEngine.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Prediction engine")
                    Text(preferences.predictionEngine.summary)
                }
                if preferences.predictionEngine == .qwen {
                    QwenModelRow()
                } else if !environment.intelligence.systemAvailability.isAvailable {
                    Label("Apple Intelligence isn’t available on this Mac right now. Choose Qwen to predict without it.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
                LabeledContent {
                    HStack {
                        Slider(value: store.binding(\.intelligence.predictionDelay), in: IntelligencePreferences.predictionDelayRange, step: 0.1)
                            .frame(width: 180)
                        Text(String(format: "%.1f s", preferences.predictionDelay))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                } label: {
                    Text("Wait after typing")
                    Text("How long you pause before a suggestion appears.")
                }
                LabeledContent {
                    ShortcutRecorder(
                        combination: preferences.acceptAllHotKey,
                        displayString: environment.shortcutDisplayString,
                        onChange: { combination in store.update { $0.intelligence.acceptAllHotKey = combination } },
                        onRecordingChange: { _ in environment.prediction.reset() },
                        defaultCombination: IntelligencePreferences.defaultAcceptAll,
                        allowsPlainKeys: true,
                        conflicts: [
                            (preferences.acceptWordHotKey, "Accept next word only"),
                            (store.configuration.general.hotKey, "Show the Quick Strip"),
                        ].compactMap { combination, name in combination.map { ($0, name) } }
                    )
                } label: {
                    Text("Accept suggestion")
                    Text("Claimed only while a suggestion is showing, so Tab works normally the rest of the time.")
                }
                LabeledContent {
                    ShortcutRecorder(
                        combination: preferences.acceptWordHotKey,
                        displayString: environment.shortcutDisplayString,
                        onChange: { combination in store.update { $0.intelligence.acceptWordHotKey = combination } },
                        onRecordingChange: { _ in environment.prediction.reset() },
                        defaultCombination: IntelligencePreferences.defaultAcceptWord,
                        allowsPlainKeys: true,
                        conflicts: [
                            (preferences.acceptAllHotKey, "Accept suggestion"),
                            (store.configuration.general.hotKey, "Show the Quick Strip"),
                        ].compactMap { combination, name in combination.map { ($0, name) } }
                    )
                } label: {
                    Text("Accept next word only")
                }
                AppListEditor(
                    title: "Don’t predict in",
                    emptyText: "Predictions appear in every app.",
                    apps: preferences.predictionExcludedApps,
                    currentApplication: environment.currentApplication,
                    onAdd: { app in store.update { $0.intelligence.predictionExcludedApps.append(app) } },
                    onRemove: { id in store.update { $0.intelligence.predictionExcludedApps.removeAll { $0.bundleIdentifier == id } } }
                )
            }
            .disabled(!preferences.predictionEnabled)
        } header: {
            Text("Next-Word Prediction")
        } footer: {
            Text("Pluck reads the text just before the cursor only while prediction is on, gives it to the chosen model on this Mac and forgets it. Neither engine sends text anywhere; the Qwen download is the only network request Pluck makes itself. Apps that show their own inline predictions may show both — add them to the list above.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Download, progress and removal for the Qwen model.
private struct QwenModelRow: View {
    @Environment(AppEnvironment.self) private var environment

    private var model: QwenModelStore { environment.qwenModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.state {
            case .notInstalled:
                LabeledContent {
                    Button("Download…") { model.install() }
                } label: {
                    Text("Qwen 2.5 0.5B isn’t installed")
                    Text("Downloads \(Self.format(QwenModelSpec.downloadSize)) of official files from Qwen’s repository (\(QwenModelSpec.repository) on Hugging Face), checks them against Qwen’s published checksums, then compresses the model to about 280 MB. \(QwenModelSpec.licenseName) licence.")
                }
            case .downloading(let received, let total):
                LabeledContent {
                    Button("Cancel") { model.cancel() }
                } label: {
                    Text("Downloading from Qwen… \(Self.format(received)) of \(Self.format(total))")
                    ProgressView(value: Double(received), total: Double(max(total, 1)))
                        .frame(maxWidth: 320)
                }
            case .verifying:
                LabeledContent("Checking files against Qwen’s checksums…") { ProgressView().controlSize(.small) }
            case .converting:
                LabeledContent("Preparing the model for this Mac…") { ProgressView().controlSize(.small) }
            case .installed(let bytes):
                LabeledContent {
                    Button("Remove", role: .destructive) { model.remove() }
                } label: {
                    Label("Qwen 2.5 0.5B is installed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(Self.format(bytes)) on this Mac. Loads when you start typing and unloads after five idle minutes.")
                }
            case .failed(let message):
                LabeledContent {
                    Button("Try Again") { model.install() }
                } label: {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Link("About Qwen 2.5 0.5B", destination: QwenModelSpec.pageURL)
                .font(.callout)
        }
        .onAppear { model.refresh() }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Style memory

private struct StyleMemorySection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var newWord = ""
    @State private var isConfirmingClear = false

    private var store: ConfigurationStore { environment.configurationStore }
    private var preferences: IntelligencePreferences { store.configuration.intelligence }
    private var memoryStore: StyleMemoryStore { environment.styleMemory }
    private var memory: StyleMemory { memoryStore.memory }

    var body: some View {
        Section {
            Toggle(isOn: store.binding(\.intelligence.memoryEnabled)) {
                Text("Learn my writing style")
                Text("Personal words, corrections you choose, phrases and preferred tones make suggestions more like you. Stored encrypted on this Mac; never sent anywhere.")
            }
            Group {
                Picker(selection: store.binding(\.intelligence.phraseSource)) {
                    ForEach(PhraseLearningSource.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Learn phrases")
                    Text(preferences.phraseSource.summary)
                }
                if preferences.phraseSource == .chosenApps {
                    AppListEditor(
                        title: "Learn from",
                        emptyText: "Add apps to learn from, such as Mail or Notes.",
                        apps: preferences.phraseApps,
                        currentApplication: environment.currentApplication,
                        onAdd: { app in store.update { $0.intelligence.phraseApps.append(app) } },
                        onRemove: { id in store.update { $0.intelligence.phraseApps.removeAll { $0.bundleIdentifier == id } } }
                    )
                }
                Picker(selection: store.binding(\.intelligence.memoryRetention)) {
                    ForEach(MemoryRetention.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Keep learned entries")
                    Text("Entries you don’t use expire. Words you add yourself are kept until you remove them.")
                }
                if case .failed(let message) = memoryStore.loadState {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                personalWords
                MemoryList(
                    title: "Corrections",
                    emptyText: "Corrections you choose appear here.",
                    items: memory.corrections.sorted { $0.count > $1.count }.map { ($0.id, "\($0.original) → \($0.replacement)", $0.count) },
                    onRemove: memoryStore.removeCorrection
                )
                MemoryList(
                    title: "Phrases",
                    emptyText: preferences.phraseSource == .off ? "Phrase learning is off." : "Phrases you write appear here.",
                    items: memory.phrases.sorted { $0.count > $1.count }.map { ($0.id, $0.text, $0.count) },
                    onRemove: memoryStore.removePhrase
                )
                if !memory.tones.isEmpty {
                    LabeledContent("Preferred tone") {
                        HStack {
                            Text(memory.preferredToneKey?.capitalized ?? "Not yet")
                                .foregroundStyle(.secondary)
                            Button("Reset") { memoryStore.resetTones() }
                        }
                    }
                }
                Button("Clear Style Memory…", role: .destructive) { isConfirmingClear = true }
                    .disabled(memory.isEmpty && memoryStore.loadState == .loaded)
            }
            .disabled(!preferences.memoryEnabled)
        } header: {
            Text("Style Memory")
        }
        .disabled(!preferences.isEnabled)
        .onAppear { if preferences.memoryEnabled { memoryStore.loadIfNeeded() } }
        .confirmationDialog("Clear everything Pluck has learned?", isPresented: $isConfirmingClear) {
            Button("Clear Style Memory", role: .destructive) { memoryStore.clearAll() }
        } message: {
            Text("Personal words, corrections, phrases and tone preferences are deleted from this Mac. This can’t be undone.")
        }
    }

    private var personalWords: some View {
        DisclosureGroup {
            HStack {
                TextField("Add a word, name or brand", text: $newWord)
                    .onSubmit(addWord)
                Button("Add", action: addWord)
                    .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if memory.personalWords.isEmpty {
                Text("Words you add or teach with Learn Word appear here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(memory.personalWords.sorted { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }) { entry in
                HStack {
                    Text(verbatim: entry.text)
                    if !entry.isManual {
                        Text("learned").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") { memoryStore.removePersonalWord(entry.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
        } label: {
            LabeledContent("Personal words", value: memory.personalWords.count.formatted())
        }
    }

    private func addWord() {
        let word = newWord.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        memoryStore.addPersonalWord(word, manual: true)
        newWord = ""
    }
}

private struct MemoryList: View {
    let title: String
    let emptyText: String
    let items: [(id: String, text: String, count: Int)]
    let onRemove: (String) -> Void

    var body: some View {
        DisclosureGroup {
            if items.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            }
            ForEach(items.prefix(200), id: \.id) { item in
                HStack {
                    Text(verbatim: item.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    Text("×\(item.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Remove", systemImage: "minus.circle") { onRemove(item.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
        } label: {
            LabeledContent(title, value: items.count.formatted())
        }
    }
}

/// A list of apps with an Add menu, used for prediction and phrase-learning lists.
private struct AppListEditor: View {
    let title: String
    let emptyText: String
    let apps: [ExcludedApplication]
    let currentApplication: SourceApplication?
    let onAdd: (ExcludedApplication) -> Void
    let onRemove: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                AddApplicationMenu(title: "Add App", currentApplication: currentApplication) { bundle, name in
                    guard !apps.contains(where: { $0.bundleIdentifier == bundle }) else { return }
                    onAdd(ExcludedApplication(bundleIdentifier: bundle, displayName: name))
                }
            }
            if apps.isEmpty {
                Text(emptyText).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(apps) { app in
                HStack(spacing: 8) {
                    AppIconView(bundleIdentifier: app.bundleIdentifier, size: 18)
                    Text(app.displayName)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") { onRemove(app.bundleIdentifier) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}
