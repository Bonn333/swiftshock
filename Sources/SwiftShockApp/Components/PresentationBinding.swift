import SwiftUI

extension Binding where Value == Bool {
    /// `true` while `optional` holds a value; setting `false` clears it. For alerts and dialogs
    /// driven by an optional item.
    init<Wrapped: Sendable>(isPresent optional: Binding<Wrapped?>) {
        self.init(get: { optional.wrappedValue != nil }, set: { if !$0 { optional.wrappedValue = nil } })
    }
}
