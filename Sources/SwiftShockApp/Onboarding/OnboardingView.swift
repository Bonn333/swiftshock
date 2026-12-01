import SwiftUI

/// First-run welcome screen, shown once.
struct OnboardingView: View {
    let finish: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            AppIconImage()
                .frame(width: 88, height: 88)
            Text("Welcome to SwiftShock")
                .font(.title.bold())
                .multilineTextAlignment(.center)
            Text("Control your own shockers and the ones people share with you. Set the intensity and duration, then tap Sound, Vibrate or Shock. Tap the same button again to stop.")
                .font(.body)
                .foregroundStyle(Theme.mutedForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text(UnofficialNotice.text)
                .font(.footnote)
                .foregroundStyle(Theme.mutedForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Spacer()
            Button(action: finish) {
                Text("Get Started")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 28)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }
}
