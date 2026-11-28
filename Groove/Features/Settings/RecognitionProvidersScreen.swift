import SwiftUI

/// Which audio-recognition providers (ACRCloud, AudD, the local fingerprint
/// index, …) are enabled and in what order — proxied through `groove-catalog`
/// to `groove-identity`'s `/recognition/providers`. Distinct from Rig's
/// "Metadata Enrichers": this is what identifies a spinning record, not what
/// fills in a confirmed track's metadata.
struct RecognitionProvidersScreen: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @State private var model = RecognitionProvidersModel()
    @State private var credentialsTarget: CredentialsTarget?
    @State private var customProviderTarget: CustomProviderTarget?
    @State private var chainMode = "first_success"
    @State private var minConfidence = 0.6

    private struct CredentialsTarget: Identifiable {
        let id: String
    }

    private struct CustomProviderTarget: Identifiable {
        let id: String
        let existing: CustomProviderConfig?
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                LoadingView(label: "Loading providers…")
            case .error(let message):
                ErrorStateView(message: message) { Task { await model.load() } }
            case .loaded:
                content
            }
        }
        .navigationTitle(ScreenEntry.recognitionProviders.title)
        .navigationBarTitleDisplayMode(.inline)
        .grooveScreenBackground()
        .task { model.configure(settings, messages: messages) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    customProviderTarget = CustomProviderTarget(id: "new", existing: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(customProviderCount >= RecognitionProvidersScreen.maxCustomProviders)
                .accessibilityLabel("Add Custom Provider")
            }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .onChange(of: model.state?.chainMode) { _, new in if let new { chainMode = new } }
        .onChange(of: model.state?.minConfidence) { _, new in if let new { minConfidence = new } }
        .sheet(item: $credentialsTarget) { target in
            ProviderCredentialsView(providerID: target.id, model: model)
        }
        .sheet(item: $customProviderTarget) { target in
            CustomProviderFormView(existing: target.existing, model: model)
        }
    }

    /// groove-identity rejects a 4th custom provider (Oceano parity); mirrors
    /// the web studio disabling its "Add custom provider" button at the same
    /// count instead of letting the operator hit the 422.
    static let maxCustomProviders = 3

    private var isOffline: Bool { model.state?.offline ?? false }
    private var customProviderCount: Int { model.state?.customProviders.count ?? 0 }

    private var content: some View {
        List {
            if let line = model.state?.statusLine {
                Section {
                    Label {
                        Text(line).font(.subheadline).foregroundStyle(Brand.text)
                    } icon: {
                        Image(systemName: model.state?.cloudStatus == .on ? "icloud" : "icloud.slash")
                            .foregroundStyle(model.state?.cloudStatus == .on ? Brand.ok : Brand.warn)
                    }
                }
            }

            Section {
                Toggle(
                    "Offline Mode",
                    isOn: Binding(
                        get: { isOffline },
                        set: { newValue in Task { await model.setOffline(newValue) } }
                    )
                )
                .tint(Brand.accent)
            } footer: {
                Text("Never contact ACRCloud, AudD, or any custom provider — only the local fingerprint index runs. A track it doesn't recognize shows up in Library → Needs Association for you to pick a release; once picked, Oceano learns it and recognizes it offline from then on.")
                    .foregroundStyle(Brand.muted)
            }

            if !isOffline {
                Section {
                    Picker("Chain Mode", selection: $chainMode) {
                        Text("First Success").tag("first_success")
                        Text("Best Score").tag("best_score")
                    }
                    .onChange(of: chainMode) { _, new in Task { await model.saveChainSettings(chainMode: new, minConfidence: minConfidence) } }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Minimum Confidence: \(String(format: "%.0f%%", minConfidence * 100))")
                            .foregroundStyle(Brand.text)
                        Slider(value: $minConfidence, in: 0...1, step: 0.05) { editing in
                            if !editing { Task { await model.saveChainSettings(chainMode: chainMode, minConfidence: minConfidence) } }
                        }
                        .tint(Brand.accent)
                    }
                } header: {
                    Text("Chain Settings")
                }

                Section {
                    ForEach(model.state?.chain ?? []) { slot in
                        row(slot)
                    }
                    .onMove { indices, newOffset in
                        guard var ids = model.state?.chain.map(\.id) else { return }
                        ids.move(fromOffsets: indices, toOffset: newOffset)
                        Task { await model.reorder(ids) }
                    }
                } header: {
                    Text("Chain Order")
                } footer: {
                    Text("Tried top to bottom until one identifies the track. Drag to reorder; tap a provider to edit its credentials.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    if let customs = model.state?.customProviders, !customs.isEmpty {
                        ForEach(customs) { cp in
                            Button {
                                customProviderTarget = CustomProviderTarget(id: cp.id, existing: cp)
                            } label: {
                                customProviderRow(cp)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            guard let customs = model.state?.customProviders else { return }
                            for index in offsets {
                                Task { await model.deleteCustomProvider(slug: customs[index].id) }
                            }
                        }
                    } else {
                        Text("No custom providers yet.").font(.footnote).foregroundStyle(Brand.muted)
                    }
                } header: {
                    Text("Custom Providers")
                } footer: {
                    Text(customProviderCount >= Self.maxCustomProviders
                         ? "Maximum of \(Self.maxCustomProviders) custom providers reached — delete one to add another."
                         : "Any HTTP recognition service that returns JSON — tap + to add one.")
                        .foregroundStyle(Brand.muted)
                }
            }

            if let usage = model.usage {
                usageSection(usage)
            }

        }
        .scrollContentBackground(.hidden)
    }

    /// "Local index & warm map" usage panel — the same telemetry as the web
    /// providers page's collapsible KPI section, sourced from
    /// `GET /identity/observability/providers`.
    private func usageSection(_ usage: ProviderUsageRollup) -> some View {
        Section {
            InfoRow(label: "Index probes", value: "\(usage.local.index.hits + usage.local.index.misses + usage.local.index.errors)")
            InfoRow(label: "Index hits", value: "\(usage.local.index.hits)")
            InfoRow(label: "Hit rate", value: String(format: "%.0f%%", usage.local.index.hitRate * 100))
            InfoRow(label: "Hit rate (fingerprinted)", value: String(format: "%.0f%%", usage.local.index.hitRateWhenFingerprint * 100))
            InfoRow(label: "Captures won locally", value: "\(usage.local.index.capturesWonByLocal)")
            InfoRow(label: "Fingerprinted captures", value: "\(usage.local.index.fingerprintedCaptures)")

            ForEach(usage.providers) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.provider.capitalized).foregroundStyle(Brand.text)
                    Text("\(row.calls) calls · \(row.matched) matched · \(row.used) used · \(row.errors) errors · avg \(row.avgLatencyMs)ms")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
            }
        } header: {
            Text("Local Index & Providers Usage")
        } footer: {
            Text("Last \(usage.periodDays) days.").foregroundStyle(Brand.muted)
        }
    }

    private func customProviderRow(_ cp: CustomProviderConfig) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(cp.displayName.nonEmpty ?? cp.id).foregroundStyle(Brand.text)
                Text(cp.endpointUrl).font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
        }
    }

    private func row(_ slot: ProviderSlot) -> some View {
        HStack(spacing: 12) {
            if hasCredentialsForm(slot.id) {
                Button {
                    credentialsTarget = CredentialsTarget(id: slot.id)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slot.label)
                                .foregroundStyle(Brand.text)
                            Text(subtitle(slot))
                                .font(.caption)
                                .foregroundStyle(subtitleColor(slot))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit \(slot.label) credentials")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.label)
                        .foregroundStyle(Brand.text)
                    Text(subtitle(slot))
                        .font(.caption)
                        .foregroundStyle(subtitleColor(slot))
                }
                Spacer()
            }
            Toggle(
                "",
                isOn: Binding(
                    get: { slot.enabled },
                    set: { newValue in Task { await model.setEnabled(id: slot.id, enabled: newValue) } }
                )
            )
            .labelsHidden()
            .tint(Brand.accent)
        }
    }

    /// ACRCloud/AudD always take host/key/secret, even before the operator has
    /// saved anything — `state.builtins` only carries an entry once a provider
    /// has been configured at least once (groove-identity only populates it from
    /// already-persisted providers), so gating on that dict's presence would
    /// make it impossible to ever open the form for a fresh install. Mirrors the
    /// web studio, which hardcodes this same id set client-side.
    private static let builtinProviderIDs: Set<String> = ["acrcloud", "audd"]

    private func hasCredentialsForm(_ id: String) -> Bool {
        Self.builtinProviderIDs.contains(id)
    }

    /// A provider with its credentials says plainly whether it runs, next to
    /// its switch: one that is set up but off is what leaves cloud recognition off.
    private func subtitle(_ slot: ProviderSlot) -> String {
        if slot.configured { return slot.enabled ? "On" : "Off" }
        return hasCredentialsForm(slot.id) ? "Needs credentials" : "Local — no credentials needed"
    }

    private func subtitleColor(_ slot: ProviderSlot) -> Color {
        if slot.configured { return slot.enabled ? Brand.ok : Brand.warn }
        return hasCredentialsForm(slot.id) ? Brand.warn : Brand.muted
    }
}
