import Foundation
import Observation

/// Which deck an edit targets.
enum DeckScope: Hashable, Sendable {
    case defaultDeck
    case profile(UUID)
}

/// Single source of truth for everything the user configures. SwiftUI views observe
/// it; AppKit controllers read from it. Saves are debounced and atomic.
@MainActor
@Observable
final class ConfigurationStore {
    private(set) var configuration: PluckConfiguration
    /// Shown once in Settings when the file had to be recovered or migrated.
    private(set) var recoveryNotice: String?

    @ObservationIgnored private let fileStore: ConfigurationFileStore?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var onChange: ((PluckConfiguration, PluckConfiguration) -> Void)?

    init(fileStore: ConfigurationFileStore?) {
        self.fileStore = fileStore
        let result = fileStore?.load() ?? .defaults(firstLaunch: true)
        configuration = result.configuration.normalized()
        switch result {
        case .recoveredFromBackup:
            recoveryNotice = "Pluck restored your settings from a backup because the settings file couldn’t be read."
        case .defaults(firstLaunch: false):
            recoveryNotice = "Pluck couldn’t read its settings file and started with default settings. The unreadable file was kept next to the new one."
        case .migrated(_, let version):
            Log.persistence.info("Migrated configuration from schema \(version, privacy: .public)")
        default:
            break
        }
    }

    func dismissRecoveryNotice() {
        recoveryNotice = nil
    }

    // MARK: - Generic updates

    func update(_ change: (inout PluckConfiguration) -> Void) {
        var copy = configuration
        change(&copy)
        apply(copy)
    }

    /// Applies an edit that the user can undo and redo from the Edit menu.
    func updateUndoably(_ actionName: String, undoManager: UndoManager?, _ change: (inout PluckConfiguration) -> Void) {
        let previous = configuration
        var copy = configuration
        change(&copy)
        guard copy != previous else { return }
        apply(copy)
        registerUndo(restoring: previous, actionName: actionName, undoManager: undoManager)
    }

    /// Undo and redo put back only the fields this edit changed, so a setting changed in
    /// between (the shortcut, a pause, an intelligence option) isn't reverted with it.
    private func registerUndo(restoring previous: PluckConfiguration, actionName: String, undoManager: UndoManager?) {
        registerUndo(from: configuration, to: previous, actionName: actionName, undoManager: undoManager)
    }

    /// Registers a step that turns the edit's `edited` fields back into `original`, and
    /// whose own undo (redo) goes the other way.
    private func registerUndo(from edited: PluckConfiguration, to original: PluckConfiguration, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            store.apply(Self.merging(store.configuration, changesFrom: edited, to: original))
            store.registerUndo(from: original, to: edited, actionName: actionName, undoManager: undoManager)
        }
        undoManager.setActionName(actionName)
    }

    /// `target` with every field that differs between `old` and `new` set to its `new` value.
    nonisolated static func merging(_ target: PluckConfiguration, changesFrom old: PluckConfiguration, to new: PluckConfiguration) -> PluckConfiguration {
        var result = target
        func take<Value: Equatable>(_ field: WritableKeyPath<PluckConfiguration, Value>) {
            if old[keyPath: field] != new[keyPath: field] { result[keyPath: field] = new[keyPath: field] }
        }
        take(\.general)
        take(\.appearance)
        take(\.intelligence)
        take(\.defaultDeck)
        take(\.customActions)
        take(\.profiles)
        take(\.excludedApplications)
        take(\.windowTitleRules)
        take(\.excludedWebsites)
        take(\.pausedUntil)
        take(\.hasCompletedOnboarding)
        return result
    }

    private func apply(_ newValue: PluckConfiguration) {
        let old = configuration
        configuration = newValue.normalized()
        guard configuration != old else { return }
        scheduleSave()
        onChange?(old, configuration)
    }

    // MARK: - Decks

    func deck(for scope: DeckScope) -> DeckConfiguration {
        switch scope {
        case .defaultDeck:
            return configuration.defaultDeck
        case .profile(let id):
            return configuration.profiles.first { $0.id == id }?.deck ?? configuration.defaultDeck
        }
    }

    func editDeck(_ scope: DeckScope, actionName: String, undoManager: UndoManager?, _ change: (inout DeckConfiguration) -> Void) {
        updateUndoably(actionName, undoManager: undoManager) { configuration in
            switch scope {
            case .defaultDeck:
                change(&configuration.defaultDeck)
            case .profile(let id):
                guard let index = configuration.profiles.firstIndex(where: { $0.id == id }) else { return }
                change(&configuration.profiles[index].deck)
            }
        }
    }

    // MARK: - Custom actions

    @discardableResult
    func addCustomAction(_ action: CustomActionDefinition, to scope: DeckScope, undoManager: UndoManager?) -> ActionID {
        updateUndoably("Add Action", undoManager: undoManager) { configuration in
            configuration.customActions.append(action)
            // Normalization appends the new action to every other deck.
            switch scope {
            case .defaultDeck:
                configuration.defaultDeck.primary.append(ActionSlot(action.actionID))
            case .profile(let id):
                if let index = configuration.profiles.firstIndex(where: { $0.id == id }) {
                    configuration.profiles[index].deck.primary.append(ActionSlot(action.actionID))
                }
            }
        }
        return action.actionID
    }

    func updateCustomAction(_ action: CustomActionDefinition, undoManager: UndoManager?) {
        updateUndoably("Edit Action", undoManager: undoManager) { configuration in
            guard let index = configuration.customActions.firstIndex(where: { $0.id == action.id }) else { return }
            configuration.customActions[index] = action
        }
    }

    @discardableResult
    func duplicateCustomAction(_ id: UUID, undoManager: UndoManager?) -> ActionID? {
        guard let original = configuration.customActions.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = original.name + " Copy"
        updateUndoably("Duplicate Action", undoManager: undoManager) { configuration in
            configuration.customActions.append(copy)
            func insertAfterOriginal(in deck: inout DeckConfiguration) {
                if let location = deck.location(of: original.actionID) {
                    var slot = deck.slot(for: original.actionID) ?? ActionSlot(copy.actionID)
                    slot.actionID = copy.actionID
                    deck.insert(slot, into: location.location, at: location.index + 1)
                }
            }
            insertAfterOriginal(in: &configuration.defaultDeck)
            for index in configuration.profiles.indices {
                insertAfterOriginal(in: &configuration.profiles[index].deck)
            }
        }
        return copy.actionID
    }

    func deleteCustomAction(_ id: UUID, undoManager: UndoManager?) {
        updateUndoably("Delete Action", undoManager: undoManager) { configuration in
            let actionID = ActionID.custom(id)
            configuration.customActions.removeAll { $0.id == id }
            configuration.defaultDeck.removeSlot(actionID)
            for index in configuration.profiles.indices {
                configuration.profiles[index].deck.removeSlot(actionID)
            }
        }
    }

    /// Restores the built-in layout. Custom actions are kept, appended in their current order.
    func restoreDefaultDeck(_ scope: DeckScope, undoManager: UndoManager?) {
        editDeck(scope, actionName: "Restore Default Actions", undoManager: undoManager) { deck in
            let customSlots = deck.allSlots.filter { $0.actionID.customID != nil }
            var restored = DeckConfiguration.standard
            restored.primary.append(contentsOf: customSlots)
            deck = restored
        }
    }

    // MARK: - Stacks

    @discardableResult
    func addStack(named name: String, to scope: DeckScope, undoManager: UndoManager?) -> UUID {
        let id = UUID()
        editDeck(scope, actionName: "New Stack", undoManager: undoManager) { deck in
            deck.stacks.append(ActionStack(id: id, name: name, slots: []))
        }
        return id
    }

    /// Deletes a stack; its actions move to the end of the top-level list.
    func deleteStack(_ id: UUID, in scope: DeckScope, undoManager: UndoManager?) {
        editDeck(scope, actionName: "Delete Stack", undoManager: undoManager) { deck in
            guard let index = deck.stacks.firstIndex(where: { $0.id == id }) else { return }
            let slots = deck.stacks[index].slots.map { slot -> ActionSlot in
                var slot = slot
                slot.placement = .shelfOnly
                return slot
            }
            deck.stacks.remove(at: index)
            deck.primary.append(contentsOf: slots)
        }
    }

    // MARK: - Profiles and rules

    @discardableResult
    func addProfile(bundleIdentifier: String, displayName: String, undoManager: UndoManager?) -> UUID {
        if let existing = configuration.profiles.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return existing.id
        }
        let profile = AppProfile(bundleIdentifier: bundleIdentifier, displayName: displayName, deck: configuration.defaultDeck)
        updateUndoably("Add Profile", undoManager: undoManager) { $0.profiles.append(profile) }
        return profile.id
    }

    func removeProfile(_ id: UUID, undoManager: UndoManager?) {
        updateUndoably("Remove Profile", undoManager: undoManager) { $0.profiles.removeAll { $0.id == id } }
    }

    func setExcluded(_ excluded: Bool, bundleIdentifier: String, displayName: String, undoManager: UndoManager? = nil) {
        updateUndoably(excluded ? "Exclude App" : "Include App", undoManager: undoManager) { configuration in
            configuration.excludedApplications.removeAll { $0.bundleIdentifier == bundleIdentifier }
            if excluded {
                configuration.excludedApplications.append(ExcludedApplication(bundleIdentifier: bundleIdentifier, displayName: displayName))
            }
        }
    }

    /// Adds a website exclusion. Returns false when the text isn’t a domain.
    @discardableResult
    func addExcludedWebsite(_ input: String, undoManager: UndoManager? = nil) -> Bool {
        guard let domain = WebsiteDomain.normalize(input) else { return false }
        updateUndoably("Exclude Website", undoManager: undoManager) { configuration in
            if let index = configuration.excludedWebsites.firstIndex(where: { $0.domain == domain }) {
                configuration.excludedWebsites[index].isEnabled = true
            } else {
                configuration.excludedWebsites.append(ExcludedWebsite(domain: domain))
            }
        }
        return true
    }

    func removeExcludedWebsite(_ id: UUID, undoManager: UndoManager? = nil) {
        updateUndoably("Remove Website", undoManager: undoManager) { configuration in
            configuration.excludedWebsites.removeAll { $0.id == id }
        }
    }

    func setExcludedWebsite(_ id: UUID, enabled: Bool, undoManager: UndoManager? = nil) {
        updateUndoably(enabled ? "Exclude Website" : "Include Website", undoManager: undoManager) { configuration in
            guard let index = configuration.excludedWebsites.firstIndex(where: { $0.id == id }) else { return }
            configuration.excludedWebsites[index].isEnabled = enabled
        }
    }

    /// Whether an enabled rule covers this page host.
    func isExcludedWebsite(host: String) -> Bool {
        configuration.excludedWebsites.contains { $0.isEnabled && WebsiteDomain.host(host, matches: $0.domain) }
    }

    /// Turns “Pause on this site” on or off for a page host.
    func toggleWebsitePause(host: String) {
        if isExcludedWebsite(host: host) {
            update { configuration in
                configuration.excludedWebsites.removeAll { $0.isEnabled && WebsiteDomain.host(host, matches: $0.domain) }
            }
        } else {
            addExcludedWebsite(host)
        }
    }

    func isExcluded(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return configuration.excludedApplications.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    // MARK: - Pause

    var isPaused: Bool {
        guard let until = configuration.pausedUntil else { return false }
        return until > Date()
    }

    func pause(for duration: TimeInterval) {
        update { $0.pausedUntil = Date().addingTimeInterval(duration) }
    }

    func pauseUntilTomorrow() {
        let calendar = Calendar.current
        let tomorrow = calendar.startOfDay(for: Date().addingTimeInterval(86_400))
        update { $0.pausedUntil = tomorrow }
    }

    func resume() {
        update { $0.pausedUntil = nil }
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let fileStore else { return }
        do {
            try fileStore.save(configuration)
        } catch {
            Log.persistence.error("Saving configuration failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
