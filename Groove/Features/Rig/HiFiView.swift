import SwiftUI

/// The listening hardware: the stylus, tracked from what plays, and remote
/// control of the amplifier and equipment by infrared. The board itself (its
/// audio input, network and power) is in Settings › Oceano.
struct HiFiView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NavigationState.self) private var navigation
    @Environment(MessageCenter.self) private var messages

    @State private var stylus: StylusSummary?
    @State private var stylusUnavailable = false
    @State private var remote = RemoteControlModel()

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack {
            Form {
                Section {
                    if let stylus, !stylus.mounted.isEmpty {
                        ForEach(stylus.mounted) { entry in
                            NavigationLink { StylusView() } label: {
                                StylusCard(entry: entry, turntable: stylus.turntableLine(entry))
                            }
                        }
                    } else {
                        NavigationLink { StylusView() } label: {
                            StylusNoCardRow(summary: stylus, unavailable: stylusUnavailable)
                        }
                    }
                } header: {
                    Text("Stylus")
                } footer: {
                    Text(StylusText.countedFrom)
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
            // A stylus notification tap opens Stylus from outside this tab.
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
        do {
            stylus = try await CatalogService(settings: settings).stylusSummary()
            stylusUnavailable = false
        } catch {
            stylusUnavailable = stylus == nil
        }
    }
}

/// A stylus at a glance: the life left ring, which turntable it is on (nil:
/// it is the only one on), the stylus, its life left and its condition.
private struct StylusCard: View {
    let entry: StylusEntry
    let turntable: String?

    var body: some View {
        let m = entry.metrics
        HStack(spacing: 16) {
            LifeLeftRing(metrics: m, compact: true)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                if let turntable {
                    Text(turntable)
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
                Text(entry.profile.displayName)
                    .font(.headline)
                    .foregroundStyle(Brand.text)
                Text("\(Format.hours(m.remainingHours, fractionDigits: 0)) left of \(entry.profile.lifetimeHours.formatted()) h")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Brand.muted)
                Text(m.state.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(m.state.color)
            }
        }
        .padding(.vertical, 8)
    }
}

/// With no stylus on: that none is, with styli registered; before any is set
/// up, an invitation to add one.
private struct StylusNoCardRow: View {
    let summary: StylusSummary?
    let unavailable: Bool

    var body: some View {
        if summary?.noneOn == true {
            StylusNoneOnRow()
        } else if summary != nil {
            IconRow(
                title: "Add a stylus",
                subtitle: "Oceano tracks its wear from what you play",
                icon: "record.circle",
                tint: Brand.teal
            )
        } else {
            IconRow(
                title: "Stylus",
                subtitle: unavailable ? "Unavailable" : "Loading…",
                icon: "record.circle",
                tint: Brand.teal
            )
        }
    }
}

/// Styli are registered but none is on the turntable: the Hi-Fi card and Home's row.
struct StylusNoneOnRow: View {
    var body: some View {
        IconRow(
            title: StylusText.noneOnTitle,
            subtitle: StylusText.noneOnLine,
            icon: "record.circle",
            tint: Brand.warn
        )
    }
}
