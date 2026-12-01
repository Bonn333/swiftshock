import SwiftUI

/// App entry point. `RootView` (UI layer) wires dependencies, bootstrap, toasts and scene-phase handling.
@main
struct SwiftShockApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
