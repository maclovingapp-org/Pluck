import Foundation
import Testing
@testable import Pluck

@Suite("Wildcard patterns")
struct WildcardPatternTests {
    @Test func matching() {
        #expect(WildcardPattern("*secret*").matches("My SECRET document"))
        #expect(WildcardPattern("a?c").matches("abc"))
        #expect(!WildcardPattern("a?c").matches("abbc"))
        #expect(WildcardPattern("Bank*").matches("bank of mars"))
        #expect(!WildcardPattern("Bank*").matches("My Bank"))
        #expect(WildcardPattern("**").matches(""))
        #expect(WildcardPattern("exact").matches("EXACT"))
        #expect(!WildcardPattern("exact").matches("exactly"))
        #expect(WildcardPattern("  ").isEmpty)
    }
}

@Suite("App rules")
struct AppRuleEvaluatorTests {
    private func configuration() -> PluckConfiguration {
        var configuration = PluckConfiguration()
        configuration.excludedApplications = [ExcludedApplication(bundleIdentifier: "com.example.excluded", displayName: "Excluded")]
        var deck = DeckConfiguration.standard
        deck.primary = [ActionSlot(.copy)]
        configuration.profiles = [
            AppProfile(bundleIdentifier: "com.example.profiled", displayName: "Profiled", deck: deck),
            AppProfile(bundleIdentifier: "com.example.disabled", displayName: "Disabled", deck: deck, isEnabled: false),
        ]
        configuration.windowTitleRules = [
            WindowTitleRule(pattern: "*Private*"),
            WindowTitleRule(pattern: "Bank*", bundleIdentifier: "com.apple.Safari"),
            WindowTitleRule(pattern: "*Disabled*", isEnabled: false),
        ]
        return configuration
    }

    @Test func excludedAndAlwaysExcludedApps() {
        let evaluator = AppRuleEvaluator(configuration: configuration())
        #expect(evaluator.evaluate(bundleIdentifier: "com.example.excluded", windowTitle: nil) == .excluded(.excludedApplication))
        #expect(evaluator.evaluate(bundleIdentifier: "com.1password.1password", windowTitle: nil) == .excluded(.excludedApplication))
        #expect(evaluator.evaluate(bundleIdentifier: "com.apple.loginwindow", windowTitle: nil) == .excluded(.excludedApplication))
    }

    @Test func profilesOverrideTheDefaultDeck() {
        let configuration = configuration()
        let evaluator = AppRuleEvaluator(configuration: configuration)
        guard case .allowed(let deck, let name) = evaluator.evaluate(bundleIdentifier: "com.example.profiled", windowTitle: nil) else {
            Issue.record("Expected allowed")
            return
        }
        #expect(name == "Profiled")
        #expect(deck.primary.map(\.actionID) == [.builtIn(.copy)])
        #expect(evaluator.evaluate(bundleIdentifier: "com.example.disabled", windowTitle: nil) == .allowed(deck: configuration.defaultDeck, profileName: nil))
        #expect(evaluator.evaluate(bundleIdentifier: "com.example.other", windowTitle: nil) == .allowed(deck: configuration.defaultDeck, profileName: nil))
    }

    @Test func windowTitleRules() {
        let evaluator = AppRuleEvaluator(configuration: configuration())
        #expect(evaluator.evaluate(bundleIdentifier: "com.example.other", windowTitle: "Private Browsing") == .excluded(.excludedWindow))
        #expect(evaluator.evaluate(bundleIdentifier: "com.apple.Safari", windowTitle: "Bank of Mars — Login") == .excluded(.excludedWindow))
        if case .excluded = evaluator.evaluate(bundleIdentifier: "com.example.other", windowTitle: "Bank of Mars") {
            Issue.record("App-specific rule applied to another app")
        }
        if case .excluded = evaluator.evaluate(bundleIdentifier: "com.example.other", windowTitle: "Disabled thing") {
            Issue.record("Disabled rule applied")
        }
    }

    @Test func windowTitlesAreOnlyReadWhenARuleCouldApply() {
        var configuration = PluckConfiguration()
        #expect(!AppRuleEvaluator(configuration: configuration).needsWindowTitle(for: "com.apple.Safari"))
        configuration.windowTitleRules = [WindowTitleRule(pattern: "Bank*", bundleIdentifier: "com.apple.Safari")]
        #expect(AppRuleEvaluator(configuration: configuration).needsWindowTitle(for: "com.apple.Safari"))
        #expect(!AppRuleEvaluator(configuration: configuration).needsWindowTitle(for: "com.apple.TextEdit"))
    }
}

@Suite("Selection eligibility policy")
struct SelectionEligibilityPolicyTests {
    let policy = SelectionEligibilityPolicy(ownBundleIdentifier: "com.macloving.pluck", ownProcessIdentifier: 100)

    @Test func secureInputAndLockSuppressEverything() {
        #expect(policy.evaluateSource(bundleIdentifier: "com.apple.TextEdit", processIdentifier: 5, secureInputActive: true, screenLocked: false) == .suppress(.secureInput))
        #expect(policy.evaluateSource(bundleIdentifier: "com.apple.TextEdit", processIdentifier: 5, secureInputActive: false, screenLocked: true) == .suppress(.screenLocked))
    }

    @Test func pluckAndSecureSurfacesAreSuppressed() {
        #expect(policy.evaluateSource(bundleIdentifier: "com.macloving.pluck", processIdentifier: 7, secureInputActive: false, screenLocked: false) == .suppress(.ownApplication))
        #expect(policy.evaluateSource(bundleIdentifier: "com.other", processIdentifier: 100, secureInputActive: false, screenLocked: false) == .suppress(.ownApplication))
        #expect(policy.evaluateSource(bundleIdentifier: "com.bitwarden.desktop", processIdentifier: 7, secureInputActive: false, screenLocked: false) == .suppress(.excludedApplication))
        #expect(policy.evaluateSource(bundleIdentifier: "com.apple.TextEdit", processIdentifier: 7, secureInputActive: false, screenLocked: false) == .allow)
    }

    @Test func whitespaceAndSizeRules() {
        #expect(policy.evaluateText("", trigger: .pointerSelection, maximumLength: 100) == nil)
        #expect(policy.evaluateText("  \n ", trigger: .pointerSelection, maximumLength: 100) == nil)
        #expect(policy.evaluateText("  ", trigger: .manualInvocation, maximumLength: 100) == .allow)
        #expect(policy.evaluateText(String(repeating: "a", count: 101), trigger: .pointerSelection, maximumLength: 100) == .suppress(.tooLarge))
        #expect(policy.evaluateText("word", trigger: .pointerSelection, maximumLength: 100) == .allow)
    }
}

@Suite("Diagnostic redaction")
struct RedactorTests {
    @Test func removesPersonalContent() {
        let raw = "Failed for john@doe.com at https://example.com/secret?token=1 in /Users/john/Private/file.txt and ~/notes.md with \"my secret phrase\" 555 123 4567"
        let redacted = Redactor.redact(raw)
        #expect(!redacted.contains("john"))
        #expect(!redacted.contains("example.com"))
        #expect(!redacted.contains("Private"))
        #expect(!redacted.contains("secret phrase"))
        #expect(!redacted.contains("4567"))
        #expect(redacted.contains("<email>"))
        #expect(redacted.contains("<url>"))
        #expect(redacted.contains("<path>"))
    }

    @Test func truncatesLongValues() {
        let redacted = Redactor.redact(String(repeating: "x", count: 500))
        #expect(redacted.count <= Redactor.maximumLength + 1)
    }

    @Test func diagnosticEventsAreRedactedOnCreation() {
        let event = DiagnosticEvent(kind: .error, detail: "copied hello@example.com")
        #expect(!event.detail.contains("hello@example.com"))
    }
}

@Suite("Chromium detection")
struct ChromiumDetectionTests {
    @Test func recognizesChromiumBundles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PluckChromium-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let electron = root.appending(path: "Electronish.app")
        let resources = electron.appending(path: "Contents/Frameworks/Electron Framework.framework/Versions/A/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data().write(to: resources.appending(path: "icudtl.dat"))
        let native = root.appending(path: "Native.app")
        try FileManager.default.createDirectory(at: native.appending(path: "Contents/Frameworks/Sparkle.framework/Resources"), withIntermediateDirectories: true)
        #expect(ChromiumAppDetector.isChromiumBased(bundlePath: electron.path))
        #expect(!ChromiumAppDetector.isChromiumBased(bundlePath: native.path))
        #expect(!ChromiumAppDetector.isChromiumBased(bundlePath: root.appending(path: "Missing.app").path))
        #expect(!ChromiumAppDetector.isChromiumBased(bundlePath: "/System/Applications/TextEdit.app"))
        for app in ["/Applications/Claude.app", "/Applications/ChatGPT.app", "/Applications/Google Chrome.app", "/Applications/Microsoft Edge.app"]
        where FileManager.default.fileExists(atPath: app) {
            #expect(ChromiumAppDetector.isChromiumBased(bundlePath: app), "\(app)")
        }
    }
}

@Suite("Accessibility element retention")
struct ElementRetentionTests {
    @Test func predictionReadsNeverEvictTheSelection() async {
        let service = AccessibilityService()
        await service.retainForTesting(generation: 5)
        for offset in 0..<20 {
            await service.retainForTesting(generation: AccessibilityService.caretGenerationBase + UInt64(offset))
        }
        #expect(await service.isRetained(generation: 5), "The strip's selection survives typing pauses")
        #expect(await service.isRetained(generation: AccessibilityService.caretGenerationBase + 19))
        #expect(!(await service.isRetained(generation: AccessibilityService.caretGenerationBase)))
        for generation in 6..<12 { await service.retainForTesting(generation: UInt64(generation)) }
        #expect(!(await service.isRetained(generation: 5)), "Old selections still expire")
        #expect(await service.isRetained(generation: 11))
    }
}
