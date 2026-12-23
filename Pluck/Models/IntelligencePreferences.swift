import Carbon.HIToolbox
import Foundation

/// When Apple Intelligence looks at a selection without being asked.
enum WritingCheckMode: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Single words automatically; sentences only through an action.
    case smart
    /// Every editable selection, words and sentences.
    case automatic
    /// Only when an AI action is chosen.
    case onDemand

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "Smart"
        case .automatic: "Automatic"
        case .onDemand: "On Demand"
        }
    }

    var summary: String {
        switch self {
        case .smart: "Selecting a single word refines its spelling suggestions with the surrounding sentence, and catches correctly spelled wrong words such as “there” for “their”. Sentences are checked when you choose an action."
        case .automatic: "Also proofreads every editable selection of several words in the background and offers the fixes in the strip. Uses more energy."
        case .onDemand: "Apple Intelligence runs only when you choose an action. Spelling suggestions come from the dictionary alone."
        }
    }

    /// Whether single-word spelling uses the model.
    var refinesWords: Bool { self != .onDemand }
}

/// Which model predicts the next words.
enum PredictionEngine: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Apple Intelligence's on-device model (Foundation Models).
    case appleIntelligence
    /// Qwen 2.5 0.5B, an open model downloaded from Qwen's official repository and run
    /// on this Mac with MLX.
    case qwen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .qwen: "Qwen 2.5 (open model)"
        }
    }

    var summary: String {
        switch self {
        case .appleIntelligence: "Built into macOS. No download."
        case .qwen: "More accurate and about 20× faster for next words in Pluck’s tests. Needs a one-time download from Qwen (about 1 GB, about 280 MB on disk). Runs entirely on this Mac."
        }
    }
}

/// Where the style memory may learn phrases from.
enum PhraseLearningSource: String, Sendable, Codable, CaseIterable, Identifiable {
    case off
    /// Predictions you accept, rewrites you apply and corrections you choose.
    case pluckOnly
    /// Text before the cursor in any editable field.
    case everything
    /// Text before the cursor, only in the apps you list.
    case chosenApps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Don’t Learn Phrases"
        case .pluckOnly: "From Pluck Only"
        case .everything: "From Everything I Type"
        case .chosenApps: "From Apps I Choose"
        }
    }

    var summary: String {
        switch self {
        case .off: "No phrases are stored."
        case .pluckOnly: "Learns from predictions you accept, rewrites you apply and corrections you choose. Never records what you type on your own."
        case .everything: "Learns from finished sentences in any editable field, except secure fields, excluded apps and excluded websites. Stores fragments of anything you write."
        case .chosenApps: "Learns from finished sentences only in the apps listed below."
        }
    }

    var readsTyping: Bool { self == .everything || self == .chosenApps }
}

enum MemoryRetention: String, Sendable, Codable, CaseIterable, Identifiable {
    case days30
    case days90
    case forever

    var id: String { rawValue }

    var title: String {
        switch self {
        case .days30: "30 Days"
        case .days90: "90 Days"
        case .forever: "Until I Clear It"
        }
    }

    /// Entries unused for longer than this expire. `nil` keeps them forever.
    var interval: TimeInterval? {
        switch self {
        case .days30: 30 * 86_400
        case .days90: 90 * 86_400
        case .forever: nil
        }
    }
}

/// Apple Intelligence settings. Everything runs on-device through the Foundation Models
/// framework; none of these settings enables any network service.
struct IntelligencePreferences: Sendable, Codable, Hashable {
    /// Tab. Registered only while a suggestion is showing, so Tab works normally otherwise.
    static let defaultAcceptAll = HotKeyCombination(keyCode: UInt32(kVK_Tab), carbonModifiers: 0)
    /// ⇧Tab
    static let defaultAcceptWord = HotKeyCombination(keyCode: UInt32(kVK_Tab), carbonModifiers: UInt32(shiftKey))
    /// The 1.3.0 defaults, upgraded to Tab / ⇧Tab by schema 4.
    static let legacyAcceptAll = HotKeyCombination(keyCode: UInt32(kVK_Tab), carbonModifiers: UInt32(optionKey))
    static let legacyAcceptWord = HotKeyCombination(keyCode: UInt32(kVK_Tab), carbonModifiers: UInt32(optionKey | shiftKey))
    static let predictionDelayRange: ClosedRange<Double> = 0.2...1.5

    var isEnabled = true
    var checkMode: WritingCheckMode = .smart
    /// Harper's offline grammar checking (English). Independent of Apple Intelligence.
    var grammarCheckEnabled = true

    var predictionEnabled = false
    var predictionEngine: PredictionEngine = .appleIntelligence
    /// Seconds without typing before a prediction is requested.
    var predictionDelay = 0.5
    var acceptAllHotKey: HotKeyCombination? = Self.defaultAcceptAll
    var acceptWordHotKey: HotKeyCombination? = Self.defaultAcceptWord
    var predictionExcludedApps: [ExcludedApplication] = []

    var memoryEnabled = true
    var phraseSource: PhraseLearningSource = .pluckOnly
    var phraseApps: [ExcludedApplication] = []
    var memoryRetention: MemoryRetention = .days90

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = IntelligencePreferences()
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        checkMode = (try? container.decodeIfPresent(WritingCheckMode.self, forKey: .checkMode)) ?? defaults.checkMode
        grammarCheckEnabled = try container.decodeIfPresent(Bool.self, forKey: .grammarCheckEnabled) ?? defaults.grammarCheckEnabled
        predictionEnabled = try container.decodeIfPresent(Bool.self, forKey: .predictionEnabled) ?? defaults.predictionEnabled
        predictionEngine = (try? container.decodeIfPresent(PredictionEngine.self, forKey: .predictionEngine)) ?? defaults.predictionEngine
        predictionDelay = try container.decodeIfPresent(Double.self, forKey: .predictionDelay) ?? defaults.predictionDelay
        if container.contains(.acceptAllHotKey) {
            acceptAllHotKey = try container.decodeIfPresent(HotKeyCombination.self, forKey: .acceptAllHotKey)
        }
        if container.contains(.acceptWordHotKey) {
            acceptWordHotKey = try container.decodeIfPresent(HotKeyCombination.self, forKey: .acceptWordHotKey)
        }
        predictionExcludedApps = try container.decodeIfPresent([ExcludedApplication].self, forKey: .predictionExcludedApps) ?? []
        memoryEnabled = try container.decodeIfPresent(Bool.self, forKey: .memoryEnabled) ?? defaults.memoryEnabled
        phraseSource = (try? container.decodeIfPresent(PhraseLearningSource.self, forKey: .phraseSource)) ?? defaults.phraseSource
        phraseApps = try container.decodeIfPresent([ExcludedApplication].self, forKey: .phraseApps) ?? []
        memoryRetention = (try? container.decodeIfPresent(MemoryRetention.self, forKey: .memoryRetention)) ?? defaults.memoryRetention
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, checkMode, grammarCheckEnabled, predictionEnabled, predictionEngine, predictionDelay, acceptAllHotKey, acceptWordHotKey
        case predictionExcludedApps, memoryEnabled, phraseSource, phraseApps, memoryRetention
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(checkMode, forKey: .checkMode)
        try container.encode(grammarCheckEnabled, forKey: .grammarCheckEnabled)
        try container.encode(predictionEnabled, forKey: .predictionEnabled)
        try container.encode(predictionEngine, forKey: .predictionEngine)
        try container.encode(predictionDelay, forKey: .predictionDelay)
        try container.encode(acceptAllHotKey, forKey: .acceptAllHotKey)
        try container.encode(acceptWordHotKey, forKey: .acceptWordHotKey)
        try container.encode(predictionExcludedApps, forKey: .predictionExcludedApps)
        try container.encode(memoryEnabled, forKey: .memoryEnabled)
        try container.encode(phraseSource, forKey: .phraseSource)
        try container.encode(phraseApps, forKey: .phraseApps)
        try container.encode(memoryRetention, forKey: .memoryRetention)
    }

    /// Clamps values that came from an older or hand-edited file.
    func normalized() -> IntelligencePreferences {
        var copy = self
        copy.predictionDelay = min(max(predictionDelay, Self.predictionDelayRange.lowerBound), Self.predictionDelayRange.upperBound)
        var seen = Set<String>()
        copy.predictionExcludedApps = predictionExcludedApps.filter { seen.insert($0.bundleIdentifier).inserted }
        seen.removeAll()
        copy.phraseApps = phraseApps.filter { seen.insert($0.bundleIdentifier).inserted }
        return copy
    }

    func isPredictionExcluded(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return predictionExcludedApps.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    /// Whether finished sentences typed in this app may be learned.
    func learnsTyping(in bundleIdentifier: String?) -> Bool {
        guard isEnabled, memoryEnabled else { return false }
        switch phraseSource {
        case .everything: return true
        case .chosenApps: return bundleIdentifier.map { id in phraseApps.contains { $0.bundleIdentifier == id } } ?? false
        case .off, .pluckOnly: return false
        }
    }

    /// Whether text accepted through Pluck may be learned.
    var learnsFromPluck: Bool {
        isEnabled && memoryEnabled && phraseSource != .off
    }
}
