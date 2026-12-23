import Foundation
import Testing
@testable import Pluck

@Suite("Text transformations")
struct TextTransformerTests {
    let english = Locale(identifier: "en_US")

    @Test func caseConversionsAreLocaleAware() throws {
        #expect(try TextTransformer.apply(.uppercase, to: "straße", locale: Locale(identifier: "de_DE")) == "STRASSE")
        #expect(try TextTransformer.apply(.uppercase, to: "istanbul", locale: Locale(identifier: "tr_TR")) == "İSTANBUL")
        #expect(try TextTransformer.apply(.lowercase, to: "ÉLAN Ø", locale: english) == "élan ø")
    }

    @Test func capitalizeWordsKeepsApostrophesInsideWords() throws {
        #expect(try TextTransformer.apply(.capitalizeWords, to: "hello wORLD, it's l’été", locale: english) == "Hello World, It's L’été")
    }

    @Test func sentenceCaseCapitalizesSentencesAndPronounI() throws {
        let input = "hello WORLD. this is i. new line\nnext thing! and i’m done"
        let expected = "Hello world. This is I. New line\nNext thing! And I’m done"
        #expect(try TextTransformer.apply(.sentenceCase, to: input, locale: english) == expected)
    }

    @Test func whitespaceOperations() throws {
        #expect(try TextTransformer.apply(.trimWhitespace, to: "  \n hello \t\n") == "hello")
        #expect(try TextTransformer.apply(.collapseWhitespace, to: "a  \t b   \nc   d  ") == "a b\nc d")
        #expect(try TextTransformer.apply(.joinLines, to: "one\n  two  \n\nthree") == "one two three")
    }

    @Test func lineOperationsPreserveTrailingNewline() throws {
        #expect(try TextTransformer.apply(.sortLines, to: "banana\napple\nCherry\n") == "apple\nbanana\nCherry\n")
        #expect(try TextTransformer.apply(.sortLinesDescending, to: "a\nc\nb") == "c\nb\na")
        #expect(try TextTransformer.apply(.reverseLines, to: "1\n2\n3") == "3\n2\n1")
        #expect(try TextTransformer.apply(.removeDuplicateLines, to: "a\nb\na\nc") == "a\nb\nc")
        #expect(try TextTransformer.apply(.removeBlankLines, to: "a\n\n  \nb") == "a\nb")
        #expect(try TextTransformer.apply(.sortLines, to: "b\r\na\r\n") == "a\r\nb\r\n")
    }

    @Test func wrappingKeepsOuterWhitespaceOutside() throws {
        #expect(try TextTransformer.apply(.wrapInQuotes, to: " hi ", locale: english) == " “hi” ")
        #expect(try TextTransformer.apply(.wrapInParentheses, to: "note") == "(note)")
        #expect(try TextTransformer.apply(.markdownBold, to: " word ") == " **word** ")
    }

    @Test func markdownCodeHandlesBackticksAndMultipleLines() throws {
        #expect(try TextTransformer.apply(.markdownInlineCode, to: "value") == "`value`")
        #expect(try TextTransformer.apply(.markdownInlineCode, to: "a`b") == "``a`b``")
        #expect(try TextTransformer.apply(.markdownInlineCode, to: "`x`") == "`` `x` ``")
        #expect(try TextTransformer.apply(.markdownInlineCode, to: "a\nb") == "```\na\nb\n```")
    }

    @Test func markdownLinkEscapesLabelAndDestination() throws {
        let url = try #require(URL(string: "https://example.com/a(b)"))
        #expect(TextTransformer.markdownLink(text: "see [docs]", url: url) == "[see \\[docs\\]](https://example.com/a%28b%29)")
    }

    @Test func urlEncodingUsesUnreservedSet() throws {
        #expect(try TextTransformer.apply(.urlEncode, to: "a b&c=d/é") == "a%20b%26c%3Dd%2F%C3%A9")
        #expect(try TextTransformer.apply(.urlDecode, to: "a%20b%26c") == "a b&c")
        #expect(throws: TextTransformer.Failure.notPercentEncoded) {
            try TextTransformer.apply(.urlDecode, to: "plain text")
        }
    }

    @Test func shellEscaping() {
        #expect(ShellEscaper.escape("simple-path/file.txt") == "simple-path/file.txt")
        #expect(ShellEscaper.escape("it's here") == "'it'\\''s here'")
        #expect(ShellEscaper.escape("$(rm -rf ~)") == "'$(rm -rf ~)'")
        #expect(ShellEscaper.escape("") == "''")
    }

    @Test func chainedTransforms() throws {
        let result = try TextTransformer.apply([.trimWhitespace, .removeBlankLines, .sortLines], to: "\n c\n\na\nb \n")
        #expect(result == "a\nb\nc")
    }

    @Test func unicodeIsNeverSplit() throws {
        let text = "👍🏽 Cafe\u{301} 👨‍👩‍👧‍👦 مرحبا 日本語"
        let upper = try TextTransformer.apply(.uppercase, to: text, locale: english)
        #expect(upper.contains("👍🏽"))
        #expect(upper.contains("👨‍👩‍👧‍👦"))
        #expect(upper.contains("CAFE\u{301}"))
        #expect(try TextTransformer.apply(.wrapInParentheses, to: "👨‍👩‍👧‍👦") == "(👨‍👩‍👧‍👦)")
        #expect(try TextTransformer.apply(.urlDecode, to: TextTransformer.urlEncode(text)) == text)
    }

    @Test func oversizedInputIsRejected() {
        let huge = String(repeating: "a", count: TextTransformer.maximumInputLength + 1)
        #expect(throws: TextTransformer.Failure.tooLarge) {
            try TextTransformer.apply(.uppercase, to: huge)
        }
    }
}

@Suite("Title Case rules")
struct TitleCaserTests {
    let english = Locale(identifier: "en_US")

    @Test(arguments: [
        ("the lord of the rings", "The Lord of the Rings"),
        ("a tale of two cities", "A Tale of Two Cities"),
        ("iPhone and NASA: a new hope", "iPhone and NASA: A New Hope"),
        ("state-of-the-art design", "State-of-the-Art Design"),
        ("visit example.com today", "Visit example.com Today"),
        ("what is it for", "What Is It For"),
        ("\"the end\" of it", "\"The End\" of It"),
        ("email me at a@b.com now", "Email Me at a@b.com Now"),
        ("version 2.0 is out", "Version 2.0 Is Out"),
    ])
    func titleCase(input: String, expected: String) {
        #expect(TitleCaser.titleCase(input, locale: english) == expected)
    }

    @Test func preservesWhitespaceExactly() {
        #expect(TitleCaser.titleCase("  hello   world \n", locale: english) == "  Hello   World \n")
        #expect(TitleCaser.titleCase("", locale: english) == "")
    }
}

@Suite("Text statistics")
struct TextStatisticsTests {
    @Test func countsWordsCharactersAndLines() {
        let stats = TextStatistics("Hello world")
        #expect(stats.words == 2)
        #expect(stats.characters == 11)
        #expect(stats.lines == 1)
    }

    @Test func countsGraphemeClusters() {
        let stats = TextStatistics("👍🏽 café\ne\u{301}\n")
        #expect(stats.characters == 9)
        #expect(stats.lines == 2)
        #expect(stats.charactersExcludingSpaces == 6)
    }

    @Test func emptyText() {
        let stats = TextStatistics("")
        #expect(stats.words == 0)
        #expect(stats.characters == 0)
        #expect(stats.lines == 0)
    }
}
