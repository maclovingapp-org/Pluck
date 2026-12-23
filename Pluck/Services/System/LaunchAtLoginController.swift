import AppKit
import Observation
import ServiceManagement

/// The parts of `SMAppService.mainApp` Pluck uses, so the login-item rules are testable.
@MainActor
protocol LoginItemRegistering: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// The real login item: this copy of Pluck in System Settings › General › Login Items.
@MainActor
final class SystemLoginItem: LoginItemRegistering {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Keeps launch at login matching the person's choice (`GeneralPreferences.opensAtLogin`).
///
/// macOS can lose a login item without anyone turning it off: replacing or moving the app,
/// installing an update or a development build with a different signature all leave no
/// record behind, and `SMAppService` then reports `.notFound`. Pluck remembers the choice
/// itself and registers again at launch, so “Open at login” stays true to what was chosen.
@MainActor
@Observable
final class LaunchAtLoginController {
    enum Status: Equatable {
        case enabled
        case disabled
        case requiresApproval

        var title: String {
            switch self {
            case .enabled: "On"
            case .disabled: "Off"
            case .requiresApproval: "Turned off in System Settings › General › Login Items"
            }
        }
    }

    private(set) var status: Status = .disabled
    private(set) var lastError: String?
    /// Called when the person removes Pluck from Login Items in System Settings while it
    /// runs, so the saved choice follows them.
    @ObservationIgnored var onRemovedOutsidePluck: (() -> Void)?

    @ObservationIgnored private let item: any LoginItemRegistering
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?

    init(item: any LoginItemRegistering = SystemLoginItem(), observesActivation: Bool = true) {
        self.item = item
        refresh()
        guard observesActivation else { return }
        // Approving or removing Pluck in System Settings › Login Items happens outside
        // Pluck; check again whenever Pluck comes back to the front.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAfterActivation() }
        }
    }

    /// On when registered, and also while macOS waits for approval (the choice stands).
    var isEnabled: Bool { status == .enabled || status == .requiresApproval }

    func refresh() {
        status = Self.status(for: item.status)
    }

    /// At launch: registers again when the person chose to open at login but macOS has no
    /// record of it (or lost it). Never overrides a switch turned off in System Settings.
    func reconcile(wanted: Bool) {
        let system = item.status
        if wanted, system == .notRegistered || system == .notFound {
            do {
                try item.register()
                Log.app.info("Registered the login item again (status was \(String(describing: system), privacy: .public))")
            } catch {
                lastError = "macOS didn’t allow Pluck to open at login. Check Login Items in System Settings."
                Log.app.error("Login item registration failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try item.register()
            } else if item.status != .notRegistered, item.status != .notFound {
                try item.unregister()
            }
        } catch {
            lastError = enabled
                ? "macOS didn’t allow Pluck to open at login. Check Login Items in System Settings."
                : "macOS didn’t remove Pluck from Login Items. Remove it in System Settings."
            Log.app.error("Launch at login change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    func openLoginItemsSettings() {
        item.openSystemSettings()
    }

    private func refreshAfterActivation() {
        let wasRegistered = status == .enabled || status == .requiresApproval
        refresh()
        if wasRegistered, item.status == .notRegistered { onRemovedOutsidePluck?() }
    }

    /// `.notFound` only means macOS has no record for this copy (not registered yet, or
    /// lost after the app was replaced); it isn't an error.
    nonisolated static func status(for system: SMAppService.Status) -> Status {
        switch system {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notRegistered, .notFound: .disabled
        @unknown default: .disabled
        }
    }
}
