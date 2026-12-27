import Foundation

/// A turntable a stylus can be on: a piece of the hi-fi's equipment that
/// plays vinyl. The catalog keeps only its id.
struct StylusTurntable: Identifiable, Hashable {
    let id: String
    let label: String
    /// No amplifier input is set for it, so nothing tells when it plays.
    var unwired = false
}

/// What the Stylus screen shows about the turntable: a stylus on it, or none.
enum TurntableCard: Identifiable {
    case mounted(StylusEntry)
    /// Nil: the hi-fi has no turntable set up.
    case empty(StylusTurntable?)

    var id: String {
        switch self {
        case .mounted(let e): "stylus-\(e.id)"
        case .empty(let t): "empty-\(t?.id ?? "")"
        }
    }
}

/// The hi-fi's turntables and which stylus is on each. With none set up, or a
/// board that can't name them, there is one turntable with no name, and the
/// screens read as for one. Same rules and words in groove-android and the
/// Studio (rule 25).
struct StylusTurntables {
    let all: [StylusTurntable]
    private let mounted: [StylusEntry]
    /// What a turntable that isn't in the equipment is called.
    private let unlisted: String

    /// `equipment`: nil while the hi-fi hasn't said what it has.
    /// `mounted`: every stylus on a turntable.
    init(equipment: [RigEquipmentItem]?, mounted: [StylusEntry]) {
        self.mounted = mounted
        let unlisted = equipment == nil ? "turntable" : "turntable you removed"
        self.unlisted = unlisted
        var list = (equipment ?? []).filter(\.isTurntable)
            .map { StylusTurntable(id: $0.id, label: $0.label, unwired: ($0.inputIds ?? []).isEmpty) }
        // One a stylus is on that the equipment doesn't list.
        for id in mounted.compactMap(\.turntableId) where !list.contains(where: { $0.id == id }) {
            list.append(StylusTurntable(id: id, label: unlisted))
        }
        all = list
    }

    var several: Bool { all.count > 1 }

    func label(_ id: String) -> String { all.first { $0.id == id }?.label ?? unlisted }

    /// Names a turntable in a sentence: by its name only when there are several.
    func place(_ id: String?) -> StylusPlace {
        guard several, let id else { return StylusPlace(turntableId: id) }
        return StylusPlace(turntableId: id, words: "the \(label(id))")
    }

    /// Heads a turntable's card: "On the Technics SL-3".
    func heading(_ id: String?) -> String { id.map { "On the \(label($0))" } ?? "On the turntable" }

    /// The stylus on a turntable; naming none, the one stylus that is on.
    func stylus(on id: String?) -> StylusEntry? {
        guard let id else { return mounted.count == 1 ? mounted[0] : nil }
        return mounted.first { $0.turntableId == id }
    }

    /// The mounted stylus whose turntable the owner has not named, when there
    /// are turntables to name. Until they do, nothing tells a swap on one from
    /// a stylus for another.
    var unplaced: StylusEntry? { all.isEmpty ? nil : mounted.first { $0.turntableId == nil } }

    /// Those with no stylus on; none while a stylus could be on any of them.
    var free: [StylusTurntable] { unplaced == nil ? all.filter { stylus(on: $0.id) == nil } : [] }

    var cards: [TurntableCard] {
        let on = mounted.map(TurntableCard.mounted), off = free.map { TurntableCard.empty($0) }
        return on.isEmpty && off.isEmpty ? [.empty(nil)] : on + off
    }

    /// Which turntable Change stylus is about when none was tapped.
    var defaultId: String? { mounted.first?.turntableId ?? (several ? nil : all.first?.id) }

    /// Where the form that adds a stylus starts: one with no stylus on, if any.
    var startId: String? { free.first?.id ?? defaultId ?? all.first?.id }

    /// Asks for the input of a turntable nothing tells apart from the others.
    func inputHint(_ id: String?) -> String? {
        guard several, let table = all.first(where: { $0.id == id }), table.unwired else { return nil }
        return "Oceano can't tell when the \(table.label) plays until you choose the input it plays through, in Hi-Fi › Remote Control."
    }

    /// How a listening found its turntable, or the question about it.
    func text(for l: StylusListening) -> String {
        let it = l.turntableId.map { "the \(label($0))" }
        if l.answered == true, let it { return "You said it was \(it)." }
        switch l.placement {
        case .undecided: return "Which turntable was it?"
        case .inferred: return "Probably \(it ?? "it"), from the amplifier's input."
        case .noStylus: return it.map { "Played on \($0), with no stylus on it." } ?? "No stylus was on."
        case .certain: return it.map { "Played on \($0)." } ?? "There was one stylus on."
        }
    }
}

/// Where a stylus goes on or comes off: the turntable's id, for the catalog,
/// and its name in a sentence.
struct StylusPlace: Equatable {
    /// Nil: no turntable named.
    var turntableId: String?
    var words = "the turntable"

    var isNamed: Bool { words != "the turntable" }
    /// "Records you play from then on" or "Records you play on the Technics SL-3 from then on".
    var recordsFromThen: String { "Records you play \(isNamed ? "on \(words) " : "")from then on" }
}

extension RigEquipmentItem {
    /// The format of the equipment a stylus can be on.
    static let turntableFormat = "vinyl"

    var isTurntable: Bool { physicalFormat == Self.turntableFormat }
}

// MARK: - Listenings

/// How a listening found its stylus (`stylus.Placement` in groove-catalog). A
/// value a newer catalog adds reads as certain: shown, and nothing asked.
enum StylusPlacement: String, UnknownTolerantDecodable {
    case certain, inferred, undecided
    case noStylus = "no_stylus"

    static var unknown: Self { .certain }
}

/// The vinyl heard on one turntable in one sitting (`GET /catalog/styli/listenings`).
struct StylusListening: Decodable, Identifiable, Hashable {
    var from: String
    var to: String
    var vinylHours: Double
    /// Nil when nothing says which turntable it was.
    var turntableId: String?
    var placement: StylusPlacement
    /// The owner said which turntable it was.
    var answered: Bool?

    var id: String { "\(from)|\(to)|\(turntableId ?? "")" }
}

struct StylusListeningList: Decodable {
    var items: [StylusListening]
}

/// The owner's answer to which turntable a listening played on; no
/// `turntableId` takes it back.
struct StylusListeningAnswer: Encodable {
    var from: String
    var to: String
    var turntableId: String?
}
