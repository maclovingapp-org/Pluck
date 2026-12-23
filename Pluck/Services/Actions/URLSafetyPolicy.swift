import Foundation

/// Decides which URLs Pluck may hand to the system. Anything not explicitly allowed is
/// rejected: `javascript:`, `data:`, `file:`, custom app schemes, embedded credentials,
/// control characters and oversized URLs never leave Pluck.
enum URLSafetyPolicy {
    enum Purpose: Sendable {
        /// Links detected in selected text.
        case detectedLink
        /// URLs produced from user-configured templates.
        case template
    }

    static let maximumURLLength = 4_096

    static let webSchemes: Set<String> = ["http", "https"]
    /// Additional schemes a user template may target. Each opens a first-party Apple app.
    static let templateSchemes: Set<String> = ["http", "https", "mailto", "maps", "dict"]

    static func isAllowed(_ url: URL, for purpose: Purpose) -> Bool {
        let absolute = url.absoluteString
        guard absolute.utf16.count <= maximumURLLength else { return false }
        guard !absolute.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == " " }) else {
            return false
        }
        guard let scheme = url.scheme?.lowercased() else { return false }
        let allowed = purpose == .detectedLink ? webSchemes : templateSchemes
        guard allowed.contains(scheme) else { return false }

        if webSchemes.contains(scheme) {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let host = components.host, !host.isEmpty else { return false }
            // Credentials in URLs are a classic spoofing vector (https://bank.com@evil.test).
            if components.user != nil || components.password != nil { return false }
            guard isPlausibleHost(host) else { return false }
        }
        if scheme == "mailto" {
            let address = String(absolute.dropFirst("mailto:".count)).components(separatedBy: "?").first ?? ""
            guard EmailDetector.isEmailAddress(address.removingPercentEncoding ?? address) else { return false }
        }
        return true
    }

    private static func isPlausibleHost(_ host: String) -> Bool {
        if host == "localhost" { return true }
        // IPv6 literal.
        if host.hasPrefix("[") || host.contains(":") { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 }) else { return false }
        let allowedScalars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return labels.allSatisfy { label in
            label.unicodeScalars.allSatisfy { allowedScalars.contains($0) } && !label.hasPrefix("-") && !label.hasSuffix("-")
        }
    }
}
