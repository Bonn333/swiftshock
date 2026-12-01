import SwiftUI
import WebKit

/// Result of the in-app web login.
enum WebLoginResult: Equatable, Sendable {
    /// Value of the `openShockSession` cookie. Never logged or persisted outside the Keychain.
    case session(String)
    /// OAuth error code from `/oauth/error?error=` or `/login?error=` (see `OAuthErrorMessage`).
    case oauthError(String)
    /// The provider refused the embedded web view (Google `disallowed_useragent`) or the user chose
    /// Safari: run the system-browser fallback (`LoginView.signInWithProviderInSafari`).
    case useSystemBrowser(provider: String)
    case cancelled
}

/// What the web login sheet should open.
enum WebLoginStart: Equatable, Sendable {
    /// The site's own login page (password + Turnstile + OAuth buttons).
    case loginPage
    /// Starts OAuth directly: auto-submits `POST {api}/1/oauth/{provider}/authorize?flow=LoginOrCreate`.
    case oauth(provider: String)
}

/// Human-readable OAuth errors, same texts as the site (`src/lib/auth/oauth-errors.ts`).
enum OAuthErrorMessage {
    static func text(for code: String) -> String {
        switch code {
        case "oauthFlowNotStarted": "No active sign-in attempt was found. The flow may have expired — please try again."
        case "providerMismatch": "The sign-in attempt did not match the provider you returned from. Please try again."
        case "mustBeAnonymous": "You are already signed in. Sign out before starting a new sign-in attempt."
        case "mustBeAuthenticated": "You must be signed in to link an external account."
        case "emailAlreadyRegistered": "An account with this email already exists. Sign in to that account to link this provider."
        case "internalError": "Something went wrong on our end. Please try again in a moment."
        default: "Unknown error occurred."
        }
    }
}

/// Sheet with a full web view of the OpenShock site. It watches the cookie store and
/// finishes as soon as the `openShockSession` cookie for the API domain appears, which also
/// covers OAuth sign-up (`/oauth/{provider}/create` → `/home`). Uses a non-persistent data store.
struct WebLoginSheet: View {
    let start: WebLoginStart
    /// Site origin, e.g. https://openshock.app
    let siteURL: URL
    /// API origin, e.g. https://api.openshock.app
    let apiURL: URL
    let completion: (WebLoginResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var notice: String?
    @State private var providerBlocked = false

    var body: some View {
        NavigationStack {
            WebLoginWebView(
                start: start,
                siteURL: siteURL,
                apiURL: apiURL,
                isLoading: $isLoading,
                notice: $notice,
                providerBlocked: $providerBlocked,
                completion: finish
            )
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, 8)
                }
            }
            .overlay(alignment: .bottom) {
                if let provider = safariFallbackProvider {
                    safariFallback(provider: provider)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        if case .oauth(let provider) = start {
                            ProviderIcon(provider: provider, size: 18)
                        }
                        Text(title).font(.headline)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { finish(.cancelled) }
                }
                if isLoading {
                    ToolbarItem(placement: .topBarTrailing) {
                        ProgressView()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isLoading)
    }

    private var title: String {
        switch start {
        case .loginPage: "Sign In"
        case .oauth(let provider): "Sign In with \(OAuthProviderInfo(key: provider).label)"
        }
    }

    /// Google only: it may refuse embedded web views even with a Safari user agent.
    private var safariFallbackProvider: String? {
        guard case .oauth(let provider) = start, OAuthProviderInfo(key: provider).mayBlockWebView else { return nil }
        return provider
    }

    /// Small hint while the page works; a prominent card once Google shows its "disallowed_useragent" error.
    private func safariFallback(provider: String) -> some View {
        VStack(spacing: 10) {
            if providerBlocked {
                Label("\(OAuthProviderInfo(key: provider).label) does not allow sign-in inside apps.", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Continue in Safari: sign in there, then the website gives this app an API token.")
                    .font(.footnote)
                    .foregroundStyle(Theme.mutedForeground)
                    .multilineTextAlignment(.center)
            }
            if providerBlocked {
                Button {
                    finish(.useSystemBrowser(provider: provider))
                } label: {
                    FullWidthButtonLabel("Continue in Safari", systemImage: "safari")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            } else {
                Button("Trouble signing in? Use Safari", systemImage: "safari") {
                    finish(.useSystemBrowser(provider: provider))
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.glass)
            }
        }
        .padding(providerBlocked ? 16 : 0)
        .background {
            if providerBlocked {
                RoundedRectangle(cornerRadius: 20).fill(Theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.border))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
        .animation(.smooth, value: providerBlocked)
    }

    private func finish(_ result: WebLoginResult) {
        completion(result)
        dismiss()
    }
}

private struct WebLoginWebView: UIViewRepresentable {
    let start: WebLoginStart
    let siteURL: URL
    let apiURL: URL
    @Binding var isLoading: Bool
    @Binding var notice: String?
    @Binding var providerBlocked: Bool
    let completion: (WebLoginResult) -> Void

    static let sessionCookieName = "openShockSession"

    /// Google rejects OAuth in embedded web views by user agent (`disallowed_useragent`). The WKWebView
    /// UA ends in "Mobile/15E148"; this suffix makes it the Mobile Safari UA of the running iOS version.
    static var mobileSafariApplicationName: String {
        let parts = UIDevice.current.systemVersion.split(separator: ".")
        let version = parts.prefix(2).joined(separator: ".")
        return "Version/\(version.isEmpty ? "26.0" : version) Mobile/15E148 Safari/604.1"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// `translate="no"` on <html> plus `<meta name="google" content="notranslate">` (head may not
    /// exist yet at document start, so the meta tag is added once the DOM is ready).
    static let noTranslateScript = """
    (function () {
      var root = document.documentElement;
      if (root) { root.setAttribute('translate', 'no'); root.classList.add('notranslate'); }
      function addMeta() {
        if (!document.head || document.querySelector('meta[name="google"][content="notranslate"]')) { return; }
        var meta = document.createElement('meta');
        meta.name = 'google';
        meta.content = 'notranslate';
        document.head.appendChild(meta);
      }
      addMeta();
      document.addEventListener('DOMContentLoaded', function () {
        if (document.documentElement) { document.documentElement.setAttribute('translate', 'no'); }
        addMeta();
      });
    })();
    """

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // The site is English like the app: mark pages as not translatable, so the system
        // "Translation available" banner does not replace the sheet's title.
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.noTranslateScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // Only for providers that block embedded web views (Google); everything else keeps the default UA.
        if case .oauth(let provider) = start, OAuthProviderInfo(key: provider).mayBlockWebView {
            configuration.applicationNameForUserAgent = Self.mobileSafariApplicationName
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(Theme.background)
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)

        switch start {
        case .loginPage:
            webView.load(URLRequest(url: siteURL.appending(path: "login")))
        case .oauth(let provider):
            webView.loadHTMLString(Self.autoSubmitForm(apiURL: apiURL, provider: provider), baseURL: siteURL)
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    /// The site's OAuth buttons are plain HTML forms posting to the API (`oauth-buttons.svelte`).
    static func autoSubmitForm(apiURL: URL, provider: String) -> String {
        var components = URLComponents(
            url: apiURL.appending(path: "1/oauth/\(provider)/authorize"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "flow", value: "LoginOrCreate")]
        let action = components?.url?.absoluteString ?? ""
        let escaped = action
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="dark"></head>
        <body style="background:#0a0a0a">
        <form id="f" action="\(escaped)" method="POST"></form>
        <script>document.getElementById('f').submit();</script>
        </body></html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        var parent: WebLoginWebView
        private var finished = false

        init(parent: WebLoginWebView) {
            self.parent = parent
        }

        // MARK: Cookie observation

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task { @MainActor in
                let cookies = await cookieStore.allCookies()
                checkForSession(in: cookies)
            }
        }

        private func checkForSession(in cookies: [HTTPCookie]) {
            guard !finished, let apiHost = parent.apiURL.host() else { return }
            let match = cookies.first { cookie in
                guard cookie.name == WebLoginWebView.sessionCookieName, !cookie.value.isEmpty else { return false }
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return apiHost == domain || apiHost.hasSuffix("." + domain)
            }
            if let match {
                finish(.session(match.value))
            }
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            inspect(webView.url)
            detectProviderBlock(in: webView)
            Task { @MainActor in
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                checkForSession(in: cookies)
            }
        }

        /// Google answers the blocked embedded sign-in with HTTP 403 on accounts.google.com.
        func webView(
            _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
        ) {
            if let http = navigationResponse.response as? HTTPURLResponse, http.statusCode == 403,
               navigationResponse.isForMainFrame, let host = http.url?.host(),
               host == "accounts.google.com" || host.hasSuffix(".google.com") {
                parent.providerBlocked = true
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }

        /// The site is a SPA, so `/oauth/error` and `/login?error=` can also appear without a full
        /// navigation; `didFinish` catches the server redirects from the API (`HandOff.cs`).
        private func inspect(_ url: URL?) {
            guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
            let error = components.queryItems?.first { $0.name == "error" }?.value
            if components.path.hasSuffix("/oauth/error") || (components.path.hasSuffix("/login") && error != nil) {
                finish(.oauthError(error ?? "unknown"))
                return
            }
            if components.path.hasSuffix("/login"),
               components.queryItems?.contains(where: { $0.name == "message" && $0.value == "signup-success" }) == true {
                parent.notice = "Account created. Verify your email, then sign in."
            }
        }

        /// Google's block page ("Error 403: disallowed_useragent") lives on accounts.google.com; the
        /// code is in the page text (and sometimes the URL). Shows the "Continue in Safari" card.
        private func detectProviderBlock(in webView: WKWebView) {
            guard !parent.providerBlocked, let url = webView.url, let host = url.host(),
                  host == "accounts.google.com" || host.hasSuffix(".google.com") else { return }
            if url.absoluteString.localizedCaseInsensitiveContains("disallowed_useragent") {
                parent.providerBlocked = true
                return
            }
            let script = "(document.title || '') + ' ' + (document.body ? document.body.innerText.slice(0, 4000) : '')"
            webView.evaluateJavaScript(script) { [weak self] value, _ in
                guard let text = value as? String else { return }
                MainActor.assumeIsolated {
                    if text.localizedCaseInsensitiveContains("disallowed_useragent") {
                        self?.parent.providerBlocked = true
                    }
                }
            }
        }

        private func finish(_ result: WebLoginResult) {
            guard !finished else { return }
            finished = true
            parent.completion(result)
        }
    }
}

/// Display data for OAuth providers (`oauth-buttons.svelte`).
struct OAuthProviderInfo: Equatable {
    let key: String

    var label: String {
        switch key.lowercased() {
        case "discord": "Discord"
        case "twitter": "X (Twitter)"
        case "google": "Google"
        default: key.capitalized
        }
    }

    /// Fallback icon for providers without a brand mark (`BrandLogo`).
    var systemImage: String {
        switch key.lowercased() {
        case "discord": "bubble.left.and.bubble.right.fill"
        case "twitter": "xmark"
        case "google": "globe"
        default: "person.badge.key"
        }
    }

    /// Google may reject OAuth inside embedded web views (`disallowed_useragent`). It still starts in
    /// the in-app sheet (with a Mobile Safari UA); the sheet offers the Safari fallback.
    var mayBlockWebView: Bool { key.lowercased() == "google" }
}
