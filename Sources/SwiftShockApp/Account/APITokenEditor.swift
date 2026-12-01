import SwiftShockKit
import SwiftUI
import UniformTypeIdentifiers

/// What the token sheet is for.
enum TokenEditorMode: Identifiable {
    case create
    case edit(APIToken)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let token): token.id.wireString
        }
    }
}

/// Create (`api-tokens/new/+page.svelte`) or edit (`dialog-token-edit.svelte`) an API token:
/// name, expiry (create only), permissions and shocker control limits (Clamp / Lerp).
struct APITokenEditorSheet: View {
    let mode: TokenEditorMode
    var onSaved: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    @State private var draft: APITokenDraft
    @State private var original: APITokenDraft?
    @State private var expiry: TokenExpiry = .never
    @State private var customExpiry = Date.now.addingTimeInterval(7 * 24 * 3600)
    @State private var saving = false
    @State private var serverError: String?
    @State private var created: CreatedAPIToken?

    /// The server allows 1...64 characters (`ApiHardLimits.ApiKeyNameMaxLength`).
    static let nameMaxLength = 64
    /// The site's slider range for durations (0.3 s – 30 s).
    static let durationRange = 300...30_000

    init(mode: TokenEditorMode, onSaved: @escaping () async -> Void) {
        self.mode = mode
        self.onSaved = onSaved
        switch mode {
        case .create:
            // The site's defaults: Use shockers, full intensity, 0.3–30 s, Clamp.
            _draft = State(initialValue: APITokenDraft(
                name: "", permissions: [.shockersUse],
                shockerControl: TokenControlSettings(
                    paused: false,
                    intensity: TokenLimit(min: 0, max: 100, mode: .clamp),
                    duration: TokenLimit(min: Self.durationRange.lowerBound, max: Self.durationRange.upperBound, mode: .clamp))))
        case .edit(let token):
            let draft = APITokenDraft(editing: token)
            _draft = State(initialValue: draft)
            _original = State(initialValue: draft)
        }
    }

    private var isCreate: Bool { if case .create = mode { true } else { false } }
    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameProblem: String? {
        if trimmedName.isEmpty { return "Name is required" }
        if trimmedName.count > Self.nameMaxLength { return "Name is too long" }
        return nil
    }

    private var expiryDate: Date? {
        switch expiry {
        case .never: nil
        case .custom: customExpiry
        case .days(let days): Date.now.addingTimeInterval(TimeInterval(days) * 24 * 3600)
        }
    }

    private var canSave: Bool {
        guard nameProblem == nil, !saving else { return false }
        if isCreate {
            return expiry != .custom || customExpiry > .now
        }
        return draft != original
    }

    var body: some View {
        NavigationStack {
            Group {
                if let created {
                    TokenSecretView(created: created) { dismiss() }
                } else {
                    form
                }
            }
        }
        .interactiveDismissDisabled(created != nil || saving)
    }

    private var form: some View {
        Form {
            nameSection

            expirySection

            permissionSections
            otherPermissionsSection

            TokenControlEditor(settings: $draft.shockerControl, durationRange: Self.durationRange)

            if let serverError {
                Section { FormErrorText(message: serverError) }
            }
        }
        .navigationTitle(isCreate ? "New API Token" : "Edit API Token")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(saving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    Button(isCreate ? "Generate" : "Save Changes", systemImage: "checkmark") {
                        Task { await save() }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private var nameSection: some View {
        Section {
            TextField("Token name...", text: $draft.name)
                .autocorrectionDisabled()
        } header: {
            Text("Token Name")
        } footer: {
            if !draft.name.isEmpty, let nameProblem {
                Text(nameProblem).foregroundStyle(Theme.destructive)
            }
        }
    }

    @ViewBuilder
    private var expirySection: some View {
        if isCreate {
            Section {
                Picker("Expiration", selection: $expiry) {
                    ForEach(TokenExpiry.options, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                if expiry == .custom {
                    DatePicker("Expires", selection: $customExpiry, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                }
            } footer: {
                if expiry == .custom && customExpiry <= .now {
                    Text("Expire date is required").foregroundStyle(Theme.destructive)
                }
            }
        }
    }

    private var permissionSections: some View {
        ForEach(PermissionGroup.all) { group in
            Section(group.title) {
                ForEach(group.permissions, id: \.self) { permission in
                    Toggle(permission.displayName, isOn: permissionBinding(permission))
                }
            }
        }
    }

    @ViewBuilder
    private var otherPermissionsSection: some View {
        if !draft.preservedPermissionNames.isEmpty {
            Section {
                Text(draft.preservedPermissionNames.joined(separator: ", "))
                    .monospaced()
                    .foregroundStyle(.secondary)
            } header: {
                Text("Other Permissions")
            } footer: {
                Text("This app does not know these permissions yet. Saving keeps them unchanged.")
            }
        }
    }

    private func permissionBinding(_ permission: TokenPermission) -> Binding<Bool> {
        Binding {
            draft.permissions.contains(permission)
        } set: { isOn in
            draft.permissions.removeAll { $0 == permission }
            if isOn {
                // Keep the server's order (wire number) so "unchanged" compares equal.
                draft.permissions.append(permission)
                draft.permissions.sort { ($0.wireNumber ?? .max) < ($1.wireNumber ?? .max) }
            }
        }
    }

    private func save() async {
        guard canSave else { return }
        saving = true
        defer { saving = false }
        serverError = nil
        var body = draft
        body.name = trimmedName
        do {
            switch mode {
            case .create:
                body.validUntil = expiryDate
                created = try await model.api.createAPIToken(body)
                toasts.success("Token created successfully")
                await onSaved()
            case .edit(let token):
                try await model.api.editAPIToken(token.id, body)
                toasts.success("Token edited successfully")
                await onSaved()
                dismiss()
            }
        } catch {
            serverError = model.describe(error)
        }
    }
}

/// The site's `ExpirationPicker.svelte` options.
enum TokenExpiry: Hashable {
    case never
    case custom
    case days(Int)

    static let options: [TokenExpiry] = [.never, .custom, .days(1), .days(7), .days(30), .days(90), .days(180), .days(365)]

    var title: String {
        switch self {
        case .never: "Never"
        case .custom: "Custom"
        case .days(1): "1 Day"
        case .days(let days): "\(days) Days"
        }
    }
}

// MARK: - Shocker control limits

/// `shocker-control-settings.svelte`: paused switch plus intensity and duration ranges with a mode each.
private struct TokenControlEditor: View {
    @Binding var settings: TokenControlSettings
    let durationRange: ClosedRange<Int>

    var body: some View {
        Section {
            Toggle("Paused", isOn: $settings.paused)
        } header: {
            Text("Shocker Control")
        } footer: {
            Text("A paused token may not send shocker control messages.")
        }

        Section {
            RangeEditor(limit: $settings.intensity, range: 0...100, step: 1) { "\($0)%" }
        } header: {
            HStack {
                Text("Intensity range")
                Spacer()
                Text("\(settings.intensity.min)% – \(settings.intensity.max)%")
                    .monospacedDigit()
            }
        } footer: {
            Text(settings.intensity.mode.explanation)
        }

        Section {
            RangeEditor(limit: $settings.duration, range: durationRange, step: 100) { LimitText.seconds($0) }
        } header: {
            HStack {
                Text("Duration range")
                Spacer()
                Text("\(LimitText.seconds(settings.duration.min)) – \(LimitText.seconds(settings.duration.max))")
                    .monospacedDigit()
            }
        } footer: {
            Text(settings.duration.mode.explanation)
        }
    }
}

/// Min / max sliders that keep min ≤ max, plus the Clamp / Lerp picker.
private struct RangeEditor: View {
    @Binding var limit: TokenLimit
    let range: ClosedRange<Int>
    let step: Int
    let format: (Int) -> String

    var body: some View {
        slider("Minimum", value: limit.min) { newValue in
            limit.min = newValue
            if limit.max < newValue { limit.max = newValue }
        }
        slider("Maximum", value: limit.max) { newValue in
            limit.max = newValue
            if limit.min > newValue { limit.min = newValue }
        }
        Picker("Mode", selection: $limit.mode) {
            Text("Clamp").tag(TokenLimitMode.clamp)
            Text("Lerp").tag(TokenLimitMode.lerp)
        }
        .pickerStyle(.segmented)
    }

    private func slider(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: format(value))
                .monospacedDigit()
            Slider(
                value: Binding(
                    get: { Double(min(max(value, range.lowerBound), range.upperBound)) },
                    set: { set(Int(($0 / Double(step)).rounded()) * step) }),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: Double(step)
            )
            .accessibilityLabel(title)
            .accessibilityValue(format(value))
        }
    }
}

private extension TokenLimitMode {
    /// The site's tooltips, verbatim.
    var explanation: String {
        switch self {
        case .lerp:
            "Lerp: the full input range is linearly rescaled so it fits within your allowed min–max range."
        case .clamp, .unknown:
            "Clamp: requests outside the allowed range are capped to the nearest limit (the min or the max)."
        }
    }
}

// MARK: - One-time secret

/// Shown once after creation. The secret lives only in this view's state: it is never logged,
/// toasted or stored; it is masked when the app is not active (app switcher snapshot), and a copy
/// stays on this device only and expires from the clipboard after two minutes.
private struct TokenSecretView: View {
    let created: CreatedAPIToken
    var onDone: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var revealed = false
    @State private var copied = false
    @State private var confirmClose = false

    static let clipboardLifetime: TimeInterval = 120

    var body: some View {
        Form {
            Section {
                Label {
                    Text("Please copy your API Token now, you will not be able to view it again later!")
                        .font(.callout.weight(.semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }

            Section {
                HStack(alignment: .top) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                    Group {
                        if revealed && scenePhase == .active {
                            Text(created.secret)
                                .textSelection(.enabled)
                        } else {
                            Text(String(repeating: "•", count: 32))
                                .accessibilityLabel("Hidden token")
                        }
                    }
                    .font(.body.monospaced())
                    .privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(revealed ? "Hide" : "Show", systemImage: revealed ? "eye.slash" : "eye") {
                        revealed.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                }
                Button {
                    copy()
                } label: {
                    // Explicit icon + text: a Label inside a Form row draws its icon faded in the
                    // row's leading icon column, detached from the centred title.
                    FullWidthButtonLabel(copied ? "Copied" : "Copy Token", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .sensoryFeedback(.success, trigger: copied)
            } header: {
                Text(created.token.name)
            } footer: {
                Text("The copy stays on this device and is cleared from the clipboard after 2 minutes. Anyone with this token can act on your account within its permissions.")
            }
        }
        .navigationTitle("API Token Generated")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") {
                    if copied { onDone() } else { confirmClose = true }
                }
            }
        }
        .alert("Close without copying?", isPresented: $confirmClose) {
            Button("Close", role: .destructive) { onDone() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will not be able to view this token again. You can delete it and generate a new one.")
        }
    }

    private func copy() {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: created.secret]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(Self.clipboardLifetime)])
        copied = true
    }
}
