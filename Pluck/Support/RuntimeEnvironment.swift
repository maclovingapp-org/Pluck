import Foundation

/// Facts about the running process that influence startup behaviour.
enum RuntimeEnvironment {
    /// True when the app is hosting the unit-test bundle. Services that touch the
    /// system (Accessibility, hot keys, panels) stay dormant in that case.
    static var isRunningTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.macloving.pluck"
    }

    /// “Version 1.7.0”. Macloving apps never show the build number.
    static var versionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return "Version \(version)"
    }

    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appending(path: "Pluck", directoryHint: .isDirectory)
    }

    /// True when this copy runs from /Applications or ~/Applications.
    static var isInstalledInApplications: Bool {
        isInApplicationsFolder(Bundle.main.bundleURL)
    }

    static func isInApplicationsFolder(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").standardizedFileURL.path
        return parent == "/Applications" || parent == home
    }
}
