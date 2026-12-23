import SwiftUI

/// Accessibility status shown with an icon and words, never color alone.
struct PermissionStatusBadge: View {
    let isGranted: Bool
    var isStale = false

    var body: some View {
        Label {
            Text(isGranted ? "Access granted" : (isStale ? "Access needs renewing" : "Access not granted"))
                .font(.callout.weight(.medium))
        } icon: {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(isGranted ? .green : .orange)
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isGranted ? "Accessibility access granted" : "Accessibility access not granted")
        .animation(.easeOut(duration: 0.2), value: isGranted)
    }
}
