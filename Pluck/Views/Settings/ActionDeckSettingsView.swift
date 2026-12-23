import SwiftUI

/// Settings › Action Deck: the Default Deck organizer.
struct ActionDeckSettingsView: View {
    var body: some View {
        ActionDeckEditor(scope: .defaultDeck)
            .frame(minWidth: 700, idealWidth: 820, minHeight: 520, idealHeight: 640)
    }
}

/// The flat, rounded inspector panel used beside lists in Pluck's windows.
enum InspectorMetrics {
    static let width: CGFloat = 300
    static let gutter: CGFloat = 12
    static let radius: CGFloat = 18
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    static let fill = Color(nsColor: .quaternaryLabelColor).opacity(0.6)
}

/// What is selected in the organizer list.
enum DeckSelection: Hashable {
    case action(ActionID)
    case stack(UUID)
}

/// Full organizer for one deck: searchable list with drag-and-drop, inspector and a
/// live preview. Used for the Default Deck and for per-app decks.
struct ActionDeckEditor: View {
    let scope: DeckScope

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager
    @State private var selection: DeckSelection?
    @State private var searchText = ""
    @State private var confirmingRestore = false

    private var store: ConfigurationStore { environment.configurationStore }
    private var deck: DeckConfiguration { store.deck(for: scope) }
    private var registry: ActionRegistry { ActionRegistry(customActions: store.configuration.customActions) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, SettingsMetrics.contentInset)
                .padding(.vertical, 10)
            Divider()
            // The inspector is the Macloving inset panel: its width is reserved in the
            // layout, with one gutter between it and the list.
            HStack(spacing: InspectorMetrics.gutter) {
                ActionDeckList(scope: scope, deck: deck, registry: registry, searchText: searchText, selection: $selection)
                    .frame(minWidth: 320, maxWidth: .infinity)
                ActionInspectorView(scope: scope, selection: $selection)
                    .scrollContentBackground(.hidden)
                    .frame(width: InspectorMetrics.width)
                    .frame(maxHeight: .infinity)
                    .background(InspectorMetrics.fill, in: InspectorMetrics.shape)
                    .clipShape(InspectorMetrics.shape)
                    .padding([.top, .bottom, .trailing], InspectorMetrics.gutter)
            }
            Divider()
            DeckPreviewView(deck: deck, registry: registry)
                .padding(.horizontal, SettingsMetrics.contentInset)
                .padding(.vertical, 12)
        }
        .confirmationDialog("Restore the default actions?", isPresented: $confirmingRestore) {
            Button("Restore Defaults", role: .destructive) {
                store.restoreDefaultDeck(scope, undoManager: undoManager)
                selection = nil
            }
        } message: {
            Text("Built-in actions return to their original order, stacks and settings. Your own actions are kept at the end. You can undo this.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search actions", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { searchText = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .frame(maxWidth: 260)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary.opacity(0.6)))

            Spacer()

            AddActionMenu(scope: scope, selection: $selection)

            ControlGroup {
                Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                    .disabled(!(undoManager?.canUndo ?? false))
                    .help(undoManager?.undoMenuItemTitle ?? "Undo")
                Button("Redo", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
                    .disabled(!(undoManager?.canRedo ?? false))
                    .help(undoManager?.redoMenuItemTitle ?? "Redo")
            }
            .controlGroupStyle(.navigation)
            .fixedSize()

            Button("Restore Defaults…") { confirmingRestore = true }
        }
    }
}

/// The “+” menu for creating actions and stacks.
struct AddActionMenu: View {
    let scope: DeckScope
    @Binding var selection: DeckSelection?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    var body: some View {
        Menu {
            Section("New Action") {
                button("Web Search…", systemImage: "globe", kind: .webSearch(template: ""))
                button("Open URL…", systemImage: "arrow.up.forward.app", kind: .openURL(template: ""))
                button("Wrap Text…", systemImage: "text.append", kind: .wrap(prefix: "", suffix: ""))
                button("Transform Text…", systemImage: "wand.and.stars", kind: .transform([]))
                button("Run Shortcut…", systemImage: "square.on.square.dashed", kind: .shortcut(name: ""))
            }
            Divider()
            Button("New Stack", systemImage: "square.stack") {
                let id = environment.configurationStore.addStack(named: "New Stack", to: scope, undoManager: undoManager)
                selection = .stack(id)
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .fixedSize()
        .help("Add an action or stack")
    }

    private func button(_ title: String, systemImage: String, kind: CustomActionDefinition.Kind) -> some View {
        Button(title, systemImage: systemImage) {
            let action = CustomActionDefinition.template(for: kind)
            let id = environment.configurationStore.addCustomAction(action, to: scope, undoManager: undoManager)
            selection = .action(id)
        }
    }
}
