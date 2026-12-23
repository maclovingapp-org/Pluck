import Foundation

/// An action ready to show in the strip or shelf.
struct ResolvedAction: Sendable, Equatable, Identifiable {
    var descriptor: ActionDescriptor
    var id: ActionID { descriptor.id }
}

/// A labeled group of actions in the Action Shelf.
struct ShelfGroup: Sendable, Equatable, Identifiable {
    var id: String
    var title: String
    var actions: [ResolvedAction]
}

struct ResolvedActions: Sendable, Equatable {
    var strip: [ResolvedAction]
    var shelf: [ShelfGroup]
    /// Spelling corrections shown as word buttons at the front of the strip.
    var suggestions: [String] = []
    /// A typo was found but the spell checker has no corrections for it.
    var hasUncorrectableMisspelling = false

    static let empty = ResolvedActions(strip: [], shelf: [])

    static let noSuggestionsTitle = "No suggestions"

    /// Labels occupying the spelling area of the strip, for sizing.
    var spellingLabels: [String] {
        if !suggestions.isEmpty { return suggestions }
        return hasUncorrectableMisspelling ? [Self.noSuggestionsTitle] : []
    }

    var isEmpty: Bool { strip.isEmpty && suggestions.isEmpty && shelf.allSatisfy(\.actions.isEmpty) }
    var hasShelf: Bool { shelf.contains { !$0.actions.isEmpty } }
    var shelfActions: [ResolvedAction] { shelf.flatMap(\.actions) }

    /// The shelf as it is laid out: every group starts a new row of up to `columns`
    /// actions. Each row lists flat indices into `shelfActions`.
    func shelfRows(columns: Int) -> [[Int]] {
        let columns = max(columns, 1)
        var rows: [[Int]] = []
        var offset = 0
        for group in shelf {
            for start in stride(from: 0, to: group.actions.count, by: columns) {
                rows.append(Array((offset + start)..<(offset + min(start + columns, group.actions.count))))
            }
            offset += group.actions.count
        }
        return rows
    }
    var allActions: [ResolvedAction] { strip + shelfActions }
}

/// Filters a deck for a selection. Context decides eligibility only; the configured
/// relative order of the remaining actions is always preserved.
@MainActor
struct ActionResolver {
    static let maximumStripActions = 5
    static let overflowGroupID = "overflow"

    let registry: ActionRegistry

    /// Icon actions kept beside spelling suggestions so the strip stays compact.
    static let stripActionsBesideSuggestions = 2

    func resolve(deck: DeckConfiguration, context: SelectionContext) -> ResolvedActions {
        var strip: [ResolvedAction] = []
        var overflow: [ResolvedAction] = []

        // A misspelled word leads with its corrections, replacing the Spelling button.
        let spellingEnabled = deck.allSlots.contains { $0.actionID == .builtIn(.checkSpelling) && $0.isEnabled }
        let checksSpelling = spellingEnabled && context.isEditable
        let suggestions = checksSpelling ? context.spellingSuggestions : []
        let uncorrectable = checksSpelling && suggestions.isEmpty && context.isMisspelledWord
        let showsSpelling = !suggestions.isEmpty || uncorrectable
        let stripLimit = showsSpelling ? Self.stripActionsBesideSuggestions : Self.maximumStripActions
        func include(_ id: ActionID) -> Bool {
            !(id == .builtIn(.checkSpelling) && showsSpelling)
        }

        for slot in deck.primary where slot.isEnabled && include(slot.actionID) {
            guard let action = resolvedAction(for: slot.actionID, context: context) else { continue }
            if slot.placement == .quickStrip, strip.count < stripLimit {
                strip.append(action)
            } else {
                overflow.append(action)
            }
        }

        var groups: [ShelfGroup] = []
        if !overflow.isEmpty {
            groups.append(ShelfGroup(id: Self.overflowGroupID, title: "More", actions: overflow))
        }
        for stack in deck.stacks {
            let actions = stack.slots.filter { $0.isEnabled && include($0.actionID) }.compactMap { resolvedAction(for: $0.actionID, context: context) }
            if !actions.isEmpty {
                groups.append(ShelfGroup(id: stack.id.uuidString, title: stack.name, actions: actions))
            }
        }

        // Never show an empty strip when the shelf has something: promote in order.
        if strip.isEmpty, !showsSpelling, !groups.isEmpty {
            var promoted: [ResolvedAction] = []
            var remaining: [ShelfGroup] = []
            for group in groups {
                var kept: [ResolvedAction] = []
                for action in group.actions {
                    if promoted.count < Self.maximumStripActions {
                        promoted.append(action)
                    } else {
                        kept.append(action)
                    }
                }
                if !kept.isEmpty { remaining.append(ShelfGroup(id: group.id, title: group.title, actions: kept)) }
            }
            return ResolvedActions(strip: promoted, shelf: remaining)
        }
        return ResolvedActions(strip: strip, shelf: groups, suggestions: suggestions, hasUncorrectableMisspelling: uncorrectable)
    }

    private func resolvedAction(for id: ActionID, context: SelectionContext) -> ResolvedAction? {
        guard let descriptor = registry.descriptor(for: id), isEligible(descriptor, context: context) else { return nil }
        return ResolvedAction(descriptor: descriptor)
    }

    func isEligible(_ descriptor: ActionDescriptor, context: SelectionContext) -> Bool {
        switch descriptor.kind {
        case .builtIn(let action):
            return isEligible(action, context: context)
        case .custom(let custom):
            return isEligible(custom, context: context)
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func isEligible(_ action: BuiltInAction, context c: SelectionContext) -> Bool {
        switch action {
        case .paste:
            return c.isEmpty && c.isEditable && c.clipboard.hasText
        case .pastePlainText:
            return c.isEmpty && c.isEditable && c.clipboard.hasText && c.clipboard.hasRichContent
        default:
            break
        }
        guard !c.isEmpty else { return false }

        switch action {
        case .paste, .pastePlainText:
            return false
        case .copy, .share, .copyPlainText, .textStatistics:
            return true
        case .searchWeb:
            return !c.trimmed.isEmpty && c.length <= 1_000
        case .lookUp:
            return !c.trimmed.isEmpty && c.trimmed.count <= 100 && !c.containsNewline
        case .copyShellEscaped:
            return c.length <= 10_000
        case .cut, .delete:
            return c.isEditable
        case .replaceWithClipboard:
            return c.isEditable && c.clipboard.hasText
        case .uppercase, .lowercase, .capitalizeWords, .sentenceCase, .titleCase:
            guard c.isEditable, c.hasCasedLetters, let transform = action.transform else { return false }
            return c.transformChangesText(transform)
        case .trimWhitespace, .collapseWhitespace:
            guard c.isEditable, let transform = action.transform else { return false }
            return c.transformChangesText(transform)
        case .joinLines:
            return c.isEditable && c.containsNewline && c.transformChangesText(.joinLines)
        case .sortLines:
            return c.isEditable && c.containsNewline && c.transformChangesText(.sortLines)
        case .wrapInQuotes, .wrapInParentheses, .markdownInlineCode, .markdownBold:
            return c.isEditable && !c.trimmed.isEmpty
        case .markdownLink:
            return c.isEditable && !c.trimmed.isEmpty && (c.standaloneLink != nil || c.clipboard.webURL != nil)
        case .openLink:
            return c.webLinks.count == 1
        case .openAllLinks:
            return c.webLinks.count >= 2
        case .composeEmail:
            return c.emailAddress != nil
        case .revealInFinder:
            return c.existingPath != nil
        case .openInMaps:
            return c.isAddress
        case .formatJSON:
            return c.isJSONContainer && c.transformChangesText(.formatJSON)
        case .minifyJSON:
            return c.isJSONContainer && c.transformChangesText(.minifyJSON)
        case .urlEncode:
            return c.length <= URLTemplate.maximumSelectionLength && !c.isPercentEncoded && c.transformChangesText(.urlEncode)
        case .urlDecode:
            return c.isPercentEncoded
        case .calculate:
            return c.arithmetic != nil
        case .checkSpelling:
            return c.isEditable && c.isMisspelledWord
        case .proofread, .rewriteProfessional, .rewriteFriendly, .rewriteConcise, .improveClarity:
            return c.intelligence.isAvailable && c.hasLetters && c.wordCount >= 2 && c.length <= WritingPrompts.maximumInputLength
        case .customInstruction:
            return c.intelligence.isAvailable && c.hasLetters && c.length <= WritingPrompts.maximumInputLength
        case .learnWord:
            return c.intelligence.learnsWords && c.isDictionaryMisspelling
        }
    }

    func isEligible(_ custom: CustomActionDefinition, context c: SelectionContext) -> Bool {
        guard !c.isEmpty, !c.trimmed.isEmpty else { return false }
        switch custom.kind {
        case .webSearch(let template):
            return c.length <= URLTemplate.maximumSelectionLength && URLTemplate(template).validate(requiresPlaceholder: true) == nil
        case .openURL(let template):
            return c.length <= URLTemplate.maximumSelectionLength && URLTemplate(template).validate(requiresPlaceholder: false) == nil
        case .wrap:
            return c.isEditable
        case .transform(let steps):
            return c.isEditable && !steps.isEmpty
        case .shortcut(let name):
            return !name.isEmpty && c.length <= ShortcutRunner.maximumInputLength
        }
    }
}
