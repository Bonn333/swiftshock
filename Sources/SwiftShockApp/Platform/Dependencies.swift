import FactoryKit
import Foundation
import SwiftShockKit
import Pulse

/// Dependency container for the app.
extension Container {
    var sessionStore: Factory<any SessionStore> {
        self { KeychainSessionStore() }.singleton
    }

    /// Uses the server chosen in Settings → Server (self-hosted instances) or the official API.
    var apiConfiguration: Factory<APIConfiguration> {
        self { APIConfiguration(baseURL: ServerSettings.currentBaseURL, appVersion: AppVersion.marketing) }.singleton
    }

    var apiClient: Factory<APIClient> {
        self {
            APIClient(
                configuration: self.apiConfiguration(),
                sessionStore: self.sessionStore(),
                transport: URLSessionTransport(observer: PulseNetworkObserver())
            )
        }
        .singleton
    }

    var controlService: Factory<ControlService> {
        self {
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return ControlService(api: self.apiClient(), cacheDirectory: directory)
        }
        .singleton
    }

    @MainActor
    var toastCenter: Factory<ToastCenter> {
        self { ToastCenter() }.singleton
    }

    @MainActor
    var appModel: Factory<AppModel> {
        self { AppModel(api: self.apiClient(), toasts: self.toastCenter(), controlService: self.controlService()) }.singleton
    }

    /// Drops everything bound to the old server so the next resolution uses the new base URL.
    @MainActor
    func resetForServerChange() {
        apiConfiguration.reset()
        apiClient.reset()
        controlService.reset()
        appModel.reset()
    }
}

/// Feeds REST exchanges into Pulse (Settings → Diagnostics). Records are redacted inside
/// SwiftShockKit (session/token headers, cookies, login bodies, secrets); sockets are not logged.
struct PulseNetworkObserver: NetworkObserver {
    func record(_ record: NetworkLogRecord) {
        LoggerStore.shared.storeRequest(
            record.request,
            response: record.response,
            error: record.error,
            data: record.responseBody,
            metrics: record.metrics,
            label: "OpenShock API"
        )
    }
}

/// API base URL for self-hosted instances (Settings → Server).
enum ServerSettings {
    static let key = "apiBaseURL"

    static var currentBaseURL: URL {
        if let raw = UserDefaults.standard.string(forKey: key), validate(raw) == nil, let url = URL(string: raw) {
            return url
        }
        return APIConfiguration.defaultBaseURL
    }

    static var isCustom: Bool { currentBaseURL != APIConfiguration.defaultBaseURL }

    /// Returns an English error message, or `nil` when the URL is acceptable.
    /// The site requires HTTPS without query or fragment (`src/env.ts` strict URLs).
    static func validate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
            return "Enter a full URL, e.g. https://api.example.com"
        }
        guard components.scheme?.lowercased() == "https" else {
            return "The server must use HTTPS."
        }
        guard components.query == nil, components.fragment == nil else {
            return "Remove the query string or #fragment."
        }
        return nil
    }

    /// Normalised URL string (no trailing slash), or `nil` if invalid.
    static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validate(trimmed) == nil else { return nil }
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    static func save(_ normalized: String?) {
        if let normalized, normalized != APIConfiguration.defaultBaseURL.absoluteString {
            UserDefaults.standard.set(normalized, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
