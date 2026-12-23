import CryptoKit
import Foundation
import Testing
@testable import Pluck

@Suite("Prediction normalizing")
struct PredictionNormalizerTests {
    private func insertion(_ raw: String, after context: String) -> String? {
        PredictionNormalizer.normalize(raw, context: context)?.insertion
    }

    @Test func nextWordAfterACompleteWordGetsASpace() {
        #expect(insertion("quickly", after: "Thanks for getting back to me so") == " quickly")
        #expect(insertion("world", after: "Hello ") == "world")
        #expect(insertion("we can", after: "If you agree,") == " we can")
    }

    @Test func partialWordIsCompletedButShownWhole() throws {
        let suggestion = try #require(PredictionNormalizer.normalize("tomorrow morning", context: "See you tomor"))
        #expect(suggestion.insertion == "row morning")
        #expect(suggestion.display == "tomorrow morning")
    }

    @Test func repeatedContextIsDropped() {
        #expect(insertion("going to the store", after: "I am going to the") == " store")
    }

    @Test func atMostThreeWordsAndNoNoise() {
        #expect(insertion("one two three four five", after: "Count ") == "one two three")
        #expect(insertion("“Hello there”", after: "She said ") == "Hello there")
        #expect(insertion("   ", after: "Text ") == nil)
        #expect(insertion("...", after: "Text ") == nil)
        #expect(insertion("so", after: "me so") == nil, "Echoing the partial word adds nothing")
    }

    @Test func acceptingOneWordLeavesTheRest() throws {
        let suggestion = try #require(PredictionNormalizer.normalize("talk soon then", context: "Thanks,"))
        #expect(suggestion.firstWord.insertion == " talk")
        #expect(suggestion.remainderAfterFirstWord?.insertion == " soon then")
        #expect(suggestion.remainderAfterFirstWord?.display == "soon then")
        #expect(PredictionNormalizer.normalize("done", context: "All ")?.remainderAfterFirstWord == nil)
    }

    @Test func predictionPlacement() {
        func caret(_ before: String, next: String = "") -> CaretContext {
            CaretContext(textBefore: before, nextCharacter: next, location: before.utf16.count, caretBounds: nil, elementFrame: nil,
                         canSetSelectedText: true, windowTitle: nil, websiteHost: nil, token: ElementToken(processIdentifier: 1, generation: 1))
        }
        #expect(PredictionController.isGoodPlaceToPredict(caret("Thanks for the update")))
        #expect(PredictionController.isGoodPlaceToPredict(caret("Thanks for the ", next: "\n")))
        #expect(!PredictionController.isGoodPlaceToPredict(caret("Thanks for the up", next: "d")), "Mid-word editing")
        #expect(!PredictionController.isGoodPlaceToPredict(caret("Hi\n")), "Fresh line")
        #expect(!PredictionController.isGoodPlaceToPredict(caret("ok")), "Too little to continue")
    }
}

@Suite("Rewrite diff and prompts")
struct WritingPromptTests {
    @Test func diffHighlightsWordChanges() {
        let segments = TextDiff.segments(from: "teh cat sat on teh mat", to: "the cat sat on the mat.")
        #expect(segments.map(\.text).joined() .contains("the cat"))
        #expect(TextDiff.changeCount(segments) == 3)
        let substitutions = TextDiff.wordSubstitutions(from: "teh cat", to: "the cat")
        #expect(substitutions.count == 1)
        #expect(substitutions.first?.0 == "teh")
        #expect(substitutions.first?.1 == "the")
        #expect(TextDiff.changeCount(TextDiff.segments(from: "same text", to: "same text")) == 0)
        #expect(TextDiff.changeCount(TextDiff.segments(from: "a  b", to: "a b")) == 0, "Whitespace-only changes are not edits")
    }

    @Test func rewrittenTextIsReassembledFromSegments() {
        let original = "Their going to the park tomorow, arent they?"
        let revised = "They're going to the park tomorrow, aren't they?"
        let segments = TextDiff.segments(from: original, to: revised)
        let rebuilt = segments.filter { $0.kind != .removed }.map(\.text).joined()
        #expect(rebuilt == revised)
        let previous = segments.filter { $0.kind != .inserted }.map(\.text).joined()
        #expect(previous == original)
    }

    @Test func longTextIsChunkedLosslessly() {
        let paragraph = String(repeating: "This is a sentence that keeps going. ", count: 40)
        let text = [paragraph, paragraph, "Short ending."].joined(separator: "\n\n")
        let chunks = WritingPrompts.chunks(of: text, limit: 600)
        #expect(chunks.count > 2)
        #expect(chunks.joined() == text)
        #expect(chunks.allSatisfy { $0.count <= 600 })
        #expect(WritingPrompts.chunks(of: "short") == ["short"])
    }

    @Test func sentencesAndContext() {
        #expect(WritingPrompts.sentences(in: "One. Two! Three") == ["One. ", "Two! ", "Three"])
        let context = WritingPrompts.sentenceContext(before: "First one. They are fast for ", after: " size. Next sentence")
        #expect(context.before == "They are fast for ")
        #expect(context.after == " size.")
    }

    @Test func outputCleanerKeepsTheSelectionsShape() {
        #expect(WritingOutputCleaner.clean("\"The cat.\"", original: "teh cat.") == "The cat.")
        #expect(WritingOutputCleaner.clean("Corrected text: The cat.", original: "teh cat.") == "The cat.")
        #expect(WritingOutputCleaner.clean("The cat.", original: "  teh cat.\n") == "  The cat.\n")
        #expect(WritingOutputCleaner.clean("```\nThe cat.\n```", original: "teh cat.") == "The cat.")
        #expect(WritingOutputCleaner.clean("\"Quoted\"", original: "\"quoted\"") == "\"Quoted\"", "Quotes that were in the selection stay")
    }

    @Test func choicesMapOntoOptionsOnly() {
        let options = ["their", "there", "they're"]
        #expect(WritingPrompts.matchChoice("their", options: options) == "their")
        #expect(WritingPrompts.matchChoice(" \"Their.\" ", options: options) == "their")
        #expect(WritingPrompts.matchChoice("The answer is they're", options: options) == "they're")
        #expect(WritingPrompts.matchChoice("big", options: options) == nil, "Inventions are ignored")
        #expect(WritingPrompts.matchChoice("their or there", options: options) == nil, "Ambiguous replies are ignored")
    }

    @Test func confusableGroups() {
        #expect(ConfusableWords.alternatives(for: "there") == ["their", "they're"])
        #expect(ConfusableWords.alternatives(for: "There") == ["Their", "They're"])
        #expect(ConfusableWords.alternatives(for: "loose") == ["lose"])
        #expect(ConfusableWords.alternatives(for: "banana") == nil)
    }

    @Test func instructionsCarryGuidance() {
        var guidance = WritingGuidance()
        guidance.personalWords = ["Pluck", "Gemini"]
        guidance.languageName = "English"
        let instructions = WritingPrompts.instructions(for: .proofread, guidance: guidance)
        #expect(instructions.contains("Pluck, Gemini"))
        #expect(instructions.contains("English"))
        guidance.dictionaryHints = [(word: "teh", candidates: ["the", "ten"])]
        let prompt = WritingPrompts.prompt(for: "teh cat", guidance: guidance)
        #expect(prompt.contains("“teh” (perhaps “the” or “ten”)"))
        #expect(prompt.hasSuffix("Text:\nteh cat"))
        #expect(WritingPrompts.instructions(for: .custom("make it a list"), guidance: .none).contains("make it a list"))
        #expect(WritingPrompts.predictionPrompt(context: "Hello there", guidance: .none) == "Hello there")
    }
}

@Suite("Style memory")
struct StyleMemoryTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func personalWordsAndCorrections() {
        var memory = StyleMemory()
        memory.addPersonalWord("Pluck", manual: true, now: now)
        memory.addPersonalWord("pluck", manual: false, now: now)
        #expect(memory.personalWords.count == 1)
        #expect(memory.isPersonalWord("PLUCK"))
        memory.addPersonalWord("two words", manual: true, now: now)
        #expect(memory.personalWords.count == 1)

        memory.recordCorrection(from: "teh", to: "the", now: now)
        memory.recordCorrection(from: "teh", to: "the", now: now)
        memory.recordCorrection(from: "teh", to: "ten", now: now)
        #expect(memory.preferredCorrections(for: "Teh") == ["the", "ten"])
        #expect(memory.rank(["ten", "tea", "the"], for: "teh") == ["the", "ten", "tea"])
        #expect(memory.rank(["tea"], for: "teh").first == "the", "A remembered fix leads even if the dictionary missed it")
    }

    @Test func phrasesSkipPrivateDetails() {
        let phrases = PhraseExtractor.phrases(in: "Thanks for getting back to me. Call 555 1234 today, mail me at a@b.com please. Ok.")
        #expect(phrases.contains("Thanks for getting back to me"))
        #expect(!phrases.contains { $0.contains("555") })
        #expect(!phrases.contains { $0.contains("@") })
        #expect(!phrases.contains("Ok"), "Too short to be useful")
    }

    @Test func completionNeedsRepeatedPhrases() {
        var memory = StyleMemory()
        memory.recordPhrases(from: "Thanks for getting back to me so quickly.", now: now)
        #expect(memory.completion(for: "Hi Sam, thanks for getting") == nil, "Seen once is not a habit yet")
        memory.recordPhrases(from: "Thanks for getting back to me so quickly.", now: now)
        #expect(memory.completion(for: "Hi Sam, thanks for getting ") == "back to me")
        #expect(PredictionNormalizer.normalize(memory.completion(for: "Hi Sam, thanks for getting") ?? "", context: "Hi Sam, thanks for getting")?.insertion == " back to")
        #expect(memory.completion(for: "Hi Sam, thanks for get") == "getting back to")
        let normalized = PredictionNormalizer.normalize(memory.completion(for: "Hi Sam, thanks for get") ?? "", context: "Hi Sam, thanks for get")
        #expect(normalized?.insertion == "ting back to")
    }

    @Test func retentionExpiresLearnedEntriesOnly() {
        var memory = StyleMemory()
        memory.addPersonalWord("Manual", manual: true, now: now)
        memory.addPersonalWord("Learned", manual: false, now: now)
        memory.recordPhrases(from: "We should meet again soon.", now: now)
        memory.recordCorrection(from: "teh", to: "the", now: now)
        memory.prune(olderThan: 30 * 86_400, now: now.addingTimeInterval(31 * 86_400))
        #expect(memory.personalWords.map(\.text) == ["Manual"])
        #expect(memory.phrases.isEmpty)
        #expect(memory.corrections.isEmpty)
        var forever = StyleMemory()
        forever.recordCorrection(from: "teh", to: "the", now: now)
        forever.prune(olderThan: nil, now: now.addingTimeInterval(1_000 * 86_400))
        #expect(forever.corrections.count == 1)
    }

    @Test func guidancePicksRelevantPhrasesAndTone() {
        var memory = StyleMemory()
        for _ in 0..<2 { memory.recordPhrases(from: "Looking forward to the launch party. Best wishes to the whole team.") }
        for _ in 0..<3 { memory.recordTone("friendly") }
        memory.recordTone("concise")
        let guidance = memory.guidance(forContext: "See you at the launch")
        #expect(guidance.phrases.first == "Looking forward to the launch party")
        #expect(guidance.preferredToneKey == "friendly")
    }

    @Test func vaultEncryptsAndRejectsOtherKeys() throws {
        var memory = StyleMemory()
        memory.addPersonalWord("Secretword", manual: true, now: now)
        let key = SymmetricKey(size: .bits256)
        let sealed = try StyleMemoryVault.seal(memory, key: key)
        #expect(!String(decoding: sealed, as: UTF8.self).contains("Secretword"))
        #expect(try StyleMemoryVault.open(sealed, key: key) == memory)
        #expect(throws: (any Error).self) { try StyleMemoryVault.open(sealed, key: SymmetricKey(size: .bits256)) }
    }
}

@Suite("Style memory store")
@MainActor
struct StyleMemoryStoreTests {
    private func makeStore(_ url: URL?, key: EphemeralMemoryKeyProvider, preferences: IntelligencePreferences = IntelligencePreferences()) -> StyleMemoryStore {
        StyleMemoryStore(fileURL: url, keyProvider: key, preferences: { preferences })
    }

    @Test func persistsEncryptedAndClears() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PluckMemory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "StyleMemory.pluckmemory")
        let key = EphemeralMemoryKeyProvider()
        let store = makeStore(url, key: key)
        store.addPersonalWord("Gemini", manual: true)
        store.recordCorrection(from: "teh", to: "the")
        store.saveNow()
        #expect(FileManager.default.fileExists(atPath: url.path))

        let reopened = makeStore(url, key: key)
        #expect(reopened.isPersonalWord("gemini"))
        #expect(reopened.rank(["ten", "the"], for: "teh") == ["the", "ten"])

        reopened.clearAll()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!reopened.isPersonalWord("gemini"))
    }

    @Test func learningFollowsSettings() {
        var preferences = IntelligencePreferences()
        preferences.phraseSource = .off
        let off = makeStore(nil, key: EphemeralMemoryKeyProvider(), preferences: preferences)
        off.recordAcceptedText("Thanks for getting back to me so quickly.")
        off.observeTyping("Thanks for getting back to me so quickly. More", bundleIdentifier: "com.apple.mail")
        #expect(off.memory.phrases.isEmpty)

        preferences.phraseSource = .pluckOnly
        let pluckOnly = makeStore(nil, key: EphemeralMemoryKeyProvider(), preferences: preferences)
        pluckOnly.observeTyping("Thanks for getting back to me so quickly. More", bundleIdentifier: "com.apple.mail")
        #expect(pluckOnly.memory.phrases.isEmpty, "Typing isn't learned from Pluck-only")
        pluckOnly.recordAcceptedText("Thanks for getting back to me so quickly.")
        #expect(!pluckOnly.memory.phrases.isEmpty)

        preferences.phraseSource = .chosenApps
        preferences.phraseApps = [ExcludedApplication(bundleIdentifier: "com.apple.mail", displayName: "Mail")]
        let chosen = makeStore(nil, key: EphemeralMemoryKeyProvider(), preferences: preferences)
        chosen.observeTyping("Thanks for getting back to me so quickly. Unfinished thought here", bundleIdentifier: "com.tinyspeck.slackmacgap")
        #expect(chosen.memory.phrases.isEmpty)
        chosen.observeTyping("Thanks for getting back to me so quickly. Unfinished thought here", bundleIdentifier: "com.apple.mail")
        #expect(chosen.memory.phrases.map(\.text) == ["Thanks for getting back to me so quickly"], "Only finished sentences")

        preferences.memoryEnabled = false
        let disabled = makeStore(nil, key: EphemeralMemoryKeyProvider(), preferences: preferences)
        disabled.addPersonalWord("Pluck", manual: true)
        #expect(!disabled.isPersonalWord("Pluck"))
    }
}

@Suite("Intelligence settings and decks")
@MainActor
struct IntelligenceConfigurationTests {
    @Test func defaultsAndDecoding() throws {
        let defaults = IntelligencePreferences()
        #expect(defaults.isEnabled)
        #expect(defaults.checkMode == .smart)
        #expect(!defaults.predictionEnabled, "Prediction is opt-in")
        #expect(defaults.phraseSource == .pluckOnly)
        #expect(defaults.memoryRetention == .days90)
        #expect(defaults.acceptAllHotKey == IntelligencePreferences.defaultAcceptAll)

        let decoded = try JSONDecoder().decode(IntelligencePreferences.self, from: Data(#"{"predictionEnabled":true,"predictionDelay":9,"acceptWordHotKey":null}"#.utf8))
        #expect(decoded.predictionEnabled)
        #expect(decoded.acceptWordHotKey == nil)
        #expect(decoded.normalized().predictionDelay == IntelligencePreferences.predictionDelayRange.upperBound)
        #expect(decoded.acceptAllHotKey == IntelligencePreferences.defaultAcceptAll)
    }

    @Test func olderConfigurationsGainWritingActionsEnabled() throws {
        var legacyDeck = DeckConfiguration.standard
        legacyDeck.removeSlot(.builtIn(.proofread))
        legacyDeck.stacks.removeAll { $0.id == DeckConfiguration.DefaultStackID.writing }
        var configuration = PluckConfiguration(defaultDeck: legacyDeck)
        configuration.schemaVersion = 2
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = try JSONSerialization.jsonObject(with: encoder.encode(configuration)) as! [String: Any]
        json["schemaVersion"] = 2
        json.removeValue(forKey: "intelligence")
        let data = try JSONSerialization.data(withJSONObject: json)

        let decoded = try ConfigurationMigrator.decode(data)
        let deck = decoded.configuration.defaultDeck
        #expect(decoded.migratedFrom == 2)
        #expect(deck.slot(for: .builtIn(.proofread))?.isEnabled == true)
        #expect(deck.slot(for: .builtIn(.proofread))?.placement == .quickStrip)
        #expect(deck.stacks.first?.id == DeckConfiguration.DefaultStackID.writing)
        #expect(deck.slot(for: .builtIn(.rewriteFriendly))?.isEnabled == true)
        #expect(decoded.configuration.intelligence == IntelligencePreferences())
        #expect(DeckConfiguration.standard.addingWritingActions() == DeckConfiguration.standard, "Idempotent")
    }

    @Test func learningRules() {
        var preferences = IntelligencePreferences()
        #expect(preferences.learnsFromPluck)
        #expect(!preferences.learnsTyping(in: "com.apple.mail"))
        preferences.phraseSource = .everything
        #expect(preferences.learnsTyping(in: "com.apple.mail"))
        preferences.memoryEnabled = false
        #expect(!preferences.learnsTyping(in: "com.apple.mail"))
        #expect(!preferences.learnsFromPluck)
    }
}

@Suite("Writing actions")
@MainActor
struct WritingActionTests {
    let resolver = ActionResolver(registry: ActionRegistry())
    let clipboard = ClipboardSummary(hasText: false, hasRichContent: false, webURL: nil)

    private func context(_ text: String, editable: Bool = true, available: Bool = true, spelling: FakeSpelling? = nil, override: [String]? = nil) -> SelectionContext {
        SelectionContext(text: text, isEditable: editable, clipboard: clipboard, spelling: spelling,
                         intelligence: IntelligenceFlags(isAvailable: available, learnsWords: true), suggestionOverride: override)
    }

    @Test func proofreadLeadsForEditableSentencesWhenAvailable() {
        let resolved = resolver.resolve(deck: .standard, context: context("their going to the park"))
        #expect(resolved.strip.first?.id == .builtIn(.proofread))
        let writing = resolved.shelf.first { $0.title == "Writing" }
        #expect(writing?.actions.map(\.id).contains(.builtIn(.rewriteProfessional)) == true)
        #expect(writing?.actions.map(\.id).contains(.builtIn(.customInstruction)) == true)
    }

    @Test func writingActionsNeedAppleIntelligence() {
        let resolved = resolver.resolve(deck: .standard, context: context("their going to the park", available: false))
        #expect(!resolved.allActions.contains { BuiltInAction.intelligenceActions.map(\.actionID).contains($0.id) })
    }

    @Test func singleWordsGetSpellingNotProofread() {
        let resolved = resolver.resolve(deck: .standard, context: context("hello"))
        #expect(!resolved.allActions.map(\.id).contains(.builtIn(.proofread)))
    }

    @Test func readOnlyTextCanStillBeRewritten() {
        let resolved = resolver.resolve(deck: .standard, context: context("their going to the park", editable: false))
        #expect(resolved.allActions.map(\.id).contains(.builtIn(.proofread)))
    }

    @Test func learnWordForFlaggedWords() {
        let spelling = FakeSpelling()
        spelling.misspelled = ["Pluckish"]
        let resolved = resolver.resolve(deck: .standard, context: context("Pluckish", spelling: spelling))
        #expect(resolved.shelfActions.map(\.id).contains(.builtIn(.learnWord)))
        #expect(resolved.hasUncorrectableMisspelling)
    }

    @Test func appleIntelligenceCanFlagRealWordErrors() {
        let spelling = FakeSpelling()
        let resolved = resolver.resolve(deck: .standard, context: context("there", spelling: spelling, override: ["their", "they're"]))
        #expect(resolved.suggestions == ["their", "they're"])
        #expect(resolved.strip.count == ActionResolver.stripActionsBesideSuggestions)
    }

    @Test func executorHandsWritingToThePreview() async {
        let pasteboard = FakePasteboard()
        let keystrokes = FakeKeystrokes()
        let replacer = TextReplacer(accessibility: AccessibilityService(), pasteboard: pasteboard, keystrokes: keystrokes, localTargets: LocalTextTargetRegistry())
        let executor = ActionExecutor(pasteboard: pasteboard, keystrokes: keystrokes, workspace: FakeWorkspace(), replacer: replacer,
                                      shortcuts: ShortcutRunner(), spelling: FakeSpelling(), configuration: { PluckConfiguration() })
        var learned: [String] = []
        executor.learnWord = { learned.append($0) }
        let context = ExecutionContext(prepareTarget: { true })
        let snapshot = Fixtures.snapshot("their going to the park")
        #expect(await executor.execute(ActionRegistry.descriptor(for: .proofread), snapshot: snapshot, context: context) == .startWriting(.proofread))
        #expect(await executor.execute(ActionRegistry.descriptor(for: .rewriteConcise), snapshot: snapshot, context: context) == .startWriting(.concise))
        #expect(await executor.execute(ActionRegistry.descriptor(for: .customInstruction), snapshot: snapshot, context: context) == .startWriting(.custom("")))
        let word = await executor.execute(ActionRegistry.descriptor(for: .learnWord), snapshot: Fixtures.snapshot("Pluckish"), context: context)
        #expect(word == .success(ActionFeedback(message: "Learned “Pluckish”", symbol: "character.book.closed.fill")))
        #expect(learned == ["Pluckish"])
        let long = Fixtures.snapshot(String(repeating: "word ", count: 3_000))
        #expect(await executor.execute(ActionRegistry.descriptor(for: .proofread), snapshot: long, context: context) == .unsupported(WritingModelError.tooLong.message))
    }
}

/// Calls the real on-device model from inside Pluck. Opt-in, because results depend on
/// the Mac: `TEST_RUNNER_PLUCK_LIVE_MODEL_TESTS=1 xcodebuild … test`.
@Suite("Apple Intelligence (live)", .enabled(if: ProcessInfo.processInfo.environment["PLUCK_LIVE_MODEL_TESTS"] != nil))
struct LiveModelTests {
    let model = AppleWritingModel()

    @Test func modelIsAvailableInsidePluck() {
        #expect(model.availability(language: "en") == .available)
    }

    @Test func proofreadsWithDictionaryHints() async throws {
        var guidance = WritingGuidance()
        guidance.dictionaryHints = [(word: "teh", candidates: ["the"]), (word: "realy", candidates: ["really"])]
        var output = ""
        for try await partial in model.rewrite("teh model is realy fast", task: .proofread, guidance: guidance, varied: false) {
            output = partial
        }
        #expect(output.lowercased().contains("the model"))
        #expect(output.contains("really"))
    }

    @Test func choosesTheRightWord() async throws {
        let choice = try await model.chooseWord(options: ["there", "their", "they're"], word: "there", before: "They are fast for ", after: " size.")
        #expect(choice == "their")
    }

    @Test func predictsAContinuation() async throws {
        let raw = try await model.predict(context: "Let me know if you have any", guidance: .none)
        #expect(PredictionNormalizer.normalize(raw, context: "Let me know if you have any") != nil)
    }
}

@Suite("Inline suggestions")
struct InlineSuggestionTests {
    @Test func fontSizeFollowsTheAppOrTheCursor() {
        #expect(InlineSuggestionLayout.fontSize(reported: 15, caretHeight: 40) == 15)
        #expect(InlineSuggestionLayout.fontSize(reported: nil, caretHeight: 22) == 18)
        #expect(InlineSuggestionLayout.fontSize(reported: 400, caretHeight: 17) == 14, "Implausible sizes are ignored")
        #expect(InlineSuggestionLayout.fontSize(reported: nil, caretHeight: 400) == 40)
    }

    @Test func longSuggestionsDropWholeWordsToFit() {
        let measure: (String) -> CGFloat = { CGFloat($0.count) * 10 }
        #expect(InlineSuggestionLayout.fitting(" back to me", available: 200, measure: measure) == " back to me")
        #expect(InlineSuggestionLayout.fitting(" back to me", available: 80, measure: measure) == " back to")
        #expect(InlineSuggestionLayout.fitting(" back to me", available: 50, measure: measure) == " back")
        #expect(InlineSuggestionLayout.fitting(" back to me", available: 30, measure: measure) == nil)
    }

    @Test func untouchedOldKeysMoveToTab() throws {
        var configuration = PluckConfiguration()
        configuration.intelligence.acceptAllHotKey = IntelligencePreferences.legacyAcceptAll
        configuration.intelligence.acceptWordHotKey = HotKeyCombination(keyCode: 3, carbonModifiers: 2048)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = try JSONSerialization.jsonObject(with: encoder.encode(configuration)) as! [String: Any]
        json["schemaVersion"] = 3
        let decoded = try ConfigurationMigrator.decode(JSONSerialization.data(withJSONObject: json)).configuration
        #expect(decoded.intelligence.acceptAllHotKey == IntelligencePreferences.defaultAcceptAll)
        #expect(decoded.intelligence.acceptWordHotKey == HotKeyCombination(keyCode: 3, carbonModifiers: 2048), "Custom keys are kept")
        #expect(IntelligencePreferences().acceptAllHotKey?.carbonModifiers == 0, "Plain Tab by default")
    }
}

@Suite("Qwen engine")
struct QwenEngineTests {
    private func suggestion(_ raw: String, after context: String) -> PredictionNormalizer.Suggestion? {
        ContinuationNormalizer.normalize(raw, context: context)
    }

    @Test func continuationsStopAtSentencesAndThreeWords() {
        #expect(suggestion(" quickly. I have been", after: "Thanks for getting back to me so")?.insertion == " quickly.")
        #expect(suggestion(" questions.\n\n", after: "Let me know if you have any")?.insertion == " questions.")
        #expect(suggestion(" for the next 2 weeks", after: "I'll be out of the office")?.insertion == " for the next")
        #expect(suggestion("\n\nHello", after: "Hi") == nil)
        #expect(suggestion(" ...", after: "Wait") == nil)
    }

    @Test func halfTypedWordsAreCompleted() throws {
        let completion = try #require(suggestion("row morning", after: "See you tomor"))
        #expect(completion.insertion == "row morning")
        #expect(completion.display == "tomorrow morning")
        #expect(completion.firstWord.insertion == "row")
        #expect(completion.remainderAfterFirstWord?.insertion == " morning")
    }

    @Test func noDoubleSpaceAfterTypedSpace() {
        #expect(suggestion(" you", after: "Looking forward to hearing from ")?.insertion == "you")
    }

    @Test func checksumsMatchGit() {
        #expect(QwenModelSpec.gitBlobHash(Data("hello\n".utf8)) == "ce013625030ba8dba906f756967f9e9ca394464a")
        #expect(QwenModelSpec.files.contains { $0.name == "model.safetensors" })
        #expect(QwenModelSpec.url(for: QwenModelSpec.files[0]).absoluteString.hasPrefix("https://huggingface.co/Qwen/Qwen2.5-0.5B/resolve/060db64"))
        #expect(IntelligencePreferences().predictionEngine == .appleIntelligence)
    }
}

/// Uses Qwen files already on disk: `TEST_RUNNER_PLUCK_QWEN_DIR=<dir with official/>`.
/// Verifies them, converts them with Pluck's code and predicts.
@Suite("Qwen engine (live)", .enabled(if: ProcessInfo.processInfo.environment["PLUCK_QWEN_DIR"] != nil))
struct LiveQwenTests {
    let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PLUCK_QWEN_DIR"] ?? "/")

    @Test func verifiesConvertsAndPredicts() async throws {
        let official = base.appending(path: "official")
        for file in QwenModelSpec.files {
            #expect(try QwenModelSpec.verify(official.appending(path: file.name), against: file), "\(file.name)")
        }
        let converted = base.appending(path: "pluck-converted")
        try await QwenEngine.convert(from: official, to: converted)
        let engine = QwenEngine(directory: converted)
        let start = ContinuousClock.now
        let prediction = try await engine.predict(context: "Thanks for getting back to me so")
        _ = start
        let suggestion = ContinuationNormalizer.normalize(prediction.text, context: "Thanks for getting back to me so")
        #expect(suggestion?.display.lowercased().hasPrefix("quickly") == true, "\(prediction.text)")
        #expect(prediction.confidence > 0.3)
        var timings: [Double] = []
        let completion = try await engine.predict(context: "See you tomor")
        let completed = ContinuationNormalizer.normalize(completion.text, context: "See you tomor")
        #expect(completed?.display.lowercased().hasPrefix("tomorrow") == true, "\(completion.text)")
        let afterSpace = try await engine.predict(context: "I hope this email finds ")
        #expect(afterSpace.text.lowercased().hasPrefix("you"), "\(afterSpace.text)")
        for context in ["I hope this email finds you", "Looking forward to hearing from", "Have a great", "See you tomor", "Thank you for your hel", "Let me know if you have any"] {
            let started = ContinuousClock.now
            let result = try await engine.predict(context: context)
            timings.append((ContinuousClock.now - started).milliseconds)
            print("QWEN", context, "->", result.text.debugDescription, String(format: "%.2f", result.confidence))
        }
        print("QWEN timings ms", timings.map { Int($0) })
        await engine.unload()
    }
}

/// Accuracy on a JSON list of [prefix, [acceptable next words]] through Pluck's real path.
/// `TEST_RUNNER_PLUCK_QWEN_DIR=… TEST_RUNNER_PLUCK_QWEN_CASES=cases.json`.
@Suite("Qwen benchmark (live)", .enabled(if: ProcessInfo.processInfo.environment["PLUCK_QWEN_CASES"] != nil))
struct QwenBenchmark {
    @Test func accuracy() async throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PLUCK_QWEN_DIR"]!)
        let data = try Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["PLUCK_QWEN_CASES"]!))
        let cases = try #require(JSONSerialization.jsonObject(with: data) as? [[Any]])
        let engine = QwenEngine(directory: base.appending(path: "pluck-converted"))
        _ = try await engine.predict(context: "Hello there")
        var correct = 0, shown = 0, shownCorrect = 0
        var timings: [Double] = []
        for item in cases {
            let prefix = try #require(item[0] as? String)
            let accepted = try #require(item[1] as? [String]).map { $0.lowercased() }
            let started = ContinuousClock.now
            let prediction = try await engine.predict(context: prefix)
            timings.append((ContinuousClock.now - started).milliseconds)
            let suggestion = ContinuationNormalizer.normalize(prediction.text, context: prefix)
            let word = suggestion?.display.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).first.map { String($0).lowercased() } ?? ""
            let hit = accepted.contains(word)
            correct += hit ? 1 : 0
            if prediction.confidence >= PredictionController.qwenConfidenceThreshold, suggestion != nil {
                shown += 1
                shownCorrect += hit ? 1 : 0
            }
        }
        timings.sort()
        print("QWENBENCH top1 \(correct)/\(cases.count) shown \(shown) precision \(shownCorrect * 100 / max(shown, 1))% median \(Int(timings[timings.count / 2])) ms p90 \(Int(timings[timings.count * 9 / 10])) ms")
    }
}
