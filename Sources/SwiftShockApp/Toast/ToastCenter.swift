import Observation
import SwiftUI

/// In-house glass toasts (replaces the site's `svelte-sonner`, top-centre).
@MainActor
@Observable
final class ToastCenter {
    enum Kind: Sendable {
        case info, success, warning, error

        var systemImage: String {
            switch self {
            case .info: "info.circle.fill"
            case .success: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info: Theme.sliderAccent
            case .success: Theme.success
            case .warning: Theme.warning
            case .error: Theme.destructive
            }
        }
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let kind: Kind
        let title: String
        let message: String?

        static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
    }

    private(set) var current: Toast?
    private var queue: [Toast] = []
    private var dismissTask: Task<Void, Never>?

    static let displayDuration: Duration = .seconds(3)

    func show(_ kind: Kind, _ title: String, message: String? = nil) {
        let toast = Toast(kind: kind, title: title, message: message)
        if current == nil {
            present(toast)
        } else {
            queue.append(toast)
        }
    }

    func success(_ title: String, message: String? = nil) { show(.success, title, message: message) }
    func error(_ title: String, message: String? = nil) { show(.error, title, message: message) }
    func warning(_ title: String, message: String? = nil) { show(.warning, title, message: message) }
    func info(_ title: String, message: String? = nil) { show(.info, title, message: message) }

    func dismiss() {
        dismissTask?.cancel()
        withAnimation(.smooth) { current = nil }
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            self.present(next)
        }
    }

    private func present(_ toast: Toast) {
        withAnimation(.smooth) { current = toast }
        AccessibilityNotification.Announcement(
            toast.message.map { "\(toast.title). \($0)" } ?? toast.title
        ).post()
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: Self.displayDuration)
            guard !Task.isCancelled else { return }
            self.dismiss()
        }
    }
}

/// Attaches the toast overlay to a root view.
struct ToastOverlayModifier: ViewModifier {
    @Bindable var center: ToastCenter

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GlassEffectContainer {
                if let toast = center.current {
                    ToastView(toast: toast)
                        .glassEffectTransition(.materialize)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .gesture(
                            DragGesture(minimumDistance: 10).onEnded { value in
                                if value.translation.height < 0 { center.dismiss() }
                            }
                        )
                        .onTapGesture { center.dismiss() }
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                }
            }
        }
    }
}

struct ToastView: View {
    let toast: ToastCenter.Toast

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: toast.kind.systemImage)
                .foregroundStyle(toast.kind.tint)
                .font(.body.weight(.semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.subheadline.weight(.semibold))
                if let message = toast.message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 480)
        .glassEffect(.regular.tint(toast.kind.tint.opacity(0.15)), in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
        .sensoryFeedback(toast.kind == .error ? .error : .impact(weight: .light), trigger: toast.id)
    }
}

extension View {
    func toastOverlay(_ center: ToastCenter) -> some View {
        modifier(ToastOverlayModifier(center: center))
    }
}
