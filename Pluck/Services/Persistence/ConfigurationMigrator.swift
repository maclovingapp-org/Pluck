import Foundation

/// Decodes any configuration schema Pluck has ever written and upgrades it to the
/// current version.
///
/// Schema history:
/// * v1 — a flat file: `version`, `enabled`, `autoShow`, `enabledActions` (built-in raw
///   names), `excludedApps` (bundle identifiers) and `shortcut`.
/// * v2 — `PluckConfiguration`: decks with ordering, stacks and placement, custom
///   actions, per-app profiles, window rules and appearance.
/// * v3 — Apple Intelligence preferences; decks gain the Writing actions.
/// * v4 — prediction accept keys move from ⌥Tab / ⌥⇧Tab to Tab / ⇧Tab.
enum ConfigurationMigrator {
    enum Failure: Error, Equatable {
        case unreadable
        case unsupportedVersion(Int)
    }

    struct LegacyConfigurationV1: Decodable {
        var version: Int
        var enabled: Bool?
        var autoShow: Bool?
        var enabledActions: [String]?
        var excludedApps: [String]?
        var shortcut: Shortcut?

        struct Shortcut: Decodable {
            var keyCode: UInt32
            var modifiers: UInt32
        }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int?
        var version: Int?
    }

    /// Reads a file written by a newer Pluck as well as this version can: unknown fields are
    /// ignored and missing ones get defaults. Returns nil if it isn't from a newer version.
    static func decodeNewerVersion(_ data: Data) -> (configuration: PluckConfiguration, version: Int)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let version = (try? decoder.decode(VersionProbe.self, from: data))?.schemaVersion,
              version > PluckConfiguration.currentSchemaVersion,
              var configuration = try? decoder.decode(PluckConfiguration.self, from: data) else { return nil }
        configuration.schemaVersion = PluckConfiguration.currentSchemaVersion
        return (configuration.normalized(), version)
    }

    /// Returns the decoded configuration and the version it was migrated from, if any.
    static func decode(_ data: Data) throws(Failure) -> (configuration: PluckConfiguration, migratedFrom: Int?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let probe = try? decoder.decode(VersionProbe.self, from: data) else { throw .unreadable }

        if let schemaVersion = probe.schemaVersion {
            guard schemaVersion <= PluckConfiguration.currentSchemaVersion else {
                throw .unsupportedVersion(schemaVersion)
            }
            guard var configuration = try? decoder.decode(PluckConfiguration.self, from: data) else { throw .unreadable }
            if schemaVersion < 3 {
                configuration = configuration.addingWritingActions()
            }
            if schemaVersion < 4 {
                configuration = configuration.upgradingPredictionKeys()
            }
            let migratedFrom = schemaVersion < PluckConfiguration.currentSchemaVersion ? schemaVersion : nil
            return (configuration.normalized(), migratedFrom)
        }
        if probe.version == 1 {
            guard let legacy = try? decoder.decode(LegacyConfigurationV1.self, from: data) else { throw .unreadable }
            return (migrate(legacy), 1)
        }
        throw .unreadable
    }

    static func migrate(_ legacy: LegacyConfigurationV1) -> PluckConfiguration {
        var configuration = PluckConfiguration()
        configuration.general.isEnabled = legacy.enabled ?? true
        configuration.general.appearsAutomatically = legacy.autoShow ?? true
        if let shortcut = legacy.shortcut {
            configuration.general.hotKey = HotKeyCombination(keyCode: shortcut.keyCode, carbonModifiers: shortcut.modifiers)
        }
        if let enabledNames = legacy.enabledActions {
            let enabled = Set(enabledNames)
            var deck = DeckConfiguration.standard
            for slot in deck.allSlots {
                guard let action = slot.actionID.builtIn else { continue }
                deck.updateSlot(slot.actionID) { $0.isEnabled = enabled.contains(action.rawValue) }
            }
            configuration.defaultDeck = deck
        }
        configuration.excludedApplications = (legacy.excludedApps ?? []).map {
            ExcludedApplication(bundleIdentifier: $0, displayName: $0)
        }
        // A v1 user already went through setup.
        configuration.hasCompletedOnboarding = true
        return configuration.normalized()
    }

    static func encode(_ configuration: PluckConfiguration) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(configuration)
    }
}
