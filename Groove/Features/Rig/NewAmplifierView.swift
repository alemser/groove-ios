import SwiftUI

/// Adds an amplifier Oceano doesn't know, with its inputs, and makes it the
/// one in use.
struct NewAmplifierView: View {
    let model: AmplifierConfigModel
    /// Given the new profile, once it is in use.
    let onAdded: @MainActor (RigProfileCreateRequest) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var maker = ""
    @State private var deviceModel = ""
    @State private var inputMode = RigInputMode.direct
    @State private var inputNames = [""]
    @State private var isSaving = false
    /// The id this form last sent: trying again saves the same profile, also when the board
    /// saved it and only its answer was lost.
    @State private var sentId: String?

    private var request: (([String]) -> RigProfileCreateRequest)? {
        RigProfileCreateRequest.newAmplifier(
            maker: maker, model: deviceModel, inputMode: inputMode, inputNames: inputNames
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AmplifierModelFields(maker: $maker, model: $deviceModel, inputMode: $inputMode)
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
                        .disabled(isSaving || request == nil)
                }
            }
        }
    }

    private func save() async {
        guard let request else { return }
        isSaving = true
        defer { isSaving = false }
        await model.addAmplifier({ taken in
            let made = request(taken.filter { $0 != sentId })
            sentId = made.id
            return made
        }, onAdded: onAdded)
    }
}

/// What an amplifier is and how its remote chooses an input, for the one in
/// use and a new one.
struct AmplifierModelFields: View {
    @Binding var maker: String
    @Binding var model: String
    @Binding var inputMode: RigInputMode

    var body: some View {
        TextField("Maker", text: $maker)
        TextField("Model", text: $model)
        Picker("Input Mode", selection: $inputMode) {
            Text("Cycle").tag(RigInputMode.cycle)
            Text("Direct").tag(RigInputMode.direct)
        }
    }
}
