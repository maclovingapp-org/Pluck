import Foundation

/// An application that never shows the Quick Strip.
struct ExcludedApplication: Sendable, Codable, Hashable, Identifiable {
    var bundleIdentifier: String
    var displayName: String

    var id: String { bundleIdentifier }
}

/// A per-application Action Deck override.
struct AppProfile: Sendable, Codable, Hashable, Identifiable {
    var id: UUID
    var bundleIdentifier: String
    var displayName: String
    var deck: DeckConfiguration
    var isEnabled: Bool

    init(id: UUID = UUID(), bundleIdentifier: String, displayName: String, deck: DeckConfiguration, isEnabled: Bool = true) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.deck = deck
        self.isEnabled = isEnabled
    }
}

/// Hides the strip when the focused window's title matches a wildcard pattern.
struct WindowTitleRule: Sendable, Codable, Hashable, Identifiable {
    var id: UUID
    var pattern: String
    /// `nil` applies the rule to every application.
    var bundleIdentifier: String?
    var applicationName: String?
    var isEnabled: Bool

    init(id: UUID = UUID(), pattern: String, bundleIdentifier: String? = nil, applicationName: String? = nil, isEnabled: Bool = true) {
        self.id = id
        self.pattern = pattern
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.isEnabled = isEnabled
    }
}

/// A website where the Quick Strip never appears. Stored as a normalized domain;
/// the domain also covers its subdomains.
struct ExcludedWebsite: Sendable, Codable, Hashable, Identifiable {
    var id: UUID
    var domain: String
    var isEnabled: Bool

    init(id: UUID = UUID(), domain: String, isEnabled: Bool = true) {
        self.id = id
        self.domain = domain
        self.isEnabled = isEnabled
    }
}

/// Parses user input into a domain and matches page hosts against it.
enum WebsiteDomain {
    /// Accepts “example.com”, “https://www.example.com/path”, “*.example.com” or
    /// “sub.example.com:8080”. Returns the lowercased host without “www.”, or `nil`.
    static func normalize(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if let slash = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { text = String(text[..<slash]) }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        if let colon = text.lastIndex(of: ":"), !text.hasPrefix("[") { text = String(text[..<colon]) }
        while text.hasPrefix("*.") { text.removeFirst(2) }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        while text.hasSuffix(".") { text.removeLast() }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              text == "localhost" || text.contains("."), !text.hasPrefix("."), !text.contains("..") else { return nil }
        return text
    }

    /// True when `host` is the domain itself or one of its subdomains.
    static func host(_ host: String, matches domain: String) -> Bool {
        let host = host.lowercased()
        return host == domain || host.hasSuffix("." + domain)
    }

    /// The host of an http(s) page address, or `nil` for anything else.
    static func pageHost(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host.lowercased()
    }
}
