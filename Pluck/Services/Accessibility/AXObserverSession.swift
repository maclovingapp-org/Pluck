import ApplicationServices
import Foundation

/// Events forwarded from an application's Accessibility observer.
enum AccessibilityEvent: Sendable, Equatable {
    case selectedTextChanged(pid_t)
    case focusedElementChanged(pid_t)
    case focusedWindowChanged(pid_t)
    case windowGeometryChanged(pid_t)
    case elementDestroyed(pid_t)
}

/// Receives C callbacks on the main run loop and forwards value-only events.
/// Holds no Accessibility objects, so it is safely `Sendable`.
final class AXNotificationRelay: Sendable {
    let processIdentifier: pid_t
    private let continuation: AsyncStream<AccessibilityEvent>.Continuation

    init(processIdentifier: pid_t, continuation: AsyncStream<AccessibilityEvent>.Continuation) {
        self.processIdentifier = processIdentifier
        self.continuation = continuation
    }

    func deliver(_ notification: String) {
        let pid = processIdentifier
        let event: AccessibilityEvent? = switch notification {
        case kAXSelectedTextChangedNotification: .selectedTextChanged(pid)
        case kAXFocusedUIElementChangedNotification: .focusedElementChanged(pid)
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification: .focusedWindowChanged(pid)
        case kAXWindowMovedNotification, kAXWindowResizedNotification: .windowGeometryChanged(pid)
        case kAXUIElementDestroyedNotification: .elementDestroyed(pid)
        default: nil
        }
        if let event {
            continuation.yield(event)
        }
    }
}

private func accessibilityObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let relay = Unmanaged<AXNotificationRelay>.fromOpaque(refcon).takeUnretainedValue()
    relay.deliver(notification as String)
}

/// Owns one `AXObserver` for one application. Created and invalidated inside the
/// Accessibility actor; its run-loop source lives on the main run loop so callbacks
/// arrive without a dedicated polling thread. Exactly one session exists at a time.
final class AXObserverSession {
    static let notifications = [
        kAXSelectedTextChangedNotification,
        kAXFocusedUIElementChangedNotification,
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
    ]

    let processIdentifier: pid_t
    private let observer: AXObserver
    private let application: AXUIElement
    private let relay: AXNotificationRelay
    private let runLoopSource: CFRunLoopSource
    private var registered: [String] = []
    private var isValid = true

    init?(processIdentifier: pid_t, application: AXUIElement, relay: AXNotificationRelay) {
        var created: AXObserver?
        guard AXObserverCreate(processIdentifier, accessibilityObserverCallback, &created) == .success,
              let created else { return nil }
        self.processIdentifier = processIdentifier
        self.observer = created
        self.application = application
        self.relay = relay
        self.runLoopSource = AXObserverGetRunLoopSource(created)

        // The observer holds one retain on the relay for as long as callbacks can fire.
        let refcon = Unmanaged.passRetained(relay).toOpaque()
        for name in Self.notifications {
            let error = AXObserverAddNotification(created, application, name as CFString, refcon)
            if error == .success || error == .notificationAlreadyRegistered {
                registered.append(name)
            }
        }
        guard !registered.isEmpty else {
            // Nothing will ever call back: balance the retain now and make sure the
            // deinit that follows a failed init does not release a second time.
            isValid = false
            Unmanaged.passUnretained(relay).release()
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, CFRunLoopMode.commonModes)
    }

    var registeredNotificationCount: Int { registered.count }

    func invalidate() {
        guard isValid else { return }
        isValid = false
        for name in registered {
            AXObserverRemoveNotification(observer, application, name as CFString)
        }
        registered.removeAll()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, CFRunLoopMode.commonModes)
        // A callback may be executing on the main thread right now. Release the relay
        // from the main queue so it outlives any in-flight delivery.
        let relay = self.relay
        DispatchQueue.main.async {
            Unmanaged.passUnretained(relay).release()
        }
    }

    deinit {
        invalidate()
    }
}
