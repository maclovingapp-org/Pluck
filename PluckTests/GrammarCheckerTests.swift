import Foundation
import Testing
@testable import Pluck

@Suite("Harper grammar checking")
struct GrammarCheckerTests {
    let checker = GrammarChecker.shared

    @Test func findsAndFixesGrammar() async {
        let text = "I has a meeting. Can you send me the the report? This is a excellent idea."
        let issues = await checker.grammarIssues(in: text, dialect: .american)
        #expect(!issues.isEmpty)
        let fixed = GrammarChecker.applying(issues, to: text)
        #expect(fixed.contains("I have a meeting"), "\(fixed)")
        #expect(fixed.contains("send me the report"), "\(fixed)")
        #expect(fixed.contains("an excellent idea"), "\(fixed)")
    }

    @Test func leavesCorrectTextAlone() async {
        #expect(await checker.grammarIssues(in: "I hope you have a wonderful weekend.", dialect: .american).isEmpty)
        #expect(await checker.lints(in: "", dialect: .american).isEmpty)
    }

    @Test func offsetsAreUTF16() async throws {
        let text = "🎉🎉 She go home."
        let issue = try #require(await checker.grammarIssues(in: text, dialect: .american).first)
        #expect((text as NSString).substring(with: issue.range) == issue.problem)
    }

    @Test func dialectsFromLanguages() {
        #expect(GrammarDialect(language: "en") == .american)
        #expect(GrammarDialect(language: "en_GB") == .british)
        #expect(GrammarDialect(language: "en-AU") == .australian)
        #expect(GrammarDialect(language: "en_CA") == .canadian)
        #expect(GrammarDialect(language: "de") == nil)
    }

    @Test func isFast() async {
        _ = await checker.lints(in: "Warm up the checker.", dialect: .american)
        let paragraph = String(repeating: "We was planning to launch the the product next week, then we seen the results. ", count: 20)
        let started = ContinuousClock.now
        _ = await checker.lints(in: paragraph, dialect: .american)
        let elapsed = (ContinuousClock.now - started).milliseconds
        print("HARPER \(paragraph.count) chars in \(Int(elapsed)) ms")
        #expect(elapsed < 500)
    }

    @Test func overlappingFixesDontCorruptText() {
        let lints = [
            GrammarLint(start: 0, end: 5, kind: "Agreement", message: "", problem: "Hello", suggestions: [.init(kind: "replace", text: "Hi")]),
            GrammarLint(start: 3, end: 8, kind: "Agreement", message: "", problem: "lo wo", suggestions: [.init(kind: "replace", text: "X")]),
            GrammarLint(start: 12, end: 12, kind: "Punctuation", message: "", problem: "", suggestions: [.init(kind: "insert_after", text: ".")]),
        ]
        // Applied last-first; the first lint overlaps the second and is skipped.
        #expect(GrammarChecker.applying(lints, to: "Hello world!") == "HelXrld!.")
    }

    @Test func concurrentChecksAllAnswer() async {
        let results = await withTaskGroup(of: Int.self) { group in
            for index in 0..<8 {
                group.addTask { await GrammarChecker.shared.grammarIssues(in: "Check \(index): I has a idea.", dialect: .american).count }
            }
            return await group.reduce(into: [Int]()) { $0.append($1) }
        }
        #expect(results.count == 8)
        #expect(results.allSatisfy { $0 >= 1 })
    }
}

@Suite("Harper in Pluck")
struct HarperIntegrationTests {
    @Test func flaggedWordsGetChips() async {
        #expect(await QuickStripCoordinator.grammarFixes(for: "has", before: "I ", after: " a meeting today.", dialect: .american)?.first == "have")
        #expect(await QuickStripCoordinator.grammarFixes(for: "a", before: "This is ", after: " excellent idea.", dialect: .american)?.first == "an")
        #expect(await QuickStripCoordinator.grammarFixes(for: "have", before: "I ", after: " a meeting today.", dialect: .american) == nil)
    }

    @Test func proofreadPromptCarriesGrammarHints() {
        var guidance = WritingGuidance()
        guidance.grammarHints = [(problem: "has", replacement: "have"), (problem: "the the", replacement: "the")]
        let prompt = WritingPrompts.prompt(for: "I has the the report.", guidance: guidance)
        #expect(prompt.contains("A grammar checker suggests: “has” → “have”, “the the” → “the”"))
        #expect(IntelligencePreferences().grammarCheckEnabled)
    }

    @Test func offersRewriteWholeSelection() async {
        let text = "We was planning to launch, then we seen the results."
        let issues = await GrammarChecker.shared.grammarIssues(in: text, dialect: .american)
        let fixed = GrammarChecker.applying(issues, to: text)
        #expect(fixed != text)
        #expect(TextDiff.changeCount(TextDiff.segments(from: text, to: fixed)) >= 1)
    }
}
