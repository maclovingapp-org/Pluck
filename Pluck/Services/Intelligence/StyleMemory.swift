import Foundation

/// A remembered word or phrase.
struct MemoryEntry: Sendable, Codable, Hashable, Identifiable {
    var text: String
    var count: Int
    var lastUsed: Date
    /// Added by hand in Settings; never expires.
    var isManual: Bool

    var id: String { text.lowercased() }
}

/// A correction the person chose (“teh” → “the”).
struct CorrectionEntry: Sendable, Codable, Hashable, Identifiable {
    var original: String
    var replacement: String
    var count: Int
    var lastUsed: Date

    var id: String { original.lowercased() + "→" + replacement }
}

/// On-device personalization for spelling, rewriting and prediction. Pure value type;
/// `StyleMemoryStore` handles encryption, persistence and settings.
struct StyleMemory: Sendable, Codable, Equatable {
    static let currentVersion = 1
    static let wordLimit = 500
    static let correctionLimit = 500
    static let phraseLimit = 800

    var version = Self.currentVersion
    var personalWords: [MemoryEntry] = []
    var corrections: [CorrectionEntry] = []
    var phrases: [MemoryEntry] = []
    var tones: [String: Int] = [:]

    var isEmpty: Bool { personalWords.isEmpty && corrections.isEmpty && phrases.isEmpty && tones.isEmpty }

    // MARK: - Personal words

    mutating func addPersonalWord(_ word: String, manual: Bool, now: Date = Date()) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !trimmed.isEmpty, trimmed.count <= 45, !trimmed.contains(" ") else { return }
        if let index = personalWords.firstIndex(where: { $0.id == trimmed.lowercased() }) {
            personalWords[index].count += 1
            personalWords[index].lastUsed = now
            personalWords[index].isManual = personalWords[index].isManual || manual
            if manual { personalWords[index].text = trimmed }
        } else {
            personalWords.append(MemoryEntry(text: trimmed, count: 1, lastUsed: now, isManual: manual))
        }
        trim(&personalWords, limit: Self.wordLimit)
    }

    func isPersonalWord(_ word: String) -> Bool {
        let key = word.lowercased()
        return personalWords.contains { $0.id == key }
    }

    // MARK: - Corrections

    mutating func recordCorrection(from original: String, to replacement: String, now: Date = Date()) {
        guard original.lowercased() != replacement.lowercased(), !original.isEmpty, !replacement.isEmpty,
              original.count <= 45, replacement.count <= 45 else { return }
        if let index = corrections.firstIndex(where: { $0.original.lowercased() == original.lowercased() && $0.replacement == replacement }) {
            corrections[index].count += 1
            corrections[index].lastUsed = now
        } else {
            corrections.append(CorrectionEntry(original: original, replacement: replacement, count: 1, lastUsed: now))
        }
        if corrections.count > Self.correctionLimit {
            corrections.sort { ($0.count, $0.lastUsed) > ($1.count, $1.lastUsed) }
            corrections.removeLast(corrections.count - Self.correctionLimit)
        }
    }

    /// Replacements the person chose before for this word, most frequent first.
    func preferredCorrections(for word: String) -> [String] {
        let key = word.lowercased()
        return corrections
            .filter { $0.original.lowercased() == key }
            .sorted { ($0.count, $0.lastUsed) > ($1.count, $1.lastUsed) }
            .map(\.replacement)
    }

    /// Orders suggestions so previously chosen corrections come first.
    func rank(_ suggestions: [String], for word: String) -> [String] {
        let preferred = preferredCorrections(for: word)
        guard !preferred.isEmpty else { return suggestions }
        var ordered = preferred.filter { candidate in suggestions.contains { $0.lowercased() == candidate.lowercased() } || suggestions.isEmpty }
        for suggestion in suggestions where !ordered.contains(where: { $0.lowercased() == suggestion.lowercased() }) {
            ordered.append(suggestion)
        }
        // A remembered correction the dictionary didn't offer still leads.
        if let favorite = preferred.first, !ordered.contains(favorite) { ordered.insert(favorite, at: 0) }
        return ordered
    }

    // MARK: - Phrases

    mutating func recordPhrases(from text: String, now: Date = Date()) {
        for phrase in PhraseExtractor.phrases(in: text) {
            if let index = phrases.firstIndex(where: { $0.id == phrase.lowercased() }) {
                phrases[index].count += 1
                phrases[index].lastUsed = now
            } else {
                phrases.append(MemoryEntry(text: phrase, count: 1, lastUsed: now, isManual: false))
            }
        }
        trim(&phrases, limit: Self.phraseLimit)
    }

    /// Continues the text from a remembered phrase when its last words match the start of
    /// the phrase. Returns words shaped like a model reply (the word being typed in full,
    /// then what follows), for `PredictionNormalizer`. Phrases count once written twice.
    func completion(for context: String) -> String? {
        let partial = PredictionNormalizer.partialWord(in: context).lowercased()
        let words = PhraseExtractor.words(in: context)
        guard words.count >= 2 else { return nil }
        let candidates = phrases.filter { $0.count >= 2 || $0.isManual }
            .sorted { ($0.count, $0.lastUsed) > ($1.count, $1.lastUsed) }
        let maximumOverlap = min(4, words.count)
        // Split each phrase once, not once per overlap: this runs on every typing pause.
        let split = candidates.map { phrase in
            let phraseWords = PhraseExtractor.words(in: phrase.text)
            return (phraseWords, phraseWords.prefix(maximumOverlap).map { $0.lowercased() })
        }
        for overlap in stride(from: maximumOverlap, through: 2, by: -1) {
            let tail = words.suffix(overlap).map { $0.lowercased() }
            for (phraseWords, lowercased) in split {
                guard phraseWords.count >= overlap else { continue }
                let head = lowercased.prefix(overlap)
                guard Array(head.dropLast()) == Array(tail.dropLast()), let lastHead = head.last else { continue }
                if partial.isEmpty {
                    // The last word is complete: continue after it.
                    guard lastHead == tail.last, phraseWords.count > overlap else { continue }
                    return phraseWords.dropFirst(overlap).prefix(PredictionNormalizer.maximumWords).joined(separator: " ")
                }
                // The last word is being typed: complete it, then continue.
                guard lastHead.hasPrefix(partial), lastHead.count > partial.count || phraseWords.count > overlap else { continue }
                return phraseWords.dropFirst(overlap - 1).prefix(PredictionNormalizer.maximumWords).joined(separator: " ")
            }
        }
        return nil
    }

    // MARK: - Tones

    mutating func recordTone(_ key: String) {
        tones[key, default: 0] += 1
    }

    var preferredToneKey: String? {
        tones.filter { $0.value >= 3 }.max { $0.value < $1.value }?.key
    }

    // MARK: - Guidance

    func guidance(forContext context: String? = nil) -> WritingGuidance {
        var guidance = WritingGuidance()
        guidance.personalWords = personalWords
            .sorted { ($0.isManual ? 1 : 0, $0.count) > ($1.isManual ? 1 : 0, $1.count) }
            .prefix(40).map(\.text)
        guidance.preferredToneKey = preferredToneKey
        if let context {
            let recent = Set(PhraseExtractor.words(in: String(context.suffix(200))).map { $0.lowercased() })
            guidance.phrases = phrases
                .filter { $0.count >= 2 || $0.isManual }
                .map { entry in (entry, PhraseExtractor.words(in: entry.text).filter { recent.contains($0.lowercased()) }.count) }
                .filter { $0.1 > 0 }
                .sorted { ($0.1, $0.0.count) > ($1.1, $1.0.count) }
                .prefix(10).map(\.0.text)
        }
        return guidance
    }

    // MARK: - Retention

    mutating func prune(olderThan interval: TimeInterval?, now: Date = Date()) {
        guard let interval else { return }
        let cutoff = now.addingTimeInterval(-interval)
        personalWords.removeAll { !$0.isManual && $0.lastUsed < cutoff }
        phrases.removeAll { !$0.isManual && $0.lastUsed < cutoff }
        corrections.removeAll { $0.lastUsed < cutoff }
    }

    private func trimmed(_ entries: [MemoryEntry], limit: Int) -> [MemoryEntry] {
        guard entries.count > limit else { return entries }
        let manual = entries.filter(\.isManual)
        let learned = entries.filter { !$0.isManual }.sorted { ($0.count, $0.lastUsed) > ($1.count, $1.lastUsed) }
        return manual + learned.prefix(max(limit - manual.count, 0))
    }

    private func trim(_ entries: inout [MemoryEntry], limit: Int) {
        entries = trimmed(entries, limit: limit)
    }
}

/// Picks short, reusable phrases out of text, skipping anything that looks private.
enum PhraseExtractor {
    static let minimumWords = 3
    static let maximumWords = 8

    private static let edgePunctuation = CharacterSet(charactersIn: ".,;:!?\"“”()[]{}")

    static func words(in text: String) -> [String] {
        text.split { $0.isWhitespace }.map { word in
            String(word).trimmingCharacters(in: edgePunctuation)
        }.filter { !$0.isEmpty }
    }

    /// Clauses of 3–8 words. Numbers, links, addresses and handles are never kept.
    static func phrases(in text: String) -> [String] {
        var result: [String] = []
        for sentence in WritingPrompts.sentences(in: text) {
            for clause in sentence.split(whereSeparator: { ",;:\n".contains($0) }) {
                let clauseWords = words(in: String(clause))
                guard clauseWords.count >= minimumWords, !clauseWords.contains(where: isSensitive) else { continue }
                let phrase = clauseWords.prefix(maximumWords).joined(separator: " ")
                if !result.contains(where: { $0.lowercased() == phrase.lowercased() }) {
                    result.append(phrase)
                }
            }
        }
        return result
    }

    private static func isSensitive(_ word: String) -> Bool {
        if word.contains(where: \.isNumber) { return true }
        if word.contains("@") || word.contains("://") || word.hasPrefix("www.") || word.hasPrefix("#") { return true }
        if LinkDetector.standaloneWebLink(in: word) != nil { return true }
        return false
    }
}
