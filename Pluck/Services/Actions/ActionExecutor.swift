import AppKit

/// Per-execution hooks supplied by the coordinator.
struct ExecutionContext {
    /// Returns focus to the source application and confirms it is still frontmost.
    /// Required before any synthetic keystroke.
    var prepareTarget: @MainActor () async -> Bool
    /// True once the user has confirmed a `needsConfirmation` outcome for this action.
    var isConfirmed = false
}

/// Runs actions and reports typed outcomes. Local transformations run synchronously on
/// the main actor; they are bounded by the selection size limit and are effectively
/// instantaneous. Nothing here logs selection content.
@MainActor
final class ActionExecutor {
    static let maximumLinksToOpen = 12

    private let pasteboard: any PasteboardClient
    private let keystrokes: any KeystrokeSending
    private let workspace: any WorkspaceOpening
    private let replacer: TextReplacer
    private let shortcuts: ShortcutRunner
    private let spelling: any SpellingChecking
    private let configuration: () -> PluckConfiguration
    /// Adds a word to the style memory's personal words.
    var learnWord: ((String) -> Void)?

    init(
        pasteboard: any PasteboardClient,
        keystrokes: any KeystrokeSending,
        workspace: any WorkspaceOpening,
        replacer: TextReplacer,
        shortcuts: ShortcutRunner,
        spelling: any SpellingChecking,
        configuration: @escaping () -> PluckConfiguration
    ) {
        self.pasteboard = pasteboard
        self.keystrokes = keystrokes
        self.workspace = workspace
        self.replacer = replacer
        self.shortcuts = shortcuts
        self.spelling = spelling
        self.configuration = configuration
    }

    func execute(_ descriptor: ActionDescriptor, snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        guard snapshot.origin != .preview else { return .unsupported("Previews don’t run actions.") }
        switch descriptor.kind {
        case .builtIn(let action):
            return await execute(action, snapshot: snapshot, context: context)
        case .custom(let custom):
            return await execute(custom, snapshot: snapshot, context: context)
        }
    }

    func runFollowUp(_ command: FollowUp.Command, snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        switch command {
        case .copyText(let text):
            pasteboard.writeString(text)
            return .success(ActionFeedback(message: "Copied", symbol: "checkmark"))
        case .replaceSelection(let text):
            return await replace(snapshot, with: text, feedback: "Replaced", context: context)
        case .correctSpelling(let word):
            return await replace(snapshot, with: word, feedback: "Corrected", context: context)
        case .applyRewrite, .copyRewrite, .retryRewrite:
            // The coordinator owns the preview card and resolves these itself.
            return .unsupported("Unavailable.")
        case .dismiss:
            return .handedOff
        }
    }

    // MARK: - Built-in actions

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func execute(_ action: BuiltInAction, snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        let text = snapshot.text
        switch action {
        case .copy:
            return await copy(snapshot, context: context)
        case .copyPlainText:
            pasteboard.writeString(text)
            return .success(ActionFeedback(message: "Copied as Plain Text"))
        case .cut:
            return await cut(snapshot, context: context)
        case .paste, .replaceWithClipboard:
            guard pasteboard.summary().hasText else { return .unsupported("The clipboard is empty.") }
            if case .local = snapshot.origin, let clip = pasteboard.string() {
                return await replace(snapshot, with: clip, feedback: action == .paste ? "Pasted" : "Replaced", context: context)
            }
            guard await context.prepareTarget() else { return .targetChanged }
            await keystrokes.send(.paste)
            return .success(ActionFeedback(message: action == .paste ? "Pasted" : "Replaced"))
        case .pastePlainText:
            guard let clip = pasteboard.string() else { return .unsupported("The clipboard has no text.") }
            if case .local = snapshot.origin {
                return await replace(snapshot, with: clip, feedback: "Pasted", context: context)
            }
            guard await context.prepareTarget() else { return .targetChanged }
            let transaction = PasteboardTransaction(pasteboard: pasteboard)
            guard await transaction.perform(temporaryText: clip, during: { [keystrokes] in await keystrokes.send(.paste) }) != .clipboardTooLarge else {
                return .recoverableError(Self.clipboardTooLargeMessage)
            }
            return .success(ActionFeedback(message: "Pasted as Plain Text"))
        case .delete:
            return await replace(snapshot, with: "", feedback: "Deleted", context: context)
        case .searchWeb:
            return searchWeb(text)
        case .lookUp:
            let term = snapshot.trimmedText
            guard let encoded = term.addingPercentEncoding(withAllowedCharacters: TextTransformer.unreservedCharacters),
                  let url = URL(string: "dict://\(encoded)") else { return .recoverableError("Couldn’t open Dictionary.") }
            return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open Dictionary.")
        case .share:
            return .presentShare(text)
        case .textStatistics:
            let statistics = TextStatistics(text)
            let detail = "\(statistics.charactersExcludingSpaces.formatted()) characters without spaces"
            return .information(ResultCard(symbol: "number", title: statistics.summary, detail: detail, tone: .neutral, followUps: [
                FollowUp(id: "copy-count", title: "Copy", symbol: "doc.on.doc", command: .copyText(statistics.summary)),
            ]))
        case .uppercase, .lowercase, .capitalizeWords, .sentenceCase, .titleCase, .trimWhitespace, .collapseWhitespace,
             .joinLines, .sortLines, .wrapInQuotes, .wrapInParentheses, .markdownInlineCode, .markdownBold:
            guard let transform = action.transform else { return .unsupported("Unavailable.") }
            return await transformSelection(snapshot, transform: transform, title: action.title, context: context)
        case .formatJSON, .minifyJSON, .urlEncode, .urlDecode:
            guard let transform = action.transform else { return .unsupported("Unavailable.") }
            if snapshot.isEditable {
                return await transformSelection(snapshot, transform: transform, title: action.title, context: context)
            }
            do {
                let output = try TextTransformer.apply(transform, to: text)
                pasteboard.writeString(output)
                return .success(ActionFeedback(message: "Copied \(action.title) Result"))
            } catch {
                return .recoverableError(errorMessage(for: error))
            }
        case .markdownLink:
            let link = LinkDetector.standaloneWebLink(in: text) ?? pasteboard.summary().webURL
            guard let link else { return .unsupported("Copy a URL first, or select one.") }
            return await replace(snapshot, with: TextTransformer.markdownLink(text: text, url: link), feedback: "Markdown Link", context: context)
        case .openLink:
            guard let url = LinkDetector.webLinks(in: text).first else { return .unsupported("No link found.") }
            return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open the link.")
        case .openAllLinks:
            let links = Array(LinkDetector.webLinks(in: text).prefix(Self.maximumLinksToOpen))
            guard !links.isEmpty else { return .unsupported("No links found.") }
            guard context.isConfirmed else {
                return .needsConfirmation(ConfirmationRequest(
                    actionID: action.actionID,
                    symbol: "rectangle.stack",
                    title: "Open \(links.count) links?",
                    detail: "Each opens in your browser.",
                    confirmTitle: "Open"
                ))
            }
            for link in links { workspace.open(link) }
            return .handedOff
        case .composeEmail:
            guard let address = EmailDetector.standaloneAddress(in: text),
                  let url = URL(string: "mailto:\(address)"), URLSafetyPolicy.isAllowed(url, for: .template) else {
                return .unsupported("That isn’t an email address.")
            }
            return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open Mail.")
        case .revealInFinder:
            guard let path = FilePathDetector.existingPath(in: text) else { return .unsupported("That file no longer exists.") }
            workspace.revealInFinder(path: path)
            return .handedOff
        case .openInMaps:
            let query = String(snapshot.trimmedText.prefix(300))
            guard let encoded = query.addingPercentEncoding(withAllowedCharacters: TextTransformer.unreservedCharacters),
                  let url = URL(string: "maps://?q=\(encoded)") else { return .recoverableError("Couldn’t open Maps.") }
            return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open Maps.")
        case .copyShellEscaped:
            pasteboard.writeString(ShellEscaper.escape(text))
            return .success(ActionFeedback(message: "Copied for Shell"))
        case .calculate:
            guard let result = ArithmeticEvaluator.evaluateForDisplay(text) else {
                return .unsupported("That isn’t an arithmetic expression.")
            }
            let plain = ArithmeticEvaluator.plainString(result.value)
            var followUps = [FollowUp(id: "copy-result", title: "Copy", symbol: "doc.on.doc", command: .copyText(plain))]
            if snapshot.isEditable {
                followUps.append(FollowUp(id: "insert-result", title: "Replace", symbol: nil, command: .replaceSelection(plain), isPrimary: true))
            }
            let expression = snapshot.trimmedText.count > 40 ? String(snapshot.trimmedText.prefix(40)) + "…" : snapshot.trimmedText
            return .information(ResultCard(symbol: "equal", title: "= \(result.formatted)", detail: expression, tone: .neutral, followUps: followUps))
        case .checkSpelling:
            let word = snapshot.trimmedText
            let suggestions = Array(spelling.suggestions(for: word).prefix(3))
            guard !suggestions.isEmpty else {
                return .information(ResultCard(symbol: "textformat.abc.dottedunderline", title: "No suggestions", detail: nil, tone: .neutral))
            }
            let followUps = suggestions.enumerated().map { index, suggestion in
                FollowUp(id: "spelling-\(index)", title: suggestion, symbol: nil, command: .correctSpelling(suggestion), isPrimary: index == 0)
            }
            return .information(ResultCard(symbol: "textformat.abc.dottedunderline", title: "Spelling", detail: nil, tone: .neutral, followUps: followUps))
        case .proofread, .rewriteProfessional, .rewriteFriendly, .rewriteConcise, .improveClarity, .customInstruction:
            guard let task = action.writingTask else { return .unsupported("Unavailable.") }
            guard snapshot.text.utf16.count <= WritingPrompts.maximumInputLength else {
                return .unsupported(WritingModelError.tooLong.message)
            }
            return .startWriting(task)
        case .learnWord:
            let word = snapshot.trimmedText
            guard let learnWord, !word.isEmpty else { return .unsupported("Style memory is off.") }
            learnWord(word)
            return .success(ActionFeedback(message: "Learned “\(word)”", symbol: "character.book.closed.fill"))
        }
    }

    // MARK: - Custom actions

    private func execute(_ custom: CustomActionDefinition, snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        switch custom.kind {
        case .webSearch(let template), .openURL(let template):
            let query = normalizedQuery(snapshot.text)
            guard let url = URLTemplate(template).url(for: query) else {
                return .recoverableError("This action’s URL isn’t valid. Edit it in Settings.")
            }
            return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open the URL.")
        case .wrap(let prefix, let suffix):
            return await replace(snapshot, with: prefix + snapshot.text + suffix, feedback: custom.name, context: context)
        case .transform(let steps):
            do {
                let output = try TextTransformer.apply(steps, to: snapshot.text)
                return await replace(snapshot, with: output, feedback: custom.name, context: context)
            } catch {
                return .recoverableError(errorMessage(for: error))
            }
        case .shortcut(let name):
            if custom.confirmsBeforeSending, !context.isConfirmed {
                return .needsConfirmation(ConfirmationRequest(
                    actionID: custom.actionID,
                    symbol: "square.on.square.dashed",
                    title: "Send to “\(name)”?",
                    detail: "The selection leaves Pluck and goes to this Shortcut.",
                    confirmTitle: "Send"
                ))
            }
            do {
                let output = try await shortcuts.run(shortcut: name, input: snapshot.text)
                let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    return .success(ActionFeedback(message: "Sent to \(name)"))
                }
                var followUps = [FollowUp(id: "copy-output", title: "Copy", symbol: "doc.on.doc", command: .copyText(trimmed))]
                if snapshot.isEditable {
                    followUps.append(FollowUp(id: "replace-output", title: "Replace", symbol: nil, command: .replaceSelection(trimmed), isPrimary: true))
                }
                let preview = trimmed.count > 48 ? String(trimmed.prefix(48)) + "…" : trimmed
                return .information(ResultCard(symbol: "square.on.square.dashed", title: preview, detail: name, tone: .success, followUps: followUps))
            } catch {
                return .recoverableError(error.description)
            }
        }
    }

    // MARK: - Helpers

    private func copy(_ snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        if snapshot.origin == .accessibility, await context.prepareTarget() {
            // A real Copy preserves rich text and images the app puts on the clipboard.
            let before = pasteboard.changeCount
            await keystrokes.send(.copy)
            if await waitForPasteboardChange(since: before) {
                return .success(ActionFeedback(message: "Copied"))
            }
        }
        pasteboard.writeString(snapshot.text)
        return .success(ActionFeedback(message: "Copied"))
    }

    private func cut(_ snapshot: SelectionSnapshot, context: ExecutionContext) async -> ActionOutcome {
        guard snapshot.isEditable else { return .unsupported("This text can’t be edited.") }
        if snapshot.origin == .accessibility {
            guard await context.prepareTarget() else { return .targetChanged }
            let before = pasteboard.changeCount
            await keystrokes.send(.cut)
            if await waitForPasteboardChange(since: before) {
                return .success(ActionFeedback(message: "Cut", symbol: "scissors"))
            }
        }
        // Fallback: copy the text ourselves, then remove it.
        pasteboard.writeString(snapshot.text)
        switch await replacer.replace(snapshot, with: "", prepareTarget: context.prepareTarget) {
        case .replaced: return .success(ActionFeedback(message: "Cut", symbol: "scissors"))
        case .targetChanged: return .targetChanged
        case .unsupported: return .unsupported("This text can’t be edited.")
        case .clipboardTooLarge: return .recoverableError(Self.clipboardTooLargeMessage)
        }
    }

    private func transformSelection(_ snapshot: SelectionSnapshot, transform: TextTransform, title: String, context: ExecutionContext) async -> ActionOutcome {
        do {
            let output = try TextTransformer.apply(transform, to: snapshot.text)
            return await replace(snapshot, with: output, feedback: title, context: context)
        } catch {
            return .recoverableError(errorMessage(for: error))
        }
    }

    private func replace(_ snapshot: SelectionSnapshot, with text: String, feedback: String, context: ExecutionContext) async -> ActionOutcome {
        switch await replacer.replace(snapshot, with: text, prepareTarget: context.prepareTarget) {
        case .replaced:
            return .success(ActionFeedback(message: feedback, symbol: "checkmark"))
        case .targetChanged:
            return .targetChanged
        case .unsupported:
            return .unsupported("This text can’t be changed from Pluck.")
        case .clipboardTooLarge:
            return .recoverableError(Self.clipboardTooLargeMessage)
        }
    }

    static let clipboardTooLargeMessage = "The clipboard holds too much to restore afterwards. Clear it or copy something smaller, then try again."

    private func searchWeb(_ text: String) -> ActionOutcome {
        let settings = configuration().general
        let templateString = settings.searchEngine == .custom ? settings.customSearchTemplate : (settings.searchEngine.template ?? "")
        guard let url = URLTemplate(templateString).url(for: normalizedQuery(text)) else {
            return .recoverableError("The search engine URL isn’t valid. Check Settings › General.")
        }
        return workspace.open(url) ? .handedOff : .recoverableError("Couldn’t open your browser.")
    }

    /// Collapses line breaks and runs of spaces so multi-line selections search sensibly.
    private func normalizedQuery(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(URLTemplate.maximumSelectionLength))
    }

    private func waitForPasteboardChange(since changeCount: Int, timeout: Duration = .milliseconds(450)) async -> Bool {
        var waited: Duration = .zero
        while pasteboard.changeCount == changeCount, waited < timeout {
            try? await Task.sleep(for: .milliseconds(15))
            waited += .milliseconds(15)
        }
        return pasteboard.changeCount != changeCount
    }

    private func errorMessage(for error: any Error) -> String {
        switch error as? TextTransformer.Failure {
        case .invalidJSON: "That isn’t valid JSON."
        case .notPercentEncoded: "There’s nothing to decode."
        case .tooLarge: "The selection is too long."
        case nil: "Something went wrong."
        }
    }
}
