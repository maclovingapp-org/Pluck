import MaclovingKit
import SwiftUI

struct AboutSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(SettingsNavigation.self) private var navigation
    @State private var isShowingAcknowledgements = false

    private var readmeURL: URL? {
        Bundle.main.url(forResource: "README", withExtension: "md")
    }

    var body: some View {
        @Bindable var navigation = navigation
        Form {
            Section {
                // The shared Macloving About window shows the icon, version, copyright and links;
                // Settings doesn't repeat them.
                LabeledContent {
                    Button("About Pluck") { MaclovingAbout.show() }
                } label: {
                    Text("About Pluck")
                    Text("Version, copyright and links to the Macloving website.")
                }
            }

            Section {
                LabeledContent("Location") {
                    HStack {
                        Text(Bundle.main.bundleURL.path)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(Bundle.main.bundleURL.path)
                        Button("Reveal", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                    }
                }
                LabeledContent("Help") {
                    HStack {
                        if let readmeURL {
                            Button("Open README") { NSWorkspace.shared.open(readmeURL) }
                        }
                        Button("Pluck Help") { navigation.isShowingHelp = true }
                    }
                }
            }

            Section("Acknowledgements") {
                LabeledContent {
                    Button("Acknowledgements…") { isShowingAcknowledgements = true }
                } label: {
                    Text("Open-source software")
                    Text("Harper for grammar checking, Apple’s MLX for the Qwen prediction engine, Hugging Face’s tokenizers and Sparkle for updates. All permissively licensed.")
                }
            }

            if let macloving = environment.macloving {
                UpdateControls(macloving: macloving)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 400, idealHeight: 440)
        .sheet(isPresented: $isShowingAcknowledgements) {
            AcknowledgementsSheet()
        }
        .sheet(isPresented: $navigation.isShowingHelp) {
            HelpSheet()
        }
    }
}

/// Check for Updates, the beta channel and Report a Problem, from MaclovingKit. Pluck lives in the
/// menu bar, so these sit in Settings as well as in its menu.
private struct UpdateControls: View {
    let macloving: Macloving
    @ObservedObject private var updates: MaclovingUpdates

    init(macloving: Macloving) {
        self.macloving = macloving
        updates = macloving.updates
    }

    var body: some View {
        Section {
            LabeledContent("Updates") {
                Button("Check for Updates…") { updates.checkForUpdates() }
            }
            Toggle("Get Beta Updates", isOn: $updates.betaUpdates)
            LabeledContent("Feedback") {
                Button("Report a Problem…") { NSWorkspace.shared.open(macloving.baseURL.appendingPathComponent("support")) }
            }
        } footer: {
            Text("Updates come from macloving.app. Pluck has no accounts, analytics or tracking.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Concise in-app help.
struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Pluck Help").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HelpTopic(title: "Using the Quick Strip", text: "Select text with the pointer — drag, double-click or Shift-click — and the Quick Strip appears beside it. Click an action, or click ••• to open the Action Shelf with everything else. The strip hides when you click elsewhere, scroll, type or move away.")
                    HelpTopic(title: "Keyboard control", text: "Press ⌃⌘P (or your shortcut) to show the strip for the current selection. ← → move between actions, ↑ or ↓ opens the shelf in the direction it grows, Return runs the highlighted action, Escape closes. With nothing selected in editable text, the shortcut offers Paste actions.")
                    HelpTopic(title: "When an app doesn’t cooperate", text: "Some apps don’t share their selection with assistive technology. The shortcut then briefly copies the selection to read it and restores your clipboard. If an app shares the text but not its position, the strip appears near the pointer.")
                    HelpTopic(title: "Customizing actions", text: "Settings › Action Deck controls which actions appear and in what order. The first five eligible top-level actions fill the strip. Stacks become labeled groups in the shelf. Add web searches, URL actions, wrappers, transformations or Shortcuts with +.")
                    HelpTopic(title: "Per-app behavior", text: "Settings › Profiles gives apps their own decks, excludes apps entirely and hides the strip for matching window titles. Use Pause in the menu-bar menu for a quick break.")
                    HelpTopic(title: "Accessibility permission", text: "Pluck needs Accessibility access to read selections. If Pluck stops appearing after an update or rebuild, open Settings › Privacy and use Reset Pluck’s Entry, then allow Pluck again.")
                }
                .padding(18)
            }
        }
        .frame(width: 520, height: 520)
    }
}

private struct HelpTopic: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The bundled list of third-party components and their licences.
private struct AcknowledgementsSheet: View {
    @Environment(\.dismiss) private var dismiss

    private var text: String {
        Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Acknowledgements are missing from this build."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Acknowledgements").font(.title2.weight(.semibold))
            ScrollView {
                Text(verbatim: text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
    }
}
