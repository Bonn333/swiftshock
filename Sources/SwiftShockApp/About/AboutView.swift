import AcknowList
import SwiftUI
import UIKit

/// Server details shown in About (from `GET /1`, `BackendInfoResponse`).
struct AboutServerInfo: Equatable, Sendable {
    var apiURL: URL
    var backendVersion: String?
    var backendCommit: String?
    var realtimeStatus: String?
}

/// About screen: build info, environment, links, privacy and licenses.
struct AboutView: View {
    var server: AboutServerInfo?

    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        Form {
            header
            appSection
            buildSection
            deviceSection
            linksSection
            privacySection
            acknowledgementsSection
            Section {
                Button("Copy Diagnostics", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = diagnosticsText
                    toasts.success("Diagnostics copied")
                }
            } footer: {
                Text("Contains app, build and device details only. No tokens or account data.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Sections

    private var header: some View {
        Section {
            VStack(spacing: 8) {
                AppIconImage()
                    .frame(width: 88, height: 88)
                Text("SwiftShock")
                    .font(.title2.bold())
                Text("Version \(AppVersion.marketing) (\(AppVersion.build))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("An iOS client for OpenShock")
                    .font(.footnote)
                Text(UnofficialNotice.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .listRowBackground(Color.clear)
    }

    private var appSection: some View {
        Section("App") {
            LabeledContent("Version", value: AppVersion.marketing)
            LabeledContent("Build", value: AppVersion.build)
            LabeledContent("Build date", value: AppVersion.buildDateText)
            commitRow
            LabeledContent("Branch", value: BuildInfo.branch)
            LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "unknown")
                .textSelection(.enabled)
            LabeledContent("Minimum iOS", value: "26.0")
        }
    }

    @ViewBuilder
    private var commitRow: some View {
        let commit = BuildInfo.commit + (BuildInfo.isDirty ? "-dirty" : "")
        LabeledContent("Commit", value: commit)
            .textSelection(.enabled)
    }

    private var buildSection: some View {
        Section("Build Environment") {
            LabeledContent("Swift", value: BuildInfo.swiftVersion)
            LabeledContent("iOS SDK", value: BuildInfo.sdkVersion)
            LabeledContent("Xcode", value: BuildInfo.xcodeVersion)
            LabeledContent("Build host", value: BuildInfo.buildHost)
        }
    }

    private var deviceSection: some View {
        Section("Device & Server") {
            LabeledContent("iOS", value: UIDevice.current.systemVersion)
            LabeledContent("Model", value: DeviceModel.identifier)
            if let server {
                LabeledContent("Server", value: server.apiURL.host() ?? server.apiURL.absoluteString)
                LabeledContent("Backend version", value: server.backendVersion ?? "unknown")
                if let commit = server.backendCommit {
                    LabeledContent("Backend commit", value: String(commit.prefix(12)))
                }
                if let status = server.realtimeStatus {
                    LabeledContent("Realtime", value: status)
                }
            }
        }
    }

    private var linksSection: some View {
        Section("Links") {
            ForEach(AboutLinks.all, id: \.title) { link in
                Link(destination: link.url) {
                    Label(link.title, systemImage: link.systemImage)
                }
            }
        }
    }

    private var privacySection: some View {
        Section("Privacy") {
            Text(
                "SwiftShock stores your session or API token only in the iOS Keychain on this device. "
                    + "It does not collect analytics or crash reports and contains no trackers. "
                    + "All requests go directly to the OpenShock server you configured. "
                    + "Your password is never stored by the app."
            )
            .font(.footnote)
        }
    }

    private var acknowledgementsSection: some View {
        Section {
            NavigationLink {
                LicensesView()
            } label: {
                LabeledContent("Third-Party Licenses", value: "\(LicenseCatalog.shared.packages.count)")
            }
        } header: {
            Text("Acknowledgements")
        } footer: {
            Text(
                "OpenShock and the OpenShock logo belong to the OpenShock project. "
                    + "Discord, Google and X are trademarks of their respective owners."
            )
        }
    }

    // MARK: Diagnostics

    private var diagnosticsText: String {
        var lines = [
            "SwiftShock \(AppVersion.marketing) (\(AppVersion.build))",
            "Commit: \(BuildInfo.commitFull)\(BuildInfo.isDirty ? " (dirty)" : "") on \(BuildInfo.branch)",
            "Built: \(BuildInfo.date)",
            "Toolchain: \(BuildInfo.swiftVersionFull), iOS SDK \(BuildInfo.sdkVersion), \(BuildInfo.xcodeVersion)",
            "Device: \(DeviceModel.identifier), iOS \(UIDevice.current.systemVersion)",
        ]
        if let server {
            lines.append("Server: \(server.apiURL.absoluteString), backend \(server.backendVersion ?? "unknown")")
            if let status = server.realtimeStatus { lines.append("Realtime: \(status)") }
        }
        return lines.joined(separator: "\n")
    }
}

/// Version strings from Info.plist, falling back to the generated build info.
enum AppVersion {
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? BuildInfo.version
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? BuildInfo.buildNumber
    }

    static var buildDateText: String {
        guard let date = try? Date(BuildInfo.date, strategy: .iso8601) else { return BuildInfo.date }
        return date.formatted(date: .abbreviated, time: .shortened) + " (UTC \(BuildInfo.date))"
    }
}

enum DeviceModel {
    static var identifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

struct AboutLink {
    let title: String
    let url: URL
    let systemImage: String
}

enum AboutLinks {
    static let all: [AboutLink] = [
        AboutLink(title: "SwiftShock Source", url: URL(string: "https://github.com/Bonn333/swiftshock")!, systemImage: "swift"),
        AboutLink(title: "OpenShock Website", url: URL(string: "https://openshock.org")!, systemImage: "globe"),
        AboutLink(title: "OpenShock Wiki", url: URL(string: "https://wiki.openshock.org")!, systemImage: "book"),
        AboutLink(title: "Web App", url: URL(string: "https://openshock.app")!, systemImage: "safari"),
        AboutLink(title: "OpenShock on GitHub", url: URL(string: "https://github.com/OpenShock")!, systemImage: "chevron.left.forwardslash.chevron.right"),
        AboutLink(title: "API Source", url: URL(string: "https://github.com/OpenShock/API")!, systemImage: "server.rack"),
        AboutLink(title: "Web Frontend Source", url: URL(string: "https://github.com/OpenShock/Frontend")!, systemImage: "macwindow"),
        AboutLink(title: "Firmware Source", url: URL(string: "https://github.com/OpenShock/Firmware")!, systemImage: "cpu"),
        AboutLink(title: "Community Discord", url: URL(string: "https://discord.gg/OpenShock")!, systemImage: "bubble.left.and.bubble.right"),
        AboutLink(title: "Terms of Service", url: URL(string: "https://openshock.org/tos")!, systemImage: "doc.text"),
        AboutLink(title: "Privacy Policy", url: URL(string: "https://openshock.org/privacy")!, systemImage: "hand.raised"),
    ]
}

/// SwiftShock is not an OpenShock product; shown on the login screen, the onboarding screen and in About.
enum UnofficialNotice {
    static let text = "SwiftShock is an unofficial client for OpenShock. It is not affiliated with or endorsed by the OpenShock team."
}

/// The app icon that Xcode's asset catalog puts in the bundle (`CFBundleIcons`); falls back to a symbol.
struct AppIconImage: View {
    var body: some View {
        if let image = Self.load() {
            Image(uiImage: image)
                .resizable()
                .clipShape(.rect(cornerRadius: 20))
        } else {
            Image(systemName: "bolt.fill")
                .font(.system(size: 40, weight: .bold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.tint(Theme.liveTint.opacity(0.3)), in: .rect(cornerRadius: 20))
        }
    }

    private static func load() -> UIImage? {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        guard let name = (primary?["CFBundleIconFiles"] as? [String])?.last else { return nil }
        return UIImage(named: name)
    }
}

// MARK: - Licenses

/// One package from `Generated/Licenses.json` (written by `scripts/generate.sh`).
struct LicensePackage: Decodable, Identifiable, Sendable {
    let identity: String
    let name: String
    let repositoryURL: String?
    let version: String?
    let spdx: String?
    let licenseText: String?
    /// The package's NOTICE file, which Apache-2.0 requires to be shipped with the license.
    let noticeText: String?

    var id: String { identity }

    /// License text followed by the NOTICE file, if any.
    var fullText: String? {
        let parts = [licenseText, noticeText.map { "NOTICE\n\n\($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}

@MainActor
final class LicenseCatalog {
    static let shared = LicenseCatalog()

    let packages: [LicensePackage]

    private init() {
        guard let url = Bundle.module.url(forResource: "Licenses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LicensePackage].self, from: data)
        else {
            packages = []
            return
        }
        packages = decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// AcknowList models. Packages without a bundled license text get no repository URL,
    /// so AcknowList never fetches anything from GitHub at runtime.
    var acknowledgements: [Acknow] {
        packages.map { package in
            var title = package.name
            if let version = package.version, !version.isEmpty { title += " \(version)" }
            if let spdx = package.spdx, !spdx.isEmpty { title += " · \(spdx)" }
            let text = package.fullText
            return Acknow(
                title: title,
                text: text,
                license: package.spdx,
                repository: text == nil ? nil : package.repositoryURL.flatMap(URL.init(string:))
            )
        }
    }
}

struct LicensesView: View {
    var body: some View {
        let catalog = LicenseCatalog.shared
        if catalog.packages.isEmpty {
            ContentUnavailableView(
                "No License Data",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Licenses.json was not bundled with this build.")
            )
        } else {
            AcknowListSwiftUIView(
                acknowledgements: catalog.acknowledgements,
                headerText: "This app uses the following open-source packages.",
                footerText: "Versions and texts come from Package.resolved at build time."
            )
            .navigationTitle("Licenses")
        }
    }
}
