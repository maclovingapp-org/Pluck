import SwiftUI

extension ConfigurationStore {
    /// A binding to one configuration value that saves through the store.
    func binding<Value>(_ keyPath: WritableKeyPath<PluckConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { self.configuration[keyPath: keyPath] },
            set: { newValue in self.update { $0[keyPath: keyPath] = newValue } }
        )
    }
}
