import AppKit

/// Hands URLs and files to other applications. Injected so executors can be tested.
@MainActor
protocol WorkspaceOpening: AnyObject {
    @discardableResult func open(_ url: URL) -> Bool
    func revealInFinder(path: String)
}

@MainActor
final class SystemWorkspace: WorkspaceOpening {
    @discardableResult
    func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
