import Foundation

/// Instructions and prompts for the on-device model. Pure, so every rule is unit-tested.
/// Selected text appears only inside prompts sent to the local model; it is never logged.
enum WritingPrompts {
    /// Characters of text per request. Keeps prompt plus answer well inside the model's
    /// context window.
    static let chunkLimit = 2_400
    /// Longest selection the rewriting actions accept.
    static let maximumInputLength = 12_000
    /// Characters before the cursor sent for a prediction.
    static let predictionContextLength = 420

    // MARK: - Rewriting

    static func instructions(for task: WritingTask, guidance: WritingGuidance) -> String {
        var lines: [String] = []
        switch task {
        case .proofread:
            lines.append("You are a meticulous copy editor. Correct spelling, grammar, punctuation, capitalization and wrong-word errors (for example their/there, loose/lose) in the user's text.")
            lines.append("Keep the meaning, tone, wording, formatting, line breaks and language exactly as they are wherever they are already correct. Do not rephrase, add or remove content.")
        case .professional:
            lines.append("Rewrite the user's text in a clear, polished, professional tone suitable for work email and documents.")
            lines.append("Keep every fact, name, number and request. Keep it about the same length. Fix any spelling and grammar errors.")
        case .friendly:
            lines.append("Rewrite the user's text in a warm, friendly, natural tone, as if writing to a colleague you like.")
            lines.append("Keep every fact, name, number and request. Keep it about the same length. Fix any spelling and grammar errors.")
        case .concise:
            lines.append("Rewrite the user's text to be as concise as possible without losing any important information.")
            lines.append("Remove filler, repetition and redundant phrases. Keep names, numbers and requests. Fix any spelling and grammar errors.")
        case .clarity:
            lines.append("Improve the clarity of the user's text. Fix awkward phrasing, run-on sentences, needless repetition, vague wording and unnecessary passive voice.")
            lines.append("Keep the meaning, tone and approximate length. Fix any spelling and grammar errors.")
        case .custom(let instruction):
            lines.append("Transform the user's text according to this instruction: \(instruction.trimmingCharacters(in: .whitespacesAndNewlines))")
            lines.append("Keep anything the instruction doesn't ask you to change.")
        }
        lines.append("Write in the same language as the text\(guidance.languageName.map { " (usually \($0))" } ?? "").")
        if !guidance.personalWords.isEmpty {
            lines.append("These words are spelled correctly; keep them exactly as written: \(guidance.personalWords.prefix(40).joined(separator: ", ")).")
        }
        if task != .proofread, let tone = guidance.preferredToneKey, task.memoryKey == nil || task.isCustom {
            lines.append("The writer usually prefers a \(tone) style.")
        }
        lines.append("Reply with the rewritten text only. Do not add quotation marks, labels, explanations or notes.")
        return lines.joined(separator: "\n")
    }

    static func prompt(for text: String, guidance: WritingGuidance) -> String {
        var prompt = ""
        if !guidance.dictionaryHints.isEmpty {
            let hints = guidance.dictionaryHints.prefix(12).map { hint in
                hint.candidates.isEmpty ? "“\(hint.word)”" : "“\(hint.word)” (perhaps \(hint.candidates.prefix(3).map { "“\($0)”" }.joined(separator: " or ")))"
            }
            prompt += "The spell checker flagged: \(hints.joined(separator: ", ")). Use a suggestion when it fits the sentence.\n\n"
        }
        if !guidance.grammarHints.isEmpty {
            let hints = guidance.grammarHints.prefix(12).map { hint in
                hint.replacement.isEmpty ? "remove “\(hint.problem)”" : "“\(hint.problem)” → “\(hint.replacement)”"
            }
            prompt += "A grammar checker suggests: \(hints.joined(separator: ", ")). Apply a suggestion when it is right.\n\n"
        }
        prompt += "Text:\n\(text)"
        return prompt
    }

    /// Splits long text at paragraph, then sentence boundaries so each piece fits one
    /// request. Joining the pieces reproduces the input exactly.
    static func chunks(of text: String, limit: Int = chunkLimit) -> [String] {
        guard text.count > limit else { return [text] }
        var pieces: [String] = []
        var current = ""
        for unit in splitKeepingSeparators(text, separator: "\n") {
            if current.count + unit.count <= limit {
                current += unit
                continue
            }
            if !current.isEmpty { pieces.append(current) }
            current = ""
            if unit.count <= limit {
                current = unit
            } else {
                for sentence in sentences(in: unit) {
                    if current.count + sentence.count > limit, !current.isEmpty {
                        pieces.append(current)
                        current = ""
                    }
                    if sentence.count > limit {
                        var remaining = Substring(sentence)
                        while !remaining.isEmpty {
                            pieces.append(String(remaining.prefix(limit)))
                            remaining = remaining.dropFirst(limit)
                        }
                    } else {
                        current += sentence
                    }
                }
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    private static func splitKeepingSeparators(_ text: String, separator: Character) -> [String] {
        var units: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == separator {
                units.append(current)
                current = ""
            }
        }
        if !current.isEmpty { units.append(current) }
        return units
    }

    static func sentences(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasTerminator = false
        for character in text {
            if previousWasTerminator, character.isWhitespace {
                current.append(character)
                continue
            }
            if previousWasTerminator {
                result.append(current)
                current = ""
                previousWasTerminator = false
            }
            current.append(character)
            if ".!?…".contains(character) { previousWasTerminator = true }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: - Contextual spelling

    /// Trims surrounding text to the sentence containing the word.
    static func sentenceContext(before: String, after: String) -> (before: String, after: String) {
        let terminators: Set<Character> = [".", "!", "?", "\n", "…"]
        var head = String(before.reversed().prefix { !terminators.contains($0) }.reversed())
        head = String(head.drop { $0.isWhitespace })
        var tail = String(after.prefix { !terminators.contains($0) })
        if let terminator = after.dropFirst(tail.count).first, terminator != "\n" { tail.append(terminator) }
        return (head, tail)
    }

    static let choiceInstructions = """
    You check word choice. You get a sentence with one word in [brackets] and a list of options. Reply with the one option that is spelled and used correctly in that sentence. Reply with that option exactly as written in the list and nothing else.
    """

    static func choicePrompt(options: [String], word: String, before: String, after: String) -> String {
        "Sentence: \"\(before)[\(word)]\(after)\"\nOptions: \(options.joined(separator: " | "))"
    }

    /// Maps the model's reply onto one of the options, or nil when it chose something else.
    static func matchChoice(_ reply: String, options: [String]) -> String? {
        let cleaned = reply.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’.,;:!?[]()")))
        if let exact = options.first(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) { return exact }
        let words = Set(cleaned.lowercased().split { !($0.isLetter || $0 == "'" || $0 == "’") }.map(String.init))
        let mentioned = options.filter { words.contains($0.lowercased()) }
        return mentioned.count == 1 ? mentioned[0] : nil
    }

    // MARK: - Prediction

    /// Constant, so a session can be loaded before the person stops typing.
    static let predictionInstructions = """
    You are the predictive text engine of a keyboard. Given what someone is typing, reply with the one to three words they will most likely type next.
    If the text ends in the middle of a word, start by completing that word.
    Match their language, tone and style. Reply with only those words: no quotes, no explanation, and never repeat the text.
    """

    static func predictionPrompt(context: String, guidance: WritingGuidance) -> String {
        let text = String(context.suffix(predictionContextLength))
        var hints: [String] = []
        if !guidance.phrases.isEmpty {
            hints.append("Phrases this person often writes: \(guidance.phrases.prefix(10).map { "“\($0)”" }.joined(separator: "; ")).")
        }
        if !guidance.personalWords.isEmpty {
            hints.append("Words this person often uses: \(guidance.personalWords.prefix(20).joined(separator: ", ")).")
        }
        guard !hints.isEmpty else { return text }
        return hints.joined(separator: "\n") + "\n\nContinue this text:\n" + text
    }
}

/// Removes wrappers small models sometimes add around a rewrite.
enum WritingOutputCleaner {
    private static let labels = ["corrected text:", "rewritten text:", "text:", "here is the corrected text:", "here is the rewritten text:", "here's the rewritten text:", "here's the corrected text:"]

    static func clean(_ output: String, original: String) -> String {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.drop { $0 != "\n" }.dropFirst().description
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for label in labels where text.lowercased().hasPrefix(label) {
            text = String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        let originalTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotePairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("'", "'")]
        for (open, close) in quotePairs where text.count >= 2 && text.first == open && text.last == close
            && !(originalTrimmed.first == open && originalTrimmed.last == close) {
            text = String(text.dropFirst().dropLast())
        }
        // Keep the selection's own leading and trailing whitespace so replacing it doesn't
        // glue words together or drop a line break.
        let leading = original.prefix { $0.isWhitespace }
        let trailing = String(original.reversed().prefix { $0.isWhitespace }.reversed())
        return leading + text + trailing
    }
}

/// Turns raw model output into the text to insert after the cursor.
enum PredictionNormalizer {
    static let maximumWords = 3

    struct Suggestion: Sendable, Equatable {
        /// Text inserted at the cursor, including any leading space.
        var insertion: String
        /// The suggestion as shown in the bubble, without the leading space.
        var display: String

        /// The first word only, for “accept next word”.
        var firstWord: Suggestion {
            let leading = insertion.prefix { $0 == " " }
            let body = insertion.dropFirst(leading.count)
            guard let space = body.firstIndex(of: " ") else { return self }
            let word = String(body[..<space])
            return Suggestion(insertion: leading + word, display: word)
        }

        /// What remains after accepting the first word.
        var remainderAfterFirstWord: Suggestion? {
            let leading = insertion.prefix { $0 == " " }
            let body = insertion.dropFirst(leading.count)
            guard let space = body.firstIndex(of: " ") else { return nil }
            let rest = String(body[space...]).trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { return nil }
            return Suggestion(insertion: " " + rest, display: rest)
        }
    }

    /// The trailing letters of a word being typed, or empty after a space or punctuation.
    static func partialWord(in context: String) -> String {
        String(context.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" || $0 == "-" }.reversed())
    }

    static func normalize(_ raw: String, context: String) -> Suggestion? {
        var text = raw.replacingOccurrences(of: "\n", with: " ")
        text = text.trimmingCharacters(in: .whitespaces)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”‘`"))
        text = text.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
        guard !text.isEmpty else { return nil }

        // Models sometimes repeat the end of the context; drop any overlap.
        let tail = String(context.suffix(80))
        for length in stride(from: min(tail.count, text.count), through: 4, by: -1) {
            let suffix = String(tail.suffix(length))
            if text.lowercased().hasPrefix(suffix.lowercased()), suffix.contains(" ") {
                text = String(text.dropFirst(length)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard !text.isEmpty else { return nil }

        let partial = partialWord(in: context)
        var insertion: String
        var completesWord = false
        if !partial.isEmpty {
            // The model writes whole words: a reply starting with the partial word
            // completes it; anything else follows it as the next word.
            if text.lowercased().hasPrefix(partial.lowercased()), text.count > partial.count {
                insertion = String(text.dropFirst(partial.count))
                completesWord = true
            } else if text.lowercased() == partial.lowercased() {
                return nil
            } else {
                insertion = " " + text
            }
        } else if let last = context.last, !last.isWhitespace, !["(", "[", "{", "\"", "“", "'", "‘", "/", "-"].contains(last) {
            // Punctuation such as “,” or “.” needs a space before the next word.
            insertion = text.first.map { ".,;:!?)".contains($0) } == true ? text : " " + text
        } else {
            insertion = text
        }

        // At most three words.
        let leading = insertion.prefix { $0 == " " }
        var words = insertion.dropFirst(leading.count).split(separator: " ", omittingEmptySubsequences: true)
        guard !words.isEmpty else { return nil }
        if words.count > maximumWords { words = Array(words.prefix(maximumWords)) }
        insertion = leading + words.joined(separator: " ")
        // A completed word reads better whole (“tomorrow”, not “row”).
        let display = (completesWord ? partial + insertion : insertion).trimmingCharacters(in: .whitespaces)
        guard display.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return Suggestion(insertion: insertion, display: display)
    }
}

/// Turns a raw continuation from a text-completion model (Qwen), which continues the
/// text exactly — including the rest of a half-typed word — into a suggestion.
enum ContinuationNormalizer {
    static func normalize(_ raw: String, context: String) -> PredictionNormalizer.Suggestion? {
        var text = raw
        if let newline = text.firstIndex(where: \.isNewline) { text = String(text[..<newline]) }
        // Stop after the first sentence ends.
        if let end = text.firstIndex(where: { ".!?".contains($0) }) {
            text = String(text[...end])
        }
        let leading = String(text.prefix { $0 == " " })
        let body = text.dropFirst(leading.count)
        var words = body.split(separator: " ", omittingEmptySubsequences: true)
        guard !words.isEmpty else { return nil }
        if words.count > PredictionNormalizer.maximumWords { words = Array(words.prefix(PredictionNormalizer.maximumWords)) }
        // A single leading space is the word boundary; more would be the model's quirk.
        let insertion = (leading.isEmpty ? "" : " ") + words.joined(separator: " ")
        guard insertion.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        // Don't add a space after one the person already typed.
        let adjusted = context.last?.isWhitespace == true ? String(insertion.drop { $0 == " " }) : insertion
        guard !adjusted.isEmpty else { return nil }
        let completesWord = !adjusted.hasPrefix(" ") && !(context.last?.isWhitespace ?? true)
        let partial = completesWord ? PredictionNormalizer.partialWord(in: context) : ""
        return PredictionNormalizer.Suggestion(insertion: adjusted, display: (partial + adjusted).trimmingCharacters(in: .whitespaces))
    }
}

/// Word-level differences between the original and the rewrite, for highlighting.
enum TextDiff {
    enum Kind: Sendable, Equatable {
        case same
        case inserted
        case removed
    }

    struct Segment: Sendable, Equatable {
        var kind: Kind
        var text: String
    }

    /// Words, whitespace runs and punctuation as separate tokens.
    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsWord: Bool?
        var currentIsSpace = false
        for character in text {
            let isWord = character.isLetter || character.isNumber || character == "'" || character == "’"
            let isSpace = character.isWhitespace
            if isSpace {
                if currentIsSpace { current.append(character); continue }
                if !current.isEmpty { tokens.append(current) }
                current = String(character)
                currentIsSpace = true
                currentIsWord = nil
            } else if isWord {
                if currentIsWord == true { current.append(character); continue }
                if !current.isEmpty { tokens.append(current) }
                current = String(character)
                currentIsWord = true
                currentIsSpace = false
            } else {
                if !current.isEmpty { tokens.append(current) }
                current = String(character)
                currentIsWord = false
                currentIsSpace = false
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    static func segments(from original: String, to revised: String) -> [Segment] {
        let old = tokens(original)
        let new = tokens(revised)
        // Very long texts: show the result without a diff rather than spend time on it.
        guard old.count * new.count <= 4_000_000 else { return [Segment(kind: .same, text: revised)] }
        let difference = new.difference(from: old)
        var removedAt: [Int: [String]] = [:]
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, let element, _):
                removedAt[offset, default: []].append(element)
            case .insert(let offset, _, _):
                inserted.insert(offset)
            }
        }
        // Walk both sequences, emitting removals where they occurred in the old text.
        var segments: [Segment] = []
        var oldIndex = 0
        var newIndex = 0
        func append(_ kind: Kind, _ text: String) {
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text += text
            } else {
                segments.append(Segment(kind: kind, text: text))
            }
        }
        while oldIndex < old.count || newIndex < new.count {
            if oldIndex < old.count, removedAt[oldIndex] != nil {
                append(.removed, old[oldIndex])
                oldIndex += 1
            } else if newIndex < new.count, inserted.contains(newIndex) {
                append(.inserted, new[newIndex])
                newIndex += 1
            } else if newIndex < new.count {
                append(.same, new[newIndex])
                oldIndex += 1
                newIndex += 1
            } else {
                oldIndex += 1
            }
        }
        // Whitespace-only changes read as noise: fold them into unchanged text.
        return segments.compactMap { segment in
            guard segment.kind != .same, segment.text.allSatisfy(\.isWhitespace) else { return segment }
            return segment.kind == .removed ? nil : Segment(kind: .same, text: segment.text)
        }
    }

    /// Number of changed spans, ignoring whitespace.
    static func changeCount(_ segments: [Segment]) -> Int {
        var count = 0
        var previousWasChange = false
        for segment in segments {
            let isChange = segment.kind != .same && !segment.text.allSatisfy(\.isWhitespace)
            if isChange, !previousWasChange { count += 1 }
            previousWasChange = isChange || (previousWasChange && segment.text.allSatisfy(\.isWhitespace))
        }
        return count
    }

    /// Single-word substitutions (“teh” → “the”), for the style memory.
    static func wordSubstitutions(from original: String, to revised: String) -> [(String, String)] {
        let segments = segments(from: original, to: revised)
        var pairs: [(String, String)] = []
        for index in segments.indices.dropLast() {
            let removed = segments[index]
            let added = segments[index + 1]
            guard removed.kind == .removed, added.kind == .inserted else { continue }
            let from = removed.text.trimmingCharacters(in: .whitespaces)
            let to = added.text.trimmingCharacters(in: .whitespaces)
            guard !from.contains(" "), !to.contains(" "), from.contains(where: \.isLetter), to.contains(where: \.isLetter),
                  from.lowercased() != to.lowercased() else { continue }
            pairs.append((from, to))
        }
        return pairs
    }
}
