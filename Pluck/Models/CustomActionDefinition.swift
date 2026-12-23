import Foundation

/// A user-created, data-only action. No arbitrary code is ever executed.
struct CustomActionDefinition: Sendable, Codable, Hashable, Identifiable {
    enum Kind: Sendable, Codable, Hashable {
        /// Opens a search URL built from a validated template containing `{selection}`.
        case webSearch(template: String)
        /// Opens a validated URL template. `{selection}` is optional.
        case openURL(template: String)
        /// Surrounds the selection with literal text.
        case wrap(prefix: String, suffix: String)
        /// Applies built-in transformations in order.
        case transform([TextTransform])
        /// Passes the selection to an installed Apple Shortcut.
        case shortcut(name: String)
    }

    var id: UUID
    var name: String
    var symbol: String
    var kind: Kind
    /// Shortcut actions ask before the text leaves Pluck unless the user turns this off.
    var confirmsBeforeSending: Bool

    init(id: UUID = UUID(), name: String, symbol: String, kind: Kind, confirmsBeforeSending: Bool = true) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.kind = kind
        self.confirmsBeforeSending = confirmsBeforeSending
    }

    var actionID: ActionID { .custom(id) }

    var kindTitle: String {
        switch kind {
        case .webSearch: "Web Search"
        case .openURL: "Open URL"
        case .wrap: "Wrap Text"
        case .transform: "Transform Text"
        case .shortcut: "Run Shortcut"
        }
    }

    var requiresEditableSelection: Bool {
        switch kind {
        case .wrap, .transform: true
        case .webSearch, .openURL, .shortcut: false
        }
    }

    var leavesDevice: Bool {
        switch kind {
        case .webSearch, .openURL, .shortcut: true
        case .wrap, .transform: false
        }
    }

    var summary: String {
        switch kind {
        case .webSearch: "Searches the web with your template."
        case .openURL: "Opens a URL built from your template."
        case .wrap: "Surrounds the selection with your text."
        case .transform(let steps):
            steps.isEmpty ? "Applies no transformations yet." : steps.map(\.title).joined(separator: " → ")
        case .shortcut(let name):
            name.isEmpty ? "Choose a Shortcut to receive the selection." : "Sends the selection to “\(name)”."
        }
    }

    static func template(for kind: Kind) -> CustomActionDefinition {
        switch kind {
        case .webSearch:
            CustomActionDefinition(name: "Search Wikipedia", symbol: "globe",
                                   kind: .webSearch(template: "https://en.wikipedia.org/w/index.php?search={selection}"))
        case .openURL:
            CustomActionDefinition(name: "Open URL", symbol: "arrow.up.forward.app",
                                   kind: .openURL(template: "https://example.com/{selection}"))
        case .wrap:
            CustomActionDefinition(name: "Wrap in Brackets", symbol: "text.append", kind: .wrap(prefix: "[", suffix: "]"))
        case .transform:
            CustomActionDefinition(name: "Tidy Lines", symbol: "wand.and.stars",
                                   kind: .transform([.trimWhitespace, .removeBlankLines, .sortLines]))
        case .shortcut:
            CustomActionDefinition(name: "Run Shortcut", symbol: "square.on.square.dashed", kind: .shortcut(name: ""))
        }
    }
}
