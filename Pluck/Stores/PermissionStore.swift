import AppKit
import ApplicationServices
import Observation

/// Live Accessibility authorization status with recovery helpers.
///
/// The system prompt is requested at most once per launch and only in response to the
/// user pressing a button. Status is re-checked immediately when macOS broadcasts an
/// accessibility-trust change or a capture finds Pluck untrusted, and on a slow interval.
@MainActor
@Observable
final class PermissionStore {
    enum Status: Equatable {
        case granted
        case notGranted
    }

    private(set) var accessibility: Status
    private(set) var hasPromptedThisLaunch = false
    private(set) var isResetting = false
    private(set) var lastResetMessage: String?

    @ObservationIgnored var onChange: ((Status) -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trustCheck: () -> Bool
    /// Settings or onboarding windows showing permission UI ask for faster updates.
    @ObservationIgnored var wantsFrequentUpdates = false {
        didSet {
            guard wantsFrequentUpdates != oldValue else { return }
            if wantsFrequentUpdates { refresh() }
            if pollTask != nil { startPolling() }
        }
    }

    private static let previouslyGrantedKey = "AccessibilityWasPreviouslyGranted"
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    init(defaults: UserDefaults = .standard, trustCheck: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.defaults = defaults
        self.trustCheck = trustCheck
        self.accessibility = trustCheck() ? .granted : .notGranted
        if accessibility == .granted {
            defaults.set(true, forKey: Self.previouslyGrantedKey)
        }
    }

    var isGranted: Bool { accessibility == .granted }

    /// Pluck was trusted before but is not now — usually a rebuild or a moved app bundle
    /// leaving a stale entry in System Settings.
    var isLikelyStale: Bool {
        accessibility == .notGranted && defaults.bool(forKey: Self.previouslyGrantedKey)
    }

    func start() {
        Log.permissions.info("Accessibility trusted at launch: \(self.accessibility == .granted, privacy: .public)")
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The trust database updates slightly after the broadcast.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.refresh()
            }
        }
        startPolling()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.pollInterval ?? .seconds(60))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    /// macOS broadcasts trust changes, and a failed capture re-checks at once, so the
    /// interval only backs those up: quick while permission UI is on screen, rare otherwise
    /// so an idle Pluck doesn't keep waking to ask TCC.
    private var pollInterval: Duration {
        if wantsFrequentUpdates { return .seconds(1.5) }
        return accessibility == .granted ? .seconds(60) : .seconds(10)
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observer = nil
    }

    func refresh() {
        let status: Status = trustCheck() ? .granted : .notGranted
        guard status != accessibility else { return }
        accessibility = status
        if status == .granted {
            defaults.set(true, forKey: Self.previouslyGrantedKey)
        }
        Log.permissions.info("Accessibility trust changed: \(status == .granted ? "granted" : "not granted", privacy: .public)")
        onChange?(status)
    }

    /// Shows the official system prompt the first time; afterwards opens System Settings,
    /// because macOS will not show the prompt again for the same app.
    func requestAccess() {
        guard !isGranted else { return }
        if !hasPromptedThisLaunch {
            hasPromptedThisLaunch = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        } else {
            openAccessibilitySettings()
        }
        refresh()
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(Self.settingsURL)
    }

    /// Removes Pluck's entry from the Accessibility list with the system `tccutil` tool so
    /// a fresh, valid entry can be created. This only affects Pluck's own entry.
    func resetPermissionEntry() async {
        guard !isResetting else { return }
        isResetting = true
        lastResetMessage = nil
        let bundleIdentifier = RuntimeEnvironment.bundleIdentifier
        let succeeded = await Task.detached(priority: .userInitiated) { () -> Bool in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "Accessibility", bundleIdentifier]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus == 0
            } catch {
                return false
            }
        }.value
        isResetting = false
        if succeeded {
            lastResetMessage = "Pluck's old entry was removed. Allow Pluck again when macOS asks."
            hasPromptedThisLaunch = false
            requestAccess()
        } else {
            lastResetMessage = "The entry couldn't be reset automatically. Remove Pluck from the list with the − button, then add it again."
        }
    }
}
