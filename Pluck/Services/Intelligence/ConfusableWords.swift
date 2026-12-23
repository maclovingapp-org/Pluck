import Foundation

/// Correctly spelled words that are often the wrong word (“there” for “their”). Apple
/// Intelligence only ever chooses within one of these groups, which keeps the small
/// on-device model from inventing replacements for words that are fine.
enum ConfusableWords {
    private static let groups: [[String]] = [
        ["their", "there", "they're"],
        ["your", "you're"],
        ["its", "it's"],
        ["whose", "who's"],
        ["then", "than"],
        ["to", "too", "two"],
        ["lose", "loose"],
        ["affect", "effect"],
        ["accept", "except"],
        ["advice", "advise"],
        ["breath", "breathe"],
        ["brake", "break"],
        ["choose", "chose"],
        ["complement", "compliment"],
        ["desert", "dessert"],
        ["were", "where", "we're"],
        ["weather", "whether"],
        ["quite", "quiet"],
        ["lead", "led"],
        ["passed", "past"],
        ["peak", "peek", "pique"],
        ["principal", "principle"],
        ["stationary", "stationery"],
        ["threw", "through", "thru"],
        ["wander", "wonder"],
        ["week", "weak"],
        ["hear", "here"],
        ["know", "no"],
        ["new", "knew"],
        ["right", "write"],
        ["by", "buy", "bye"],
        ["sight", "site", "cite"],
        ["piece", "peace"],
        ["role", "roll"],
        ["fair", "fare"],
        ["aloud", "allowed"],
        ["bare", "bear"],
        ["council", "counsel"],
        ["discreet", "discrete"],
        ["elicit", "illicit"],
        ["ensure", "insure"],
        ["farther", "further"],
        ["form", "from"],
        ["of", "off"],
        ["lightening", "lightning"],
        ["moral", "morale"],
        ["personal", "personnel"],
        ["precede", "proceed"],
        ["sole", "soul"],
        ["tail", "tale"],
        ["waist", "waste"],
        ["wait", "weight"],
        ["who", "whom"],
        ["a lot", "allot"],
        ["could of", "could have"],
    ]

    private static let index: [String: [String]] = {
        var map: [String: [String]] = [:]
        for group in groups where !group.contains(where: { $0.contains(" ") }) {
            for word in group { map[word] = group }
        }
        return map
    }()

    /// The other words in the group, matched to the original's capitalization.
    static func alternatives(for word: String) -> [String]? {
        guard let group = index[word.lowercased()] else { return nil }
        return group.filter { $0 != word.lowercased() }.map { matchCase($0, to: word) }
    }

    static func matchCase(_ word: String, to original: String) -> String {
        if original == original.uppercased(), original.count > 1 { return word.uppercased() }
        if let first = original.first, first.isUppercase { return word.prefix(1).uppercased() + word.dropFirst() }
        return word
    }
}
