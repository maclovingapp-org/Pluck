import Foundation
import Synchronization

/// Recognizes apps built on Chromium — Chrome, Edge, Brave, Electron apps such as Claude
/// and Slack, and embedded-Chromium apps such as ChatGPT — by the ICU data file every
/// Chromium build ships inside its framework. Results are cached per app bundle.
enum ChromiumAppDetector {
    private static let cache = Mutex<[String: Bool]>([:])

    static func isChromiumBased(processIdentifier pid: pid_t) -> Bool {
        guard let executable = ApplicationProcessResolver.executablePath(of: pid),
              let range = executable.range(of: ".app/", options: .backwards) else { return false }
        return isChromiumBased(bundlePath: String(executable[..<range.lowerBound]) + ".app")
    }

    static func isChromiumBased(bundlePath: String) -> Bool {
        if let known = cache.withLock({ $0[bundlePath] }) { return known }
        let result = scan(bundlePath)
        cache.withLock { $0[bundlePath] = result }
        return result
    }

    private static func scan(_ bundlePath: String) -> Bool {
        let frameworks = URL(fileURLWithPath: bundlePath).appending(path: "Contents/Frameworks")
        guard let enumerator = FileManager.default.enumerator(
            at: frameworks,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return false }
        for case let url as URL in enumerator {
            if enumerator.level > 6 { enumerator.skipDescendants() }
            if url.lastPathComponent == "icudtl.dat" { return true }
        }
        return false
    }
}
