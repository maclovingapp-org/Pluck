import Foundation

/// Temporarily places text on the clipboard for a synthetic Paste, then restores the
/// user's original clipboard — but only if Pluck still owns the clipboard. If the user
/// or another app copied something in the meantime, that newer content wins.
@MainActor
struct PasteboardTransaction {
    enum Result: Equatable, Sendable {
        case restored
        /// Someone else changed the clipboard after Pluck wrote to it; left untouched.
        case preservedNewerClipboard
        /// The clipboard was too large to put back afterwards, so nothing was done.
        case clipboardTooLarge
    }

    let pasteboard: any PasteboardClient
    /// How long to wait for the target app to read the clipboard before restoring.
    var settleDelay: Duration = .milliseconds(450)
    var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    func perform(temporaryText: String, during action: () async -> Void) async -> Result {
        let original = pasteboard.snapshot()
        guard original.isComplete else {
            Log.pasteboard.info("Clipboard too large to restore; temporary paste skipped")
            return .clipboardTooLarge
        }
        let ownedChangeCount = pasteboard.writeTemporaryString(temporaryText)
        await action()
        await sleep(settleDelay)
        guard pasteboard.changeCount == ownedChangeCount else {
            Log.pasteboard.info("Clipboard changed during transaction; original not restored")
            return .preservedNewerClipboard
        }
        pasteboard.restore(original)
        return .restored
    }
}

/// Reads a selection by sending Copy to the frontmost app. Only used after an explicit
/// shortcut invocation, never for automatic appearance.
@MainActor
struct ClipboardCopyFallback {
    let pasteboard: any PasteboardClient
    var timeout: Duration = .milliseconds(600)
    var pollInterval: Duration = .milliseconds(20)
    var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// Returns the copied text, or `nil` if nothing was copied. Restores the previous
    /// clipboard afterwards if nothing else has touched it.
    func copySelection(sendCopy: () async -> Void) async -> String? {
        let original = pasteboard.snapshot()
        // Copying would replace a clipboard Pluck couldn't put back.
        guard original.isComplete else { return nil }
        let before = pasteboard.changeCount
        await sendCopy()

        var waited: Duration = .zero
        while pasteboard.changeCount == before, waited < timeout {
            await sleep(pollInterval)
            waited += pollInterval
        }
        guard pasteboard.changeCount != before else {
            restoreAfterLateCopy(original, before: before)
            return nil
        }

        let copied = pasteboard.string()
        let afterCopy = pasteboard.changeCount
        // Give the source app a beat to finish writing additional representations.
        await sleep(pollInterval)
        if pasteboard.changeCount == afterCopy {
            pasteboard.restore(original)
        }
        guard let copied, !copied.isEmpty else { return nil }
        return copied
    }

    /// A busy app may handle the Copy after Pluck stopped waiting. If the clipboard
    /// changes once shortly afterwards, that was Pluck's Copy: put the original back.
    var lateCopyWindow: Duration = .seconds(2)

    private func restoreAfterLateCopy(_ original: PasteboardSnapshot, before: Int) {
        let pasteboard = pasteboard
        let sleep = sleep
        let window = lateCopyWindow
        let interval = pollInterval * 5
        Task { @MainActor in
            var waited: Duration = .zero
            while waited < window {
                await sleep(interval)
                waited += interval
                let count = pasteboard.changeCount
                if count == before { continue }
                if count == before + 1 { pasteboard.restore(original) }
                return
            }
        }
    }
}
