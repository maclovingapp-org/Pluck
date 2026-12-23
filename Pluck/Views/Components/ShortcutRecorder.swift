import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Records a global shortcut. Requires at least one of ⌘, ⌃ or ⌥. Escape cancels;
/// Delete clears.
struct ShortcutRecorder: View {
    let combination: HotKeyCombination?
    let displayString: (HotKeyCombination?) -> String
    let onChange: (HotKeyCombination?) -> Void
    let onRecordingChange: (Bool) -> Void
    /// What Reset restores.
    var defaultCombination: HotKeyCombination? = .standard
    /// Keys without ⌘, ⌃ or ⌥ (such as Tab) are allowed for shortcuts that exist only
    /// briefly, like accepting a prediction.
    var allowsPlainKeys = false
    /// Shortcuts already used elsewhere in Pluck, with what they do, so one key can't do
    /// two things.
    var conflicts: [(combination: HotKeyCombination, name: String)] = []

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    isRecording ? stopRecording() : startRecording()
                } label: {
                    Text(isRecording ? "Type a shortcut…" : displayString(combination))
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .monospacedDigit()
                        .frame(minWidth: 116)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)
                .accessibilityLabel(isRecording ? "Recording shortcut. Press keys, or Escape to cancel." : "Shortcut \(displayString(combination)). Click to change.")

                if combination != nil, !isRecording {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        onChange(nil)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove the shortcut")
                }
                if let defaultCombination, combination != defaultCombination, !isRecording {
                    Button("Reset") { onChange(defaultCombination) }
                        .buttonStyle(.borderless)
                        .help("Use \(displayString(defaultCombination))")
                }
            }
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear { stopRecording() }
        // The global shortcut is paused while recording; switching to another app would
        // otherwise leave it off until Pluck is used again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if isRecording {
                hint = nil
                stopRecording()
            }
        }
    }

    private func startRecording() {
        hint = allowsPlainKeys ? "Press a key or combination. Escape cancels." : "Include ⌘, ⌃ or ⌥. Press Escape to cancel."
        isRecording = true
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if isRecording {
            isRecording = false
            onRecordingChange(false)
        }
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch Int(event.keyCode) {
        case kVK_Escape where flags.isEmpty:
            hint = nil
            stopRecording()
            return
        case kVK_Delete where flags.isEmpty, kVK_ForwardDelete where flags.isEmpty:
            hint = nil
            onChange(nil)
            stopRecording()
            return
        default:
            break
        }
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        let candidate = HotKeyCombination(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
        let plainKeys: Set<Int> = [kVK_Tab, kVK_RightArrow, kVK_LeftArrow, kVK_UpArrow, kVK_DownArrow,
                                   kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        if allowsPlainKeys, !candidate.hasCommandLikeModifier, !plainKeys.contains(Int(event.keyCode)) {
            hint = "Use Tab, an arrow or a function key, or add ⌘, ⌃ or ⌥, so typing letters is never captured."
            NSSound.beep()
            return
        }
        guard candidate.hasCommandLikeModifier || allowsPlainKeys else {
            hint = "Add ⌘, ⌃ or ⌥ so the shortcut doesn’t interfere with typing."
            NSSound.beep()
            return
        }
        if candidate.isReservedBySystem {
            hint = "\(displayString(candidate)) is already used by macOS or other apps. Try adding ⌃ or ⌥."
            NSSound.beep()
            return
        }
        if let conflict = conflicts.first(where: { $0.combination == candidate }) {
            hint = "\(displayString(candidate)) is already used for “\(conflict.name)”."
            NSSound.beep()
            return
        }
        hint = nil
        onChange(candidate)
        stopRecording()
    }
}
