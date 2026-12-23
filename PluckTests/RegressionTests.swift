import Carbon.HIToolbox
import Foundation
import ServiceManagement
import Testing
@testable import Pluck

/// Regression tests for bugs found in the November 2026 audit.
@Suite("Audit regressions")
struct RegressionTests {
    let english = Locale(identifier: "en_US")

    // MARK: Window-title rules

    @Test func wildcardStarMatchesTitlesThatStartWithAStar() {
        #expect(WildcardPattern("*bank*").matches("*Draft - My Bank"))
        #expect(WildcardPattern("*.txt").matches("*notes.txt"))
        #expect(WildcardPattern("*bank*").matches("Bank"))
        #expect(!WildcardPattern("*bank*").matches("*Draft"))
        #expect(WildcardPattern("a?c").matches("abc"))
    }

    // MARK: Text transformations

    @Test func sentenceCaseLeavesDotsInsideWordsAlone() throws {
        #expect(try TextTransformer.apply(.sentenceCase, to: "visit example.com today", locale: english) == "Visit example.com today")
        #expect(try TextTransformer.apply(.sentenceCase, to: "use e.g. this", locale: english).hasPrefix("Use e.g."))
        #expect(try TextTransformer.apply(.sentenceCase, to: "one. two", locale: english) == "One. Two")
    }

    @Test func capitalizeWordsTreatsOpeningQuotesAsWordStarts() throws {
        #expect(try TextTransformer.apply(.capitalizeWords, to: "say 'hello world'", locale: english) == "Say 'Hello World'")
        #expect(try TextTransformer.apply(.capitalizeWords, to: "it's l’été", locale: english) == "It's L’été")
    }

    @Test func lineOperationsHandleWindowsLineEndings() throws {
        #expect(try TextTransformer.apply(.collapseWhitespace, to: "a  \r\nb  \r\n") == "a\r\nb\r\n")
        #expect(TextTransformer.markdownCode("a\r\nb").hasPrefix("```"))
    }

    @Test func sortLinesKeepsTrailingBlankLinesAtTheEnd() {
        #expect(TextTransformer.sortLines("b\na\n\n", descending: false) == "a\nb\n\n")
        #expect(TextTransformer.sortLines("b\r\na\r\n", descending: false) == "a\r\nb\r\n")
    }

    // MARK: Calculate

    @Test func powerBindsTighterThanUnaryMinus() throws {
        #expect(try ArithmeticEvaluator.evaluate("-2^2") == -4)
        #expect(try ArithmeticEvaluator.evaluate("(-2)^2") == 4)
        #expect(try ArithmeticEvaluator.evaluate("2^-1") == 0.5)
        #expect(try ArithmeticEvaluator.evaluate("2^3^2") == 512)
        #expect(try ArithmeticEvaluator.evaluate("-3 + 5") == 2)
    }

    @Test func insertedResultsKeepVeryLargeAndSmallValues() {
        let large = ArithmeticEvaluator.plainString(1e299)
        #expect(large != "inf" && Double(large) == 1e299)
        let small = ArithmeticEvaluator.plainString(4.856935749e-15)
        #expect(small != "0" && Double(small) == 4.856935749e-15)
        #expect(ArithmeticEvaluator.plainString(84) == "84")
    }

    @Test(arguments: [
        ("10-20", false), ("3-4", false), ("12/25", false),
        ("10-3", true), ("3/4", true), ("10 - 20", true), ("12 / 25", true), ("10/2", true),
    ])
    func rangesAndDatesAreNotOfferedToCalculate(_ text: String, _ expected: Bool) {
        #expect(ArithmeticEvaluator.isLikelyExpression(text) == expected, "\(text)")
    }

    // MARK: Links

    @Test(arguments: ["user.name", "item.id", "Hello.World", "route.map", "row.data"])
    func codeAndRunTogetherSentencesAreNotLinks(_ text: String) {
        #expect(LinkDetector.webLinks(in: text).isEmpty, "\(text)")
    }

    @Test func realSitesWithThoseEndingsStillWork() {
        #expect(LinkDetector.standaloneWebLink(in: "www.example.name")?.host == "www.example.name")
        #expect(LinkDetector.standaloneWebLink(in: "https://user.name")?.host == "user.name")
        #expect(LinkDetector.standaloneWebLink(in: "Apple.com")?.host != nil)
    }

    // MARK: Shortcuts

    @Test func systemShortcutsAreReserved() {
        func combo(_ key: Int, _ modifiers: Int) -> HotKeyCombination {
            HotKeyCombination(keyCode: UInt32(key), carbonModifiers: UInt32(modifiers))
        }
        #expect(combo(kVK_ANSI_C, cmdKey).isReservedBySystem)
        #expect(combo(kVK_ANSI_S, cmdKey | shiftKey).isReservedBySystem)
        #expect(combo(kVK_Space, controlKey | cmdKey).isReservedBySystem)
        #expect(combo(kVK_ANSI_Q, controlKey | cmdKey).isReservedBySystem)
        #expect(!HotKeyCombination.standard.isReservedBySystem)
        #expect(!combo(kVK_ANSI_P, optionKey | cmdKey).isReservedBySystem)
        #expect(!combo(kVK_Tab, 0).isReservedBySystem)
        #expect(!combo(kVK_Tab, shiftKey).isReservedBySystem)
    }

    // MARK: Settings search

    @Test func settingsSearchFindsPanesByTitleOrSetting() {
        #expect(SettingsPane.matching("") == SettingsPane.allCases)
        #expect(SettingsPane.matching("grammar") == [.intelligence])
        #expect(SettingsPane.matching("Shortcut").contains(.general))
        #expect(SettingsPane.matching("website").contains(.profiles))
        #expect(SettingsPane.matching("  about ") == [.about])
        #expect(SettingsPane.matching("zzz").isEmpty)
    }

    @Test @MainActor func onboardingKeepsToFourPages() {
        let pages = PluckOnboarding.pages(environment: AppEnvironment.shared)
        #expect((2...4).contains(pages.count))
        #expect(pages.first?.id == "welcome")
        #expect(pages.last?.id == "done")
    }

    // MARK: Custom actions

    @Test func mailtoTemplatesWithTheSelectionAsAddressAreValid() {
        #expect(URLTemplate("mailto:{selection}").validate(requiresPlaceholder: false) == nil)
        #expect(URLTemplate("mailto:{selection}").url(for: "someone@example.com") != nil)
        #expect(URLTemplate("javascript:{selection}").validate(requiresPlaceholder: false) != nil)
    }

    // MARK: Settings

    @Test @MainActor func undoRevertsOnlyTheFieldsTheEditChanged() {
        let store = ConfigurationStore(fileStore: nil)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let originalDeck = store.configuration.defaultDeck
        undoManager.beginUndoGrouping()
        store.editDeck(.defaultDeck, actionName: "Reorder", undoManager: undoManager) {
            $0.move(in: .primary, fromOffsets: IndexSet(integer: 0), toOffset: 3)
        }
        undoManager.endUndoGrouping()
        let editedDeck = store.configuration.defaultDeck

        // A non-undoable change made afterwards, such as Pause from the menu bar.
        store.pause(for: 15 * 60)
        #expect(store.isPaused)

        undoManager.undo()
        #expect(store.configuration.defaultDeck == originalDeck)
        #expect(store.isPaused, "Undo in the Action Deck must not clear an unrelated pause")
        undoManager.redo()
        #expect(store.configuration.defaultDeck == editedDeck)
        #expect(store.isPaused)
    }

    @Test func settingsFromANewerVersionAreKeptNotWiped() throws {
        let directory = Fixtures.temporaryDirectory()
        let store = ConfigurationFileStore(directory: directory)
        var configuration = PluckConfiguration()
        configuration.excludedApplications = [ExcludedApplication(bundleIdentifier: "com.example.secret", displayName: "Secret")]
        try store.save(configuration)

        // Pretend a newer Pluck wrote the file, with a field this version doesn't know.
        let url = store.fileURL
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["schemaVersion"] = PluckConfiguration.currentSchemaVersion + 1
        json["somethingNew"] = true
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        let result = store.load()
        guard case .loaded(let loaded) = result else {
            Issue.record("Expected the newer file to load, got \(result)")
            return
        }
        #expect(loaded.excludedApplications.map(\.bundleIdentifier) == ["com.example.secret"])
        #expect(loaded.schemaVersion == PluckConfiguration.currentSchemaVersion)
        // The original file is untouched and a copy is kept for upgrading again.
        #expect(FileManager.default.fileExists(atPath: url.path))
        let copy = directory.appending(path: "Configuration.schema-\(PluckConfiguration.currentSchemaVersion + 1).json")
        #expect(FileManager.default.fileExists(atPath: copy.path))
    }
}

@Suite("Audit regressions: clipboard")
@MainActor
struct ClipboardRegressionTests {
    @Test func aClipboardTooLargeToRestoreIsNeverReplaced() async {
        let pasteboard = OversizedPasteboard()
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .zero, sleep: { _ in })
        var pasted = false
        let result = await transaction.perform(temporaryText: "temporary") { pasted = true }
        #expect(result == .clipboardTooLarge)
        #expect(!pasted)
        #expect(pasteboard.writes == 0)
    }

    @Test func copyFallbackSkipsAClipboardTooLargeToRestore() async {
        let pasteboard = OversizedPasteboard()
        let fallback = ClipboardCopyFallback(pasteboard: pasteboard, sleep: { _ in })
        var sentCopy = false
        let text = await fallback.copySelection { sentCopy = true }
        #expect(text == nil)
        #expect(!sentCopy)
    }

    @Test func aLateCopyIsUndoneAfterTheFallbackGivesUp() async throws {
        let pasteboard = FakePasteboard(string: "original")
        var polls = 0
        let fallback = ClipboardCopyFallback(pasteboard: pasteboard, timeout: .milliseconds(40), pollInterval: .milliseconds(20), sleep: { _ in
            await MainActor.run {
                polls += 1
                // The busy app finally handles Copy after Pluck stopped waiting.
                if polls == 4 { pasteboard.simulateExternalCopy("selected text") }
            }
            await Task.yield()
        })
        let text = await fallback.copySelection {}
        #expect(text == nil)
        for _ in 0..<50 where pasteboard.string() != "original" { await Task.yield() }
        #expect(pasteboard.string() == "original")
    }
}

/// A clipboard whose snapshot was too large to capture in full.
@MainActor
private final class OversizedPasteboard: PasteboardClient {
    private(set) var changeCount = 1
    private(set) var writes = 0

    func snapshot() -> PasteboardSnapshot { PasteboardSnapshot(items: [], isComplete: false) }
    func restore(_ snapshot: PasteboardSnapshot) -> Int { writes += 1; changeCount += 1; return changeCount }
    func writeString(_ string: String) -> Int { writes += 1; changeCount += 1; return changeCount }
    func writeTemporaryString(_ string: String) -> Int { writeString(string) }
    func string() -> String? { nil }
    func summary() -> ClipboardSummary { ClipboardSummary(hasText: false, hasRichContent: true, webURL: nil) }
}

@Suite("Open at login")
@MainActor
struct LaunchAtLoginTests {
    final class FakeLoginItem: LoginItemRegistering {
        var status: SMAppService.Status
        var registrations = 0
        var unregistrations = 0
        var failsToRegister = false

        init(status: SMAppService.Status) { self.status = status }

        func register() throws {
            registrations += 1
            if failsToRegister { throw CocoaError(.featureUnsupported) }
            status = .enabled
        }

        func unregister() throws {
            unregistrations += 1
            status = .notRegistered
        }

        func openSystemSettings() {}
    }

    @Test func registersAgainWhenMacOSLostTheRecord() {
        // The installed copy was replaced (an update or reinstall): no record any more.
        let item = FakeLoginItem(status: .notFound)
        let controller = LaunchAtLoginController(item: item, observesActivation: false)
        #expect(controller.status == .disabled)
        controller.reconcile(wanted: true)
        #expect(item.registrations == 1)
        #expect(controller.status == .enabled)
        #expect(controller.lastError == nil)
    }

    @Test func leavesItAloneWhenAlreadyRegisteredOrNotWanted() {
        let registered = FakeLoginItem(status: .enabled)
        LaunchAtLoginController(item: registered, observesActivation: false).reconcile(wanted: true)
        #expect(registered.registrations == 0)

        let notWanted = FakeLoginItem(status: .notRegistered)
        LaunchAtLoginController(item: notWanted, observesActivation: false).reconcile(wanted: false)
        #expect(notWanted.registrations == 0)
    }

    @Test func neverOverridesASwitchTurnedOffInSystemSettings() {
        let item = FakeLoginItem(status: .requiresApproval)
        let controller = LaunchAtLoginController(item: item, observesActivation: false)
        controller.reconcile(wanted: true)
        #expect(item.registrations == 0)
        #expect(controller.status == .requiresApproval)
    }

    @Test func reportsAFailedRegistration() {
        let item = FakeLoginItem(status: .notFound)
        item.failsToRegister = true
        let controller = LaunchAtLoginController(item: item, observesActivation: false)
        controller.reconcile(wanted: true)
        #expect(controller.lastError != nil)
        #expect(controller.status == .disabled)
    }

    @Test func turningItOffWithNoRecordDoesntFail() {
        let item = FakeLoginItem(status: .notFound)
        let controller = LaunchAtLoginController(item: item, observesActivation: false)
        controller.setEnabled(false)
        #expect(item.unregistrations == 0)
        #expect(controller.lastError == nil)
    }

    @Test func choiceIsSavedAndDefaultsToOn() throws {
        #expect(GeneralPreferences().opensAtLogin)
        let old = try JSONDecoder().decode(GeneralPreferences.self, from: Data("{}".utf8))
        #expect(old.opensAtLogin, "Settings from 1.8.0 have no value yet; Pluck opens at login")
        var off = GeneralPreferences()
        off.opensAtLogin = false
        let decoded = try JSONDecoder().decode(GeneralPreferences.self, from: JSONEncoder().encode(off))
        #expect(!decoded.opensAtLogin)
    }

    @Test func onlyTheInstalledCopyManagesTheLoginItem() {
        #expect(RuntimeEnvironment.isInApplicationsFolder(URL(fileURLWithPath: "/Applications/Pluck.app")))
        #expect(!RuntimeEnvironment.isInApplicationsFolder(URL(fileURLWithPath: "/Users/x/Library/Developer/Xcode/DerivedData/Build/Products/Debug/Pluck.app")))
    }
}

@Suite("Chromium accessibility")
struct ChromiumAccessibilityTests {
    /// Chrome took 2.08 s to rebuild its tree after being asked again (measured on this Mac,
    /// 2026-12-12); the retries after a missing focused element must outlast that.
    @Test @MainActor func lateRetriesOutlastAChromeRebuild() {
        let total = (SelectionMonitor.pointerCaptureSchedule + SelectionMonitor.lateCaptureSchedule)
            .reduce(Duration.zero, +)
        #expect(total >= .milliseconds(2_300))
        #expect(AccessibilityService.chromiumKeepAliveInterval <= .seconds(15))
    }
}
