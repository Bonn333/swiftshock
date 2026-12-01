import Observation
import SwiftUI
import WebKit

/// Events reported by the Cloudflare Turnstile widget.
enum TurnstileEvent: Equatable, Sendable {
    case ready
    case success(token: String)
    case expired
    case timeout
    case error(code: String)
}

/// Handle to a rendered Turnstile widget, used to reset it after every login attempt
/// (tokens are single-use).
@MainActor
@Observable
final class TurnstileController {
    fileprivate(set) var isReady = false
    fileprivate weak var webView: WKWebView?

    init() {}

    func reset() {
        webView?.evaluateJavaScript("window.osResetTurnstile && window.osResetTurnstile();", completionHandler: nil)
    }
}

/// Embedded Turnstile widget (explicit render), loaded with `baseURL` set to the site origin
/// so the hostname check of the sitekey passes. Mirrors `Turnstile.svelte`:
/// `callback`, `expired-callback`, `timeout-callback` and `error-callback` are forwarded.
///
/// Verified on a device: the hostname check accepts a `loadHTMLString` document with this base URL.
struct TurnstileView: UIViewRepresentable {
    let siteKey: String
    var action: String = "signin"
    /// Origin the widget claims to run on, e.g. https://openshock.app
    var baseURL: URL
    var controller: TurnstileController
    let onEvent: (TurnstileEvent) -> Void

    static let messageHandlerName = "turnstile"

    func makeCoordinator() -> Coordinator {
        Coordinator(onEvent: onEvent, controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: Self.messageHandlerName)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        controller.webView = webView
        webView.loadHTMLString(Self.html(siteKey: siteKey, action: action), baseURL: baseURL)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onEvent = onEvent
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: messageHandlerName)
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onEvent: (TurnstileEvent) -> Void
        let controller: TurnstileController

        init(onEvent: @escaping (TurnstileEvent) -> Void, controller: TurnstileController) {
            self.onEvent = onEvent
            self.controller = controller
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let kind = body["event"] as? String else { return }
            let event: TurnstileEvent
            switch kind {
            case "ready":
                controller.isReady = true
                event = .ready
            case "success":
                guard let token = body["token"] as? String, !token.isEmpty else { return }
                event = .success(token: token)
            case "expired":
                event = .expired
            case "timeout":
                event = .timeout
            default:
                event = .error(code: (body["code"] as? String) ?? "unknown")
            }
            onEvent(event)
        }
    }

    /// Minimal page that renders the widget explicitly and posts events to Swift.
    static func html(siteKey: String, action: String) -> String {
        let key = jsonString(siteKey)
        let act = jsonString(action)
        return """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <meta name="color-scheme" content="dark">
        <style>
          html, body { margin: 0; padding: 0; background: transparent; }
          #w { display: flex; justify-content: center; align-items: center; min-height: 65px; }
        </style>
        <script src="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit&onload=osOnLoad" async defer></script>
        </head><body><div id="w"></div>
        <script>
          var osWidgetId = null;
          function osPost(payload) { window.webkit.messageHandlers.turnstile.postMessage(payload); }
          function osOnLoad() {
            osWidgetId = turnstile.render('#w', {
              sitekey: \(key),
              action: \(act),
              theme: 'dark',
              callback: function (token) { osPost({ event: 'success', token: token }); },
              'expired-callback': function () { osPost({ event: 'expired' }); },
              'timeout-callback': function () { osPost({ event: 'timeout' }); },
              'error-callback': function (code) { osPost({ event: 'error', code: String(code) }); return true; }
            });
            osPost({ event: 'ready' });
          }
          window.osResetTurnstile = function () { if (osWidgetId !== null) { turnstile.reset(osWidgetId); } };
        </script>
        </body></html>
        """
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), let string = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return string
    }
}

/// Turnstile area as shown under the login fields: the 300×65 widget centred, no glass and no
/// background box (a web view under glass samples poorly), with a placeholder until ready.
struct TurnstileField: View {
    /// `nil` when the backend has Turnstile disabled (`turnstileSiteKey == null`).
    let siteKey: String?
    var action: String = "signin"
    let baseURL: URL
    let controller: TurnstileController
    @Binding var token: String?

    /// Value the site sends when Turnstile is disabled (`PUBLIC_TURNSTILE_DEV_BYPASS_VALUE`).
    static let disabledToken = "INVALID"
    /// Cloudflare's "normal" widget size.
    static let widgetSize = CGSize(width: 300, height: 65)

    @State private var lastError: String?

    var body: some View {
        Group {
            if let siteKey {
                ZStack {
                    TurnstileView(siteKey: siteKey, action: action, baseURL: baseURL, controller: controller) { event in
                        handle(event)
                    }
                    if !controller.isReady {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading verification...")
                                .font(.footnote)
                                .foregroundStyle(Theme.mutedForeground)
                        }
                        .allowsHitTesting(false)
                    }
                }
                // The widget is a fixed 300×65 box: size the web view to it and centre it, with no
                // wider background box around it (it looked off-centre inside one).
                .frame(width: Self.widgetSize.width, height: Self.widgetSize.height)
                .frame(maxWidth: .infinity)
            } else {
                Label("Verification disabled on this server", systemImage: "checkmark.shield")
                    .font(.footnote)
                    .foregroundStyle(Theme.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .onAppear { token = Self.disabledToken }
            }
        }
        .overlay(alignment: .bottom) {
            if let lastError {
                Text(lastError)
                    .font(.caption2)
                    .foregroundStyle(Theme.destructive)
                    .offset(y: 16)
            }
        }
    }

    private func handle(_ event: TurnstileEvent) {
        switch event {
        case .ready:
            lastError = nil
        case .success(let value):
            lastError = nil
            token = value
        case .expired, .timeout:
            token = nil
        case .error(let code):
            token = nil
            lastError = "Verification failed (\(code)). It will retry automatically."
        }
    }
}
