import Foundation

/// Web browsers whose windows Pluck searches for the current page address when applying
/// excluded websites and offering “Pause on this site”. Any other app that shows web
/// content still reports the page containing a selection.
enum BrowserCatalog {
    static let bundleIdentifiers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "com.operasoftware.OperaGX", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "com.kagi.kagimacOS", "com.duckduckgo.macos.browser", "app.zen-browser.zen", "com.sigmaos.sigmaos.macos",
    ]

    /// Chromium-based browsers build their accessibility tree only when an assistive
    /// app asks for it.
    static let chromiumBundleIdentifiers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "com.operasoftware.OperaGX",
    ]

    static func isBrowser(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier.map { bundleIdentifiers.contains($0) } ?? false
    }
}
