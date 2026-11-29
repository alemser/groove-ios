import SwiftUI
import Observation

/// Remote control of the amplifier and equipment by infrared: the switch,
/// the setup steps (an IR bridge first), then the amplifier, its inputs, the
/// equipment, the automations and the bridge. Shared by the Hi-Fi row (its
/// status line) and the Remote Control screen.
@MainActor
@Observable
final class RemoteControlModel {
    /// The switch; nil until loaded.
    var enabled: Bool?
    var snapshot: RigSnapshot?
    /// The amplifier's own config: its inputs, with names and policies.
    var config: RigAmplifierConfig?
    var equipment: [RigEquipmentItem] = []
    var rulesStatusText: String?
    var loadFailed = false
    let deviceLink = DeviceLinkModel()

    private var settings: AppSettings?
    private var messages: MessageCenter?

    var setup: RemoteControlSetup {
        RemoteControlSetup(enabled: enabled ?? false, snapshot: snapshot, deviceLinkAvailable: deviceLink.available)
    }

    var statusText: String {
        if enabled == nil { return loadFailed ? "Unavailable" : "Loading…" }
        return setup.statusText
    }

    var inputs: [RigInputConfig] { config?.inputs ?? [] }

    /// The amplifier is a DeviceLink device: its inputs come from the device,
    /// never added, renamed or removed here.
    var amplifierFromDeviceLink: Bool {
        equipment.amplifier?.devicelink != nil
    }

    /// The equipment plugged into `inputId`, on the active amplifier.
    func equipment(on inputId: String) -> [RigEquipmentItem] {
        equipment.others.filter { ($0.inputIds ?? []).contains(inputId) }
    }

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        guard self.settings == nil else { return }
        self.settings = settings
        self.messages = messages
        deviceLink.configure(settings, messages: messages)
        Task { await load() }
    }

    /// The switch, then — while it's on — the rig's state. Only the switch is
    /// primary: a failed secondary read keeps what was shown.
    func load() async {
        guard let settings, settings.isConfigured else { return }
        let service = CatalogService(settings: settings)
        do {
            enabled = try await service.rigControl().enabled
            loadFailed = false
        } catch {
            loadFailed = enabled == nil
            return
        }
        guard enabled == true else { return }
        async let snap = service.rigStatus()
        async let cfg = service.rigAmplifierConfig()
        async let eq = service.rigEquipment()
        async let rules = service.rigRules()
        async let link: Void = deviceLink.load()
        snapshot = (try? await snap) ?? snapshot
        config = (try? await cfg) ?? config
        equipment = (try? await eq) ?? equipment
        if let items = (try? await rules)?.items {
            rulesStatusText = Self.rulesStatus(items)
        }
        _ = await link
    }

    func setEnabled(_ on: Bool) async {
        guard let settings, let messages else { return }
        let previous = enabled
        enabled = on
        let done = await messages.attempt {
            try await CatalogService(settings: settings).rigSetControl(enabled: on)
            self.enabled = on
            await self.load()
        } != nil
        if !done { enabled = previous }
    }

    /// Changes one input and saves the amplifier's inputs; true when it went
    /// through. The inputs are read fresh first: the server merges by field,
    /// and only `inputs` is sent.
    @discardableResult
    func updateInput(id: String, _ change: @escaping (inout RigInputConfig) -> Void) async -> Bool {
        await saveInputs { inputs in
            guard let i = inputs.firstIndex(where: { $0.id == id }) else { return }
            change(&inputs[i])
        }
    }

    /// Adds an input; groove-rig names its id from the label.
    @discardableResult
    func addInput(label: String) async -> Bool {
        await saveInputs { $0.append(RigInputConfig(id: "", label: label, visible: true, recognitionPolicy: RigRecognitionPolicy.library.rawValue)) }
    }

    @discardableResult
    func removeInput(id: String) async -> Bool {
        await saveInputs { $0.removeAll { $0.id == id } }
    }

    private func saveInputs(_ edit: @escaping (inout [RigInputConfig]) -> Void) async -> Bool {
        guard let settings, let messages else { return false }
        return await messages.attempt {
            let service = CatalogService(settings: settings)
            var inputs = try await service.rigAmplifierConfig().inputs ?? []
            edit(&inputs)
            self.config = try await service.rigPatchAmplifier(RigAmplifierConfig(inputs: inputs))
            self.snapshot = (try? await service.rigStatus()) ?? self.snapshot
        } != nil
    }

    private static func rulesStatus(_ rules: [RigRule]) -> String {
        let on = rules.filter(\.enabled)
        if on.isEmpty { return rules.isEmpty ? "None" : "All off" }
        if on.contains(where: { !$0.available }) { return "\(on.count) on · needs setup" }
        return "\(on.count) on"
    }
}

struct RemoteControlView: View {
    let model: RemoteControlModel

    @State private var addingInput = false
    @State private var newInputLabel = ""

    private var setup: RemoteControlSetup { model.setup }

    var body: some View {
        Form {
            Section {
                Toggle("Remote Control", isOn: Binding(
                    get: { model.enabled ?? false },
                    set: { on in Task { await model.setEnabled(on) } }
                ))
                .disabled(model.enabled == nil)
            } footer: {
                Text("Control your amplifier and equipment by infrared from this app: power, input, volume and your other remotes. Needs an IR bridge (Broadlink RM mini). Off, Oceano still recognises what plays, shows it and streams.")
                    .foregroundStyle(Brand.muted)
            }

            if model.enabled == true, !setup.known {
                Section {
                    Text("The rig's state couldn't be read.").foregroundStyle(Brand.muted)
                }
            }
            if model.enabled == true, setup.known {
                if !setup.isComplete {
                    setupSection
                }
                if setup.isReady {
                    readySections
                }
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle("Remote Control")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Task { await model.load() } }
        .alert("Add Input", isPresented: $addingInput) {
            TextField("Name", text: $newInputLabel)
            Button("Add") {
                let label = newInputLabel.trimmingCharacters(in: .whitespaces)
                Task { await model.addInput(label: label) }
            }
            .disabled(newInputLabel.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Setup

    private var setupSection: some View {
        Section {
            stepRow(.bridge, number: 1, title: "Pair the IR Bridge", subtitle: "The device that sends your remotes' signals") {
                IRBridgeView()
            }
            stepRow(.amplifier, number: 2, title: "Choose Your Amplifier", subtitle: "Its model, with its inputs") {
                AmplifierView()
            }
            stepRow(.teach, number: 3, title: "Teach Its Remote", subtitle: "\(setup.learnedButtons) of \(setup.totalButtons) buttons") {
                AmplifierView()
            }
        } header: {
            Text("Set Up")
        } footer: {
            if !setup.isReady {
                Text("Oceano works with the Broadlink RM mini. Connect it to your Wi-Fi with its own app, then pair it here; your amplifier and equipment come next.")
                    .foregroundStyle(Brand.muted)
            }
        }
    }

    private func stepRow<Destination: View>(
        _ step: RemoteControlSetup.Step,
        number: Int,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        let state = setup.state(of: step)
        return NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: stepIcon(state, number: number))
                    .font(.title3)
                    .foregroundStyle(state == .locked ? Brand.muted : (state == .done ? Brand.ok : Brand.gold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(state == .locked ? Brand.muted : Brand.text)
                    Text(subtitle).font(.caption).foregroundStyle(Brand.muted)
                }
            }
        }
        .disabled(state == .locked)
    }

    private func stepIcon(_ state: RemoteControlSetup.StepState, number: Int) -> String {
        switch state {
        case .done: "checkmark.circle.fill"
        case .current: "\(number).circle.fill"
        case .locked: "lock.circle"
        }
    }

    // MARK: - Once a bridge is paired

    @ViewBuilder
    private var readySections: some View {
        if setup.hasAmplifier {
            Section("Amplifier") {
                NavigationLink {
                    AmplifierView()
                } label: {
                    IconRow(title: amplifierName, subtitle: amplifierSubtitle, icon: "hifispeaker.and.homepod", tint: Brand.teal)
                }
            }

            Section {
                ForEach(model.inputs) { input in
                    NavigationLink {
                        InputDetailView(inputId: input.id, model: model)
                    } label: {
                        inputRow(input)
                    }
                }
                if !model.amplifierFromDeviceLink {
                    Button {
                        newInputLabel = ""
                        addingInput = true
                    } label: {
                        Label("Add Input", systemImage: "plus")
                    }
                }
            } header: {
                Text("Inputs")
            } footer: {
                Text("What each source is called, whether it shows in the remote, and what Oceano does with what plays on it.")
                    .foregroundStyle(Brand.muted)
            }
        }

        Section {
            NavigationLink {
                EquipmentListView()
            } label: {
                IconRow(title: "Equipment", subtitle: equipmentSubtitle, icon: "opticaldisc", tint: Brand.teal)
            }
            NavigationLink {
                RulesView()
            } label: {
                IconRow(title: "Automations", subtitle: model.rulesStatusText ?? "Loading…", icon: "wand.and.stars", tint: Brand.gold)
            }
            NavigationLink {
                IRBridgeView()
            } label: {
                IconRow(title: "IR Bridge", subtitle: setup.bridgePaired ? "Paired" : "Not paired", icon: "dot.radiowaves.left.and.right", tint: Brand.gold)
            }
        }

        DeviceLinkSections(model: model.deviceLink)
    }

    private var amplifierName: String {
        let amp = model.snapshot?.amplifier
        return [amp?.maker, amp?.model].compactMap { $0?.nonEmpty }.joined(separator: " ").nonEmpty ?? "Amplifier"
    }

    private var amplifierSubtitle: String {
        let power = (model.snapshot?.amplifier?.power?.state ?? RigPowerState.unknown).idWords
        let (learned, total) = (setup.learnedButtons, setup.totalButtons)
        return setup.amplifierNeedsNoTeaching ? power : "\(power) · \(learned)/\(total) buttons"
    }

    private var equipmentSubtitle: String {
        let count = model.equipment.others.count
        return count == 0 ? "None yet" : "\(count) device\(count == 1 ? "" : "s")"
    }

    private func inputRow(_ input: RigInputConfig) -> some View {
        let wired = model.equipment(on: input.id).map(\.label)
        let policy = input.policy.title
        let parts = (input.visible ? [] : ["Hidden"]) + wired + [policy]
        return IconRow(
            title: input.label,
            subtitle: parts.joined(separator: " · "),
            icon: input.visible ? "arrow.right.circle" : "eye.slash",
            tint: input.visible ? Brand.teal : Brand.muted
        )
    }
}

/// One amplifier input: its name, whether the remote shows it, what is
/// plugged into it, and what Oceano does with what plays on it. Each change
/// is saved as it's made, the way iOS Settings does.
struct InputDetailView: View {
    let inputId: String
    let model: RemoteControlModel

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmRemove = false

    private var input: RigInputConfig? { model.inputs.first { $0.id == inputId } }

    var body: some View {
        Form {
            if let input {
                Section {
                    TextField("Name", text: $name)
                        .disabled(model.amplifierFromDeviceLink)
                        .onSubmit { Task { await saveName() } }
                    Toggle("Show in Remote", isOn: Binding(
                        get: { input.visible },
                        set: { on in Task { await model.updateInput(id: inputId) { $0.visible = on } } }
                    ))
                } footer: {
                    Text(model.amplifierFromDeviceLink
                        ? "Named on the amplifier itself. A hidden input stays out of the remote; Oceano still listens to it."
                        : "A hidden input stays out of the remote; Oceano still listens to it.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    let wired = model.equipment(on: inputId)
                    if wired.isEmpty {
                        Text("Nothing connected").foregroundStyle(Brand.muted)
                    }
                    ForEach(wired) { item in
                        IconRow(title: item.label, subtitle: item.physicalFormat == "unspecified" ? item.role.idWords : item.physicalFormat.capitalized, icon: item.icon, tint: Brand.teal)
                    }
                } header: {
                    Text("Connected")
                } footer: {
                    Text("Which input each piece of equipment is plugged into is set in Equipment. It tells Oceano a record from a disc.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    Picker("What Oceano Does", selection: Binding(
                        get: { input.policy },
                        set: { policy in Task { await model.updateInput(id: inputId) { $0 = $0.choosing(policy) } } }
                    )) {
                        ForEach(RigRecognitionPolicy.allCases) { policy in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(policy.title).foregroundStyle(Brand.text)
                                Text(policy.detail).font(.caption).foregroundStyle(Brand.muted)
                            }
                            .tag(policy)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("What Oceano Does")
                } footer: {
                    Text("Applies while the amplifier is on this input, as Oceano last switched it. Your amplifier doesn't tell Oceano when its selector is turned by hand: if you change the input on the amplifier, tell Oceano with Resync with physical input in the remote, or a record may not be recognised. With Use Input to Detect Format off (Amplifier › Configuration), Oceano saves everything.")
                        .foregroundStyle(Brand.muted)
                }

                if !model.amplifierFromDeviceLink {
                    Section {
                        Button("Remove Input", role: .destructive) { confirmRemove = true }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle(input?.label ?? "Input")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = input?.label ?? "" }
        .onDisappear { Task { await saveName() } }
        .confirmationDialog("Remove \(input?.label ?? "this input")?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Input", role: .destructive) {
                Task { if await model.removeInput(id: inputId) { dismiss() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The equipment plugged into it stays in Equipment.")
        }
    }

    private func saveName() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != input?.label, !model.amplifierFromDeviceLink else { return }
        await model.updateInput(id: inputId) { $0.label = trimmed }
    }
}

/// The equipment around the amplifier, on its own screen.
struct EquipmentListView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @State private var model = EquipmentRemoteModel()

    var body: some View {
        AmplifierEquipmentTab(model: model)
            .navigationTitle("Equipment")
            .navigationBarTitleDisplayMode(.inline)
            .grooveScreenBackground()
            .task { model.configure(settings, messages: messages) }
    }
}
