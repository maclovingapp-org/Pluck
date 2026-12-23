import SwiftUI

/// A curated grid of SF Symbols for user-created actions.
struct SymbolPicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    static let symbols = [
        "globe", "magnifyingglass", "safari", "link", "arrow.up.forward.app", "envelope", "map", "book.closed",
        "character.book.closed", "text.quote", "quote.opening", "textformat", "textformat.abc", "textformat.size.larger",
        "bold", "text.append", "text.alignleft", "list.bullet", "list.number", "arrow.up.arrow.down", "arrow.2.squarepath",
        "wand.and.stars", "scissors", "doc.on.doc", "doc.plaintext", "doc.richtext", "curlybraces", "chevron.left.forwardslash.chevron.right",
        "terminal", "number", "percent", "function", "equal", "sum", "square.on.square.dashed", "square.stack", "rectangle.stack",
        "bolt.horizontal", "paintpalette", "folder", "tag", "bookmark", "star", "heart", "flag", "bell", "calendar",
        "clock", "person.crop.circle", "bubble.left", "paperplane", "tray", "archivebox", "note.text", "pencil", "highlighter",
        "character.cursor.ibeam", "a.magnify", "translate", "music.note", "photo", "cart", "creditcard", "hammer",
    ]

    private let columns = Array(repeating: GridItem(.fixed(34), spacing: 6), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a Symbol")
                .font(.headline)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Self.symbols, id: \.self) { symbol in
                        Button {
                            selection = symbol
                            dismiss()
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 15))
                                .frame(width: 34, height: 30)
                                .background {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selection == symbol ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.05))
                                }
                                .overlay {
                                    if selection == symbol {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(symbol)
                        .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
                        .accessibilityAddTraits(selection == symbol ? .isSelected : [])
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(14)
        .frame(width: 340)
    }
}
