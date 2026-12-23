import AppKit

/// Bridges the system share picker's delegate callbacks back to the coordinator.
@MainActor
final class SharePickerCoordinator: NSObject, NSSharingServicePickerDelegate {
    private let completion: (Bool) -> Void

    init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        let chosen = service != nil
        MainActor.assumeIsolated {
            completion(chosen)
        }
    }
}
