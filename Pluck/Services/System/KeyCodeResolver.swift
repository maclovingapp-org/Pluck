import Carbon.HIToolbox
import Foundation

/// Maps characters to virtual key codes for the active keyboard layout so synthetic
/// ⌘C/⌘X/⌘V work on Dvorak, AZERTY and other layouts, including “⌘-QWERTY” variants.
@MainActor
final class KeyCodeResolver {
    private var cache: [String: [Character: CGKeyCode]] = [:]

    /// ANSI fallbacks used when the layout cannot be queried.
    private static let ansiFallback: [Character: CGKeyCode] = [
        "c": CGKeyCode(kVK_ANSI_C),
        "x": CGKeyCode(kVK_ANSI_X),
        "v": CGKeyCode(kVK_ANSI_V),
        "a": CGKeyCode(kVK_ANSI_A),
        "z": CGKeyCode(kVK_ANSI_Z),
    ]

    func keyCode(for character: Character) -> CGKeyCode {
        let lowered = Character(character.lowercased())
        let table = currentTable()
        return table[lowered] ?? Self.ansiFallback[lowered] ?? CGKeyCode(kVK_ANSI_C)
    }

    /// Display name for a key code in the current layout, e.g. “P”.
    func displayName(for keyCode: UInt32) -> String {
        if let special = Self.specialKeyNames[Int(keyCode)] { return special }
        guard let layoutData = currentLayoutData() else { return "Key \(keyCode)" }
        return translate(keyCode: UInt16(keyCode), layoutData: layoutData, modifiers: 0).map { $0.uppercased() } ?? "Key \(keyCode)"
    }

    private func currentTable() -> [Character: CGKeyCode] {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return [:] }
        let identifier = Self.property(source, kTISPropertyInputSourceID) ?? "unknown"
        if let cached = cache[identifier] { return cached }
        guard let layoutData = currentLayoutData() else { return [:] }
        var table: [Character: CGKeyCode] = [:]
        // Resolve with the Command modifier so ⌘-QWERTY layouts map correctly.
        let commandState = UInt32((cmdKey >> 8) & 0xFF)
        for code in 0..<128 {
            guard let output = translate(keyCode: UInt16(code), layoutData: layoutData, modifiers: commandState),
                  output.count == 1, let character = output.lowercased().first else { continue }
            if table[character] == nil {
                table[character] = CGKeyCode(code)
            }
        }
        cache[identifier] = table
        return table
    }

    private func currentLayoutData() -> Data? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data
    }

    private func translate(keyCode: UInt16, layoutData: Data, modifiers: UInt32) -> String? {
        layoutData.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                modifiers,
                UInt32(LMGetKbdType()),
                OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static let specialKeyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}
