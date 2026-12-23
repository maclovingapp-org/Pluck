import Carbon.HIToolbox
import Foundation

/// Registers the global invocation shortcut with `RegisterEventHotKey`, which needs no
/// special permission and never observes other keystrokes.
@MainActor
final class HotKeyController {
    enum RegistrationState: Equatable {
        case none
        case registered(HotKeyCombination)
        case failed(HotKeyCombination, OSStatus)
    }

    private static let signature: OSType = 0x504C_434B // 'PLCK'
    private static let identifier: UInt32 = 1

    private(set) var state: RegistrationState = .none
    var onPress: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    @discardableResult
    func register(_ combination: HotKeyCombination?) -> RegistrationState {
        unregister()
        guard let combination else {
            state = .none
            return state
        }
        installHandlerIfNeeded()
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.identifier)
        let status = RegisterEventHotKey(
            combination.keyCode,
            combination.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        if status == noErr, let reference {
            hotKeyRef = reference
            state = .registered(combination)
        } else {
            state = .failed(combination, status)
            Log.app.error("Global shortcut registration failed with status \(status, privacy: .public)")
        }
        return state
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        state = .none
    }

    /// Temporarily releases the shortcut, e.g. while the user records a new one.
    func suspend() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    fileprivate func handleHotKey(signature: OSType, id: UInt32) -> Bool {
        guard signature == Self.signature, id == Self.identifier else { return false }
        onPress?()
        return true
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &eventType, context, &handlerRef)
    }
}

/// Carbon delivers hot-key events on the main thread's event loop.
private func hotKeyEventHandler(_ callRef: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?) -> OSStatus {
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
    let identifier = hotKeyID.id
    let signature = hotKeyID.signature
    let controller = Unmanaged<HotKeyController>.fromOpaque(context).takeUnretainedValue()
    let handled = MainActor.assumeIsolated {
        controller.handleHotKey(signature: signature, id: identifier)
    }
    // Other Pluck hot keys (prediction) have their own handler further down the chain.
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
