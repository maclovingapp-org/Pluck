import Foundation

/// Everything Pluck persists. Contains preferences, action configuration and
/// application identifiers only — never selected text or clipboard contents.
struct PluckConfiguration: Sendable, Codable, Hashable {
    static let currentSchemaVersion = 4

    var schemaVersion: Int
    var general: GeneralPreferences
    var appearance: AppearancePreferences
    var intelligence: IntelligencePreferences
    var defaultDeck: DeckConfiguration
    var customActions: [CustomActionDefinition]
    var profiles: [AppProfile]
    var excludedApplications: [ExcludedApplication]
    var windowTitleRules: [WindowTitleRule]
    var excludedWebsites: [ExcludedWebsite]
    var pausedUntil: Date?
    var hasCompletedOnboarding: Bool

    init(
        general: GeneralPreferences = GeneralPreferences(),
        appearance: AppearancePreferences = AppearancePreferences(),
        intelligence: IntelligencePreferences = IntelligencePreferences(),
        defaultDeck: DeckConfiguration = .standard,
        customActions: [CustomActionDefinition] = [],
        profiles: [AppProfile] = [],
        excludedApplications: [ExcludedApplication] = [],
        windowTitleRules: [WindowTitleRule] = [],
        excludedWebsites: [ExcludedWebsite] = [],
        pausedUntil: Date? = nil,
        hasCompletedOnboarding: Bool = false
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.general = general
        self.appearance = appearance
        self.intelligence = intelligence
        self.defaultDeck = defaultDeck
        self.customActions = customActions
        self.profiles = profiles
        self.excludedApplications = excludedApplications
        self.windowTitleRules = windowTitleRules
        self.excludedWebsites = excludedWebsites
        self.pausedUntil = pausedUntil
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }

    static let `default` = PluckConfiguration()

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        general = try container.decodeIfPresent(GeneralPreferences.self, forKey: .general) ?? GeneralPreferences()
        appearance = try container.decodeIfPresent(AppearancePreferences.self, forKey: .appearance) ?? AppearancePreferences()
        intelligence = try container.decodeIfPresent(IntelligencePreferences.self, forKey: .intelligence) ?? IntelligencePreferences()
        defaultDeck = try container.decodeIfPresent(DeckConfiguration.self, forKey: .defaultDeck) ?? .standard
        customActions = try container.decodeIfPresent([CustomActionDefinition].self, forKey: .customActions) ?? []
        profiles = try container.decodeIfPresent([AppProfile].self, forKey: .profiles) ?? []
        excludedApplications = try container.decodeIfPresent([ExcludedApplication].self, forKey: .excludedApplications) ?? []
        windowTitleRules = try container.decodeIfPresent([WindowTitleRule].self, forKey: .windowTitleRules) ?? []
        excludedWebsites = try container.decodeIfPresent([ExcludedWebsite].self, forKey: .excludedWebsites) ?? []
        pausedUntil = try container.decodeIfPresent(Date.self, forKey: .pausedUntil)
        hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, general, appearance, intelligence, defaultDeck, customActions, profiles
        case excludedApplications, windowTitleRules, excludedWebsites, pausedUntil, hasCompletedOnboarding
    }

    /// Schema 3 introduced the Apple Intelligence actions.
    func addingWritingActions() -> PluckConfiguration {
        var copy = self
        copy.defaultDeck = defaultDeck.addingWritingActions()
        copy.profiles = profiles.map { profile in
            var profile = profile
            profile.deck = profile.deck.addingWritingActions()
            return profile
        }
        return copy
    }

    /// Schema 4 made Tab / ⇧Tab the prediction keys; untouched 1.3.0 defaults follow.
    func upgradingPredictionKeys() -> PluckConfiguration {
        var copy = self
        if intelligence.acceptAllHotKey == IntelligencePreferences.legacyAcceptAll {
            copy.intelligence.acceptAllHotKey = IntelligencePreferences.defaultAcceptAll
        }
        if intelligence.acceptWordHotKey == IntelligencePreferences.legacyAcceptWord {
            copy.intelligence.acceptWordHotKey = IntelligencePreferences.defaultAcceptWord
        }
        return copy
    }

    var customActionIDs: Set<ActionID> { Set(customActions.map(\.actionID)) }

    func customAction(for id: ActionID) -> CustomActionDefinition? {
        guard let uuid = id.customID else { return nil }
        return customActions.first { $0.id == uuid }
    }

    /// Repairs references after decoding or migration so every deck is internally consistent.
    func normalized() -> PluckConfiguration {
        var copy = self
        copy.schemaVersion = Self.currentSchemaVersion
        let customIDs = customActionIDs
        copy.defaultDeck = defaultDeck.reconciled(customActionIDs: customIDs)
        copy.profiles = profiles.map { profile in
            var profile = profile
            profile.deck = profile.deck.reconciled(customActionIDs: customIDs)
            return profile
        }
        var seenDomains = Set<String>()
        copy.excludedWebsites = excludedWebsites.compactMap { website in
            guard let domain = WebsiteDomain.normalize(website.domain), seenDomains.insert(domain).inserted else { return nil }
            var website = website
            website.domain = domain
            return website
        }
        var seenExcluded = Set<String>()
        copy.excludedApplications = excludedApplications.filter { seenExcluded.insert($0.bundleIdentifier).inserted }
        copy.general.maximumSelectionLength = min(max(general.maximumSelectionLength, 1_000), 500_000)
        copy.intelligence = intelligence.normalized()
        return copy
    }
}
