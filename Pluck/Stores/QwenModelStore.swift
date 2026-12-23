import Foundation
import Observation
import Synchronization

/// Installs, verifies and removes the Qwen model. Downloading happens only when the person
/// clicks Download in Settings — it is the only network request Pluck makes itself.
@MainActor
@Observable
final class QwenModelStore {
    enum State: Equatable {
        case notInstalled
        case downloading(received: Int64, total: Int64)
        case verifying
        case converting
        case installed(bytes: Int64)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .verifying, .converting: true
            default: false
            }
        }
    }

    private(set) var state: State = .notInstalled
    @ObservationIgnored let engine: QwenEngine
    @ObservationIgnored private let modelDirectory: URL
    @ObservationIgnored private let stagingDirectory: URL
    @ObservationIgnored private var installTask: Task<Void, Never>?
    /// Identifies the current install. Cancel and Remove bump it, so an install that is
    /// still winding down can't change the state or files afterwards.
    @ObservationIgnored private var installID = 0
    @ObservationIgnored var onEvent: ((String) -> Void)?

    init(directory: URL) {
        modelDirectory = directory.appending(path: "Qwen2.5-0.5B-4bit")
        stagingDirectory = directory.appending(path: ".qwen-download")
        engine = QwenEngine(directory: modelDirectory)
        refresh()
    }

    var isReady: Bool {
        if case .installed = state { return true }
        return false
    }

    func refresh() {
        guard !state.isBusy else { return }
        let weights = modelDirectory.appending(path: "model.safetensors")
        if FileManager.default.fileExists(atPath: weights.path), FileManager.default.fileExists(atPath: modelDirectory.appending(path: "tokenizer.json").path) {
            state = .installed(bytes: Self.size(of: modelDirectory))
        } else if case .failed = state {
            return
        } else {
            state = .notInstalled
        }
    }

    func install() {
        guard !state.isBusy else { return }
        state = .downloading(received: 0, total: QwenModelSpec.downloadSize)
        installID += 1
        let id = installID
        installTask = Task { [weak self] in
            await self?.performInstall(id: id)
        }
    }

    func cancel() {
        installTask?.cancel()
        installTask = nil
        installID += 1
        try? FileManager.default.removeItem(at: stagingDirectory)
        state = .notInstalled
        refresh()
    }

    func remove() {
        installTask?.cancel()
        installTask = nil
        installID += 1
        Task { [engine] in await engine.unload() }
        try? FileManager.default.removeItem(at: modelDirectory)
        try? FileManager.default.removeItem(at: stagingDirectory)
        state = .notInstalled
        onEvent?("Qwen model removed")
    }

    // MARK: - Install

    private func performInstall(id: Int) async {
        let fileManager = FileManager.default
        // Converted into its own folder and moved into place at the end, so a cancelled or
        // failed conversion never leaves a half-written model behind.
        let converted = stagingDirectory.deletingLastPathComponent().appending(path: ".qwen-convert-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: converted) }
        func isCurrent() -> Bool { id == installID && !Task.isCancelled }
        func setState(_ new: State) { if isCurrent() { state = new } }
        do {
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            Self.excludeFromBackup(stagingDirectory.deletingLastPathComponent())
            var completed: Int64 = 0
            var verified = Set<String>()
            for file in QwenModelSpec.files {
                try Task.checkCancellation()
                let destination = stagingDirectory.appending(path: file.name)
                // A file left by an earlier attempt is reused if it checks out (off the main
                // thread: the weights are almost 1 GB).
                if fileManager.fileExists(atPath: destination.path),
                   (try? await Task.detached { try QwenModelSpec.verify(destination, against: file) }.value) == true {
                    verified.insert(file.name)
                    completed += file.size
                    setState(.downloading(received: completed, total: QwenModelSpec.downloadSize))
                    continue
                }
                let base = completed
                let temporary = try await Downloader.download(QwenModelSpec.url(for: file)) { [weak self] received in
                    Task { @MainActor in
                        guard let self, id == self.installID, case .downloading = self.state else { return }
                        self.state = .downloading(received: base + received, total: QwenModelSpec.downloadSize)
                    }
                }
                defer { try? fileManager.removeItem(at: temporary) }
                try Task.checkCancellation()
                try? fileManager.removeItem(at: destination)
                try fileManager.moveItem(at: temporary, to: destination)
                completed += file.size
                setState(.downloading(received: completed, total: QwenModelSpec.downloadSize))
            }

            setState(.verifying)
            for file in QwenModelSpec.files where !verified.contains(file.name) {
                try Task.checkCancellation()
                let url = stagingDirectory.appending(path: file.name)
                let valid = try await Task.detached { try QwenModelSpec.verify(url, against: file) }.value
                guard valid else {
                    try? fileManager.removeItem(at: url)
                    throw InstallError.checksumMismatch(file.name)
                }
            }

            setState(.converting)
            try Task.checkCancellation()
            try await QwenEngine.convert(from: stagingDirectory, to: converted)
            try Task.checkCancellation()
            guard id == installID else { return }
            try? fileManager.removeItem(at: modelDirectory)
            try fileManager.moveItem(at: converted, to: modelDirectory)
            try? fileManager.removeItem(at: stagingDirectory)
            Self.excludeFromBackup(modelDirectory)
            state = .installed(bytes: Self.size(of: modelDirectory))
            onEvent?("Qwen model installed")
        } catch {
            // Cancel and Remove already set the state; a cancelled download throws
            // URLError.cancelled rather than CancellationError.
            guard isCurrent(), !Self.isCancellation(error) else { return }
            let message = (error as? InstallError)?.message ?? "The download didn’t finish. Check your connection and try again."
            state = .failed(message)
            onEvent?("Qwen model install failed")
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let error = error as? URLError, error.code == .cancelled { return true }
        return false
    }

    private enum InstallError: Error {
        case checksumMismatch(String)

        var message: String {
            switch self {
            case .checksumMismatch(let name): "\(name) didn’t match Qwen’s published checksum and was discarded. Try again."
            }
        }
    }

    private static func size(of directory: URL) -> Int64 {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// A download that reports bytes received while it runs.
private enum Downloader {
    static func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = ProgressDelegate(progress: progress)
        defer { delegate.stop() }
        let (location, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: location)
            throw URLError(.badServerResponse)
        }
        // The system deletes `location` when this returns; move it somewhere stable first.
        let kept = FileManager.default.temporaryDirectory.appending(path: "pluck-qwen-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
        } catch {
            try? FileManager.default.removeItem(at: location)
            throw error
        }
        return kept
    }

    /// Watches the task's byte count, since async downloads don't call the per-chunk
    /// download delegate method.
    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Int64) -> Void
        private let poller = Mutex<Task<Void, Never>?>(nil)

        init(progress: @escaping @Sendable (Int64) -> Void) {
            self.progress = progress
        }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let progress = self.progress
            let task = Task.detached {
                while !Task.isCancelled, task.state == .running || task.state == .suspended {
                    progress(task.countOfBytesReceived)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            poller.withLock { $0 = task }
        }

        func stop() {
            poller.withLock { $0?.cancel() }
        }
    }
}
