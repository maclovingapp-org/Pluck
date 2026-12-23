import Carbon.HIToolbox
import Foundation

/// Global shortcuts that exist only briefly — while a prediction bubble is visible.
/// Uses `RegisterEventHotKey` like the main shortcut, so no permission is needed and no
/// other keystrokes are observed; outside the bubble's lifetime the keys behave normally.
@MainActor
final class TransientHotKeys {
    private static let signature: OSType = 0x504C_5052 // 'PLPR'

    private var references: [EventHotKeyRef] = []
    /// The combinations that are registered right now (failed ones are left out).
    private(set) var registeredCombinations: [HotKeyCombination] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handlerRef: EventHandlerRef?
    private var nextIdentifier: UInt32 = 1

    var isRegistered: Bool { !references.isEmpty }

    /// Registers each shortcut. Returns the combinations that could not be registered
    /// (another app owns them).
    @discardableResult
    func register(_ bindings: [(HotKeyCombination, () -> Void)]) -> [HotKeyCombination] {
        unregisterAll()
        installHandlerIfNeeded()
        var failed: [HotKeyCombination] = []
        for (combination, action) in bindings {
            let identifier = nextIdentifier
            nextIdentifier &+= 1
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combination.keyCode,
                combination.carbonModifiers,
                EventHotKeyID(signature: Self.signature, id: identifier),
                GetApplicationEventTarget(),
                0,
                &reference
            )
            if status == noErr, let reference {
                references.append(reference)
                registeredCombinations.append(combination)
                actions[identifier] = action
            } else {
                failed.append(combination)
            }
        }
        return failed
    }

    func unregisterAll() {
        references.forEach { UnregisterEventHotKey($0) }
        references.removeAll()
        registeredCombinations.removeAll()
        actions.removeAll()
    }

    fileprivate func handle(signature: OSType, id: UInt32) -> Bool {
        guard signature == Self.signature, let action = actions[id] else { return false }
        action()
        return true
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), transientHotKeyHandler, 1, &eventType, context, &handlerRef)
    }
}

private func transientHotKeyHandler(_ callRef: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let signature = hotKeyID.signature
    let identifier = hotKeyID.id
    let keys = Unmanaged<TransientHotKeys>.fromOpaque(context).takeUnretainedValue()
    let handled = MainActor.assumeIsolated { keys.handle(signature: signature, id: identifier) }
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
