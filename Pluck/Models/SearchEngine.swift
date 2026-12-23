import Foundation

/// Search providers offered for the built-in Search Web action.
enum SearchEngine: String, Sendable, Codable, CaseIterable, Identifiable {
    case duckDuckGo
    case google
    case bing
    case ecosia
    case kagi
    case startpage
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        case .kagi: "Kagi"
        case .startpage: "Startpage"
        case .custom: "Custom…"
        }
    }

    /// URL template with a `{selection}` placeholder. `nil` for `.custom`.
    var template: String? {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q={selection}"
        case .google: "https://www.google.com/search?q={selection}"
        case .bing: "https://www.bing.com/search?q={selection}"
        case .ecosia: "https://www.ecosia.org/search?q={selection}"
        case .kagi: "https://kagi.com/search?q={selection}"
        case .startpage: "https://www.startpage.com/do/search?q={selection}"
        case .custom: nil
        }
    }
}
