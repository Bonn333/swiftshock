import SwiftShockKit
import SwiftUI

/// Account settings (`settings/account/+page.svelte`): username, email and password changes.
/// Error texts are the server's problem titles (see `OpenShockError` in the Kit).
struct AccountDetailsView: View {
    @Environment(AppModel.self) private var model
    @State private var user: User?
    @State private var loadError: String?
    @State private var sheet: AccountSheet?

    private var current: User? { user ?? model.user }
    private var isOAuthOnly: Bool { current.map { !$0.hasPassword } ?? false }

    var body: some View {
        Form {
            if let current {
                Section {
                    // Standard grouped rows: fixed icon column, title, trailing value, chevron.
                    // Tapping a row opens the matching change sheet.
                    AccountValueRow(title: "Username", systemImage: "person.fill", value: current.name) {
                        sheet = .username
                    }
                    AccountValueRow(title: "Email", systemImage: "envelope.fill",
                                    value: current.email.isEmpty ? "None" : current.email) {
                        sheet = .email
                    }
                    .disabled(isOAuthOnly)
                    AccountValueRow(title: "Password", systemImage: "key.fill",
                                    value: isOAuthOnly ? "Not set" : "••••••••") {
                        sheet = .password
                    }
                    .disabled(isOAuthOnly)
                } footer: {
                    if isOAuthOnly {
                        Text("This account signs in via OAuth and has no password. Email and password changes are not available for OAuth-only accounts.")
                    } else {
                        Text("Tap a row to change it. Email changes apply after you open the verification link.")
                    }
                }
            } else if let loadError {
                Section {
                    Text(loadError).foregroundStyle(.secondary)
                    Button("Retry") { Task { await load() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Account")
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .username:
                ChangeUsernameSheet(currentName: current?.name ?? "") { await load() }
            case .email:
                ChangeEmailSheet(currentEmail: current?.email ?? "")
            case .password:
                ChangePasswordSheet()
            }
        }
    }

    /// Fresh account data for this screen (the Settings header keeps AppModel's copy).
    private func load() async {
        do {
            user = try await model.api.currentUser()
            loadError = nil
        } catch {
            loadError = model.describe(error)
        }
    }
}

/// One Settings-style row: icon in a fixed 28 pt column, title, right-aligned secondary value
/// (truncated in the middle, e.g. long emails) and a chevron. Dimmed when disabled.
struct AccountValueRow: View {
    let title: String
    let systemImage: String
    let value: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(.tint)
                    .frame(width: 28, alignment: .center)
                Text(title)
                    .foregroundStyle(.primary)
                    .layoutPriority(1)
                Spacer(minLength: 12)
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
        .accessibilityHint(isEnabled ? "Opens the change form" : "")
        .accessibilityAddTraits(.isButton)
    }
}

private enum AccountSheet: String, Identifiable {
    case username, email, password
    var id: String { rawValue }
}

// MARK: - Username

/// `dialog-username-change.svelte`: local rules, then a debounced availability check.
struct ChangeUsernameSheet: View {
    let currentName: String
    var onChanged: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var check: UsernameCheck = .idle
    @State private var saving = false
    @State private var serverError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("New Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { Task { await save() } }
                } header: {
                    Text("Enter a new username.")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let message = check.message {
                            Text(message)
                                .foregroundStyle(check.isValid ? Theme.success : (check == .checking ? .secondary : Theme.destructive))
                        }
                        FormErrorText(message: serverError)
                        Text("You can change your username once every 7 days.")
                    }
                }
            }
            .navigationTitle("Change Username")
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
                        Button("Change Username", systemImage: "checkmark") { Task { await save() } }
                            .disabled(!canSubmit)
                    }
                }
            }
            .task(id: username) { await validate() }
        }
        .presentationDetents([.medium, .large])
    }

    private var canSubmit: Bool { check.isValid && username != currentName && !saving }

    private func validate() async {
        serverError = nil
        if let local = UsernameRules.validate(username) {
            check = local
            return
        }
        check = .checking
        // Debounce like the site (250 ms); `.task(id:)` cancels this on the next keystroke.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let result = try await model.api.checkUsername(username)
            guard !Task.isCancelled else { return }
            check = switch result {
            case .available: .available
            case .taken: .invalid("Username is already taken")
            case .invalid(let reason): .invalid(reason ?? "Username invalid")
            case .unknown: .invalid("Unknown username availability")
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            check = .invalid(model.describe(error))
        }
    }

    private func save() async {
        guard canSubmit else { return }
        saving = true
        defer { saving = false }
        do {
            try await model.api.changeUsername(username)
            toasts.success("Username changed successfully")
            await onChanged()
            dismiss()
        } catch {
            serverError = model.describe(error)
        }
    }
}

enum UsernameCheck: Equatable {
    case idle
    case checking
    case available
    case invalid(String)

    var isValid: Bool { self == .available }

    var message: String? {
        switch self {
        case .idle: nil
        case .checking: "Checking username availability..."
        case .available: "Username is available"
        case .invalid(let message): message
        }
    }
}

/// Port of the site's `usernameValidator.ts` (mirrors the server's `UsernameValidator`).
enum UsernameRules {
    /// Same character classes as `ChatsetMatchers.cs` / `UnwantedCharacterRegex`.
    private static let unwanted = try! NSRegularExpression(pattern:
        "[\\x{0000}-\\x{001F}\\x{007F}-\\x{00A0}\\x{02B0}-\\x{036F}\\x{1400}-\\x{17FF}\\x{1AB0}-\\x{1AFF}"
        + "\\x{1DC0}-\\x{1DFF}\\x{2000}-\\x{209F}\\x{20D0}-\\x{21FF}\\x{2300}-\\x{23FF}\\x{2460}-\\x{24FF}"
        + "\\x{25A0}-\\x{27BF}\\x{2900}-\\x{297F}\\x{2B00}-\\x{2BFF}\\x{FE00}-\\x{FE0F}\\x{1F000}-\\x{1F02F}"
        + "\\x{1F0A0}-\\x{10FFFF}\\x{00AD}\\x{180B}-\\x{180F}\\x{3000}]")

    /// `nil` = passes the local rules (ask the server next); `.idle` for an empty field.
    static func validate(_ value: String) -> UsernameCheck? {
        if value.isEmpty { return .idle }
        // The site counts UTF-16 code units (`string.length`).
        let length = value.utf16.count
        if length < 3 { return .invalid("Username is too short") }
        if length > 32 { return .invalid("Username is too long") }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .invalid("Username cannot consist of only whitespaces") }
        if trimmed.utf16.count != length { return .invalid("Username cannot start or end with whitespace") }
        if value.range(of: "\\s{2,}", options: .regularExpression) != nil {
            return .invalid("Username cannot contain consecutive whitespaces")
        }
        let range = NSRange(value.startIndex..., in: value)
        if unwanted.firstMatch(in: value, range: range) != nil {
            return .invalid("Emoji/Zalgo/Weird Unicode characters are not allowed in username")
        }
        if EmailRules.isEmailAddress(value) { return .invalid("Username cannot resemble an email address") }
        return nil
    }
}

enum EmailRules {
    static func isEmailAddress(_ value: String) -> Bool {
        value.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil
    }
}

// MARK: - Email

/// `dialog-email-change.svelte`: the change only applies after the verification link is opened.
struct ChangeEmailSheet: View {
    let currentEmail: String

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var currentPassword = ""
    @State private var saving = false
    @State private var serverError: String?

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespaces) }
    private var canSubmit: Bool {
        EmailRules.isEmailAddress(trimmedEmail) && trimmedEmail != currentEmail && !currentPassword.isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("New Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Current Password", text: $currentPassword)
                        .textContentType(.password)
                } header: {
                    Text("Enter your new email address and confirm with your current password.")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if !trimmedEmail.isEmpty && !EmailRules.isEmailAddress(trimmedEmail) {
                            Text("Invalid email address").foregroundStyle(Theme.destructive)
                        }
                        FormErrorText(message: serverError)
                    }
                }
            }
            .navigationTitle("Change Email")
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
                        Button("Change Email", systemImage: "checkmark") { Task { await save() } }
                            .disabled(!canSubmit)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard canSubmit else { return }
        saving = true
        defer { saving = false }
        let target = trimmedEmail
        do {
            try await model.api.changeEmail(to: target, currentPassword: currentPassword)
            currentPassword = ""
            toasts.success("Verification email sent to \(target). Click the link in that email to apply the change.")
            dismiss()
        } catch {
            serverError = model.describe(error)
        }
    }
}

// MARK: - Password

/// `dialog-password-change.svelte` with the svelte-core password rules.
struct ChangePasswordSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var saving = false
    @State private var serverError: String?

    private var newPasswordProblem: String? { PasswordRules.validate(newPassword) }
    private var mismatch: Bool { !confirmation.isEmpty && confirmation != newPassword }
    private var canSubmit: Bool {
        !currentPassword.isEmpty && !newPassword.isEmpty && newPasswordProblem == nil
            && confirmation == newPassword && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Current Password", text: $currentPassword)
                        .textContentType(.password)
                } header: {
                    Text("Enter your current password and choose a new one.")
                }
                Section {
                    SecureField("New Password", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("Confirm New Password", text: $confirmation)
                        .textContentType(.newPassword)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let newPasswordProblem {
                            Text(newPasswordProblem).foregroundStyle(Theme.destructive)
                        } else if mismatch {
                            Text("Passwords do not match").foregroundStyle(Theme.destructive)
                        } else {
                            Text("At least 12 characters.")
                        }
                        FormErrorText(message: serverError)
                    }
                }
            }
            .navigationTitle("Change Password")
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
                        Button("Change Password", systemImage: "checkmark") { Task { await save() } }
                            .disabled(!canSubmit)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        guard canSubmit else { return }
        saving = true
        defer { saving = false }
        do {
            try await model.api.changePassword(current: currentPassword, new: newPassword)
            currentPassword = ""
            newPassword = ""
            confirmation = ""
            toasts.success("Password has been changed")
            dismiss()
        } catch {
            serverError = model.describe(error)
        }
    }
}

/// `passwordValidator.ts` (svelte-core).
enum PasswordRules {
    static func validate(_ value: String) -> String? {
        if value.isEmpty { return nil }
        let length = value.utf16.count
        if length < 12 { return "Password is too short" }
        if length > 256 { return "Seriously? \(length) characters? That's too much" }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Password cannot consist of only whitespaces" }
        if trimmed.utf16.count != length { return "Password cannot start or end with whitespace" }
        return nil
    }
}
