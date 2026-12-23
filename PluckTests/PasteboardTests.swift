import Foundation
import Testing
@testable import Pluck

@Suite("Clipboard ownership and restoration")
@MainActor
struct PasteboardTransactionTests {
    @Test func restoresTheOriginalClipboard() async {
        let pasteboard = FakePasteboard()
        pasteboard.setRichContents()
        let original = pasteboard.snapshot()
        var pastedText: String?
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .zero, sleep: { _ in })
        let result = await transaction.perform(temporaryText: "REPLACEMENT") {
            pastedText = pasteboard.string()
        }
        #expect(pastedText == "REPLACEMENT")
        #expect(result == .restored)
        #expect(pasteboard.snapshot() == original)
        #expect(pasteboard.snapshot().items.first?.representations.count == 2)
    }

    @Test func neverOverwritesANewerClipboardFromTheUser() async {
        let pasteboard = FakePasteboard(string: "original")
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .milliseconds(1), sleep: { _ in
            // The user copies something while Pluck waits for the paste to land.
            await MainActor.run { pasteboard.simulateExternalCopy("user copied this") }
        })
        let result = await transaction.perform(temporaryText: "temporary") {}
        #expect(result == .preservedNewerClipboard)
        #expect(pasteboard.string() == "user copied this")
    }

    @Test func changeDuringTheActionAlsoWins() async {
        let pasteboard = FakePasteboard(string: "original")
        let transaction = PasteboardTransaction(pasteboard: pasteboard, settleDelay: .zero, sleep: { _ in })
        let result = await transaction.perform(temporaryText: "temporary") {
            pasteboard.simulateExternalCopy("another app")
        }
        #expect(result == .preservedNewerClipboard)
        #expect(pasteboard.string() == "another app")
    }

    @Test func copyFallbackReadsAndRestores() async {
        let pasteboard = FakePasteboard(string: "keep me")
        let fallback = ClipboardCopyFallback(pasteboard: pasteboard, timeout: .milliseconds(100), pollInterval: .milliseconds(10), sleep: { _ in })
        let copied = await fallback.copySelection {
            pasteboard.simulateExternalCopy("selected words")
        }
        #expect(copied == "selected words")
        #expect(pasteboard.string() == "keep me")
    }

    @Test func copyFallbackGivesUpWhenNothingIsCopied() async {
        let pasteboard = FakePasteboard(string: "keep me")
        let before = pasteboard.changeCount
        let fallback = ClipboardCopyFallback(pasteboard: pasteboard, timeout: .milliseconds(50), pollInterval: .milliseconds(10), sleep: { _ in })
        let copied = await fallback.copySelection {}
        #expect(copied == nil)
        #expect(pasteboard.changeCount == before)
        #expect(pasteboard.string() == "keep me")
    }

    @Test func copyFallbackDoesNotRestoreOverALaterCopy() async {
        let pasteboard = FakePasteboard(string: "old")
        var sleeps = 0
        let fallback = ClipboardCopyFallback(pasteboard: pasteboard, timeout: .milliseconds(100), pollInterval: .milliseconds(10), sleep: { _ in
            await MainActor.run {
                sleeps += 1
                if sleeps == 1 { pasteboard.simulateExternalCopy("user copied again") }
            }
        })
        let copied = await fallback.copySelection {
            pasteboard.simulateExternalCopy("selected")
        }
        #expect(copied == "selected")
        #expect(pasteboard.string() == "user copied again")
    }
}
