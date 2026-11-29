import SwiftUI
import Observation

/// The IR bridge: what it is, whether it's paired, and pairing it — found
/// by a network search, or by its address as a fallback. Never named by
/// brand.
struct IRBridgeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @State private var model = IRBridgeModel()
    @State private var manualHost = ""

    var body: some View {
        Form {
            Section {
                Text("An IR bridge is a small Wi-Fi device that sends your remotes' infrared signals. With one, Oceano can switch your amplifier on, change its input and control your other equipment. Place it where it can see them, connect it to your Wi-Fi with its own app, then pair it here.")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
            }

            if let bridge = model.bridge {
                Section("Status") {
                    InfoRow(label: "Bridge", value: statusText(bridge))
                }

                if bridge.capabilities?.discover == true {
                    Section {
                        Button {
                            Task { await model.search() }
                        } label: {
                            HStack {
                                Text(model.isSearching ? "Searching…" : (bridge.paired ? "Search Again" : "Search for Bridges"))
                                if model.isSearching {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(model.isSearching || model.pairingHost != nil)
                        ForEach(model.found) { found in
                            foundRow(found, bridge: bridge)
                        }
                    } footer: {
                        if let note = model.searchNote {
                            Text(note).foregroundStyle(Brand.muted)
                        }
                    }
                }

                if bridge.capabilities?.pair == true {
                    Section {
                        TextField("IP address", text: $manualHost)
                            .keyboardType(.decimalPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(model.pairingHost == manualHost.trimmingCharacters(in: .whitespaces) ? "Pairing…" : "Pair") {
                            Task { await model.pair(host: manualHost.trimmingCharacters(in: .whitespaces)) }
                        }
                        .disabled(manualHost.trimmingCharacters(in: .whitespaces).isEmpty || model.pairingHost != nil)
                    } header: {
                        Text("Pair by Address")
                    } footer: {
                        Text("If the search doesn't find it, its address is shown in its own app.")
                            .foregroundStyle(Brand.muted)
                    }
                }
            } else if model.isLoading {
                Section { ProgressView() }
            } else if let error = model.loadError {
                Section { ErrorStateView(message: error) { Task { await model.load() } } }
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle("IR Bridge")
        .navigationBarTitleDisplayMode(.inline)
        .task { model.configure(settings, messages: messages) }
    }

    private func statusText(_ bridge: RigBackend) -> String {
        guard bridge.paired else { return "Not paired" }
        let host = bridge.host?.nonEmpty.map { " · \($0)" } ?? ""
        return (bridge.healthy ? "Paired" : "Paired, not reachable") + host
    }

    @ViewBuilder
    private func foundRow(_ found: RigDiscoveredBridge, bridge: RigBackend) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(found.name?.nonEmpty ?? found.model?.nonEmpty ?? "IR bridge")
                    .foregroundStyle(Brand.text)
                Text([found.name?.nonEmpty != nil ? found.model?.nonEmpty : nil, found.host].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }
            Spacer()
            if bridge.paired, bridge.host == found.host {
                Text("Paired").font(.caption).foregroundStyle(Brand.ok)
            } else if found.locked {
                Text("Locked — unlock it in its app").font(.caption).foregroundStyle(Brand.warn)
            } else {
                Button(model.pairingHost == found.host ? "Pairing…" : "Pair") {
                    Task { await model.pair(host: found.host) }
                }
                .buttonStyle(.bordered)
                .disabled(model.pairingHost != nil)
            }
        }
    }
}

@MainActor
@Observable
final class IRBridgeModel {
    /// The installation's one bridge (groove-rig never adds or removes one).
    var bridge: RigBackend?
    var found: [RigDiscoveredBridge] = []
    var isLoading = true
    var isSearching = false
    /// What the last search came to, when it has something to say.
    var searchNote: String?
    /// The host a pairing is running for.
    var pairingHost: String?
    /// The bridge itself didn't load: the screen's primary fetch.
    var loadError: String?

    private var settings: AppSettings?
    private var messages: MessageCenter?

    /// How long pairing may take before the screen gives up waiting.
    /// Chosen: a pair session is one hello + auth exchange (~0.2 s on
    /// oceano, measured for groove-rig's bridge script) plus starting the
    /// bridge process, so 20 s only bounds a lost session.
    private static let pairWait: Duration = .seconds(20)
    /// Between session polls — the same cadence as LearnSessionModel.
    private static let pollInterval: Duration = .milliseconds(500)

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        if self.settings == nil {
            self.settings = settings
            self.messages = messages
            Task { await load() }
        }
    }

    func load() async {
        guard let settings else { return }
        do {
            bridge = try await CatalogService(settings: settings).rigBackends().first
            loadError = nil
        } catch {
            if bridge == nil { loadError = error.localizedForDisplay }
        }
        isLoading = false
    }

    func search() async {
        guard let settings, let bridge else { return }
        isSearching = true
        searchNote = nil
        defer { isSearching = false }
        do {
            found = try await CatalogService(settings: settings).rigDiscoverBridges(backendId: bridge.id)
            if found.isEmpty {
                searchNote = "No IR bridge answered. Check that it is powered on and connected to the same Wi-Fi as Oceano, then search again."
            }
        } catch {
            messages?.error(error, retry: { [weak self] in await self?.search() })
        }
    }

    func pair(host: String) async {
        guard let settings, let bridge, !host.isEmpty else { return }
        pairingHost = host
        defer { pairingHost = nil }
        let service = CatalogService(settings: settings)
        do {
            let started = try await service.rigStartPair(backendId: bridge.id, host: host)
            let deadline = ContinuousClock.now + Self.pairWait
            var session = started
            while session.status != "success", session.status != "failed", ContinuousClock.now < deadline {
                try await Task.sleep(for: Self.pollInterval)
                session = try await service.rigSession(id: started.id)
            }
            switch session.status {
            case "success":
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case "failed":
                messages?.error(session.message?.nonEmpty ?? "Pairing failed.")
            default:
                messages?.error("The bridge didn't answer. Check its address and that it's on the same Wi-Fi.")
            }
        } catch {
            messages?.error(error, retry: { [weak self] in await self?.pair(host: host) })
        }
        await load()
    }
}
