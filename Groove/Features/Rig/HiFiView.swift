import SwiftUI

/// The listening hardware: the stylus, tracked from what plays, and remote
/// control of the amplifier and equipment by infrared. The board itself (its
/// audio input, network and power) is in Settings › Oceano.
struct HiFiView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NavigationState.self) private var navigation
    @Environment(MessageCenter.self) private var messages

    @State private var stylus: StylusState?
    @State private var stylusUnavailable = false
    @State private var styliRegistered: Bool?
    @State private var remote = RemoteControlModel()

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        StylusView()
                    } label: {
                        StylusCard(state: stylus, styliRegistered: styliRegistered, unavailable: stylusUnavailable)
                    }
                } header: {
                    Text("Stylus")
                } footer: {
                    Text("Counted automatically from recognised vinyl plays.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    NavigationLink {
                        RemoteControlView(model: remote)
                    } label: {
                        IconRow(
                            title: "Remote Control",
                            subtitle: remote.statusText,
                            icon: "av.remote",
                            tint: Brand.gold
                        )
                    }
                } footer: {
                    Text("Your amplifier and equipment, by infrared from this app.")
                        .foregroundStyle(Brand.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("Hi-Fi")
            // A stylus notification tap opens Stylus Tracking from outside this tab.
            .navigationDestination(isPresented: $navigation.isStylusPresented) { StylusView() }
            .onAppear {
                Task { await loadStylus() }
                Task { await remote.load() }
            }
        }
        .task { remote.configure(settings, messages: messages) }
    }

    private func loadStylus() async {
        guard settings.isConfigured else { return }
        let service = CatalogService(settings: settings)
        do {
            stylus = try await service.stylusState()
            stylusUnavailable = false
            styliRegistered = (try? await service.stylusInventory()).map { !$0.styli.isEmpty } ?? styliRegistered
        } catch {
            stylusUnavailable = stylus == nil
        }
    }
}

/// The stylus at a glance: the wear ring, the cartridge, the hours left and
/// its condition. With styli registered but none on the turntable, that no
/// stylus is on; before any is set up, an invitation to add one.
private struct StylusCard: View {
    let state: StylusState?
    /// From the inventory; nil on a board without one.
    let styliRegistered: Bool?
    let unavailable: Bool

    var body: some View {
        if let state, let profile = state.profile {
            let m = state.metrics
            HStack(spacing: 16) {
                WearRing(percent: m.wearPercent, color: m.state.color, compact: true)
                    .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.displayName)
                        .font(.headline)
                        .foregroundStyle(Brand.text)
                    Text("\(Format.hours(m.remainingHours, fractionDigits: 0)) left of \(profile.lifetimeHours.formatted()) h")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Brand.muted)
                    Text(m.state.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(m.state.color)
                }
            }
            .padding(.vertical, 8)
        } else if state != nil, styliRegistered == true {
            IconRow(
                title: "No Stylus on the Turntable",
                subtitle: "Records played now count toward no stylus",
                icon: "record.circle",
                tint: Brand.warn
            )
        } else if state != nil {
            IconRow(
                title: "Add Your Cartridge",
                subtitle: "Oceano tracks its wear from what you play",
                icon: "record.circle",
                tint: Brand.teal
            )
        } else {
            IconRow(
                title: "Stylus Tracking",
                subtitle: unavailable ? "Unavailable" : "Loading…",
                icon: "record.circle",
                tint: Brand.teal
            )
        }
    }
}
