import SwiftUI
import UniformTypeIdentifiers

/// Native list of the deck: top-level actions first, then each stack as a section.
/// Rows reorder by dragging within a section and move between sections by dropping.
struct ActionDeckList: View {
    let scope: DeckScope
    let deck: DeckConfiguration
    let registry: ActionRegistry
    let searchText: String
    @Binding var selection: DeckSelection?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    private var store: ConfigurationStore { environment.configurationStore }
    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        List(selection: $selection) {
            Section {
                rows(deck.primary, in: .primary)
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quick Strip")
                    Text("The first five eligible actions fill the strip. The rest wait in the Action Shelf.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(deck.stacks) { stack in
                Section {
                    rows(stack.slots, in: .stack(stack.id))
                    if stack.slots.isEmpty, !isSearching {
                        Text("Drag actions here")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .onDrop(of: [UTType.utf8PlainText], isTargeted: nil) { providers in
                                receive(providers, into: .stack(stack.id), at: 0)
                                return true
                            }
                    }
                } header: {
                    StackHeader(stack: stack, scope: scope, isSelected: selection == .stack(stack.id)) {
                        selection = .stack(stack.id)
                    }
                }
            }
        }
        .listStyle(.inset)
        .environment(\.defaultMinListRowHeight, 34)
        .overlay {
            if isSearching, filtered(deck.allSlots).isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    @ViewBuilder
    private func rows(_ slots: [ActionSlot], in location: DeckLocation) -> some View {
        ForEach(filtered(slots)) { slot in
            if let descriptor = registry.descriptor(for: slot.actionID) {
                ActionDeckRow(scope: scope, slot: slot, descriptor: descriptor, location: location)
                    .tag(DeckSelection.action(slot.actionID))
                    .itemProvider { NSItemProvider(object: slot.actionID.rawValue as NSString) }
                    .contextMenu { contextMenu(for: slot, descriptor: descriptor, location: location) }
            }
        }
        .onMove(perform: isSearching ? nil : { source, destination in
            store.editDeck(scope, actionName: "Reorder Actions", undoManager: undoManager) {
                $0.move(in: location, fromOffsets: source, toOffset: destination)
            }
        })
        .onInsert(of: [UTType.utf8PlainText]) { index, providers in
            receive(providers, into: location, at: index)
        }
    }

    private func filtered(_ slots: [ActionSlot]) -> [ActionSlot] {
        guard isSearching else { return slots }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return slots.filter { slot in
            guard let descriptor = registry.descriptor(for: slot.actionID) else { return false }
            return descriptor.title.localizedCaseInsensitiveContains(query)
                || descriptor.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private func receive(_ providers: [NSItemProvider], into location: DeckLocation, at index: Int) {
        guard let provider = providers.first else { return }
        let scope = self.scope
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = (object as? NSString) as String? else { return }
            let id = ActionID(rawValue: raw)
            Task { @MainActor in
                let environment = AppEnvironment.shared
                guard environment.configurationStore.deck(for: scope).contains(id) else { return }
                environment.configurationStore.editDeck(scope, actionName: "Move Action", undoManager: environment.navigator.settingsUndoManager) {
                    $0.moveSlot(id, to: location, at: index)
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for slot: ActionSlot, descriptor: ActionDescriptor, location: DeckLocation) -> some View {
        Button(slot.isEnabled ? "Disable" : "Enable") {
            store.editDeck(scope, actionName: slot.isEnabled ? "Disable Action" : "Enable Action", undoManager: undoManager) {
                $0.updateSlot(slot.actionID) { $0.isEnabled.toggle() }
            }
        }
        if location == .primary {
            Picker("Show In", selection: Binding(
                get: { slot.placement },
                set: { placement in
                    store.editDeck(scope, actionName: "Change Placement", undoManager: undoManager) {
                        $0.updateSlot(slot.actionID) { $0.placement = placement }
                    }
                }
            )) {
                ForEach(ActionPlacement.allCases) { Text($0.title).tag($0) }
            }
        }
        Menu("Move To") {
            Button("Quick Strip (Top Level)") { move(slot.actionID, to: .primary) }
                .disabled(location == .primary)
            ForEach(deck.stacks) { stack in
                Button(stack.name) { move(slot.actionID, to: .stack(stack.id)) }
                    .disabled(location == .stack(stack.id))
            }
        }
        if case .custom(let custom) = descriptor.kind {
            Divider()
            Button("Duplicate") {
                if let id = store.duplicateCustomAction(custom.id, undoManager: undoManager) {
                    selection = .action(id)
                }
            }
            Button("Delete", role: .destructive) {
                store.deleteCustomAction(custom.id, undoManager: undoManager)
                selection = nil
            }
        }
    }

    private func move(_ id: ActionID, to location: DeckLocation) {
        store.editDeck(scope, actionName: "Move Action", undoManager: undoManager) {
            $0.moveSlot(id, to: location, at: nil)
        }
    }
}

/// One row: enable checkbox, symbol, title, availability and placement badges.
struct ActionDeckRow: View {
    let scope: DeckScope
    let slot: ActionSlot
    let descriptor: ActionDescriptor
    let location: DeckLocation

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { slot.isEnabled },
                set: { enabled in
                    environment.configurationStore.editDeck(scope, actionName: enabled ? "Enable Action" : "Disable Action", undoManager: undoManager) {
                        $0.updateSlot(slot.actionID) { $0.isEnabled = enabled }
                    }
                }
            )) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel("Enable \(descriptor.title)")

            Image(systemName: descriptor.symbol)
                .font(.system(size: 14))
                .frame(width: 22)
                .foregroundStyle(slot.isEnabled ? .primary : .tertiary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(descriptor.title)
                    .foregroundStyle(slot.isEnabled ? .primary : .secondary)
                Text(descriptor.availabilityNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if descriptor.isCustom {
                Badge(text: "Custom")
            }
            if location == .primary, slot.placement == .shelfOnly {
                Badge(text: "Shelf")
            }
            if descriptor.leavesDevice {
                Image(systemName: "arrow.up.forward.square")
                    .foregroundStyle(.secondary)
                    .help("Sends the selection outside Pluck")
                    .accessibilityLabel("Sends text outside Pluck")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(slot.isEnabled ? "On" : "Off")
    }
}

private struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(.quaternary))
            .foregroundStyle(.secondary)
    }
}

/// Section header for a stack with its management menu.
private struct StackHeader: View {
    let stack: ActionStack
    let scope: DeckScope
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.settingsUndoManager) private var undoManager

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack")
                        .accessibilityHidden(true)
                    Text(stack.name)
                        .textCase(nil)
                    Text("Stack")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .textCase(nil)
                }
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stack \(stack.name)")
            .accessibilityHint("Shows stack settings")
            Spacer()
            Menu {
                Button("Rename…", action: onSelect)
                Button("Move Up") { moveStack(by: -1) }
                    .disabled(index == 0)
                Button("Move Down") { moveStack(by: 1) }
                    .disabled(index == stackCount - 1)
                Divider()
                Button("Delete Stack", role: .destructive) {
                    environment.configurationStore.deleteStack(stack.id, in: scope, undoManager: undoManager)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Stack options")
        }
    }

    private var stacks: [ActionStack] { environment.configurationStore.deck(for: scope).stacks }
    private var index: Int { stacks.firstIndex { $0.id == stack.id } ?? 0 }
    private var stackCount: Int { stacks.count }

    private func moveStack(by offset: Int) {
        environment.configurationStore.editDeck(scope, actionName: "Move Stack", undoManager: undoManager) { deck in
            guard let current = deck.stacks.firstIndex(where: { $0.id == stack.id }) else { return }
            let target = current + offset
            guard deck.stacks.indices.contains(target) else { return }
            deck.stacks.swapAt(current, target)
        }
    }
}
