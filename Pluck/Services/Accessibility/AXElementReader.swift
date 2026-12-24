import ApplicationServices
import Foundation

/// Typed helpers around the C Accessibility API. These functions take non-Sendable
/// `AXUIElement` values and are only called from inside `AccessibilityService`, which
/// runs on its own serial executor.
enum AXElementReader {
    /// WebKit exposes selections of non-editable page text through text markers.
    static let selectedTextMarkerRangeAttribute = "AXSelectedTextMarkerRange"
    static let boundsForTextMarkerRangeAttribute = "AXBoundsForTextMarkerRange"
    static let stringForTextMarkerRangeAttribute = "AXStringForTextMarkerRange"
    /// Electron apps build their accessibility tree only when asked through this attribute.
    static let manualAccessibilityAttribute = "AXManualAccessibility"
    /// The attribute VoiceOver sets; Chromium builds its accessibility tree in response.
    static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"
    /// Offsets beyond this can't be real text positions.
    static let maximumTextOffset = Int(Int32.max)

    static func copyValue(_ element: AXUIElement, _ attribute: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return (error, value)
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        let (error, value) = copyValue(element, attribute)
        guard error == .success, let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return (value as! CFString) as String
    }

    static func integer(_ element: AXUIElement, _ attribute: String) -> Int? {
        let (error, value) = copyValue(element, attribute)
        guard error == .success, let value, CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return (value as! NSNumber).intValue
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        let (error, value) = copyValue(element, attribute)
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func range(_ element: AXUIElement, _ attribute: String) -> CFRange? {
        let (error, value) = copyValue(element, attribute)
        guard error == .success, let value else { return nil }
        return rangeValue(value)
    }

    static func rangeValue(_ value: CFTypeRef) -> CFRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        // The range comes from another app. Some report "nothing selected" as NSNotFound
        // (Int.max); later arithmetic on such a value would overflow and crash Pluck.
        guard range.location >= 0, range.length >= 0,
              range.location <= maximumTextOffset, range.length <= maximumTextOffset else { return nil }
        return range
    }

    static func rectValue(_ value: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(axValue, .cgRect, &rect) ? rect : nil
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return error == .success && settable.boolValue
    }

    static func parameterizedAttributeNames(_ element: AXUIElement) -> Set<String> {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(element, &names) == .success, let names else { return [] }
        return Set((names as? [String]) ?? [])
    }

    static func parameterized(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value)
        return error == .success ? value : nil
    }

    static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var mutableRange = range
        guard let parameter = AXValueCreate(.cfRange, &mutableRange),
              let value = parameterized(element, kAXBoundsForRangeParameterizedAttribute, parameter) else { return nil }
        return rectValue(value)
    }

    static func string(for range: CFRange, in element: AXUIElement) -> String? {
        var mutableRange = range
        guard let parameter = AXValueCreate(.cfRange, &mutableRange),
              let value = parameterized(element, kAXStringForRangeParameterizedAttribute, parameter),
              CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return (value as! CFString) as String
    }

    static func setRange(_ range: CFRange, on element: AXUIElement, attribute: String = kAXSelectedTextRangeAttribute) -> AXError {
        var mutableRange = range
        guard let value = AXValueCreate(.cfRange, &mutableRange) else { return .failure }
        return AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }

    static func processIdentifier(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
}
