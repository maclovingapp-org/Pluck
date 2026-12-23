import AppKit
import Observation

/// Facade over the on-device model, its availability and the style memory. Views observe
/// `availability`; the coordinator and prediction controller ask it for guidance.
@MainActor
@Observable
final class IntelligenceService {
    @ObservationIgnored let model: any WritingModel
    @ObservationIgnored let memory: StyleMemoryStore
    @ObservationIgnored private let configuration: () -> PluckConfiguration
    @ObservationIgnored private let spellingLanguage: () -> String

    private(set) var availability: IntelligenceAvailability = .unavailable(.unknown)

    init(model: any WritingModel, memory: StyleMemoryStore, configuration: @escaping () -> PluckConfiguration, spellingLanguage: @escaping () -> String) {
        self.model = model
        self.memory = memory
        self.configuration = configuration
        self.spellingLanguage = spellingLanguage
        refresh()
    }

    var preferences: IntelligencePreferences { configuration().intelligence }

    /// The model's own availability, ignoring Pluck's switch (for Settings).
    var systemAvailability: IntelligenceAvailability {
        model.availability(language: spellingLanguage())
    }

    /// Re-reads availability. Cheap; called before each use and when Settings appear.
    @discardableResult
    func refresh() -> IntelligenceAvailability {
        let current: IntelligenceAvailability = preferences.isEnabled ? systemAvailability : .unavailable(.turnedOffInPluck)
        if current != availability { availability = current }
        return current
    }

    var isAvailable: Bool { refresh().isAvailable }

    /// Language name for prompts (“English”).
    var languageName: String? {
        Locale(identifier: "en").localizedString(forLanguageCode: spellingLanguage())
    }

    func guidance(forContext context: String? = nil) -> WritingGuidance {
        var guidance = memory.guidance(forContext: context)
        guidance.languageName = languageName
        return guidance
    }

    func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.speech",
        ]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// Spelling that respects the style memory: personal words are never flagged and
/// corrections chosen before lead the suggestions.
@MainActor
final class PersonalizedSpellingChecker: SpellingChecking {
    private let base: SystemSpellingChecker
    private let memory: StyleMemoryStore

    init(base: SystemSpellingChecker, memory: StyleMemoryStore) {
        self.base = base
        self.memory = memory
    }

    var language: String { base.language }

    func isMisspelled(_ word: String) -> Bool {
        guard base.isMisspelled(word) else { return false }
        return !memory.isPersonalWord(word)
    }

    func suggestions(for word: String) -> [String] {
        memory.rank(base.suggestions(for: word), for: word)
    }
}

extension SpellingChecking {
    /// Misspelled words in longer text with their dictionary candidates, for proofreading
    /// hints. Bounded so huge selections stay fast.
    func misspellings(in text: String, limit: Int = 12) -> [(word: String, candidates: [String])] {
        var seen = Set<String>()
        var result: [(word: String, candidates: [String])] = []
        for raw in text.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’") }).prefix(800) {
            let word = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
            guard word.count >= 2, seen.insert(word.lowercased()).inserted, isMisspelled(word) else { continue }
            result.append((word, Array(suggestions(for: word).prefix(3))))
            if result.count == limit { break }
        }
        return result
    }
}
