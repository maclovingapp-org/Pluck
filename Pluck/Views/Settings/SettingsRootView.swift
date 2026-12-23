import AppKit
import SwiftUI

/// Point values for the Settings window (the Macloving compact sidebar scale).
enum SettingsMetrics {
    static let sidebarWidth: CGFloat = 200
    /// Clearance below the traffic lights before the search field.
    static let trafficLightsInset: CGFloat = 40
    static let sidebarInset: CGFloat = 12
    static let rowHeight: CGFloat = 28
    static let rowLabelSize: CGFloat = 13
    static let rowSymbolSize: CGFloat = 14
    static let rowIconColumn: CGFloat = 18
    static let rowIconGap: CGFloat = 8
    static let rowCorner: CGFloat = 8
    /// The page title's leading inset, matching the grouped forms' section edge.
    static let contentInset: CGFloat = 20
    static let titleTop: CGFloat = 18
    /// Forms stay readable on wide windows; the Action Deck organizer uses the full width.
    static let readableWidth: CGFloat = 680
    static let contentMinWidth: CGFloat = 700
    static let windowSize = CGSize(width: sidebarWidth + 760, height: 660)
}

/// Settings: a compact category sidebar with working search, and the selected pane under
/// a leading page title.
struct SettingsRootView: View {
    @Environment(SettingsNavigation.self) private var navigation
    @State private var search = ""
    @State private var focusSearch = 0

    private var matches: [SettingsPane] { SettingsPane.matching(search) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: SettingsMetrics.sidebarWidth)
                .frame(maxHeight: .infinity)
                .background(SidebarMaterial())
            Divider()
            detail
                .frame(minWidth: SettingsMetrics.contentMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .frame(minHeight: 520)
        .background {
            // ⌘F reaches the search field, as in other Settings windows.
            Button("Find") { focusSearch += 1 }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
        .onChange(of: search) {
            // Keep a visible match selected while searching.
            if let first = matches.first, !matches.contains(navigation.selectedPane) {
                navigation.selectedPane = first
            }
        }
        .onChange(of: navigation.selectedPane) { _, pane in
            UserDefaults.standard.set(pane.rawValue, forKey: "SettingsLastPane")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        @Bindable var navigation = navigation
        return VStack(alignment: .leading, spacing: 10) {
            SettingsSearchField(text: $search, focusRequest: focusSearch) {
                if let first = matches.first { navigation.selectedPane = first }
            }
            .frame(height: 28)
            .padding(.horizontal, SettingsMetrics.sidebarInset)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { pane in
                        SettingsSidebarRow(
                            title: pane.title,
                            symbol: pane.symbol,
                            isSelected: navigation.selectedPane == pane
                        ) {
                            navigation.selectedPane = pane
                        }
                    }
                    if matches.isEmpty {
                        Text("Nothing matches “\(search)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, SettingsMetrics.sidebarInset)
                .padding(.bottom, SettingsMetrics.sidebarInset)
            }
            .scrollIndicators(.never)
            .focusable()
            .onKeyPress(.downArrow) { move(by: 1) }
            .onKeyPress(.upArrow) { move(by: -1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Settings categories")
        }
        .padding(.top, SettingsMetrics.trafficLightsInset)
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        let index = matches.firstIndex(of: navigation.selectedPane) ?? -1
        navigation.selectedPane = matches[min(matches.count - 1, max(0, index + offset))]
        return .handled
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        let pane = navigation.selectedPane
        if matches.isEmpty {
            ContentUnavailableView(
                "No Matching Settings",
                systemImage: "magnifyingglass",
                description: Text("Try another word, such as shortcut, grammar or website.")
            )
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(pane.title)
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, SettingsMetrics.contentInset)
                    .padding(.top, SettingsMetrics.titleTop)
                    .padding(.bottom, pane == .actionDeck ? 10 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsPaneView(pane: pane)
                    .frame(maxWidth: pane.usesReadableWidth ? SettingsMetrics.readableWidth : .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(pane)
            }
        }
    }
}

/// One category row at the compact Macloving sidebar scale: 13 pt label, 14 pt symbol in an
/// 18 pt column, 8 pt gap, 28 pt rows, 8 pt selection corners. The selection uses the system
/// accent while the window is key and turns grey when it isn't, like a native sidebar.
struct SettingsSidebarRow: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.controlActiveState) private var activeState
    @State private var isHovered = false

    private var isActive: Bool { activeState == .key || activeState == .active }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SettingsMetrics.rowIconGap) {
                Image(systemName: symbol)
                    .font(.system(size: SettingsMetrics.rowSymbolSize))
                    .frame(width: SettingsMetrics.rowIconColumn)
                    .foregroundStyle(isSelected && isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: SettingsMetrics.rowLabelSize, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected && isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: SettingsMetrics.rowHeight)
            .background(background, in: RoundedRectangle(cornerRadius: SettingsMetrics.rowCorner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.rowCorner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var background: Color {
        if isSelected {
            return isActive ? Color(nsColor: .controlAccentColor) : Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        }
        return isHovered ? Color(nsColor: .quaternaryLabelColor) : .clear
    }
}

/// The translucent sidebar surface, matching other Mac Settings windows.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The native search field (clear button, Escape clears, ⌘F focuses it).
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    /// Bumped to move keyboard focus into the field.
    var focusRequest: Int
    var onSubmit: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.controlSize = .regular
        field.setAccessibilityLabel("Search settings")
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            field.window?.makeFirstResponder(field)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SettingsSearchField
        var lastFocusRequest: Int

        init(parent: SettingsSearchField) {
            self.parent = parent
            lastFocusRequest = parent.focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), !parent.text.isEmpty {
                parent.text = ""
                (control as? NSSearchField)?.stringValue = ""
                return true
            }
            return false
        }
    }
}

extension SettingsPane {
    /// The Action Deck organizer fills the window; forms keep a readable width.
    var usesReadableWidth: Bool { self != .actionDeck }

    /// Words people might search for, taken from each pane's settings.
    var keywords: [String] {
        switch self {
        case .general:
            ["enable", "appear automatically", "pointer", "shortcut", "hot key", "keyboard", "placement", "interface size",
             "search engine", "search web", "spelling", "language", "open at login", "login items", "dock icon", "menu bar icon"]
        case .actionDeck:
            ["actions", "quick strip", "action shelf", "stack", "order", "reorder", "custom action", "web search", "open url",
             "wrap", "transform", "shortcuts", "restore defaults", "undo", "redo"]
        case .profiles:
            ["app decks", "per app", "excluded apps", "exclude", "websites", "window title rules", "pause", "resume"]
        case .intelligence:
            ["apple intelligence", "writing", "rewrite", "tone", "grammar", "harper", "prediction", "next word", "qwen",
             "model", "download", "accept suggestion", "tab", "style memory", "personal words", "learn"]
        case .appearance:
            ["accent", "color", "colour", "dark", "light", "appearance", "animations", "reduce motion", "preview"]
        case .privacy:
            ["accessibility", "permission", "access", "diagnostics", "export", "reset", "text handling", "screen recording",
             "input monitoring"]
        case .about:
            ["about", "version", "updates", "check for updates", "beta", "help", "readme", "acknowledgements", "licenses",
             "report a problem", "feedback", "location"]
        }
    }

    /// Panes whose title or keywords contain the query, in sidebar order.
    static func matching(_ query: String) -> [SettingsPane] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return allCases }
        return allCases.filter { pane in
            pane.title.lowercased().contains(query) || pane.keywords.contains { $0.contains(query) }
        }
    }
}
