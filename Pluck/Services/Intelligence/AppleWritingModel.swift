import Foundation
import FoundationModels

/// The writing features' view of a language model. Abstracted so the coordinator and
/// prediction logic are tested with a scripted fake.
protocol WritingModel: AnyObject, Sendable {
    /// Cheap and synchronous; safe to call on every selection.
    func availability(language: String?) -> IntelligenceAvailability
    /// Loads the model ahead of a likely request (e.g. when typing starts).
    func prewarm() async
    /// Streams the cumulative rewritten text.
    func rewrite(_ text: String, task: WritingTask, guidance: WritingGuidance, varied: Bool) -> AsyncThrowingStream<String, any Error>
    /// Picks the option that fits the sentence, or nil when the reply matched none.
    func chooseWord(options: [String], word: String, before: String, after: String) async throws -> String?
    /// Raw continuation for the text before the cursor.
    func predict(context: String, guidance: WritingGuidance) async throws -> String
}

/// Apple Intelligence's on-device language model through the Foundation Models
/// framework. Requests never leave the Mac and nothing here logs text.
actor AppleWritingModel: WritingModel {
    /// A ready prediction session; each prediction uses a fresh one so earlier text never
    /// accumulates in the model's context.
    private var spareSession: LanguageModelSession?

    nonisolated func availability(language: String?) -> IntelligenceAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            if let language, !model.supportsLocale(Locale(identifier: language)) {
                return .unavailable(.unsupportedLanguage)
            }
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .unavailable(.deviceNotEligible)
            case .appleIntelligenceNotEnabled: return .unavailable(.appleIntelligenceNotEnabled)
            case .modelNotReady: return .unavailable(.modelNotReady)
            @unknown default: return .unavailable(.unknown)
            }
        }
    }

    func prewarm() {
        guard spareSession == nil, SystemLanguageModel.default.isAvailable else { return }
        let session = LanguageModelSession(instructions: Instructions(WritingPrompts.predictionInstructions))
        session.prewarm()
        spareSession = session
    }

    nonisolated func rewrite(_ text: String, task: WritingTask, guidance: WritingGuidance, varied: Bool) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    var finished = ""
                    for chunk in WritingPrompts.chunks(of: text) {
                        try Task.checkCancellation()
                        // Whitespace around a chunk is kept verbatim; only content goes to the model.
                        let core = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !core.isEmpty else {
                            finished += chunk
                            continuation.yield(finished)
                            continue
                        }
                        let session = LanguageModelSession(instructions: Instructions(WritingPrompts.instructions(for: task, guidance: guidance)))
                        let options = varied
                            ? GenerationOptions(samplingMode: .random(probabilityThreshold: 0.9), temperature: 0.8)
                            : GenerationOptions(samplingMode: .greedy)
                        var latest = ""
                        for try await snapshot in session.streamResponse(to: Prompt(WritingPrompts.prompt(for: core, guidance: guidance)), options: options) {
                            latest = snapshot.content
                            continuation.yield(finished + WritingOutputCleaner.clean(latest, original: chunk))
                        }
                        finished += WritingOutputCleaner.clean(latest, original: chunk)
                        continuation.yield(finished)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.map(error))
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    func chooseWord(options: [String], word: String, before: String, after: String) async throws -> String? {
        do {
            let session = LanguageModelSession(instructions: Instructions(WritingPrompts.choiceInstructions))
            let response = try await session.respond(
                to: Prompt(WritingPrompts.choicePrompt(options: options, word: word, before: before, after: after)),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 10)
            )
            return WritingPrompts.matchChoice(response.content, options: options)
        } catch {
            throw Self.map(error)
        }
    }

    func predict(context: String, guidance: WritingGuidance) async throws -> String {
        let session = spareSession ?? LanguageModelSession(instructions: Instructions(WritingPrompts.predictionInstructions))
        spareSession = nil
        defer { prewarm() }
        do {
            let response = try await session.respond(
                to: Prompt(WritingPrompts.predictionPrompt(context: context, guidance: guidance)),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 12)
            )
            return response.content
        } catch {
            throw Self.map(error)
        }
    }

    private static func map(_ error: any Error) -> any Error {
        if error is CancellationError { return error }
        guard let generationError = error as? LanguageModelSession.GenerationError else { return WritingModelError.failed }
        switch generationError {
        case .guardrailViolation, .refusal: return WritingModelError.refused
        case .exceededContextWindowSize: return WritingModelError.tooLong
        case .unsupportedLanguageOrLocale: return WritingModelError.unsupportedLanguage
        case .rateLimited, .concurrentRequests: return WritingModelError.rateLimited
        case .assetsUnavailable: return WritingModelError.unavailable(.modelNotReady)
        default: return WritingModelError.failed
        }
    }
}
