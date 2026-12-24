import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Connects selection monitoring, rules, the state machine, the panel and the action
/// executor. Every transition goes through `QuickStripStateMachine`; generation checks
/// guarantee that late callbacks cannot revive a strip for a selection that is gone.
@MainActor
final class QuickStripCoordinator: QuickStripIntents {
    private(set) var machine = QuickStripStateMachine()
    let model: QuickStripModel
    let panel: QuickStripPanelController

    private let monitor: SelectionMonitor
    private let configurationStore: ConfigurationStore
    private let permissions: PermissionStore
    private let rules: AppRuleStore
    private let diagnostics: DiagnosticsStore
    private let executor: ActionExecutor
    private let pasteboard: any PasteboardClient
    private let keystrokes: any KeystrokeSending
    private let spelling: any SpellingChecking
    private let screenLock: ScreenLockObserver
    private let intelligence: IntelligenceService?
    /// Harper's dialect for the spelling language, or nil when grammar checking is off or
    /// the language isn't English.
    var grammarDialect: () -> GrammarDialect? = { nil }

    private var snapshot: SelectionSnapshot?
    private var pendingConfirmation: ResolvedAction?
    private var captureStartedAt: ContinuousClock.Instant?
    private var resultTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var recheckTask: Task<Void, Never>?
    private var panelHiddenForAction = false
    /// Streams the preview card's rewrite.
    private var writingTask: Task<Void, Never>?
    /// Contextual spelling or background proofreading for the visible strip.
    private var assistTask: Task<Void, Never>?

    /// Called when the shortcut is pressed but Accessibility access is missing.
    var onNeedsPermission: (() -> Void)?

    init(
        model: QuickStripModel,
        panel: QuickStripPanelController,
        monitor: SelectionMonitor,
        configurationStore: ConfigurationStore,
        permissions: PermissionStore,
        rules: AppRuleStore,
        diagnostics: DiagnosticsStore,
        executor: ActionExecutor,
        pasteboard: any PasteboardClient,
        keystrokes: any KeystrokeSending,
        spelling: any SpellingChecking,
        screenLock: ScreenLockObserver,
        intelligence: IntelligenceService? = nil
    ) {
        self.model = model
        self.panel = panel
        self.monitor = monitor
        self.configurationStore = configurationStore
        self.permissions = permissions
        self.rules = rules
        self.diagnostics = diagnostics
        self.executor = executor
        self.pasteboard = pasteboard
        self.keystrokes = keystrokes
        self.spelling = spelling
        self.screenLock = screenLock
        self.intelligence = intelligence

        model.intents = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        monitor.onOutput = { [weak self] output in self?.handle(output) }
        monitor.shouldObserve = { [weak self] app in self?.shouldObserveAutomatically(app) ?? false }
        monitor.maximumSelectionLength = { [weak configurationStore] in
            configurationStore?.configuration.general.maximumSelectionLength ?? 50_000
        }
        monitor.needsWindowTitle = { [weak rules] app in rules?.needsWindowTitle(for: app.bundleIdentifier) ?? false }
        monitor.needsWebsiteHost = { [weak rules] in rules?.needsWebsiteHost ?? false }
    }

    private var configuration: PluckConfiguration { configurationStore.configuration }
    private var reducesMotion: Bool {
        configuration.appearance.reducesAnimation || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || DeveloperOverrides.reduceMotion
    }

    // MARK: - Operational state

    /// Reconciles the state machine with permission, the master switch and screen lock.
    func syncOperationalState() {
        // These reasons close the strip even while an action runs; a plain "superseded"
        // waits for the action, and nothing would hide the strip after it finished.
        if !permissions.isGranted {
            if machine.state.isOnScreen { dismissImmediately(.disabled) }
            send(.permissionRevoked)
            return
        }
        send(.permissionGranted)
        if !configuration.general.isEnabled || screenLock.isLocked {
            if machine.state.isOnScreen { dismissImmediately(screenLock.isLocked ? .screenLocked : .disabled) }
            send(.suspend)
        } else {
            send(.resume)
        }
    }

    private func shouldObserveAutomatically(_ app: SourceApplication) -> Bool {
        let general = configuration.general
        guard general.isEnabled, general.appearsAutomatically, !configurationStore.isPaused,
              permissions.isGranted, !screenLock.isLocked else { return false }
        return !rules.evaluator.isExcludedApplication(app.bundleIdentifier)
    }

    @discardableResult
    private func send(_ event: QuickStripEvent) -> Bool {
        let changed = machine.handle(event)
        model.state = machine.state
        return changed
    }

    // MARK: - Monitor output

    private func handle(_ output: SelectionMonitor.Output) {
        switch output {
        case .captureStarted(let generation):
            if machine.state.isOnScreen, machine.state.mode == .pointer {
                dismiss(.superseded, animated: false)
            }
            captureStartedAt = .now
            send(.selectionStarted(generation: generation))
        case .selectionReady(let snapshot, let captureDuration):
            Log.selection.debug("Selection captured in \(captureDuration.milliseconds, privacy: .public) ms")
            presentAutomatically(snapshot)
        case .captureEnded(let generation, let outcome):
            send(.selectionUnavailable(generation: generation))
            switch outcome {
            case .suppressed(let reason):
                diagnostics.record(.selectionSuppressed, bundleIdentifier: monitor.activeApplication?.bundleIdentifier, reason.rawValue)
            case .unsupported(let reason):
                diagnostics.record(.captureFailed, bundleIdentifier: monitor.activeApplication?.bundleIdentifier, reason.rawValue)
                if reason == .notTrusted { permissions.refresh() }
            default:
                break
            }
        case .pointerDown(let point):
            if machine.state.isOnScreen, !panel.contains(screenPoint: point) {
                dismiss(.clickOutside)
            }
        case .pointerMoved(let point):
            // People read the preview card; drifting away must not close it.
            guard machine.state.isOnScreen, model.rewrite == nil, let tolerance = configuration.general.pointerAwayDismissal.tolerance else { return }
            if panel.distance(from: point) > tolerance {
                dismiss(.pointerAway)
            }
        case .scrolled:
            if machine.state.isOnScreen { dismiss(.scroll) }
        case .keyPressed(let keyCode, _):
            guard machine.state.isOnScreen else { return }
            dismiss(Int(keyCode) == kVK_Escape ? .escape : .typing)
        case .selectionChangedInSource:
            scheduleRecheck(reason: .selectionChanged)
        case .focusChanged:
            // The click that makes a selection often moves focus too, and the notification
            // can arrive after the strip appears. Re-read before deciding.
            if machine.state.isOnScreen, snapshot?.origin == .accessibility { scheduleRecheck(reason: .focusChanged) }
        case .anchorInvalidated:
            if snapshot?.origin == .accessibility { dismiss(.anchorInvalidated) }
        case .targetDisappeared:
            dismiss(.targetDisappeared)
        case .applicationChanged:
            if snapshot?.origin != nil, case .local = snapshot!.origin { return }
            dismiss(.applicationChanged)
        case .compatibilityObserved(let bundle, let level):
            diagnostics.observeCompatibility(level, bundleIdentifier: bundle)
        }
    }

    private func scheduleRecheck(reason: DismissReason) {
        guard let snapshot, snapshot.origin == .accessibility else { return }
        switch machine.state {
        case .visiblePointerMode, .visibleKeyboardMode, .expandedShelf:
            break
        default:
            return
        }
        recheckTask?.cancel()
        recheckTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self, !Task.isCancelled else { return }
            let result = await monitor.recheck(snapshot)
            guard !Task.isCancelled, self.snapshot?.generation == snapshot.generation else { return }
            switch result {
            case .cleared: dismiss(reason == .focusChanged ? .focusChanged : .selectionCleared)
            case .changed: dismiss(reason)
            case .unknown: if reason == .focusChanged { dismiss(.focusChanged) }
            case .unchanged: break
            }
        }
    }

    // MARK: - Presentation

    private func presentAutomatically(_ snapshot: SelectionSnapshot) {
        guard shouldObserveAutomatically(snapshot.source) else {
            Log.panel.debug("Automatic presentation declined by settings or permission")
            send(.selectionUnavailable(generation: snapshot.generation))
            return
        }
        switch rules.decision(for: snapshot.source.bundleIdentifier, windowTitle: snapshot.windowTitle, websiteHost: snapshot.websiteHost) {
        case .excluded(let reason):
            diagnostics.record(.selectionSuppressed, bundleIdentifier: snapshot.source.bundleIdentifier, reason.rawValue)
            send(.selectionUnavailable(generation: snapshot.generation))
        case .allowed(let deck, _):
            guard needsWindowLevelWebsiteCheck(snapshot) else {
                present(snapshot, deck: deck, mode: .pointer, startedAt: captureStartedAt)
                return
            }
            // Selections outside the page itself (the address bar, a browser sidebar) carry
            // no page; ask the browser window which site it shows before presenting.
            let startedAt = captureStartedAt
            Task { [weak self] in
                guard let self else { return }
                let host = await monitor.websiteHost(for: snapshot.source)
                guard monitor.isCurrent(snapshot.generation) else { return }
                if let host, rules.evaluator.isExcludedWebsite(host) {
                    diagnostics.record(.selectionSuppressed, bundleIdentifier: snapshot.source.bundleIdentifier, SuppressionReason.excludedWebsite.rawValue)
                    send(.selectionUnavailable(generation: snapshot.generation))
                } else {
                    present(snapshot, deck: deck, mode: .pointer, startedAt: startedAt)
                }
            }
        }
    }

    private func needsWindowLevelWebsiteCheck(_ snapshot: SelectionSnapshot) -> Bool {
        snapshot.websiteHost == nil
            && rules.needsWebsiteHost
            && BrowserCatalog.isBrowser(snapshot.source.bundleIdentifier)
    }

    private var intelligenceFlags: IntelligenceFlags {
        guard let intelligence else { return .none }
        let preferences = configuration.intelligence
        return IntelligenceFlags(
            isAvailable: intelligence.isAvailable,
            learnsWords: preferences.isEnabled && preferences.memoryEnabled
        )
    }

    private func resolveActions(for snapshot: SelectionSnapshot, deck: DeckConfiguration, suggestionOverride: [String]? = nil) -> ResolvedActions {
        let context = SelectionContext(
            text: snapshot.text,
            isEditable: snapshot.isEditable,
            clipboard: pasteboard.summary(),
            spelling: spelling,
            intelligence: intelligenceFlags,
            suggestionOverride: suggestionOverride
        )
        return ActionResolver(registry: ActionRegistry(customActions: configuration.customActions))
            .resolve(deck: deck, context: context)
    }

    private func present(_ snapshot: SelectionSnapshot, deck: DeckConfiguration, mode: QuickStripMode, startedAt: ContinuousClock.Instant?) {
        let resolved = resolveActions(for: snapshot, deck: deck)
        Log.panel.debug("Resolved \(resolved.strip.count, privacy: .public) strip and \(resolved.shelfActions.count, privacy: .public) shelf actions")
        guard !resolved.isEmpty else {
            send(.selectionUnavailable(generation: snapshot.generation))
            if mode == .keyboard {
                presentMessage(ResultCard(symbol: "text.cursor", title: "No actions for this selection", detail: nil, tone: .neutral), at: snapshot.pointerLocation)
            }
            return
        }
        guard send(.selectionReady(generation: snapshot.generation, mode: mode)) else {
            Log.panel.debug("Presentation refused in state \(String(describing: self.machine.state), privacy: .public)")
            return
        }

        resultTask?.cancel()
        self.snapshot = snapshot
        pendingConfirmation = nil
        panelHiddenForAction = false
        configureModelForPresentation()
        model.actions = resolved
        model.highlight = mode == .keyboard ? (resolved.suggestions.isEmpty ? .strip(0) : .suggestion(0)) : nil
        model.state = machine.state

        guard panel.present(
            anchor: snapshot.anchor,
            pointer: snapshot.pointerLocation,
            preference: configuration.general.placement,
            keyboard: mode == .keyboard
        ) else {
            send(.dismissRequested(.anchorInvalidated))
            send(.dismissalFinished)
            return
        }
        send(.presentationFinished)
        monitor.setTracksPointerMovement(true)

        if let startedAt {
            diagnostics.recordPresentationLatency(.now - startedAt, bundleIdentifier: snapshot.source.bundleIdentifier)
        }
        captureStartedAt = nil
        startWritingAssistance(for: snapshot, deck: deck)
        if mode == .keyboard, let word = resolved.suggestions.first {
            announce("Pluck actions. Spelling suggestion \(word).")
        } else if mode == .keyboard, let first = resolved.strip.first {
            announce("Pluck actions. \(first.descriptor.title).")
        }
    }

    private func configureModelForPresentation() {
        model.reset()
        model.metrics = QuickStripMetrics.forSize(configuration.general.interfaceSize)
        model.accent = configuration.appearance.accent
        model.reducesMotion = configuration.appearance.reducesAnimation
        panel.applyAppearance(configuration.appearance.colorScheme)
    }

    /// Shows a short message near the pointer, e.g. when the shortcut finds no selection.
    private func presentMessage(_ card: ResultCard, at point: CGPoint, duration: Duration = .milliseconds(2400)) {
        if machine.state.isOnScreen { dismissImmediately() }
        let generation = monitor.reserveGeneration()
        guard send(.selectionReady(generation: generation, mode: .pointer)) else { return }
        snapshot = nil
        configureModelForPresentation()
        model.result = card
        model.state = machine.state
        guard panel.present(anchor: .pointer(point), pointer: point, preference: configuration.general.placement, keyboard: false) else {
            send(.dismissRequested(.anchorInvalidated))
            send(.dismissalFinished)
            return
        }
        send(.presentationFinished)
        monitor.setTracksPointerMovement(true)
        announce(card.title)
        scheduleExpiry(after: duration)
    }

    // MARK: - Manual invocation

    /// Global shortcut: switch a visible strip to keyboard control, or read the current
    /// selection (with the clipboard fallback) and show the strip in keyboard mode.
    func invokeManually() {
        guard permissions.isGranted else {
            onNeedsPermission?()
            return
        }
        guard configuration.general.isEnabled, !screenLock.isLocked else { return }

        switch machine.state {
        case .visiblePointerMode, .expandedShelf(.pointer), .showingResult(.pointer):
            send(.switchToKeyboard)
            model.highlight = firstHighlight()
            panel.enterKeyboardMode()
            announce("Pluck actions.")
            return
        case .visibleKeyboardMode, .expandedShelf(.keyboard), .showingResult(.keyboard):
            // Pressing the shortcut again closes keyboard mode and hands focus back.
            dismiss(.escape)
            return
        case .executingAction:
            return
        default:
            break
        }
        if machine.state.isOnScreen { dismissImmediately() }

        let startedAt = ContinuousClock.now
        let pointer = NSEvent.mouseLocation
        Task { [weak self] in
            guard let self else { return }
            let capture = await monitor.captureForManualInvocation { [weak self] in
                await self?.copySelectionThroughClipboard()
            }
            switch capture {
            case .snapshot(let snapshot):
                var host = snapshot.websiteHost
                if host == nil, needsWindowLevelWebsiteCheck(snapshot) {
                    host = await monitor.websiteHost(for: snapshot.source)
                }
                switch rules.decision(for: snapshot.source.bundleIdentifier, windowTitle: snapshot.windowTitle, websiteHost: host) {
                case .excluded(let reason):
                    presentMessage(ResultCard(
                        symbol: "pause.circle",
                        title: reason == .excludedWebsite ? "Pluck is off on \(host ?? "this site")" : "Pluck is off in \(snapshot.source.name)",
                        detail: "Change this in Settings › Profiles.",
                        tone: .neutral
                    ), at: pointer)
                case .allowed(let deck, _):
                    present(snapshot, deck: deck, mode: .keyboard, startedAt: startedAt)
                }
            case .suppressed(let reason):
                // Secure fields stay completely silent.
                diagnostics.record(.selectionSuppressed, bundleIdentifier: monitor.activeApplication?.bundleIdentifier, reason.rawValue)
            case .superseded:
                // Something newer (a selection, an app switch) replaced this request.
                break
            case .unavailable:
                presentMessage(ResultCard(
                    symbol: "text.cursor",
                    title: "No selection found",
                    detail: "This app doesn’t share its selected text.",
                    tone: .neutral
                ), at: pointer)
            }
        }
    }

    private func copySelectionThroughClipboard() async -> String? {
        var fallback = ClipboardCopyFallback(pasteboard: pasteboard)
        fallback.userInputCount = { [weak monitor] in monitor?.userInputCount ?? 0 }
        let text = await fallback.copySelection { [keystrokes] in
            await keystrokes.send(.copy)
        }
        diagnostics.record(.clipboard, bundleIdentifier: monitor.activeApplication?.bundleIdentifier, text == nil ? "Copy fallback found nothing" : "Copy fallback used")
        return text
    }

    /// Shows the strip for Pluck's own practice text view during onboarding.
    func presentLocalPractice(text: String, range: SelectionRange, bounds: CGRect, target: LocalTextTargetID) {
        guard configuration.general.isEnabled, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let generation = monitor.reserveGeneration()
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let snapshot = SelectionSnapshot(
            generation: generation,
            text: text,
            range: range,
            anchor: .selection(bounds: bounds, firstLine: nil, lastLine: nil),
            source: SourceApplication(processIdentifier: ownProcess, name: "Pluck", bundleIdentifier: RuntimeEnvironment.bundleIdentifier),
            elementToken: nil,
            isEditable: true,
            canSetSelectedText: true,
            pointerLocation: NSEvent.mouseLocation,
            capturedAt: Date(),
            origin: .local(target),
            trigger: .localPractice,
            hasAttributedContent: false
        )
        if machine.state.isOnScreen { dismissImmediately() }
        present(snapshot, deck: configuration.defaultDeck, mode: .pointer, startedAt: .now)
    }

    func dismissLocalPractice() {
        guard let snapshot, case .local = snapshot.origin else { return }
        dismiss(.clickOutside)
    }

    // MARK: - Intents

    func perform(_ action: ResolvedAction) {
        Task { await execute(action, confirmed: false) }
    }

    func applySuggestion(_ word: String) {
        if let original = snapshot?.trimmedText {
            intelligence?.memory.recordCorrection(from: original, to: word)
        }
        runFollowUp(FollowUp(id: "spelling", title: word, symbol: nil, command: .correctSpelling(word)))
    }

    private func execute(_ action: ResolvedAction, confirmed: Bool) async {
        guard let snapshot, send(.actionStarted) else { return }
        Log.actions.debug("Running \(action.id.rawValue, privacy: .public) on selection of length \(snapshot.text.utf16.count, privacy: .public)")
        hoverTask?.cancel()
        resultTask?.cancel()
        model.captionHighlight = nil
        model.executingActionID = action.id
        let startedAt = ContinuousClock.now
        let context = ExecutionContext(
            prepareTarget: { [weak self] in await self?.prepareTarget(for: snapshot) ?? false },
            isConfirmed: confirmed
        )
        let outcome = await executor.execute(action.descriptor, snapshot: snapshot, context: context)
        model.executingActionID = nil
        diagnostics.record(
            .actionCompleted,
            bundleIdentifier: snapshot.source.bundleIdentifier,
            duration: .now - startedAt,
            "\(action.id.rawValue) → \(outcome.diagnosticName)"
        )
        guard self.snapshot?.generation == snapshot.generation else { return }
        apply(outcome, for: action)
    }

    func runFollowUp(_ followUp: FollowUp) {
        guard let snapshot else {
            dismiss(.actionCompleted)
            return
        }
        switch followUp.command {
        case .retryRewrite:
            if let task = model.rewrite?.task { startRewrite(task, varied: true) }
            return
        case .copyRewrite:
            guard let output = model.rewrite?.output, model.rewrite?.isFinished == true else { return }
            pasteboard.writeString(output)
            learnFromRewrite()
            Task { [weak self] in
                guard let self, send(.actionStarted) else { return }
                writingTask?.cancel()
                model.rewrite = nil
                apply(.success(ActionFeedback(message: "Copied")), for: nil)
            }
            return
        case .applyRewrite:
            guard let output = model.rewrite?.output, model.rewrite?.hasChanges == true else { return }
            learnFromRewrite()
            Task { [weak self] in
                guard let self, send(.actionStarted) else { return }
                writingTask?.cancel()
                let context = ExecutionContext(prepareTarget: { [weak self] in await self?.prepareTarget(for: snapshot) ?? false })
                let outcome = await executor.runFollowUp(.replaceSelection(output), snapshot: snapshot, context: context)
                guard self.snapshot?.generation == snapshot.generation else { return }
                model.rewrite = nil
                apply(outcome, for: nil)
            }
            return
        default:
            break
        }
        Task { [weak self] in
            guard let self, send(.actionStarted) else { return }
            resultTask?.cancel()
            let context = ExecutionContext(prepareTarget: { [weak self] in await self?.prepareTarget(for: snapshot) ?? false })
            let outcome = await executor.runFollowUp(followUp.command, snapshot: snapshot, context: context)
            guard self.snapshot?.generation == snapshot.generation else { return }
            apply(outcome, for: nil)
        }
    }

    func confirmPendingAction() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        model.confirmation = nil
        Task { await execute(pending, confirmed: true) }
    }

    func cancelPendingAction() {
        pendingConfirmation = nil
        dismiss(.actionCompleted)
    }

    func toggleShelf() {
        let expanding = !machine.state.isShelfExpanded
        guard machine.handle(expanding ? .expandShelf : .collapseShelf) else { return }
        let animation: Animation = reducesMotion ? PluckMotion.reduced : PluckMotion.shelf
        model.captionHighlight = nil
        if expanding {
            panel.updateLayout(shelfExpanded: true)
            withAnimation(animation) {
                model.state = machine.state
                if model.isKeyboardMode { model.highlight = shelfEntryHighlight() }
            }
        } else {
            withAnimation(animation) {
                model.state = machine.state
                if model.isKeyboardMode { model.highlight = model.actions.hasShelf ? .overflow : .strip(0) }
            } completion: { [weak self] in
                guard let self, !self.machine.state.isShelfExpanded, self.machine.state.isOnScreen else { return }
                self.panel.updateLayout(shelfExpanded: false)
            }
        }
    }

    func pointerHovered(_ highlight: QuickStripHighlight?) {
        model.hovered = highlight
        hoverTask?.cancel()
        guard let highlight else {
            model.captionHighlight = nil
            return
        }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, self.model.hovered == highlight else { return }
            withAnimation(PluckMotion.hover) { self.model.captionHighlight = highlight }
        }
    }

    // MARK: - Outcomes

    private func apply(_ outcome: ActionOutcome, for action: ResolvedAction?) {
        guard case .executingAction = machine.state else { return }
        model.feedback = nil
        model.result = nil
        model.confirmation = nil

        switch outcome {
        case .success(let feedback):
            showResult { $0.feedback = feedback }
            announce(feedback.message)
            scheduleExpiry(after: .milliseconds(850))
        case .information(let card):
            showResult { model in
                model.result = card
                if model.isKeyboardMode, !card.followUps.isEmpty {
                    model.highlight = .followUp(card.followUps.firstIndex(where: \.isPrimary) ?? 0)
                }
            }
            announce([card.title, card.detail].compactMap { $0 }.joined(separator: ". "))
            scheduleExpiry(after: .seconds(8))
        case .needsConfirmation(let request):
            pendingConfirmation = action
            showResult { model in
                model.confirmation = request
                if model.isKeyboardMode { model.highlight = .followUp(1) }
            }
            announce(request.title)
            scheduleExpiry(after: .seconds(12))
        case .startWriting(let task):
            startRewrite(task, varied: false)
        case .presentShare(let text):
            panel.presentSharePicker(text: text) { [weak self] _ in
                guard let self, case .executingAction = self.machine.state else { return }
                self.send(.actionFinished(showsResult: false))
                self.performDismissal(animated: true)
            }
        case .handedOff:
            send(.actionFinished(showsResult: false))
            performDismissal(animated: true)
        case .unsupported(let message), .recoverableError(let message), .permissionFailure(let message):
            showResult { $0.result = ResultCard(symbol: "exclamationmark.triangle.fill", title: message, detail: nil, tone: .warning) }
            announce(message)
            scheduleExpiry(after: .milliseconds(2800))
        case .targetChanged:
            showResult {
                $0.result = ResultCard(symbol: "exclamationmark.triangle.fill", title: "The selection changed", detail: "Nothing was modified.", tone: .warning)
            }
            announce("The selection changed. Nothing was modified.")
            scheduleExpiry(after: .milliseconds(2400))
        }
    }

    private func showResult(_ configure: (QuickStripModel) -> Void) {
        send(.actionFinished(showsResult: true))
        withAnimation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout) {
            configure(model)
            model.state = machine.state
        }
        if panelHiddenForAction {
            panelHiddenForAction = false
            panel.reshowWithoutFocus()
        } else {
            panel.updateLayout(shelfExpanded: false)
        }
    }

    private func scheduleExpiry(after duration: Duration) {
        resultTask?.cancel()
        resultTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled else { return }
            dismiss(.resultExpired)
        }
    }

    /// Gives keyboard focus back to the source app before synthetic keystrokes and
    /// confirms it is still the frontmost application.
    private func prepareTarget(for snapshot: SelectionSnapshot) async -> Bool {
        if case .local = snapshot.origin { return true }
        guard !screenLock.isLocked else { return false }
        if panel.isKey || NSApp.isActive {
            panel.hideImmediately()
            panelHiddenForAction = true
            panel.returnFocus(to: snapshot.source.processIdentifier)
            // Wait for the source app to become frontmost again before sending keys.
            for _ in 0..<20 where ApplicationProcessResolver.frontmostProcessIdentifier() != snapshot.source.processIdentifier {
                try? await Task.sleep(for: .milliseconds(20))
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return ApplicationProcessResolver.frontmostProcessIdentifier() == snapshot.source.processIdentifier
    }

    // MARK: - Dismissal

    func dismiss(_ reason: DismissReason, animated: Bool = true) {
        guard send(.dismissRequested(reason)) else { return }
        Log.panel.debug("Dismissing: \(reason.rawValue, privacy: .public)")
        guard machine.state == .dismissing else { return }
        performDismissal(animated: animated)
    }

    func dismissImmediately(_ reason: DismissReason = .superseded) {
        writingTask?.cancel()
        assistTask?.cancel()
        if machine.state.isOnScreen || machine.state == .dismissing {
            machine.handle(.dismissRequested(reason))
            if case .executingAction = machine.state {
                // Force-close only for environment changes; executing actions finish first.
                return
            }
        }
        resultTask?.cancel()
        recheckTask?.cancel()
        monitor.setTracksPointerMovement(false)
        let wasKey = panel.isKey
        let activatedPluck = panel.consumeKeyboardActivation()
        panel.hideImmediately()
        if wasKey, NSApp.isActive, let source = snapshot?.source.processIdentifier,
           activatedPluck || !hasVisibleManagedWindow {
            panel.returnFocus(to: source)
        }
        if machine.state == .dismissing { machine.handle(.dismissalFinished) }
        model.state = machine.state
        model.reset()
        snapshot = nil
    }

    private func performDismissal(animated: Bool) {
        writingTask?.cancel()
        assistTask?.cancel()
        resultTask?.cancel()
        hoverTask?.cancel()
        recheckTask?.cancel()
        monitor.setTracksPointerMovement(false)
        let activatedPluck = panel.consumeKeyboardActivation()
        let sourcePID = snapshot?.source.processIdentifier
        model.state = machine.state
        panel.dismiss(animated: animated && !reducesMotion) { [weak self] in
            guard let self else { return }
            if self.machine.state == .dismissing {
                self.send(.dismissalFinished)
            }
            if self.machine.state == .hidden {
                self.model.reset()
                self.snapshot = nil
                self.pendingConfirmation = nil
            }
            // Only while Pluck is still frontmost: if the click that closed the strip
            // went to another app, that app keeps focus.
            // Keyboard mode that brought Pluck forward always hands focus back, even with
            // a Settings window open behind the source app.
            if NSApp.isActive, let sourcePID, sourcePID != ProcessInfo.processInfo.processIdentifier,
               activatedPluck || !self.hasVisibleManagedWindow {
                self.panel.returnFocus(to: sourcePID)
            }
        }
    }

    // MARK: - Keyboard control

    private func handleKey(_ event: NSEvent) -> Bool {
        if model.rewrite?.isComposingInstruction == true {
            // The instruction field owns typing; only Escape and Return are Pluck's.
            switch Int(event.keyCode) {
            case kVK_Escape:
                dismiss(.escape)
                return true
            case kVK_Return, kVK_ANSI_KeypadEnter:
                submitInstruction()
                return true
            default:
                return false
            }
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        // Leave VoiceOver's Control-Option commands alone.
        if modifiers.contains(.control), modifiers.contains(.option) { return false }
        if modifiers.contains(.command) {
            if event.charactersIgnoringModifiers == "." || event.charactersIgnoringModifiers == "w" {
                dismiss(.escape)
                return true
            }
            return false
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            if machine.state.isShelfExpanded { toggleShelf() } else { dismiss(.escape) }
        case kVK_LeftArrow:
            moveHighlight(by: -1)
        case kVK_RightArrow:
            moveHighlight(by: 1)
        case kVK_Tab:
            moveHighlight(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        case kVK_UpArrow:
            moveVertically(up: true)
        case kVK_DownArrow:
            moveVertically(up: false)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            activateHighlight()
        default:
            break
        }
        return true
    }

    private func firstHighlight() -> QuickStripHighlight? {
        if !model.visibleFollowUps.isEmpty { return .followUp(model.confirmation != nil ? 1 : 0) }
        if !model.actions.suggestions.isEmpty { return .suggestion(0) }
        if !model.actions.strip.isEmpty { return .strip(0) }
        return model.actions.hasShelf ? .overflow : nil
    }

    private func shelfEntryHighlight() -> QuickStripHighlight? {
        let rows = model.actions.shelfRows(columns: model.metrics.shelfColumns)
        guard let first = rows.first?.first, let last = rows.last?.first else { return nil }
        // Enter at the row nearest the strip.
        return model.edge == .above ? .shelf(last) : .shelf(first)
    }

    private func moveHighlight(by delta: Int) {
        let followUps = model.visibleFollowUps
        switch model.highlight ?? firstHighlight() {
        case .followUp(let index) where !followUps.isEmpty:
            setHighlight(.followUp(min(max(index + delta, 0), followUps.count - 1)))
        case .shelf(let index):
            let count = model.actions.shelfActions.count
            setHighlight(.shelf(min(max(index + delta, 0), count - 1)))
        case .overflow:
            if delta < 0, !model.actions.strip.isEmpty {
                setHighlight(.strip(model.actions.strip.count - 1))
            } else if delta < 0, !model.actions.suggestions.isEmpty {
                setHighlight(.suggestion(model.actions.suggestions.count - 1))
            }
        case .suggestion(let index):
            let next = index + delta
            if next < 0 { return }
            if next < model.actions.suggestions.count {
                setHighlight(.suggestion(next))
            } else if !model.actions.strip.isEmpty {
                setHighlight(.strip(0))
            } else if model.showsOverflow {
                setHighlight(.overflow)
            }
        case .strip(let index):
            let next = index + delta
            if next < 0 {
                if !model.actions.suggestions.isEmpty { setHighlight(.suggestion(model.actions.suggestions.count - 1)) }
                return
            }
            if next < model.actions.strip.count {
                setHighlight(.strip(next))
            } else if model.showsOverflow {
                setHighlight(.overflow)
            }
        default:
            setHighlight(firstHighlight())
        }
    }

    private func moveVertically(up: Bool) {
        let towardShelf = (model.edge == .above) == up
        switch model.highlight {
        case .shelf(let index):
            // Rows restart at each group, so move by visual row and keep the column.
            let rows = model.actions.shelfRows(columns: model.metrics.shelfColumns)
            guard let row = rows.firstIndex(where: { $0.contains(index) }),
                  let column = rows[row].firstIndex(of: index) else { return }
            let target = row + (up ? -1 : 1)
            if rows.indices.contains(target) {
                setHighlight(.shelf(rows[target][min(column, rows[target].count - 1)]))
            } else if !towardShelf {
                // Moving past the shelf edge nearest the strip returns to the strip.
                setHighlight(model.actions.strip.isEmpty ? nil : .strip(0))
            }
        case .strip, .overflow, .suggestion, nil:
            guard towardShelf, model.actions.hasShelf else { return }
            if machine.state.isShelfExpanded {
                setHighlight(shelfEntryHighlight())
            } else {
                toggleShelf()
            }
        case .followUp:
            break
        }
    }

    private func setHighlight(_ highlight: QuickStripHighlight?) {
        model.highlight = highlight
        guard NSWorkspace.shared.isVoiceOverEnabled, let title = title(for: highlight) else { return }
        announce(title)
    }

    private func title(for highlight: QuickStripHighlight?) -> String? {
        switch highlight {
        case .strip(let index): model.actions.strip.indices.contains(index) ? model.actions.strip[index].descriptor.title : nil
        case .shelf(let index): model.actions.shelfActions.indices.contains(index) ? model.actions.shelfActions[index].descriptor.title : nil
        case .overflow: "More actions"
        case .suggestion(let index): model.actions.suggestions.indices.contains(index) ? "Replace with \(model.actions.suggestions[index])" : nil
        case .followUp(let index): model.visibleFollowUps.indices.contains(index) ? model.visibleFollowUps[index].title : nil
        case nil: nil
        }
    }

    private func activateHighlight() {
        switch model.highlight {
        case .strip(let index):
            guard model.actions.strip.indices.contains(index) else { return }
            perform(model.actions.strip[index])
        case .overflow:
            toggleShelf()
        case .suggestion(let index):
            guard model.actions.suggestions.indices.contains(index) else { return }
            applySuggestion(model.actions.suggestions[index])
        case .shelf(let index):
            let actions = model.actions.shelfActions
            guard actions.indices.contains(index) else { return }
            perform(actions[index])
        case .followUp(let index):
            if model.confirmation != nil {
                index == 0 ? cancelPendingAction() : confirmPendingAction()
            } else if model.visibleFollowUps.indices.contains(index) {
                runFollowUp(model.visibleFollowUps[index])
            }
        case nil:
            setHighlight(firstHighlight())
        }
    }

    // MARK: - Accessibility

    /// Announces results without moving VoiceOver focus. Only used for explicit actions
    /// and keyboard mode, so selection changes never cause repeated announcements.
    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}

extension QuickStripCoordinator {
    /// Settings or onboarding in front means Pluck was already active on purpose.
    var hasVisibleManagedWindow: Bool {
        NSApp.windows.contains { window in
            window.isVisible && !(window is QuickStripPanel) && window.canBecomeMain
        }
    }
}

// MARK: - Apple Intelligence

extension QuickStripCoordinator {
    /// Runs after the strip appears. Harper's grammar check is instant and needs no
    /// Apple Intelligence; Apple Intelligence then refines single-word spelling with the
    /// sentence around it, or (Automatic mode) proofreads longer selections.
    private func startWritingAssistance(for snapshot: SelectionSnapshot, deck: DeckConfiguration) {
        assistTask?.cancel()
        guard snapshot.isEditable, snapshot.origin == .accessibility else { return }
        let preferences = configuration.intelligence
        let dialect = grammarDialect()
        let aiAvailable = preferences.checkMode.refinesWords && (intelligence?.isAvailable ?? false)
        let words = snapshot.trimmedText.split(whereSeparator: \.isWhitespace)

        if words.count == 1, let word = words.first.map(String.init), word.count <= 45, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }),
           deck.allSlots.contains(where: { $0.actionID == .builtIn(.checkSpelling) && $0.isEnabled }) {
            assistTask = Task { [weak self] in
                guard let self else { return }
                let around = await sentenceAround(snapshot)
                // Harper first: a grammar rule that flags this word gives instant chips.
                if let dialect, let around, let fixes = await Self.grammarFixes(for: word, before: around.before, after: around.after, dialect: dialect) {
                    guard !Task.isCancelled, canUpdateVisibleStrip(for: snapshot) else { return }
                    showSuggestionChips(fixes, for: snapshot, deck: deck)
                    return
                }
                guard aiAvailable, let intelligence, let around else { return }
                let misspelled = spelling.isMisspelled(word)
                let candidates = misspelled ? Array(spelling.suggestions(for: word).prefix(6)) : []
                // Misspelled: choose among the dictionary's candidates. Spelled correctly: check
                // only well-known confusable words, choosing within their group.
                let alternatives = misspelled ? [] : (ConfusableWords.alternatives(for: word) ?? [])
                let options = misspelled ? candidates : [word] + alternatives
                guard options.count >= 2, misspelled || !intelligence.memory.isPersonalWord(word) else { return }
                guard let choice = try? await intelligence.model.chooseWord(options: options, word: word, before: around.before, after: around.after) else { return }
                guard !Task.isCancelled, canUpdateVisibleStrip(for: snapshot) else { return }
                var merged: [String]
                if misspelled {
                    merged = intelligence.memory.rank([choice] + candidates.filter { $0 != choice }, for: word)
                } else {
                    guard choice.lowercased() != word.lowercased() else { return }
                    merged = [choice] + alternatives.filter { $0 != choice }
                }
                showSuggestionChips(Array(merged.filter { $0 != word }.prefix(3)), for: snapshot, deck: deck)
            }
            return
        }

        guard words.count >= 2, snapshot.text.utf16.count <= WritingPrompts.maximumInputLength else { return }
        let text = snapshot.text
        let wantsAIProofread = preferences.checkMode == .automatic && aiAvailable
            && deck.allSlots.contains(where: { $0.actionID == .builtIn(.proofread) && $0.isEnabled })
        assistTask = Task { [weak self] in
            // Harper: instant grammar fixes, offered as “Fix N issues”.
            var issues: [GrammarLint] = []
            if let dialect {
                issues = await GrammarChecker.shared.grammarIssues(in: text, dialect: dialect)
                guard let self, !Task.isCancelled else { return }
                if !issues.isEmpty, canUpdateVisibleStrip(for: snapshot) {
                    let output = GrammarChecker.applying(issues, to: text)
                    let count = TextDiff.changeCount(TextDiff.segments(from: text, to: output))
                    if count > 0 {
                        withAnimation(reducesMotion ? nil : PluckMotion.layout) {
                            model.proofreadOffer = ProofreadOffer(output: output, changeCount: count, engine: .grammarChecker)
                        }
                        panel.updateLayout()
                    }
                }
            }
            guard wantsAIProofread, let self, let intelligence else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let guidance = await writingGuidance(for: text, grammarIssues: issues)
            var output = ""
            do {
                for try await partial in intelligence.model.rewrite(text, task: .proofread, guidance: guidance, varied: false) {
                    output = partial
                }
            } catch {
                return
            }
            guard !Task.isCancelled, canUpdateVisibleStrip(for: snapshot) || model.proofreadOffer != nil else { return }
            let count = TextDiff.changeCount(TextDiff.segments(from: text, to: output))
            guard count > 0, self.snapshot?.generation == snapshot.generation, model.rewrite == nil else { return }
            withAnimation(reducesMotion ? nil : PluckMotion.layout) {
                model.proofreadOffer = ProofreadOffer(output: output, changeCount: count, engine: .appleIntelligence)
            }
            panel.updateLayout()
        }
    }

    /// Replaces the strip's spelling chips with `words`.
    private func showSuggestionChips(_ words: [String], for snapshot: SelectionSnapshot, deck: DeckConfiguration) {
        guard !words.isEmpty, words != model.actions.suggestions else { return }
        let resolved = resolveActions(for: snapshot, deck: deck, suggestionOverride: words)
        withAnimation(reducesMotion ? nil : PluckMotion.layout) {
            model.actions = resolved
            if model.isKeyboardMode { model.highlight = .suggestion(0) }
        }
        panel.updateLayout()
    }

    /// Harper's replacements for a single selected word, judged in its sentence.
    nonisolated static func grammarFixes(for word: String, before: String, after: String, dialect: GrammarDialect) async -> [String]? {
        let sentence = before + word + after
        let wordRange = NSRange(location: (before as NSString).length, length: (word as NSString).length)
        let issues = await GrammarChecker.shared.grammarIssues(in: sentence, dialect: dialect)
        guard let issue = issues.first(where: { NSEqualRanges($0.range, wordRange) }) else { return nil }
        let fixes = issue.suggestions.compactMap { suggestion -> String? in
            guard suggestion.kind == "replace", !suggestion.text.isEmpty, suggestion.text != word else { return nil }
            return suggestion.text
        }
        return fixes.isEmpty ? nil : Array(fixes.prefix(3))
    }

    /// Late results may only change a strip that is still showing the same selection and
    /// that the person isn't in the middle of using.
    private func canUpdateVisibleStrip(for snapshot: SelectionSnapshot) -> Bool {
        guard self.snapshot?.generation == snapshot.generation, model.rewrite == nil, !model.showsMessage else { return false }
        switch machine.state {
        case .visiblePointerMode, .visibleKeyboardMode: return true
        default: return false
        }
    }

    private func sentenceAround(_ snapshot: SelectionSnapshot) async -> (before: String, after: String)? {
        guard let token = snapshot.elementToken, let range = snapshot.range,
              let around = await monitor.accessibility.textAround(token: token, range: range, radius: 240) else { return nil }
        return WritingPrompts.sentenceContext(before: around.before, after: around.after)
    }

    /// Hints for Apple Intelligence. Pass Harper's `grammarIssues` when they are already
    /// known; otherwise the helper is asked (off the main thread).
    private func writingGuidance(for text: String, grammarIssues: [GrammarLint]? = nil) async -> WritingGuidance {
        var guidance = intelligence?.guidance() ?? .none
        guidance.dictionaryHints = spelling.misspellings(in: text)
        var issues = grammarIssues ?? []
        if grammarIssues == nil, let dialect = grammarDialect() {
            issues = await GrammarChecker.shared.grammarIssues(in: text, dialect: dialect)
        }
        // Harper's findings help the model fix grammar it would otherwise miss.
        guidance.grammarHints = issues.prefix(12).compactMap { issue in
            issue.firstReplacement.map { (problem: issue.problem, replacement: $0) }
        }
        return guidance
    }

    // MARK: Preview card

    /// Shows writing UI from whichever state the strip is in.
    private func showWritingState(_ configure: (QuickStripModel) -> Void) {
        switch machine.state {
        case .executingAction:
            showResult(configure)
        case .showingResult:
            withAnimation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout) {
                configure(model)
            }
            panel.updateLayout(shelfExpanded: false)
        case .visiblePointerMode, .visibleKeyboardMode, .expandedShelf:
            guard send(.actionStarted) else { return }
            showResult(configure)
        default:
            return
        }
    }

    func startRewrite(_ task: WritingTask, varied: Bool) {
        guard let snapshot, let intelligence else { return }
        writingTask?.cancel()
        assistTask?.cancel()
        resultTask?.cancel()

        guard intelligence.isAvailable else {
            let reason = intelligence.availability.reason ?? .unknown
            showWritingState { model in
                model.rewrite = nil
                model.result = ResultCard(symbol: "apple.intelligence", title: reason.title, detail: nil, tone: .warning)
            }
            scheduleExpiry(after: .milliseconds(3200))
            return
        }

        let canReplace = snapshot.isEditable && snapshot.origin != .clipboardFallback
        var preview = RewritePreview(task: task, original: snapshot.text, canReplace: canReplace)
        if let instruction = task.customInstruction, instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preview.isStreaming = false
            preview.isComposingInstruction = true
            showWritingState { model in
                model.proofreadOffer = nil
                model.rewrite = preview
                model.instructionDraft = ""
                model.highlight = nil
                model.result = ResultCard(symbol: "apple.intelligence", title: "Ask to Rewrite", detail: "Type what to change, then press Return", tone: .neutral)
            }
            // The instruction field needs keystrokes, so Pluck takes keyboard focus.
            if machine.state.mode == .pointer {
                send(.switchToKeyboard)
            }
            panel.enterKeyboardMode()
            return
        }

        showWritingState { model in
            model.proofreadOffer = nil
            model.rewrite = preview
            model.highlight = nil
            model.result = ResultCard(symbol: task.symbol, title: task.progressTitle, detail: nil, tone: .neutral)
        }
        announce(task.progressTitle)
        let startedAt = ContinuousClock.now
        writingTask = Task { [weak self] in
            guard let guidance = await self?.writingGuidance(for: snapshot.text), !Task.isCancelled else { return }
            var latest = ""
            var lastUpdate = ContinuousClock.now
            do {
                for try await partial in intelligence.model.rewrite(snapshot.text, task: task, guidance: guidance, varied: varied) {
                    guard let self, !Task.isCancelled else { return }
                    latest = partial
                    if ContinuousClock.now - lastUpdate > .milliseconds(70) {
                        lastUpdate = .now
                        model.rewrite?.output = partial
                        panel.updateLayout(shelfExpanded: false)
                    }
                }
                guard let self, !Task.isCancelled, self.snapshot?.generation == snapshot.generation else { return }
                diagnostics.record(.actionCompleted, bundleIdentifier: snapshot.source.bundleIdentifier, duration: .now - startedAt, "writing → finished")
                finishRewrite(output: latest)
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError), self.snapshot?.generation == snapshot.generation else { return }
                diagnostics.record(.actionCompleted, bundleIdentifier: snapshot.source.bundleIdentifier, duration: .now - startedAt, "writing → failed")
                failRewrite((error as? WritingModelError)?.message ?? WritingModelError.failed.message)
            }
        }
    }

    private func finishRewrite(output: String) {
        guard var preview = model.rewrite else { return }
        preview.output = output
        preview.isStreaming = false
        preview.segments = TextDiff.segments(from: preview.original, to: output)
        preview.changeCount = TextDiff.changeCount(preview.segments)
        guard preview.changeCount > 0, preview.hasChanges else {
            withAnimation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout) {
                model.rewrite = nil
                model.result = ResultCard(symbol: "checkmark.circle", title: "Looks good", detail: "Apple Intelligence found nothing to change.", tone: .success)
            }
            panel.updateLayout(shelfExpanded: false)
            announce("Looks good. Nothing to change.")
            scheduleExpiry(after: .milliseconds(2600))
            return
        }
        withAnimation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout) {
            model.rewrite = preview
            model.result = finishedCard(for: preview)
            if model.isKeyboardMode, let primary = model.result?.followUps.firstIndex(where: \.isPrimary) {
                model.highlight = .followUp(primary)
            }
        }
        panel.updateLayout(shelfExpanded: false)
        announce("\(preview.task.title) ready. \(preview.changeCount) changes.")
    }

    private func finishedCard(for preview: RewritePreview) -> ResultCard {
        var followUps: [FollowUp] = []
        if preview.engine == .appleIntelligence {
            followUps.append(FollowUp(id: "retry", title: "Try Again", symbol: "arrow.clockwise", command: .retryRewrite))
        } else if intelligence?.isAvailable == true {
            // A grammar-check preview can hand over to Apple Intelligence for a fuller proofread.
            followUps.append(FollowUp(id: "retry", title: "Check with Apple Intelligence", symbol: "apple.intelligence", command: .retryRewrite))
        }
        followUps.append(FollowUp(id: "copy", title: "Copy", symbol: "doc.on.doc", command: .copyRewrite))
        if preview.canReplace {
            followUps.append(FollowUp(id: "replace", title: "Replace", symbol: nil, command: .applyRewrite, isPrimary: true))
        }
        return ResultCard(
            symbol: preview.task.symbol,
            title: preview.task.title,
            detail: preview.changeCount == 1 ? "1 change" : "\(preview.changeCount) changes",
            tone: .neutral,
            followUps: followUps
        )
    }

    private func failRewrite(_ message: String) {
        withAnimation(reducesMotion ? PluckMotion.reduced : PluckMotion.layout) {
            model.rewrite?.isStreaming = false
            model.rewrite?.error = message
            model.result = ResultCard(
                symbol: "exclamationmark.triangle.fill",
                title: message,
                detail: nil,
                tone: .warning,
                followUps: [FollowUp(id: "retry", title: "Try Again", symbol: "arrow.clockwise", command: .retryRewrite, isPrimary: true)]
            )
        }
        panel.updateLayout(shelfExpanded: false)
        announce(message)
    }

    /// Teaches the style memory from a rewrite the person used.
    private func learnFromRewrite() {
        guard let rewrite = model.rewrite, rewrite.isFinished, let memory = intelligence?.memory else { return }
        if rewrite.task == .proofread {
            for (from, to) in TextDiff.wordSubstitutions(from: rewrite.original, to: rewrite.output) {
                memory.recordCorrection(from: from, to: to)
            }
        }
        memory.recordAcceptedText(rewrite.output)
        memory.recordTone(rewrite.task)
    }

    func switchWritingTask(_ task: WritingTask) {
        guard model.rewrite?.task != task || model.rewrite?.error != nil else { return }
        startRewrite(task, varied: false)
    }

    func submitInstruction() {
        let instruction = model.instructionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, model.rewrite?.isComposingInstruction == true else { return }
        startRewrite(.custom(instruction), varied: false)
    }

    func openProofreadOffer() {
        guard let offer = model.proofreadOffer, let snapshot else { return }
        assistTask?.cancel()
        var preview = RewritePreview(task: .proofread, original: snapshot.text, canReplace: snapshot.isEditable)
        preview.engine = offer.engine
        preview.output = offer.output
        preview.isStreaming = false
        preview.segments = TextDiff.segments(from: snapshot.text, to: offer.output)
        preview.changeCount = TextDiff.changeCount(preview.segments)
        let card = finishedCard(for: preview)
        showWritingState { model in
            model.proofreadOffer = nil
            model.rewrite = preview
            model.result = card
        }
    }
}
