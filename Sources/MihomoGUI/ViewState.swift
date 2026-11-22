import SwiftUI

/// Local view state for Command Line Tools builds where SwiftUI `@State` macros are unavailable.
final class ViewState<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
    var binding: Binding<Value> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }
}
