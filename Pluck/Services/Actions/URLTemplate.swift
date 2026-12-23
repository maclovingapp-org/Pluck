import Foundation

/// A user-configured URL containing an optional `{selection}` placeholder.
struct URLTemplate: Sendable, Equatable {
    static let placeholder = "{selection}"
    static let maximumSelectionLength = 2_000

    enum ValidationError: Error, Equatable, CustomStringConvertible {
        case empty
        case missingPlaceholder
        case invalidURL
        case disallowedScheme
        case placeholderInScheme

        var description: String {
            switch self {
            case .empty: "Enter a URL."
            case .missingPlaceholder: "Include {selection} where the selected text should go."
            case .invalidURL: "This isn’t a valid URL."
            case .disallowedScheme: "Only http, https, mailto, maps and dict links are allowed."
            case .placeholderInScheme: "{selection} can’t be part of the scheme or host."
            }
        }
    }

    let rawValue: String

    init(_ rawValue: String) {
        self.rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var containsPlaceholder: Bool { rawValue.contains(Self.placeholder) }

    /// Validates structure using a harmless sample value in place of the placeholder.
    func validate(requiresPlaceholder: Bool) -> ValidationError? {
        guard !rawValue.isEmpty else { return .empty }
        if requiresPlaceholder, !containsPlaceholder { return .missingPlaceholder }
        // A mailto template usually puts the selection in the address, so its sample must
        // be a valid address.
        let sampleValue = rawValue.lowercased().hasPrefix("mailto:") ? "sample@example.com" : "sample"
        guard let sample = URL(string: rawValue.replacingOccurrences(of: Self.placeholder, with: sampleValue)),
              let scheme = sample.scheme?.lowercased() else {
            return .invalidURL
        }
        guard URLSafetyPolicy.templateSchemes.contains(scheme) else { return .disallowedScheme }
        // The placeholder must not be able to change where the request goes.
        if let range = rawValue.range(of: Self.placeholder) {
            let before = rawValue[..<range.lowerBound]
            if !before.contains(":") { return .placeholderInScheme }
            if URLSafetyPolicy.webSchemes.contains(scheme) {
                let afterScheme = before.drop { $0 != ":" }.dropFirst(3)
                if !afterScheme.contains("/"), !afterScheme.contains("?"), !afterScheme.contains("#") {
                    return .placeholderInScheme
                }
            }
        }
        guard URLSafetyPolicy.isAllowed(sample, for: .template) else { return .invalidURL }
        return nil
    }

    /// Builds a URL for the selection. Returns `nil` if the result is unsafe.
    func url(for selection: String) -> URL? {
        guard validate(requiresPlaceholder: false) == nil else { return nil }
        let limited = String(selection.prefix(Self.maximumSelectionLength))
        let encoded = limited.addingPercentEncoding(withAllowedCharacters: TextTransformer.unreservedCharacters) ?? ""
        let expanded = rawValue.replacingOccurrences(of: Self.placeholder, with: encoded)
        guard let url = URL(string: expanded), URLSafetyPolicy.isAllowed(url, for: .template) else { return nil }
        return url
    }
}
