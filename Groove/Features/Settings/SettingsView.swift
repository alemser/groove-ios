import SwiftUI

/// How a settings screen is named and drawn wherever it's offered: Settings and Home's setup card.
struct ScreenEntry {
    let title: String
    let icon: String
    let tint: Color

    static let recognitionProviders = ScreenEntry(
        title: "Recognition Providers", icon: "waveform.badge.magnifyingglass", tint: Brand.gold
    )
    static let metadataEnrichers = ScreenEntry(title: "Metadata Enrichers", icon: "text.badge.checkmark", tint: Brand.teal)
}

/// App-level settings, laid out like iOS Settings: the connected Oceano at
/// the top (its own screen holds its audio input, network and power), its
/// software update, then recognition, streaming, Now Playing and support. The hi-fi
/// around it (stylus, remote control) is in the Hi-Fi tab.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(UpdateCenter.self) private var updates

    @State private var streamingStatusText: String?
    @State private var isSharingLogs = false
    @State private var sharedLog: SharedFile?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        DeviceView()
                    } label: {
                        deviceCard
                    }
                }

                if let status = updates.status {
                    Section {
                        NavigationLink {
                            SoftwareUpdateView()
                        } label: {
                            IconRow(
                                title: "Software Update",
                                subtitle: updates.statusLine ?? status.installedLabel,
                                icon: "arrow.down.circle",
                                tint: Brand.teal
                            )
                        }
                        .badge(status.available != nil ? 1 : 0)
                    }
                }

                Section {
                    NavigationLink {
                        RecognitionProvidersScreen()
                    } label: {
                        IconRow(
                            title: ScreenEntry.recognitionProviders.title,
                            subtitle: "ACRCloud, AudD, custom providers, local fingerprints",
                            icon: ScreenEntry.recognitionProviders.icon,
                            tint: ScreenEntry.recognitionProviders.tint
                        )
                    }
                    NavigationLink {
                        EnricherSettingsView()
                    } label: {
                        IconRow(
                            title: ScreenEntry.metadataEnrichers.title,
                            subtitle: "MusicBrainz, Discogs, iTunes",
                            icon: ScreenEntry.metadataEnrichers.icon,
                            tint: ScreenEntry.metadataEnrichers.tint
                        )
                    }
                } header: {
                    Text("Recognition")
                } footer: {
                    Text("What identifies a spinning record, and what fills in a confirmed track's metadata.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    NavigationLink {
                        StreamingView()
                    } label: {
                        IconRow(
                            title: "AirPlay & Bluetooth",
                            subtitle: streamingStatusText ?? "Loading…",
                            icon: "airplayaudio",
                            tint: Brand.ok
                        )
                    }
                } header: {
                    Text("Streaming")
                } footer: {
                    Text("AirPlay and Bluetooth receivers, and where they play out to the amplifier.")
                        .foregroundStyle(Brand.muted)
                }

                nowPlayingSection

                Section {
                    NavigationLink {
                        HealthView()
                    } label: {
                        Label("Stack Health", systemImage: "heart.text.square")
                    }
                    Button {
                        // Busy from the tap, before the task runs: a second tap can't send twice.
                        isSharingLogs = true
                        Task { await shareLogs() }
                    } label: {
                        Label(isSharingLogs ? "Preparing Logs…" : "Share Logs", systemImage: "square.and.arrow.up")
                    }
                    .disabled(!settings.isConfigured || isSharingLogs)
                } header: {
                    Text("Support")
                } footer: {
                    Text("Share Logs sends the last two days of Oceano's logs, for support. Nothing is sent until you choose where.\n\nOceano \(appVersion)")
                        .foregroundStyle(Brand.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("Settings")
        }
        .sheet(item: $sharedLog) { file in
            ShareSheet(file: file)
        }
        .task { await loadStreamingStatus() }
        .onAppear { Task { await updates.refresh() } }
    }

    /// Now Playing as a display, for a phone left in the room as the board's screen.
    private var nowPlayingSection: some View {
        @Bindable var settings = settings
        return Section {
            Toggle(isOn: $settings.nowPlayingDisplay) {
                Label("Full-Screen Display", systemImage: "rectangle.inset.filled")
            }
            if settings.nowPlayingDisplay {
                Toggle(isOn: $settings.nowPlayingKeepScreenOn) {
                    Label("Keep Screen On", systemImage: "sun.max")
                }
            }
        } header: {
            Text("Now Playing")
        } footer: {
            Text(settings.nowPlayingDisplay
                 ? "Now Playing fills the screen like Oceano's display, upright or sideways, and shows the clock when nothing plays. Tap it to close."
                 : "Use this phone as Oceano's display: Now Playing fills the screen, with nothing else on it.")
                .foregroundStyle(Brand.muted)
        }
        .tint(Brand.accent)
    }

    private func loadStreamingStatus() async {
        guard settings.isConfigured else { return }
        do {
            let on = try await CatalogService(settings: settings).streamingExtras().extras.filter(\.enabled)
            streamingStatusText = on.isEmpty ? "Off" : on.map(\.name.title).joined(separator: ", ")
        } catch {
            streamingStatusText = "Unavailable"
        }
    }

    /// "Preparing Logs…" and the share sheet come from inside the attempt, so the
    /// message's Retry shows both as the first try does.
    private func shareLogs() async {
        let service = CatalogService(settings: settings)
        await messages.attempt {
            isSharingLogs = true
            defer { isSharingLogs = false }
            sharedLog = SharedFile(url: try await downloadSupportLog(service))
        }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "v\(v)"
    }

    /// The connected device, styled like ConnectView's discovered-host
    /// cards so "here's what you're connected to" and "here's what else is
    /// available" read as one consistent language.
    private var deviceCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Brand.teal.opacity(0.15)).frame(width: 52, height: 52)
                Image(systemName: "opticaldisc.fill")
                    .font(.title2)
                    .foregroundStyle(Brand.teal)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(settings.deviceName.nonEmpty ?? "Oceano")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Brand.text)
                if settings.baseURL != nil {
                    Text([updates.status?.installedLabel, settings.host].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                } else {
                    Text("Not connected")
                        .font(.caption)
                        .foregroundStyle(Brand.err)
                }
            }
        }
        .padding(.vertical, 6)
    }
}
