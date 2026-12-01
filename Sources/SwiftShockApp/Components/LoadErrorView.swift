import SwiftUI

/// Error state for a list that failed to load, with a Retry button.
struct LoadErrorView: View {
    let title: LocalizedStringKey
    let message: String
    let retry: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Retry") { Task { await retry() } }
                .buttonStyle(.glass)
        }
    }
}
