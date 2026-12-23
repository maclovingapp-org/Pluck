import SwiftUI

/// Details and per-action settings for the selected action or stack.
struct ActionInspectorView: View {
    let scope: DeckScope
    @Binding var selection: DeckSelection?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    private var store: ConfigurationStore { environment.configurationStore }
    private var deck: DeckConfiguration { store.deck(for: scope) }
    private var registry: ActionRegistry { ActionRegistry(customActions: store.configuration.customActions) }

    var body: some View {
        Group {
            switch selection {
            case .action(let id):
                if let slot = deck.slot(for: id), let descriptor = registry.descriptor(for: id) {
                    actionInspector(slot: slot, descriptor: descriptor)
                } else {
                    placeholder
                }
            case .stack(let id):
                if let stack = deck.stacks.first(where: { $0.id == id }) {
                    StackInspector(scope: scope, stack: stack, selection: $selection)
                        .id(stack.id)
                } else {
                    placeholder
                }
            case nil:
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholder: some View {
        ContentUnavailableView {
            Label("No Selection", systemImage: "square.stack")
        } description: {
            Text("Select an action to change where it appears and how it behaves.")
        }
    }

    private func actionInspector(slot: ActionSlot, descriptor: ActionDescriptor) -> some View {
        let location = deck.location(of: slot.actionID)?.location ?? .primary
        return Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: descriptor.symbol)
                        .font(.system(size: 20, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(descriptor.title).font(.headline)
                        Text(descriptor.isCustom ? "Custom action" : "Built-in action")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(descriptor.summary)
                    .foregroundStyle(.secondary)
                LabeledContent("Appears for", value: descriptor.availabilityNote)
                if descriptor.leavesDevice {
                    Label("Sends the selection outside Pluck when you choose it.", systemImage: "arrow.up.forward.square")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Placement") {
                Toggle("Enabled", isOn: Binding(
                    get: { slot.isEnabled },
                    set: { enabled in
                        store.editDeck(scope, actionName: enabled ? "Enable Action" : "Disable Action", undoManager: undoManager) {
                            $0.updateSlot(slot.actionID) { $0.isEnabled = enabled }
                        }
                    }
                ))
                Picker("Location", selection: Binding(
                    get: { location },
                    set: { newLocation in
                        store.editDeck(scope, actionName: "Move Action", undoManager: undoManager) {
                            $0.moveSlot(slot.actionID, to: newLocation, at: nil)
                        }
                    }
                )) {
                    Text("Top Level").tag(DeckLocation.primary)
                    ForEach(deck.stacks) { stack in
                        Text("Stack: \(stack.name)").tag(DeckLocation.stack(stack.id))
                    }
                }
                if location == .primary {
                    Picker("Show in", selection: Binding(
                        get: { slot.placement },
                        set: { placement in
                            store.editDeck(scope, actionName: "Change Placement", undoManager: undoManager) {
                                $0.updateSlot(slot.actionID) { $0.placement = placement }
                            }
                        }
                    )) {
                        ForEach(ActionPlacement.allCases) { Text($0.title).tag($0) }
                    }
                } else {
                    Text("Actions in stacks appear in the Action Shelf under the stack’s name.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if case .builtIn(.searchWeb) = descriptor.kind {
                Section("Search") {
                    Picker("Search engine", selection: store.binding(\.general.searchEngine)) {
                        ForEach(SearchEngine.allCases) { Text($0.title).tag($0) }
                    }
                    if store.configuration.general.searchEngine == .custom {
                        Text("Set the custom URL in General.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if case .custom(let custom) = descriptor.kind {
                CustomActionEditor(action: custom, scope: scope, selection: $selection)
                    .id(custom.id)
            }
        }
        .formStyle(.grouped)
    }
}

/// Editing for user-created actions. Text fields commit on Return or when focus leaves,
/// so each edit is a single undo step.
private struct CustomActionEditor: View {
    let action: CustomActionDefinition
    let scope: DeckScope
    @Binding var selection: DeckSelection?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    @State private var name = ""
    @State private var template = ""
    @State private var prefix = ""
    @State private var suffix = ""
    @State private var showsSymbolPicker = false
    @State private var installedShortcuts: [String] = []
    @State private var shortcutsError: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name, template, prefix, suffix
    }

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        Section("Action") {
            TextField("Name", text: $name)
                .focused($focusedField, equals: .name)
                .onSubmit(commitName)
            LabeledContent("Symbol") {
                Button {
                    showsSymbolPicker = true
                } label: {
                    Image(systemName: action.symbol)
                        .frame(width: 28, height: 20)
                }
                .popover(isPresented: $showsSymbolPicker) {
                    SymbolPicker(selection: Binding(
                        get: { action.symbol },
                        set: { symbol in save { $0.symbol = symbol } }
                    ))
                }
                .accessibilityLabel("Symbol, \(action.symbol)")
            }
        }
        .onAppear(perform: loadDrafts)
        // Undo and redo change the action underneath the fields; show what's stored.
        .onChange(of: action) { if focusedField == nil { loadDrafts() } }
        .onDisappear {
            commitName()
            commitTemplate()
            commitWrap()
        }
        .onChange(of: focusedField) { old, _ in
            switch old {
            case .name: commitName()
            case .template: commitTemplate()
            case .prefix, .suffix: commitWrap()
            case nil: break
            }
        }

        switch action.kind {
        case .webSearch, .openURL:
            Section {
                TextField("URL", text: $template, prompt: Text("https://example.com/search?q={selection}"), axis: .vertical)
                    .lineLimit(1...3)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .template)
                    .onSubmit(commitTemplate)
                if let error = URLTemplate(template).validate(requiresPlaceholder: isWebSearch) {
                    Label(error.description, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(isWebSearch ? "Search URL" : "URL")
            } footer: {
                Text("{selection} is replaced with the percent-encoded selection. Only http, https, mailto, maps and dict links are allowed.")
                    .foregroundStyle(.secondary)
            }
        case .wrap:
            Section("Wrap With") {
                TextField("Before", text: $prefix)
                    .focused($focusedField, equals: .prefix)
                    .onSubmit(commitWrap)
                TextField("After", text: $suffix)
                    .focused($focusedField, equals: .suffix)
                    .onSubmit(commitWrap)
                LabeledContent("Example", value: "\(prefix)selection\(suffix)")
            }
        case .transform(let steps):
            TransformStepsEditor(steps: steps) { newSteps in
                save { $0.kind = .transform(newSteps) }
            }
        case .shortcut(let shortcutName):
            Section {
                Picker("Shortcut", selection: Binding(
                    get: { shortcutName },
                    set: { newName in save { $0.kind = .shortcut(name: newName) } }
                )) {
                    Text("Choose…").tag("")
                    ForEach(shortcutChoices(current: shortcutName), id: \.self) { Text($0).tag($0) }
                }
                if let shortcutsError {
                    Text(shortcutsError).font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Ask before sending text", isOn: Binding(
                    get: { action.confirmsBeforeSending },
                    set: { value in save { $0.confirmsBeforeSending = value } }
                ))
            } header: {
                Text("Apple Shortcut")
            } footer: {
                Text("The selected text leaves Pluck’s local processing and is passed to the Shortcut, which may send it elsewhere. Pluck shows any text the Shortcut returns.")
                    .foregroundStyle(.secondary)
            }
            .task { await loadShortcuts() }
        }

        Section {
            HStack {
                Button("Duplicate") {
                    if let id = store.duplicateCustomAction(action.id, undoManager: undoManager) {
                        selection = .action(id)
                    }
                }
                Spacer()
                Button("Delete Action", role: .destructive) {
                    store.deleteCustomAction(action.id, undoManager: undoManager)
                    selection = nil
                }
            }
        }
    }

    private var isWebSearch: Bool {
        if case .webSearch = action.kind { return true }
        return false
    }

    private func loadDrafts() {
        name = action.name
        switch action.kind {
        case .webSearch(let value), .openURL(let value):
            template = value
        case .wrap(let before, let after):
            prefix = before
            suffix = after
        default:
            break
        }
    }

    private func save(_ change: (inout CustomActionDefinition) -> Void) {
        var copy = action
        change(&copy)
        guard copy != action else { return }
        store.updateCustomAction(copy, undoManager: undoManager)
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            name = action.name
            return
        }
        save { $0.name = trimmed }
    }

    private func commitTemplate() {
        save { definition in
            switch definition.kind {
            case .webSearch: definition.kind = .webSearch(template: template.trimmingCharacters(in: .whitespacesAndNewlines))
            case .openURL: definition.kind = .openURL(template: template.trimmingCharacters(in: .whitespacesAndNewlines))
            default: break
            }
        }
    }

    private func commitWrap() {
        save { definition in
            guard case .wrap = definition.kind else { return }
            definition.kind = .wrap(prefix: prefix, suffix: suffix)
        }
    }

    private func shortcutChoices(current: String) -> [String] {
        var names = installedShortcuts
        if !current.isEmpty, !names.contains(current) { names.insert(current, at: 0) }
        return names
    }

    private func loadShortcuts() async {
        do {
            installedShortcuts = try await environment.shortcutRunner.installedShortcuts()
            shortcutsError = installedShortcuts.isEmpty ? "No shortcuts are installed. Create one in the Shortcuts app." : nil
        } catch {
            shortcutsError = error.description
        }
    }
}

/// Ordered list of built-in transformations for a Transform Text action.
private struct TransformStepsEditor: View {
    let steps: [TextTransform]
    let onChange: ([TextTransform]) -> Void

    var body: some View {
        Section {
            if steps.isEmpty {
                Text("Add at least one step.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text(step.title)
                    Spacer()
                    Button("Move Up", systemImage: "chevron.up") { move(index, by: -1) }
                        .labelStyle(.iconOnly)
                        .disabled(index == 0)
                    Button("Move Down", systemImage: "chevron.down") { move(index, by: 1) }
                        .labelStyle(.iconOnly)
                        .disabled(index == steps.count - 1)
                    Button("Remove", systemImage: "minus.circle") {
                        var copy = steps
                        copy.remove(at: index)
                        onChange(copy)
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
            }
            Menu("Add Step") {
                ForEach(TextTransform.allCases) { transform in
                    Button(transform.title) { onChange(steps + [transform]) }
                }
            }
        } header: {
            Text("Steps")
        } footer: {
            Text("Steps run in order on this Mac. Nothing leaves Pluck.")
                .foregroundStyle(.secondary)
        }
    }

    private func move(_ index: Int, by offset: Int) {
        var copy = steps
        let target = index + offset
        guard copy.indices.contains(target) else { return }
        copy.swapAt(index, target)
        onChange(copy)
    }
}

/// Renaming and deleting a stack.
private struct StackInspector: View {
    let scope: DeckScope
    let stack: ActionStack
    @Binding var selection: DeckSelection?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager
    @State private var name = ""

    var body: some View {
        Form {
            Section("Stack") {
                TextField("Name", text: $name)
                    .onSubmit(commit)
                LabeledContent("Actions", value: "\(stack.slots.count)")
                Text("Stacks appear as labeled groups in the Action Shelf. Drag actions onto a stack’s section to add them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Delete Stack", role: .destructive) {
                    environment.configurationStore.deleteStack(stack.id, in: scope, undoManager: undoManager)
                    selection = nil
                }
            } footer: {
                Text("Its actions move to the top level, shown in the Action Shelf.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { name = stack.name }
        .onChange(of: stack.name) { name = stack.name }
        .onDisappear(perform: commit)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != stack.name else { return }
        environment.configurationStore.editDeck(scope, actionName: "Rename Stack", undoManager: undoManager) { deck in
            guard let index = deck.stacks.firstIndex(where: { $0.id == stack.id }) else { return }
            deck.stacks[index].name = trimmed
        }
    }
}
