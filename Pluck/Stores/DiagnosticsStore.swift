import Foundation
import Observation

/// Local, redacted diagnostics: permission changes, timing, error categories and
/// per-app compatibility observations. Never contains selected text or clipboard data.
@MainActor
@Observable
final class DiagnosticsStore {
    static let maximumEvents = 400
    static let maximumLatencySamples = 200

    private(set) var events: [DiagnosticEvent] = []
    /// Best compatibility level observed per bundle identifier during this session.
    private(set) var compatibility: [String: CompatibilityLevel] = [:]
    private(set) var presentationLatencies: [Double] = []

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder.diagnostics.decode([DiagnosticEvent].self, from: data) {
            events = Array(stored.suffix(Self.maximumEvents))
        }
    }

    func record(_ kind: DiagnosticEvent.Kind, bundleIdentifier: String? = nil, duration: Duration? = nil, _ detail: String) {
        let milliseconds = duration.map { Double($0.components.seconds) * 1_000 + Double($0.components.attoseconds) / 1e15 }
        events.append(DiagnosticEvent(kind: kind, bundleIdentifier: bundleIdentifier, durationMilliseconds: milliseconds, detail: detail))
        if events.count > Self.maximumEvents {
            events.removeFirst(events.count - Self.maximumEvents)
        }
        scheduleSave()
    }

    func recordPresentationLatency(_ duration: Duration, bundleIdentifier: String?) {
        let milliseconds = Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
        presentationLatencies.append(milliseconds)
        if presentationLatencies.count > Self.maximumLatencySamples {
            presentationLatencies.removeFirst()
        }
        record(.selectionPresented, bundleIdentifier: bundleIdentifier, duration: duration, "Quick Strip presented")
    }

    func observeCompatibility(_ level: CompatibilityLevel, bundleIdentifier: String) {
        let rank: [CompatibilityLevel: Int] = [.unsupported: 0, .manualOnly: 1, .partial: 2, .full: 3]
        if let existing = compatibility[bundleIdentifier], rank[existing, default: 0] >= rank[level, default: 0] {
            return
        }
        compatibility[bundleIdentifier] = level
        record(.compatibility, bundleIdentifier: bundleIdentifier, "Observed \(level.rawValue)")
    }

    struct LatencySummary: Equatable {
        var samples: Int
        var median: Double
        var p95: Double
    }

    var latencySummary: LatencySummary? {
        guard !presentationLatencies.isEmpty else { return nil }
        let sorted = presentationLatencies.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        return LatencySummary(samples: sorted.count, median: median, p95: p95)
    }

    func reset() {
        events.removeAll()
        compatibility.removeAll()
        presentationLatencies.removeAll()
        saveTask?.cancel()
        saveTask = nil
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// JSON suitable for sharing. Every free-form field was redacted when recorded.
    func exportData() throws -> Data {
        struct Export: Encodable {
            var generatedAt: Date
            var app: String
            var system: String
            var events: [DiagnosticEvent]
            var compatibility: [String: String]
            var presentationLatencyMilliseconds: [String: Double]?
            var note: String
        }
        let summary = latencySummary.map { ["median": $0.median, "p95": $0.p95, "samples": Double($0.samples)] }
        let export = Export(
            generatedAt: Date(),
            app: RuntimeEnvironment.versionString,
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            events: events,
            compatibility: compatibility.mapValues(\.rawValue),
            presentationLatencyMilliseconds: summary,
            note: "Redacted by Pluck. Contains no selected text, clipboard data, URLs, file paths, email addresses or window titles."
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(export)
    }

    /// Events arrive with every selection, so the log is written at most every 30 seconds,
    /// off the main thread, and once more when Pluck quits.
    private func scheduleSave() {
        guard fileURL != nil, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self, let fileURL else { return }
            saveTask = nil
            let events = events
            await Task.detached(priority: .utility) { Self.write(events, to: fileURL) }.value
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let fileURL else { return }
        Self.write(events, to: fileURL)
    }

    nonisolated private static func write(_ events: [DiagnosticEvent], to fileURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(events) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic])
    }
}

extension JSONDecoder {
    static var diagnostics: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
