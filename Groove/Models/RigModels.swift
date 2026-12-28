import Foundation

// MARK: - Rig (wire models for the `/rig/*` proxy → groove-rig's management API)

struct RigInputStatus: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    var visible: Bool
}

/// `RigPowerStatus.state` values this app reacts to; others read as unknown.
enum RigPowerState {
    static let on = "on"
    static let warmingUp = "warming_up"
    static let standby = "standby"
    static let unknown = "unknown"

    static func isOn(_ state: String) -> Bool { state == on || state == warmingUp }
}

struct RigPowerStatus: Decodable {
    var state: String
    var confidence: String
    var method: String?
    var rms: Double?
    var lastProbeAt: String?
    var warmingUpUntil: String?
}

struct RigAmplifierStatus: Decodable {
    var profileId: String?
    var maker: String?
    var model: String?
    var inputMode: RigInputMode?
    var activeInputId: String?
    var activeInputLabel: String?
    var inputs: [RigInputStatus]?
    var power: RigPowerStatus?
    /// The amp takes commands through its own device, so its remote needs no
    /// IR bridge.
    var controlEndpoint: Bool?
    /// Set when the profile has remote tone control.
    var tone: RigToneStatus?
}

/// `GET /rig/observe/amplifier`: what the amplifier's state provider — a
/// device that reads the amp's own state back — last reported (groove-rig `docs/state-provider.md`). `state` is
/// only present while `connected`, so it is never a stale reading.
struct RigAmplifierObservation: Decodable, Equatable {
    var configured: Bool
    var connected: Bool
    var state: RigAmplifierReading?
}

/// Every nil field is unknown to the provider (it hasn't seen it since it
/// started).
struct RigAmplifierReading: Decodable, Equatable {
    var power: RigAmplifierPower?
    var volumeDb: Double?
    var inputId: String?
    var bassDb: Double?
    var trebleDb: Double?
    var balance: RigAmplifierBalance?
    var loudness: Bool?
    var speakers: Bool?
    /// Warm-up seconds left after a power-on the provider saw (the MR 780
    /// bridge reads its display's countdown); nil outside the warm-up.
    var warmupS: Double?

    /// The power as a `RigPowerStatus.state` value: `warming_up` while the
    /// amp is on with warm-up seconds left, the reading groove-rig makes of
    /// the same fields (its `docs/state-provider.md`); nil when unknown.
    var powerState: String? {
        guard let power else { return nil }
        if power == .on, let left = warmupS, left > 0 { return RigPowerState.warmingUp }
        return power.rawValue
    }
}

enum RigAmplifierPower: String, Decodable {
    case on
    case standby
}

/// `db` 0 is centred; otherwise the attenuation of the channel `side`
/// doesn't name. `side` is nil when the provider can't tell.
struct RigAmplifierBalance: Decodable, Equatable {
    var side: Side?
    var db: Double

    enum Side: String, Decodable {
        case left = "L"
        case right = "R"
    }

    /// As the amp's display reads it.
    var displayText: String {
        if db == 0 { return "Centre" }
        let prefix = side.map { "\($0.rawValue) " } ?? ""
        return prefix + String(format: "%.2f dB", db)
    }
}

/// `active`/`activeUntil` are set while the amp is in bass/treble mode
/// (Volume ± adjusts that control; groove-rig holds volume presses).
struct RigToneStatus: Decodable {
    var mode: String
    var active: String?
    var activeUntil: String?
}

/// How this amplifier's remote adjusts bass/treble (profile `tone`).
struct RigToneConfig: Codable, Hashable {
    var mode: String
    var settleMs: Int?
    var timeoutMs: Int?
}

struct RigToneRequest: Encodable {
    var control: String
    var direction: String
}

struct RigBalanceRequest: Encodable {
    var direction: String
}

struct RigSwitchRequest: Encodable {
    var control: String
    var on: Bool
}

struct RigTargetActionStatus: Decodable {
    var learned: Bool
    var learnedAt: String?
    /// Works through the amplifier profile's shipped code (nothing learned
    /// locally). Re-learning replaces it locally.
    var builtin: Bool?
    /// The profile ships a code for this button, even if a local one
    /// overrides it — forgetting the local code falls back to it, and the
    /// button can't be removed.
    var builtinAvailable: Bool?
}

/// Optional where groove-rig can omit/null a field: this decodes inside the
/// one `/status` snapshot every learned flag comes from, so a single
/// unexpected null used to fail the whole decode — and the remote then hid
/// every button as "not learned" (a passive turntable's
/// `"capabilities": null` did exactly that).
struct RigTargetStatus: Decodable, Identifiable {
    var id: String
    var label: String
    var backend: String?
    var capabilities: [String]?
    var actions: [String: RigTargetActionStatus]
    /// A DeviceLink device's state, only while its bridge streams it.
    var state: RigDeviceState?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        backend = try c.decodeIfPresent(String.self, forKey: .backend)
        capabilities = try c.decodeIfPresent([String].self, forKey: .capabilities)
        actions = try c.decodeIfPresent([String: RigTargetActionStatus].self, forKey: .actions) ?? [:]
        state = try c.decodeIfPresent(RigDeviceState.self, forKey: .state)
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, backend, capabilities, actions, state
    }
}


/// An IR bridge, as `/rig/status` (`backends`) and `/rig/backends` report it.
struct RigBackend: Decodable, Identifiable {
    var id: String
    var host: String?
    /// The bridge has a device to talk to.
    var paired: Bool
    var healthy: Bool
    var error: String?
    var capabilities: RigBackendCapabilities?
}

struct RigBackendCapabilities: Decodable {
    var pair: Bool?
    /// False for a bridge that can't be searched for on the network.
    var discover: Bool?
}

struct RigBackendListResponse: Decodable {
    var items: [RigBackend]
}

struct RigSnapshot: Decodable {
    var schemaVersion: Int
    var backends: [RigBackend]?
    var targets: [RigTargetStatus]
    var amplifier: RigAmplifierStatus?

    /// Some IR bridge is paired, so IR control can work at all. A new
    /// installation has none until it's paired (Hi-Fi › Remote Control ›
    /// IR Bridge), the first step of setting up remote control.
    var irBridgePaired: Bool {
        guard let backends else { return true }
        return backends.contains(where: \.paired)
    }

    /// The amplifier's remote buttons and how many of them work: taught,
    /// or shipped with its profile.
    var amplifierButtons: (learned: Int, total: Int) {
        let actions = targets.first { $0.id == rigAmplifierTarget }?.actions.values.map(\.learned) ?? []
        return (actions.filter { $0 }.count, actions.count)
    }
}

/// The "Remote Control" switch (`/rig/control`). A new installation ships it off.
struct RigControl: Codable {
    var enabled: Bool
}

/// `GET /rig/devicelink`: the DeviceLink discovery switch, and whether this
/// board has DeviceLink at all. DeviceLink is not part of the product: a
/// board without it (`available` false) shows nothing of it.
struct RigDeviceLinkSwitch: Decodable {
    var enabled: Bool
    var available: Bool
}

/// Where remote control stands: what the Hi-Fi row says, and which setup
/// steps Remote Control shows. Remote control is infrared, so an IR bridge
/// comes first; a board with DeviceLink can control its devices through
/// their own bridges without one.
struct RemoteControlSetup: Equatable {
    var enabled: Bool
    /// The rig's state was read (`/rig/status`). Unread, nothing below says
    /// anything: the screen shows no step and the row reads "Unavailable",
    /// never a missing bridge.
    var known: Bool
    var bridgePaired: Bool
    var deviceLinkAvailable: Bool
    var hasAmplifier: Bool
    /// The amplifier takes commands through its own device (a control
    /// endpoint, as a DeviceLink amplifier has): nothing to teach.
    var amplifierNeedsNoTeaching: Bool
    var learnedButtons: Int
    var totalButtons: Int

    enum Step: CaseIterable { case bridge, amplifier, teach }
    enum StepState { case done, current, locked }

    init(enabled: Bool, snapshot: RigSnapshot?, deviceLinkAvailable: Bool) {
        self.enabled = enabled
        known = snapshot != nil
        bridgePaired = snapshot?.irBridgePaired ?? false
        self.deviceLinkAvailable = deviceLinkAvailable
        // With the switch on, groove-rig reports an amplifier only once one is set up.
        hasAmplifier = snapshot?.amplifier != nil
        amplifierNeedsNoTeaching = snapshot?.amplifier?.controlEndpoint == true
        let buttons = snapshot?.amplifierButtons ?? (learned: 0, total: 0)
        learnedButtons = buttons.learned
        totalButtons = buttons.total
    }

    /// Something can be controlled: the amplifier, inputs and equipment show.
    var isReady: Bool { bridgePaired || deviceLinkAvailable }

    private func isDone(_ step: Step) -> Bool {
        switch step {
        case .bridge: isReady
        case .amplifier: hasAmplifier
        case .teach: amplifierNeedsNoTeaching || (totalButtons > 0 && learnedButtons == totalButtons)
        }
    }

    /// Done, the one to do now, or waiting for an earlier one.
    func state(of step: Step) -> StepState {
        if isDone(step) { return .done }
        let earlier = Step.allCases.prefix { $0 != step }
        return earlier.allSatisfy(isDone) ? .current : .locked
    }

    var isComplete: Bool { Step.allCases.allSatisfy(isDone) }

    /// One line for the Hi-Fi row.
    var statusText: String {
        guard enabled else { return "Off" }
        guard known else { return "Unavailable" }
        if !isDone(.bridge) { return "Needs an IR bridge" }
        if !isDone(.amplifier) { return "Choose your amplifier" }
        if !isDone(.teach) { return "\(learnedButtons) of \(totalButtons) buttons taught" }
        return "Ready"
    }
}


/// A bridge that answered a network search (`POST /rig/backends/{id}/discover`).
struct RigDiscoveredBridge: Decodable, Identifiable {
    var host: String
    var name: String?
    var model: String?
    var mac: String?
    /// Locked in its maker's app: it must be unlocked there to be paired.
    var locked: Bool
    var id: String { mac?.nonEmpty ?? host }
}

struct RigDiscoverResponse: Decodable {
    var items: [RigDiscoveredBridge]
}

struct RigPairRequest: Encodable {
    var backendId: String
    var host: String
}

struct RigSelectInputRequest: Encodable {
    var inputId: String
    var currentInputId: String?
}

struct RigActiveInputRequest: Encodable {
    var inputId: String
}

// MARK: - Rules (GET/POST /rig/rules, PATCH/DELETE /rig/rules/{id})

/// The event a rule waits for. A struct, not an enum, so a trigger a newer
/// rig adds still decodes here (shown by its raw value).
struct RigRuleTrigger: RawRepresentable, Codable, Hashable {
    var rawValue: String
    /// An AirPlay or Bluetooth session starts.
    static let streamingStarted = RigRuleTrigger(rawValue: "streaming_started")
    /// `afterMins` pass without programme or a streaming session.
    static let inactivity = RigRuleTrigger(rawValue: "inactivity")
}

/// What a rule does when it fires; same decoding reasoning as the trigger.
struct RigRuleAction: RawRepresentable, Codable, Hashable {
    var rawValue: String
    /// Power the amplifier on if it reads off (separate power-on code only),
    /// then select `inputId`.
    static let selectInput = RigRuleAction(rawValue: "select_input")
    /// Send the amplifier's power-off signal (power off, else the toggle).
    static let powerOff = RigRuleAction(rawValue: "power_off")
}

/// A rule's latest firing since groove-rig started.
struct RigRuleRun: Decodable, Hashable {
    var at: String
    /// The streaming session that fired a streaming rule.
    var source: String?
    /// Amplifier power state after the power step.
    var power: String?
    var powerError: String?
    /// The action's failure; nil when it went through.
    var error: String?
}

struct RigRule: Decodable, Identifiable, Hashable {
    var id: String
    var enabled: Bool
    var when: RigRuleTrigger
    var then: RigRuleAction
    var inputId: String?
    var afterMins: Int?
    var inputLabel: String?
    /// The rule can run now (its kind is offered, and the rig can send what
    /// the action needs); `unavailableReason` says why not.
    var available: Bool
    var unavailableReason: String?
    var lastRun: RigRuleRun?
}

/// A kind of rule the rig offers on this setup — inactivity → power off
/// only for an amplifier without its own auto standby.
struct RigRuleKind: Decodable, Hashable {
    var when: RigRuleTrigger
    var then: RigRuleAction
    /// Bounds and default of `afterMins`, for kinds that take one.
    var afterMins: RigAfterMinsRange?
}

struct RigAfterMinsRange: Decodable, Hashable {
    var min: Int
    var max: Int
    var `default`: Int
}

struct RigRuleListResponse: Decodable {
    var items: [RigRule]
    var kinds: [RigRuleKind]
}

struct RigRuleCreateRequest: Encodable {
    var when: RigRuleTrigger
    var then: RigRuleAction
    var inputId: String?
    var afterMins: Int?
}

/// nil fields are left as they are.
struct RigRulePatchRequest: Encodable {
    var enabled: Bool?
    var inputId: String?
    var afterMins: Int?
}

// MARK: - Rig equipment (IR-controlled devices other than the amplifier)

/// The amplifier's target id.
let rigAmplifierTarget = "amplifier"

extension Array where Element == RigEquipmentItem {
    /// The amplifier's own entry among the equipment.
    var amplifier: RigEquipmentItem? { first { $0.id == rigAmplifierTarget } }
    /// Every piece of equipment but the amplifier, which has its own screen.
    var others: [RigEquipmentItem] { filter { $0.id != rigAmplifierTarget } }
}

struct RigEquipmentItem: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    var backend: String?
    var actions: [String]?
    var role: String
    var physicalFormat: String
    var inputIds: [String]?
    var hasRemote: Bool
    /// Resolved display name for every entry in `actions` (custom label →
    /// server vocabulary → title-cased id). Use `label(for:)`.
    var actionLabels: [String: String]?
    /// The equipment template it was created from, if any — drives which
    /// buttons are suggested ("Common on CD player remotes").
    var templateId: String?
    /// The built-in model (GET /rig/equipment/models) whose IR codes this
    /// equipment ships with — its buttons work without being taught.
    var modelId: String?
    /// Wiring per amplifier profile id; `inputIds` is the active one's.
    var inputsByProfile: [String: [String]]?
    /// The DeviceLink device it came from (for the amplifier, the device
    /// whose profile is active). Its buttons are the device's own keys,
    /// sent with nothing to learn and no IR bridge.
    var devicelink: String?

    /// The SF Symbol it's listed with, by its role.
    var icon: String {
        switch role {
        case "physical_media": "opticaldisc"
        case "streaming": "dot.radiowaves.left.and.right"
        default: "appletvremote.gen4"
        }
    }

    func label(for action: String) -> String {
        if rigPowerKeys.contains(action) { return "Power" }
        return actionLabels?[action] ?? action.idWords
    }

    /// The labels of the active amplifier's inputs this is plugged into, in
    /// wiring order. An id `inputs` doesn't have (wiring made on another
    /// amplifier) reads as the id, as `/studio` shows it.
    func wiredInputLabels(_ inputs: [RigInputStatus]) -> [String] {
        (inputIds ?? []).map { id in inputs.first { $0.id == id }?.label ?? id }
    }

    /// What the Remote shows by its card, as groove-rig's `/remote` does:
    /// "Current input" when it is plugged into the input the amplifier is on
    /// now, else the inputs it is plugged into; nil when it isn't wired.
    func wiringHint(_ inputs: [RigInputStatus], currentInputId: String?) -> WiringHint? {
        let labels = wiredInputLabels(inputs)
        if labels.isEmpty { return nil }
        if let current = currentInputId, (inputIds ?? []).contains(current) {
            return WiringHint(text: "Current input", current: true)
        }
        return WiringHint(text: labels.joined(separator: ", "), current: false)
    }
}

/// The text by a piece of equipment's Remote card; `current` when its input is the one on now.
struct WiringHint: Equatable {
    var text: String
    var current: Bool
}

/// The `input_ids` to send for the ticked inputs: in the amplifier's order, only inputs it has.
func wiringToSend(_ ticked: Set<String>, _ inputs: [RigInputStatus]) -> [String] {
    inputs.map(\.id).filter { ticked.contains($0) }
}

struct RigEquipmentListResponse: Decodable {
    var items: [RigEquipmentItem]
}

// MARK: - Button vocabulary, equipment templates (GET /rig/actions, /rig/equipment/templates)

/// A well-known remote button. `icon` is an SF Symbol name.
struct RigActionDef: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    var group: String
    var icon: String?
}

struct RigActionVocabulary: Decodable {
    var groups: [String]
    var items: [RigActionDef]
}

/// A starting point for new equipment: IR can't report which buttons a
/// remote has, so this is the "typical" set plus optional extras.
struct RigEquipmentTemplate: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    var role: String
    var physicalFormat: String
    var hasRemote: Bool
    var actions: [String]
    var optionalActions: [String]
}

struct RigEquipmentTemplateList: Decodable {
    var items: [RigEquipmentTemplate]
}

/// A built-in make/model whose remote's IR codes groove-rig ships, so the
/// equipment works without its remote (GET /rig/equipment/models).
/// `actions` are the buttons it has codes for; `defaultActions` the
/// standard ones registered when equipment is created from it — the rest
/// are offered in Add Button, ready to use without teaching.
struct RigEquipmentModel: Decodable, Identifiable, Hashable {
    var id: String
    var maker: String
    var model: String
    var label: String
    var templateId: String
    var actions: [String]
    var defaultActions: [String]?
}

struct RigEquipmentModelList: Decodable {
    var items: [RigEquipmentModel]
}

struct RigEquipmentActionRequest: Encodable {
    var label: String
}

/// Registers a vocabulary button by id (POST /rig/equipment/{id}/actions),
/// without learning it — for buttons a built-in model ships codes for.
struct RigEquipmentAddActionRequest: Encodable {
    var id: String
}

// MARK: - Remote layout (GET/PUT/DELETE /rig/remote/layout)

/// One placed control. `widget` is power | input_select | volume | action;
/// `key`, `label`, `icon` are server-resolved display hints (read-only).
struct RigLayoutControl: Codable, Identifiable, Hashable {
    var widget: String
    var target: String
    var action: String?
    var span: Int
    var key: String
    var label: String
    var icon: String?
    var id: String { key }
}

struct RigLayoutPanel: Codable, Identifiable, Hashable {
    var id: String
    /// Stored override; "" means "use the target's label".
    var title: String?
    /// What to show: title, else the owning target's label.
    var label: String
    var target: String?
    var controls: [RigLayoutControl]
}

/// The remote's arrangement — the same one the web remote draws. Saving
/// sends it straight back; the server ignores the display-hint fields and
/// reads `hidden` controls by key.
struct RigRemoteLayout: Codable, Hashable {
    var version: Int
    var columns: Int
    var customised: Bool
    var panels: [RigLayoutPanel]
    var hidden: [RigLayoutControl]
}

struct RigEquipmentSaveRequest: Encodable {
    var id: String?
    var label: String?
    var backend: String?
    var actions: [String]?
    var role: String?
    var physicalFormat: String?
    var inputIds: [String]?
    var hasRemote: Bool?
    /// Seeds role/format and the suggested buttons (GET /rig/equipment/templates).
    var templateId: String?
    /// A built-in model: the server pre-registers the buttons it ships
    /// codes for (when `actions` is empty).
    var modelId: String? = nil
}

/// Edits an existing piece of equipment. Distinct from `RigEquipmentSaveRequest`
/// (create): `backend` here can be sent as `""` to explicitly clear it, so it's
/// not `omitempty`-collapsible the same way — omit the property (nil) to leave
/// a field untouched, matching the server's partial-merge semantics.
struct RigEquipmentPatchRequest: Encodable {
    var label: String?
    var backend: String?
    var actions: [String]?
    var role: String?
    var physicalFormat: String?
    var inputIds: [String]?
    var hasRemote: Bool?
    /// Attach a built-in model (adds the buttons it ships codes for), or
    /// `""` to detach it (buttons stay, they just need teaching). nil
    /// leaves it unchanged.
    var modelId: String? = nil
}

// MARK: - Amplifier configuration (editable) and profiles

struct RigCycleConfig: Codable, Hashable {
    var armingSettleMs: Int?
    var stepNextWaitMs: Int?
    var stepPrevWaitMs: Int?
    var selectionActiveWindowMs: Int?
}

/// How the amplifier's remote chooses an input: `input_mode` on the wire,
/// cycle when absent. Not a Swift enum, so a mode added to groove-rig later
/// still reads.
struct RigInputMode: RawRepresentable, Codable, Hashable {
    let rawValue: String

    /// It only steps to the next or previous input.
    static let cycle = RigInputMode(rawValue: "cycle")
    /// It has a button for each input.
    static let direct = RigInputMode(rawValue: "direct")
}

struct RigInputConfig: Codable, Identifiable, Hashable {
    var id: String
    var label: String
    var visible: Bool
    /// The stored value, kept as it is so an input the owner didn't touch goes back
    /// unchanged: "auto" (the default), a value a newer rig adds, or none. Read it as
    /// `policy`; set it with `choosing(_:)`.
    var recognitionPolicy: String?

    var policy: RigRecognitionPolicy { RigRecognitionPolicy(stored: recognitionPolicy) }

    /// This input with `policy` chosen by the owner.
    func choosing(_ policy: RigRecognitionPolicy) -> RigInputConfig {
        var input = self
        input.recognitionPolicy = policy.rawValue
        return input
    }

    /// An input the owner adds: shown in the remote, what plays on it saved.
    static func added(_ label: String, id: String = "") -> RigInputConfig {
        RigInputConfig(id: id, label: label, visible: true, recognitionPolicy: RigRecognitionPolicy.library.rawValue)
    }
}

/// What Oceano does with what plays on an input: groove-rig stores it,
/// groove-identity applies it while the amplifier is on that input. The wire
/// also carries "auto" (the default, and older setups), which groove-identity
/// treats as library, and may carry a value a newer rig adds: both read as
/// `.library` and are written back as stored (`RigInputConfig`).
enum RigRecognitionPolicy: String, CaseIterable, Identifiable, Hashable {
    case library
    case displayOnly = "display_only"
    case off

    init(stored: String?) { self = stored.flatMap(RigRecognitionPolicy.init(rawValue:)) ?? .library }

    var id: Self { self }

    var title: String {
        switch self {
        case .library: "Save to Library"
        case .displayOnly: "Show on Screen Only"
        case .off: "Don't Recognise"
        }
    }

    var detail: String {
        switch self {
        case .library: "Recognised, shown on the screen and kept in your listening history."
        case .displayOnly: "Recognised and shown on the screen; nothing is kept. For radio or a friend's records."
        case .off: "Oceano doesn't try to recognise what plays here."
        }
    }
}

/// The amplifier's own config (maker/model/timing/inputs) — distinct from
/// `RigAmplifierStatus`, which is a live runtime projection missing these
/// config-only fields. Must be fetched fresh before a `PATCH` since the
/// server merges by field-presence: an omitted field is left untouched, but
/// this struct has no way to represent "I never saw this field" once decoded,
/// so always round-trip a freshly-loaded value rather than a stale cached one.
struct RigAmplifierConfig: Codable, Hashable {
    var profileId: String?
    var maker: String?
    var model: String?
    var inputMode: RigInputMode?
    var warmUpSecs: Int?
    var standbyTimeoutMins: Int?
    var cycle: RigCycleConfig?
    var inputs: [RigInputConfig]?
    var tone: RigToneConfig?
    var stateProvider: RigStateProvider?
}

/// A device in a customised amplifier: `url` reports its state, `controlUrl`
/// takes commands.
struct RigStateProvider: Codable, Hashable {
    var url: String
    var controlUrl: String?
}

/// Whether the amplifier's selected input may be read as evidence of which
/// medium is playing, when an album exists in the catalogue on more than one
/// format.
///
/// Deliberately its own endpoint rather than a field on `RigAmplifierConfig`:
/// it belongs to the installation, and activating another amplifier profile
/// replaces that config wholesale, which would silently reset the choice.
struct RigFormatHint: Codable, Hashable {
    var useAmplifierInput: Bool
}

struct RigStoredAmplifierProfile: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var origin: String?
    var config: RigAmplifierConfig
    /// A built-in with this installation's changes applied (`config` is the
    /// effective one). "Reset to Factory Settings" clears it.
    var customised: Bool?
    /// The DeviceLink device it was built from: the device decides its
    /// model and inputs; it is removed with the device.
    var devicelink: String?
}

/// `POST /amplifier/profiles`: a new profile. `copyCodesFrom` is a duplicate's
/// source, whose learned IR codes and equipment wiring it keeps (same
/// amplifier, same cabling); nil for an amplifier added from scratch.
struct RigProfileCreateRequest: Encodable {
    var id: String
    var name: String
    var origin: String = "custom"
    var config: RigAmplifierConfig
    var copyCodesFrom: String?
}

extension RigProfileCreateRequest {
    /// The amplifier its owner typed, to be made under an id not among those
    /// given; nil while the maker, the model or every input is missing, which
    /// groove-rig refuses. Blank input names are left out.
    static func newAmplifier(
        maker: String, model: String, inputMode: RigInputMode, inputNames: [String]
    ) -> (([String]) -> RigProfileCreateRequest)? {
        guard let maker = maker.nonEmpty, let model = model.nonEmpty else { return nil }
        let inputs = inputNames.compactMap(\.nonEmpty).reduce(into: [RigInputConfig]()) { added, label in
            let ids = added.map(\.id)
            added.append(.added(label, id: uniqueSlug(label, fallback: "input") { ids.contains($0) }))
        }
        guard !inputs.isEmpty else { return nil }
        let name = "\(maker) \(model)"
        let config = RigAmplifierConfig(maker: maker, model: model, inputMode: inputMode, inputs: inputs)
        return { takenIds in
            RigProfileCreateRequest(id: uniqueSlug(name, fallback: "profile") { takenIds.contains($0) }, name: name, config: config)
        }
    }
}

struct RigProfileResetRequest: Encodable {
    var profileId: String
}

struct RigAmplifierProfilesResponse: Decodable {
    var activeProfileId: String
    var profiles: [RigStoredAmplifierProfile]
}

struct RigProfileExportDoc: Codable {
    var schemaVersion: String
    var profile: RigStoredAmplifierProfile
}

struct RigProfileActivateRequest: Encodable {
    var profileId: String
}

/// Generic ack shape shared by the profile mutation endpoints (upsert/delete/
/// activate/import) — each returns a small `{"ok": true, ...}` payload with a
/// different mix of extra keys, all optional here.
struct RigOkResponse: Decodable {
    var ok: Bool
    var profileId: String?
    var activeProfileId: String?
    var updated: Bool?
}

// MARK: - Rig sessions (IR learn / pair)

struct RigSessionSummary: Decodable, Identifiable {
    var id: String
    var kind: String
    var status: String
    var backend: String?
    var targetId: String?
    var action: String?
    var message: String?
    var code: String?
    /// Learn only: other buttons on the same target whose learned code is
    /// the same press as this capture — usually the wrong button pressed.
    var duplicateOf: [String]?
}

struct RigLearnRequest: Encodable {
    var backendId: String?
    var targetId: String
    /// nil with `register` + `label` = a custom button, id slugged server-side.
    var action: String?
    var timeoutSecs: Int?
    /// Add the button (with `label`) to the target only once a code is
    /// captured — cancel/timeout leaves nothing behind.
    var register: Bool?
    var label: String?
}

// MARK: - Streaming (AirPlay output device — proxied `/rig/streaming/*` →
// groove-rig → groove-detector's `/audio-outputs*`)

struct RigAudioOutput: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
}

struct RigAudioOutputsResponse: Decodable {
    var selected: String
    var outputs: [RigAudioOutput]
}

struct RigSelectAudioOutputRequest: Encodable {
    var device: String
}

/// A streaming receiver the user turns on (groove-detector's `/extras`).
/// Both are third-party open-source projects, off until the user turns them on.
enum StreamingExtraName: String, Decodable {
    case airplay, bluetooth

    var title: String {
        switch self {
        case .airplay: "AirPlay"
        case .bluetooth: "Bluetooth"
        }
    }
}

struct StreamingExtra: Decodable, Identifiable {
    var name: StreamingExtraName
    var installed: Bool
    var enabled: Bool
    /// Where a running change is moving the switch; nil when idle.
    var pending: Bool?
    /// The last failed change's output; nil after one that worked.
    var error: String?

    var id: StreamingExtraName { name }
}

struct StreamingExtrasResponse: Decodable {
    /// False where the board can't switch extras at all.
    var available: Bool
    var extras: [StreamingExtra]

    var switchedOn: [StreamingExtraName] { extras.filter(\.enabled).map(\.name) }
}

struct SetStreamingExtraRequest: Encodable {
    var enabled: Bool
}

// MARK: - Audio input (capture level calibration — proxied `/rig/capture/*` →
// groove-rig → groove-detector's `/capture/*`)

/// Whether the recognition tap is a fixed-level output (REC OUT / Tape Out)
/// or a line / pre out that follows the amplifier's volume knob.
enum CaptureInputLevel: String, Codable {
    case fixed
    case variable
}

/// The detector's verdict on the recent programme level. Decided server-side
/// so every client agrees; an unrecognised value decodes as `.unknown`.
enum CaptureLevelBand: String, UnknownTolerantDecodable {
    case unknown
    case tooLow = "too_low"
    case low
    case good
    case high
    case clipping
}

struct CaptureLevel: Decodable {
    var inputLevel: CaptureInputLevel
    var gate: String
    /// Absent when the detector has no ALSA capture device.
    var gain: CaptureGain?
    var programme: ProgrammeLevel

    var isPlaying: Bool { gate == "programme" }
}

struct CaptureGain: Decodable, Equatable {
    var pct: Int
    var step: Int
    var maxStep: Int
    /// Absent on cards that don't report dB.
    var db: Double?
    /// dB one step adds; absent without a dB range (no preview then).
    var dbPerStep: Double?
    var control: String?
}

struct ProgrammeLevel: Decodable {
    var band: CaptureLevelBand
    /// RMS of the last ~0.5 s — the needle that follows the music.
    var liveRms: Double
    /// The step that centres the level in the good band; absent when there
    /// is nothing to suggest.
    var suggestedStep: Int?
    /// 95th percentile of frame RMS over the window, 0–1 full scale.
    var rmsP95: Double
    var peakMax: Double
    var headroomDb: Double?
    /// Programme seconds in the window; `band` stays `.unknown` below `minSeconds`.
    var seconds: Double
    var minSeconds: Double
    var windowSeconds: Double
    var target: CaptureLevelTarget
}

/// Band edges (frame-RMS P95), for drawing the meter scale.
struct CaptureLevelTarget: Decodable {
    var tooLowBelow: Double
    var lowBelow: Double
    var highAbove: Double
}

struct CaptureGainStepRequest: Encodable {
    var captureGainStep: Int
}

struct CaptureGainApplied: Decodable {
    var captureGainStep: Int
    var captureGainMaxStep: Int
    var captureGainDb: Double?
}

struct CaptureInputLevelBody: Codable {
    var inputLevel: CaptureInputLevel
}

// MARK: - DeviceLink (groove-rig docs/devicelink.md)

/// A value of a DeviceLink device's state, as its bridge sends it.
enum RigStateJSON: Decodable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RigStateJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([RigStateJSON].self) {
            self = .array(v)
        } else {
            // An object: no state field the contract lists holds one.
            self = .null
        }
    }
}

/// One field of a DeviceLink device's state, as its description lists it
/// (contract §State fields), with its value.
struct RigStateValue: Decodable, Hashable, Identifiable {
    var id: String
    var type: String
    var label: String?
    var unit: String?
    var value: RigStateJSON

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(String.self, forKey: .type)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        unit = try c.decodeIfPresent(String.self, forKey: .unit)
        value = try c.decodeIfPresent(RigStateJSON.self, forKey: .value) ?? .null
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, label, unit, value
    }

    /// Its label, or the words of its id's last step ("transport").
    var title: String { label ?? (id.split(separator: ".").last.map(String.init) ?? id).idWords }

    /// Monospaced, as on the device's own display.
    var isLines: Bool { type == "lines" }
}

/// `/rig/status` `targets[].state`.
struct RigDeviceState: Decodable, Hashable {
    var fields: [RigStateValue]
}

/// A DeviceLink device found on the network (`GET /rig/devicelink/devices`).
struct RigDeviceLinkDevice: Decodable, Identifiable, Hashable {
    var name: String
    var ip: String
    var kind: String
    var label: String
    var model: String
    var online: Bool
    var preview: RigDeviceLinkPreview?
    var previewError: String?
    var added: RigDeviceLinkAdded?

    var id: String { name }

    var displayName: String { label.nonEmpty ?? model.nonEmpty ?? name }

    /// The word for its kind (contract §GET /device).
    var kindLabel: String { Self.kindLabels[kind] ?? kind.idWords }

    /// "Online" or "Offline", as discovery last heard it.
    var statusLabel: String { online ? "Online" : "Offline" }

    private static let kindLabels = ["cd_player": "CD Player", "dac": "DAC"]
}

/// The power actions, in the order the one Power button prefers them.
let rigPowerKeys = ["power_toggle", "power_on", "power_off"]

/// What adding a device would create.
struct RigDeviceLinkPreview: Decodable, Hashable {
    var targetId: String
    /// Set for an amplifier: it becomes the rig's amplifier.
    var profileId: String?
    var inputs: [RigDeviceLinkInput]?
    var buttons: [RigDeviceLinkButton]
}

struct RigDeviceLinkInput: Decodable, Hashable {
    var id: String
    var label: String
}

struct RigDeviceLinkButton: Decodable, Hashable {
    var action: String
    var label: String
}

/// What an added device became.
struct RigDeviceLinkAdded: Decodable, Hashable {
    var targetId: String
    var profileId: String?
}

struct RigDeviceLinkListResponse: Decodable {
    var items: [RigDeviceLinkDevice]
}
