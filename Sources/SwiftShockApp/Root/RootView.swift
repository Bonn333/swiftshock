import FactoryKit
import SwiftShockKit
import SwiftUI

/// Root of the app UI, shown by `SwiftShockApp`.
struct RootView: View {
    @State private var model = Container.shared.appModel()
    @State private var toasts = Container.shared.toastCenter()
    @State private var openShare: PublicShareTarget?
    @AppStorage(PreferenceKey.didOnboard) private var didOnboard = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch model.phase {
            case .booting:
                SplashView()
            case .signedOut:
                LoginView()
            case .signedIn:
                MainTabView()
            }
        }
        .animation(.smooth, value: model.phase)
        .sheet(item: $openShare) { target in
            NavigationStack {
                PublicShareView(shareID: target.id)
            }
            .environment(model)
            .environment(toasts)
            .toastOverlay(toasts)
        }
        .fullScreenCover(isPresented: Binding(
            get: { !didOnboard && model.phase != .booting },
            set: { if !$0 { didOnboard = true } }
        )) {
            OnboardingView { didOnboard = true }
        }
        .environment(\.switchServer) { target in
            await switchServer(to: target)
        }
        .environment(\.openPublicShare) { id in
            openShare = PublicShareTarget(id: id)
        }
        .environment(model)
        .environment(toasts)
        .toastOverlay(toasts)
        .preferredColorScheme(.dark)
        .tint(Theme.sliderAccent)
        .task {
            await model.bootstrap()
        }
        .onOpenURL { url in
            // swiftshock://share/{id} or a pasted https://…/s/{id} link forwarded by the system.
            // Never treat the token callback (swiftshock://auth?token=…) as a share link.
            let isShareLink = (url.scheme == "swiftshock" && url.host() == "share")
                || (url.scheme == "https" && url.path().contains("/s"))
            if isShareLink, let id = PublicShareLink.parse(url.absoluteString) {
                openShare = PublicShareTarget(id: id)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Live control must never continue in the background.
            switch phase {
            case .active:
                Task { await model.becomeActive() }
            case .background:
                // Ask for a few seconds so the zero frames and socket closes go out before suspension.
                let task = UIApplication.shared.beginBackgroundTask(withName: "Stop live control")
                Task {
                    await model.enterBackground()
                    UIApplication.shared.endBackgroundTask(task)
                }
            case .inactive:
                Task { await model.live.stopAll() }
            @unknown default:
                break
            }
        }
        .onChange(of: model.live.anyOpen) { _, anyLive in
            UIApplication.shared.isIdleTimerDisabled = anyLive
        }
    }

    /// Settings → Server: sign out of the old server, rebuild the API stack, boot against the new one.
    private func switchServer(to target: String?) async {
        await model.signOut()
        ServerSettings.save(target)
        Container.shared.resetForServerChange()
        model = Container.shared.appModel()
        toasts.info("Server changed", message: ServerSettings.currentBaseURL.host())
        await model.bootstrap()
    }
}

/// Identifiable wrapper for the public share sheet.
struct PublicShareTarget: Identifiable, Hashable {
    let id: PublicShareID
}

private struct SplashView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(Theme.liveGradient)
            ProgressView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// Signed-in shell: system Liquid Glass tab bar.
struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("Shockers", systemImage: "bolt.fill") {
                NavigationStack { ShockersScreen() }
            }
            Tab("Shared", systemImage: "person.2.fill") {
                NavigationStack { SharedShockersScreen() }
            }
            Tab("Hubs", systemImage: "wifi.router") {
                NavigationStack { HubsScreen() }
            }
            Tab("Settings", systemImage: "gearshape") {
                NavigationStack {
                    SettingsView(account: model.accountSummary, server: model.serverInfo) {
                        await model.signOut()
                    }
                }
            }
        }
        .tabBarMinimizeBehavior(anyLive ? .never : .onScrollDown)
    }

    private var anyLive: Bool {
        model.live.anyOpen
    }
}

/// Server (SignalR) connection status: a colored dot and a short label.
struct RealtimeIndicator: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.realtimeStatus
        let color: Color = switch status {
        case .connected: Theme.success
        case .connecting, .reconnecting: Theme.warning
        case .disconnected: Theme.destructive
        }
        HStack(spacing: 6) {
            if status == .disconnected {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(color)
            } else {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            Text(status == .disconnected ? "Not connected" : status.title)
                .font(.caption)
                .foregroundStyle(Theme.mutedForeground)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Server connection: \(status.title)")
    }
}
