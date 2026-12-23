import SwiftUI

/// Developer tool for repeatable Pluck integration testing. Built as its own app and
/// never embedded in Pluck.app.
@main
struct SelectionLabApp: App {
    var body: some Scene {
        WindowGroup("Selection Lab") {
            LabContentView()
                .frame(minWidth: 760, idealWidth: 900, minHeight: 560, idealHeight: 760)
        }
        .windowResizability(.contentMinSize)
    }
}
