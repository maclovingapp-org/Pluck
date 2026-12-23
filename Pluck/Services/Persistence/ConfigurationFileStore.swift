import Foundation

/// Reads and writes the configuration file atomically, keeping the previous good copy
/// as a backup and quarantining unreadable files instead of silently discarding them.
struct ConfigurationFileStore: Sendable {
    enum LoadResult: Sendable, Equatable {
        case loaded(PluckConfiguration)
        case migrated(PluckConfiguration, fromVersion: Int)
        case recoveredFromBackup(PluckConfiguration)
        case defaults(firstLaunch: Bool)

        var configuration: PluckConfiguration {
            switch self {
            case .loaded(let configuration), .migrated(let configuration, _), .recoveredFromBackup(let configuration):
                configuration
            case .defaults:
                .default
            }
        }
    }

    let directory: URL

    var fileURL: URL { directory.appending(path: "Configuration.json") }
    var backupURL: URL { directory.appending(path: "Configuration.backup.json") }

    func load() -> LoadResult {
        let manager = FileManager.default
        guard manager.fileExists(atPath: fileURL.path) else {
            if let backup = decode(at: backupURL) {
                return .recoveredFromBackup(backup.configuration)
            }
            return .defaults(firstLaunch: true)
        }
        if let primary = decode(at: fileURL) {
            if let version = primary.migratedFrom {
                return .migrated(primary.configuration, fromVersion: version)
            }
            return .loaded(primary.configuration)
        }
        // Written by a newer Pluck (after a downgrade): use what this version understands
        // and keep an untouched copy, so upgrading again can bring everything back.
        if let data = try? Data(contentsOf: fileURL), let newer = ConfigurationMigrator.decodeNewerVersion(data) {
            let copy = directory.appending(path: "Configuration.schema-\(newer.version).json")
            if !manager.fileExists(atPath: copy.path) { try? data.write(to: copy, options: [.atomic]) }
            Log.persistence.info("Configuration is from schema \(newer.version, privacy: .public); kept a copy")
            return .loaded(newer.configuration)
        }
        quarantineUnreadableFile()
        if let backup = decode(at: backupURL) {
            Log.persistence.error("Configuration was unreadable; restored the backup copy")
            return .recoveredFromBackup(backup.configuration)
        }
        Log.persistence.error("Configuration and backup were unreadable; using defaults")
        return .defaults(firstLaunch: false)
    }

    /// Writes atomically. The current file becomes the backup first, so a crash at any
    /// point leaves at least one complete, decodable copy on disk.
    func save(_ configuration: PluckConfiguration) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try ConfigurationMigrator.encode(configuration)
        if manager.fileExists(atPath: fileURL.path), decode(at: fileURL) != nil {
            let existing = try Data(contentsOf: fileURL)
            try existing.write(to: backupURL, options: [.atomic])
        }
        try data.write(to: fileURL, options: [.atomic])
    }

    private func decode(at url: URL) -> (configuration: PluckConfiguration, migratedFrom: Int?)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? ConfigurationMigrator.decode(data)
    }

    private func quarantineUnreadableFile() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "")
        let destination = directory.appending(path: "Configuration.unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: fileURL, to: destination)
    }
}
