import AppKit
import MaclovingKit
import Observation

/// Composition root. Creates every service once and wires them together. Views reach
/// shared state through this object; AppKit controllers receive what they need.
@MainActor
@Observable
final class AppEnvironment {
    static let shared = AppEnvironment()

    let isRunningTests: Bool
    let configurationStore: ConfigurationStore
    let permissionStore: PermissionStore
    let diagnosticsStore: DiagnosticsStore
    let launchAtLogin: LaunchAtLoginController
    let appRules: AppRuleStore
    let keyCodes: KeyCodeResolver
    let localTargets: LocalTextTargetRegistry
    let shortcutRunner: ShortcutRunner
    let styleMemory: StyleMemoryStore
    let intelligence: IntelligenceService
    let qwenModel: QwenModelStore
    /// Updates (Sparkle) from macloving.app. Created at launch, never while hosting tests.
    private(set) var macloving: Macloving?

    @ObservationIgnored let accessibility: AccessibilityService
    @ObservationIgnored let monitor: SelectionMonitor
    @ObservationIgnored let coordinator: QuickStripCoordinator
    @ObservationIgnored let hotKeys: HotKeyController
    @ObservationIgnored let screenLock: ScreenLockObserver
    @ObservationIgnored let prediction: PredictionController
    @ObservationIgnored private(set) var navigator: AppNavigator!

    /// Frontmost app other than Pluck, for “Pause in …” and “Add Current App”.
    private(set) var currentApplication: SourceApplication?
    /// Site shown in the frontmost browser, for “Pause on …”. Read when the menu opens;
    /// never stored unless the person adds it as an exception.
    private(set) var currentWebsiteHost: String?
    private(set) var hotKeyState: HotKeyController.RegistrationState = .none
    private(set) var isStarted = false

    @ObservationIgnored private var pauseTask: Task<Void, Never>?

    init() {
        isRunningTests = RuntimeEnvironment.isRunningTests
        let supportDirectory = RuntimeEnvironment.applicationSupportDirectory
        configurationStore = ConfigurationStore(
            fileStore: isRunningTests ? nil : ConfigurationFileStore(directory: supportDirectory)
        )
        permissionStore = PermissionStore()
        diagnosticsStore = DiagnosticsStore(fileURL: isRunningTests ? nil : supportDirectory.appending(path: "Diagnostics.json"))
        launchAtLogin = LaunchAtLoginController()
        appRules = AppRuleStore(configurationStore: configurationStore)
        keyCodes = KeyCodeResolver()
        localTargets = LocalTextTargetRegistry()
        shortcutRunner = ShortcutRunner()
        accessibility = AccessibilityService()
        screenLock = ScreenLockObserver()
        hotKeys = HotKeyController()

        let events = GlobalEventMonitor()
        let policy = SelectionEligibilityPolicy(
            ownBundleIdentifier: RuntimeEnvironment.bundleIdentifier,
            ownProcessIdentifier: ProcessInfo.processInfo.processIdentifier
        )
        let screenLock = self.screenLock
        monitor = SelectionMonitor(accessibility: accessibility, events: events, policy: policy, isScreenLocked: { screenLock.isLocked })

        let pasteboard = SystemPasteboard()
        let keystrokes = SystemKeystrokeSender(resolver: keyCodes)
        let dictionary = SystemSpellingChecker(preferredLanguage: { [configurationStore] in
            configurationStore.configuration.general.spellingLanguage
        })
        styleMemory = StyleMemoryStore(
            fileURL: isRunningTests ? nil : supportDirectory.appending(path: "StyleMemory.pluckmemory"),
            keyProvider: isRunningTests ? EphemeralMemoryKeyProvider() as any MemoryKeyProviding : FileMemoryKeyProvider(url: supportDirectory.appending(path: "Keys/StyleMemory.key")),
            preferences: { [configurationStore] in configurationStore.configuration.intelligence }
        )
        intelligence = IntelligenceService(
            model: AppleWritingModel(),
            memory: styleMemory,
            configuration: { [configurationStore] in configurationStore.configuration },
            spellingLanguage: { dictionary.language }
        )
        let spelling = PersonalizedSpellingChecker(base: dictionary, memory: styleMemory)
        qwenModel = QwenModelStore(directory: (isRunningTests ? FileManager.default.temporaryDirectory : supportDirectory).appending(path: "Models"))
        let replacer = TextReplacer(accessibility: accessibility, pasteboard: pasteboard, keystrokes: keystrokes, localTargets: localTargets)
        let configurationStore = self.configurationStore
        let executor = ActionExecutor(
            pasteboard: pasteboard,
            keystrokes: keystrokes,
            workspace: SystemWorkspace(),
            replacer: replacer,
            shortcuts: shortcutRunner,
            spelling: spelling,
            configuration: { configurationStore.configuration }
        )
        executor.learnWord = { [styleMemory] word in styleMemory.addPersonalWord(word, manual: true) }
        let model = QuickStripModel()
        coordinator = QuickStripCoordinator(
            model: model,
            panel: QuickStripPanelController(model: model),
            monitor: monitor,
            configurationStore: configurationStore,
            permissions: permissionStore,
            rules: appRules,
            diagnostics: diagnosticsStore,
            executor: executor,
            pasteboard: pasteboard,
            keystrokes: keystrokes,
            spelling: spelling,
            screenLock: screenLock,
            intelligence: intelligence
        )
        coordinator.grammarDialect = { [configurationStore] in
            guard configurationStore.configuration.intelligence.grammarCheckEnabled else { return nil }
            return GrammarDialect(language: dictionary.language)
        }
        let keyCodes = self.keyCodes
        prediction = PredictionController(
            monitor: monitor,
            intelligence: intelligence,
            qwen: qwenModel,
            configurationStore: configurationStore,
            permissions: permissionStore,
            rules: appRules,
            screenLock: screenLock,
            pasteboard: pasteboard,
            keystrokes: keystrokes,
            diagnostics: diagnosticsStore,
            keyNames: { combination in
                guard let combination else { return "" }
                return combination.modifierSymbols + keyCodes.displayName(for: combination.keyCode)
            }
        )
        let diagnostics = diagnosticsStore
        replacer.onClipboardTransaction = { result in
            let message = switch result {
            case .restored: "Temporary clipboard restored"
            case .preservedNewerClipboard: "Clipboard changed by someone else; not restored"
            case .clipboardTooLarge: "Clipboard too large to restore; paste skipped"
            }
            diagnostics.record(.clipboard, message)
        }
        navigator = AppNavigator(environment: self)
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted, !isRunningTests else { return }
        isStarted = true
        macloving = Macloving(appSlug: "pluck")
        diagnosticsStore.record(.launch, "Launched \(RuntimeEnvironment.versionString)")
        if let notice = configurationStore.recoveryNotice {
            diagnosticsStore.record(.configuration, notice)
        }
        // macOS forgets a login item when the app is replaced or moved; register again if
        // the person wants Pluck at login. Removing it in System Settings turns the choice off.
        launchAtLogin.onRemovedOutsidePluck = { [weak self] in
            self?.configurationStore.update { $0.general.opensAtLogin = false }
        }
        // Only the installed copy: a development build run from elsewhere must not take over
        // the login item.
        if RuntimeEnvironment.isInstalledInApplications {
            launchAtLogin.reconcile(wanted: configurationStore.configuration.general.opensAtLogin)
        }

        permissionStore.onChange = { [weak self] status in
            guard let self else { return }
            diagnosticsStore.record(.permission, status == .granted ? "Accessibility granted" : "Accessibility not granted")
            coordinator.syncOperationalState()
            if status == .granted { monitor.refreshBinding() }
        }
        permissionStore.start()

        screenLock.onChange = { [weak self] _ in self?.coordinator.syncOperationalState() }
        screenLock.start()

        configurationStore.onChange = { [weak self] old, new in
            self?.configurationChanged(from: old, to: new)
        }

        monitor.onApplicationChange = { [weak self] app in
            self?.currentApplication = app
            self?.currentWebsiteHost = nil
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCurrentWebsiteHost() }
        }
        coordinator.onNeedsPermission = { [weak self] in
            self?.navigator.showAccessibilityHelp()
        }
        monitor.start()
        prediction.start()
        qwenModel.onEvent = { [weak self] event in self?.diagnosticsStore.record(.configuration, event) }
        currentApplication = monitor.lastExternalApplication
        coordinator.syncOperationalState()

        applyAppearance()
        navigator.applyDockIconPolicy()
        hotKeys.onPress = { [weak self] in self?.coordinator.invokeManually() }
        registerHotKey()
        schedulePauseExpiry()

        if !configurationStore.configuration.hasCompletedOnboarding {
            navigator.showOnboardingIfNeeded()
        } else if !permissionStore.isGranted {
            navigator.showAccessibilityHelp()
        }
    }

    func shutdown() {
        configurationStore.saveNow()
        diagnosticsStore.saveNow()
        styleMemory.saveNow()
        hotKeys.unregister()
        monitor.stop()
        permissionStore.stop()
        screenLock.stop()
    }

    /// Applies Pluck’s appearance preference to all of its windows.
    func applyAppearance() {
        NSApp.appearance = switch configurationStore.configuration.appearance.colorScheme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Hot key

    func registerHotKey() {
        hotKeyState = hotKeys.register(configurationStore.configuration.general.hotKey)
        switch hotKeyState {
        case .failed(_, let status):
            diagnosticsStore.record(.hotKey, "Shortcut registration failed (\(status))")
        case .registered:
            diagnosticsStore.record(.hotKey, "Shortcut registered")
        case .none:
            break
        }
    }

    /// Releases the shortcut while the recorder is capturing a new one.
    func suspendHotKey() {
        hotKeys.suspend()
    }

    /// Settings › General › Open at login: saves the choice and applies it.
    func setOpensAtLogin(_ opens: Bool) {
        configurationStore.update { $0.general.opensAtLogin = opens }
        launchAtLogin.setEnabled(opens)
    }

    /// The shortcut as separate key caps for onboarding, e.g. ["⌃", "⌘", "P"].
    func shortcutKeyCaps(_ combination: HotKeyCombination?) -> [String] {
        guard let combination else { return [] }
        return combination.modifierSymbols.map(String.init) + [keyCodes.displayName(for: combination.keyCode)]
    }

    func shortcutDisplayString(_ combination: HotKeyCombination?) -> String {
        guard let combination else { return "None" }
        return combination.modifierSymbols + keyCodes.displayName(for: combination.keyCode)
    }

    // MARK: - Configuration changes

    private func configurationChanged(from old: PluckConfiguration, to new: PluckConfiguration) {
        if old.appearance.colorScheme != new.appearance.colorScheme {
            applyAppearance()
        }
        if old.general.hotKey != new.general.hotKey {
            registerHotKey()
        }
        if old.general.showsDockIcon != new.general.showsDockIcon {
            navigator.applyDockIconPolicy()
        }
        if old.general.isEnabled != new.general.isEnabled {
            coordinator.syncOperationalState()
        }
        if old.pausedUntil != new.pausedUntil {
            schedulePauseExpiry()
            if new.pausedUntil != nil { coordinator.dismissImmediately() }
        }
        if old.excludedApplications != new.excludedApplications || old.general.appearsAutomatically != new.general.appearsAutomatically {
            coordinator.dismissImmediately()
        }
        if old.intelligence != new.intelligence || old.general.spellingLanguage != new.general.spellingLanguage {
            intelligence.refresh()
            if !new.intelligence.predictionEnabled || new.intelligence.predictionEngine != old.intelligence.predictionEngine {
                prediction.reset()
            }
            if new.intelligence.predictionEngine != .qwen || !new.intelligence.predictionEnabled {
                Task { [engine = qwenModel.engine] in await engine.unload() }
            }
        }
        if old.intelligence.memoryRetention != new.intelligence.memoryRetention {
            styleMemory.applyRetention()
        }
    }

    private func schedulePauseExpiry() {
        pauseTask?.cancel()
        guard let until = configurationStore.configuration.pausedUntil else { return }
        let delay = until.timeIntervalSinceNow
        guard delay > 0 else {
            configurationStore.resume()
            return
        }
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.configurationStore.resume()
        }
    }

    // MARK: - Menu commands

    func showQuickStripFromMenu() {
        // Let the menu finish closing so the source app's selection is current again.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.coordinator.invokeManually()
        }
    }

    func togglePause(in application: SourceApplication) {
        appRules.toggleExclusion(for: application)
    }

    /// Reads the frontmost browser’s page host. Only browsers are asked.
    func refreshCurrentWebsiteHost() {
        guard permissionStore.isGranted,
              let app = currentApplication, BrowserCatalog.isBrowser(app.bundleIdentifier) else {
            currentWebsiteHost = nil
            return
        }
        Task { [weak self, monitor] in
            let host = await monitor.websiteHost(for: app)
            guard let self, currentApplication == app else { return }
            currentWebsiteHost = host.map { WebsiteDomain.normalize($0) ?? $0 }
        }
    }
}
