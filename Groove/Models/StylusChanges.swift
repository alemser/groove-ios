import Foundation

// Every owner-facing stylus sentence is written here, once, and is the same
// on groove-android and the Studio page (one string set, rule 25), in
// sentence case, buttons included.

/// Lines more than one stylus screen shows.
enum StylusText {
    static let noneOnTitle = "No stylus on the turntable"
    static let noneOnLine = "Records you play now count for no stylus."
    /// The caption under the turntable card and the Hi-Fi stylus card.
    static let countedFrom = "Counted from the vinyl Oceano recognised."
}

// MARK: - Changes the owner confirms

/// What a stylus change asks before it happens: its title, what happens to
/// each stylus's hours, the question about when, and the button that does it
/// (the action in words, never "OK").
struct StylusConfirmation: Equatable {
    let title: String
    let bullets: [String]
    /// The "WHEN DID YOU …?" header; nil when the change has no moment to pick.
    let whenQuestion: String?
    let confirm: String
    var destructive = false
}

/// A stylus about to be registered, from the add form: its model and the
/// hours it comes with.
struct StylusNewStylus {
    let request: StylusSaveRequest
    let sentenceName: String
    let hours: Double
}

/// The stylus a change puts on the turntable: one of the styli, or a new one.
enum StylusCandidate {
    case existing(StylusEntry)
    case new(StylusNewStylus)

    var sentenceName: String {
        switch self {
        case .existing(let e): e.profile.sentenceName
        case .new(let n): n.sentenceName
        }
    }

    var hoursLabel: String {
        switch self {
        case .existing(let e): e.hoursLabel
        case .new(let n): Format.hours(n.hours)
        }
    }

    /// Nil for one not registered yet.
    var stylusID: Int64? {
        if case .existing(let e) = self { return e.id }
        return nil
    }

    /// The turntable it is on now.
    var turntableId: String? {
        if case .existing(let e) = self { return e.turntableId }
        return nil
    }
}

/// A change to the styli the owner confirms first: one builder for every
/// confirmation and for the result told after it (`doneMessage`).
enum StylusChange: Identifiable {
    /// `replacing`: the stylus on that turntable now, which comes off.
    /// `leaving`: the turntable the one going on comes from, if it is on one.
    case putOn(StylusCandidate, replacing: StylusEntry?, on: StylusPlace = StylusPlace(), leaving: StylusPlace? = nil)
    case takeOff(StylusEntry, from: StylusPlace = StylusPlace())
    case wearOut(StylusEntry)
    case bringBack(StylusEntry)
    /// Vinyl heard with no stylus on, given to the stylus that was on.
    case record(StylusGap, to: StylusEntry)
    case delete(StylusEntry)
    case removePeriod(StylusMountPeriod, of: StylusEntry)

    static let undone = "Undone."
    static let noStylusFromNow = noStylus(from: StylusPlace())
    private static func noStylus(from place: StylusPlace) -> String {
        "\(place.recordsFromThen) count for no stylus until you put one on."
    }
    static let stopsCounting = "It stops counting and leaves the list of styli you can put on. You can bring it back later."

    /// A sheet's identity: one change of each wording is on screen at a time.
    var id: String { confirmation.title }

    var confirmation: StylusConfirmation {
        switch self {
        case let .putOn(b, a, place, leaving):
            var bullets: [String] = []
            if let a { bullets.append(Self.putAway(a)) }
            if let leaving { bullets.append("The \(b.sentenceName) leaves \(leaving.words), which has no stylus then.") }
            bullets.append("\(place.recordsFromThen) count for the \(b.sentenceName) (now \(b.hoursLabel)).")
            return StylusConfirmation(
                title: "Put the \(b.sentenceName) on \(place.words)?",
                bullets: bullets,
                whenQuestion: a == nil ? "When did you put it on?" : "When did you swap them?",
                confirm: a == nil ? "Put it on \(place.words)" : "Swap stylus"
            )
        case let .takeOff(a, place):
            return StylusConfirmation(
                title: "Take the \(a.profile.sentenceName) off \(place.words)?",
                bullets: [Self.putAway(a), Self.noStylus(from: place)],
                whenQuestion: "When did you take it off?",
                confirm: "Take it off"
            )
        case let .wearOut(x):
            let name = x.profile.sentenceName
            let bullets = x.profile.lifecycle == .mounted
                ? ["The \(name) comes off the turntable with its \(x.hoursLabel).", Self.stopsCounting, Self.noStylusFromNow]
                : ["The \(name) keeps its \(x.hoursLabel).", Self.stopsCounting]
            return StylusConfirmation(
                title: "Mark the \(name) as worn out?",
                bullets: bullets,
                whenQuestion: "When did it wear out?",
                confirm: "Mark as worn out",
                destructive: true
            )
        case let .bringBack(x):
            return StylusConfirmation(
                title: "Bring the \(x.profile.sentenceName) back?",
                bullets: ["It is put away again with its \(x.hoursLabel), ready to put on."],
                whenQuestion: nil,
                confirm: "Bring it back"
            )
        case let .record(gap, x):
            let name = x.profile.sentenceName
            let h = Format.hours(gap.vinylHours)
            let bullets = gap.to == nil
                ? ["The \(name) goes on the turntable from \(Format.absolute(gap.from)): the \(h) played since count for it (now \(x.hoursLabel)).",
                   "Records you play from now on count for it too."]
                : ["The \(h) played \(gap.span) count for the \(name) (now \(x.hoursLabel))."]
            return StylusConfirmation(title: "Count \(h) for the \(name)?", bullets: bullets, whenQuestion: nil, confirm: "Record it")
        case let .delete(x):
            return StylusConfirmation(
                title: "Delete the \(x.profile.sentenceName)?",
                bullets: ["It never played a record, so no history is lost. This cannot be undone."],
                whenQuestion: nil,
                confirm: "Delete",
                destructive: true
            )
        case let .removePeriod(period, x):
            return StylusConfirmation(
                title: "Remove this period?",
                bullets: ["The \(Format.hours(period.vinylHours)) heard in it stop counting for the \(x.profile.sentenceName) and count for no stylus."],
                whenQuestion: nil,
                confirm: "Remove",
                destructive: true
            )
        }
    }

    /// The result in words for the Undo bar, read from the inventory the write
    /// answered with; nil for a change that has no Undo (a delete).
    func doneMessage(after inventory: StylusInventory) -> String? {
        func hours(_ e: StylusEntry) -> String { inventory.entry(e.id)?.hoursLabel ?? e.hoursLabel }
        switch self {
        case let .putOn(b, a, place, _):
            guard let a else { return "The \(b.sentenceName) is on \(place.words)." }
            return "The \(b.sentenceName) is on\(place.isNamed ? " \(place.words)" : ""). The \(a.profile.sentenceName) was put away with its \(hours(a))."
        case let .takeOff(a, _):
            return "The \(a.profile.sentenceName) was put away with its \(hours(a))."
        case let .wearOut(x):
            return "The \(x.profile.sentenceName) is marked as worn out."
        case let .bringBack(x):
            return "The \(x.profile.sentenceName) is back with your styli."
        case let .record(gap, x):
            return "\(Format.hours(gap.vinylHours)) now count for the \(x.profile.sentenceName)."
        case .delete:
            return nil
        case let .removePeriod(_, x):
            return "The period was removed from the \(x.profile.sentenceName)'s history. Its records count for no stylus."
        }
    }

    /// A new stylus kept off the turntable, written without a confirmation.
    static func added(_ new: StylusNewStylus) -> String { "The \(new.sentenceName) was added to your styli." }
    static func periodAdded(to x: StylusEntry) -> String { "A period was added to the \(x.profile.sentenceName)'s history." }
    static func placed(_ x: StylusEntry, on label: String) -> String { "The \(x.profile.sentenceName) is on the \(label)." }
    static func periodSaved(of x: StylusEntry) -> String { "The \(x.profile.sentenceName)'s period was saved." }

    private static func putAway(_ a: StylusEntry) -> String {
        "The \(a.profile.sentenceName) comes off and is put away with its \(a.hoursLabel)."
    }
}

// MARK: - Undo

/// What the catalog answers a write with to take it back: opaque, sent back
/// unchanged to `POST /catalog/styli/undo`. Kept as the JSON it came in, so
/// no key or value is rewritten on the way back.
struct StylusUndo: Equatable {
    let json: Data
}

/// An inventory write's answer: the inventory after it, and its undo.
struct StylusWriteAnswer {
    var inventory: StylusInventory
    /// Nil when the write has none (a delete, a model edit) or the catalog sends none.
    var undo: StylusUndo?
}
