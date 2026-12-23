import AppKit
import Foundation
@testable import Pluck

@MainActor
final class FakePasteboard: PasteboardClient {
    private(set) var changeCount = 0
    private var contents = PasteboardSnapshot(items: [])
    var hasRichContent = false

    init(string: String? = nil) {
        if let string { _ = writeString(string) }
    }

    func snapshot() -> PasteboardSnapshot { contents }

    @discardableResult
    func restore(_ snapshot: PasteboardSnapshot) -> Int {
        contents = snapshot
        changeCount += 1
        return changeCount
    }

    @discardableResult
    func writeString(_ string: String) -> Int {
        contents = PasteboardSnapshot(items: [.init(representations: [("public.utf8-plain-text", Data(string.utf8))])])
        changeCount += 1
        return changeCount
    }

    @discardableResult
    func writeTemporaryString(_ string: String) -> Int {
        writeString(string)
    }

    func string() -> String? {
        guard let data = contents.items.first?.representations.first(where: { $0.type == "public.utf8-plain-text" })?.data else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    func summary() -> ClipboardSummary {
        let text = string()
        return ClipboardSummary(hasText: text != nil, hasRichContent: hasRichContent, webURL: text.flatMap(LinkDetector.standaloneWebLink(in:)))
    }

    /// Simulates the user or another app copying something.
    func simulateExternalCopy(_ string: String) {
        _ = writeString(string)
    }

    /// Rich contents with several representations, for restoration tests.
    func setRichContents() {
        contents = PasteboardSnapshot(items: [.init(representations: [
            ("public.rtf", Data("{\\rtf1 hi}".utf8)),
            ("public.utf8-plain-text", Data("hi".utf8)),
        ])])
        changeCount += 1
    }
}

@MainActor
final class FakeKeystrokes: KeystrokeSending {
    private(set) var sent: [StandardEditCommand] = []
    var onSend: ((StandardEditCommand) -> Void)?

    func send(_ command: StandardEditCommand) async {
        sent.append(command)
        onSend?(command)
    }
}

@MainActor
final class FakeWorkspace: WorkspaceOpening {
    private(set) var opened: [URL] = []
    private(set) var revealed: [String] = []

    func open(_ url: URL) -> Bool {
        opened.append(url)
        return true
    }

    func revealInFinder(path: String) {
        revealed.append(path)
    }
}

@MainActor
final class FakeSpelling: SpellingChecking {
    var misspelled: Set<String> = []
    var suggestionsByWord: [String: [String]] = [:]

    func isMisspelled(_ word: String) -> Bool { misspelled.contains(word) }
    func suggestions(for word: String) -> [String] { suggestionsByWord[word] ?? [] }
}

@MainActor
final class FakeLocalTarget: LocalTextTarget {
    var text: String
    var selection: NSRange

    init(text: String, selection: NSRange) {
        self.text = text
        self.selection = selection
    }

    var currentSelection: (range: SelectionRange, text: String)? {
        (SelectionRange(location: selection.location, length: selection.length), (text as NSString).substring(with: selection))
    }

    func replaceSelection(range: SelectionRange, with replacement: String) -> Bool {
        let nsRange = NSRange(location: range.location, length: range.length)
        text = (text as NSString).replacingCharacters(in: nsRange, with: replacement)
        selection = NSRange(location: range.location, length: (replacement as NSString).length)
        return true
    }
}

enum Fixtures {
    static func snapshot(
        _ text: String,
        editable: Bool = true,
        origin: SelectionOrigin = .accessibility,
        range: SelectionRange? = nil,
        generation: UInt64 = 1
    ) -> SelectionSnapshot {
        SelectionSnapshot(
            generation: generation,
            text: text,
            range: range ?? SelectionRange(location: 0, length: (text as NSString).length),
            anchor: .pointer(.zero),
            source: SourceApplication(processIdentifier: 4242, name: "Test", bundleIdentifier: "com.example.test"),
            elementToken: nil,
            isEditable: editable,
            canSetSelectedText: editable,
            pointerLocation: .zero,
            capturedAt: Date(timeIntervalSince1970: 0),
            origin: origin,
            trigger: .pointerSelection,
            hasAttributedContent: false
        )
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "PluckTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
