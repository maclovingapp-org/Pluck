import CryptoKit
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXNN
import Tokenizers

/// The open model Pluck can use for next-word prediction: Qwen 2.5 0.5B (base), Apache 2.0,
/// downloaded from Qwen's official repository at a pinned revision and verified against
/// the checksums Qwen publishes.
enum QwenModelSpec {
    static let repository = "Qwen/Qwen2.5-0.5B"
    static let revision = "060db6499f32faf8b98477b0a26969ef7d8b9987"
    static let licenseName = "Apache 2.0"
    static let pageURL = URL(string: "https://huggingface.co/Qwen/Qwen2.5-0.5B")!

    enum Checksum: Equatable {
        /// SHA-256 of the file (large files stored with Git LFS).
        case sha256(String)
        /// Git blob SHA-1 (small files).
        case gitBlob(String)
    }

    struct File: Equatable {
        var name: String
        var size: Int64
        var checksum: Checksum
    }

    static let files: [File] = [
        File(name: "config.json", size: 681, checksum: .gitBlob("141506237b9022c4ab3e01734cfafb9310b57d2d")),
        File(name: "generation_config.json", size: 138, checksum: .gitBlob("cbbb3133034e192527e5321b4c679154e4819ab8")),
        File(name: "merges.txt", size: 1_671_839, checksum: .gitBlob("20024bfe7c83998e9aeaf98a0cd6a2ce6306c2f0")),
        File(name: "tokenizer.json", size: 7_031_645, checksum: .gitBlob("443909a61d429dff23010e5bddd28ff530edda00")),
        File(name: "tokenizer_config.json", size: 7_228, checksum: .gitBlob("ba7e4c5637b9732dadcd66286ce48334e8b31e9e")),
        File(name: "vocab.json", size: 2_776_833, checksum: .gitBlob("4783fe10ac3adce15ac8f358ef5462739852c569")),
        File(name: "LICENSE", size: 11_343, checksum: .gitBlob("6634c8cc3133b3848ec74b9f275acaaa1ea618ab")),
        File(name: "model.safetensors", size: 988_097_824, checksum: .sha256("88c142557820ccad55bb59756bfcfcf891de9cc6202816bd346445188a0ed342")),
    ]

    static var downloadSize: Int64 { files.reduce(0) { $0 + $1.size } }

    static func url(for file: File) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.name)")!
    }

    /// Verifies a downloaded file against Qwen's published checksum.
    static func verify(_ url: URL, against file: File) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.size] as? NSNumber)?.int64Value == file.size else { return false }
        switch file.checksum {
        case .sha256(let expected):
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hex(hasher.finalize()) == expected
        case .gitBlob(let expected):
            return gitBlobHash(try Data(contentsOf: url)) == expected
        }
    }

    static func gitBlobHash(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hex(hasher.finalize())
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Bridges swift-transformers' tokenizer to MLX's protocol.
private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
        // Pluck uses the base model for plain text continuation only.
        throw MLXLMCommon.TokenizerError.missingChatTemplate
    }
}

private struct TokenizerFolderLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

/// Runs Qwen on this Mac with MLX. Loads on first use and unloads after a few idle minutes
/// so the ~300 MB of model memory isn't held while you aren't typing.
actor QwenEngine {
    struct Prediction: Sendable {
        var text: String
        /// Probability of the first predicted token, 0…1.
        var confidence: Double
    }

    /// Framing that makes a base model continue personal writing rather than web text.
    static let frame = "Message I am writing:\n\n"
    static let idleUnloadDelay: Duration = .seconds(300)

    let directory: URL
    private var container: ModelContainer?
    private var unloadTask: Task<Void, Never>?
    /// The load in progress, shared by every caller so the model is never loaded twice.
    private var loading: Task<ModelContainer, Error>?
    /// Bumped by `unload()`, so a load that finishes afterwards is thrown away.
    private var loadGeneration = 0

    init(directory: URL) {
        self.directory = directory
    }

    var isLoaded: Bool { container != nil }

    func load() async throws {
        scheduleUnload()
        guard container == nil else { return }
        let generation = loadGeneration
        let task: Task<ModelContainer, Error>
        if let loading {
            task = loading
        } else {
            Memory.cacheLimit = 32 * 1024 * 1024
            task = Task { [directory] in
                try await LLMModelFactory.shared.loadContainer(from: directory, using: TokenizerFolderLoader())
            }
            loading = task
        }
        let loaded: ModelContainer
        do {
            loaded = try await task.value
        } catch {
            if loading == task { loading = nil }
            throw error
        }
        if loading == task { loading = nil }
        // Unloaded while loading (turned off or removed): don't keep it in memory.
        guard generation == loadGeneration else { throw CancellationError() }
        if container == nil { container = loaded }
    }

    func unload() {
        unloadTask?.cancel()
        loadGeneration += 1
        loading = nil
        container = nil
        Memory.clearCache()
    }

    /// Continuation of up to about three words, with a confidence for the first word.
    ///
    /// A half-typed word (“tomor”) is removed from the prompt and the model must produce a
    /// continuation that starts with it (“token healing”). Fed “tomor” directly, the model
    /// sees an unusual fragment and continues it into misspellings such as “tomorow”.
    func predict(context text: String) async throws -> Prediction {
        try await load()
        guard let container else { throw WritingModelError.failed }
        let recent = String(text.suffix(WritingPrompts.predictionContextLength))
        let partial = PredictionNormalizer.partialWord(in: recent)
        var head = String(recent.dropLast(partial.count))
        var required = partial
        if head.last == " " {
            // BPE tokens carry their leading space, so a typed space moves into the
            // required text instead of ending the prompt (which the model rarely sees).
            head.removeLast()
            required = " " + partial
        }
        let prompt = Self.frame + head
        let typed = required
        return try await container.perform { context in
            let required = typed
            let tokenizer = context.tokenizer
            let tokens = tokenizer.encode(text: prompt, addSpecialTokens: false)
            let cache = try context.model.newCache(parameters: nil)
            var logits = context.model(LMInput.Text(tokens: MLXArray(tokens)[.newAxis, .ellipsis]), cache: cache, state: nil).logits[0, -1]
            var generated: [Int] = []
            // Probability of the first token that goes beyond what was typed.
            var confidence: Double?

            for _ in 0..<12 {
                try Task.checkCancellation()
                let soFar = tokenizer.decode(tokenIds: generated, skipSpecialTokens: true)
                let next: Int
                if soFar.count < required.count {
                    // Constrained: choose the likeliest token consistent with what was typed.
                    let probabilities = softmax(logits.asType(.float32))
                    let candidates = argSort(-logits)[0..<64].asArray(Int.self)
                    var chosen: Int?
                    var compatibleMass: Float = 0
                    var chosenProbability: Float = 0
                    for candidate in candidates {
                        let extended = tokenizer.decode(tokenIds: generated + [candidate], skipSpecialTokens: true)
                        guard !extended.isEmpty, extended.lowercased().hasPrefix(required.lowercased()) || required.lowercased().hasPrefix(extended.lowercased()) else { continue }
                        let probability = probabilities[candidate].item(Float.self)
                        compatibleMass += probability
                        if chosen == nil {
                            chosen = candidate
                            chosenProbability = probability
                        }
                    }
                    guard let chosen else { return Prediction(text: "", confidence: 0) }
                    let extended = tokenizer.decode(tokenIds: generated + [chosen], skipSpecialTokens: true)
                    if confidence == nil, extended.count > required.count {
                        // This token finishes the typed text and adds more: its likelihood
                        // among tokens consistent with the typing is the confidence.
                        confidence = Double(chosenProbability / max(compatibleMass, .leastNonzeroMagnitude))
                    }
                    next = chosen
                } else {
                    let words = soFar.dropFirst(required.count).split(whereSeparator: \.isWhitespace)
                    let continuation = soFar.dropFirst(required.count)
                    if words.count > PredictionNormalizer.maximumWords || continuation.contains(where: \.isNewline)
                        || (!words.isEmpty && continuation.last.map { ".!?".contains($0) } == true) { break }
                    next = argMax(logits).item(Int.self)
                    if confidence == nil {
                        confidence = Double(softmax(logits.asType(.float32))[next].item(Float.self))
                    }
                }
                if let eos = tokenizer.eosTokenId, next == eos { break }
                generated.append(next)
                logits = context.model(LMInput.Text(tokens: MLXArray([next])[.newAxis, .ellipsis]), cache: cache, state: nil).logits[0, -1]
            }
            let output = tokenizer.decode(tokenIds: generated, skipSpecialTokens: true)
            guard output.lowercased().hasPrefix(required.lowercased()) else { return Prediction(text: "", confidence: 0) }
            // Return only what comes after the typed text, as the cursor sees it.
            return Prediction(text: String(output.dropFirst(required.count)), confidence: confidence ?? 0)
        }
    }

    private func scheduleUnload() {
        unloadTask?.cancel()
        unloadTask = Task { [weak self] in
            try? await Task.sleep(for: Self.idleUnloadDelay)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    /// Converts Qwen's official full-precision weights into a 4-bit MLX model, the same
    /// conversion mlx-community publishes, so it uses about 280 MB instead of 988 MB.
    static func convert(from official: URL, to destination: URL) async throws {
        try Task.checkCancellation()
        let container = try await LLMModelFactory.shared.loadContainer(from: official, using: TokenizerFolderLoader())
        try Task.checkCancellation()
        await container.update { context in
            quantize(model: context.model, groupSize: 64, bits: 4)
        }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try await container.perform { context in
            let weights = Dictionary(uniqueKeysWithValues: context.model.parameters().flattened())
            eval(Array(weights.values))
            try MLX.save(arrays: weights, url: destination.appending(path: "model.safetensors"))
        }
        var config = try JSONSerialization.jsonObject(with: Data(contentsOf: official.appending(path: "config.json"))) as? [String: Any] ?? [:]
        config["quantization"] = ["group_size": 64, "bits": 4]
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            .write(to: destination.appending(path: "config.json"))
        for name in ["generation_config.json", "merges.txt", "tokenizer.json", "tokenizer_config.json", "vocab.json", "LICENSE"] {
            try Task.checkCancellation()
            try fileManager.copyItem(at: official.appending(path: name), to: destination.appending(path: name))
        }
        Memory.clearCache()
    }
}
