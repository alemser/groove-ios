import SwiftUI

/// Landing tab: connection health, a live Now Playing summary, and quick access
/// to what needs attention — the dashboard `groove-ios` didn't have before, in
/// the spirit of `oceano-player-ios`'s Home.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(AttentionCenter.self) private var attention
    @Environment(NavigationState.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.scenePhase) private var scenePhase

    @State private var ampModel = AmplifierModel()
    @State private var equipmentModel = EquipmentRemoteModel()
    @State private var showRemoteSheet = false
    @State private var stylus: StylusSummary?
    @State private var togglingRecognition = false
    @State private var identifyTarget: IdentifyTarget?

    private var remoteAvailable: Bool { ampModel.remoteAvailable(with: equipmentModel) }

    var body: some View {
        NavigationStack {
            List {
                if let error = nowPlaying.errorMessage {
                    connectionIssueSection(error)
                }
                if let checklist = setupChecklist {
                    setupSection(checklist)
                }
                if attention.cloudStatus == .noProvider {
                    cloudOffSection
                }
                nowPlayingSection
                if let next = nowPlaying.nextRecord {
                    nextRecordSection(next)
                }
                sessionSection
                if remoteAvailable {
                    remoteSection
                }
                // Every stylus on, or that none is while styli are registered.
                if let stylus, stylus.noneOn || !stylus.mounted.isEmpty {
                    stylusSection(stylus)
                }
                if attention.count > 0 {
                    attentionSection
                }
                quickLinksSection
            }
            .scrollContentBackground(.hidden)
            .refreshable {
                await reloadRemote()
                await loadStylusState()
            }
            .grooveScreenBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    OceanoWordmark(fontSize: 26, weight: .bold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    recognitionPauseButton
                }
            }
        }
        .task { ampModel.configure(settings, messages: messages) }
        .task { equipmentModel.configure(settings, messages: messages) }
        .task { await loadStylusState() }
        .task { await retryRemoteWhileMissing() }
        // Back from Recognition Providers, the setup card reads the new choice at once.
        .onAppear { Task { await attention.refresh() } }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await reloadRemote() }
        }
        .sheet(isPresented: $showRemoteSheet) {
            RemoteQuickAccessSheet(model: ampModel, equipmentModel: equipmentModel)
        }
        .sheet(item: $identifyTarget) { target in
            ManualIdentifySheet(epoch: target.epoch) { Task { await attention.refresh() } }
        }
    }

    /// The Remote section shows only once the rig's state has loaded. It used
    /// to load once, when Home first appeared, so a failed first fetch (oceano
    /// restarting, the network not up yet) hid the section until the app was
    /// killed. It now reloads on returning to the foreground and on pull to
    /// refresh, and retries while nothing has loaded.
    private func reloadRemote() async {
        async let amp: Void = ampModel.load()
        async let equipment: Void = equipmentModel.load()
        _ = await (amp, equipment)
    }

    private func retryRemoteWhileMissing() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, ampModel.snapshot == nil, equipmentModel.equipment.isEmpty else { return }
            await reloadRemote()
        }
    }

    private func loadStylusState() async {
        guard settings.isConfigured else { return }
        if let summary = try? await CatalogService(settings: settings).stylusSummary() {
            stylus = summary
        }
    }

    // MARK: - Connection

    /// A working connection isn't worth a card — this only appears when
    /// there's actually a problem to act on.
    private func connectionIssueSection(_ error: String) -> some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(Brand.warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connection issue").font(.subheadline).foregroundStyle(Brand.text)
                    Text(error).font(.caption).foregroundStyle(Brand.muted)
                }
            }
        }
    }

    // MARK: - Finish setting up

    /// What's left to set up after connecting; nil once it's done or the optional rest is put off.
    private var setupChecklist: SetupChecklist? {
        guard let checklist = SetupChecklist.of(status: nowPlaying.status, recognitionChosen: attention.cloudStatus?.recognitionChosen),
              checklist.isShown(recognitionPutOff: settings.recognitionSetupPutOff) else { return nil }
        return checklist
    }

    private func setupSection(_ checklist: SetupChecklist) -> some View {
        Section {
            NavigationLink {
                EnricherSettingsView()
            } label: {
                setupStep(
                    .metadataEnrichers,
                    toDo: "Required: finds each record's album, artwork and tracklist",
                    done: checklist.enrichersReady
                )
            }
            NavigationLink {
                RecognitionProvidersScreen()
            } label: {
                setupStep(
                    .recognitionProviders,
                    toDo: "Optional: names records Oceano hasn't learned yet",
                    done: checklist.recognitionChosen
                )
            }
        } header: {
            Text("Finish Setting Up")
        } footer: {
            if checklist.canPutOff {
                HStack {
                    Spacer()
                    Button("Not Now") { settings.recognitionSetupPutOff = true }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                }
            }
        }
    }

    /// One setup step: what it's for while it's to do, a check once done. Either way it opens its screen.
    private func setupStep(_ entry: ScreenEntry, toDo: String, done: Bool) -> some View {
        IconRow(
            title: entry.title,
            subtitle: done ? "Done" : toDo,
            icon: done ? "checkmark.circle.fill" : entry.icon,
            tint: done ? Brand.ok : entry.tint
        )
    }

    // MARK: - Cloud recognition off

    /// Offline Mode is off but no provider names a new record. Not shown in
    /// Offline Mode: the owner chose that and knows.
    private var cloudOffSection: some View {
        Section {
            NavigationLink {
                RecognitionProvidersScreen()
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(Brand.warn)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(CloudStatus.offMessage)
                            .font(.subheadline)
                            .foregroundStyle(Brand.text)
                        Text("Set Up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Brand.accent)
                    }
                }
                .padding(.vertical, 4)
            }
            .accessibilityHint("Opens recognition providers")
        }
    }

    // MARK: - Recognition pause

    /// Discreet top-of-Home quick toggle for "pause recognition, listen
    /// freely / stop the noise on the screen when an album won't match" — the
    /// use case doesn't fit burying this in Settings, unlike Offline Mode.
    private var recognitionPauseButton: some View {
        Button {
            guard !togglingRecognition else { return }
            togglingRecognition = true
            Task {
                await attention.setSuspended(!attention.suspended)
                togglingRecognition = false
            }
        } label: {
            Image(systemName: attention.suspended ? "waveform.slash" : "waveform")
                .foregroundStyle(attention.suspended ? Brand.warn : Brand.muted)
        }
        .disabled(togglingRecognition)
        .accessibilityLabel(attention.suspended ? "Resume recognition" : "Pause recognition")
    }

    // MARK: - Now Playing

    private var nowPlayingSection: some View {
        Section("Now Playing") {
            if let epoch = nowPlaying.unknownRecordEpoch {
                unknownRecordRow(epoch)
            } else {
                summaryRow
            }
        }
    }

    /// The record the owner said goes on next, until it starts or they cancel.
    private func nextRecordSection(_ next: NextRecord) -> some View {
        Section("Up Next") {
            NextRecordRow(nextRecord: next) {
                Task { await messages.attempt { try await nowPlaying.cancelNextRecord(settings: settings) } }
            }
        }
    }

    /// A record nothing named: the row says why and opens the manual identify sheet.
    private func unknownRecordRow(_ epoch: UInt64) -> some View {
        Button {
            identifyTarget = IdentifyTarget(epoch: epoch)
        } label: {
            HStack(spacing: 12) {
                Artwork(raw: nowPlaying.status?.playback.artworkUrl, cornerRadius: 8)
                    .frame(width: 48, height: 48)
                UnknownRecordText(cloudStatus: attention.cloudStatus, titleFont: .headline)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.muted)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the search to say which record is playing")
    }

    private var summaryRow: some View {
        Button {
            navigation.openNowPlaying()
        } label: {
            if let s = nowPlaying.summary {
                HStack(spacing: 12) {
                    Artwork(raw: s.artworkUrl, cornerRadius: 8, isRecognizing: s.isRecognizing)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title)
                            .font(.headline)
                            .foregroundStyle(Brand.text)
                            .lineLimit(1)
                        Text(s.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Brand.muted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                }
            } else {
                Label("Nothing playing", systemImage: "opticaldisc")
                    .foregroundStyle(Brand.muted)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the full Now Playing screen")
    }

    // MARK: - Catalog session

    /// Shown whether the cloud is on or off, as the Studio's nav shows
    /// "Catalog session": a play Oceano could not name waits for the owner in
    /// either mode.
    private var sessionSection: some View {
        Section {
            NavigationLink {
                CatalogSessionView()
            } label: {
                IconRow(
                    title: "Catalog Session",
                    subtitle: "Live view of this listening sitting",
                    icon: "waveform.circle",
                    tint: Brand.teal
                )
            }
            .accessibilityHint("Opens the live catalog session dashboard")
        }
    }

    // MARK: - Remote

    private var remoteSection: some View {
        Section("Remote") {
            Button {
                showRemoteSheet = true
            } label: {
                HStack(spacing: 12) {
                    IconRow(title: "Remote Control", subtitle: "Power, input, volume, and IR devices", icon: "appletvremote.gen4")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the remote control")
        }
    }

    // MARK: - Stylus

    private func stylusSection(_ summary: StylusSummary) -> some View {
        Section("Stylus") {
            ForEach(summary.mounted) { entry in
                NavigationLink { StylusView() } label: {
                    IconRow(
                        title: entry.profile.displayName,
                        subtitle: summary.homeLine(entry),
                        icon: "gauge.with.dots.needle.33percent",
                        tint: Brand.gold,
                        subtitleColor: StylusReminderSettings.isDue(entry.metrics) ? Brand.warn : Brand.muted
                    )
                }
                .accessibilityHint("Opens stylus tracking")
            }
            if summary.noneOn {
                NavigationLink { StylusView() } label: { StylusNoneOnRow() }
                    .accessibilityHint("Opens stylus tracking")
            }
        }
    }

    // MARK: - Attention

    private var attentionSection: some View {
        Section {
            Button {
                navigation.selectedTab = .library
            } label: {
                HStack {
                    Label(
                        "\(attention.count) item\(attention.count == 1 ? "" : "s") need review",
                        systemImage: "checkmark.seal"
                    )
                    .foregroundStyle(Brand.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Quick links

    private var quickLinksSection: some View {
        Section("Quick Links") {
            quickLink(title: "Library", subtitle: "Browse your albums", icon: "square.stack") {
                navigation.selectedTab = .library
            }
            quickLink(title: "Hi-Fi", subtitle: "Stylus and remote control", icon: "hifispeaker.and.homepod") {
                navigation.selectedTab = .hifi
            }
            quickLink(title: "Settings", subtitle: "Catalog server, recognition & enrichers, stack health", icon: "gearshape") {
                navigation.selectedTab = .settings
            }
        }
    }

    private func quickLink(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconRow(title: title, subtitle: subtitle, icon: icon)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.muted)
            }
        }
        .buttonStyle(.plain)
    }
}
