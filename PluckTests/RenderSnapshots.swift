import AppKit
import SwiftUI
import Testing
@testable import MaclovingOnboarding
@testable import Pluck

/// Renders new interface pieces offscreen to PNGs for visual review. Opt-in:
/// `TEST_RUNNER_PLUCK_RENDER_DIR=/path xcodebuild … test -only-testing:PluckTests/RenderSnapshots`.
@Suite("Render snapshots", .enabled(if: ProcessInfo.processInfo.environment["PLUCK_RENDER_DIR"] != nil))
@MainActor
struct RenderSnapshots {
    private var directory: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PLUCK_RENDER_DIR"]!) }

    private func render<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false) throws {
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: directory.appending(path: "\(name).png"))
    }

    @Test func previewCard() throws {
        let model = QuickStripModel()
        let original = "Hey, just wanted to let you know that teh report is gonna be late cause I dont have the numbers yet."
        let output = "I wanted to let you know that the report will be delayed because I don’t have the numbers yet."
        var preview = RewritePreview(task: .professional, original: original, canReplace: true)
        preview.output = output
        preview.isStreaming = false
        preview.segments = TextDiff.segments(from: original, to: output)
        preview.changeCount = TextDiff.changeCount(preview.segments)
        model.rewrite = preview
        let size = QuickStripLayout.rewriteCardSize(preview, metrics: .standard)
        for dark in [false, true] {
            let card = VStack(alignment: .leading, spacing: 6) {
                QuickStripMessageView(
                    feedback: nil,
                    result: ResultCard(symbol: preview.task.symbol, title: "Professional", detail: "\(preview.changeCount) changes", followUps: [
                        FollowUp(id: "retry", title: "Try Again", symbol: "arrow.clockwise", command: .retryRewrite),
                        FollowUp(id: "copy", title: "Copy", symbol: "doc.on.doc", command: .copyRewrite),
                        FollowUp(id: "replace", title: "Replace", symbol: nil, command: .applyRewrite, isPrimary: true),
                    ]),
                    confirmation: nil, followUps: [
                        FollowUp(id: "retry", title: "Try Again", symbol: "arrow.clockwise", command: .retryRewrite),
                        FollowUp(id: "copy", title: "Copy", symbol: "doc.on.doc", command: .copyRewrite),
                        FollowUp(id: "replace", title: "Replace", symbol: nil, command: .applyRewrite, isPrimary: true),
                    ],
                    highlightedFollowUp: nil, metrics: .standard, accent: .accentColor, onFollowUp: { _ in }
                )
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 14).fill(.background))
                RewriteCardView(model: model, preview: preview, metrics: .standard, accent: .accentColor)
                    .frame(width: size.width, height: size.height)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.background))
            }
            .padding(12)
            .background(Color.gray.opacity(0.35))
            try render(card, size: CGSize(width: size.width + 24, height: size.height + 80), name: dark ? "preview-dark" : "preview-light", dark: dark)
        }
    }

    @Test func composerAndBubble() throws {
        let model = QuickStripModel()
        var preview = RewritePreview(task: .custom(""), original: "milk eggs bread", canReplace: true)
        preview.isStreaming = false
        preview.isComposingInstruction = true
        model.rewrite = preview
        let size = QuickStripLayout.rewriteCardSize(preview, metrics: .standard)
        try render(RewriteCardView(model: model, preview: preview, metrics: .standard, accent: .accentColor)
            .frame(width: size.width, height: size.height).background(.white), size: size, name: "composer")

        let bubble = PredictionBubbleModel()
        bubble.text = "back to me"
        bubble.acceptHint = "⌥⇥"
        bubble.isVisible = true
        try render(PredictionBubbleView(model: bubble).background(Color.gray.opacity(0.3)), size: CGSize(width: 220, height: 44), name: "bubble")
    }

    @Test func ghostText() throws {
        for dark in [false, true] {
            let field = NSView(frame: CGRect(x: 0, y: 0, width: 460, height: 40))
            field.wantsLayer = true
            field.layer?.backgroundColor = (dark ? NSColor(white: 0.12, alpha: 1) : NSColor.white).cgColor
            let typed = NSTextField(labelWithString: "Thanks for getting")
            typed.font = .systemFont(ofSize: 15)
            typed.textColor = dark ? .white : .black
            typed.frame = CGRect(x: 10, y: 10, width: 140, height: 20)
            typed.sizeToFit()
            field.addSubview(typed)
            let ghost = GhostTextView(frame: CGRect(x: typed.frame.maxX - 2, y: typed.frame.minY, width: 200, height: typed.frame.height))
            ghost.text = " back to me"
            ghost.hint = "⇥"
            ghost.font = .systemFont(ofSize: 15)
            ghost.hintFont = .systemFont(ofSize: 10.5, weight: .semibold)
            field.addSubview(ghost)
            let rep = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
            field.cacheDisplay(in: field.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: directory.appending(path: dark ? "ghost-dark.png" : "ghost-light.png"))
        }
    }

    /// Every Settings category, light and dark, at the window's default size. Offscreen, so
    /// the sidebar material draws flat; layout, type and alignment are what this checks.
    @Test func settingsPanes() throws {
        let environment = AppEnvironment.shared
        let navigation = environment.navigator.navigation
        let original = navigation.selectedPane
        defer { navigation.selectedPane = original }
        for pane in SettingsPane.allCases {
            navigation.selectedPane = pane
            for dark in [false, true] {
                try render(
                    SettingsRootView()
                        .environment(environment)
                        .environment(navigation)
                        .environment(\.settingsUndoManager, nil),
                    size: SettingsMetrics.windowSize,
                    name: "settings-\(pane.rawValue)-\(dark ? "dark" : "light")",
                    dark: dark
                )
            }
        }
    }

    /// Every onboarding page, light and dark, drawn offscreen from the template's own window
    /// (never ordered on screen, so nothing takes focus). Glass and the window material draw
    /// flat here, as in the kit's own snapshots.
    @Test func onboardingPages() throws {
        let environment = AppEnvironment.shared
        let pages = PluckOnboarding.pages(environment: environment)
        for (index, page) in pages.enumerated() {
            for dark in [false, true] {
                let flow = OnboardingFlow(pages: pages, startAt: index)
                let window = OnboardingWindowController.makeWindow(flow: flow, style: .native, live: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                let frameView = try #require(window.contentView?.superview)
                frameView.layoutSubtreeIfNeeded()
                let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                let name = String(format: "onboarding-%02d-%@-%@", index + 1, page.id, dark ? "dark" : "light")
                try #require(rep.representation(using: .png, properties: [:])).write(to: directory.appending(path: "\(name).png"))
            }
        }
    }
}
