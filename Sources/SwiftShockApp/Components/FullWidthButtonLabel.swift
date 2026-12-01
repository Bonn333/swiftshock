import SwiftUI

/// Centred icon + title for full-width buttons. Built from an HStack instead of `Label`, because
/// inside a Form/List row a `Label` puts its icon in the row's leading icon column, faded and
/// detached from the centred title.
struct FullWidthButtonLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
            Text(title)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
