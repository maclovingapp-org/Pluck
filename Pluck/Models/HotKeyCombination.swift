import Carbon.HIToolbox
import Foundation

/// A global shortcut expressed with Carbon virtual key codes and modifier masks,
/// as required by `RegisterEventHotKey`.
struct HotKeyCombination: Sendable, Codable, Hashable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// ⌃⌘P
    static let standard = HotKeyCombination(keyCode: UInt32(kVK_ANSI_P), carbonModifiers: UInt32(controlKey | cmdKey))

    var hasCommandLikeModifier: Bool {
        carbonModifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }

    /// Shortcuts that apps or macOS already use everywhere. Registering one as a global
    /// hot key would take it away from every app (⌘C would stop copying).
    var isReservedBySystem: Bool {
        let command = UInt32(cmdKey), shift = UInt32(shiftKey), control = UInt32(controlKey), option = UInt32(optionKey)
        // ⌘ or ⇧⌘ plus any key: Copy, Paste, Quit, Save As, app switching…
        if carbonModifiers & command != 0, carbonModifiers & (control | option) == 0 { return true }
        let key = Int(keyCode)
        let reserved: [(Int, UInt32)] = [
            (kVK_Space, control),                   // Previous input source
            (kVK_Space, control | option),          // Next input source
            (kVK_Space, control | command),         // Emoji & Symbols
            (kVK_Space, option | command),          // Finder search window
            (kVK_ANSI_Q, control | command),        // Lock Screen
            (kVK_ANSI_F, control | command),        // Full screen
            (kVK_Escape, option | command),         // Force Quit
            (kVK_ANSI_D, option | command),         // Show or hide the Dock
            (kVK_ANSI_H, option | command),         // Hide others
            (kVK_ANSI_W, option | command),         // Close all windows
            (kVK_ANSI_M, option | command),         // Minimize all windows
        ]
        return reserved.contains { $0.0 == key && $0.1 == carbonModifiers & (command | shift | control | option) }
    }

    /// Modifier glyphs in the standard macOS order: ⌃⌥⇧⌘.
    var modifierSymbols: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result
    }
}
