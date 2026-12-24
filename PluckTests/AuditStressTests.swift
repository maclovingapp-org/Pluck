import ApplicationServices
import CryptoKit
import Foundation
import Testing
@testable import Pluck

@Suite("Audit December 2026: clipboard")
@MainActor
struct ClipboardOverlapTests {
    /// A second paste that starts while the first one's text is still on the clipboard must
    /// not save that text as the original.
    @Test func overlappingPastesKeepThePersonsClipboard() async {
        let pasteboard = FakePasteboard(string: "copied by the person")
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .milliseconds(30))
        var pasted: [String?] = []
        let first = Task { @MainActor in
            await transaction.perform(temporaryText: "one") { pasted.append(pasteboard.string()) }
        }
        try? await Task.sleep(for: .milliseconds(5))
        let second = await transaction.perform(temporaryText: "two") { pasted.append(pasteboard.string()) }
        #expect(await first.value == .restored)
        #expect(second == .restored)
        #expect(pasted == ["one", "two"])
        #expect(pasteboard.string() == "copied by the person")
    }

    /// Cancelling the caller used to end the settle delay at once, so the clipboard was put
    /// back before the app had read it.
    @Test func cancellingTheCallerDoesNotRestoreEarly() async {
        let pasteboard = FakePasteboard(string: "original")
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .milliseconds(120))
        var restoredAfter: Duration?
        let started = ContinuousClock.now
        let caller = Task { @MainActor in
            _ = await transaction.perform(temporaryText: "temporary") {}
            restoredAfter = .now - started
        }
        try? await Task.sleep(for: .milliseconds(20))
        caller.cancel()
        await caller.value
        #expect(restoredAfter! >= .milliseconds(120))
        #expect(pasteboard.string() == "original")
    }

    /// The shortcut found nothing; the person then copies something themselves.
    @Test func thePersonsOwnCopyAfterAFailedFallbackIsKept() async {
        let pasteboard = FakePasteboard(string: "old")
        var input = 0
        var polls = 0
        var fallback = ClipboardCopyFallback(pasteboard: pasteboard, timeout: .milliseconds(40), pollInterval: .milliseconds(20), sleep: { _ in
            await MainActor.run {
                polls += 1
                if polls == 4 {
                    input += 1
                    pasteboard.simulateExternalCopy("copied by hand")
                }
            }
            await Task.yield()
        })
        fallback.userInputCount = { input }
        #expect(await fallback.copySelection {} == nil)
        for _ in 0..<200 { await Task.yield() }
        #expect(polls >= 4)
        #expect(pasteboard.string() == "copied by hand")
    }
}

@Suite("Audit December 2026: values from other apps")
struct AccessibilityValueTests {
    private func value(_ location: Int, _ length: Int) -> AXValue {
        var range = CFRange(location: location, length: length)
        return AXValueCreate(.cfRange, &range)!
    }

    /// NSNotFound as a location made later sums overflow, which crashed Pluck.
    @Test func impossibleRangesAreRejected() {
        #expect(AXElementReader.rangeValue(value(Int.max, 0)) == nil)
        #expect(AXElementReader.rangeValue(value(Int.max - 1, 5)) == nil)
        #expect(AXElementReader.rangeValue(value(-1, 0)) == nil)
        #expect(AXElementReader.rangeValue(value(0, -4)) == nil)
        let good = AXElementReader.rangeValue(value(12, 3))
        #expect(good?.location == 12 && good?.length == 3)
    }

    @Test func textTheAppChangedIsNotInsertedTwice() {
        #expect(AccessibilityService.insertionMismatch(caretBefore: 10, caretAfter: CFRange(location: 10, length: 0)) == .notApplied)
        #expect(AccessibilityService.insertionMismatch(caretBefore: 10, caretAfter: nil) == .notApplied)
        #expect(AccessibilityService.insertionMismatch(caretBefore: 10, caretAfter: CFRange(location: 15, length: 0)) == .appliedUnverified)
    }

    @Test func anUnreadableKeyIsNotReplaced() throws {
        let directory = Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Keys/StyleMemory.key")
        let provider = FileMemoryKeyProvider(url: url)
        let original = try provider.key().withUnsafeBytes { Data($0) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        #expect(throws: (any Error).self) { try provider.key() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(try provider.key().withUnsafeBytes { Data($0) } == original)
    }
}

/// Large inputs on the paths that run on the main thread for every selection or typing
/// pause. The limits are generous; the printed times are for comparing changes.
@Suite("Audit December 2026: stress", .serialized)
@MainActor
struct StressTests {
    private func measure(_ name: String, runs: Int = 5, _ work: () -> Void) -> Duration {
        let clock = ContinuousClock()
        let best = (0..<runs).map { _ in clock.measure(work) }.min()!
        print("STRESS \(name): \(String(format: "%.2f", best.milliseconds)) ms")
        return best
    }

    private var fullMemory: StyleMemory {
        var memory = StyleMemory()
        memory.phrases = (0..<StyleMemory.phraseLimit).map { index in
            MemoryEntry(text: "please send word\(index) the signed copy before friday", count: 2 + index % 9, lastUsed: Date(timeIntervalSince1970: Double(index)), isManual: false)
        }
        return memory
    }

    @Test func aFullStyleMemoryAnswersQuickly() {
        let memory = fullMemory
        let context = String(repeating: "Thanks for the update on the project. ", count: 12) + "Could you look at the new dra"
        var found: String?
        let completion = measure("completion, 800 phrases, no match") { found = memory.completion(for: context) }
        let guidance = measure("guidance, 800 phrases") { _ = memory.guidance(forContext: context) }
        #expect(found == nil)
        #expect(completion < .milliseconds(500))
        #expect(guidance < .milliseconds(500))
        #expect(memory.completion(for: "Hello, please send word799") == "word799 the signed")
    }

    @Test func aHugeSelectionResolvesQuickly() {
        let json = "[" + (0..<9_000).map { "{\"id\": \($0), \"name\": \"item \($0)\", \"tags\": [true, null, 1.5e3]}" }.joined(separator: ",\n") + "]"
        let prose = String(repeating: "The quick brown fox, visiting example.com, jumps over 13 lazy dogs. ", count: 7_000)
        var isValid = false
        let check = measure("JSON check, \(json.utf8.count) bytes") { isValid = JSONFormatter.isValidContainer(json) }
        #expect(isValid)
        #expect(check < .seconds(3))
        for (name, text) in [("prose", prose), ("json", json)] {
            let resolve = measure("resolve \(name), \(text.utf16.count) characters") {
                let context = SelectionContext(text: text, isEditable: true, clipboard: .empty, spelling: nil)
                _ = ActionResolver(registry: ActionRegistry(customActions: [])).resolve(deck: .standard, context: context)
            }
            #expect(resolve < .seconds(3))
        }
    }

    @Test func oddTextNeverCrashesTheTransforms() {
        let samples = ["", "\0", "%", "%%%2", "\u{FEFF}\u{202E}abc", "👩‍👩‍👧‍👦👩‍👩‍👧‍👦", "e\u{301}\u{301}\u{301}", "\r\n\r\n", "((((", "9e999", "`", "\"",
                       String(repeating: "[", count: 5_000), String(repeating: "(", count: 256), String(repeating: "-", count: 256),
                       String(repeating: "a.", count: 5_000), String(repeating: "%41", count: 5_000), String(repeating: "\u{300}", count: 5_000)]
        for sample in samples {
            for transform in TextTransform.allCases { _ = try? TextTransformer.apply(transform, to: sample) }
            _ = ArithmeticEvaluator.evaluateForDisplay(sample)
            _ = LinkDetector.webLinks(in: sample)
            _ = EmailDetector.standaloneAddress(in: sample)
            _ = FilePathDetector.existingPath(in: sample, fileExists: { _ in false })
            _ = PredictionNormalizer.normalize(sample, context: sample)
            _ = TextDiff.segments(from: sample, to: "x" + sample)
            _ = PhraseExtractor.phrases(in: sample)
        }
    }

    @Test func aFullMemorySurvivesEncryption() throws {
        let key = SymmetricKey(size: .bits256)
        var memory = fullMemory
        memory.phrases = Array(memory.phrases)
        var sealed = try StyleMemoryVault.seal(memory, key: key)
        #expect(try StyleMemoryVault.open(sealed, key: key).phrases.count == StyleMemory.phraseLimit)
        sealed[sealed.count / 2] ^= 1
        #expect(throws: (any Error).self) { try StyleMemoryVault.open(sealed, key: key) }
    }
}
