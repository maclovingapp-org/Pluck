import Foundation

/// Where a top-level action may appear.
enum ActionPlacement: String, Sendable, Codable, CaseIterable, Identifiable {
    /// Shown in the Quick Strip when eligible, overflowing into the shelf beyond five.
    case quickStrip
    /// Always shown in the Action Shelf.
    case shelfOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickStrip: "Quick Strip"
        case .shelfOnly: "Action Shelf only"
        }
    }
}

/// One configured action inside a deck.
struct ActionSlot: Sendable, Codable, Hashable, Identifiable {
    var actionID: ActionID
    var isEnabled: Bool
    var placement: ActionPlacement

    var id: ActionID { actionID }

    init(_ actionID: ActionID, isEnabled: Bool = true, placement: ActionPlacement = .quickStrip) {
        self.actionID = actionID
        self.isEnabled = isEnabled
        self.placement = placement
    }

    init(_ action: BuiltInAction, isEnabled: Bool = true, placement: ActionPlacement = .quickStrip) {
        self.init(action.actionID, isEnabled: isEnabled, placement: placement)
    }
}

/// A named group of actions, displayed as a labeled section of the Action Shelf.
struct ActionStack: Sendable, Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var slots: [ActionSlot]
}

/// Identifies a list inside a deck.
enum DeckLocation: Sendable, Hashable {
    case primary
    case stack(UUID)
}

/// Ordered collection of actions. The order is always user-controlled; context only
/// decides eligibility, never relative position.
struct DeckConfiguration: Sendable, Codable, Hashable {
    var primary: [ActionSlot]
    var stacks: [ActionStack]

    var allSlots: [ActionSlot] { primary + stacks.flatMap(\.slots) }
    var allActionIDs: [ActionID] { allSlots.map(\.actionID) }

    func contains(_ id: ActionID) -> Bool {
        allActionIDs.contains(id)
    }

    func location(of id: ActionID) -> (location: DeckLocation, index: Int)? {
        if let index = primary.firstIndex(where: { $0.actionID == id }) {
            return (.primary, index)
        }
        for stack in stacks {
            if let index = stack.slots.firstIndex(where: { $0.actionID == id }) {
                return (.stack(stack.id), index)
            }
        }
        return nil
    }

    func slot(for id: ActionID) -> ActionSlot? {
        allSlots.first { $0.actionID == id }
    }

    func slots(in location: DeckLocation) -> [ActionSlot] {
        switch location {
        case .primary: primary
        case .stack(let stackID): stacks.first { $0.id == stackID }?.slots ?? []
        }
    }

    mutating func updateSlot(_ id: ActionID, _ change: (inout ActionSlot) -> Void) {
        if let index = primary.firstIndex(where: { $0.actionID == id }) {
            change(&primary[index])
            return
        }
        for stackIndex in stacks.indices {
            if let index = stacks[stackIndex].slots.firstIndex(where: { $0.actionID == id }) {
                change(&stacks[stackIndex].slots[index])
                return
            }
        }
    }

    @discardableResult
    mutating func removeSlot(_ id: ActionID) -> ActionSlot? {
        if let index = primary.firstIndex(where: { $0.actionID == id }) {
            return primary.remove(at: index)
        }
        for stackIndex in stacks.indices {
            if let index = stacks[stackIndex].slots.firstIndex(where: { $0.actionID == id }) {
                return stacks[stackIndex].slots.remove(at: index)
            }
        }
        return nil
    }

    mutating func insert(_ slot: ActionSlot, into location: DeckLocation, at index: Int? = nil) {
        switch location {
        case .primary:
            let target = min(max(index ?? primary.count, 0), primary.count)
            primary.insert(slot, at: target)
        case .stack(let stackID):
            guard let stackIndex = stacks.firstIndex(where: { $0.id == stackID }) else {
                primary.append(slot)
                return
            }
            let count = stacks[stackIndex].slots.count
            let target = min(max(index ?? count, 0), count)
            stacks[stackIndex].slots.insert(slot, at: target)
        }
    }

    /// Moves an action to a list and position. `index` refers to the destination list
    /// *before* the action is removed, matching SwiftUI's drop semantics.
    mutating func moveSlot(_ id: ActionID, to location: DeckLocation, at index: Int?) {
        guard let origin = self.location(of: id), let slot = removeSlot(id) else { return }
        var target = index
        if let requested = index, origin.location == location, origin.index < requested {
            target = requested - 1
        }
        insert(slot, into: location, at: target)
    }

    mutating func move(in location: DeckLocation, fromOffsets source: IndexSet, toOffset destination: Int) {
        switch location {
        case .primary:
            primary.move(fromOffsets: source, toOffset: destination)
        case .stack(let stackID):
            guard let stackIndex = stacks.firstIndex(where: { $0.id == stackID }) else { return }
            stacks[stackIndex].slots.move(fromOffsets: source, toOffset: destination)
        }
    }

    /// Ensures every known built-in action appears exactly once, drops unknown or deleted
    /// custom actions, and removes duplicates. New built-ins are appended disabled so an
    /// update never changes what the user sees without consent.
    func reconciled(customActionIDs: Set<ActionID>) -> DeckConfiguration {
        var seen = Set<ActionID>()
        func keep(_ slot: ActionSlot) -> Bool {
            let known = slot.actionID.builtIn != nil || customActionIDs.contains(slot.actionID)
            guard known, !seen.contains(slot.actionID) else { return false }
            seen.insert(slot.actionID)
            return true
        }
        var result = DeckConfiguration(
            primary: primary.filter(keep),
            stacks: stacks.map { stack in
                ActionStack(id: stack.id, name: stack.name, slots: stack.slots.filter(keep))
            }
        )
        for action in BuiltInAction.allCases where !seen.contains(action.actionID) {
            result.primary.append(ActionSlot(action, isEnabled: false, placement: .shelfOnly))
        }
        for id in customActionIDs.sorted(by: { $0.rawValue < $1.rawValue }) where !seen.contains(id) {
            result.primary.append(ActionSlot(id, isEnabled: true, placement: .quickStrip))
        }
        return result
    }
}

extension DeckConfiguration {
    enum DefaultStackID {
        // Fixed identifiers keep default stacks stable across launches and restores.
        static let changeCase = UUID(uuidString: "6A3F1C2E-7C1B-4D2A-9E61-0C5B7A1D0001")!
        static let cleanUp = UUID(uuidString: "6A3F1C2E-7C1B-4D2A-9E61-0C5B7A1D0002")!
        static let wrap = UUID(uuidString: "6A3F1C2E-7C1B-4D2A-9E61-0C5B7A1D0003")!
        static let encode = UUID(uuidString: "6A3F1C2E-7C1B-4D2A-9E61-0C5B7A1D0004")!
        static let writing = UUID(uuidString: "6A3F1C2E-7C1B-4D2A-9E61-0C5B7A1D0005")!
    }

    static let writingStack = ActionStack(id: DefaultStackID.writing, name: "Writing", slots: [
        ActionSlot(.rewriteProfessional),
        ActionSlot(.rewriteFriendly),
        ActionSlot(.rewriteConcise),
        ActionSlot(.improveClarity),
        ActionSlot(.customInstruction),
        ActionSlot(.learnWord),
    ])

    /// Adds the Apple Intelligence actions to a deck saved before they existed, enabled,
    /// in the same places a new deck has them. Actions the deck already has are left alone.
    func addingWritingActions() -> DeckConfiguration {
        var deck = self
        if !deck.contains(.builtIn(.proofread)) {
            let index = deck.primary.firstIndex { $0.actionID == .builtIn(.checkSpelling) }.map { $0 + 1 }
                ?? deck.primary.firstIndex { $0.actionID == .builtIn(.copy) }
                ?? 0
            deck.primary.insert(ActionSlot(.proofread), at: index)
        }
        let missing = Self.writingStack.slots.filter { !deck.contains($0.actionID) }
        if !missing.isEmpty {
            if let index = deck.stacks.firstIndex(where: { $0.id == DefaultStackID.writing }) {
                deck.stacks[index].slots.append(contentsOf: missing)
            } else {
                deck.stacks.insert(ActionStack(id: DefaultStackID.writing, name: "Writing", slots: missing), at: 0)
            }
        }
        return deck
    }

    /// The deck a new user starts with. Contextual actions lead so they claim a strip slot
    /// when relevant; the everyday actions follow in a stable order.
    static let standard = DeckConfiguration(
        primary: [
            ActionSlot(.openLink),
            ActionSlot(.composeEmail),
            ActionSlot(.revealInFinder),
            ActionSlot(.calculate),
            ActionSlot(.formatJSON),
            ActionSlot(.checkSpelling),
            ActionSlot(.proofread),
            ActionSlot(.copy),
            ActionSlot(.cut),
            ActionSlot(.paste),
            ActionSlot(.pastePlainText),
            ActionSlot(.replaceWithClipboard),
            ActionSlot(.searchWeb),
            ActionSlot(.lookUp),
            ActionSlot(.openInMaps),
            ActionSlot(.share, placement: .shelfOnly),
            ActionSlot(.delete, placement: .shelfOnly),
            ActionSlot(.openAllLinks, placement: .shelfOnly),
            ActionSlot(.copyPlainText, placement: .shelfOnly),
            ActionSlot(.textStatistics, placement: .shelfOnly),
        ],
        stacks: [
            writingStack,
            ActionStack(id: DefaultStackID.changeCase, name: "Change Case", slots: [
                ActionSlot(.uppercase),
                ActionSlot(.lowercase),
                ActionSlot(.capitalizeWords),
                ActionSlot(.sentenceCase),
                ActionSlot(.titleCase),
            ]),
            ActionStack(id: DefaultStackID.cleanUp, name: "Clean Up", slots: [
                ActionSlot(.trimWhitespace),
                ActionSlot(.collapseWhitespace),
                ActionSlot(.joinLines),
                ActionSlot(.sortLines),
            ]),
            ActionStack(id: DefaultStackID.wrap, name: "Wrap", slots: [
                ActionSlot(.wrapInQuotes),
                ActionSlot(.wrapInParentheses),
                ActionSlot(.markdownInlineCode),
                ActionSlot(.markdownBold),
                ActionSlot(.markdownLink),
            ]),
            ActionStack(id: DefaultStackID.encode, name: "Encode", slots: [
                ActionSlot(.urlEncode),
                ActionSlot(.urlDecode),
                ActionSlot(.minifyJSON),
                ActionSlot(.copyShellEscaped),
            ]),
        ]
    )
}
