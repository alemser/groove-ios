import SwiftUI
import Observation

@MainActor
@Observable
final class AmplifierConfigModel {
    var config: RigAmplifierConfig?
    var profiles: [RigStoredAmplifierProfile] = []
    var activeProfileId: String?
    var phase: Phase = .loading
    var isSaving = false
    /// Whether the amplifier's selected input may inform which medium is
    /// playing. Loaded and saved separately from `config` — see `RigFormatHint`.
    var useAmplifierInputForFormat = true

    enum Phase: Equatable { case loading, loaded, error(String) }

    /// An amplifier is set up. groove-rig reports an empty active profile
    /// until the first one is activated, which is what registers the
    /// amplifier; a new installation has none. Profiles that failed to load
    /// (nil) leave the screen as it was.
    var hasAmplifier: Bool { activeProfileId != "" }

    private var settings: AppSettings?
    private var messages: MessageCenter?

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        if self.settings == nil {
            self.settings = settings
            self.messages = messages
            Task { await load() }
        }
    }

    /// A change to the amplifier setup, then a reload, then `onDone` with what
    /// `action` returned; true when it went through. Retry runs all three.
    @discardableResult
    private func mutate<T>(
        _ action: @escaping @MainActor (CatalogService) async throws -> T,
        onDone: @escaping @MainActor (T) async -> Void = { _ in }
    ) async -> Bool {
        guard let settings, let messages else { return false }
        return await messages.attempt {
            let done = try await action(CatalogService(settings: settings))
            await self.load()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            await onDone(done)
        } != nil
    }

    func load() async {
        guard let settings else { return }
        if config == nil { phase = .loading }
        let service = CatalogService(settings: settings)
        async let cfg = service.rigAmplifierConfig()
        async let profs = service.rigAmplifierProfiles()
        async let hint = service.rigFormatHint()
        do {
            config = try await cfg
        } catch {
            if config == nil {
                phase = .error(error.localizedForDisplay)
            }
            return
        }
        // Profiles and the format hint are supplementary — a failure fetching
        // either shouldn't blank a screen that already has a real config to
        // show.
        if let profResp = try? await profs {
            profiles = profResp.profiles
            activeProfileId = profResp.activeProfileId
        }
        useAmplifierInputForFormat = (try? await hint)?.useAmplifierInput ?? true
        phase = .loaded
    }

    @discardableResult
    func save(_ patch: RigAmplifierConfig, useAmplifierInputForFormat: Bool) async -> Bool {
        guard let settings, let messages else { return false }
        isSaving = true
        defer { isSaving = false }
        return await messages.attempt {
            let service = CatalogService(settings: settings)
            self.config = try await service.rigPatchAmplifier(patch)
            let hint = try await service.rigSetFormatHint(useAmplifierInput: useAmplifierInputForFormat)
            self.useAmplifierInputForFormat = hint.useAmplifierInput
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } != nil
    }

    /// Switches amplifier. Never blocked: groove-rig saves edits into the
    /// active profile as they're made (a built-in's override, or the custom
    /// profile), so switching away and back restores them.
    func activate(profileId: String, onActivated: @escaping @MainActor () async -> Void) async {
        await mutate({ try await $0.rigActivateProfile(id: profileId) }, onDone: { _ in await onActivated() })
    }

    /// "No Amplifier": groove-rig keeps the amplifier's settings, wiring and
    /// learned codes in its profile, so choosing it again restores them.
    func removeAmplifier() async {
        await mutate { try await $0.rigRemoveAmplifier() }
    }

    /// The ids on the board now: another client may have added a profile since
    /// `load`, and saving under its id would replace it. A failed read is
    /// thrown, so nothing is saved without it.
    private func takenIds(_ service: CatalogService) async throws -> [String] {
        try await service.rigAmplifierProfiles().profiles.map(\.id)
    }

    /// Adds the amplifier `build` makes, given the ids taken now, and makes it
    /// the one in use, since inputs and buttons are set up on that one; then
    /// `onAdded`.
    func addAmplifier(
        _ build: @escaping @MainActor ([String]) -> RigProfileCreateRequest,
        onAdded: @escaping @MainActor (RigProfileCreateRequest) async -> Void
    ) async {
        await mutate({ service in
            let request = build(try await self.takenIds(service))
            try await service.rigCreateProfile(request)
            try await service.rigActivateProfile(id: request.id)
            return request
        }, onDone: onAdded)
    }

    /// Copies `source` under a new name, with its learned IR codes and
    /// equipment wiring; then `onCopied`.
    func duplicateProfile(
        _ source: RigStoredAmplifierProfile, name: String,
        onCopied: @escaping @MainActor (RigProfileCreateRequest) async -> Void
    ) async {
        var tried: RigProfileCreateRequest? // Retry saves the same copy, not a second one
        await mutate({ service in
            let taken = try await self.takenIds(service)
            let copy = tried ?? RigProfileCreateRequest(
                id: uniqueSlug(name, fallback: "profile") { taken.contains($0) },
                name: name, config: source.config, copyCodesFrom: source.id
            )
            tried = copy
            try await service.rigCreateProfile(copy)
            return copy
        }, onDone: onCopied)
    }

    func resetProfile(id: String) async {
        await mutate { try await $0.rigResetProfile(id: id) }
    }

    func deleteProfile(id: String, onDeleted: @escaping @MainActor () -> Void) async {
        await mutate({ try await $0.rigDeleteProfile(id: id) }, onDone: { onDeleted() })
    }

    func exportProfile(id: String) async -> RigProfileExportDoc? {
        guard let settings, let messages else { return nil }
        return await messages.attempt { try await CatalogService(settings: settings).rigExportProfile(id: id) }
    }

    @discardableResult
    func importProfile(_ doc: RigProfileExportDoc) async -> Bool {
        await mutate { _ = try await $0.rigImportProfile(doc) }
    }
}
