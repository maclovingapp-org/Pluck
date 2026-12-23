import Foundation

/// Pure evaluation of exclusions, window-title rules and per-app deck overrides.
struct AppRuleEvaluator: Sendable {
    enum Decision: Sendable, Equatable {
        case allowed(deck: DeckConfiguration, profileName: String?)
        case excluded(SuppressionReason)
    }

    let configuration: PluckConfiguration

    func evaluate(bundleIdentifier: String?, windowTitle: String?, websiteHost: String? = nil) -> Decision {
        if let websiteHost, isExcludedWebsite(websiteHost) {
            return .excluded(.excludedWebsite)
        }
        if let bundleIdentifier {
            if SelectionEligibilityPolicy.alwaysExcludedBundleIdentifiers.contains(bundleIdentifier) {
                return .excluded(.excludedApplication)
            }
            if configuration.excludedApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) {
                return .excluded(.excludedApplication)
            }
        }
        if let windowTitle, matchesWindowRule(bundleIdentifier: bundleIdentifier, title: windowTitle) {
            return .excluded(.excludedWindow)
        }
        if let bundleIdentifier,
           let profile = configuration.profiles.first(where: { $0.bundleIdentifier == bundleIdentifier && $0.isEnabled }) {
            return .allowed(deck: profile.deck, profileName: profile.displayName)
        }
        return .allowed(deck: configuration.defaultDeck, profileName: nil)
    }

    /// Window titles are read only when an enabled rule could apply to this app.
    func needsWindowTitle(for bundleIdentifier: String?) -> Bool {
        configuration.windowTitleRules.contains { rule in
            rule.isEnabled && !WildcardPattern(rule.pattern).isEmpty
                && (rule.bundleIdentifier == nil || rule.bundleIdentifier == bundleIdentifier)
        }
    }

    /// Page addresses are read only when at least one website rule is on.
    var needsWebsiteHost: Bool {
        configuration.excludedWebsites.contains(where: \.isEnabled)
    }

    func isExcludedWebsite(_ host: String) -> Bool {
        configuration.excludedWebsites.contains { $0.isEnabled && WebsiteDomain.host(host, matches: $0.domain) }
    }

    func isExcludedApplication(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return SelectionEligibilityPolicy.alwaysExcludedBundleIdentifiers.contains(bundleIdentifier)
            || configuration.excludedApplications.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    private func matchesWindowRule(bundleIdentifier: String?, title: String) -> Bool {
        configuration.windowTitleRules.contains { rule in
            guard rule.isEnabled else { return false }
            if let ruleBundle = rule.bundleIdentifier, ruleBundle != bundleIdentifier { return false }
            let pattern = WildcardPattern(rule.pattern)
            return !pattern.isEmpty && pattern.matches(title)
        }
    }
}

/// Main-actor façade over the evaluator, reading the live configuration.
@MainActor
final class AppRuleStore {
    private let configurationStore: ConfigurationStore

    init(configurationStore: ConfigurationStore) {
        self.configurationStore = configurationStore
    }

    var evaluator: AppRuleEvaluator { AppRuleEvaluator(configuration: configurationStore.configuration) }

    func decision(for bundleIdentifier: String?, windowTitle: String?, websiteHost: String? = nil) -> AppRuleEvaluator.Decision {
        evaluator.evaluate(bundleIdentifier: bundleIdentifier, windowTitle: windowTitle, websiteHost: websiteHost)
    }

    var needsWebsiteHost: Bool { evaluator.needsWebsiteHost }

    func needsWindowTitle(for bundleIdentifier: String?) -> Bool {
        evaluator.needsWindowTitle(for: bundleIdentifier)
    }

    func isExcluded(_ bundleIdentifier: String?) -> Bool {
        configurationStore.isExcluded(bundleIdentifier)
    }

    func toggleExclusion(for application: SourceApplication) {
        guard let bundle = application.bundleIdentifier else { return }
        configurationStore.setExcluded(!isExcluded(bundle), bundleIdentifier: bundle, displayName: application.name)
    }
}
