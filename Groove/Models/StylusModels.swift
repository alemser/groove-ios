import Foundation

// MARK: - Stylus (wire models for /catalog/stylus* and /catalog/styli*)

/// How a cartridge is named everywhere: "Ortofon 2M Blue".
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

    var displayLabel: String { stylusName(brand: brand, model: model) }
    var hoursLabel: String { "\(stylusProfile) · ~\(recommendedHours)h" }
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
}

/// How worn the stylus is, as groove-catalog judges it from its rated
/// lifetime. A value a newer catalog adds reads as healthy.
enum StylusCondition: String, UnknownTolerantDecodable {
    case healthy, plan, soon, overdue

    static var unknown: Self { .healthy }

    var title: String {
        switch self {
        case .overdue: "Overdue"
        case .soon: "Replace Soon"
        case .plan: "Plan Replacement"
        case .healthy: "Healthy"
        }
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

/// `GET /catalog/styli`, and the answer of every inventory write: every
/// stylus (mounted first, then stored, then retired) and the vinyl heard while
/// none was mounted.
struct StylusInventory: Decodable {
    var styli: [StylusEntry]
    var unattributed: StylusUnattributed

    var mounted: StylusEntry? { styli.first { $0.profile.lifecycle == .mounted } }
    var others: [StylusEntry] { styli.filter { $0.profile.lifecycle != .mounted } }

    func entry(_ id: Int64) -> StylusEntry? { styli.first { $0.id == id } }
}

struct StylusEntry: Decodable, Identifiable {
    var profile: StylusProfile
    var metrics: StylusMetrics
    /// Newest first.
    var mounts: [StylusMountPeriod]

    var id: Int64 { profile.id }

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
        return mounts.first { $0.unmountedAt == nil }?.mountedAt
    }

    /// Only a stylus that never wore vinyl can be deleted; one with hours is retired.
    var canDelete: Bool { metrics.vinylHoursSinceInstall == 0 }
}

/// One period a stylus was on the turntable. No `unmountedAt`: still on.
struct StylusMountPeriod: Decodable, Identifiable {
    var id: Int64
    var mountedAt: String
    var unmountedAt: String?
    var vinylHours: Double
}

struct StylusUnattributed: Decodable {
    var vinylHours: Double
    var gaps: [StylusGap]
}

/// Vinyl heard while no stylus was mounted. No `to`: no stylus is on now.
struct StylusGap: Decodable, Hashable {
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

    private enum CodingKeys: String, CodingKey { case mount, at }

    func encode(to encoder: Encoder) throws {
        try stylus.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mount, forKey: .mount)
        try c.encodeIfPresent(at, forKey: .at)
    }
}

/// The optional body of mount, unmount and retire: when it happened
/// (`Format.wire`); absent means now.
struct StylusAtRequest: Encodable {
    var at: String?
}

/// A mount period's dates (`Format.wire`). No `unmountedAt`, on an edit: still on.
struct StylusPeriodRequest: Encodable {
    var mountedAt: String
    var unmountedAt: String?

    init(from: Date, to: Date?) {
        mountedAt = Format.wire(from)
        unmountedAt = to.map(Format.wire)
    }

    /// A period corrected: a moment the owner left as it was goes back exactly
    /// as the catalog sent it, since the picker shows minutes and rounding a
    /// swap's seconds away would make two periods overlap (the Studio's
    /// `editedInput`). Only a changed moment is re-encoded.
    init(editing period: StylusMountPeriod, from: Date, to: Date?) {
        mountedAt = Self.edited(period.mountedAt, from)
        unmountedAt = to.map { Self.edited(period.unmountedAt, $0) }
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
