import CryptoKit
import Foundation
import Observation

/// Supplies the key that encrypts the style memory file.
protocol MemoryKeyProviding: Sendable {
    func key() throws -> SymmetricKey
    func deleteKey()
}

/// Keeps a random 256-bit key in its own file, readable only by the current user and
/// excluded from backups, next to (but separate from) the encrypted memory.
///
/// The login keychain would be the textbook place, but Pluck builds are signed ad hoc:
/// every update changes the signature, and macOS would then ask for the login password
/// before Pluck could read its own key. A key file avoids that prompt while still keeping
/// the memory unreadable in backups, Spotlight and copies of the memory file alone.
struct FileMemoryKeyProvider: MemoryKeyProviding {
    let url: URL

    func key() throws -> SymmetricKey {
        if FileManager.default.fileExists(atPath: url.path) {
            // A key that can't be read right now must not be replaced: the memory it
            // encrypts would be lost for good.
            let data = try Data(contentsOf: url)
            if data.count == 32 { return SymmetricKey(data: data) }
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var resource = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? resource.setResourceValues(values)
        return key
    }

    func deleteKey() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// A key that lives only in memory, for tests and for stores without a file.
struct EphemeralMemoryKeyProvider: MemoryKeyProviding {
    private let stored = SymmetricKey(size: .bits256)
    func key() throws -> SymmetricKey { stored }
    func deleteKey() {}
}

/// Encrypts and decrypts the memory with AES-GCM.
enum StyleMemoryVault {
    static func seal(_ memory: StyleMemory, key: SymmetricKey) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(memory)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw CocoaError(.coderInvalidValue) }
        return combined
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> StyleMemory {
        let box = try AES.GCM.SealedBox(combined: data)
        let plaintext = try AES.GCM.open(box, using: key)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(StyleMemory.self, from: plaintext)
    }
}

/// Owns the style memory: loads it lazily (so the key is read only when a
/// feature needs it), applies the person's learning settings, prunes expired entries and
/// saves an encrypted copy. Nothing here logs remembered text.
@MainActor
@Observable
final class StyleMemoryStore {
    enum LoadState: Equatable {
        case notLoaded
        case loaded
        case failed(String)
    }

    private(set) var memory = StyleMemory()
    private(set) var loadState: LoadState = .notLoaded

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let keyProvider: any MemoryKeyProviding
    @ObservationIgnored private let preferences: () -> IntelligencePreferences
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var lastPrune = Date.distantPast
    /// Sentences already learned from typing in this session, so a pause doesn't count
    /// the same sentence twice.
    @ObservationIgnored private var learnedSentences = Set<Int>()

    init(fileURL: URL?, keyProvider: any MemoryKeyProviding, preferences: @escaping () -> IntelligencePreferences) {
        self.fileURL = fileURL
        self.keyProvider = keyProvider
        self.preferences = preferences
    }

    private var isEnabled: Bool {
        let settings = preferences()
        return settings.isEnabled && settings.memoryEnabled
    }

    // MARK: - Loading

    func loadIfNeeded() {
        guard loadState == .notLoaded else {
            pruneIfDue()
            return
        }
        guard let fileURL else {
            loadState = .loaded
            return
        }
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let data = try Data(contentsOf: fileURL)
                memory = try StyleMemoryVault.open(data, key: keyProvider.key())
            }
            loadState = .loaded
            pruneIfDue(force: true)
        } catch {
            Log.persistence.error("Style memory could not be opened")
            loadState = .failed("Pluck couldn’t open its style memory. Clearing it starts a new one.")
        }
    }

    /// Applies a changed retention setting right away.
    func applyRetention() {
        loadIfNeeded()
        pruneIfDue(force: true)
    }

    // MARK: - Reading

    func guidance(forContext context: String? = nil) -> WritingGuidance {
        guard isEnabled else { return .none }
        loadIfNeeded()
        guard loadState == .loaded else { return .none }
        return memory.guidance(forContext: context)
    }

    func isPersonalWord(_ word: String) -> Bool {
        guard isEnabled else { return false }
        loadIfNeeded()
        return memory.isPersonalWord(word)
    }

    func rank(_ suggestions: [String], for word: String) -> [String] {
        guard isEnabled else { return suggestions }
        loadIfNeeded()
        return memory.rank(suggestions, for: word)
    }

    func completion(for context: String) -> String? {
        guard isEnabled, preferences().phraseSource != .off else { return nil }
        loadIfNeeded()
        return memory.completion(for: context)
    }

    // MARK: - Learning

    func addPersonalWord(_ word: String, manual: Bool) {
        guard isEnabled else { return }
        mutate { $0.addPersonalWord(word, manual: manual) }
    }

    func recordCorrection(from original: String, to replacement: String) {
        guard isEnabled else { return }
        mutate { $0.recordCorrection(from: original, to: replacement) }
    }

    /// Text the person accepted through Pluck: a prediction, rewrite or correction.
    func recordAcceptedText(_ text: String) {
        guard preferences().learnsFromPluck else { return }
        mutate { $0.recordPhrases(from: text) }
    }

    /// Text typed in an app, learned only when the person chose to learn from typing.
    /// Only finished sentences are considered.
    func observeTyping(_ textBeforeCursor: String, bundleIdentifier: String?) {
        guard preferences().learnsTyping(in: bundleIdentifier) else { return }
        let sentences = WritingPrompts.sentences(in: textBeforeCursor).dropLast()
        let fresh = sentences.filter { learnedSentences.insert($0.hashValue).inserted }
        guard !fresh.isEmpty else { return }
        if learnedSentences.count > 2_000 { learnedSentences.removeAll() }
        mutate { memory in fresh.forEach { memory.recordPhrases(from: $0) } }
    }

    func recordTone(_ task: WritingTask) {
        guard isEnabled, let key = task.memoryKey else { return }
        mutate { $0.recordTone(key) }
    }

    // MARK: - Editing (Settings)

    func removePersonalWord(_ id: String) { mutate { $0.personalWords.removeAll { $0.id == id } } }
    func removeCorrection(_ id: String) { mutate { $0.corrections.removeAll { $0.id == id } } }
    func removePhrase(_ id: String) { mutate { $0.phrases.removeAll { $0.id == id } } }
    func resetTones() { mutate { $0.tones.removeAll() } }

    /// Deletes everything, including the encrypted file and its key.
    func clearAll() {
        saveTask?.cancel()
        saveTask = nil
        memory = StyleMemory()
        learnedSentences.removeAll()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        keyProvider.deleteKey()
        loadState = fileURL == nil ? .loaded : .notLoaded
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        write()
    }

    // MARK: - Private

    private func mutate(_ change: (inout StyleMemory) -> Void) {
        loadIfNeeded()
        guard loadState == .loaded else { return }
        change(&memory)
        scheduleSave()
    }

    private func pruneIfDue(force: Bool = false) {
        guard loadState == .loaded, force || Date().timeIntervalSince(lastPrune) > 3_600 else { return }
        lastPrune = Date()
        let before = memory
        memory.prune(olderThan: preferences().memoryRetention.interval)
        if memory != before { scheduleSave() }
    }

    /// Typing can change memory every sentence; changes are written together at most every
    /// 10 seconds (and on quit) rather than re-encrypting the file each time.
    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self else { return }
            saveTask = nil
            write()
        }
    }

    private func write() {
        guard let fileURL, loadState == .loaded else { return }
        do {
            if memory.isEmpty {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }
            let data = try StyleMemoryVault.seal(memory, key: keyProvider.key())
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            var url = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            Log.persistence.error("Style memory could not be saved")
        }
    }
}
