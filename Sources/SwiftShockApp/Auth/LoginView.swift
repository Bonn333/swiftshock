import AuthenticationServices
import SwiftShockKit
import SwiftUI

/// Login screen (`src/routes/(auth)/login/+page.svelte`). Three ways in: the native form with
/// Turnstile; the web login sheet for every OAuth provider (Google with a Safari fallback); an API
/// token, pasted natively or minted by the site's `/t` page.
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.openURL) private var openURL

    @State private var usernameOrEmail = ""
    @State private var password = ""
    @State private var turnstileToken: String?
    @State private var turnstile = TurnstileController()
    @State private var submitting = false
    @State private var fieldError: String?
    @State private var webLogin: WebLoginStart?
    @State private var retryAfter: Date?
    @State private var showServer = false
    @State private var openingShare = false
    @State private var showTokenSheet = false
    /// Safari fallback for providers that block the in-app web view (Google).
    @State private var safariStep: SafariStep?
    @FocusState private var focus: Field?

    private enum SafariStep: Identifiable {
        /// Before opening Safari: explain what to do there.
        case intro(provider: String)
        /// Back from Safari: let the website create an API token for the app.
        case continueToToken(provider: String)

        var id: String {
            switch self {
            case .intro(let provider): "intro-\(provider)"
            case .continueToToken(let provider): "token-\(provider)"
            }
        }
    }

    private enum Field { case username, password }

    private var info: BackendInfo? { model.backendInfo }
    private var providers: [String] { info?.oAuthProviders ?? [] }
    private var canSubmit: Bool {
        !usernameOrEmail.isEmpty && !password.isEmpty && turnstileToken != nil && !submitting && !isRateLimited
    }

    private var isRateLimited: Bool { (retryAfter ?? .distantPast) > .now }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                if !providers.isEmpty {
                    oauthButtons
                    separator
                }
                form
                footer
                Text(UnofficialNotice.text)
                    .font(.caption)
                    .foregroundStyle(Theme.mutedForeground)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 380)
            .padding(.horizontal, 20)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        // There is no navigation bar here, so give the status bar a backdrop of its own; otherwise the
        // scrolled form shows through behind the clock and battery.
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 0)
                .background(Theme.background.ignoresSafeArea(edges: .top))
        }
        .sheet(isPresented: $openingShare) { OpenPublicShareSheet() }
        .sheet(isPresented: $showTokenSheet) {
            APITokenSignInSheet {
                showTokenSheet = false
                // Start the browser once the sheet is gone.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await signInWithAPIToken()
                }
            }
        }
        .alert(
            safariStep.map(safariTitle) ?? "",
            isPresented: Binding(isPresent: $safariStep),
            presenting: safariStep
        ) { step in
            switch step {
            case .intro(let provider):
                Button("Open Safari") { Task { await signInWithProviderInSafari(provider) } }
            case .continueToToken:
                Button("Continue") { Task { await signInWithAPIToken() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { step in
            switch step {
            case .intro(let provider):
                Text("Tap “Login with \(OAuthProviderInfo(key: provider).label)” on the OpenShock page. When you see your OpenShock dashboard, tap Cancel to come back here.")
            case .continueToToken:
                Text("If you are signed in on the website now, continue: it creates an API token for this app after you confirm.")
            }
        }
        .sheet(isPresented: $showServer) {
            NavigationStack {
                ServerSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { showServer = false }
                        }
                    }
            }
        }
        .background(Theme.background)
        .sheet(item: Binding(
            get: { webLogin.map(IdentifiedStart.init) },
            set: { webLogin = $0?.start }
        )) { item in
            WebLoginSheet(start: item.start, siteURL: model.siteURL, apiURL: model.apiURL) { result in
                handleWebLogin(result)
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(spacing: 8) {
            AppIconImage()
                .frame(width: 64, height: 64)
                .clipShape(.circle)
            Text("Welcome back")
                .font(.title2.bold())
            Text(providers.isEmpty ? "Login with your OpenShock Account" : "Login with one of these methods")
                .font(.subheadline)
                .foregroundStyle(Theme.mutedForeground)
        }
    }

    private var oauthButtons: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                ForEach(providers, id: \.self) { key in
                    let provider = OAuthProviderInfo(key: key)
                    // Every provider (Google too) starts its real OAuth flow in the web login sheet.
                    Button {
                        webLogin = .oauth(provider: key)
                    } label: {
                        HStack(spacing: 10) {
                            ProviderIcon(provider: key, size: 20)
                            Text("Login with \(provider.label)")
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .accessibilityLabel("Login with \(provider.label)")
                }
            }
        }
    }

    private var separator: some View {
        HStack {
            Rectangle().fill(Theme.border).frame(height: 1)
            Text("Or continue with")
                .font(.caption)
                .foregroundStyle(Theme.mutedForeground)
                .fixedSize()
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Username or Email", text: $usernameOrEmail)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .submitLabel(.next)
                .focused($focus, equals: .username)
                .onSubmit { focus = .password }
                .padding(12)
                .background(Theme.muted.opacity(0.5), in: .rect(cornerRadius: 10))

            SecureField("Password", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit { if canSubmit { Task { await submit() } } }
                .padding(12)
                .background(Theme.muted.opacity(0.5), in: .rect(cornerRadius: 10))

            if info?.isMailEnabled ?? true {
                Button("Forgot password?") {
                    openURL(model.siteURL.appending(path: "forgot-password"))
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if let info {
                TurnstileField(
                    siteKey: info.isTurnstileEnabled ? info.turnstileSiteKey : nil,
                    baseURL: model.siteURL,
                    controller: turnstile,
                    token: $turnstileToken
                )
                .padding(.bottom, 8)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 65)
            }

            if let fieldError {
                Text(fieldError)
                    .font(.footnote)
                    .foregroundStyle(Theme.destructive)
                    .accessibilityAddTraits(.isStaticText)
            }

            Button {
                Task { await submit() }
            } label: {
                HStack {
                    if submitting { ProgressView() }
                    Text(isRateLimited ? "Too many attempts" : "Login")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!canSubmit)
        }
    }

    /// Other ways in, as normal-size rows (not footnote links), plus the server row.
    private var footer: some View {
        VStack(spacing: 20) {
            LoginOptionGroup(title: "More Options") {
                LoginOptionRow(title: "Sign in on the Website", systemImage: "safari") {
                    webLogin = .loginPage
                }
                LoginOptionRow(title: "Use an API Token", systemImage: "key.horizontal") {
                    showTokenSheet = true
                }
                LoginOptionRow(title: "Open a Public Share", systemImage: "link") {
                    openingShare = true
                }
                LoginOptionRow(title: "Create an Account", systemImage: "person.badge.plus", isExternal: true) {
                    openURL(model.siteURL.appending(path: "signup"))
                }
            }

            LoginOptionGroup(title: nil) {
                LoginOptionRow(
                    title: "Server",
                    systemImage: "server.rack",
                    value: model.apiURL.host() ?? model.apiURL.absoluteString
                ) {
                    showServer = true
                }
            }

            // Legal text may stay small; everything actionable above is normal size.
            Text("By logging in, you agree to OpenShock's [Terms of Service](https://openshock.org/tos) and [Privacy Policy](https://openshock.org/privacy).")
                .font(.caption)
                .foregroundStyle(Theme.mutedForeground)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    // MARK: Actions

    private func submit() async {
        guard canSubmit, let token = turnstileToken else { return }
        submitting = true
        fieldError = nil
        defer {
            submitting = false
            // Turnstile tokens are single-use: always get a fresh one.
            if info?.isTurnstileEnabled ?? false {
                turnstileToken = nil
                turnstile.reset()
            }
        }
        do {
            try await model.login(usernameOrEmail: usernameOrEmail, password: password, turnstileToken: token)
            password = ""
        } catch let error as OpenShockError {
            switch error {
            case .invalidCredentials:
                fieldError = "Invalid username, email or password."
            case .turnstileInvalid:
                fieldError = "Verification failed. Please complete it again."
            case .accountOAuthOnly:
                fieldError = "This account signs in with Discord, Google or X. Use one of the buttons above."
            case .rateLimited(let retry):
                let seconds = retry.map { Int($0.rounded(.up)) } ?? 60
                retryAfter = .now.addingTimeInterval(TimeInterval(seconds))
                fieldError = "Too many attempts. Try again in \(seconds) seconds."
                Task {
                    try? await Task.sleep(for: .seconds(seconds))
                    retryAfter = nil
                }
            default:
                fieldError = error.errorDescription
            }
        } catch {
            fieldError = error.localizedDescription
        }
    }

    private func handleWebLogin(_ result: WebLoginResult) {
        switch result {
        case .session(let token):
            Task { await model.adoptWebSession(token) }
        case .oauthError(let code):
            fieldError = OAuthErrorMessage.text(for: code)
        case .useSystemBrowser(let provider):
            // Present after the web sheet finished dismissing, or the alert may not appear.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                safariStep = .intro(provider: provider)
            }
        case .cancelled:
            break
        }
    }

    private func safariTitle(_ step: SafariStep) -> String {
        switch step {
        case .intro(let provider): "Sign In with \(OAuthProviderInfo(key: provider).label) in Safari"
        case .continueToToken: "Finish Signing In"
        }
    }

    /// Fallback when the provider blocks the in-app web view (Google `disallowed_useragent`).
    /// Step 1: the site's login page in `ASWebAuthenticationSession` with Safari's shared cookies.
    /// The API's authorize endpoint is POST-only and HandOff has no return URL (`Authorize.cs`,
    /// `HandOff.cs`), so the user starts the provider on the site and closes the sheet at the
    /// dashboard. Step 2 (`continueToToken`): the `/t` page, now signed in, returns an API token.
    private func signInWithProviderInSafari(_ provider: String) async {
        do {
            _ = try await webAuthenticationSession.authenticate(
                using: model.siteURL.appending(path: "login"),
                callback: .customScheme(TokenGrant.callbackScheme),
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // Expected: the user closes the browser sheet after signing in.
        } catch {
            toasts.error("Sign-in failed", message: error.localizedDescription)
            return
        }
        safariStep = .continueToToken(provider: provider)
    }

    /// The website's token flow for external apps (`/t?name=…&permissions=…&redirect_uri=…`).
    private func signInWithAPIToken() async {
        guard let url = TokenGrant.url(site: model.siteURL) else { return }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: url,
                callback: .customScheme(TokenGrant.callbackScheme),
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
            guard let token = TokenGrant.token(from: callback) else {
                toasts.error("Sign-in failed", message: "The website did not return a token.")
                return
            }
            await model.adoptAPIToken(token)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // User closed the browser sheet.
        } catch {
            toasts.error("Sign-in failed", message: error.localizedDescription)
        }
    }
}

/// A titled card of full-width rows (Settings-style), used under the login form.
private struct LoginOptionGroup<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows.indices, id: \.self) { index in
                        if index > 0 {
                            Divider().padding(.leading, 56)
                        }
                        rows[index]
                    }
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border))
        }
    }
}

/// One full-width row: icon, title, optional value, chevron (or an "opens Safari" arrow).
private struct LoginOptionRow: View {
    let title: String
    let systemImage: String
    var value: String?
    var isExternal = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .foregroundStyle(Theme.mutedForeground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Image(systemName: isExternal ? "arrow.up.right" : "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.mutedForeground)
            }
            .font(.body)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct IdentifiedStart: Identifiable {
    let start: WebLoginStart
    var id: String {
        switch start {
        case .loginPage: "login"
        case .oauth(let provider): "oauth-\(provider)"
        }
    }
}

/// Website flow that mints an API token for an external app (`/t` redirects to `settings/api-tokens/new`).
enum TokenGrant {
    static let callbackScheme = "swiftshock"
    static let permissions = [
        "shockers.use", "shockers.edit", "shockers.pause", "devices.edit",
        "usershares.edit", "usershares.pause", "publicshares.edit", "publicshares.pause",
    ]

    static func url(site: URL) -> URL? {
        var components = URLComponents(url: site.appending(path: "t"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "name", value: "SwiftShock"),
            URLQueryItem(name: "permissions", value: permissions.joined(separator: ",")),
            // The site replaces "%" with the URL-encoded token.
            URLQueryItem(name: "redirect_uri", value: "\(callbackScheme)://auth?token=%"),
        ]
        return components?.url
    }

    static func token(from callback: URL) -> String? {
        URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "token" }?.value
            .flatMap { $0.isEmpty || $0 == "%" ? nil : $0 }
    }
}
