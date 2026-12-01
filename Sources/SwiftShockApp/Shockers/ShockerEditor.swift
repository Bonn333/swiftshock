import SwiftShockKit
import SwiftUI

/// What the editor sheet is for.
enum ShockerEditorMode: Identifiable, Hashable {
    case add
    case edit(ShockerID)

    var id: String {
        switch self {
        case .add: "add"
        case .edit(let id): id.wireString
        }
    }
}

/// Add / edit a shocker (`dialog-shocker-add.svelte`, `shockers/[id]/edit`): name, RF ID 1-65535
/// (random default), model (default CaiXianlin) and hub.
struct ShockerEditorSheet: View {
    let mode: ShockerEditorMode

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var rfId = Int.random(in: ShockerEditorSheet.rfRange)
    @State private var shockerModel: ShockerModel = .caiXianlin
    @State private var hub: HubID?
    @State private var original: ShockerDraft?
    @State private var saving = false
    @State private var confirmDelete = false

    /// RF transmit IDs are 16-bit (`ShockerConstants.ts`).
    static let rfRange = 1...65535

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rfValid: Bool { Self.rfRange.contains(rfId) }

    private var draft: ShockerDraft? {
        guard let hub, !trimmedName.isEmpty, rfValid else { return nil }
        return ShockerDraft(name: trimmedName, rfId: rfId, hub: hub, model: shockerModel)
    }

    private var hasChanges: Bool {
        guard let draft else { return false }
        return draft != original
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("My Shocker", text: $name)
                        .textInputAutocapitalization(.words)
                } header: {
                    Text("Name")
                }

                Section {
                    HStack {
                        TextField("12345", value: $rfId, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                            .monospacedDigit()
                        Button {
                            rfId = Int.random(in: Self.rfRange)
                        } label: {
                            Image(systemName: "dice")
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Random RF ID")
                    }
                    if !rfValid {
                        Text("RF ID must be between 1 and 65535.")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }
                } header: {
                    Text("RF ID")
                } footer: {
                    Text("The ID your hub uses to talk to this shocker. Pair the shocker with the same ID.")
                }

                Section("Model") {
                    Picker("Model", selection: $shockerModel) {
                        ForEach(ShockerModel.known, id: \.self) { model in
                            Text(model.displayName).tag(model)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Hub") {
                    Picker("Hub", selection: $hub) {
                        ForEach(model.hubs) { hub in
                            Text(hub.name).tag(Optional(hub.id))
                        }
                    }
                }

                if case .edit = mode {
                    Section {
                        Button("Delete Shocker", systemImage: "trash", role: .destructive) {
                            confirmDelete = true
                        }
                    }
                }
            }
            .navigationTitle(isAdd ? "Add Shocker" : "Edit Shocker")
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
                        Button(isAdd ? "Add" : "Save", systemImage: "checkmark") {
                            Task { await save() }
                        }
                        .disabled(isAdd ? draft == nil : !hasChanges)
                    }
                }
            }
            .modifier(DeleteShockerConfirmation(
                isPresented: $confirmDelete,
                name: original?.name ?? trimmedName,
                shocker: editingID
            ) {
                dismiss()
            })
        }
        .onAppear(perform: populate)
    }

    private var isAdd: Bool { mode == .add }

    private var editingID: ShockerID? {
        if case .edit(let id) = mode { return id }
        return nil
    }

    private func populate() {
        guard original == nil else { return }
        switch mode {
        case .add:
            hub = model.hubs.first?.id
        case .edit(let id):
            for candidate in model.hubs {
                if let shocker = candidate.shockers.first(where: { $0.id == id }) {
                    name = shocker.name
                    rfId = shocker.rfId
                    shockerModel = shocker.model
                    hub = candidate.id
                    original = ShockerDraft(name: shocker.name, rfId: shocker.rfId, hub: candidate.id, model: shocker.model)
                }
            }
        }
    }

    private func save() async {
        guard let draft else { return }
        saving = true
        defer { saving = false }
        do {
            switch mode {
            case .add:
                _ = try await model.api.createShocker(draft)
                toasts.success("Shocker added")
            case .edit(let id):
                try await model.api.editShocker(id, draft)
                toasts.success("Shocker updated")
            }
            await model.refreshHubs()
            dismiss()
        } catch {
            toasts.error(isAdd ? "Couldn't add the shocker" : "Couldn't update the shocker", message: model.describe(error))
        }
    }
}

/// Delete confirmation with the site's wording (`ShockerMenu.svelte`).
struct DeleteShockerConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let name: String
    let shocker: ShockerID?
    var onDeleted: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts

    func body(content: Content) -> some View {
        content.alert("Delete Shocker", isPresented: $isPresented) {
            Button("Delete", role: .destructive) {
                guard let shocker else { return }
                Task {
                    do {
                        try await model.api.deleteShocker(shocker)
                        toasts.success("Shocker \"\(name)\" deleted")
                        await model.refreshHubs()
                        onDeleted()
                    } catch {
                        toasts.error("Couldn't delete the shocker", message: model.describe(error))
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete \"\(name)\"? This action cannot be undone.")
        }
    }
}
