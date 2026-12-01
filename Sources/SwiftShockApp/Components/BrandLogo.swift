import SVGPath
import SwiftUI

/// Brand marks for the OAuth providers. SF Symbols has no brand logos, so the official vector
/// paths are drawn with SVGPath (MIT).
///
/// Path data (copied as data, nothing executed):
/// - Discord and X: Simple Icons (CC0), `icons/discord.svg`, `icons/x.svg`, 24×24 view box.
/// - Google "G": the 4-colour mark from Google's sign-in button asset
///   (`gstatic.com/firebasejs/ui/2.0.0/images/auth/google.svg`), 117.6×120 view box.
enum BrandLogo: Equatable {
    case google
    case discord
    case x

    /// Provider key from the backend (`GET /1` `oAuthProviders`, connection `providerKey`).
    init?(provider: String) {
        switch provider.lowercased() {
        case "google": self = .google
        case "discord": self = .discord
        case "x", "twitter": self = .x
        default: return nil
        }
    }
}

/// A brand mark at `size` points (scales with Dynamic Type like the label text next to it).
struct BrandLogoView: View {
    let logo: BrandLogo
    @ScaledMetric private var size: CGFloat

    init(_ logo: BrandLogo, size: CGFloat = 20) {
        self.logo = logo
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        ZStack {
            switch logo {
            case .google:
                ForEach(BrandPaths.googleParts.indices, id: \.self) { index in
                    let part = BrandPaths.googleParts[index]
                    BrandMarkShape(data: part.data, viewBox: BrandPaths.googleViewBox)
                        .fill(part.color)
                }
            case .discord:
                // Blurple reads well on dark glass and next to the tinted label.
                BrandMarkShape(data: BrandPaths.discord, viewBox: BrandPaths.simpleIconsViewBox)
                    .fill(BrandPaths.discordBlurple)
            case .x:
                BrandMarkShape(data: BrandPaths.x, viewBox: BrandPaths.simpleIconsViewBox)
                    .fill(.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Draws one SVG path scaled from its view box into the rect (aspect fit, centred). All parts of a
/// multi-colour mark share the same view box, so they stay aligned.
struct BrandMarkShape: Shape {
    let data: String
    let viewBox: CGSize

    func path(in rect: CGRect) -> Path {
        guard let base = try? Path(svgPath: data), viewBox.width > 0, viewBox.height > 0 else { return Path() }
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let dx = rect.minX + (rect.width - viewBox.width * scale) / 2
        let dy = rect.minY + (rect.height - viewBox.height * scale) / 2
        return base.applying(CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale))
    }
}

private enum BrandPaths {
    static let simpleIconsViewBox = CGSize(width: 24, height: 24)
    static let googleViewBox = CGSize(width: 117.6, height: 120)
    static let discordBlurple = Color(red: 0x58 / 255, green: 0x65 / 255, blue: 0xF2 / 255)

    static let discord = "M20.317 4.3698a19.7913 19.7913 0 00-4.8851-1.5152.0741.0741 0 00-.0785.0371c-.211.3753-.4447.8648-.6083 1.2495-1.8447-.2762-3.68-.2762-5.4868 0-.1636-.3933-.4058-.8742-.6177-1.2495a.077.077 0 00-.0785-.037 19.7363 19.7363 0 00-4.8852 1.515.0699.0699 0 00-.0321.0277C.5334 9.0458-.319 13.5799.0992 18.0578a.0824.0824 0 00.0312.0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777.0777 0 00.0842-.0276c.4616-.6304.8731-1.2952 1.226-1.9942a.076.076 0 00-.0416-.1057c-.6528-.2476-1.2743-.5495-1.8722-.8923a.077.077 0 01-.0076-.1277c.1258-.0943.2517-.1923.3718-.2914a.0743.0743 0 01.0776-.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739.0739 0 01.0785.0095c.1202.099.246.1981.3728.2924a.077.077 0 01-.0066.1276 12.2986 12.2986 0 01-1.873.8914.0766.0766 0 00-.0407.1067c.3604.698.7719 1.3628 1.225 1.9932a.076.076 0 00.0842.0286c1.961-.6067 3.9495-1.5219 6.0023-3.0294a.077.077 0 00.0313-.0552c.5004-5.177-.8382-9.6739-3.5485-13.6604a.061.061 0 00-.0312-.0286zM8.02 15.3312c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9555-2.4189 2.157-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.9555 2.4189-2.1569 2.4189zm7.9748 0c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9554-2.4189 2.1569-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.946 2.4189-2.1568 2.4189Z"

    static let x = "M14.234 10.162 22.977 0h-2.072l-7.591 8.824L7.251 0H.258l9.168 13.343L.258 24H2.33l8.016-9.318L16.749 24h6.993zm-2.837 3.299-.929-1.329L3.076 1.56h3.182l5.965 8.532.929 1.329 7.754 11.09h-3.182z"

    struct Part {
        let data: String
        let color: Color
    }

    static let googleParts: [Part] = [
        Part(data: "M117.6,61.3636364 C117.6,57.1090909 117.218182,53.0181818 116.509091,49.0909091 L60,49.0909091 L60,72.3 L92.2909091,72.3 C90.9,79.8 86.6727273,86.1545455 80.3181818,90.4090909 L80.3181818,105.463636 L99.7090909,105.463636 C111.054545,95.0181818 117.6,79.6363636 117.6,61.3636364 L117.6,61.3636364 Z",
             color: Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255)),
        Part(data: "M60,120 C76.2,120 89.7818182,114.627273 99.7090909,105.463636 L80.3181818,90.4090909 C74.9454545,94.0090909 68.0727273,96.1363636 60,96.1363636 C44.3727273,96.1363636 31.1454545,85.5818182 26.4272727,71.4 L6.38181818,71.4 L6.38181818,86.9454545 C16.2545455,106.554545 36.5454545,120 60,120 L60,120 Z",
             color: Color(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x53 / 255)),
        Part(data: "M26.4272727,71.4 C25.2272727,67.8 24.5454545,63.9545455 24.5454545,60 C24.5454545,56.0454545 25.2272727,52.2 26.4272727,48.6 L26.4272727,33.0545455 L6.38181818,33.0545455 C2.31818182,41.1545455 0,50.3181818 0,60 C0,69.6818182 2.31818182,78.8454545 6.38181818,86.9454545 L26.4272727,71.4 L26.4272727,71.4 Z",
             color: Color(red: 0xFB / 255, green: 0xBC / 255, blue: 0x05 / 255)),
        Part(data: "M60,23.8636364 C68.8090909,23.8636364 76.7181818,26.8909091 82.9363636,32.8363636 L100.145455,15.6272727 C89.7545455,5.94545455 76.1727273,0 60,0 C36.5454545,0 16.2545455,13.4454545 6.38181818,33.0545455 L26.4272727,48.6 C31.1454545,34.4181818 44.3727273,23.8636364 60,23.8636364 L60,23.8636364 Z",
             color: Color(red: 0xEA / 255, green: 0x43 / 255, blue: 0x35 / 255)),
    ]
}

/// Provider label for OAuth buttons and lists: the brand mark when there is one, else an SF Symbol.
struct ProviderIcon: View {
    let provider: String
    var size: CGFloat = 20

    var body: some View {
        if let logo = BrandLogo(provider: provider) {
            BrandLogoView(logo, size: size)
        } else {
            Image(systemName: OAuthProviderInfo(key: provider).systemImage)
                .frame(width: size, height: size)
        }
    }
}
