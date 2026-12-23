import SwiftUI
import UniformTypeIdentifiers

/// Settings › Privacy: live permission status, data handling and local diagnostics.
struct PrivacySettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var confirmingReset = false
    @State private var exportMessage: String?

    private var permissions: PermissionStore { environment.permissionStore }
    private var diagnostics: DiagnosticsStore { environment.diagnosticsStore }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    PermissionStatusBadge(isGranted: permissions.isGranted, isStale: permissions.isLikelyStale)
                } label: {
                    Text("Accessibility")
                    Text("Lets Pluck read the text you select and where it is on screen.")
                }
                if !permissions.isGranted {
                    HStack {
                        Button("Request Access") { permissions.requestAccess() }
                        Button("Open Accessibility Settings") { permissions.openAccessibilitySettings() }
                    }
                    PermissionTroubleshootingView()
                } else {
                    Button("Open Accessibility Settings") { permissions.openAccessibilitySettings() }
                }
                LabeledContent("Input Monitoring", value: "Not needed")
                LabeledContent("Screen Recording", value: "Never requested")
                LabeledContent("Automation", value: "Never requested")
                LabeledContent("Files, Contacts, Location, Camera, Microphone", value: "Never requested")
            } header: {
                Text("Permissions")
            } footer: {
                Text("Accessibility is the only permission Pluck needs. It observes selection changes through Accessibility and never installs a keyboard tap, so Input Monitoring isn’t required. Pluck isn’t sandboxed so that it can read other apps’ selections, and it has no network or file entitlements to ask for. If macOS ever shows any other request from Pluck, decline it.")
                    .foregroundStyle(.secondary)
            }

            Section("How Pluck Handles Your Text") {
                PrivacyPoint(symbol: "lock.shield", text: "Selected text stays in memory only while the strip is open. It is never logged or included in diagnostics, and never saved unless you let the style memory learn from it.")
                PrivacyPoint(symbol: "cpu", text: "Transformations, counts, JSON formatting and calculations run on this Mac.")
                PrivacyPoint(symbol: "apple.intelligence", text: "Apple Intelligence features use the on-device model through Apple’s Foundation Models framework. Proofreading, rewriting, spelling checks and predictions never leave this Mac.")
                PrivacyPoint(symbol: "text.cursor", text: "Next-word prediction (off unless you turn it on) reads only the text just before the cursor, after you pause typing, and forgets it once the suggestion is shown.")
                PrivacyPoint(symbol: "brain", text: "The style memory (Settings › Intelligence) keeps personal words, corrections, phrases and tone preferences encrypted on this Mac, excluded from backups. You can see, delete or clear every entry.")
                PrivacyPoint(symbol: "arrow.up.forward.square", text: "Text leaves Pluck only when you choose an action that sends it — Search, Maps, Share, Mail, a web action or a Shortcut. Those actions are marked with an arrow.")
                PrivacyPoint(symbol: "doc.on.clipboard", text: "When Pluck borrows the clipboard to paste a result, it restores your clipboard afterwards unless you copied something new in the meantime.")
                PrivacyPoint(symbol: "eye.slash", text: "Pluck stays silent in password fields, password managers and while your Mac is locked.")
                PrivacyPoint(symbol: "network.slash", text: "No accounts, analytics or telemetry. The only network request Pluck makes itself is the optional Qwen model download, which you start in Settings › Intelligence; it fetches Qwen’s official files and sends nothing about you or your text.")
            }

            Section {
                LabeledContent("Recorded events", value: "\(diagnostics.events.count)")
                if let summary = diagnostics.latencySummary {
                    LabeledContent("Strip presentation", value: String(format: "median %.0f ms · 95th %.0f ms (%d)", summary.median, summary.p95, summary.samples))
                }
                if !diagnostics.compatibility.isEmpty {
                    DisclosureGroup("Compatibility seen this session") {
                        ForEach(diagnostics.compatibility.sorted(by: { $0.key < $1.key }), id: \.key) { bundle, level in
                            HStack {
                                AppIconView(bundleIdentifier: bundle, size: 16)
                                Text(bundle).font(.callout)
                                Spacer()
                                Text(level.title).font(.callout).foregroundStyle(.secondary)
                            }
                            .help(level.detail)
                        }
                    }
                }
                HStack {
                    Button("Export Redacted Diagnostics…", action: export)
                    Spacer()
                    Button("Reset Diagnostics…", role: .destructive) { confirmingReset = true }
                }
                if let exportMessage {
                    Text(exportMessage).font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Diagnostics stay on this Mac. They record timings, permission changes, error categories and app identifiers, and redact text, URLs, file paths, email addresses and window titles.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 540, idealWidth: 620, minHeight: 480, idealHeight: 660)
        .confirmationDialog("Reset local diagnostics?", isPresented: $confirmingReset) {
            Button("Reset Diagnostics", role: .destructive) { diagnostics.reset() }
        } message: {
            Text("This removes all recorded diagnostic events from this Mac.")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Pluck Diagnostics.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try diagnostics.exportData().write(to: url, options: .atomic)
            exportMessage = "Saved redacted diagnostics."
        } catch {
            exportMessage = "Couldn’t save the file."
        }
    }
}

private struct PrivacyPoint: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
    }
}

/// Recovery steps for missing or stale Accessibility access.
struct PermissionTroubleshootingView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isExpanded = false

    private var permissions: PermissionStore { environment.permissionStore }

    var body: some View {
        DisclosureGroup("Pluck is already switched on in System Settings?", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("After Pluck is rebuilt or moved, macOS can keep an old entry that no longer matches this copy. Remove the old entry and allow Pluck again:")
                    .fixedSize(horizontal: false, vertical: true)
                Text("1. Click Reset Pluck’s Entry below, then allow Pluck when asked.\n2. Or, in System Settings › Privacy & Security › Accessibility, select Pluck, click −, then add Pluck again with +.")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(permissions.isResetting ? "Resetting…" : "Reset Pluck’s Entry") {
                        Task { await permissions.resetPermissionEntry() }
                    }
                    .disabled(permissions.isResetting)
                    Button("Show Pluck in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
                if let message = permissions.lastResetMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        }
        .onAppear { isExpanded = permissions.isLikelyStale }
    }
}
