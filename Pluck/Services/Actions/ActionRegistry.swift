import Foundation

/// Presentation and behaviour metadata for one action, built-in or user-created.
struct ActionDescriptor: Sendable, Equatable, Identifiable {
    enum Kind: Sendable, Equatable {
        case builtIn(BuiltInAction)
        case custom(CustomActionDefinition)
    }

    var id: ActionID
    var title: String
    var symbol: String
    var summary: String
    var availabilityNote: String
    var kind: Kind
    var leavesDevice: Bool
    var isDestructive: Bool

    var isCustom: Bool {
        if case .custom = kind { return true }
        return false
    }

    var accessibilityHint: String {
        leavesDevice ? summary + " Sends the text outside Pluck." : summary
    }
}

/// Owns the definitions of every known action.
struct ActionRegistry: Sendable {
    let customActions: [CustomActionDefinition]

    init(customActions: [CustomActionDefinition] = []) {
        self.customActions = customActions
    }

    func descriptor(for id: ActionID) -> ActionDescriptor? {
        if let builtIn = id.builtIn {
            return Self.descriptor(for: builtIn)
        }
        if let uuid = id.customID, let custom = customActions.first(where: { $0.id == uuid }) {
            return Self.descriptor(for: custom)
        }
        return nil
    }

    var allDescriptors: [ActionDescriptor] {
        BuiltInAction.allCases.map(Self.descriptor(for:)) + customActions.map(Self.descriptor(for:))
    }

    static func descriptor(for action: BuiltInAction) -> ActionDescriptor {
        ActionDescriptor(
            id: action.actionID,
            title: action.title,
            symbol: action.symbol,
            summary: action.summary,
            availabilityNote: action.availabilityNote,
            kind: .builtIn(action),
            leavesDevice: action.leavesDevice,
            isDestructive: action.isDestructive
        )
    }

    static func descriptor(for custom: CustomActionDefinition) -> ActionDescriptor {
        let note = custom.requiresEditableSelection ? "Editable selections." : "Any selection."
        return ActionDescriptor(
            id: custom.actionID,
            title: custom.name.isEmpty ? "Untitled Action" : custom.name,
            symbol: custom.symbol,
            summary: custom.summary,
            availabilityNote: note,
            kind: .custom(custom),
            leavesDevice: custom.leavesDevice,
            isDestructive: false
        )
    }
}
