import SwiftUI

/// Shows which actions the Quick Strip would offer for sample text, using the real
/// resolver and the deck being edited.
struct DeckPreviewView: View {
    let deck: DeckConfiguration
    let registry: ActionRegistry

    @Environment(AppEnvironment.self) private var environment
    @State private var sample = "Pluck the perfect word"
    @State private var isEditable = true
    @State private var clipboardHasText = true

    private var resolved: ResolvedActions {
        let context = SelectionContext(
            text: sample,
            isEditable: isEditable,
            clipboard: ClipboardSummary(hasText: clipboardHasText, hasRichContent: false, webURL: nil),
            spelling: nil
        )
        return ActionResolver(registry: registry).resolve(deck: deck, context: context)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Preview")
                    .font(.headline)
                TextField("Sample selection", text: $sample)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 200, maxWidth: 320)
                HStack(spacing: 14) {
                    Toggle("Editable text", isOn: $isEditable)
                    Toggle("Clipboard has text", isOn: $clipboardHasText)
                }
                .toggleStyle(.checkbox)
                .font(.callout)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 6) {
                QuickStripPreview(
                    actions: resolved,
                    metrics: QuickStripMetrics.forSize(environment.configurationStore.configuration.general.interfaceSize),
                    accent: environment.configurationStore.configuration.appearance.accent.color
                )
                Text(shelfSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
        }
    }

    private var shelfSummary: String {
        let strip = resolved.strip.map(\.descriptor.title).joined(separator: ", ")
        let count = resolved.shelfActions.count
        let shelf = count == 0 ? "Nothing in the Action Shelf" : "\(count) more in the Action Shelf"
        return strip.isEmpty ? shelf : "\(strip) · \(shelf)"
    }
}
