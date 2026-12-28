import SwiftUI

/// Adds an amplifier Oceano doesn't know, with its inputs, and makes it the
/// one in use.
struct NewAmplifierView: View {
    let model: AmplifierConfigModel
    /// Given the new profile's id, once it is in use.
    let onAdded: @MainActor (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var maker = ""
    @State private var deviceModel = ""
    @State private var inputMode = RigInputMode.direct
    @State private var inputNames = [""]
    @State private var isSaving = false
    /// The id this form saved: trying again after a failure saves the same profile.
    @State private var savedId: String?

    private func request(takenIds: [String]) -> RigProfileCreateRequest? {
        RigProfileCreateRequest(
            maker: maker, model: deviceModel, inputMode: inputMode,
            inputNames: inputNames, takenIds: takenIds.filter { $0 != savedId }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Maker", text: $maker)
                    TextField("Model", text: $deviceModel)
                    InputModePicker(selection: $inputMode)
                } header: {
                    Text("Amplifier")
                } footer: {
                    Text("Direct: its remote has a button for each input. Cycle: it only steps to the next or previous one.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    ForEach(inputNames.indices, id: \.self) { i in
                        TextField("Input \(i + 1)", text: $inputNames[i])
                    }
                    Button {
                        inputNames.append("")
                    } label: {
                        Label("Add Input", systemImage: "plus")
                    }
                } header: {
                    Text("Inputs")
                } footer: {
                    Text("In the order of its selector, as written on the amplifier. Oceano switches to this amplifier once it is added; next, teach its remote.")
                        .foregroundStyle(Brand.muted)
                }
            }
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("New Amplifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }
                        .disabled(isSaving || request(takenIds: []) == nil)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        await model.addAmplifier({ taken in
            let made = request(takenIds: taken)
            savedId = made?.id
            return made
        }, onAdded: onAdded)
    }
}

/// How the amplifier's remote chooses an input.
struct InputModePicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Input Mode", selection: $selection) {
            Text("Cycle").tag(RigInputMode.cycle)
            Text("Direct").tag(RigInputMode.direct)
        }
    }
}
