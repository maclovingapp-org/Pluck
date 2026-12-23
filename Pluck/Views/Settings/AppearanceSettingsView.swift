import SwiftUI

struct AppearanceSettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    private var store: ConfigurationStore { environment.configurationStore }

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: store.binding(\.appearance.colorScheme)) {
                    ForEach(ColorSchemePreference.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("Accent") {
                    HStack(spacing: 8) {
                        ForEach(AccentChoice.allCases) { choice in
                            AccentSwatch(choice: choice, isSelected: store.configuration.appearance.accent == choice) {
                                store.update { $0.appearance.accent = choice }
                            }
                        }
                    }
                }

                Toggle(isOn: store.binding(\.appearance.reducesAnimation)) {
                    Text("Reduce Pluck animations")
                    Text("Replaces the strip’s unfolding and morphing with a short fade. Pluck also follows Reduce Motion and Reduce Transparency in System Settings.")
                }
            } footer: {
                Text("Pluck uses system materials and semantic colors, so contrast adapts to Increase Contrast and your appearance automatically. Themes that lower contrast aren’t offered.")
                    .foregroundStyle(.secondary)
            }

            Section("Preview") {
                AppearancePreviewGallery(
                    metrics: QuickStripMetrics.forSize(store.configuration.general.interfaceSize),
                    accent: store.configuration.appearance.accent.color,
                    colorScheme: store.configuration.appearance.colorScheme
                )
                .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 460, idealHeight: 620)
    }
}

private struct AccentSwatch: View {
    let choice: AccentChoice
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(choice.color.gradient)
                .frame(width: 18, height: 18)
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                }
                .padding(3)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(Color.primary.opacity(0.75), lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(choice.title)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Renders the strip over light, dark and visually busy backdrops so legibility can be
/// checked before it appears over real documents.
private struct AppearancePreviewGallery: View {
    let metrics: QuickStripMetrics
    let accent: Color
    let colorScheme: ColorSchemePreference

    private var sampleActions: ResolvedActions {
        let strip: [BuiltInAction] = [.copy, .cut, .searchWeb, .lookUp, .titleCase]
        return ResolvedActions(
            strip: strip.map { ResolvedAction(descriptor: ActionRegistry.descriptor(for: $0)) },
            shelf: [ShelfGroup(id: "more", title: "More", actions: [ResolvedAction(descriptor: ActionRegistry.descriptor(for: .share))])]
        )
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { tiles }
            VStack(spacing: 10) { tiles }
        }
    }

    @ViewBuilder
    private var tiles: some View {
        PreviewTile(title: "Document", backdrop: .paper, actions: sampleActions, metrics: metrics, accent: accent, scheme: scheme(default: .light))
        PreviewTile(title: "Code", backdrop: .night, actions: sampleActions, metrics: metrics, accent: accent, scheme: scheme(default: .dark))
        PreviewTile(title: "Busy", backdrop: .busy, actions: sampleActions, metrics: metrics, accent: accent, scheme: scheme(default: nil))
    }

    private func scheme(default fallback: ColorScheme?) -> ColorScheme? {
        switch colorScheme {
        case .light: .light
        case .dark: .dark
        case .system: fallback
        }
    }
}

private struct PreviewTile: View {
    enum Backdrop {
        case paper, night, busy
    }

    let title: String
    let backdrop: Backdrop
    let actions: ResolvedActions
    let metrics: QuickStripMetrics
    let accent: Color
    let scheme: ColorScheme?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                background
                VStack(spacing: 10) {
                    QuickStripPreview(actions: actions, metrics: metrics, accent: accent, highlightedIndex: 0)
                        .fixedSize()
                        .scaleEffect(0.52)
                        .frame(width: 160, height: metrics.stripHeight * 0.52)
                    sampleText
                }
                .padding(.vertical, 10)
            }
            .frame(minWidth: 168, maxWidth: .infinity, minHeight: 104)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
            .environment(\.colorScheme, scheme ?? .light)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) preview")
    }

    @ViewBuilder
    private var background: some View {
        switch backdrop {
        case .paper:
            Color(red: 0.98, green: 0.97, blue: 0.94)
        case .night:
            Color(red: 0.11, green: 0.12, blue: 0.15)
        case .busy:
            Canvas { context, size in
                let colors: [Color] = [.orange, .pink, .teal, .indigo, .yellow, .green, .purple]
                for index in 0..<42 {
                    let x = CGFloat((index * 37) % Int(max(size.width, 1)))
                    let y = CGFloat((index * 53) % Int(max(size.height, 1)))
                    let rect = CGRect(x: x - 20, y: y - 20, width: 60, height: 40)
                    context.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(colors[index % colors.count].opacity(0.85)))
                }
            }
            .background(Color.white)
        }
    }

    private var sampleText: some View {
        Text("Pluck the \(Text("perfect").bold()) word.")
            .font(.system(size: 12))
            .foregroundStyle(backdrop == .night ? Color.white.opacity(0.85) : Color.black.opacity(0.8))
    }
}
