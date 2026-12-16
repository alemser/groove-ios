import SwiftUI

/// The connected Oceano itself: its audio input from the amplifier, its
/// network, switching to another one, and power. Reached from the device
/// card at the top of Settings, as iOS keeps the rarely used and the
/// destructive one level down.
struct DeviceView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(UpdateCenter.self) private var updates

    @State private var audioInputStatusText: String?
    @State private var showSwitchServer = false
    @State private var showWifiSetup = false
    @State private var pendingPower: PowerAction?
    @State private var isSendingPower = false
    @State private var powerStatus: String?
    @State private var backup = BackupModel()
    /// Nil until the board answers, and on a board whose release has no names:
    /// Rename shows only with it.
    @State private var boardName: BoardName?
    @State private var isAskingName = false
    @State private var nameText = ""
    @State private var isRenaming = false

    var body: some View {
        Form {
            Section {
                InfoRow(label: "Name", value: settings.boardTitle)
                InfoRow(label: "Address", value: settings.baseURL != nil ? "\(settings.host):\(settings.port)" : "Not connected", mono: true)
                if let version = updates.status?.installedLabel {
                    InfoRow(label: "Version", value: version)
                }
                if let boardName {
                    Button {
                        nameText = boardName.chosen
                        isAskingName = true
                    } label: {
                        Label(isRenaming ? "Renaming…" : "Rename Oceano", systemImage: "pencil")
                    }
                    .disabled(isRenaming)
                }
            } footer: {
                if boardName != nil {
                    Text("The name AirPlay, Bluetooth and this app show.")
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
        .task(id: settings.host) { boardName = await BoardNaming(settings: settings).read() }
        .alert("Rename Oceano", isPresented: $isAskingName, presenting: boardName) { current in
            TextField(current.defaultName, text: $nameText)
            Button("Save") { Task { await rename() } }
            Button("Cancel", role: .cancel) {}
        } message: { current in
            Text("AirPlay and Bluetooth restart with the new name, so what they play stops. Leave empty for “\(current.defaultName)”.")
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

    private func rename() async {
        let name = nameText
        // Busy again on the message's Retry.
        await messages.attempt {
            isRenaming = true
            defer { isRenaming = false }
            boardName = try await BoardNaming(settings: settings).rename(name)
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
