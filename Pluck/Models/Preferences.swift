import Foundation

enum PlacementPreference: String, Sendable, Codable, CaseIterable, Identifiable {
    case automatic
    case above
    case below

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .above: "Above Selection"
        case .below: "Below Selection"
        }
    }
}

/// How far the pointer may travel away from the strip before it dismisses.
enum PointerAwayDismissal: String, Sendable, Codable, CaseIterable, Identifiable {
    case never
    case relaxed
    case standard
    case quick

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: "Never"
        case .relaxed: "Relaxed"
        case .standard: "Standard"
        case .quick: "Quick"
        }
    }

    /// Distance in points from the strip's frame. `nil` disables pointer-away dismissal.
    var tolerance: CGFloat? {
        switch self {
        case .never: nil
        case .relaxed: 220
        case .standard: 130
        case .quick: 64
        }
    }
}

enum InterfaceSize: String, Sendable, Codable, CaseIterable, Identifiable {
    case compact
    case standard
    case comfortable

    var id: String { rawValue }
    var title: String {
        switch self {
        case .compact: "Compact"
        case .standard: "Standard"
        case .comfortable: "Comfortable"
        }
    }
}

enum ColorSchemePreference: String, Sendable, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Accent choices limited to semantic system colors so contrast stays system-managed.
enum AccentChoice: String, Sendable, Codable, CaseIterable, Identifiable {
    case system
    case blue
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case graphite

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System Accent"
        default: rawValue.capitalized
        }
    }
}

struct GeneralPreferences: Sendable, Codable, Hashable {
    var isEnabled = true
    var appearsAutomatically = true
    var showsMenuBarIcon = true
    /// When off, the Dock icon appears only while Settings or onboarding is open.
    var showsDockIcon = true
    /// Open Pluck when you log in. Pluck keeps macOS's Login Items in step with this.
    var opensAtLogin = true
    var placement: PlacementPreference = .automatic
    var pointerAwayDismissal: PointerAwayDismissal = .standard
    var interfaceSize: InterfaceSize = .standard
    var hotKey: HotKeyCombination? = .standard
    var searchEngine: SearchEngine = .duckDuckGo
    var customSearchTemplate = ""
    /// Selections longer than this (UTF-16 units) are ignored before any processing.
    var maximumSelectionLength = 50_000
    /// Spell-checking language code; `nil` follows the primary system spelling language.
    var spellingLanguage: String?

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = GeneralPreferences()
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        appearsAutomatically = try container.decodeIfPresent(Bool.self, forKey: .appearsAutomatically) ?? defaults.appearsAutomatically
        showsMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showsMenuBarIcon) ?? defaults.showsMenuBarIcon
        showsDockIcon = try container.decodeIfPresent(Bool.self, forKey: .showsDockIcon) ?? defaults.showsDockIcon
        opensAtLogin = try container.decodeIfPresent(Bool.self, forKey: .opensAtLogin) ?? defaults.opensAtLogin
        placement = (try? container.decodeIfPresent(PlacementPreference.self, forKey: .placement)) ?? defaults.placement
        pointerAwayDismissal = (try? container.decodeIfPresent(PointerAwayDismissal.self, forKey: .pointerAwayDismissal)) ?? defaults.pointerAwayDismissal
        interfaceSize = (try? container.decodeIfPresent(InterfaceSize.self, forKey: .interfaceSize)) ?? defaults.interfaceSize
        if container.contains(.hotKey) {
            hotKey = try container.decodeIfPresent(HotKeyCombination.self, forKey: .hotKey)
        } else {
            hotKey = defaults.hotKey
        }
        searchEngine = (try? container.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? defaults.searchEngine
        customSearchTemplate = try container.decodeIfPresent(String.self, forKey: .customSearchTemplate) ?? ""
        maximumSelectionLength = try container.decodeIfPresent(Int.self, forKey: .maximumSelectionLength) ?? defaults.maximumSelectionLength
        spellingLanguage = try container.decodeIfPresent(String.self, forKey: .spellingLanguage)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, appearsAutomatically, showsMenuBarIcon, showsDockIcon, opensAtLogin, placement, pointerAwayDismissal
        case interfaceSize, hotKey, searchEngine, customSearchTemplate, maximumSelectionLength, spellingLanguage
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(appearsAutomatically, forKey: .appearsAutomatically)
        try container.encode(showsMenuBarIcon, forKey: .showsMenuBarIcon)
        try container.encode(showsDockIcon, forKey: .showsDockIcon)
        try container.encode(opensAtLogin, forKey: .opensAtLogin)
        try container.encode(placement, forKey: .placement)
        try container.encode(pointerAwayDismissal, forKey: .pointerAwayDismissal)
        try container.encode(interfaceSize, forKey: .interfaceSize)
        try container.encode(hotKey, forKey: .hotKey)
        try container.encode(searchEngine, forKey: .searchEngine)
        try container.encode(customSearchTemplate, forKey: .customSearchTemplate)
        try container.encode(maximumSelectionLength, forKey: .maximumSelectionLength)
        try container.encodeIfPresent(spellingLanguage, forKey: .spellingLanguage)
    }
}

struct AppearancePreferences: Sendable, Codable, Hashable {
    var colorScheme: ColorSchemePreference = .system
    var accent: AccentChoice = .system
    var reducesAnimation = false

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        colorScheme = (try? container.decodeIfPresent(ColorSchemePreference.self, forKey: .colorScheme)) ?? .system
        accent = (try? container.decodeIfPresent(AccentChoice.self, forKey: .accent)) ?? .system
        reducesAnimation = try container.decodeIfPresent(Bool.self, forKey: .reducesAnimation) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case colorScheme, accent, reducesAnimation
    }
}
