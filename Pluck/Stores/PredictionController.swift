import AppKit
import Carbon.HIToolbox
import Synchronization

/// Next-word prediction. After a pause in typing it reads the text before the cursor
/// (Accessibility), asks the on-device model or the style memory for up to three words,
/// and shows them as grey ghost text after the cursor (or in a bubble when that can't be
/// drawn inline). Tab inserts them, ⇧Tab the next word; any other key hides them. Typed text is never logged or stored — except phrases the person
/// chose to let the style memory learn.
@MainActor
final class PredictionController {
    private let monitor: SelectionMonitor
    private let intelligence: IntelligenceService
    private let qwen: QwenModelStore
    /// Qwen suggestions below this first-token probability are not shown: in testing,
    /// confident suggestions were right about 85% of the time.
    nonisolated static let qwenConfidenceThreshold = 0.15
    private let configurationStore: ConfigurationStore
    private let permissions: PermissionStore
    private let rules: AppRuleStore
    private let screenLock: ScreenLockObserver
    private let pasteboard: any PasteboardClient
    private let keystrokes: any KeystrokeSending
    private let diagnostics: DiagnosticsStore
    private let keyNames: (HotKeyCombination?) -> String

    private let bubble = PredictionBubbleController()
    private let inline = InlineSuggestionController()
    private let hotKeys = TransientHotKeys()

    private var debounceTask: Task<Void, Never>?
    private var insertTask: Task<Void, Never>?
    /// Prediction captures use their own generation range so their element tokens never
    /// collide with selection captures.
    private var generation: UInt64 = AccessibilityService.caretGenerationBase
    private var lastPrewarm = Date.distantPast
    private var reportedHotKeyFailure = false

    private struct Visible {
        var caret: CaretContext
        var suggestion: PredictionNormalizer.Suggestion
        var source: SourceApplication
    }

    private var visible: Visible?

    init(
        monitor: SelectionMonitor,
        intelligence: IntelligenceService,
        qwen: QwenModelStore,
        configurationStore: ConfigurationStore,
        permissions: PermissionStore,
        rules: AppRuleStore,
        screenLock: ScreenLockObserver,
        pasteboard: any PasteboardClient,
        keystrokes: any KeystrokeSending,
        diagnostics: DiagnosticsStore,
        keyNames: @escaping (HotKeyCombination?) -> String
    ) {
        self.monitor = monitor
        self.intelligence = intelligence
        self.qwen = qwen
        self.configurationStore = configurationStore
        self.permissions = permissions
        self.rules = rules
        self.screenLock = screenLock
        self.pasteboard = pasteboard
        self.keystrokes = keystrokes
        self.diagnostics = diagnostics
        self.keyNames = keyNames
        bubble.model.onAccept = { [weak self] in self?.accept(wholeSuggestion: true) }
    }

    func start() {
        monitor.addObserver { [weak self] output in self?.handle(output) }
    }

    private var configuration: PluckConfiguration { configurationStore.configuration }
    private var preferences: IntelligencePreferences { configuration.intelligence }

    /// Whether typing should be looked at at all: prediction is on, or the style memory
    /// learns from typing in this app.
    private func isActive(for app: SourceApplication) -> Bool {
        let general = configuration.general
        guard general.isEnabled, !configurationStore.isPaused, permissions.isGranted, !screenLock.isLocked,
              !rules.evaluator.isExcludedApplication(app.bundleIdentifier) else { return false }
        return predicts(in: app) || preferences.learnsTyping(in: app.bundleIdentifier)
    }

    /// The chosen engine can predict right now. Qwen works without Apple Intelligence.
    private var engineIsReady: Bool {
        switch preferences.predictionEngine {
        case .appleIntelligence: preferences.isEnabled && intelligence.isAvailable
        case .qwen: qwen.isReady
        }
    }

    private func predicts(in app: SourceApplication) -> Bool {
        preferences.predictionEnabled && !preferences.isPredictionExcluded(app.bundleIdentifier)
    }

    // MARK: - Events

    private func handle(_ output: SelectionMonitor.Output) {
        switch output {
        case .keyPressed(let keyCode, let modifiers):
            // A registered accept shortcut is consumed by its hot key; never let it hide the
            // suggestion. Keys that aren't registered right now reach the app, so they hide it.
            if visible != nil, isAcceptShortcut(keyCode: keyCode, modifiers: modifiers) { return }
            hide()
            debounceTask?.cancel()
            guard !modifiers.contains(.command), !modifiers.contains(.control), Int(keyCode) != kVK_Escape else { return }
            schedule(after: preferences.predictionDelay)
        case .pointerDown, .scrolled, .applicationChanged, .focusChanged, .targetDisappeared, .captureStarted:
            hide()
            debounceTask?.cancel()
        default:
            break
        }
    }

    func hide() {
        guard visible != nil || bubble.isVisible || inline.isVisible else { return }
        visible = nil
        hotKeys.unregisterAll()
        bubble.hide()
        inline.hide()
    }

    /// Stops everything, e.g. when the feature is turned off.
    func reset() {
        debounceTask?.cancel()
        insertTask?.cancel()
        hide()
    }

    private func schedule(after delay: Double) {
        guard let app = monitor.activeApplication, app.processIdentifier > 0, isActive(for: app) else { return }
        if predicts(in: app), Date().timeIntervalSince(lastPrewarm) > 30 {
            lastPrewarm = Date()
            switch preferences.predictionEngine {
            case .appleIntelligence:
                Task { [intelligence] in await intelligence.model.prewarm() }
            case .qwen:
                if qwen.isReady { Task { [engine = qwen.engine] in try? await engine.load() } }
            }
        }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            await run(for: app)
        }
    }

    // MARK: - Prediction

    private func run(for app: SourceApplication) async {
        guard monitor.activeApplication == app, isActive(for: app),
              !SecureInputDetector.isSecureInputActive, !InputSourceInspector.isComposingWithInputMethod else { return }
        generation &+= 1
        let current = generation
        let request = CaretRequest(
            generation: current,
            processIdentifier: app.processIdentifier,
            contextLength: 600,
            includeWindowTitle: rules.needsWindowTitle(for: app.bundleIdentifier),
            includeWebsiteHost: rules.needsWebsiteHost
        )
        guard case .caret(let caret) = await monitor.accessibility.captureCaret(request),
              current == generation, !Task.isCancelled else { return }

        var host = caret.websiteHost
        if host == nil, rules.needsWebsiteHost, BrowserCatalog.isBrowser(app.bundleIdentifier) {
            host = await monitor.websiteHost(for: app)
        }
        guard case .allowed = rules.decision(for: app.bundleIdentifier, windowTitle: caret.windowTitle, websiteHost: host) else { return }

        intelligence.memory.observeTyping(caret.textBefore, bundleIdentifier: app.bundleIdentifier)

        guard predicts(in: app), engineIsReady, Self.isGoodPlaceToPredict(caret) else { return }
        let startedAt = ContinuousClock.now
        var suggestion: PredictionNormalizer.Suggestion?
        if let remembered = intelligence.memory.completion(for: caret.textBefore) {
            suggestion = PredictionNormalizer.normalize(remembered, context: caret.textBefore)
        }
        if suggestion == nil {
            suggestion = await modelSuggestion(for: caret.textBefore)
        }
        guard current == generation, !Task.isCancelled, let suggestion else { return }
        guard await monitor.accessibility.caretUnchanged(token: caret.token, location: caret.location),
              current == generation, !Task.isCancelled else { return }
        Log.actions.debug("Prediction ready in \((ContinuousClock.now - startedAt).milliseconds, privacy: .public) ms")
        show(suggestion, caret: caret, app: app)
    }

    private func modelSuggestion(for context: String) async -> PredictionNormalizer.Suggestion? {
        switch preferences.predictionEngine {
        case .appleIntelligence:
            let model = intelligence.model
            let guidance = intelligence.guidance(forContext: context)
            guard let raw = try? await Self.withTimeout(.seconds(2), {
                try await model.predict(context: context, guidance: guidance)
            }) else { return nil }
            return PredictionNormalizer.normalize(raw, context: context)
        case .qwen:
            let engine = qwen.engine
            guard let prediction = try? await Self.withTimeout(.seconds(2), {
                try await engine.predict(context: context)
            }), prediction.confidence >= Self.qwenConfidenceThreshold else { return nil }
            return ContinuationNormalizer.normalize(prediction.text, context: context)
        }
    }

    /// Predict at the end of a word or the text, not in the middle of a word or after a
    /// line break, and only once there's something to continue.
    nonisolated static func isGoodPlaceToPredict(_ caret: CaretContext) -> Bool {
        if let next = caret.nextCharacter.first, next.isLetter || next.isNumber { return false }
        guard let last = caret.textBefore.last, !last.isNewline else { return false }
        let recent = caret.textBefore.suffix(200)
        return recent.filter(\.isLetter).count >= 3
    }

    private func show(_ suggestion: PredictionNormalizer.Suggestion, caret: CaretContext, app: SourceApplication) {
        let space = DisplayEnvironment.coordinateSpace
        let anchor: CGRect
        if let bounds = caret.caretBounds {
            anchor = space.appKitRect(fromAccessibility: bounds)
        } else if let frame = caret.elementFrame {
            // No caret geometry: sit just below the field's leading edge.
            let field = space.appKitRect(fromAccessibility: frame)
            anchor = CGRect(x: field.minX + 8, y: field.minY, width: 0, height: 0)
        } else {
            return
        }
        visible = Visible(caret: caret, suggestion: suggestion, source: app)
        let acceptAll = preferences.acceptAllHotKey
        let acceptWord = preferences.acceptWordHotKey
        var bindings: [(HotKeyCombination, () -> Void)] = []
        if let acceptAll { bindings.append((acceptAll, { [weak self] in self?.accept(wholeSuggestion: true) })) }
        if let acceptWord, suggestion.remainderAfterFirstWord != nil {
            bindings.append((acceptWord, { [weak self] in self?.accept(wholeSuggestion: false) }))
        }
        let failed = hotKeys.register(bindings)
        if !failed.isEmpty, !reportedHotKeyFailure {
            reportedHotKeyFailure = true
            diagnostics.record(.hotKey, "Prediction shortcut unavailable; another app uses it")
        }
        let hint = acceptAll.map { keyNames($0) } ?? ""
        // Inline ghost text needs the cursor's position and nothing after it on the line.
        if caret.caretBounds != nil, caret.nextCharacter.isEmpty || caret.nextCharacter.first?.isNewline == true,
           inline.show(
               text: suggestion.insertion,
               hint: hint,
               caret: anchor,
               field: caret.elementFrame.map { space.appKitRect(fromAccessibility: $0) },
               fontName: caret.fontName,
               fontSize: caret.fontSize
           ) {
            bubble.hide()
            return
        }
        inline.hide()
        bubble.show(
            text: suggestion.display,
            acceptHint: hint.isEmpty ? "Click" : hint,
            caret: anchor,
            accent: configuration.appearance.accent,
            appearance: configuration.appearance.colorScheme
        )
    }

    private func isAcceptShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        var carbon: UInt32 = 0
        if modifiers.contains(.command) { carbon |= UInt32(cmdKey) }
        if modifiers.contains(.control) { carbon |= UInt32(controlKey) }
        if modifiers.contains(.option) { carbon |= UInt32(optionKey) }
        if modifiers.contains(.shift) { carbon |= UInt32(shiftKey) }
        let pressed = HotKeyCombination(keyCode: UInt32(keyCode), carbonModifiers: carbon)
        return hotKeys.registeredCombinations.contains(pressed)
    }

    // MARK: - Accepting

    private func accept(wholeSuggestion: Bool) {
        guard let visible else { return }
        let piece = wholeSuggestion ? visible.suggestion : visible.suggestion.firstWord
        let remainder = wholeSuggestion ? nil : visible.suggestion.remainderAfterFirstWord
        hide()
        insertTask?.cancel()
        insertTask = Task { [weak self] in
            guard let self else { return }
            let inserted = await insert(piece.insertion, at: visible.caret, app: visible.source)
            guard inserted else { return }
            // Only what Pluck inserted is learned, unless the person also lets Pluck learn
            // their own typing in this app.
            let typed = preferences.learnsTyping(in: visible.source.bundleIdentifier)
                ? String(visible.caret.textBefore.suffix(160)) : ""
            intelligence.memory.recordAcceptedText(typed + piece.insertion)
            if let remainder {
                await showRemainder(remainder, after: visible, insertedLength: (piece.insertion as NSString).length)
            } else {
                schedule(after: 0.35)
            }
        }
    }

    private func insert(_ text: String, at caret: CaretContext, app: SourceApplication) async -> Bool {
        switch await monitor.accessibility.insertAtCaret(token: caret.token, location: caret.location, text: text) {
        case .applied, .appliedUnverified:
            return true
        case .targetChanged:
            return false
        case .notApplied, .notSettable, .failed:
            // Apps that don't accept direct edits get a clipboard-preserving Paste.
            guard ApplicationProcessResolver.frontmostProcessIdentifier() == app.processIdentifier else { return false }
            let transaction = PasteboardTransaction(pasteboard: pasteboard)
            let outcome = await transaction.perform(temporaryText: text) { [keystrokes] in
                await keystrokes.send(.paste)
            }
            return outcome != .clipboardTooLarge
        }
    }

    /// After “accept next word”, offers the rest of the suggestion at the new cursor.
    private func showRemainder(_ remainder: PredictionNormalizer.Suggestion, after previous: Visible, insertedLength: Int) async {
        try? await Task.sleep(for: .milliseconds(60))
        generation &+= 1
        let current = generation
        let request = CaretRequest(
            generation: current,
            processIdentifier: previous.source.processIdentifier,
            contextLength: 600,
            includeWindowTitle: false,
            includeWebsiteHost: false
        )
        guard case .caret(let caret) = await monitor.accessibility.captureCaret(request), current == generation,
              caret.location == previous.caret.location + insertedLength else { return }
        show(remainder, caret: caret, app: previous.source)
    }

    /// Returns the work's result, or throws `CancellationError` once `limit` passes. It
    /// doesn't wait for work that ignores cancellation (such as loading a model).
    private static func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let gate = OnceGate()
        var worker: Task<Void, Never>?
        var timer: Task<Void, Never>?
        defer {
            worker?.cancel()
            timer?.cancel()
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            worker = Task {
                let result: Result<T, Error>
                do { result = .success(try await work()) } catch { result = .failure(error) }
                if gate.claim() { continuation.resume(with: result) }
            }
            timer = Task {
                try? await Task.sleep(for: limit)
                if gate.claim() { continuation.resume(throwing: CancellationError()) }
            }
        }
    }
}

/// Lets exactly one of several racing callers through.
private final class OnceGate: Sendable {
    private let claimed = Mutex(false)

    func claim() -> Bool {
        claimed.withLock { done in
            if done { return false }
            done = true
            return true
        }
    }
}

/// Detects input methods (Chinese, Japanese, Korean…) that compose text before
/// committing it; predicting mid-composition would interfere.
enum InputSourceInspector {
    @MainActor
    static var isComposingWithInputMethod: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let type = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue()
        return CFEqual(type, kTISTypeKeyboardInputMode)
    }
}
