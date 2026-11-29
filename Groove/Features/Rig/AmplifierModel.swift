import SwiftUI
import Observation

/// Whole seconds from `now` to `until`, rounded up, so a countdown reads 1
/// until it ends; 0 or less once past.
private func secondsUntil(_ until: Date, from now: Date) -> Int {
    Int(until.timeIntervalSince(now).rounded(.up))
}

/// The amplifier's power as the remote shows it; `secondsLeft` is the
/// warm-up still to go, when known.
struct ShownPower: Equatable {
    var state: String
    var secondsLeft: Int?

    /// "Warming Up · 0:12" while the countdown is known, else the state alone.
    var label: String {
        guard let secondsLeft else { return state.idWords }
        return "\(state.idWords) · \(Format.duration(Int64(secondsLeft) * 1000))"
    }

    /// The amp's own reading wins for on vs. standby. A warm-up wins over its
    /// "on": the provider's own countdown (`warmup_s`) when it reports one,
    /// else the rig's `warming_up` while `warming_up_until` is ahead. The rig
    /// leaves `warming_up_until` empty when the provider reports the warm-up
    /// itself, so then a reading that isn't warming up reads as on. Once
    /// `warming_up_until` has passed the snapshot is stale: the amp is warm.
    static func of(status: RigPowerStatus?, reading: RigAmplifierReading?, now: Date) -> ShownPower {
        let own = reading?.powerState
        if own == RigPowerState.warmingUp {
            return ShownPower(state: RigPowerState.warmingUp, secondsLeft: reading?.warmupS.map { Int($0.rounded(.up)) })
        }
        if own != RigPowerState.standby, status?.state == RigPowerState.warmingUp {
            let until = Format.date(status?.warmingUpUntil)
            if until == nil, own == nil { return ShownPower(state: RigPowerState.warmingUp) }
            if let until {
                let left = secondsUntil(until, from: now)
                if left > 0 { return ShownPower(state: RigPowerState.warmingUp, secondsLeft: left) }
            }
        }
        let rig = status.map { $0.state == RigPowerState.warmingUp ? RigPowerState.on : $0.state }
        return ShownPower(state: own ?? rig ?? RigPowerState.unknown)
    }
}

@MainActor
@Observable
final class AmplifierModel {
    var snapshot: RigSnapshot?
    var phase: Phase = .loading
    var isPerformingAction = false

    enum Phase: Equatable { case loading, loaded, error(String) }

    private var settings: AppSettings?
    private var messages: MessageCenter?
    /// Tail of the serial chain of volume steps — see volume(direction:).
    private var volumeChain: Task<Void, Never>?

    var amplifier: RigAmplifierStatus? { snapshot?.amplifier }
    var amplifierTarget: RigTargetStatus? { snapshot?.targets.first { $0.id == rigAmplifierTarget } }
    var visibleInputs: [RigInputStatus] { (amplifier?.inputs ?? []).filter(\.visible) }

    func isLearned(_ action: String) -> Bool {
        amplifierTarget?.actions[action]?.learned ?? false
    }

    /// The amp takes commands through its own device: no IR bridge or codes needed.
    var hasControlEndpoint: Bool { amplifier?.controlEndpoint == true }

    /// The remote shows only with a paired IR bridge and something to
    /// press: a learned (or built-in) amplifier code, or equipment with a
    /// remote. Built-in codes count as learned, so without the bridge check
    /// a new SP103 would show buttons that reach nothing. An amplifier with
    /// a control endpoint, and DeviceLink devices, need no IR bridge.
    func remoteAvailable(with equipment: EquipmentRemoteModel) -> Bool {
        if hasControlEndpoint || equipment.equipment.contains(where: { $0.devicelink != nil }) { return true }
        guard snapshot?.irBridgePaired ?? false else { return false }
        let ampLearned = amplifierTarget?.actions.values.contains { $0.learned } ?? false
        return ampLearned || equipment.equipment.contains { $0.hasRemote }
    }

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        if self.settings == nil {
            self.settings = settings
            self.messages = messages
            Task { await load() }
        }
    }

    func load() async {
        guard let settings else { return }
        if snapshot == nil { phase = .loading }
        do {
            snapshot = try await CatalogService(settings: settings).rigStatus()
            phase = .loaded
        } catch {
            if snapshot == nil {
                phase = .error(error.localizedForDisplay)
            }
        }
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        guard !isPerformingAction else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await work()
        } catch {
            messages?.error(error, retry: { [weak self] in await self?.perform(work) })
            // The tap was confirmed by a haptic before the request went out;
            // a failure is felt the same way.
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    func powerOn() async {
        guard let settings else { return }
        await perform {
            let power = try await CatalogService(settings: settings).rigEnsurePowerOn()
            self.snapshot?.amplifier?.power = power
        }
    }

    func powerOff() async {
        guard let settings else { return }
        await perform {
            let power = try await CatalogService(settings: settings).rigEnsurePowerOff()
            self.snapshot?.amplifier?.power = power
        }
    }

    /// The displayed power state — the rig's estimate, not a reading: it
    /// can't always see whether the amp is on (a silent input reads like
    /// off).
    var isPowerOn: Bool {
        RigPowerState.isOn(amplifier?.power?.state ?? RigPowerState.unknown)
    }

    /// Most amplifier remotes have a single physical power button (one
    /// `power_toggle` IR code), not discrete on/off. With that code the
    /// button presses it straight away, like the amp's own remote: deciding
    /// on vs. off from `isPowerOn` first sent the wrong press whenever the
    /// estimate was wrong, and each press waited on two ~3 s level probes.
    /// Only discrete on/off codes go through ensure_on/ensure_off.
    func togglePower() async {
        guard let settings else { return }
        if hasControlEndpoint || isLearned("power_toggle") {
            await perform {
                self.snapshot = try await CatalogService(settings: settings).rigAction(action: "power_toggle")
            }
        } else if isPowerOn {
            await powerOff()
        } else {
            await powerOn()
        }
    }

    /// Volume is the one control people press in bursts, and perform()'s
    /// one-at-a-time guard DROPPED those taps: press five times while a request
    /// is in flight and only the first is sent, with nothing on screen or in the
    /// hand to say the others went nowhere. That reads as a broken button.
    ///
    /// So volume does not go through perform(). Each press is appended to a
    /// serial chain and sent in order — five presses are five steps, which is
    /// what the amplifier's own remote does. The chain matters: sending them
    /// concurrently would let the rig transmit two IR codes at once.
    func volume(direction: String) async {
        await chained { try await $0.rigAction(action: "volume_\(direction)") }
    }

    /// Steps bass or treble (profiles with tone.mode select_then_volume —
    /// the SP103's Bass/Treble key, then Volume ±). groove-rig sends the
    /// sequence and holds real volume presses until the amp's tone mode
    /// expires. Same serial chain as volume, so tone and volume presses go
    /// out in the order they were tapped.
    func tone(control: String, direction: String) async {
        await chained { try await $0.rigTone(control: control, direction: direction) }
    }

    /// Steps the balance; same chain, because the amp takes one change at a time.
    func balance(direction: String) async {
        await chained { try await $0.rigBalance(direction: direction) }
    }

    /// Loudness or speakers; same chain.
    func setSwitch(control: String, on: Bool) async {
        await chained { try await $0.rigSwitch(control: control, on: on) }
    }

    /// Volume is pressed in bursts, so it doesn't go through `perform`, whose
    /// guard would drop the taps. Each request joins a serial chain.
    private func chained(_ request: @escaping (CatalogService) async throws -> RigSnapshot) async {
        guard let settings else { return }
        let previous = volumeChain
        let task = Task { @MainActor [weak self] in
            _ = await previous?.result
            guard let self else { return }
            do {
                self.snapshot = try await request(CatalogService(settings: settings))
            } catch {
                // No retry: a burst of steps isn't worth replaying one of.
                self.messages?.error(error)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
        volumeChain = task
        await task.value
    }

    /// Bass/treble mode currently active on the amp, and seconds left —
    /// while it lasts, Volume ± is held by groove-rig.
    func activeTone(at now: Date) -> (control: String, seconds: Int)? {
        guard let t = amplifier?.tone, let control = t.active, let date = Format.date(t.activeUntil) else { return nil }
        let left = secondsUntil(date, from: now)
        return left > 0 ? (control, left) : nil
    }

    func nextInput() async {
        guard let settings else { return }
        await perform {
            self.snapshot = try await CatalogService(settings: settings).rigAction(action: "next_input")
        }
    }

    func prevInput() async {
        guard let settings else { return }
        await perform {
            self.snapshot = try await CatalogService(settings: settings).rigAction(action: "prev_input")
        }
    }

    func selectInput(id: String) async {
        guard let settings else { return }
        await perform {
            self.snapshot = try await CatalogService(settings: settings).rigSelectInput(
                inputId: id,
                currentInputId: self.amplifier?.activeInputId
            )
        }
    }

    func resyncInput(id: String) async {
        guard let settings else { return }
        await perform {
            try await CatalogService(settings: settings).rigResyncActiveInput(inputId: id)
            self.snapshot = try await CatalogService(settings: settings).rigStatus()
        }
    }
}
