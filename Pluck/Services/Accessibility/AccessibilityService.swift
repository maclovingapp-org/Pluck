import ApplicationServices
import Foundation

/// Why a selection was deliberately ignored.
enum SuppressionReason: String, Sendable, Equatable {
    case secureField
    case secureInput
    case tooLarge
    case ownApplication
    case excludedApplication
    case excludedWindow
    case excludedWebsite
    case screenLocked
}

/// Why a selection could not be read.
enum UnsupportedReason: String, Sendable, Equatable {
    case noFocusedElement
    case noSelectedTextAttribute
    case notTrusted
    case timedOut
    case targetUnavailable
}

/// Value-only result of reading the focused element.
struct CapturedSelection: Sendable, Equatable {
    var text: String
    var range: SelectionRange?
    var geometry: SelectionGeometryResolver.RawGeometry
    var isEditable: Bool
    var canSetSelectedText: Bool
    var hasAttributedContent: Bool
    var windowTitle: String?
    /// Host of the web page containing the selection, read only when website rules exist.
    var websiteHost: String?
    var token: ElementToken
}

enum CaptureOutcome: Sendable, Equatable {
    case selection(CapturedSelection)
    /// Focus is in text but nothing is selected. Useful for paste-style actions.
    case empty(isEditable: Bool, caret: CGRect?, token: ElementToken?, windowTitle: String?)
    case suppressed(SuppressionReason)
    case unsupported(UnsupportedReason)
}

enum SelectionVerification: Sendable, Equatable {
    case matches
    case changed
    case unavailable
}

enum AccessibilityWriteResult: Sendable, Equatable {
    /// Applied and confirmed by reading the text back.
    case applied
    /// Accepted by the app, but it offered no way to confirm.
    case appliedUnverified
    /// The app accepted the request yet the text did not change.
    case notApplied
    /// The element does not allow setting its selected text.
    case notSettable
    case targetChanged
    case failed(Int32)
}

/// Text and geometry at the insertion point, for next-word prediction. Value-only.
struct CaretContext: Sendable, Equatable {
    var textBefore: String
    /// The character after the cursor, or empty at the end of the text.
    var nextCharacter: String
    /// Cursor position in UTF-16 units.
    var location: Int
    /// Accessibility (top-left origin) coordinates.
    var caretBounds: CGRect?
    var elementFrame: CGRect?
    var canSetSelectedText: Bool
    var windowTitle: String?
    var websiteHost: String?
    var token: ElementToken
    /// Font of the text before the cursor, when the app reports it.
    var fontName: String? = nil
    var fontSize: CGFloat? = nil
}

enum CaretCaptureOutcome: Sendable, Equatable {
    case caret(CaretContext)
    case secure
    case unavailable
}

struct CaretRequest: Sendable {
    var generation: UInt64
    var processIdentifier: pid_t
    var contextLength: Int
    var includeWindowTitle: Bool
    var includeWebsiteHost: Bool
}

struct CaptureRequest: Sendable {
    var generation: UInt64
    var processIdentifier: pid_t
    var maximumLength: Int
    var includeWindowTitle: Bool
    var includeWebsiteHost = false
}

/// The only place Pluck talks to the Accessibility API.
///
/// Runs on a dedicated serial dispatch queue (its executor), so a slow or hung target
/// application can never block the main thread. Every call uses a short messaging
/// timeout, every error is recoverable, and `AXUIElement` values never leave the actor:
/// callers receive value snapshots and opaque `ElementToken`s instead.
actor AccessibilityService {
    static let messagingTimeout: Float = 0.25
    /// Generations of focused elements kept alive for in-flight actions.
    static let retainedGenerationLimit = 6
    /// Insertion-point captures (prediction) use generations from here up.
    static let caretGenerationBase: UInt64 = 1 << 62
    static let retainedCaretLimit = 2

    /// How often binding to an app re-asserts its accessibility request.
    static let manualAccessibilityRefresh: Duration = .seconds(30)
    /// How often Pluck checks that the front Chromium app still has its accessibility tree
    /// on. Chrome switches it off by itself and takes about 2 s to rebuild it when asked.
    static let chromiumKeepAliveInterval: Duration = .seconds(10)
    /// How far up from the focused element Pluck looks for a web area holding the selection.
    static let maximumAncestorSearch = 8

    private let queue = DispatchSerialQueue(label: "com.macloving.pluck.accessibility", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated let events: AsyncStream<AccessibilityEvent>
    private let continuation: AsyncStream<AccessibilityEvent>.Continuation

    private var session: AXObserverSession?
    private var retained: [UInt64: (pid: pid_t, element: AXUIElement)] = [:]
    /// When each app was last asked to keep its accessibility tree on.
    private var manualAccessibilityRequestedAt: [pid_t: ContinuousClock.Instant] = [:]
    private var didConfigureGlobalTimeout = false
    private var keepAliveTask: Task<Void, Never>?

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: AccessibilityEvent.self, bufferingPolicy: .bufferingNewest(64))
        self.events = stream
        self.continuation = continuation
    }

    // MARK: - Observation

    /// Observes one application. Rebinding replaces the previous observer, so there is
    /// never more than one registration alive.
    @discardableResult
    func bind(to pid: pid_t) -> Bool {
        configureGlobalTimeoutIfNeeded()
        if let session, session.processIdentifier == pid {
            // Switching back to an app is a good moment to ask again (see below).
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
            requestManualAccessibility(for: application, pid: pid)
            return true
        }
        session?.invalidate()
        session = nil
        guard AXIsProcessTrusted() else {
            Log.selection.debug("Not binding observer: Accessibility not trusted")
            return false
        }

        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        requestManualAccessibility(for: application, pid: pid)
        let relay = AXNotificationRelay(processIdentifier: pid, continuation: continuation)
        session = AXObserverSession(processIdentifier: pid, application: application, relay: relay)
        startKeepAlive(for: pid)
        Log.selection.debug("Observer for pid \(pid, privacy: .public): \(self.session.map { "\($0.registeredNotificationCount) notifications" } ?? "unavailable", privacy: .public)")
        return session != nil
    }

    func unbind() {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        session?.invalidate()
        session = nil
        retained.removeAll()
    }

    var boundProcessIdentifier: pid_t? { session?.processIdentifier }

    // MARK: - Reading

    func captureSelection(_ request: CaptureRequest) -> CaptureOutcome {
        configureGlobalTimeoutIfNeeded()
        guard AXIsProcessTrusted() else { return .unsupported(.notTrusted) }

        let application = AXUIElementCreateApplication(request.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)

        let (focusError, focusValue) = AXElementReader.copyValue(application, kAXFocusedUIElementAttribute)
        guard focusError == .success, let focusValue, CFGetTypeID(focusValue) == AXUIElementGetTypeID() else {
            if focusError == .cannotComplete { return .unsupported(.timedOut) }
            // Chrome and other Chromium apps switch their accessibility tree off again
            // after a while; ask again so the next attempt (the capture retries) finds it.
            requestManualAccessibility(for: application, pid: request.processIdentifier, force: true)
            return .unsupported(.noFocusedElement)
        }
        let focused = focusValue as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, Self.messagingTimeout)

        let role = AXElementReader.string(focused, kAXRoleAttribute)
        let subrole = AXElementReader.string(focused, kAXSubroleAttribute)
        if subrole == kAXSecureTextFieldSubrole || role == "AXSecureTextField" {
            return .suppressed(.secureField)
        }

        let windowTitle = request.includeWindowTitle ? focusedWindowTitle(of: application) : nil
        let token = ElementToken(processIdentifier: request.processIdentifier, generation: request.generation)

        let selectedRange = AXElementReader.range(focused, kAXSelectedTextRangeAttribute)
        if let selectedRange, selectedRange.length > request.maximumLength {
            return .suppressed(.tooLarge)
        }

        let (textError, textValue) = AXElementReader.copyValue(focused, kAXSelectedTextAttribute)
        let text: String
        /// The element whose text markers hold the selection, when it isn't `focused`.
        var markerHost: AXUIElement?
        if textError == .success, let textValue, CFGetTypeID(textValue) == CFStringGetTypeID() {
            text = (textValue as! CFString) as String
        } else if textError == .cannotComplete {
            return .unsupported(.timedOut)
        } else if selectedRange == nil {
            // WebKit exposes selections in page content through text markers only.
            if let markerText = textMarkerSelectedText(in: focused) {
                text = markerText
            } else if let found = textMarkerSelectedTextInAncestors(of: focused) {
                text = found.text
                markerHost = found.host
            } else {
                return .unsupported(.noSelectedTextAttribute)
            }
        } else {
            text = ""
        }
        guard text.utf16.count <= request.maximumLength else { return .suppressed(.tooLarge) }

        let canSetSelectedText = AXElementReader.isSettable(focused, kAXSelectedTextAttribute)
        let isEditable = canSetSelectedText || AXElementReader.isSettable(focused, kAXValueAttribute)
        remember(focused, token: token)

        if text.isEmpty {
            var caret: CGRect?
            if let selectedRange {
                caret = AXElementReader.bounds(of: CFRange(location: selectedRange.location, length: 0), in: focused)
                if caret == nil || caret?.height == 0, selectedRange.location > 0 {
                    // Some apps only report bounds for non-empty ranges: use the previous character.
                    if let previous = AXElementReader.bounds(of: CFRange(location: selectedRange.location - 1, length: 1), in: focused) {
                        caret = CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
                    }
                }
            }
            return .empty(isEditable: isEditable, caret: caret, token: token, windowTitle: windowTitle)
        }

        let parameterNames = AXElementReader.parameterizedAttributeNames(focused)
        var geometry = SelectionGeometryResolver.RawGeometry()
        if let selectedRange, parameterNames.isEmpty || parameterNames.contains(kAXBoundsForRangeParameterizedAttribute) {
            geometry = lineGeometry(for: selectedRange, in: focused)
        }
        if geometry.selectionBounds == nil, let markerHost {
            geometry.selectionBounds = textMarkerBounds(in: markerHost)
        } else if geometry.selectionBounds == nil, parameterNames.contains(AXElementReader.boundsForTextMarkerRangeAttribute) {
            geometry.selectionBounds = textMarkerBounds(in: focused)
        }

        return .selection(CapturedSelection(
            text: text,
            range: selectedRange.map { SelectionRange(location: $0.location, length: $0.length) },
            geometry: geometry,
            isEditable: isEditable,
            canSetSelectedText: canSetSelectedText,
            hasAttributedContent: parameterNames.contains(kAXAttributedStringForRangeParameterizedAttribute),
            windowTitle: windowTitle,
            websiteHost: request.includeWebsiteHost ? webPageHost(containing: focused) : nil,
            token: token
        ))
    }

    /// Reads the title of the focused window. Used only to evaluate user window rules;
    /// the title is never stored or logged.
    func windowTitle(for pid: pid_t) -> String? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        return focusedWindowTitle(of: application)
    }

    /// Confirms that the element and its selection are unchanged since capture.
    func verifySelection(token: ElementToken, range: SelectionRange?, text: String) -> SelectionVerification {
        guard let entry = retained[token.generation], entry.pid == token.processIdentifier else { return .unavailable }
        let application = AXUIElementCreateApplication(token.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let focused = AXElementReader.element(application, kAXFocusedUIElementAttribute) else { return .unavailable }
        guard let element = sameField(focused, as: entry.element) else { return .changed }
        if let range, let current = AXElementReader.range(element, kAXSelectedTextRangeAttribute),
           current.location != range.location || current.length != range.length {
            return .changed
        }
        if let current = AXElementReader.string(element, kAXSelectedTextAttribute), current != text {
            return .changed
        }
        // Later writes go to the live object.
        retained[token.generation] = (token.processIdentifier, element)
        return .matches
    }

    // MARK: - Writing

    /// Replaces the selected text directly through Accessibility, then re-selects the
    /// new text so further actions can follow.
    func replaceSelectedText(token: ElementToken, originalRange: SelectionRange?, originalText: String, with replacement: String) -> AccessibilityWriteResult {
        guard let entry = retained[token.generation], entry.pid == token.processIdentifier else { return .targetChanged }
        let element = entry.element
        guard AXElementReader.isSettable(element, kAXSelectedTextAttribute) else { return .notSettable }

        let error = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFString)
        guard error == .success else { return .failed(error.rawValue) }

        guard let originalRange else { return .appliedUnverified }
        let newLength = (replacement as NSString).length
        if newLength > 0, let written = AXElementReader.string(for: CFRange(location: originalRange.location, length: newLength), in: element) {
            if written == replacement {
                _ = AXElementReader.setRange(CFRange(location: originalRange.location, length: newLength), on: element)
                return .applied
            }
            if let unchanged = AXElementReader.string(for: CFRange(location: originalRange.location, length: originalRange.length), in: element),
               unchanged == originalText {
                return .notApplied
            }
        }
        return .appliedUnverified
    }

    // MARK: - Writing assistance

    /// Text just before and after a captured selection, for judging a word in its
    /// sentence. Read only on demand for Apple Intelligence; never stored.
    func textAround(token: ElementToken, range: SelectionRange, radius: Int) -> (before: String, after: String)? {
        guard let entry = retained[token.generation], entry.pid == token.processIdentifier else { return nil }
        let element = entry.element
        let start = max(0, range.location - radius)
        let end = range.location + range.length
        if let before = AXElementReader.string(for: CFRange(location: start, length: range.location - start), in: element) {
            var after = ""
            if let total = AXElementReader.integer(element, kAXNumberOfCharactersAttribute) {
                let length = max(0, min(radius, total - end))
                after = length > 0 ? AXElementReader.string(for: CFRange(location: end, length: length), in: element) ?? "" : ""
            }
            return (before, after)
        }
        guard let value = AXElementReader.string(element, kAXValueAttribute), value.utf16.count <= 400_000 else { return nil }
        let text = value as NSString
        guard end <= text.length else { return nil }
        let after = text.substring(with: NSRange(location: end, length: min(radius, text.length - end)))
        return (text.substring(with: NSRange(location: start, length: range.location - start)), after)
    }

    /// Reads the text before the insertion point of the focused editable element, for
    /// next-word prediction. Returns nil when there is a selection, the field is secure,
    /// or the app doesn't expose its text.
    func captureCaret(_ request: CaretRequest) -> CaretCaptureOutcome {
        configureGlobalTimeoutIfNeeded()
        guard AXIsProcessTrusted() else { return .unavailable }
        let application = AXUIElementCreateApplication(request.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let focused = AXElementReader.element(application, kAXFocusedUIElementAttribute) else {
            requestManualAccessibility(for: application, pid: request.processIdentifier, force: true)
            return .unavailable
        }
        AXUIElementSetMessagingTimeout(focused, Self.messagingTimeout)
        let role = AXElementReader.string(focused, kAXRoleAttribute)
        let subrole = AXElementReader.string(focused, kAXSubroleAttribute)
        if subrole == kAXSecureTextFieldSubrole || role == "AXSecureTextField" { return .secure }

        let canSetSelectedText = AXElementReader.isSettable(focused, kAXSelectedTextAttribute)
        guard canSetSelectedText || AXElementReader.isSettable(focused, kAXValueAttribute),
              let selected = AXElementReader.range(focused, kAXSelectedTextRangeAttribute),
              selected.length == 0, selected.location >= 0 else { return .unavailable }

        let location = selected.location
        let start = max(0, location - request.contextLength)
        var before = AXElementReader.string(for: CFRange(location: start, length: location - start), in: focused)
        var next = AXElementReader.string(for: CFRange(location: location, length: 1), in: focused)
        if before == nil, let value = AXElementReader.string(focused, kAXValueAttribute), value.utf16.count <= 400_000 {
            let text = value as NSString
            guard location <= text.length else { return .unavailable }
            before = text.substring(with: NSRange(location: start, length: location - start))
            next = location < text.length ? text.substring(with: NSRange(location: location, length: 1)) : ""
        }
        guard let before else { return .unavailable }

        var caret = AXElementReader.bounds(of: CFRange(location: location, length: 0), in: focused)
        if caret == nil || caret?.height == 0, location > 0,
           let previous = AXElementReader.bounds(of: CFRange(location: location - 1, length: 1), in: focused) {
            caret = CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
        }
        if let bounds = caret, bounds.height <= 0 || bounds.height > 400 { caret = nil }

        var frame: CGRect?
        if let positionValue = AXElementReader.copyValue(focused, kAXPositionAttribute).1,
           let sizeValue = AXElementReader.copyValue(focused, kAXSizeAttribute).1 {
            var origin = CGPoint.zero
            var size = CGSize.zero
            if CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID(),
               AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) {
                frame = CGRect(origin: origin, size: size)
            }
        }

        var fontName: String?
        var fontSize: CGFloat?
        if location > 0 {
            var range = CFRange(location: location - 1, length: 1)
            if let parameter = AXValueCreate(.cfRange, &range),
               let value = AXElementReader.parameterized(focused, kAXAttributedStringForRangeParameterizedAttribute, parameter),
               CFGetTypeID(value) == CFAttributedStringGetTypeID() {
                let attributed = value as! NSAttributedString
                if attributed.length > 0,
                   let font = attributed.attribute(NSAttributedString.Key("AXFont"), at: 0, effectiveRange: nil) as? [String: Any] {
                    fontName = font["AXFontName"] as? String
                    fontSize = (font["AXFontSize"] as? NSNumber).map { CGFloat($0.doubleValue) }
                }
            }
        }

        let token = ElementToken(processIdentifier: request.processIdentifier, generation: request.generation)
        remember(focused, token: token)
        return .caret(CaretContext(
            textBefore: before,
            nextCharacter: next ?? "",
            location: location,
            caretBounds: caret,
            elementFrame: frame,
            canSetSelectedText: canSetSelectedText,
            windowTitle: request.includeWindowTitle ? focusedWindowTitle(of: application) : nil,
            websiteHost: request.includeWebsiteHost ? webPageHost(containing: focused) : nil,
            token: token,
            fontName: fontName,
            fontSize: fontSize
        ))
    }

    /// Inserts text at the insertion point captured with `token`, if it hasn't moved.
    func insertAtCaret(token: ElementToken, location: Int, text: String) -> AccessibilityWriteResult {
        guard let entry = retained[token.generation], entry.pid == token.processIdentifier else { return .targetChanged }
        let application = AXUIElementCreateApplication(token.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let focused = AXElementReader.element(application, kAXFocusedUIElementAttribute),
              let element = sameField(focused, as: entry.element),
              let current = AXElementReader.range(element, kAXSelectedTextRangeAttribute),
              current.location == location, current.length == 0 else { return .targetChanged }
        guard AXElementReader.isSettable(element, kAXSelectedTextAttribute) else { return .notSettable }
        let error = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
        guard error == .success else { return .failed(error.rawValue) }
        let length = (text as NSString).length
        if let written = AXElementReader.string(for: CFRange(location: location, length: length), in: element) {
            guard written == text else {
                let caret = AXElementReader.range(element, kAXSelectedTextRangeAttribute)
                return Self.insertionMismatch(caretBefore: location, caretAfter: caret)
            }
            if let after = AXElementReader.range(element, kAXSelectedTextRangeAttribute), after.location != location + length {
                _ = AXElementReader.setRange(CFRange(location: location + length, length: 0), on: element)
            }
            return .applied
        }
        return .appliedUnverified
    }

    /// The text after the insertion point isn't what Pluck wrote. If the cursor hasn't moved,
    /// the app ignored the edit. If it has, the app took the text and changed it (smart
    /// quotes, capitals), and pasting as well would insert it twice.
    static func insertionMismatch(caretBefore: Int, caretAfter: CFRange?) -> AccessibilityWriteResult {
        guard let caretAfter, caretAfter.location != caretBefore || caretAfter.length != 0 else { return .notApplied }
        return .appliedUnverified
    }

    /// Whether the insertion point captured with `token` is still where it was.
    func caretUnchanged(token: ElementToken, location: Int) -> Bool {
        guard let entry = retained[token.generation], entry.pid == token.processIdentifier else { return false }
        let application = AXUIElementCreateApplication(token.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let focused = AXElementReader.element(application, kAXFocusedUIElementAttribute),
              let element = sameField(focused, as: entry.element),
              let current = AXElementReader.range(element, kAXSelectedTextRangeAttribute) else { return false }
        return current.location == location && current.length == 0
    }

    /// The focused element when it is the remembered field. Chromium apps in enhanced
    /// accessibility mode can hand out a new object for the same field, so an element of the
    /// same role in the same window counts; callers still compare range and text.
    private func sameField(_ focused: AXUIElement, as remembered: AXUIElement) -> AXUIElement? {
        if CFEqual(focused, remembered) { return remembered }
        guard let role = AXElementReader.string(focused, kAXRoleAttribute),
              role == AXElementReader.string(remembered, kAXRoleAttribute) else { return nil }
        let focusedWindow = AXElementReader.element(focused, kAXWindowAttribute)
        let rememberedWindow = AXElementReader.element(remembered, kAXWindowAttribute)
        if let focusedWindow, let rememberedWindow, !CFEqual(focusedWindow, rememberedWindow) { return nil }
        return focused
    }

    // MARK: - Testing

    /// Remembers an element for a generation, for tests of the retention budget.
    func retainForTesting(generation: UInt64) {
        remember(AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier),
                 token: ElementToken(processIdentifier: ProcessInfo.processInfo.processIdentifier, generation: generation))
    }

    func isRetained(generation: UInt64) -> Bool { retained[generation] != nil }

    func releaseTokens(olderThan generation: UInt64) {
        retained = retained.filter { $0.key >= generation }
    }

    /// Host of the web page shown in an app's focused window: the page containing the
    /// focused element, the window's document address, or — for browsers — the first web
    /// area in the window. Only the host is returned; nothing is stored.
    func websiteHost(for pid: pid_t, searchWindow: Bool) -> String? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        if let focused = AXElementReader.element(application, kAXFocusedUIElementAttribute),
           let host = webPageHost(containing: focused) {
            return host
        }
        guard searchWindow, let window = AXElementReader.element(application, kAXFocusedWindowAttribute) else { return nil }
        if let document = AXElementReader.string(window, kAXDocumentAttribute),
           let url = URL(string: document), let host = WebsiteDomain.pageHost(from: url) {
            return host
        }
        return webPageHost(within: window, limit: 400)
    }

    // MARK: - Private

    private func webAreaHost(_ element: AXUIElement) -> String? {
        guard AXElementReader.string(element, kAXRoleAttribute) == "AXWebArea" else { return nil }
        let (error, value) = AXElementReader.copyValue(element, kAXURLAttribute)
        guard error == .success, let value else { return nil }
        if CFGetTypeID(value) == CFURLGetTypeID() {
            return WebsiteDomain.pageHost(from: (value as! CFURL) as URL)
        }
        if CFGetTypeID(value) == CFStringGetTypeID(), let url = URL(string: (value as! CFString) as String) {
            return WebsiteDomain.pageHost(from: url)
        }
        return nil
    }

    private func webPageHost(containing element: AXUIElement) -> String? {
        var current: AXUIElement? = element
        var depth = 0
        while let node = current, depth < 80 {
            if let host = webAreaHost(node) { return host }
            current = AXElementReader.element(node, kAXParentAttribute)
            depth += 1
        }
        return nil
    }

    private func webPageHost(within root: AXUIElement, limit: Int) -> String? {
        var queue: [AXUIElement] = [root]
        var visited = 0
        while !queue.isEmpty, visited < limit {
            let node = queue.removeFirst()
            visited += 1
            if let host = webAreaHost(node) { return host }
            if let children = AXElementReader.copyValue(node, kAXChildrenAttribute).1 as? [AXUIElement] {
                queue.append(contentsOf: children)
            }
        }
        return nil
    }

    private func configureGlobalTimeoutIfNeeded() {
        guard !didConfigureGlobalTimeout else { return }
        didConfigureGlobalTimeout = true
        // Setting the timeout on the system-wide element changes the default for all elements.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
    }

    private func remember(_ element: AXUIElement, token: ElementToken) {
        retained[token.generation] = (token.processIdentifier, element)
        // Selections and insertion points are kept in separate budgets. Prediction reads the
        // insertion point on every typing pause; sharing one budget let those reads evict
        // the selection a visible strip was about to edit (“The selection changed”).
        let isCaret = token.generation >= Self.caretGenerationBase
        let sameKind = retained.keys.filter { ($0 >= Self.caretGenerationBase) == isCaret }
        let limit = isCaret ? Self.retainedCaretLimit : Self.retainedGenerationLimit
        if sameKind.count > limit {
            let drop = Set(sameKind.sorted().dropLast(limit))
            retained = retained.filter { !drop.contains($0.key) }
        }
    }

    /// Asks an app to build and keep its accessibility tree. Chromium apps (Chrome, Edge,
    /// Claude, Slack…) build it only for assistive apps and, in current versions, switch it
    /// off again when they think nobody is using it. Asking once per process left Pluck
    /// finding no focused element in Chrome until it was restarted, so Pluck asks again
    /// whenever it binds to the app (at most every `manualAccessibilityRefresh`) and right
    /// away (`force`) when a capture finds no focused element.
    private func requestManualAccessibility(for application: AXUIElement, pid: pid_t, force: Bool = false) {
        let now = ContinuousClock.now
        if !force, let last = manualAccessibilityRequestedAt[pid], now - last < Self.manualAccessibilityRefresh { return }
        manualAccessibilityRequestedAt[pid] = now
        if manualAccessibilityRequestedAt.count > 64 {
            // Forget processes that have quit.
            manualAccessibilityRequestedAt = manualAccessibilityRequestedAt.filter { kill($0.key, 0) == 0 }
        }
        // Harmless for native apps (returns an error); enables Electron accessibility trees.
        _ = AXUIElementSetAttributeValue(application, AXElementReader.manualAccessibilityAttribute as CFString, true as CFBoolean)
        guard ChromiumAppDetector.isChromiumBased(processIdentifier: pid) else { return }
        // Newer Electron and Chromium builds (Claude 2.26, ChatGPT, Edge) accept that request
        // but ignore it. They build their tree for assistive apps that set the attribute
        // VoiceOver uses instead, so ask that way too — only for Chromium-based apps, as it
        // can slow window animations in others.
        let (_, manual) = AXElementReader.copyValue(application, AXElementReader.manualAccessibilityAttribute)
        // After the app switched its tree off, the attribute can still read true; a forced
        // request asks the VoiceOver way as well.
        if force || (manual as? Bool) != true {
            _ = AXUIElementSetAttributeValue(application, AXElementReader.enhancedUserInterfaceAttribute as CFString, true as CFBoolean)
            Log.selection.debug("Requested enhanced accessibility for pid \(pid, privacy: .public)")
        }
    }

    /// While a Chromium app is the bound (front) app, turns its accessibility tree back on
    /// whenever the app has switched it off, so it's ready before the next selection.
    private func startKeepAlive(for pid: pid_t) {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        guard ChromiumAppDetector.isChromiumBased(processIdentifier: pid) else { return }
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.chromiumKeepAliveInterval)
                guard !Task.isCancelled, let self else { return }
                await self.reassertAccessibilityIfSwitchedOff(pid: pid)
            }
        }
    }

    private func reassertAccessibilityIfSwitchedOff(pid: pid_t) {
        guard session?.processIdentifier == pid else { return }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        let (error, enhanced) = AXElementReader.copyValue(application, AXElementReader.enhancedUserInterfaceAttribute)
        guard error != .cannotComplete, (enhanced as? Bool) != true else { return }
        Log.selection.info("Chromium app pid \(pid, privacy: .public) switched accessibility off; asking again")
        requestManualAccessibility(for: application, pid: pid, force: true)
    }

    private func focusedWindowTitle(of application: AXUIElement) -> String? {
        guard let window = AXElementReader.element(application, kAXFocusedWindowAttribute) else { return nil }
        return AXElementReader.string(window, kAXTitleAttribute)
    }

    /// Union bounds plus first- and last-line bounds for multi-line selections.
    private func lineGeometry(for range: CFRange, in element: AXUIElement) -> SelectionGeometryResolver.RawGeometry {
        var geometry = SelectionGeometryResolver.RawGeometry()
        guard range.length > 0 else { return geometry }
        geometry.selectionBounds = AXElementReader.bounds(of: range, in: element)
        guard let union = geometry.selectionBounds, range.length > 1 else { return geometry }
        let first = AXElementReader.bounds(of: CFRange(location: range.location, length: 1), in: element)
        if let first, first.height > 0, union.height > first.height * 1.6 {
            geometry.firstLineBounds = CGRect(x: union.minX, y: first.minY, width: union.width, height: first.height)
            if let last = AXElementReader.bounds(of: CFRange(location: range.location + range.length - 1, length: 1), in: element),
               last.height > 0 {
                geometry.lastLineBounds = CGRect(x: union.minX, y: last.minY, width: union.width, height: last.height)
            }
        }
        return geometry
    }

    private func textMarkerSelectedText(in element: AXUIElement) -> String? {
        let (error, marker) = AXElementReader.copyValue(element, AXElementReader.selectedTextMarkerRangeAttribute)
        guard error == .success, let marker,
              let value = AXElementReader.parameterized(element, AXElementReader.stringForTextMarkerRangeAttribute, marker),
              CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return (value as! CFString) as String
    }

    /// In web content (Safari, Mail, Chromium) the focused element can be a link or group
    /// inside the page; the selection lives on the enclosing web area. Looks a few levels up.
    private func textMarkerSelectedTextInAncestors(of element: AXUIElement) -> (text: String, host: AXUIElement)? {
        var current = element
        for _ in 0..<Self.maximumAncestorSearch {
            guard let parent = AXElementReader.element(current, kAXParentAttribute) else { return nil }
            AXUIElementSetMessagingTimeout(parent, Self.messagingTimeout)
            let role = AXElementReader.string(parent, kAXRoleAttribute)
            if role == kAXWindowRole || role == kAXApplicationRole { return nil }
            if let text = textMarkerSelectedText(in: parent), !text.isEmpty { return (text, parent) }
            current = parent
        }
        return nil
    }

    private func textMarkerBounds(in element: AXUIElement) -> CGRect? {
        let (error, marker) = AXElementReader.copyValue(element, AXElementReader.selectedTextMarkerRangeAttribute)
        guard error == .success, let marker,
              let value = AXElementReader.parameterized(element, AXElementReader.boundsForTextMarkerRangeAttribute, marker) else {
            return nil
        }
        return AXElementReader.rectValue(value)
    }
}

extension CaptureOutcome {
    /// Content-free description for logs.
    var logDescription: String {
        switch self {
        case .selection(let captured): "selection(length: \(captured.text.utf16.count), editable: \(captured.isEditable), bounds: \(captured.geometry.selectionBounds != nil))"
        case .empty(let editable, let caret, _, _): "empty(editable: \(editable), caret: \(caret != nil))"
        case .suppressed(let reason): "suppressed(\(reason.rawValue))"
        case .unsupported(let reason): "unsupported(\(reason.rawValue))"
        }
    }
}
