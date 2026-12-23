import Foundation

/// Finds safe web links in text.
enum LinkDetector {
    static let maximumScanLength = 20_000

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Every safe http(s) link in the text, in order, without duplicates.
    static func webLinks(in text: String) -> [URL] {
        guard !text.isEmpty, text.utf16.count <= maximumScanLength, let detector else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var found: [(range: NSRange, url: URL)] = []
        for match in detector.matches(in: text, options: [], range: range) {
            guard var url = match.url else { continue }
            if url.scheme == nil, let upgraded = URL(string: "https://" + url.absoluteString) {
                url = upgraded
            }
            let original = (text as NSString).substring(with: match.range)
            let written = original.lowercased()
            if !written.contains("://") {
                let host = original.prefix { !"/?#:".contains($0) }
                let topLevel = host.split(separator: ".").last.map { $0.lowercased() } ?? ""
                if BareDomainDetector.looksLikeFileName(host: String(host), topLevelDomain: topLevel) { continue }
                if host.count == original.count,
                   BareDomainDetector.looksLikeCode(host: String(host), topLevelDomain: topLevel) { continue }
            }
            // The detector turns a bare “example.com” into http://; open such links securely.
            if url.scheme == "http", !written.hasPrefix("http:"),
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.scheme = "https"
                url = components.url ?? url
            }
            found.append((match.range, url))
        }
        // The system detector only knows a fixed set of top-level domains, so bare names
        // such as formkit.app or claude.ai need a second pass.
        let detected = found.map(\.range)
        for (bareRange, url) in BareDomainDetector.links(in: text, range: range)
        where !detected.contains(where: { NSIntersectionRange($0, bareRange).length > 0 }) {
            found.append((bareRange, url))
        }
        found.sort { $0.range.location < $1.range.location }

        var seen = Set<String>()
        var links: [URL] = []
        // Data detectors report bare email addresses as mailto links; those are not web links.
        for (_, url) in found where URLSafetyPolicy.isAllowed(url, for: .detectedLink) {
            if seen.insert(url.absoluteString).inserted {
                links.append(url)
            }
        }
        return links
    }

    /// The URL when the whole trimmed selection is a single web link.
    static func standaloneWebLink(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace) else { return nil }
        let links = webLinks(in: trimmed)
        guard links.count == 1 else { return nil }
        return links.first
    }
}

/// Finds scheme-less domains (`formkit.app`, `docs.bun.sh/install`) whose top-level domain
/// is a real one from the IANA root zone.
enum BareDomainDetector {
    private static let pattern = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}@._\-/:\\])((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}))(?![\p{L}\p{N}\-_@])(?::\d{1,5})?(?:[/?#][^\s<>"'`{}|\\^\[\]]*)?"#,
        options: [.caseInsensitive]
    )

    /// Real top-level domains that are far more often file extensions (README.md, main.rs,
    /// Package.swift). Written with a scheme or `www.` these still become links.
    static let fileExtensionDomains: Set<String> = ["md", "rs", "sh", "py", "pl", "ps", "swift", "java", "zip", "mov"]

    /// Top-level domains that are also macOS bundle extensions (Safari.app). A bare name
    /// with one of these counts as a domain only when written in lowercase.
    static let bundleExtensionDomains: Set<String> = ["app"]

    /// Real top-level domains that are common property names in code (user.name, item.id,
    /// route.map). A bare two-part name ending in one of these is read as code unless it
    /// has `www.`, a path or a scheme.
    static let codeMemberDomains: Set<String> = [
        "name", "id", "map", "data", "type", "link", "list", "style", "page", "date", "email", "phone",
    ]

    static func links(in text: String, range: NSRange) -> [(NSRange, URL)] {
        guard let pattern else { return [] }
        let string = text as NSString
        var results: [(NSRange, URL)] = []
        for match in pattern.matches(in: text, options: [], range: range) {
            let host = string.substring(with: match.range(at: 1))
            let topLevel = string.substring(with: match.range(at: 2)).lowercased()
            let hasPath = match.range.length > match.range(at: 1).length
            guard isLinkDomain(host: host, topLevelDomain: topLevel, hasPath: hasPath) else { continue }
            var candidate = string.substring(with: match.range)
            var matchRange = match.range
            // Sentence punctuation after a path belongs to the prose, not the link.
            while let last = candidate.last, ".,;:!?".contains(last) {
                candidate.removeLast()
                matchRange.length -= 1
            }
            if candidate.hasSuffix(")"), !candidate.contains("(") {
                candidate.removeLast()
                matchRange.length -= 1
            }
            guard let url = URL(string: "https://" + candidate) else { continue }
            results.append((matchRange, url))
        }
        return results
    }

    static func isLinkDomain(host: String, topLevelDomain: String, hasPath: Bool = false) -> Bool {
        TopLevelDomains.all.contains(topLevelDomain)
            && !looksLikeFileName(host: host, topLevelDomain: topLevelDomain)
            && (hasPath || !looksLikeCode(host: host, topLevelDomain: topLevelDomain))
    }

    /// Names such as Hello.World, user.name or item.id that are code or a missing space
    /// after a full stop rather than a website.
    static func looksLikeCode(host: String, topLevelDomain: String) -> Bool {
        let labels = host.split(separator: ".")
        guard let last = labels.last else { return false }
        // Websites are written with a lowercase ending (example.com, Apple.com); a
        // capitalized one is a sentence that lost its space ("Hello.World").
        if last.contains(where: \.isUppercase), last != last.uppercased() { return true }
        guard labels.count == 2, !host.lowercased().hasPrefix("www.") else { return false }
        return codeMemberDomains.contains(topLevelDomain)
    }

    /// Scheme-less names such as README.md or Safari.app that are better read as files.
    static func looksLikeFileName(host: String, topLevelDomain: String) -> Bool {
        if fileExtensionDomains.contains(topLevelDomain), !host.lowercased().hasPrefix("www.") { return true }
        return bundleExtensionDomains.contains(topLevelDomain) && host != host.lowercased()
    }
}

/// Recognizes a single email address.
enum EmailDetector {
    private static let pattern = try? NSRegularExpression(
        pattern: #"^[A-Z0-9._%+\-]+@(?:[A-Z0-9](?:[A-Z0-9\-]{0,61}[A-Z0-9])?\.)+[A-Z]{2,63}$"#,
        options: [.caseInsensitive]
    )

    static func isEmailAddress(_ text: String) -> Bool {
        guard text.utf16.count <= 254, let pattern else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return pattern.firstMatch(in: text, options: [], range: range) != nil
    }

    /// The address when the trimmed selection is exactly one email (optionally `mailto:`).
    static func standaloneAddress(in text: String) -> String? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("mailto:") {
            trimmed = String(trimmed.dropFirst("mailto:".count))
        }
        trimmed = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        return isEmailAddress(trimmed) ? trimmed : nil
    }
}

/// Recognizes a path to an existing local file or folder.
enum FilePathDetector {
    static let maximumLength = 1_024

    /// Resolves `/absolute`, `~/home-relative` and `file://` forms. Existence is checked
    /// through the injected closure so tests never touch the real file system.
    static func existingPath(
        in text: String,
        homeDirectory: String = NSHomeDirectory(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, candidate.utf16.count <= maximumLength, !candidate.contains("\n") else { return nil }
        // Paths are frequently quoted when copied from a terminal.
        if candidate.count >= 2, let first = candidate.first, let last = candidate.last,
           (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            candidate = String(candidate.dropFirst().dropLast())
        }
        if candidate.lowercased().hasPrefix("file://") {
            guard let url = URL(string: candidate), url.isFileURL else { return nil }
            candidate = url.path(percentEncoded: false)
        } else if candidate == "~" || candidate.hasPrefix("~/") {
            candidate = homeDirectory + candidate.dropFirst()
        } else if candidate.contains("\\ ") {
            // Shell-escaped spaces.
            candidate = candidate.replacingOccurrences(of: "\\ ", with: " ")
        }
        guard candidate.hasPrefix("/"), !candidate.contains("\0") else { return nil }
        let normalized = (candidate as NSString).standardizingPath
        return fileExists(normalized) ? normalized : nil
    }
}

/// Recognizes text that plausibly is a postal address.
enum AddressDetector {
    static let maximumLength = 300

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)

    static func isPlausibleAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.utf16.count <= maximumLength, let detector else { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = detector.firstMatch(in: trimmed, options: [], range: range) else { return false }
        // The address must cover most of the selection, not be a fragment inside prose.
        return Double(match.range.length) >= Double(range.length) * 0.7
    }
}
