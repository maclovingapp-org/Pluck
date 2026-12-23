import AppKit
import ApplicationServices
import Darwin

/// Finds the real process behind an `NSRunningApplication`.
///
/// Launch Services reports a process identifier of -1 for apps that another launcher
/// started outside it (for example profile managers that run several instances of one
/// app). Accessibility needs the real process, so Pluck falls back to the owner of the
/// frontmost on-screen window that belongs to the same bundle. Only window owner IDs are
/// read — never window titles or contents.
enum ApplicationProcessResolver {
    static func processIdentifier(for app: NSRunningApplication) -> pid_t? {
        if app.processIdentifier > 0 { return app.processIdentifier }
        // Some entries carry neither a process nor a bundle location; find the bundle
        // through a live instance with the same identifier.
        let live: [NSRunningApplication] = app.bundleIdentifier.map { identifier in
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { $0.processIdentifier > 0 }
        } ?? []
        let bundleURL = app.bundleURL ?? live.lazy.compactMap(\.bundleURL).first
        if let owner = frontmostWindowOwner(bundleURL: bundleURL) { return owner }
        return live.count == 1 ? live[0].processIdentifier : nil
    }

    /// A display name for entries that don’t report one.
    static func displayName(for app: NSRunningApplication) -> String? {
        if let name = app.localizedName { return name }
        guard let identifier = app.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).lazy.compactMap(\.localizedName).first
    }

    /// The frontmost application's real process identifier.
    static func frontmostProcessIdentifier() -> pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return processIdentifier(for: app)
    }

    static func frontmostWindowOwner(bundleURL: URL?) -> pid_t? {
        guard let bundleURL else { return nil }
        let bundlePath = bundleURL.standardizedFileURL.path + "/"
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        // The list is ordered front to back.
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid > 0,
                  let path = executablePath(of: pid), path.hasPrefix(bundlePath) else { continue }
            return pid
        }
        return nil
    }

    static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Brings a process to the front. Uses Launch Services when it knows the process,
    /// otherwise the Accessibility “frontmost” attribute, which works for any process.
    @MainActor
    static func activate(processIdentifier pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            NSApp.yieldActivation(to: app)
            app.activate(from: NSRunningApplication.current, options: [])
            return
        }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, true as CFBoolean)
    }
}
