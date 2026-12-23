import AppKit

/// Every representation of every pasteboard item, captured so it can be restored.
struct PasteboardSnapshot: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        var representations: [(type: String, data: Data)]

        static func == (lhs: Item, rhs: Item) -> Bool {
            lhs.representations.map(\.type) == rhs.representations.map(\.type)
                && lhs.representations.map(\.data) == rhs.representations.map(\.data)
        }
    }

    var items: [Item]
    /// False when the clipboard was too large to capture in full. Such a snapshot can't be
    /// restored faithfully, so Pluck must not replace the clipboard temporarily.
    var isComplete = true

    var isEmpty: Bool { items.isEmpty }
}

/// The minimal pasteboard surface Pluck needs. Injected so clipboard rules are testable.
@MainActor
protocol PasteboardClient: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> PasteboardSnapshot
    /// Replaces the contents with the snapshot. Returns the new change count.
    @discardableResult func restore(_ snapshot: PasteboardSnapshot) -> Int
    /// Replaces the contents with plain text. Returns the new change count.
    @discardableResult func writeString(_ string: String) -> Int
    /// Like `writeString`, but marked transient so clipboard-history apps skip it: the
    /// text is only on the clipboard for Pluck's own Paste.
    @discardableResult func writeTemporaryString(_ string: String) -> Int
    func string() -> String?
    func summary() -> ClipboardSummary
}

/// `NSPasteboard.general` adapter.
@MainActor
final class SystemPasteboard: PasteboardClient {
    /// Skip snapshotting absurdly large payloads (for example raw video frames).
    static let maximumSnapshotBytes = 64 * 1024 * 1024

    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int { pasteboard.changeCount }

    func snapshot() -> PasteboardSnapshot {
        var total = 0
        var items: [PasteboardSnapshot.Item] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var representations: [(type: String, data: Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                total += data.count
                guard total <= Self.maximumSnapshotBytes else {
                    return PasteboardSnapshot(items: [], isComplete: false)
                }
                representations.append((type.rawValue, data))
            }
            items.append(PasteboardSnapshot.Item(representations: representations))
        }
        return PasteboardSnapshot(items: items)
    }

    @discardableResult
    func restore(_ snapshot: PasteboardSnapshot) -> Int {
        pasteboard.clearContents()
        let items = snapshot.items.map { stored -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for representation in stored.representations {
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
        return pasteboard.changeCount
    }

    @discardableResult
    func writeString(_ string: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        return pasteboard.changeCount
    }

    @discardableResult
    func writeTemporaryString(_ string: String) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(string, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    func string() -> String? {
        pasteboard.string(forType: .string)
    }

    func summary() -> ClipboardSummary {
        let types = pasteboard.types ?? []
        let hasText = types.contains(.string)
        let richTypes: Set<NSPasteboard.PasteboardType> = [.rtf, .rtfd, .html]
        let hasRich = !richTypes.isDisjoint(with: types)
        var webURL: URL?
        if hasText, let text = pasteboard.string(forType: .string), text.utf16.count <= 4_096 {
            webURL = LinkDetector.standaloneWebLink(in: text)
        }
        return ClipboardSummary(hasText: hasText, hasRichContent: hasRich, webURL: webURL)
    }
}
