import SwiftUI

struct LabContentView: View {
    @State private var singleLine = LabSamples.singleLine
    @State private var secret = "correct horse battery staple"

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    section("Editable single line", id: "lab.single") {
                        TextField("Single line", text: $singleLine)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("lab.single")
                    }
                    section("Editable multiline", id: "lab.multiline") {
                        LabTextView(content: .plain(LabSamples.multiline), identifier: "lab.multiline").frame(height: 120)
                    }
                    section("Read-only", id: "lab.readonly") {
                        LabTextView(content: .plain(LabSamples.readOnly), isEditable: false, identifier: "lab.readonly").frame(height: 60)
                    }
                    section("Rich text (editable)", id: "lab.rich") {
                        LabTextView(content: .rich(LabSamples.rich), identifier: "lab.rich").frame(height: 60)
                    }
                    section("Scrollable", id: "lab.scroll") {
                        LabTextView(content: .plain(LabSamples.scrolling), identifier: "lab.scroll").frame(height: 110)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        section("URLs", id: "lab.urls") {
                            LabTextView(content: .plain(LabSamples.urls), identifier: "lab.urls").frame(height: 90)
                        }
                        section("Email addresses", id: "lab.emails") {
                            LabTextView(content: .plain(LabSamples.emails), identifier: "lab.emails").frame(height: 90)
                        }
                    }
                    HStack(alignment: .top, spacing: 16) {
                        section("File paths", id: "lab.paths") {
                            LabTextView(content: .plain(LabSamples.paths), identifier: "lab.paths").frame(height: 90)
                        }
                        section("Postal address", id: "lab.address") {
                            LabTextView(content: .plain(LabSamples.address), identifier: "lab.address").frame(height: 90)
                        }
                    }
                    HStack(alignment: .top, spacing: 16) {
                        section("JSON", id: "lab.json") {
                            LabTextView(content: .plain(LabSamples.json + "\n\n" + LabSamples.prettyJSON), identifier: "lab.json", font: .monospacedSystemFont(ofSize: 12, weight: .regular)).frame(height: 120)
                        }
                        section("Arithmetic", id: "lab.math") {
                            LabTextView(content: .plain(LabSamples.arithmetic), identifier: "lab.math").frame(height: 120)
                        }
                    }
                    section("Misspelled words", id: "lab.spelling") {
                        LabTextView(content: .plain(LabSamples.misspelled), identifier: "lab.spelling").frame(height: 44)
                    }
                    section("Unicode, emoji, combining marks, RTL, CJK", id: "lab.unicode") {
                        LabTextView(content: .plain(LabSamples.international), identifier: "lab.unicode").frame(height: 150)
                    }
                    section("Very long text (\(LabSamples.veryLong.count.formatted()) characters — select all to test limits)", id: "lab.long") {
                        LabTextView(content: .plain(LabSamples.veryLong), identifier: "lab.long").frame(height: 90)
                    }
                    section("Secure field (Pluck must stay silent)", id: "lab.secure") {
                        SecureField("Password", text: $secret)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("lab.secure")
                    }
                }
                .padding(20)
            }
        }
        .overlay(alignment: .topLeading) { edge("Top-left edge text", "lab.edge.tl").padding(.top, 44) }
        .overlay(alignment: .topTrailing) { edge("Top-right edge text", "lab.edge.tr").padding(.top, 44) }
        .overlay(alignment: .bottomLeading) { edge("Bottom-left edge text", "lab.edge.bl") }
        .overlay(alignment: .bottomTrailing) { edge("Bottom-right edge text", "lab.edge.br") }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button("Next Display") { WindowPlacement.moveToNextDisplay() }
                .disabled(NSScreen.screens.count < 2)
            Divider().frame(height: 16)
            Button("↖︎") { WindowPlacement.snap(to: .topLeft) }.help("Snap to top-left")
            Button("↗︎") { WindowPlacement.snap(to: .topRight) }.help("Snap to top-right")
            Button("↙︎") { WindowPlacement.snap(to: .bottomLeft) }.help("Snap to bottom-left")
            Button("↘︎") { WindowPlacement.snap(to: .bottomRight) }.help("Snap to bottom-right")
            Button("Center") { WindowPlacement.snap(to: .center) }
            Divider().frame(height: 16)
            Button("Freeze 5 s") {
                // Simulates a hung app: blocks the main thread so Accessibility requests time out.
                Thread.sleep(forTimeInterval: 5)
            }
            .help("Block Selection Lab’s main thread for five seconds")
            .accessibilityIdentifier("lab.freeze")
            Spacer()
            Text(WindowPlacement.displaySummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func section<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func edge(_ text: String, _ id: String) -> some View {
        EdgeLabel(text: text, identifier: id)
            .fixedSize()
            .padding(4)
            .background(.yellow.opacity(0.18))
    }
}
