import Foundation
import Testing
@testable import Pluck

@Suite("JSON formatting")
struct JSONFormatterTests {
    @Test func formatsPreservingKeyOrderAndLiterals() throws {
        // Built from scalars so tooling never rewrites the escape sequences.
        let escaped = String(UnicodeScalar(92)) + "u00e9" + String(UnicodeScalar(92)) + "n"
        let input = #"{"b":"x y","a":[1,2.50,-3e2],"c":{},"d":[],"e":""# + escaped + #"","f":"é"}"#
        let expected = """
        {
          "b": "x y",
          "a": [
            1,
            2.50,
            -3e2
          ],
          "c": {},
          "d": [],
          "e": "ESCAPED",
          "f": "é"
        }
        """.replacingOccurrences(of: "ESCAPED", with: escaped)
        #expect(try JSONFormatter.format(input) == expected)
    }

    @Test func minifiesWithoutTouchingStrings() throws {
        let input = """
        {
          "b" : "x y",
          "a" : [ 1 , true , null ]
        }
        """
        #expect(try JSONFormatter.minify(input) == #"{"b":"x y","a":[1,true,null]}"#)
    }

    @Test(arguments: [
        #"{"a":1,}"#,
        "{'a':1}",
        "[1 2]",
        #"{"a":01}"#,
        #"{"a" 1}"#,
        #"{"a":tru}"#,
        "[\"tab\there\"]",
        #"{"a":"\x"}"#,
        "[1,2",
        #"{"a":1}}"#,
    ])
    func rejectsInvalidJSON(_ input: String) {
        #expect(!JSONFormatter.isValidContainer(input))
    }

    @Test func requiresObjectOrArray() {
        #expect(throws: JSONFormatter.Failure.notContainer) { try JSONFormatter.format("42") }
        #expect(throws: JSONFormatter.Failure.notContainer) { try JSONFormatter.format(#""text""#) }
        #expect(JSONFormatter.isValidContainer("  [ ]  "))
    }

    @Test func limitsDepth() {
        let deep = String(repeating: "[", count: 300) + String(repeating: "]", count: 300)
        #expect(throws: JSONFormatter.Failure.tooDeep) { try JSONFormatter.format(deep) }
        let fine = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        #expect(JSONFormatter.isValidContainer(fine))
    }

    @Test func roundTripsThroughFormatAndMinify() throws {
        let input = #"{"name":"Pluck","tags":["mac","text"],"nested":{"ok":true,"value":null}}"#
        #expect(try JSONFormatter.minify(JSONFormatter.format(input)) == input)
    }
}

@Suite("Arithmetic parser")
struct ArithmeticEvaluatorTests {
    @Test(arguments: [
        ("(12 + 30) × 2", 84.0),
        ("2^10 - 24", 1000.0),
        ("10 / 4", 2.5),
        ("2^3^2", 512.0),
        ("-3 + 5", 2.0),
        ("7 % 3", 1.0),
        ("1,000 + 1", 1001.0),
        ("6 ÷ 3 − 1", 1.0),
        ("0.1 + 0.2 =", 0.30000000000000004),
        ("-(2 + 3) * 2", -10.0),
    ])
    func evaluates(_ expression: String, _ expected: Double) throws {
        #expect(try ArithmeticEvaluator.evaluate(expression) == expected)
    }

    @Test func rejectsUnsafeOrMalformedInput() {
        #expect(throws: ArithmeticEvaluator.Failure.unexpectedCharacter) { try ArithmeticEvaluator.evaluate("rm -rf /") }
        #expect(throws: ArithmeticEvaluator.Failure.unexpectedCharacter) { try ArithmeticEvaluator.evaluate("$(whoami)") }
        #expect(throws: ArithmeticEvaluator.Failure.unexpectedCharacter) { try ArithmeticEvaluator.evaluate("sqrt(4)") }
        #expect(throws: ArithmeticEvaluator.Failure.malformed) { try ArithmeticEvaluator.evaluate("3 * (2 + ") }
        #expect(throws: ArithmeticEvaluator.Failure.divisionByZero) { try ArithmeticEvaluator.evaluate("1/0") }
        #expect(throws: ArithmeticEvaluator.Failure.notFinite) { try ArithmeticEvaluator.evaluate("2^10000") }
        #expect(throws: ArithmeticEvaluator.Failure.empty) { try ArithmeticEvaluator.evaluate("  =") }
        #expect(throws: ArithmeticEvaluator.Failure.tooLong) { try ArithmeticEvaluator.evaluate(String(repeating: "1+", count: 200) + "1") }
        let deep = String(repeating: "(", count: 40) + "1" + String(repeating: ")", count: 40)
        #expect(throws: ArithmeticEvaluator.Failure.tooDeep) { try ArithmeticEvaluator.evaluate(deep) }
    }

    @Test(arguments: [
        ("12 + 30", true),
        ("10-3", true),
        ("(1+2)", true),
        ("2024-01-05", false),
        ("555-1234", false),
        ("5/1/24", false),
        ("42", false),
        ("-5", false),
        ("1.2.3", false),
        ("3.14", false),
        ("hello + 1", false),
    ])
    func detectsLikelyExpressions(_ text: String, _ expected: Bool) {
        #expect(ArithmeticEvaluator.isLikelyExpression(text) == expected)
    }

    @Test func formatsResults() {
        let english = Locale(identifier: "en_US")
        #expect(ArithmeticEvaluator.format(0.1 + 0.2, locale: english) == "0.3")
        #expect(ArithmeticEvaluator.format(1234567, locale: english) == "1,234,567")
        #expect(ArithmeticEvaluator.plainString(84) == "84")
        #expect(ArithmeticEvaluator.plainString(2.5) == "2.5")
        #expect(ArithmeticEvaluator.plainString(-0.125) == "-0.125")
    }
}
