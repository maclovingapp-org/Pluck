import Foundation
import Testing
@testable import Pluck

@Suite("Action eligibility and ordering")
@MainActor
struct ActionResolverTests {
    let resolver = ActionResolver(registry: ActionRegistry())
    let clipboard = ClipboardSummary(hasText: true, hasRichContent: false, webURL: nil)

    private func context(_ text: String, editable: Bool = true, clipboard: ClipboardSummary? = nil, spelling: FakeSpelling? = nil) -> SelectionContext {
        SelectionContext(text: text, isEditable: editable, clipboard: clipboard ?? self.clipboard, spelling: spelling, fileExists: { $0 == "/Applications/Safari.app" })
    }

    private func ids(_ actions: [ResolvedAction]) -> [ActionID] { actions.map(\.id) }

    @Test func editableWordFillsTheStripInConfiguredOrder() {
        let resolved = resolver.resolve(deck: .standard, context: context("hello"))
        #expect(ids(resolved.strip) == [.builtIn(.copy), .builtIn(.cut), .builtIn(.replaceWithClipboard), .builtIn(.searchWeb), .builtIn(.lookUp)])
        let shelf = ids(resolved.shelfActions)
        #expect(shelf.contains(.builtIn(.uppercase)))
        #expect(!shelf.contains(.builtIn(.lowercase)), "No-op transforms are hidden")
        #expect(shelf.contains(.builtIn(.delete)))
        #expect(resolved.shelf.first?.title == "More")
        #expect(resolved.strip.count <= ActionResolver.maximumStripActions)
    }

    @Test func readOnlySelectionsHideEditingActions() {
        let resolved = resolver.resolve(deck: .standard, context: context("Hello there", editable: false))
        let all = Set(ids(resolved.allActions))
        let editing: [BuiltInAction] = [.cut, .delete, .replaceWithClipboard, .uppercase, .lowercase, .titleCase, .wrapInQuotes, .markdownBold, .trimWhitespace]
        for action in editing {
            #expect(!all.contains(action.actionID), "\(action) should be hidden for read-only text")
        }
        #expect(all.contains(.builtIn(.copy)))
        #expect(all.contains(.builtIn(.searchWeb)))
        #expect(all.contains(.builtIn(.share)))
    }

    @Test func openLinkOnlyForLinks() {
        let link = resolver.resolve(deck: .standard, context: context("https://www.apple.com/mac/", editable: false))
        #expect(link.strip.first?.id == .builtIn(.openLink))
        for domain in ["formkit.app", "vercel.dev", "claude.ai"] {
            #expect(resolver.resolve(deck: .standard, context: context(domain, editable: false)).strip.first?.id == .builtIn(.openLink), "\(domain)")
        }
        #expect(resolver.resolve(deck: .standard, context: context("README.md", editable: false)).strip.first?.id != .builtIn(.openLink))
        let prose = resolver.resolve(deck: .standard, context: context("no links here", editable: false))
        #expect(!ids(prose.allActions).contains(.builtIn(.openLink)))
        let two = resolver.resolve(deck: .standard, context: context("https://a.com and https://b.org", editable: false))
        #expect(!ids(two.allActions).contains(.builtIn(.openLink)))
        #expect(ids(two.shelfActions).contains(.builtIn(.openAllLinks)))
    }

    @Test func jsonActionsOnlyForValidJSON() {
        let valid = resolver.resolve(deck: .standard, context: context(#"{"a":[1,2]}"#))
        #expect(ids(valid.strip).first == .builtIn(.formatJSON))
        let invalid = resolver.resolve(deck: .standard, context: context(#"{"a":}"#))
        #expect(!ids(invalid.allActions).contains(.builtIn(.formatJSON)))
        #expect(!ids(invalid.allActions).contains(.builtIn(.minifyJSON)))
        let pretty = resolver.resolve(deck: .standard, context: context("{\n  \"a\": 1\n}"))
        #expect(ids(pretty.allActions).contains(.builtIn(.minifyJSON)))
    }

    @Test func contextualDetectors() {
        #expect(resolver.resolve(deck: .standard, context: context("hello@example.com", editable: false)).strip.first?.id == .builtIn(.composeEmail))
        #expect(resolver.resolve(deck: .standard, context: context("/Applications/Safari.app", editable: false)).strip.first?.id == .builtIn(.revealInFinder))
        #expect(resolver.resolve(deck: .standard, context: context("(12 + 30) × 2", editable: false)).strip.first?.id == .builtIn(.calculate))
        #expect(!ids(resolver.resolve(deck: .standard, context: context("2024-01-05")).allActions).contains(.builtIn(.calculate)))
        #expect(ids(resolver.resolve(deck: .standard, context: context("a%20b", editable: false)).allActions).contains(.builtIn(.urlDecode)))
    }

    @Test func spellingSuggestionsOnlyForMisspelledEditableWords() {
        let spelling = FakeSpelling()
        spelling.misspelled = ["recieve"]
        spelling.suggestionsByWord = ["recieve": ["receive"]]
        let resolved = resolver.resolve(deck: .standard, context: context("recieve", spelling: spelling))
        #expect(resolved.suggestions == ["receive"])
        let readOnly = resolver.resolve(deck: .standard, context: context("recieve", editable: false, spelling: spelling))
        #expect(!ids(readOnly.allActions).contains(.builtIn(.checkSpelling)))
    }

    @Test func emptySelectionOffersPasteActions() {
        let rich = ClipboardSummary(hasText: true, hasRichContent: true, webURL: nil)
        let resolved = resolver.resolve(deck: .standard, context: context("", clipboard: rich))
        #expect(ids(resolved.strip) == [.builtIn(.paste), .builtIn(.pastePlainText)])
        #expect(resolver.resolve(deck: .standard, context: context("", clipboard: .empty)).isEmpty)
        #expect(resolver.resolve(deck: .standard, context: context("", editable: false)).isEmpty)
    }

    @Test func disabledAndShelfOnlySlotsAreRespected() {
        var deck = DeckConfiguration.standard
        deck.updateSlot(.builtIn(.cut)) { $0.isEnabled = false }
        deck.updateSlot(.builtIn(.copy)) { $0.placement = .shelfOnly }
        let resolved = resolver.resolve(deck: deck, context: context("hello"))
        #expect(!ids(resolved.allActions).contains(.builtIn(.cut)))
        #expect(!ids(resolved.strip).contains(.builtIn(.copy)))
        #expect(ids(resolved.shelfActions).contains(.builtIn(.copy)))
    }

    @Test func relativeOrderIsStableAcrossContexts() {
        let deck = DeckConfiguration.standard
        let order = deck.allActionIDs
        for text in ["hello", "https://apple.com", #"{"a":1}"#, "two words here"] {
            let resolved = ids(resolver.resolve(deck: deck, context: context(text)).allActions)
            let positions = resolved.compactMap { order.firstIndex(of: $0) }
            let strip = Array(positions.prefix(resolver.resolve(deck: deck, context: context(text)).strip.count))
            #expect(strip == strip.sorted(), "Strip order changed for \(text)")
        }
    }

    @Test func overflowGoesToShelfPreservingOrder() {
        let deck = DeckConfiguration(primary: [
            ActionSlot(.copy), ActionSlot(.cut), ActionSlot(.searchWeb), ActionSlot(.lookUp),
            ActionSlot(.share), ActionSlot(.copyPlainText), ActionSlot(.textStatistics),
        ], stacks: [])
        let resolved = resolver.resolve(deck: deck, context: context("hello"))
        #expect(resolved.strip.count == 5)
        #expect(ids(resolved.shelfActions) == [.builtIn(.copyPlainText), .builtIn(.textStatistics)])
    }

    @Test func promotesShelfActionsWhenTheStripWouldBeEmpty() {
        let deck = DeckConfiguration(primary: [ActionSlot(.copy, placement: .shelfOnly)], stacks: [
            ActionStack(id: UUID(), name: "Case", slots: [ActionSlot(.uppercase)]),
        ])
        let resolved = resolver.resolve(deck: deck, context: context("hello"))
        #expect(ids(resolved.strip) == [.builtIn(.copy), .builtIn(.uppercase)])
        #expect(!resolved.hasShelf)
    }

    @Test func customActions() {
        let search = CustomActionDefinition(name: "Wiki", symbol: "globe", kind: .webSearch(template: "https://en.wikipedia.org/w/index.php?search={selection}"))
        let broken = CustomActionDefinition(name: "Broken", symbol: "globe", kind: .webSearch(template: "javascript:{selection}"))
        let wrap = CustomActionDefinition(name: "Wrap", symbol: "text.append", kind: .wrap(prefix: "<", suffix: ">"))
        let resolver = ActionResolver(registry: ActionRegistry(customActions: [search, broken, wrap]))
        let deck = DeckConfiguration(primary: [ActionSlot(search.actionID), ActionSlot(broken.actionID), ActionSlot(wrap.actionID)], stacks: [])
        #expect(ids(resolver.resolve(deck: deck, context: context("x")).strip) == [search.actionID, wrap.actionID])
        #expect(ids(resolver.resolve(deck: deck, context: context("x", editable: false)).strip) == [search.actionID])
    }
}

@Suite("Spelling suggestions in the strip")
@MainActor
struct SpellingSuggestionTests {
    let resolver = ActionResolver(registry: ActionRegistry())

    private func context(_ text: String, editable: Bool, spelling: FakeSpelling) -> SelectionContext {
        SelectionContext(text: text, isEditable: editable, clipboard: ClipboardSummary(hasText: true, hasRichContent: false, webURL: nil), spelling: spelling)
    }

    private var spelling: FakeSpelling {
        let spelling = FakeSpelling()
        spelling.misspelled = ["gdegt"]
        spelling.suggestionsByWord = ["gdegt": ["gadget", "degt", "gdet", "fourth"]]
        return spelling
    }

    @Test func misspelledEditableWordLeadsWithCorrections() {
        let resolved = resolver.resolve(deck: .standard, context: context("gdegt", editable: true, spelling: spelling))
        #expect(resolved.suggestions == ["gadget", "degt", "gdet"])
        #expect(resolved.strip.count == ActionResolver.stripActionsBesideSuggestions)
        #expect(resolved.strip.map(\.id) == [.builtIn(.copy), .builtIn(.cut)])
        #expect(!resolved.allActions.map(\.id).contains(.builtIn(.checkSpelling)))
        #expect(resolved.shelfActions.map(\.id).contains(.builtIn(.searchWeb)), "Displaced actions move to the shelf")
    }

    @Test func noCorrectionsForReadOnlyOrDisabledSpelling() {
        #expect(resolver.resolve(deck: .standard, context: context("gdegt", editable: false, spelling: spelling)).suggestions.isEmpty)
        var deck = DeckConfiguration.standard
        deck.updateSlot(.builtIn(.checkSpelling)) { $0.isEnabled = false }
        let resolved = resolver.resolve(deck: deck, context: context("gdegt", editable: true, spelling: spelling))
        #expect(resolved.suggestions.isEmpty)
        #expect(resolved.strip.count == ActionResolver.maximumStripActions)
    }

    @Test func correctlySpelledWordsHaveNoSuggestions() {
        #expect(resolver.resolve(deck: .standard, context: context("gadget", editable: true, spelling: spelling)).suggestions.isEmpty)
    }
}

@Suite("Uncorrectable misspellings")
@MainActor
struct UncorrectableSpellingTests {
    let resolver = ActionResolver(registry: ActionRegistry())

    @Test func misspelledWordWithoutGuessesSaysSo() {
        let spelling = FakeSpelling()
        spelling.misspelled = ["wrgrs"]
        let context = SelectionContext(text: "wrgrs", isEditable: true, clipboard: ClipboardSummary(hasText: false, hasRichContent: false, webURL: nil), spelling: spelling)
        let resolved = resolver.resolve(deck: .standard, context: context)
        #expect(resolved.suggestions.isEmpty)
        #expect(resolved.hasUncorrectableMisspelling)
        #expect(resolved.spellingLabels == [ResolvedActions.noSuggestionsTitle])
    }

    @Test func correctWordsShowNoSpellingLabel() {
        let spelling = FakeSpelling()
        let context = SelectionContext(text: "words", isEditable: true, clipboard: ClipboardSummary(hasText: false, hasRichContent: false, webURL: nil), spelling: spelling)
        let resolved = resolver.resolve(deck: .standard, context: context)
        #expect(!resolved.hasUncorrectableMisspelling)
        #expect(resolved.spellingLabels.isEmpty)
    }
}
