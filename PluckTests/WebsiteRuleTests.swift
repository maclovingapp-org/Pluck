import AppKit
import Foundation
import Testing
@testable import Pluck

@Suite("Website domains")
struct WebsiteDomainTests {
    @Test func normalizesWhatPeopleType() {
        #expect(WebsiteDomain.normalize("example.com") == "example.com")
        #expect(WebsiteDomain.normalize("  Example.COM  ") == "example.com")
        #expect(WebsiteDomain.normalize("https://www.example.com/path?q=1#top") == "example.com")
        #expect(WebsiteDomain.normalize("http://user:pass@mail.example.com:8080/") == "mail.example.com")
        #expect(WebsiteDomain.normalize("*.example.co.uk") == "example.co.uk")
        #expect(WebsiteDomain.normalize("gemini.google.com") == "gemini.google.com")
        #expect(WebsiteDomain.normalize("localhost:3000") == "localhost")
        #expect(WebsiteDomain.normalize("example.com.") == "example.com")
    }

    @Test func rejectsTextThatIsNotADomain() {
        #expect(WebsiteDomain.normalize("") == nil)
        #expect(WebsiteDomain.normalize("not a domain") == nil)
        #expect(WebsiteDomain.normalize("intranet") == nil)
        #expect(WebsiteDomain.normalize("exa_mple.com") == nil)
        #expect(WebsiteDomain.normalize("example..com") == nil)
        #expect(WebsiteDomain.normalize("https://") == nil)
    }

    @Test func domainsCoverTheirSubdomainsOnly() {
        #expect(WebsiteDomain.host("example.com", matches: "example.com"))
        #expect(WebsiteDomain.host("Mail.Example.com", matches: "example.com"))
        #expect(!WebsiteDomain.host("notexample.com", matches: "example.com"))
        #expect(!WebsiteDomain.host("example.com", matches: "mail.example.com"))
        #expect(!WebsiteDomain.host("example.com.evil.net", matches: "example.com"))
    }

    @Test func pageHostsComeOnlyFromWebAddresses() {
        #expect(WebsiteDomain.pageHost(from: URL(string: "https://chatgpt.com/c/123")!) == "chatgpt.com")
        #expect(WebsiteDomain.pageHost(from: URL(string: "HTTP://WWW.Example.com")!) == "www.example.com")
        #expect(WebsiteDomain.pageHost(from: URL(string: "file:///Users/me/page.html")!) == nil)
        #expect(WebsiteDomain.pageHost(from: URL(string: "about:blank")!) == nil)
    }
}

@Suite("Website rules")
struct WebsiteRuleEvaluatorTests {
    private func configuration() -> PluckConfiguration {
        var configuration = PluckConfiguration()
        configuration.excludedWebsites = [
            ExcludedWebsite(domain: "bank.example"),
            ExcludedWebsite(domain: "paused.example", isEnabled: false),
        ]
        return configuration
    }

    @Test func excludedSitesHideTheStripInAnyBrowser() {
        let evaluator = AppRuleEvaluator(configuration: configuration())
        #expect(evaluator.needsWebsiteHost)
        for browser in ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac"] {
            #expect(evaluator.evaluate(bundleIdentifier: browser, windowTitle: nil, websiteHost: "bank.example") == .excluded(.excludedWebsite))
            #expect(evaluator.evaluate(bundleIdentifier: browser, windowTitle: nil, websiteHost: "login.bank.example") == .excluded(.excludedWebsite))
        }
    }

    @Test func otherAndDisabledSitesStayAllowed() {
        let configuration = configuration()
        let evaluator = AppRuleEvaluator(configuration: configuration)
        let allowed = AppRuleEvaluator.Decision.allowed(deck: configuration.defaultDeck, profileName: nil)
        #expect(evaluator.evaluate(bundleIdentifier: "com.google.Chrome", windowTitle: nil, websiteHost: "gemini.google.com") == allowed)
        #expect(evaluator.evaluate(bundleIdentifier: "com.google.Chrome", windowTitle: nil, websiteHost: "paused.example") == allowed)
        #expect(evaluator.evaluate(bundleIdentifier: "com.google.Chrome", windowTitle: nil, websiteHost: nil) == allowed)
    }

    @Test func pageAddressesAreReadOnlyWhenARuleIsOn() {
        var configuration = PluckConfiguration()
        #expect(!AppRuleEvaluator(configuration: configuration).needsWebsiteHost)
        configuration.excludedWebsites = [ExcludedWebsite(domain: "example.com", isEnabled: false)]
        #expect(!AppRuleEvaluator(configuration: configuration).needsWebsiteHost)
    }

    @Test func configurationNormalizesAndDeduplicatesDomains() throws {
        var configuration = PluckConfiguration()
        configuration.excludedWebsites = [
            ExcludedWebsite(domain: "https://www.Example.com/login"),
            ExcludedWebsite(domain: "example.com"),
            ExcludedWebsite(domain: "not a domain"),
        ]
        let normalized = configuration.normalized()
        #expect(normalized.excludedWebsites.map(\.domain) == ["example.com"])

        let data = try JSONEncoder().encode(normalized)
        let decoded = try JSONDecoder().decode(PluckConfiguration.self, from: data)
        #expect(decoded.excludedWebsites == normalized.excludedWebsites)
    }

    @Test @MainActor func pauseOnSiteTogglesARule() {
        let store = ConfigurationStore(fileStore: nil)
        #expect(!store.addExcludedWebsite("nonsense"))
        store.toggleWebsitePause(host: "www.chatgpt.com")
        #expect(store.configuration.excludedWebsites.map(\.domain) == ["chatgpt.com"])
        #expect(store.isExcludedWebsite(host: "chatgpt.com"))
        store.toggleWebsitePause(host: "chatgpt.com")
        #expect(store.configuration.excludedWebsites.isEmpty)
    }

    @Test func browsersAreRecognized() {
        for browser in ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "org.mozilla.firefox"] {
            #expect(BrowserCatalog.isBrowser(browser))
        }
        #expect(!BrowserCatalog.isBrowser("com.anthropic.claudefordesktop"))
        #expect(!BrowserCatalog.isBrowser(nil))
    }
}

@Suite("System spelling language")
@MainActor
struct SystemSpellingLanguageTests {
    @Test func explicitLanguageFindsCommonTypos() throws {
        let checker = SystemSpellingChecker(preferredLanguage: { "en" })
        try #require(NSSpellChecker.shared.availableLanguages.contains("en"), "English dictionary not installed")
        #expect(checker.isMisspelled("teh"))
        #expect(checker.suggestions(for: "teh").contains("the"))
        #expect(checker.isMisspelled("Gemeni"))
        #expect(checker.suggestions(for: "Gemeni").contains("Gemini"))
        #expect(!checker.isMisspelled("gadget"))
    }

    @Test func unavailableLanguageFallsBackToThePreferredOne() {
        let checker = SystemSpellingChecker(preferredLanguage: { "xx-not-a-language" })
        #expect(checker.language != "xx-not-a-language")
        #expect(!checker.language.isEmpty)
    }
}
