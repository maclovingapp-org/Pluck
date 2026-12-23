import Foundation

/// A text view inside Pluck (the onboarding practice field) that actions can edit
/// directly instead of going through Accessibility.
@MainActor
protocol LocalTextTarget: AnyObject {
    var currentSelection: (range: SelectionRange, text: String)? { get }
    func replaceSelection(range: SelectionRange, with replacement: String) -> Bool
}

@MainActor
final class LocalTextTargetRegistry {
    private var targets: [LocalTextTargetID: WeakTarget] = [:]

    private struct WeakTarget {
        weak var target: (any LocalTextTarget)?
    }

    func register(_ target: any LocalTextTarget, id: LocalTextTargetID) {
        targets[id] = WeakTarget(target: target)
    }

    func unregister(_ id: LocalTextTargetID) {
        targets[id] = nil
    }

    func target(for id: LocalTextTargetID) -> (any LocalTextTarget)? {
        targets[id]?.target
    }
}
