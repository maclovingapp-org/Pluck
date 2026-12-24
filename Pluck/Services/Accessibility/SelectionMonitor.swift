import AppKit

/// Supervises the frontmost application and its selection.
///
/// Mechanics only: it binds Accessibility observers to the active app, turns mouse
/// gestures into debounced, cancellable captures, and emits value snapshots. Policy —
/// whether to show anything — belongs to the coordinator.
@MainActor
final class SelectionMonitor {
    enum Output {
        case captureStarted(generation: UInt64)
        case selectionReady(SelectionSnapshot, captureDuration: Duration)
        case captureEnded(generation: UInt64, outcome: CaptureOutcome)
        case pointerDown(CGPoint)
        case pointerMoved(CGPoint)
        case scrolled
        case keyPressed(keyCode: UInt16, modifiers: NSEvent.ModifierFlags)
        case selectionChangedInSource
        case focusChanged
        case anchorInvalidated
        case targetDisappeared
        case applicationChanged(SourceApplication?)
        case compatibilityObserved(bundleIdentifier: String, level: CompatibilityLevel)
    }

    enum ManualCapture {
        case snapshot(SelectionSnapshot)
        case suppressed(SuppressionReason)
        case unavailable
        /// A newer capture, app switch or pointer gesture replaced this one while it ran.
        case superseded
    }

    enum Recheck: Equatable {
        case unchanged
        case cleared
        case changed
        case unknown
    }

    /// Delays between capture attempts after a mouse-up. Apps that update Accessibility
    /// asynchronously usually settle within the second or third attempt.
    static let pointerCaptureSchedule: [Duration] = [.milliseconds(20), .milliseconds(55), .milliseconds(110)]
    /// Extra attempts while a Chromium-based app is still building its accessibility tree
    /// (it reports no focused element until then).
    /// Chrome takes about 2 s to rebuild a tree it had switched off, so these cover ~2.5 s.
    static let lateCaptureSchedule: [Duration] = [.milliseconds(300), .milliseconds(500), .milliseconds(700), .milliseconds(1000)]

    var onOutput: ((Output) -> Void)?
    /// Additional listeners (next-word prediction). Called after `onOutput`.
    private var observers: [(Output) -> Void] = []

    func addObserver(_ observer: @escaping (Output) -> Void) {
        observers.append(observer)
    }

    private func emit(_ output: Output) {
        onOutput?(output)
        for observer in observers { observer(output) }
    }
    /// Separate hook for UI that tracks the frontmost app (menu-bar “Pause in …”).
    var onApplicationChange: ((SourceApplication?) -> Void)?
    /// Returns `false` to skip reading selections in an app (paused, excluded, disabled).
    var shouldObserve: (SourceApplication) -> Bool = { _ in true }
    var maximumSelectionLength: () -> Int = { 50_000 }
    var needsWindowTitle: (SourceApplication) -> Bool = { _ in false }
    var needsWebsiteHost: () -> Bool = { false }

    let accessibility: AccessibilityService
    private let events: GlobalEventMonitor
    private let policy: SelectionEligibilityPolicy
    private let isScreenLocked: () -> Bool

    private var gate = SelectionGenerationGate()
    private var captureTask: Task<Void, Never>?

    /// The selection the last pointer gesture showed a strip for. Dragging a window or a
    /// scroll bar, or double-clicking a title bar, also ends a "selection gesture"; when
    /// the selection hasn't changed since, it isn't shown again.
    private struct PointerSelection: Equatable {
        var processIdentifier: pid_t
        var text: String
        var range: SelectionRange?
    }

    private var lastPointerSelection: PointerSelection?
    private var selectionChangedSinceLastPointerCapture = true
    /// Apps known to report selection changes. Others (some web views) never do, so their
    /// selections are always shown.
    private var processesReportingSelectionChanges: Set<pid_t> = []
    private var eventTask: Task<Void, Never>?
    private var workspaceTokens: [NSObjectProtocol] = []
    private(set) var activeApplication: SourceApplication?
    private var activeRunningApplication: NSRunningApplication?
    /// The most recent frontmost app other than Pluck, for “Pause in Current App”.
    private(set) var lastExternalApplication: SourceApplication?
    private(set) var isRunning = false
    /// Key presses and clicks in other apps, for telling the person's own Copy from Pluck's.
    private(set) var userInputCount = 0

    init(
        accessibility: AccessibilityService,
        events: GlobalEventMonitor,
        policy: SelectionEligibilityPolicy,
        isScreenLocked: @escaping () -> Bool
    ) {
        self.accessibility = accessibility
        self.events = events
        self.policy = policy
        self.isScreenLocked = isScreenLocked
    }

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true
        events.handler = { [weak self] event in self?.handle(event) }
        events.start()

        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.applicationActivated(app) }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.applicationTerminated(pid) }
        })

        eventTask = Task { [weak self, accessibility] in
            for await event in accessibility.events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
        applicationActivated(NSWorkspace.shared.frontmostApplication)
    }

    func stop() {
        isRunning = false
        captureTask?.cancel()
        captureTask = nil
        eventTask?.cancel()
        eventTask = nil
        events.stop()
        workspaceTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceTokens.removeAll()
        _ = gate.advance()
        Task { [accessibility] in await accessibility.unbind() }
    }

    /// Rebinds after permission is granted or the configuration changes.
    func refreshBinding() {
        applicationActivated(NSWorkspace.shared.frontmostApplication)
    }

    func setTracksPointerMovement(_ enabled: Bool) {
        events.setTracksPointerMovement(enabled)
    }

    func isCurrent(_ generation: UInt64) -> Bool { gate.isCurrent(generation) }

    /// Host of the web page shown in an app, read only for website rules. Browser windows
    /// are searched for their page; other apps report only a page containing focus.
    func websiteHost(for source: SourceApplication) async -> String? {
        guard source.processIdentifier > 0 else { return nil }
        return await accessibility.websiteHost(
            for: source.processIdentifier,
            searchWindow: BrowserCatalog.isBrowser(source.bundleIdentifier)
        )
    }

    /// Issues a fresh generation for strips that don’t come from a capture (practice text,
    /// help messages) so every presentation shares one monotonic sequence.
    func reserveGeneration() -> UInt64 {
        invalidatePendingCapture()
        return gate.current
    }

    /// Cancels any capture in flight; later results for older generations are dropped.
    func invalidatePendingCapture() {
        captureTask?.cancel()
        captureTask = nil
        _ = gate.advance()
    }

    // MARK: - Capture

    /// Reads the selection for an explicit shortcut invocation. Falls back to a brief,
    /// clipboard-preserving Copy only when Accessibility exposes nothing.
    func captureForManualInvocation(clipboardFallback: () async -> String?) async -> ManualCapture {
        invalidatePendingCapture()
        let generation = gate.current
        guard let running = NSWorkspace.shared.frontmostApplication else { return .unavailable }
        let app = Self.source(for: running)
        let pointer = NSEvent.mouseLocation
        if case .suppress(let reason) = policy.evaluateSource(
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier,
            secureInputActive: SecureInputDetector.isSecureInputActive,
            screenLocked: isScreenLocked()
        ) {
            return .suppressed(reason)
        }

        let request = CaptureRequest(
            generation: generation,
            processIdentifier: app.processIdentifier,
            maximumLength: maximumSelectionLength(),
            includeWindowTitle: needsWindowTitle(app),
            includeWebsiteHost: needsWebsiteHost()
        )
        var outcome = await accessibility.captureSelection(request)
        guard gate.isCurrent(generation) else { return .superseded }
        // A Chromium app that had switched its accessibility tree off has just been asked
        // to turn it back on; give it a moment before falling back to the clipboard.
        for delay in Self.lateCaptureSchedule {
            guard case .unsupported(.noFocusedElement) = outcome else { break }
            try? await Task.sleep(for: delay)
            guard gate.isCurrent(generation) else { return .superseded }
            outcome = await accessibility.captureSelection(request)
            guard gate.isCurrent(generation) else { return .superseded }
        }

        switch outcome {
        case .selection(let captured):
            let snapshot = makeSnapshot(captured, app: app, pointer: pointer, generation: generation, trigger: .manualInvocation)
            report(app, level: snapshot.anchor.isPointerFallback ? .partial : .full)
            return .snapshot(snapshot)
        case .empty(let isEditable, let caret, let token, _):
            // Nothing selected: try the clipboard fallback only if the element is not
            // editable text (an editable field with a caret genuinely has no selection).
            if !isEditable, let copied = await clipboardFallback(), gate.isCurrent(generation) {
                report(app, level: .manualOnly)
                return .snapshot(fallbackSnapshot(copied, app: app, pointer: pointer, generation: generation))
            }
            guard gate.isCurrent(generation) else { return .superseded }
            let anchor = DisplayEnvironment.geometryResolver.anchor(
                for: .init(caretBounds: caret),
                pointer: pointer
            )
            return .snapshot(SelectionSnapshot(
                generation: generation, text: "", range: nil, anchor: anchor, source: app, elementToken: token,
                isEditable: isEditable, canSetSelectedText: isEditable, pointerLocation: pointer, capturedAt: Date(),
                origin: .accessibility, trigger: .manualInvocation, hasAttributedContent: false
            ))
        case .suppressed(let reason):
            return .suppressed(reason)
        case .unsupported(.timedOut):
            // The app isn't responding. A synthetic Copy would sit in its queue and change
            // the clipboard whenever it wakes up, so don’t send one.
            return .unavailable
        case .unsupported:
            if let copied = await clipboardFallback(), gate.isCurrent(generation) {
                report(app, level: .manualOnly)
                return .snapshot(fallbackSnapshot(copied, app: app, pointer: pointer, generation: generation))
            }
            guard gate.isCurrent(generation) else { return .superseded }
            report(app, level: .unsupported)
            return .unavailable
        }
    }

    /// Re-reads the source selection to decide whether a change notification matters.
    func recheck(_ snapshot: SelectionSnapshot) async -> Recheck {
        guard snapshot.origin == .accessibility else { return .unknown }
        let request = CaptureRequest(
            generation: snapshot.generation,
            processIdentifier: snapshot.source.processIdentifier,
            maximumLength: maximumSelectionLength(),
            includeWindowTitle: false
        )
        switch await accessibility.captureSelection(request) {
        case .selection(let captured):
            return captured.text == snapshot.text && captured.range == snapshot.range ? .unchanged : .changed
        case .empty:
            return .cleared
        case .suppressed, .unsupported:
            return .unknown
        }
    }

    private func schedulePointerCapture(for app: SourceApplication, pointer: CGPoint) {
        captureTask?.cancel()
        let generation = gate.advance()
        let startedAt = ContinuousClock.now
        emit(.captureStarted(generation: generation))

        let request = CaptureRequest(
            generation: generation,
            processIdentifier: app.processIdentifier,
            maximumLength: maximumSelectionLength(),
            includeWindowTitle: needsWindowTitle(app),
            includeWebsiteHost: needsWebsiteHost()
        )
        captureTask = Task { [weak self, accessibility] in
            var lastOutcome: CaptureOutcome = .unsupported(.targetUnavailable)
            for (attempt, delay) in (Self.pointerCaptureSchedule + Self.lateCaptureSchedule).enumerated() {
                if attempt >= Self.pointerCaptureSchedule.count {
                    guard case .unsupported(.noFocusedElement) = lastOutcome else { break }
                }
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled, gate.isCurrent(generation) else { return }
                let outcome = await accessibility.captureSelection(request)
                guard !Task.isCancelled, gate.isCurrent(generation) else { return }
                lastOutcome = outcome
                if case .selection(let captured) = outcome {
                    let snapshot = makeSnapshot(captured, app: app, pointer: pointer, generation: generation, trigger: .pointerSelection)
                    guard policy.evaluateText(snapshot.text, trigger: .pointerSelection, maximumLength: request.maximumLength) == .allow else {
                        emit(.captureEnded(generation: generation, outcome: .empty(isEditable: snapshot.isEditable, caret: nil, token: nil, windowTitle: nil)))
                        return
                    }
                    let current = PointerSelection(processIdentifier: app.processIdentifier, text: snapshot.text, range: snapshot.range)
                    let unchanged = current == lastPointerSelection && !selectionChangedSinceLastPointerCapture
                        && processesReportingSelectionChanges.contains(app.processIdentifier)
                    lastPointerSelection = current
                    selectionChangedSinceLastPointerCapture = false
                    guard !unchanged else {
                        Log.selection.debug("Gesture didn't change the selection; strip not shown again")
                        emit(.captureEnded(generation: generation, outcome: .empty(isEditable: snapshot.isEditable, caret: nil, token: nil, windowTitle: nil)))
                        return
                    }
                    report(app, level: snapshot.anchor.isPointerFallback ? .partial : .full)
                    emit(.selectionReady(snapshot, captureDuration: ContinuousClock.now - startedAt))
                    return
                }
                if case .empty = outcome { continue }
                // Electron and Chromium apps build their accessibility tree on demand; the
                // focused element can appear a moment after the first request.
                if case .unsupported(.noFocusedElement) = outcome { continue }
                break
            }
            guard let self, gate.isCurrent(generation) else { return }
            Log.selection.debug("Capture ended without a selection: \(String(describing: lastOutcome.logDescription), privacy: .public)")
            if case .unsupported(.noSelectedTextAttribute) = lastOutcome, let bundle = app.bundleIdentifier {
                emit(.compatibilityObserved(bundleIdentifier: bundle, level: .manualOnly))
            }
            emit(.captureEnded(generation: generation, outcome: lastOutcome))
        }
    }

    private func makeSnapshot(
        _ captured: CapturedSelection,
        app: SourceApplication,
        pointer: CGPoint,
        generation: UInt64,
        trigger: SelectionTrigger
    ) -> SelectionSnapshot {
        let anchor = DisplayEnvironment.geometryResolver.anchor(for: captured.geometry, pointer: pointer)
        return SelectionSnapshot(
            generation: generation,
            text: captured.text,
            range: captured.range,
            anchor: anchor,
            source: app,
            elementToken: captured.token,
            isEditable: captured.isEditable,
            canSetSelectedText: captured.canSetSelectedText,
            pointerLocation: pointer,
            capturedAt: Date(),
            origin: .accessibility,
            trigger: trigger,
            hasAttributedContent: captured.hasAttributedContent,
            windowTitle: captured.windowTitle,
            websiteHost: captured.websiteHost
        )
    }

    private func fallbackSnapshot(_ text: String, app: SourceApplication, pointer: CGPoint, generation: UInt64) -> SelectionSnapshot {
        SelectionSnapshot(
            generation: generation,
            text: String(text.prefix(maximumSelectionLength())),
            range: nil,
            anchor: .pointer(pointer),
            source: app,
            elementToken: nil,
            // Editability is unknown for copied text, so only non-destructive actions are offered.
            isEditable: false,
            canSetSelectedText: false,
            pointerLocation: pointer,
            capturedAt: Date(),
            origin: .clipboardFallback,
            trigger: .manualInvocation,
            hasAttributedContent: false
        )
    }

    private func report(_ app: SourceApplication, level: CompatibilityLevel) {
        guard let bundle = app.bundleIdentifier else { return }
        emit(.compatibilityObserved(bundleIdentifier: bundle, level: level))
    }

    // MARK: - Event handling

    private func handle(_ event: GlobalEventMonitor.Event) {
        switch event {
        case .mouseDown(let location):
            userInputCount &+= 1
            emit(.pointerDown(location))
        case .mouseUp(let location, let clickCount, let dragDistance, let modifiers):
            let isSelectionGesture = dragDistance >= 4 || clickCount >= 2 || modifiers.contains(.shift)
            guard isSelectionGesture else { return }
            refreshUnresolvedProcess()
            guard let app = activeApplication, app.processIdentifier > 0 else {
                Log.selection.debug("Selection gesture ignored: no active application")
                return
            }
            guard shouldObserve(app) else {
                Log.selection.debug("Selection gesture ignored in \(app.bundleIdentifier ?? "?", privacy: .public): automatic appearance off, paused or excluded")
                return
            }
            if case .suppress(let reason) = policy.evaluateSource(
                bundleIdentifier: app.bundleIdentifier,
                processIdentifier: app.processIdentifier,
                secureInputActive: SecureInputDetector.isSecureInputActive,
                screenLocked: isScreenLocked()
            ) {
                Log.selection.debug("Selection gesture suppressed: \(reason.rawValue, privacy: .public)")
                return
            }
            Log.selection.debug("Selection gesture in \(app.bundleIdentifier ?? "?", privacy: .public); capturing")
            schedulePointerCapture(for: app, pointer: location)
        case .scroll:
            emit(.scrolled)
        case .keyDown(let keyCode, let modifiers):
            userInputCount &+= 1
            emit(.keyPressed(keyCode: keyCode, modifiers: modifiers))
        case .pointerMoved(let location):
            emit(.pointerMoved(location))
        }
    }

    private func handle(_ event: AccessibilityEvent) {
        let pid: pid_t
        switch event {
        case .selectedTextChanged(let p), .focusedElementChanged(let p), .focusedWindowChanged(let p),
             .windowGeometryChanged(let p), .elementDestroyed(let p):
            pid = p
        }
        guard pid == activeApplication?.processIdentifier else { return }
        switch event {
        case .selectedTextChanged:
            selectionChangedSinceLastPointerCapture = true
            processesReportingSelectionChanges.insert(pid)
            emit(.selectionChangedInSource)
        case .focusedElementChanged, .focusedWindowChanged: emit(.focusChanged)
        case .windowGeometryChanged: emit(.anchorInvalidated)
        case .elementDestroyed: emit(.targetDisappeared)
        }
    }

    private func applicationActivated(_ running: NSRunningApplication?) {
        let source = running.map { Self.source(for: $0) }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if running?.bundleIdentifier == RuntimeEnvironment.bundleIdentifier { return }
        if let source, source.processIdentifier == ownPID {
            // Pluck's own windows never produce strips; keep observing the previous app.
            return
        }
        invalidatePendingCapture()
        lastPointerSelection = nil
        activeApplication = source
        activeRunningApplication = running
        if let source { lastExternalApplication = source }
        emit(.applicationChanged(source))
        onApplicationChange?(source)
        guard let source, source.processIdentifier > 0, isRunning else { return }
        Task { [accessibility] in
            await accessibility.bind(to: source.processIdentifier)
        }
    }

    /// Apps started outside Launch Services have no process identifier there, and several
    /// instances can share one bundle. Re-resolve from the frontmost window on each gesture.
    private func refreshUnresolvedProcess() {
        guard let running = activeRunningApplication, running.processIdentifier <= 0,
              let pid = ApplicationProcessResolver.processIdentifier(for: running),
              pid != activeApplication?.processIdentifier else { return }
        let source = Self.source(for: running, processIdentifier: pid)
        activeApplication = source
        lastExternalApplication = source
        Log.selection.debug("Resolved process \(pid, privacy: .public) for \(source.bundleIdentifier ?? "?", privacy: .public)")
        Task { [accessibility] in
            await accessibility.bind(to: pid)
        }
    }

    private func applicationTerminated(_ pid: pid_t?) {
        guard let pid, pid == activeApplication?.processIdentifier else { return }
        activeApplication = nil
        invalidatePendingCapture()
        emit(.targetDisappeared)
        Task { [accessibility] in await accessibility.unbind() }
    }

    nonisolated static func source(for app: NSRunningApplication, processIdentifier: pid_t? = nil) -> SourceApplication {
        SourceApplication(
            processIdentifier: processIdentifier ?? ApplicationProcessResolver.processIdentifier(for: app) ?? app.processIdentifier,
            name: ApplicationProcessResolver.displayName(for: app) ?? app.bundleIdentifier ?? "App",
            bundleIdentifier: app.bundleIdentifier
        )
    }
}
