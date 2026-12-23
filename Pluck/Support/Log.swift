import OSLog

/// Central loggers. Selection contents, clipboard payloads, URLs, paths and window titles
/// must never be interpolated into these messages. Log only identifiers, counts and timings.
enum Log {
    static let subsystem = "com.macloving.pluck"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let selection = Logger(subsystem: subsystem, category: "selection")
    static let actions = Logger(subsystem: subsystem, category: "actions")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let panel = Logger(subsystem: subsystem, category: "panel")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
    static let pasteboard = Logger(subsystem: subsystem, category: "pasteboard")
}
