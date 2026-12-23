import AppKit

/// Minimal global input observation built on `NSEvent` monitors, which require only the
/// Accessibility permission Pluck already needs. Pluck never installs an event tap.
@MainActor
final class GlobalEventMonitor {
    enum Event: Sendable {
        case mouseDown(location: CGPoint)
        case mouseUp(location: CGPoint, clickCount: Int, dragDistance: CGFloat, modifiers: NSEvent.ModifierFlags)
        case scroll
        case keyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags)
        case pointerMoved(location: CGPoint)
    }

    var handler: ((Event) -> Void)?

    private var monitors: [Any] = []
    private var movementMonitor: Any?
    private var mouseDownLocation: CGPoint?

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        add(.leftMouseDown) { [weak self] event in
            let location = NSEvent.mouseLocation
            self?.mouseDownLocation = location
            self?.handler?(.mouseDown(location: location))
            _ = event
        }
        add([.rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.handler?(.mouseDown(location: NSEvent.mouseLocation))
        }
        add(.leftMouseUp) { [weak self] event in
            guard let self else { return }
            let location = NSEvent.mouseLocation
            let start = mouseDownLocation ?? location
            mouseDownLocation = nil
            let distance = hypot(location.x - start.x, location.y - start.y)
            handler?(.mouseUp(location: location, clickCount: event.clickCount, dragDistance: distance, modifiers: event.modifierFlags))
        }
        add(.scrollWheel) { [weak self] event in
            // Ignore momentum-less zero deltas some mice send on click.
            guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
            self?.handler?(.scroll)
        }
        add(.keyDown) { [weak self] event in
            // Ignore the Copy/Paste keystrokes Pluck itself sends.
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == SyntheticEventMarker.value { return }
            self?.handler?(.keyDown(keyCode: event.keyCode, modifiers: event.modifierFlags))
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        setTracksPointerMovement(false)
    }

    /// Pointer movement is observed only while the strip is visible.
    func setTracksPointerMovement(_ enabled: Bool) {
        if enabled, movementMonitor == nil {
            movementMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                self?.handler?(.pointerMoved(location: NSEvent.mouseLocation))
            }
        } else if !enabled, let movementMonitor {
            NSEvent.removeMonitor(movementMonitor)
            self.movementMonitor = nil
        }
    }

    private func add(_ mask: NSEvent.EventTypeMask, handler: @escaping @MainActor (NSEvent) -> Void) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in
            handler(event)
        }) {
            monitors.append(monitor)
        }
    }
}
