import MaclovingOnboarding
import SwiftUI

/// Pluck's first-run onboarding, built on the shared MaclovingOnboarding template: what
/// Pluck does, the Accessibility permission, the shortcut, and how to start. The template
/// draws the window, the real app icon, keyboard handling (Return, Esc, ⌘[), VoiceOver,
/// showing once and the Help › Welcome to Pluck item.
@MainActor
enum PluckOnboarding {
    /// Bump when the pages change enough that everyone should see them again.
    static let version = 2

    @OnboardingBuilder
    static func pages(environment: AppEnvironment) -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Pluck",
            message: "Select text in any app and Pluck shows the actions that fit it, right beside the words.",
            items: [
                OnboardingItem(symbol: "text.cursor", title: "Actions for what you selected",
                               detail: "Copy, search, change case, format JSON, calculate, fix spelling and more."),
                OnboardingItem(symbol: "lock", title: "Stays on your Mac",
                               detail: "Pluck reads the selection only to run the action you choose."),
            ]
        ) {
            OnboardingStripIllustration()
        }
        OnboardingPage.permission(.accessibility(
            reason: "Pluck needs Accessibility to read the text you select, place the strip beside it and put the result back."
        ))
        OnboardingPage.shortcut(
            title: "Use it from the keyboard",
            message: "Press the shortcut to show the strip for the selected text. The arrow keys move, Return runs an action and Esc closes it.",
            keys: environment.shortcutKeyCaps(environment.configurationStore.configuration.general.hotKey)
        ) {
            OnboardingShortcutRecorder()
                .environment(environment)
        }
        OnboardingPage.done(
            title: "You’re ready",
            message: "Select some text in any app to see the Quick Strip.",
            items: [
                OnboardingItem(symbol: "menubar.rectangle", title: "Pluck lives in the menu bar",
                               detail: "Pause it, open Settings or quit from there."),
                OnboardingItem(symbol: "hand.raised", title: "Turn it off where you like",
                               detail: "Exclude apps and websites in Settings › Profiles."),
            ],
            finishTitle: "Start Using Pluck"
        )
    }
}

/// The app's own shortcut recorder, so the shortcut can be changed on the page.
private struct OnboardingShortcutRecorder: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let store = environment.configurationStore
        ShortcutRecorder(
            combination: store.configuration.general.hotKey,
            displayString: environment.shortcutDisplayString,
            onChange: { combination in store.update { $0.general.hotKey = combination } },
            onRecordingChange: { recording in
                if recording { environment.suspendHotKey() } else { environment.registerHotKey() }
            },
            conflicts: [
                (store.configuration.intelligence.acceptAllHotKey, "Accept suggestion"),
                (store.configuration.intelligence.acceptWordHotKey, "Accept next word only"),
            ].compactMap { combination, name in combination.map { ($0, name) } }
        )
    }
}

/// A small piece of Pluck's real interface: the Quick Strip above a selected word.
private struct OnboardingStripIllustration: View {
    private var actions: ResolvedActions {
        let strip: [BuiltInAction] = [.copy, .cut, .searchWeb, .lookUp, .titleCase]
        return ResolvedActions(
            strip: strip.map { ResolvedAction(descriptor: ActionRegistry.descriptor(for: $0)) },
            shelf: [ShelfGroup(id: "more", title: "More", actions: [ResolvedAction(descriptor: ActionRegistry.descriptor(for: .share))])]
        )
    }

    var body: some View {
        VStack(spacing: 10) {
            QuickStripPreview(actions: actions, metrics: .standard, accent: .accentColor, highlightedIndex: nil)
                .fixedSize()
            Text("Meet me tomorrow at the station.")
                .font(.body)
                .foregroundStyle(.secondary)
                // Marks the selected word the strip belongs to.
                .background(alignment: .center) {
                    SelectedWordHighlight()
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The Quick Strip shown above a selected word")
    }
}

/// The selection colour behind “tomorrow” in the sample sentence.
private struct SelectedWordHighlight: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("Meet me ").hidden()
            Text("tomorrow").hidden()
                .background(RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: .selectedTextBackgroundColor)))
            Text(" at the station.").hidden()
        }
        .font(.body)
    }
}
