import Foundation
import HarperFFI
import XPC

// Pluck's grammar helper. Harper keeps about 120 MB of dictionaries in memory once it
// has run, and cannot release them, so it runs here instead of in Pluck: launchd starts
// this process on the first check and it exits after a few idle minutes, returning the
// memory. Pluck relaunches it on demand. Text is checked in memory and never logged.

/// Same shapes as `GrammarRequest` / `GrammarReply` in Pluck's GrammarChecker.swift.
struct GrammarRequest: Codable {
    var text: String
    var dialect: UInt32
}

struct GrammarReply: Codable {
    /// Harper's lints as JSON, decoded by Pluck.
    var json: String
}

/// How long the helper stays alive after its last check.
let idleLifetime = 180
let queue = DispatchQueue(label: "com.macloving.pluck.grammar", qos: .userInitiated)

/// Ends the helper once it has been idle. A nonisolated function, not a closure written in
/// this file's top-level code: such a closure is main-actor isolated, and Swift 6 traps
/// (SIGTRAP) when it then runs on `queue`, which crashed the helper on every idle exit.
@Sendable func exitWhenIdle() {
    exit(0)
}

/// One-shot timer, pushed back by every check. It fires on `queue`, so no check is in
/// progress when it does. A small explicit leeway keeps the exit close to the deadline.
let idleTimer: DispatchSourceTimer = {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.setEventHandler(handler: exitWhenIdle)
    timer.schedule(deadline: .now() + .seconds(idleLifetime), leeway: .seconds(5))
    timer.activate()
    return timer
}()

@Sendable func lint(_ request: GrammarRequest) -> GrammarReply {
    defer { idleTimer.schedule(deadline: .now() + .seconds(idleLifetime), leeway: .seconds(5)) }
    guard let pointer = request.text.withCString({ harper_lint_json($0, request.dialect) }) else {
        return GrammarReply(json: "[]")
    }
    defer { harper_free_string(pointer) }
    return GrammarReply(json: String(cString: pointer))
}

do {
    let listener = try XPCListener(service: "com.macloving.pluck.grammar", targetQueue: queue) { request in
        request.accept { (message: GrammarRequest) -> (any Encodable)? in lint(message) }
    }
    withExtendedLifetime((listener, idleTimer)) {
        dispatchMain()
    }
} catch {
    exit(1)
}
