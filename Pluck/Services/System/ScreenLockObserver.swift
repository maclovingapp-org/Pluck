import AppKit

/// Tracks whether the session is locked, asleep or switched away so Pluck never acts
/// while the user is not at the Mac.
@MainActor
final class ScreenLockObserver {
    private(set) var isLocked = false
    var onChange: ((Bool) -> Void)?
    private var tokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []

    /// Lock, display sleep and a switched-away session are tracked separately: waking the
    /// display while the lock screen is still up must not count as unlocked.
    private enum Condition: Hashable {
        case screenLocked, displayAsleep, sessionInactive
    }

    private var conditions: Set<Condition> = []

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceChanges: [(Notification.Name, Condition, Bool)] = [
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive, false),
            (NSWorkspace.screensDidSleepNotification, .displayAsleep, true),
            (NSWorkspace.screensDidWakeNotification, .displayAsleep, false),
        ]
        for (name, condition, active) in workspaceChanges {
            tokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(condition, active) }
            })
        }
        // Posted by loginwindow when the screen locks and unlocks.
        let distributed = DistributedNotificationCenter.default()
        for (name, active) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributedTokens.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(.screenLocked, active) }
            })
        }
    }

    func stop() {
        tokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        distributedTokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        tokens.removeAll()
        distributedTokens.removeAll()
    }

    private func set(_ condition: Condition, _ active: Bool) {
        if active { conditions.insert(condition) } else { conditions.remove(condition) }
        let locked = !conditions.isEmpty
        guard isLocked != locked else { return }
        isLocked = locked
        onChange?(locked)
    }
}
