import SwiftShockKit
import SwiftUI

/// Settings → "Account & Security": entry point for the account screens (site `settings/*`).
/// Sessions, API tokens, account changes and connections need a login session; in API-token
/// mode the server rejects them, so this screen only shows the token the app is using.
struct AccountSecurityView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if model.credentialIsSession {
                Section {
                    NavigationLink {
                        AccountDetailsView()
                    } label: {
                        Label("Account", systemImage: "person.crop.circle")
                    }
                    NavigationLink {
                        SessionsView()
                    } label: {
                        Label("Sessions", systemImage: "laptopcomputer.and.iphone")
                    }
                    NavigationLink {
                        APITokensView()
                    } label: {
                        Label("API Tokens", systemImage: "key")
                    }
                    NavigationLink {
                        ConnectionsView()
                    } label: {
                        Label("Connections", systemImage: "link")
                    }
                } footer: {
                    Text("Your sign-in details, where you are signed in, tokens for other apps and linked accounts.")
                }
            } else {
                CurrentTokenSection()
            }
        }
        .navigationTitle("Account & Security")
    }
}

/// API-token mode: what the token in use is allowed to do (`GET /2/tokens/self`).
private struct CurrentTokenSection: View {
    @Environment(AppModel.self) private var model
    @State private var token: APIToken?
    @State private var failure: String?

    var body: some View {
        Section {
            if let token {
                LabeledContent("Name", value: token.name)
                LabeledContent("Expires") { ExpiryText(date: token.validUntil, prefixed: false) }
                LabeledContent("Status") {
                    Text(token.shockerControl.paused ? "Paused" : "Active")
                        .foregroundStyle(token.shockerControl.paused ? Theme.warning : Theme.success)
                }
                LabeledContent("Permissions") {
                    Text(PermissionGroup.summary(token.permissions))
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Intensity", value: LimitText.intensity(token.shockerControl.intensity))
                LabeledContent("Duration", value: LimitText.duration(token.shockerControl.duration))
            } else if let failure {
                Text(failure)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } header: {
            Text("This API Token")
        } footer: {
            Text("You are signed in with an API token. Sessions, API tokens, account changes and connections need a sign-in with your account. Manage them on the website or sign in with your username and password.")
        }
        .task {
            do {
                token = try await model.api.currentAPIToken()
            } catch {
                failure = model.describe(error)
            }
        }
    }
}

// MARK: - Shared helpers

/// "Expires in 3 days" / "Never expires" / "Expired".
struct ExpiryText: View {
    var date: Date?
    /// "Expires in 3 days" vs. "in 3 days" (when a label already says "Expires").
    var prefixed = true

    var body: some View {
        if let date {
            if date < .now {
                Text("Expired")
                    .foregroundStyle(Theme.destructive)
            } else if prefixed {
                Text("Expires \(date, format: .relative(presentation: .named))")
            } else {
                Text(date, format: .relative(presentation: .named))
            }
        } else {
            Text("Never expires")
        }
    }
}

/// Inline error under a form: the server's text, verbatim.
struct FormErrorText: View {
    var message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(Theme.destructive)
        }
    }
}

/// Readable device name from a session's User-Agent (the site uses `getReadableUserAgentName`).
enum UserAgentName {
    static func readable(_ userAgent: String) -> String {
        if userAgent.isEmpty { return "Unknown device" }
        if userAgent.hasPrefix("SwiftShock-iOS/") || userAgent.hasPrefix("OpenShock-iOS/") { return "SwiftShock" }
        let browser: String? =
            if userAgent.contains("Edg/") || userAgent.contains("EdgiOS/") { "Edge" }
            else if userAgent.contains("OPR/") { "Opera" }
            else if userAgent.contains("Firefox/") || userAgent.contains("FxiOS/") { "Firefox" }
            else if userAgent.contains("Chrome/") || userAgent.contains("CriOS/") { "Chrome" }
            else if userAgent.contains("Safari/") { "Safari" }
            else { nil }
        let system: String? =
            if userAgent.contains("iPhone") { "iPhone" }
            else if userAgent.contains("iPad") { "iPad" }
            else if userAgent.contains("Android") { "Android" }
            else if userAgent.contains("Windows") { "Windows" }
            else if userAgent.contains("Macintosh") || userAgent.contains("Mac OS X") { "macOS" }
            else if userAgent.contains("Linux") { "Linux" }
            else { nil }
        return switch (browser, system) {
        case let (browser?, system?): "\(browser) on \(system)"
        case let (browser?, nil): browser
        case let (nil, system?): system
        case (nil, nil): userAgent
        }
    }
}

/// Token permissions grouped like the site's editor (`shockers.use` → Shockers / Use).
struct PermissionGroup: Identifiable {
    var title: String
    var permissions: [TokenPermission]
    var id: String { title }

    static let all: [PermissionGroup] = [
        PermissionGroup(title: "Shockers", permissions: [.shockersUse, .shockersEdit, .shockersPause]),
        PermissionGroup(title: "Hubs", permissions: [.devicesEdit, .devicesAuth]),
        PermissionGroup(title: "User Shares", permissions: [.usersharesEdit, .usersharesPause]),
        PermissionGroup(title: "Public Shares", permissions: [.publicsharesEdit, .publicsharesPause]),
    ]

    static func summary(_ permissions: [TokenPermission]) -> String {
        let known = TokenPermission.known.filter(permissions.contains)
        if known.isEmpty { return "None" }
        if known.count == TokenPermission.known.count { return "All" }
        return known.map(\.displayName).joined(separator: ", ")
    }
}

/// "0% – 60% (Lerp)" / "0.3 s – 5.0 s (Clamp)".
enum LimitText {
    static func intensity(_ limit: TokenLimit) -> String {
        "\(limit.min)% – \(limit.max)% (\(limit.mode.wireName))"
    }

    static func duration(_ limit: TokenLimit) -> String {
        "\(seconds(limit.min)) – \(seconds(limit.max)) (\(limit.mode.wireName))"
    }

    static func seconds(_ milliseconds: Int) -> String {
        (Double(milliseconds) / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
    }
}
