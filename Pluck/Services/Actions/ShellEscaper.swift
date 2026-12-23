import Foundation

/// Quotes text for POSIX shells. Pluck only produces the quoted string; it never runs it.
enum ShellEscaper {
    private static let safeCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")

    static func escape(_ text: String) -> String {
        if !text.isEmpty, text.allSatisfy({ safeCharacters.contains($0) }) {
            return text
        }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
