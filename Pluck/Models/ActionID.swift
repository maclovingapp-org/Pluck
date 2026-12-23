import Foundation

/// Stable identifier for any action, persisted in configuration files.
/// Built-in actions use `builtin.<name>`; user-created actions use `custom.<uuid>`.
struct ActionID: Hashable, Sendable, RawRepresentable, Codable, Identifiable, CustomStringConvertible {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    static func builtIn(_ action: BuiltInAction) -> ActionID {
        ActionID(rawValue: "builtin.\(action.rawValue)")
    }

    static func custom(_ id: UUID) -> ActionID {
        ActionID(rawValue: "custom.\(id.uuidString.lowercased())")
    }

    var id: String { rawValue }
    var description: String { rawValue }

    var builtIn: BuiltInAction? {
        guard rawValue.hasPrefix("builtin.") else { return nil }
        return BuiltInAction(rawValue: String(rawValue.dropFirst("builtin.".count)))
    }

    var customID: UUID? {
        guard rawValue.hasPrefix("custom.") else { return nil }
        return UUID(uuidString: String(rawValue.dropFirst("custom.".count)))
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        rawValue = try container.decode(String.self)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
