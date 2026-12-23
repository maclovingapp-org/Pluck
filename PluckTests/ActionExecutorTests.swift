import AppKit
import Testing
@testable import Pluck

@Suite("Action execution")
@MainActor
struct ActionExecutorTests {
    let pasteboard = FakePasteboard(string: "clip")
    let keystrokes = FakeKeystrokes()
    let workspace = FakeWorkspace()
    let spelling = FakeSpelling()
    let targets = LocalTextTargetRegistry()
    let targetID = LocalTextTargetID(rawValue: "test")

    private func makeExecutor(configuration: PluckConfiguration = PluckConfiguration()) -> ActionExecutor {
        let replacer = TextReplacer(accessibility: AccessibilityService(), pasteboard: pasteboard, keystrokes: keystrokes, localTargets: targets)
        return ActionExecutor(pasteboard: pasteboard, keystrokes: keystrokes, workspace: workspace, replacer: replacer,
                              shortcuts: ShortcutRunner(), spelling: spelling, configuration: { configuration })
    }

    private func localSnapshot(_ target: FakeLocalTarget, editable: Bool = true) -> SelectionSnapshot {
        let selection = target.currentSelection!
        return Fixtures.snapshot(selection.text, editable: editable, origin: .local(targetID), range: selection.range)
    }

    private let context = ExecutionContext(prepareTarget: { true })

    @Test func transformationReplacesOnlyTheSelection() async {
        let target = FakeLocalTarget(text: "say hello world today", selection: NSRange(location: 4, length: 11))
        targets.register(target, id: targetID)
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .uppercase), snapshot: localSnapshot(target), context: context)
        #expect(outcome == .success(ActionFeedback(message: "Uppercase")))
        #expect(target.text == "say HELLO WORLD today")
        #expect(keystrokes.sent.isEmpty)
        #expect(pasteboard.string() == "clip", "Local replacement never touches the clipboard")
    }

    @Test func changedTargetIsReportedInsteadOfEdited() async {
        let target = FakeLocalTarget(text: "alpha beta", selection: NSRange(location: 0, length: 5))
        targets.register(target, id: targetID)
        let snapshot = localSnapshot(target)
        target.selection = NSRange(location: 6, length: 4)
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .uppercase), snapshot: snapshot, context: context)
        #expect(outcome == .targetChanged)
        #expect(target.text == "alpha beta")
    }

    @Test func copyAsPlainTextUpdatesTheClipboard() async {
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .copyPlainText), snapshot: Fixtures.snapshot("words"), context: context)
        #expect(outcome == .success(ActionFeedback(message: "Copied as Plain Text")))
        #expect(pasteboard.string() == "words")
    }

    @Test func deliberateCopyIsNotRestored() async {
        keystrokes.onSend = { [pasteboard] command in
            if command == .copy { pasteboard.simulateExternalCopy("copied by app") }
        }
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .copy), snapshot: Fixtures.snapshot("copied by app"), context: context)
        #expect(outcome == .success(ActionFeedback(message: "Copied")))
        #expect(keystrokes.sent == [.copy])
        #expect(pasteboard.string() == "copied by app")
    }

    @Test func searchOpensEncodedQueryWithConfiguredEngine() async {
        var configuration = PluckConfiguration()
        configuration.general.searchEngine = .duckDuckGo
        let outcome = await makeExecutor(configuration: configuration).execute(ActionRegistry.descriptor(for: .searchWeb), snapshot: Fixtures.snapshot("swift  concurrency\nactors & more"), context: context)
        #expect(outcome == .handedOff)
        #expect(workspace.opened.map(\.absoluteString) == ["https://duckduckgo.com/?q=swift%20concurrency%20actors%20%26%20more"])
    }

    @Test func openingSeveralLinksAsksFirst() async {
        let executor = makeExecutor()
        let snapshot = Fixtures.snapshot("https://a.com https://b.org", editable: false)
        let first = await executor.execute(ActionRegistry.descriptor(for: .openAllLinks), snapshot: snapshot, context: context)
        guard case .needsConfirmation(let request) = first else {
            Issue.record("Expected confirmation, got \(first)")
            return
        }
        #expect(request.title == "Open 2 links?")
        #expect(workspace.opened.isEmpty)
        let confirmed = ExecutionContext(prepareTarget: { true }, isConfirmed: true)
        #expect(await executor.execute(ActionRegistry.descriptor(for: .openAllLinks), snapshot: snapshot, context: confirmed) == .handedOff)
        #expect(workspace.opened.count == 2)
    }

    @Test func readOnlyJSONFormattingCopiesTheResult() async {
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .formatJSON), snapshot: Fixtures.snapshot(#"{"a":1}"#, editable: false), context: context)
        #expect(outcome == .success(ActionFeedback(message: "Copied Format JSON Result")))
        #expect(pasteboard.string() == "{\n  \"a\": 1\n}")
    }

    @Test func calculationShowsAResultWithFollowUps() async {
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .calculate), snapshot: Fixtures.snapshot("(12 + 30) × 2"), context: context)
        guard case .information(let card) = outcome else {
            Issue.record("Expected information, got \(outcome)")
            return
        }
        #expect(card.title.hasPrefix("= 84"))
        #expect(card.followUps.map(\.command).contains(.copyText("84")))
        #expect(card.followUps.map(\.command).contains(.replaceSelection("84")))
    }

    @Test func spellingOffersSuggestions() async {
        spelling.suggestionsByWord = ["recieve": ["receive", "relieve"]]
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .checkSpelling), snapshot: Fixtures.snapshot("recieve"), context: context)
        guard case .information(let card) = outcome else {
            Issue.record("Expected information")
            return
        }
        #expect(card.followUps.map(\.title) == ["receive", "relieve"])
    }

    @Test func clipboardFallbackSelectionsCannotBeEdited() async {
        let snapshot = Fixtures.snapshot("text", editable: false, origin: .clipboardFallback)
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .delete), snapshot: snapshot, context: context)
        #expect(outcome == .unsupported("This text can’t be changed from Pluck."))
    }

    @Test func previewsNeverRunActions() async {
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: .copyPlainText), snapshot: Fixtures.snapshot("x", origin: .preview), context: context)
        #expect(outcome == .unsupported("Previews don’t run actions."))
        #expect(pasteboard.string() == "clip")
    }

    @Test func shortcutsAskBeforeReceivingText() async {
        let shortcut = CustomActionDefinition(name: "Send", symbol: "square.on.square.dashed", kind: .shortcut(name: "My Shortcut"))
        let outcome = await makeExecutor().execute(ActionRegistry.descriptor(for: shortcut), snapshot: Fixtures.snapshot("secret"), context: context)
        guard case .needsConfirmation(let request) = outcome else {
            Issue.record("Expected confirmation")
            return
        }
        #expect(request.detail.contains("leaves Pluck"))
    }

    @Test func customWrapAndTransformEditLocally() async {
        let target = FakeLocalTarget(text: "a b", selection: NSRange(location: 0, length: 3))
        targets.register(target, id: targetID)
        let wrap = CustomActionDefinition(name: "Tag", symbol: "text.append", kind: .wrap(prefix: "<b>", suffix: "</b>"))
        _ = await makeExecutor().execute(ActionRegistry.descriptor(for: wrap), snapshot: localSnapshot(target), context: context)
        #expect(target.text == "<b>a b</b>")
    }
}

@Suite("Symbols")
@MainActor
struct SymbolAvailabilityTests {
    @Test func everySymbolPluckUsesExists() {
        let names = BuiltInAction.allCases.map(\.symbol)
            + SymbolPicker.symbols
            + SettingsPane.allCases.map(\.symbol)
            + ["ellipsis", "chevron.down", "chevron.up", "checkmark", "exclamationmark.triangle.fill", "arrow.up.forward", "square.on.square.dashed"]
        for name in names {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "Missing SF Symbol \(name)")
        }
    }
}
