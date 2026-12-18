import SwiftUI

/// The connected Oceano itself: its audio input from the amplifier, its
/// network, switching to another one, and power. Reached from the device
/// card at the top of Settings, as iOS keeps the rarely used and the
/// destructive one level down.
struct DeviceView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(UpdateCenter.self) private var updates
    @Environment(BoardNaming.self) private var naming

    @State private var audioInputStatusText: String?
    @State private var showSwitchServer = false
    @State private var showWifiSetup = false
    @State private var pendingPower: PowerAction?
    @State private var isSendingPower = false
    @State private var powerStatus: String?
    @State private var backup = BackupModel()
    @State private var isAskingName = false
    /// What the open name field names.
    @State private var nameTarget = NameTarget.board
    @State private var nameText = ""

    var body: some View {
        Form {
            Section {
                InfoRow(label: "Name", value: settings.boardTitle)
                InfoRow(label: "Address", value: settings.baseURL != nil ? "\(settings.host):\(settings.port)" : "Not connected", mono: true)
                if let version = updates.status?.installedLabel {
                    InfoRow(label: "Version", value: version)
                }
                if naming.current != nil {
                    Button {
                        askName(.board)
                    } label: {
                        Label(naming.renaming == .board ? "Renaming…" : NameTarget.board.title, systemImage: "pencil")
                    }
                    .disabled(naming.renaming != nil)
                }
            } footer: {
                if naming.current != nil {
                    Text("The name this app shows, and AirPlay and Bluetooth too unless they have their own.")
                        .foregroundStyle(Brand.muted)
                }
            }

            if let current = naming.current, !naming.receivers.isEmpty {
                Section {
                    ForEach(naming.receivers, id: \.self) { receiver in
                        let target = NameTarget.receiver(receiver)
                        Button {
                            askName(target)
                        } label: {
                            LabeledContent {
                                Text(naming.renaming == target ? "Renaming…" : current.receiver(receiver)?.name ?? "")
                            } label: {
                                Text(target.title).foregroundStyle(Brand.text)
                            }
                        }
                        .disabled(naming.renaming != nil)
                    }
                } footer: {
                    Text("What phones list them under. Each follows your Oceano's name until you give it its own.")
                        .foregroundStyle(Brand.muted)
                }
            }

            Section {
                NavigationLink {
                    AudioInputView()
                } label: {
                    IconRow(title: "Audio Input", subtitle: audioInputStatusText ?? "Loading…", icon: "waveform", tint: Brand.teal)
                }
            } footer: {
                Text("How Oceano hears your amplifier: REC OUT or a line out, and its level.")
                    .foregroundStyle(Brand.muted)
            }

            BackupSection(model: backup)

            Section("Network") {
                Button {
                    showWifiSetup = true
                } label: {
                    Label("Change Wi-Fi Network", systemImage: "wifi")
                }
                .disabled(!settings.isConfigured)
                Button {
                    showSwitchServer = true
                } label: {
                    Label("Switch to Another Oceano", systemImage: "arrow.left.arrow.right")
                }
            }

            Section {
                Button {
                    pendingPower = .restart
                } label: {
                    Label("Restart Oceano", systemImage: "arrow.clockwise")
                }
                Button(role: .destructive) {
                    pendingPower = .shutDown
                } label: {
                    Label("Shut Down Oceano", systemImage: "power")
                }
            } header: {
                Text("Power")
            } footer: {
                if let powerStatus {
                    Text(powerStatus).foregroundStyle(Brand.muted)
                } else {
                    Text("After a shut down, Oceano stays off until its power is unplugged and plugged back in.")
                        .foregroundStyle(Brand.muted)
                }
            }
            .disabled(settings.baseURL == nil || isSendingPower)

            Section {
                Button(role: .destructive) {
                    settings.host = ""
                } label: {
                    Label("Disconnect", systemImage: "wifi.slash")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle(settings.boardTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAudioInputStatus() }
        .task(id: settings.host) {
            await naming.refresh()
            await naming.refreshReceivers()
        }
        .alert(nameTarget.title, isPresented: $isAskingName, presenting: naming.current) { current in
            TextField(current.fallback(nameTarget), text: $nameText)
            Button("Save") {
                let (target, name) = (nameTarget, nameText)
                Task { await naming.rename(target, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { current in
            Text("\(nameTarget.restartNotice) Leave empty for “\(current.fallback(nameTarget))”.")
        }
        .task {
            backup.configure(settings, messages: messages)
            await backup.load()
        }
        // A restore replaced the board's data: its last backup is the restored one's.
        .onChange(of: updates.isRestoring) { _, restoring in
            if !restoring { Task { await backup.load() } }
        }
        .confirmationDialog(
            pendingPower?.title ?? "",
            isPresented: Binding(
                get: { pendingPower != nil },
                set: { if !$0 { pendingPower = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingPower
        ) { action in
            Button(action.verb, role: .destructive) {
                Task { await sendPower(action) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
        .sheet(isPresented: $showSwitchServer) {
            NavigationStack {
                ConnectView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showSwitchServer = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showWifiSetup) {
            // Over the home network: the board opens its setup network,
            // which lets it take a new one.
            WifiSetupView(homeHost: settings.host)
        }
    }

    private func askName(_ target: NameTarget) {
        nameTarget = target
        nameText = naming.draft(target)
        isAskingName = true
    }

    /// On a variable line out the band is the headline — a persistently low
    /// level should be visible here without opening the screen.
    private func loadAudioInputStatus() async {
        guard settings.isConfigured else { return }
        do {
            let level = try await CatalogService(settings: settings).rigCaptureLevel()
            switch level.inputLevel {
            case .fixed:
                audioInputStatusText = "Fixed level (REC OUT)"
            case .variable:
                // The meter also reads silence; only a band measured over
                // music says anything about the calibration.
                let band = level.programme.band
                audioInputStatusText = band == .unknown || !level.isPlaying
                    ? "Variable line out"
                    : "Variable line out · Level \(band.title.lowercased())"
            }
        } catch {
            audioInputStatusText = "Unavailable"
        }
    }

    private func sendPower(_ action: PowerAction) async {
        isSendingPower = true
        defer { isSendingPower = false }
        powerStatus = nil
        let service = CatalogService(settings: settings)
        // The status is set inside the attempt, so a Retry that goes through shows it too.
        await messages.attempt {
            switch action {
            case .restart: try await service.rebootDevice()
            case .shutDown: try await service.powerOffDevice()
            }
            powerStatus = action.sentStatus
        }
    }
}

/// Settings › Software Update: the board's updates, on their own screen.
struct SoftwareUpdateView: View {
    @Environment(UpdateCenter.self) private var updates

    var body: some View {
        Form { UpdatesSection() }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("Software Update")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { Task { await updates.refresh() } }
    }
}

/// The copy each name needs. Android has the same.
private extension NameTarget {
    var title: String {
        switch self {
        case .board: "Rename Oceano"
        case let .receiver(receiver): "\(receiver.title) Name"
        }
    }

    var restartNotice: String {
        switch self {
        case .board: "AirPlay and Bluetooth restart with the new name, unless they have their own, so what they play stops."
        case let .receiver(receiver): "\(receiver.title) restarts with the new name, so what it plays stops."
        }
    }
}

/// The two device power actions, with the copy each one needs.
private enum PowerAction: Identifiable {
    case restart, shutDown

    var id: Self { self }

    var title: String {
        switch self {
        case .restart: "Restart Oceano?"
        case .shutDown: "Shut down Oceano?"
        }
    }

    var verb: String {
        switch self {
        case .restart: "Restart"
        case .shutDown: "Shut Down"
        }
    }

    var message: String {
        switch self {
        case .restart: "Recognition and the display stop for about a minute while Oceano starts again."
        case .shutDown: "Oceano stays off until its power is unplugged and plugged back in."
        }
    }

    var sentStatus: String {
        switch self {
        case .restart: "Restarting. Oceano will be back in about a minute."
        case .shutDown: "Shutting down. Wait for the display to go dark before unplugging."
        }
    }
}
