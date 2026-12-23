import Foundation
import Testing
@testable import Pluck

@Suite("Configuration encoding, migration and recovery")
struct ConfigurationTests {
    @Test func roundTripsThroughJSON() throws {
        var configuration = PluckConfiguration()
        configuration.general.interfaceSize = .comfortable
        configuration.general.hotKey = HotKeyCombination(keyCode: 12, carbonModifiers: 256)
        configuration.appearance.accent = .green
        let custom = CustomActionDefinition(name: "Wiki", symbol: "globe", kind: .webSearch(template: "https://en.wikipedia.org/w/index.php?search={selection}"))
        configuration.customActions = [custom]
        configuration.defaultDeck.primary.insert(ActionSlot(custom.actionID), at: 0)
        configuration.windowTitleRules = [WindowTitleRule(pattern: "*Private*")]
        configuration.pausedUntil = Date(timeIntervalSince1970: 1_800_000_000)
        let normalized = configuration.normalized()

        let data = try ConfigurationMigrator.encode(normalized)
        let decoded = try ConfigurationMigrator.decode(data)
        #expect(decoded.configuration == normalized)
        #expect(decoded.migratedFrom == nil)
        #expect(decoded.configuration.defaultDeck.primary.first?.actionID == custom.actionID)
    }

    @Test func missingFieldsFallBackToDefaults() throws {
        let decoded = try ConfigurationMigrator.decode(Data(#"{"schemaVersion":2}"#.utf8))
        #expect(decoded.configuration.general == GeneralPreferences())
        #expect(decoded.configuration.defaultDeck.allActionIDs == DeckConfiguration.standard.allActionIDs)
        #expect(!decoded.configuration.hasCompletedOnboarding)
    }

    @Test func explicitlyClearedShortcutStaysCleared() throws {
        let decoded = try ConfigurationMigrator.decode(Data(#"{"schemaVersion":2,"general":{"hotKey":null}}"#.utf8))
        #expect(decoded.configuration.general.hotKey == nil)
    }

    @Test func rejectsFutureSchemas() {
        #expect(throws: ConfigurationMigrator.Failure.unsupportedVersion(99)) {
            try ConfigurationMigrator.decode(Data(#"{"schemaVersion":99}"#.utf8))
        }
        #expect(throws: ConfigurationMigrator.Failure.unreadable) {
            try ConfigurationMigrator.decode(Data("not json".utf8))
        }
    }

    @Test func migratesVersionOne() throws {
        let legacy = #"""
        {"version":1,"enabled":true,"autoShow":false,"enabledActions":["copy","searchWeb"],
         "excludedApps":["com.example.a","com.example.b"],"shortcut":{"keyCode":35,"modifiers":2304}}
        """#
        let decoded = try ConfigurationMigrator.decode(Data(legacy.utf8))
        let configuration = decoded.configuration
        #expect(decoded.migratedFrom == 1)
        #expect(configuration.schemaVersion == PluckConfiguration.currentSchemaVersion)
        #expect(!configuration.general.appearsAutomatically)
        #expect(configuration.general.hotKey == HotKeyCombination(keyCode: 35, carbonModifiers: 2304))
        #expect(configuration.excludedApplications.map(\.bundleIdentifier) == ["com.example.a", "com.example.b"])
        #expect(configuration.defaultDeck.slot(for: .builtIn(.copy))?.isEnabled == true)
        #expect(configuration.defaultDeck.slot(for: .builtIn(.searchWeb))?.isEnabled == true)
        #expect(configuration.defaultDeck.slot(for: .builtIn(.cut))?.isEnabled == false)
        #expect(configuration.hasCompletedOnboarding)
    }

    @Test func normalizationRepairsDecks() {
        let known = CustomActionDefinition(name: "Keep", symbol: "star", kind: .wrap(prefix: "<", suffix: ">"))
        var configuration = PluckConfiguration()
        configuration.customActions = [known]
        configuration.defaultDeck = DeckConfiguration(
            primary: [
                ActionSlot(.copy),
                ActionSlot(.copy),
                ActionSlot(ActionID(rawValue: "builtin.fromTheFuture")),
                ActionSlot(ActionID.custom(UUID())),
            ],
            stacks: []
        )
        let normalized = configuration.normalized()
        let ids = normalized.defaultDeck.allActionIDs
        #expect(ids.filter { $0 == .builtIn(.copy) }.count == 1)
        #expect(!ids.contains(ActionID(rawValue: "builtin.fromTheFuture")))
        #expect(ids.contains(known.actionID))
        #expect(Set(BuiltInAction.allCases.map(\.actionID)).isSubset(of: Set(ids)))
        // Built-ins missing from a stored deck come back disabled, never silently enabled.
        #expect(normalized.defaultDeck.slot(for: .builtIn(.cut))?.isEnabled == false)
    }
}

@Suite("Atomic configuration file")
struct ConfigurationFileStoreTests {
    @Test func firstLaunchUsesDefaults() {
        let store = ConfigurationFileStore(directory: Fixtures.temporaryDirectory())
        #expect(store.load() == .defaults(firstLaunch: true))
    }

    @Test func saveThenLoad() throws {
        let store = ConfigurationFileStore(directory: Fixtures.temporaryDirectory())
        var configuration = PluckConfiguration().normalized()
        configuration.hasCompletedOnboarding = true
        try store.save(configuration)
        #expect(store.load() == .loaded(configuration))
    }

    @Test func keepsPreviousCopyAsBackup() throws {
        let store = ConfigurationFileStore(directory: Fixtures.temporaryDirectory())
        var first = PluckConfiguration().normalized()
        first.general.interfaceSize = .compact
        try store.save(first)
        var second = first
        second.general.interfaceSize = .comfortable
        try store.save(second)
        let backup = try ConfigurationMigrator.decode(Data(contentsOf: store.backupURL)).configuration
        #expect(backup == first)
        #expect(store.load().configuration == second)
    }

    @Test func recoversFromCorruptFileUsingBackup() throws {
        let directory = Fixtures.temporaryDirectory()
        let store = ConfigurationFileStore(directory: directory)
        var configuration = PluckConfiguration().normalized()
        configuration.general.searchEngine = .kagi
        try store.save(configuration)
        try store.save(configuration)
        try Data("{ corrupt".utf8).write(to: store.fileURL)

        #expect(store.load() == .recoveredFromBackup(configuration))
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("unreadable") }
        #expect(quarantined.count == 1)
    }

    @Test func fallsBackToDefaultsWhenEverythingIsUnreadable() throws {
        let store = ConfigurationFileStore(directory: Fixtures.temporaryDirectory())
        try Data("garbage".utf8).write(to: store.fileURL)
        try Data("garbage".utf8).write(to: store.backupURL)
        #expect(store.load() == .defaults(firstLaunch: false))
    }

    @Test @MainActor func storeReportsRecovery() throws {
        let directory = Fixtures.temporaryDirectory()
        let fileStore = ConfigurationFileStore(directory: directory)
        try Data("garbage".utf8).write(to: fileStore.fileURL)
        let store = ConfigurationStore(fileStore: fileStore)
        #expect(store.recoveryNotice != nil)
        #expect(store.configuration == PluckConfiguration.default.normalized())
    }

    @Test @MainActor func undoAndRedoDeckEdits() {
        let store = ConfigurationStore(fileStore: nil)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let original = store.configuration.defaultDeck
        undoManager.beginUndoGrouping()
        store.editDeck(.defaultDeck, actionName: "Reorder", undoManager: undoManager) {
            $0.move(in: .primary, fromOffsets: IndexSet(integer: 0), toOffset: 3)
        }
        undoManager.endUndoGrouping()
        let edited = store.configuration.defaultDeck
        #expect(edited != original)
        undoManager.undo()
        #expect(store.configuration.defaultDeck == original)
        undoManager.redo()
        #expect(store.configuration.defaultDeck == edited)
    }

    @Test @MainActor func deletingCustomActionIsUndoable() {
        let store = ConfigurationStore(fileStore: nil)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        let id = store.addCustomAction(.template(for: .wrap(prefix: "", suffix: "")), to: .defaultDeck, undoManager: undoManager)
        undoManager.endUndoGrouping()
        guard let uuid = id.customID else {
            Issue.record("Expected custom id")
            return
        }
        undoManager.beginUndoGrouping()
        store.deleteCustomAction(uuid, undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(store.configuration.customAction(for: id) == nil)
        #expect(!store.configuration.defaultDeck.contains(id))
        undoManager.undo()
        #expect(store.configuration.customAction(for: id) != nil)
        #expect(store.configuration.defaultDeck.contains(id))
    }
}

@Suite("Deck editing")
struct DeckConfigurationTests {
    private var deck: DeckConfiguration {
        DeckConfiguration(
            primary: [ActionSlot(.copy), ActionSlot(.cut), ActionSlot(.searchWeb), ActionSlot(.lookUp)],
            stacks: [ActionStack(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "S", slots: [ActionSlot(.uppercase)])]
        )
    }

    @Test func moveWithinListUsesDropSemantics() {
        var deck = deck
        deck.moveSlot(.builtIn(.copy), to: .primary, at: 3)
        #expect(deck.primary.map(\.actionID) == [.builtIn(.cut), .builtIn(.searchWeb), .builtIn(.copy), .builtIn(.lookUp)])
        deck.moveSlot(.builtIn(.lookUp), to: .primary, at: 0)
        #expect(deck.primary.first?.actionID == .builtIn(.lookUp))
    }

    @Test func moveBetweenListsAndStacks() {
        var deck = deck
        let stack = deck.stacks[0].id
        deck.moveSlot(.builtIn(.cut), to: .stack(stack), at: 0)
        #expect(deck.stacks[0].slots.map(\.actionID) == [.builtIn(.cut), .builtIn(.uppercase)])
        #expect(!deck.primary.contains { $0.actionID == .builtIn(.cut) })
        deck.moveSlot(.builtIn(.uppercase), to: .primary, at: nil)
        #expect(deck.primary.last?.actionID == .builtIn(.uppercase))
        #expect(deck.location(of: .builtIn(.uppercase))?.location == .primary)
    }

    @Test func standardDeckContainsEveryBuiltInOnce() {
        let ids = DeckConfiguration.standard.allActionIDs
        #expect(ids.count == Set(ids).count)
        #expect(Set(ids) == Set(BuiltInAction.allCases.map(\.actionID)))
    }
}
