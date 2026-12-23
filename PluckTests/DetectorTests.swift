import Foundation
import Testing
@testable import Pluck

@Suite("URL detection and safety")
struct URLSafetyTests {
    @Test(arguments: [
        "https://example.com/path?q=1",
        "http://localhost:8080/test",
        "https://sub.example.co.uk/",
    ])
    func allowsWebLinks(_ string: String) throws {
        let url = try #require(URL(string: string))
        #expect(URLSafetyPolicy.isAllowed(url, for: .detectedLink))
    }

    @Test(arguments: [
        "javascript:alert(1)",
        "file:///etc/hosts",
        "data:text/html,<script>alert(1)</script>",
        "https://user:pass@example.com",
        "https://bank.example@evil.test/",
        "ftp://example.com/file",
        "customapp://open?x=1",
        "https://-bad-.com",
        "https:///nohost",
        "vnc://example.com",
    ])
    func rejectsUnsafeURLs(_ string: String) {
        guard let url = URL(string: string) else { return }
        #expect(!URLSafetyPolicy.isAllowed(url, for: .detectedLink))
    }

    @Test func templateSchemesAreAllowlisted() throws {
        #expect(URLSafetyPolicy.isAllowed(try #require(URL(string: "maps://?q=Cupertino")), for: .template))
        #expect(URLSafetyPolicy.isAllowed(try #require(URL(string: "mailto:hello@example.com")), for: .template))
        #expect(!URLSafetyPolicy.isAllowed(try #require(URL(string: "maps://?q=Cupertino")), for: .detectedLink))
        #expect(!URLSafetyPolicy.isAllowed(try #require(URL(string: "shortcuts://run-shortcut?name=x")), for: .template))
        #expect(!URLSafetyPolicy.isAllowed(try #require(URL(string: "mailto:not-an-address")), for: .template))
    }

    @Test func detectsLinksInProse() {
        let links = LinkDetector.webLinks(in: "See https://a.example.com and www.b.org/x, or mail hello@example.com")
        #expect(links.count == 2)
        #expect(links.first?.host == "a.example.com")
        #expect(links.allSatisfy { $0.scheme == "http" || $0.scheme == "https" })
    }

    @Test func ignoresUnsafeDetectedLinks() {
        #expect(LinkDetector.webLinks(in: "javascript:alert(1) file:///etc/hosts").isEmpty)
    }

    @Test func standaloneLinkRequiresWholeSelection() {
        #expect(LinkDetector.standaloneWebLink(in: "  https://apple.com/mac \n")?.host == "apple.com")
        #expect(LinkDetector.standaloneWebLink(in: "read https://apple.com") == nil)
    }

    @Test func deduplicatesLinks() {
        #expect(LinkDetector.webLinks(in: "https://a.com https://a.com").count == 1)
    }

    @Test(arguments: [
        ("formkit.app", "https://formkit.app"),
        ("vercel.dev", "https://vercel.dev"),
        ("linear.app", "https://linear.app"),
        ("claude.ai", "https://claude.ai"),
        ("notion.so", "https://notion.so"),
        ("shop.store", "https://shop.store"),
        ("docs.formkit.app/getting-started?x=1", "https://docs.formkit.app/getting-started?x=1"),
        ("formkit.app:8443/admin", "https://formkit.app:8443/admin"),
        ("  formkit.app  ", "https://formkit.app"),
        ("www.formkit.app", "https://www.formkit.app"),
        ("google.com", "https://google.com"),
        ("http://formkit.app", "http://formkit.app"),
    ])
    func bareDomainsWithAnyTopLevelDomainAreLinks(_ text: String, _ expected: String) {
        #expect(LinkDetector.standaloneWebLink(in: text)?.absoluteString == expected)
    }

    @Test func bareDomainsInProse() {
        let links = LinkDetector.webLinks(in: "Try formkit.app, or read vercel.dev/docs. Also https://example.com (and linear.app).")
        #expect(links.map(\.absoluteString) == ["https://formkit.app", "https://vercel.dev/docs", "https://example.com", "https://linear.app"])
    }

    @Test(arguments: [
        "README.md", "main.rs", "install.sh", "app.py", "Package.swift", "Main.java", "archive.zip",
        "Safari.app", "Pluck.app", "/Applications/Safari.app", "config.json", "photo.jpg", "notes.txt",
        "e.g.", "i.e.", "v1.2.3", "3.14", "formkit.application", "hello@formkit.app", "bun.sh",
    ])
    func fileNamesAndProseAreNotLinks(_ text: String) {
        // bun.sh is a real site, but bare *.sh text is usually a script name.
        #expect(LinkDetector.webLinks(in: text).isEmpty, "\(text)")
    }

    @Test func fileExtensionDomainsStillWorkWithAScheme() {
        #expect(LinkDetector.standaloneWebLink(in: "https://bun.sh")?.host == "bun.sh")
        #expect(LinkDetector.standaloneWebLink(in: "www.example.md")?.host == "www.example.md")
    }
}

@Suite("Email, path and address recognition")
struct ContentRecognitionTests {
    @Test func emailAddresses() {
        #expect(EmailDetector.standaloneAddress(in: " hello@example.com ") == "hello@example.com")
        #expect(EmailDetector.standaloneAddress(in: "mailto:support@example.org") == "support@example.org")
        #expect(EmailDetector.standaloneAddress(in: "<a.b+tag@sub.example.io>") == "a.b+tag@sub.example.io")
        #expect(EmailDetector.standaloneAddress(in: "not-an-email@ local") == nil)
        #expect(EmailDetector.standaloneAddress(in: "two a@b.com c@d.com") == nil)
        #expect(EmailDetector.standaloneAddress(in: "a@b") == nil)
    }

    @Test func filePathsResolveOnlyWhenTheyExist() {
        let exists: (String) -> Bool = { ["/Users/test/Documents", "/tmp/a b.txt", "/tmp/x", "/Applications/Safari.app"].contains($0) }
        #expect(FilePathDetector.existingPath(in: "~/Documents", homeDirectory: "/Users/test", fileExists: exists) == "/Users/test/Documents")
        #expect(FilePathDetector.existingPath(in: "'/tmp/a b.txt'", fileExists: exists) == "/tmp/a b.txt")
        #expect(FilePathDetector.existingPath(in: "/tmp/a\\ b.txt", fileExists: exists) == "/tmp/a b.txt")
        #expect(FilePathDetector.existingPath(in: "file:///tmp/x", fileExists: exists) == "/tmp/x")
        #expect(FilePathDetector.existingPath(in: "/Applications/Safari.app/", fileExists: exists) == "/Applications/Safari.app")
        #expect(FilePathDetector.existingPath(in: "relative/path", fileExists: exists) == nil)
        #expect(FilePathDetector.existingPath(in: "/a\n/b", fileExists: exists) == nil)
        #expect(FilePathDetector.existingPath(in: "/missing/file", fileExists: exists) == nil)
    }

    @Test func postalAddresses() {
        #expect(AddressDetector.isPlausibleAddress("1 Infinite Loop, Cupertino, CA 95014"))
        #expect(!AddressDetector.isPlausibleAddress("Just a sentence about nothing in particular."))
    }
}

@Suite("URL templates")
struct URLTemplateTests {
    @Test func validTemplateExpandsWithEncoding() throws {
        let template = URLTemplate("https://duckduckgo.com/?q={selection}")
        #expect(template.validate(requiresPlaceholder: true) == nil)
        let url = try #require(template.url(for: "a b&admin=true#frag"))
        #expect(url.absoluteString == "https://duckduckgo.com/?q=a%20b%26admin%3Dtrue%23frag")
    }

    @Test func validationErrors() {
        #expect(URLTemplate("").validate(requiresPlaceholder: true) == .empty)
        #expect(URLTemplate("https://example.com").validate(requiresPlaceholder: true) == .missingPlaceholder)
        #expect(URLTemplate("https://example.com").validate(requiresPlaceholder: false) == nil)
        #expect(URLTemplate("javascript:alert({selection})").validate(requiresPlaceholder: true) == .disallowedScheme)
        #expect(URLTemplate("https://{selection}.example.com").validate(requiresPlaceholder: true) == .placeholderInScheme)
        #expect(URLTemplate("{selection}").validate(requiresPlaceholder: true) == .invalidURL)
        #expect(URLTemplate("file:///{selection}").validate(requiresPlaceholder: true) == .disallowedScheme)
    }

    @Test func placeholderAfterHostWithoutPathIsAllowed() {
        #expect(URLTemplate("https://example.com?q={selection}").validate(requiresPlaceholder: true) == nil)
    }

    @Test func builtInSearchEnginesAreValid() {
        for engine in SearchEngine.allCases {
            guard let template = engine.template else { continue }
            #expect(URLTemplate(template).validate(requiresPlaceholder: true) == nil, "\(engine)")
        }
    }

    @Test func longSelectionsAreTruncated() throws {
        let url = try #require(URLTemplate("https://example.com/?q={selection}").url(for: String(repeating: "a", count: 10_000)))
        #expect(url.absoluteString.count < 2_100)
    }
}
