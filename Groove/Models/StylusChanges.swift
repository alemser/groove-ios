import Foundation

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

/// A change to the styli the owner confirms first: one builder for every
/// confirmation and for the result told after it (`doneMessage`).
enum StylusChange {
    /// `replacing`: the stylus on the turntable now, which comes off.
    case putOn(StylusEntry, replacing: StylusEntry?)
    case takeOff(StylusEntry)
    case wearOut(StylusEntry)
    case bringBack(StylusEntry)
    /// Vinyl heard with no stylus on, given to the stylus that was on.
    case record(StylusGap, to: StylusEntry)
    case delete(StylusEntry)

    var confirmation: StylusConfirmation {
        switch self {
        case let .putOn(b, a):
            var bullets: [String] = []
            if let a { bullets.append(Self.putAway(a)) }
            bullets.append("Records you play from then on count for the \(b.profile.sentenceName) (now \(b.hoursLabel)).")
            return StylusConfirmation(
                title: "Put the \(b.profile.sentenceName) on the turntable?",
                bullets: bullets,
                whenQuestion: a == nil ? "When did you put it on?" : "When did you swap them?",
                confirm: a == nil ? "Put It on the Turntable" : "Swap Stylus"
            )
        case let .takeOff(a):
            return StylusConfirmation(
                title: "Take the \(a.profile.sentenceName) off the turntable?",
                bullets: [
                    Self.putAway(a),
                    "Records you play from then on count for no stylus until you put one on.",
                ],
                whenQuestion: "When did you take it off?",
                confirm: "Take It Off"
            )
        case let .wearOut(a):
            return StylusConfirmation(
                title: "Mark the \(a.profile.sentenceName) as worn out?",
                bullets: ["It stops counting and leaves the list of styli you can put on. You can bring it back later."],
                whenQuestion: "When did it wear out?",
                confirm: "Mark as Worn Out",
                destructive: true
            )
        case let .bringBack(a):
            return StylusConfirmation(
                title: "Bring the \(a.profile.sentenceName) back?",
                bullets: ["It is put away again with its \(a.hoursLabel), ready to put on."],
                whenQuestion: nil,
                confirm: "Bring It Back"
            )
        case let .record(gap, b):
            var bullets = ["The \(Format.hours(gap.vinylHours)) played \(gap.span) count for the \(b.profile.sentenceName) (now \(b.hoursLabel))."]
            if gap.to == nil {
                bullets.append("The \(b.profile.sentenceName) goes on the turntable from \(Format.absolute(gap.from)).")
            }
            return StylusConfirmation(
                title: "Count \(Format.hours(gap.vinylHours)) for the \(b.profile.sentenceName)?",
                bullets: bullets,
                whenQuestion: nil,
                confirm: "Record It"
            )
        case let .delete(a):
            return StylusConfirmation(
                title: "Delete the \(a.profile.sentenceName)?",
                bullets: ["It never played a record, so no history is lost."],
                whenQuestion: nil,
                confirm: "Delete",
                destructive: true
            )
        }
    }

    /// The result in words for the Undo bar, read from the inventory the write
    /// answered with; nil for a change that has no Undo (a delete).
    func doneMessage(after inventory: StylusInventory) -> String? {
        func hours(_ e: StylusEntry) -> String { inventory.entry(e.id)?.hoursLabel ?? e.hoursLabel }
        switch self {
        case let .putOn(b, a):
            let on = "\(b.profile.sentenceName) is on."
            guard let a else { return on }
            return "\(on) The \(a.profile.sentenceName) was put away with its \(hours(a))."
        case let .takeOff(a):
            return "The \(a.profile.sentenceName) was put away with its \(hours(a))."
        case let .wearOut(a):
            return "The \(a.profile.sentenceName) is marked as worn out."
        case let .bringBack(a):
            return "The \(a.profile.sentenceName) is back with your styli."
        case let .record(gap, b):
            return "\(Format.hours(gap.vinylHours)) now count for the \(b.profile.sentenceName)."
        case .delete:
            return nil
        }
    }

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
    /// Nil from a catalog that sends none.
    var undo: StylusUndo?
}
