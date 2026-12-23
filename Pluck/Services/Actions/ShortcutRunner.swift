import Foundation

/// Runs installed Apple Shortcuts through the system `shortcuts` command-line tool.
/// Text is exchanged through private temporary files that are deleted immediately.
actor ShortcutRunner {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case unavailable
        case inputTooLarge
        case timedOut
        case failed(status: Int32)
        case launchFailed

        var description: String {
            switch self {
            case .unavailable: "The Shortcuts command-line tool isn’t available."
            case .inputTooLarge: "The selection is too long to send to a Shortcut."
            case .timedOut: "The Shortcut didn’t finish in time."
            case .failed: "The Shortcut reported an error."
            case .launchFailed: "Pluck couldn’t start the Shortcut."
            }
        }
    }

    static let maximumInputLength = 100_000
    static let maximumOutputBytes = 1_000_000
    static let executable = URL(fileURLWithPath: "/usr/bin/shortcuts")

    private let timeout: Duration
    private var running: [UUID: Process] = [:]

    init(timeout: Duration = .seconds(30)) {
        self.timeout = timeout
    }

    /// Names of installed shortcuts, sorted for display.
    func installedShortcuts() async throws(Failure) -> [String] {
        guard FileManager.default.isExecutableFile(atPath: Self.executable.path) else { throw .unavailable }
        let outputURL = Self.temporaryURL(extension: "txt")
        defer { try? FileManager.default.removeItem(at: outputURL) }
        FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        guard let handle = try? FileHandle(forWritingTo: outputURL) else { throw .launchFailed }
        let status = try await execute(arguments: ["list"], standardOutput: handle, timeout: .seconds(10))
        try? handle.close()
        guard status == 0 else { throw .failed(status: status) }
        let data = (try? Data(contentsOf: outputURL)) ?? Data()
        let names = String(decoding: data.prefix(Self.maximumOutputBytes), as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Sends text to a shortcut and returns any text it produces.
    func run(shortcut name: String, input: String) async throws(Failure) -> String {
        guard FileManager.default.isExecutableFile(atPath: Self.executable.path) else { throw .unavailable }
        guard input.utf16.count <= Self.maximumInputLength else { throw .inputTooLarge }

        let inputURL = Self.temporaryURL(extension: "txt")
        let outputURL = Self.temporaryURL(extension: "txt")
        defer {
            try? FileManager.default.removeItem(at: inputURL)
            try? FileManager.default.removeItem(at: outputURL)
        }
        guard FileManager.default.createFile(atPath: inputURL.path, contents: Data(input.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw .launchFailed
        }
        let status = try await execute(
            arguments: ["run", name, "--input-path", inputURL.path, "--output-path", outputURL.path, "--output-type", "public.plain-text"],
            standardOutput: nil,
            timeout: timeout
        )
        guard status == 0 else { throw .failed(status: status) }
        guard let data = try? Data(contentsOf: outputURL) else { return "" }
        return String(decoding: data.prefix(Self.maximumOutputBytes), as: UTF8.self)
    }

    private func execute(arguments: [String], standardOutput: FileHandle?, timeout: Duration) async throws(Failure) -> Int32 {
        let process = Process()
        process.executableURL = Self.executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let id = UUID()
        running[id] = process
        defer { running[id] = nil }

        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.terminate(id)
        }
        defer { timeoutTask.cancel() }

        let status: Int32? = await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationReason == .uncaughtSignal ? nil : finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: -1)
            }
        }
        guard let status else { throw .timedOut }
        if status == -1 { throw .launchFailed }
        return status
    }

    private func terminate(_ id: UUID) {
        running[id]?.terminate()
    }

    private static func temporaryURL(extension pathExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "pluck-\(UUID().uuidString)")
            .appendingPathExtension(pathExtension)
    }
}
