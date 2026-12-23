import Foundation

/// Issues monotonically increasing generation numbers and answers whether a piece of
/// asynchronous work still belongs to the current selection.
struct SelectionGenerationGate: Sendable {
    private(set) var current: UInt64 = 0

    /// Starts a new generation, implicitly invalidating all earlier ones.
    mutating func advance() -> UInt64 {
        current &+= 1
        return current
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        generation == current
    }
}
