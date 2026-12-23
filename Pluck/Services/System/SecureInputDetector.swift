import Carbon.HIToolbox

/// Reports whether any process has enabled Secure Event Input — typically because a
/// password field is focused. Pluck stays completely silent while it is on.
enum SecureInputDetector {
    static var isSecureInputActive: Bool {
        IsSecureEventInputEnabled()
    }
}
