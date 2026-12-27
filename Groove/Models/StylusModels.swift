import Foundation

// MARK: - Stylus (wire models for /catalog/stylus* and /catalog/styli*)

/// How a stylus is named everywhere: "Ortofon 2M Blue".
private func stylusName(brand: String, model: String) -> String { "\(brand) \(model)" }

struct StylusCatalogItem: Decodable, Identifiable, Hashable {
    var id: Int64
    var brand: String
    var model: String
    var stylusProfile: String
    var minHours: Int?
    var maxHours: Int?
    var recommendedHours: Int
    var confidence: String

    /// A row of the model picker, under its brand: "2M Blue (Nude Elliptical · 1000h)".
    /// Same in groove-android.
    var pickerLabel: String { "\(model) (\(stylusProfile) · \(recommendedHours)h)" }
}

extension Array where Element == StylusCatalogItem {
    /// The model picker's groups: one per brand, in the order the catalog sends them.
    var byBrand: [(brand: String, items: [StylusCatalogItem])] {
        var groups: [(brand: String, items: [StylusCatalogItem])] = []
        for item in self {
            if let at = groups.firstIndex(where: { $0.brand == item.brand }) {
                groups[at].items.append(item)
            } else {
                groups.append((item.brand, [item]))
            }
        }
        return groups
    }
}

struct StylusCatalogResponse: Decodable {
    var items: [StylusCatalogItem]
}

struct StylusProfile: Decodable {
    var id: Int64
    var catalogId: Int64?
    var brand: String
    var model: String
    var stylusProfile: String
    var lifetimeHours: Int
    var initialUsedHours: Double
    var installedAt: String
    var isCustom: Bool
    /// Absent from a board a release behind the stylus inventory (CLAUDE.md
    /// rule 4); every stylus such a board names is the mounted one.
    var state: StylusLifecycle?
    var retiredAt: String?

    var lifecycle: StylusLifecycle { state ?? .mounted }
    var displayName: String { stylusName(brand: brand, model: model) }
    /// How a sentence names it: the model alone ("Put the 2M Blue on the
    /// turntable?"). Lists and titles keep `displayName`. Same in groove-android.
    var sentenceName: String { model }
}

/// Where a stylus is, as groove-catalog derives it from the owner's mount
/// periods (`stylus.Lifecycle`, docs/stylus-policy.md there). Only a mounted
/// stylus wears. A value a newer catalog adds reads as stored: off the
/// turntable, its hours kept.
enum StylusLifecycle: String, UnknownTolerantDecodable {
    case mounted, stored, retired

    static var unknown: Self { .stored }

    var title: String {
        switch self {
        case .mounted: "On the turntable"
        case .stored: "Stored"
        case .retired: "Worn out"
        }
    }
}

struct StylusMetrics: Decodable {
    var vinylHoursSinceInstall: Double
    var stylusHoursTotal: Double
    var remainingHours: Double
    var wearPercent: Double
    var state: StylusCondition

    /// How the owner reads wear everywhere: the whole percent of its rated
    /// life left, never below 0 (an overdue stylus is past 100 % worn). The
    /// one place it is worked out; groove-android and the Studio do the same.
    var lifeLeftPercent: Int { max(0, Int((100 - wearPercent).rounded())) }

    /// "82% life left": the Home summary (Hi-Fi shows it in its ring).
    var lifeLeftLabel: String { "\(lifeLeftPercent)% life left" }

    /// The replacement reminder, in the turntable card and the notification.
    var reminderText: String { "\(lifeLeftPercent)% life left: time to get a new stylus." }
}

/// How worn the stylus is, as groove-catalog judges it from its rated
/// lifetime. A value a newer catalog adds reads as healthy.
enum StylusCondition: String, UnknownTolerantDecodable {
    case healthy, plan, soon, overdue

    static var unknown: Self { .healthy }

    /// Same words in groove-android and the Studio.
    var title: String {
        switch self {
        case .overdue: "Overdue"
        case .soon: "Replace soon"
        case .plan: "Plan a replacement"
        case .healthy: "Healthy"
        }
    }
}

/// The replacement reminder's settings, kept on the phone: the keys and
/// defaults the Stylus screen and the Hi-Fi badge both read.
enum StylusReminderSettings {
    static let enabledKey = "stylusAlertEnabled"
    static let enabledDefault = true
    static let thresholdKey = "stylusAlertThresholdLeftPercent"
    /// Chosen: 15 % of rated life left is a few weeks of listening on most
    /// styli, time to order one. Same in groove-android.
    static let thresholdDefault = 15
    /// Chosen bounds of the setting's stepper.
    static let thresholdRange = 5...50
    /// The stylus the reminder was last posted for: one notification per
    /// stylus each time it crosses the threshold.
    static let lastProfileKey = "stylusAlertLastProfileID"

    /// The one decision: the reminder is on and life left is at or below its threshold.
    static func isDue(_ metrics: StylusMetrics, enabled: Bool, thresholdLeftPercent: Int) -> Bool {
        enabled && metrics.lifeLeftPercent <= thresholdLeftPercent
    }

    /// Whether the reminder is due for `metrics`, as the settings saved on the phone stand.
    static func isDue(_ metrics: StylusMetrics) -> Bool {
        let defaults = UserDefaults.standard
        let enabled = (defaults.object(forKey: enabledKey) as? Bool) ?? enabledDefault
        let threshold = (defaults.object(forKey: thresholdKey) as? Int) ?? thresholdDefault
        return isDue(metrics, enabled: enabled, thresholdLeftPercent: threshold)
    }
}

/// `GET /catalog/stylus`: the stylus on the turntable. `active` is false when
/// none is mounted, whether or not other styli are registered.
struct StylusState: Decodable {
    var active: Bool
    var profile: StylusProfile?
    var metrics: StylusMetrics

    /// The mounted stylus as an inventory entry, for a board that has no
    /// inventory (no mount periods known).
    var mountedEntry: StylusEntry? {
        profile.map { StylusEntry(profile: $0, metrics: metrics, mounts: []) }
    }
}

/// What Home and Hi-Fi show of the stylus (`CatalogService.stylusSummary`).
struct StylusSummary {
    /// Every stylus on a turntable, in the Stylus screen's order.
    let mounted: [StylusEntry]
    /// Styli are registered but none is on the turntable.
    let noneOn: Bool
    private let turntables: StylusTurntables

    /// `equipment`: nil while the hi-fi hasn't said what it has.
    /// `hasOthers`: styli are registered that are on no turntable.
    init(mounted: [StylusEntry], equipment: [RigEquipmentItem]?, hasOthers: Bool) {
        self.mounted = mounted
        noneOn = mounted.isEmpty && hasOthers
        turntables = StylusTurntables(equipment: equipment, mounted: mounted)
    }

    /// "On the Technics SL-3": which turntable a stylus is on, told only when several are on.
    func turntableLine(_ entry: StylusEntry) -> String? {
        mounted.count > 1 ? turntables.heading(entry.turntableId) : nil
    }

    /// Home's line under a stylus's name.
    func homeLine(_ entry: StylusEntry) -> String {
        [turntableLine(entry), entry.metrics.lifeLeftLabel].compactMap { $0 }.joined(separator: " · ")
    }
}

/// `GET /catalog/styli`, and the answer of every inventory write: every
/// stylus (mounted first, then stored, then retired) and the vinyl heard while
/// none was mounted.
struct StylusInventory: Decodable {
    var styli: [StylusEntry]
    var unattributed: StylusUnattributed

    /// Every stylus on a turntable, one per turntable.
    var allMounted: [StylusEntry] { styli.filter { $0.profile.lifecycle == .mounted } }
    /// The stylus on the turntable; of several, the most worn, whose
    /// replacement comes first (as `GET /catalog/stylus` answers).
    var mounted: StylusEntry? { allMounted.max { $0.metrics.wearPercent < $1.metrics.wearPercent } }
    var others: [StylusEntry] { styli.filter { $0.profile.lifecycle != .mounted } }

    func entry(_ id: Int64) -> StylusEntry? { styli.first { $0.id == id } }

    /// Where a new past period starts in its sheet: the `stylusEarlierDefault`
    /// before the earliest period of any stylus, which overlaps none (the
    /// catalog refuses two styli on a turntable at once, `stylus.Check`
    /// there); with no period yet, the one before `now`.
    func pastPeriodDefault(now: Date) -> (from: Date, to: Date) {
        let starts = styli.flatMap(\.mounts).compactMap { Format.date($0.mountedAt) }
        let to = starts.min().map { Swift.min($0, now) } ?? now
        return (to.addingTimeInterval(-stylusEarlierDefault), to)
    }
}

/// Chosen: how far back an "earlier" moment starts, in a confirmation and for
/// a new past period: an hour, already in the past and a few turns of the
/// picker from most corrections the same day. Same value in groove-android.
let stylusEarlierDefault: TimeInterval = 60 * 60

struct StylusEntry: Decodable, Identifiable {
    var profile: StylusProfile
    var metrics: StylusMetrics
    /// The part of its vinyl hours only the amplifier's input placed on it; nil for none.
    var inferredVinylHours: Double? = nil
    /// Newest first.
    var mounts: [StylusMountPeriod]

    var id: Int64 { profile.id }

    /// The period it is on the turntable in now; nil while it is off.
    var openPeriod: StylusMountPeriod? { mounts.first { $0.unmountedAt == nil } }
    /// The turntable it is on now; nil when it is off, or the owner has named none.
    var turntableId: String? { openPeriod?.turntableId }

    /// How a stylus is offered for vinyl heard with no stylus on: two of the
    /// same model read apart by their hours. Every stylus is offered, worn-out
    /// ones too (the gap may predate it); the catalog refuses, with its reason,
    /// an open gap given to a worn-out one.
    var pickerLabel: String {
        let hours = Format.hours(metrics.stylusHoursTotal)
        if profile.lifecycle == .retired {
            return "\(profile.displayName) (\(hours), worn out)"
        }
        return "\(profile.displayName) (\(hours))"
    }

    /// Its hours: "41.5 h".
    var hoursLabel: String { Format.hours(metrics.stylusHoursTotal) }

    /// A row of the other styli: "Stored · 41.5 h of 500 h"; worn out: "Worn out · 1,012 h".
    var usageLine: String {
        let state = profile.lifecycle.title
        if profile.lifecycle == .retired {
            return "\(state) · \(hoursLabel)"
        }
        return "\(state) · \(hoursLabel) of \(profile.lifetimeHours.formatted()) h"
    }

    /// "3 periods" on the turntable, for the way into its History.
    var periodsLabel: String { mounts.count == 1 ? "1 period" : "\(mounts.count) periods" }

    /// When it last came off the turntable; nil if it never went on, or is on now.
    var lastOffAt: String? { mounts.first?.unmountedAt }

    /// When the stylus went on the turntable: the start of its open period. A
    /// board without the inventory (no `state`) sends no periods; its stylus
    /// went on when it was installed. Nil for a stylus not on the turntable.
    var mountedSince: String? {
        guard profile.state != nil else { return profile.installedAt }
        return openPeriod?.mountedAt
    }

    /// Only a stylus that never wore vinyl can be deleted; one with hours is retired.
    var canDelete: Bool { metrics.vinylHoursSinceInstall == 0 }
}

/// One period a stylus was on a turntable. No `unmountedAt`: still on. No
/// `turntableId`: the owner has not named which turntable.
struct StylusMountPeriod: Decodable, Identifiable {
    var id: Int64
    var turntableId: String?
    var mountedAt: String
    var unmountedAt: String?
    var vinylHours: Double
}

struct StylusUnattributed: Decodable {
    var vinylHours: Double
    var gaps: [StylusGap]
    /// Heard with styli on several turntables and nothing saying which one
    /// played (`StylusListening`); nil for none.
    var undecidedVinylHours: Double?
}

/// Vinyl heard while no stylus was mounted, on `turntableId` when the plays
/// name one. No `to`: no stylus is on now.
struct StylusGap: Decodable, Hashable {
    var turntableId: String?
    var from: String
    var to: String?
    var vinylHours: Double

    /// "between Nov 10, 2026 at 6:00 PM and now".
    var span: String {
        "between \(Format.absolute(from)) and \(to == nil ? "now" : Format.absolute(to))"
    }
}

/// A stylus's model: the body of `PUT /catalog/stylus`,
/// `POST /catalog/stylus/replace` and `PUT /catalog/styli/{id}`
/// (groove-catalog's `StylusRequest`).
struct StylusSaveRequest: Encodable {
    var catalogId: Int64?
    var brand: String?
    var model: String?
    var stylusProfile: String?
    var lifetimeHours: Int?
    var initialUsedHours: Double?
    var isNew: Bool?
}

/// `POST /catalog/styli`: a stylus's model, and whether it goes on the
/// turntable now (the one there now is stored) or is stored.
struct StylusRegisterRequest: Encodable {
    var stylus: StylusSaveRequest
    var mount: Bool
    /// When it went on (`Format.wire`); absent means now.
    var at: String? = nil
    /// The turntable it goes on; absent means the one in use.
    var turntableId: String? = nil

    private enum CodingKeys: String, CodingKey { case mount, at, turntableId }

    func encode(to encoder: Encoder) throws {
        try stylus.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mount, forKey: .mount)
        try c.encodeIfPresent(at, forKey: .at)
        try c.encodeIfPresent(turntableId, forKey: .turntableId)
    }
}

/// The optional body of mount, unmount and retire: when it happened
/// (`Format.wire`); absent means now. A mount also names the turntable;
/// absent means the one in use.
struct StylusAtRequest: Encodable {
    var at: String?
    var turntableId: String? = nil
}

/// A mount period's dates (`Format.wire`) and turntable. No `unmountedAt`, on
/// an edit: still on. No `turntableId`: left as it is; empty: none named.
struct StylusPeriodRequest: Encodable {
    var turntableId: String?
    var mountedAt: String
    var unmountedAt: String?

    init(from: Date, to: Date?, turntableId: String? = nil) {
        self.turntableId = turntableId
        mountedAt = Format.wire(from)
        unmountedAt = to.map(Format.wire)
    }

    /// A period corrected: a moment the owner left as it was goes back exactly
    /// as the catalog sent it, since the picker shows minutes and rounding a
    /// swap's seconds away would make two periods overlap (the Studio's
    /// `editedInput`). Only a changed moment is re-encoded.
    init(editing period: StylusMountPeriod, from: Date, to: Date?, turntableId: String? = nil) {
        self.turntableId = turntableId
        mountedAt = Self.edited(period.mountedAt, from)
        unmountedAt = to.map { Self.edited(period.unmountedAt, $0) }
    }

    /// The same period, on another turntable.
    init(placing period: StylusMountPeriod, on turntableId: String) {
        self.turntableId = turntableId
        mountedAt = period.mountedAt
        unmountedAt = period.unmountedAt
    }

    private static func edited(_ original: String?, _ value: Date) -> String {
        if let original, Format.date(original) == value { return original }
        return Format.wire(value)
    }
}

/// A lifecycle move on one stylus: the last segment of `POST /catalog/styli/{id}/…`.
enum StylusAction: String {
    case mount, unmount, retire, unretire
}
