import Foundation
import Synchronization
import XPC

/// One issue Harper found. Offsets are UTF-16, like `NSString` and Accessibility ranges.
struct GrammarLint: Sendable, Equatable, Decodable {
    struct Suggestion: Sendable, Equatable, Decodable {
        /// "replace", "insert_after" or "remove".
        var kind: String
        var text: String
    }

    var start: Int
    var end: Int
    var kind: String
    var message: String
    var problem: String
    var suggestions: [Suggestion]

    var range: NSRange { NSRange(location: start, length: end - start) }
    /// Harper's spelling guesses are less reliable than the dictionary's, so Pluck uses
    /// Harper for grammar and leaves spelling to the dictionary and Apple Intelligence.
    var isSpelling: Bool { kind == "Spelling" }

    /// The text that replaces `problem` when the first suggestion is applied.
    var firstReplacement: String? {
        guard let suggestion = suggestions.first else { return nil }
        switch suggestion.kind {
        case "replace": return suggestion.text
        case "insert_after": return problem + suggestion.text
        case "remove": return ""
        default: return nil
        }
    }
}

/// English variants Harper knows. Other languages aren't checked.
enum GrammarDialect: UInt32, Sendable {
    case american = 1
    case canadian = 2
    case australian = 3
    case british = 4
    case indian = 5

    /// The dialect for a spelling language code such as "en", "en_GB" or "en-AU".
    init?(language: String) {
        let parts = language.replacingOccurrences(of: "-", with: "_").split(separator: "_").map { $0.uppercased() }
        guard parts.first == "EN" else { return nil }
        switch parts.dropFirst().first {
        case "GB", "UK", "IE", "NZ": self = .british
        case "AU": self = .australian
        case "CA": self = .canadian
        case "IN": self = .indian
        default: self = .american
        }
    }
}

/// Message sent to the grammar helper (PluckGrammar/main.swift has the same shape).
struct GrammarRequest: Codable, Sendable {
    var text: String
    var dialect: UInt32
}

struct GrammarReply: Codable, Sendable {
    var json: String
}

/// Harper (https://github.com/automattic/harper, Apache 2.0): a fast, offline grammar
/// checker built from Vendor/HarperFFI. It runs in Pluck's own XPC helper
/// (Contents/XPCServices/PluckGrammar.xpc), which launches on the first check and exits
/// after a few idle minutes, so Harper's ~120 MB of dictionaries are only resident while
/// someone is writing. Text goes to the helper over a private connection, is checked in
/// memory and never leaves the Mac.
final class GrammarChecker: Sendable {
    static let shared = GrammarChecker()
    /// Longer text isn't checked.
    static let maximumLength = 20_000
    static let serviceName = "com.macloving.pluck.grammar"

    private let session = Mutex<XPCSession?>(nil)

    func lints(in text: String, dialect: GrammarDialect) async -> [GrammarLint] {
        guard !text.isEmpty, text.utf16.count <= Self.maximumLength else { return [] }
        let request = GrammarRequest(text: text, dialect: dialect.rawValue)
        // The helper may have exited while idle; one retry relaunches it.
        for attempt in 0..<2 {
            do {
                let reply = try await send(request)
                return (try? JSONDecoder().decode([GrammarLint].self, from: Data(reply.json.utf8))) ?? []
            } catch is CancellationError {
                return []
            } catch is TimedOut {
                // A stuck helper isn't retried; the next check starts a fresh connection.
                resetSession()
                return []
            } catch {
                if attempt == 0 { resetSession() }
            }
        }
        return []
    }

    /// How long a check may take before Pluck stops waiting for the helper.
    static let timeout: Duration = .seconds(5)

    private struct TimedOut: Error {}

    /// Sends one request. Gives up after `timeout`, and as soon as the caller is cancelled
    /// (the selection changed), instead of waiting for the helper.
    private func send(_ request: GrammarRequest) async throws -> GrammarReply {
        try Task.checkCancellation()
        let session = try currentSession()
        let pending = PendingReply()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending.store(continuation)
                let timer = Task {
                    try? await Task.sleep(for: Self.timeout)
                    pending.finish(.failure(TimedOut()))
                }
                do {
                    try session.send(request) { (result: Result<GrammarReply, any Error>) in
                        timer.cancel()
                        pending.finish(result)
                    }
                } catch {
                    timer.cancel()
                    pending.finish(.failure(error))
                }
            }
        } onCancel: {
            pending.finish(.failure(CancellationError()))
        }
    }

    private func currentSession() throws -> XPCSession {
        try session.withLock { session in
            if let session { return session }
            let created = try XPCSession(xpcService: Self.serviceName)
            session = created
            return created
        }
    }

    private func resetSession() {
        session.withLock { session in
            session?.cancel(reason: "Reconnecting")
            session = nil
        }
    }

    /// Grammar issues (not spelling) that come with a fix.
    func grammarIssues(in text: String, dialect: GrammarDialect) async -> [GrammarLint] {
        await lints(in: text, dialect: dialect).filter { !$0.isSpelling && $0.firstReplacement != nil }
    }

    /// Applies the first suggestion of each non-overlapping lint, last first so earlier
    /// offsets stay valid.
    static func applying(_ lints: [GrammarLint], to text: String) -> String {
        let result = NSMutableString(string: text)
        var lowerBound = Int.max
        for lint in lints.sorted(by: { $0.start > $1.start }) {
            guard lint.end <= lowerBound, lint.end <= result.length, let replacement = lint.firstReplacement else { continue }
            result.replaceCharacters(in: lint.range, with: replacement)
            lowerBound = lint.start
        }
        return result as String
    }
}

/// A reply continuation that is resumed exactly once, by whichever comes first: the
/// reply, the timeout or cancellation.
private final class PendingReply: Sendable {
    private let state = Mutex<(continuation: CheckedContinuation<GrammarReply, any Error>?, early: Result<GrammarReply, any Error>?)>((nil, nil))

    func store(_ continuation: CheckedContinuation<GrammarReply, any Error>) {
        let early = state.withLock { state -> Result<GrammarReply, any Error>? in
            if let early = state.early { return early }
            state.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func finish(_ result: Result<GrammarReply, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<GrammarReply, any Error>? in
            if let continuation = state.continuation {
                state.continuation = nil
                state.early = result
                return continuation
            }
            if state.early == nil { state.early = result }
            return nil
        }
        continuation?.resume(with: result)
    }
}
