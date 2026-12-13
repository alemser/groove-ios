import Foundation

/// The record the owner said goes on next, while the board waits for it to
/// start (groove-identity `next_record`, relayed by the catalog's `/status`
/// with the library release it names). The first capture of it that Oceano
/// can't name is named as `ordinal`, the first track of the side picked.
struct NextRecord: Decodable, Equatable {
    var source: String
    var releaseId: String
    var ordinal: Int
    var armedAt: String?
    /// When the board stops waiting: `armedAt` plus groove-identity's `nextrecord.Lifetime`.
    var expiresAt: String?
    var artist: String?
    var album: String?
    var artworkUrl: String?
    var position: String?
    var title: String?

    func matches(source: String, releaseId: String) -> Bool {
        sameEdition(self.source, self.releaseId, source, releaseId)
    }

    /// "Side B" when the row is the start of a side, else nil.
    var sideLabel: String? { sideLetter(of: position).map { "Side \($0)" } }
}

/// A library release's tracklist row: the body of an association to a
/// release row and of `PUT /identity/album-programme/next-record`.
struct ReleaseRowRequest: Encodable {
    var source: String
    var releaseId: String
    var ordinal: Int
}

/// Where a record can be put on: the first track of a side, or of the whole
/// record when it has no sides.
struct RecordStart: Identifiable, Hashable {
    var ordinal: Int
    var label: String
    var id: Int { ordinal }
}

/// Records and tapes have sides; their tracklists split by them.
func formatHasSides(_ releaseFormat: String?) -> Bool {
    ["vinyl", "cassette"].contains((releaseFormat ?? "").lowercased())
}

/// The side letter of a position such as "A1" or "b2", or nil: the side a
/// row belongs to, for grouping a tracklist and for where a record can start.
/// Any letter counts (a box set runs to side H). It is not the editor's
/// `Format.vinylSideAndTrack`, which decides which labels the editor may rewrite and takes only
/// A–D references it can renumber safely, nor `Format.trackPosition`, which
/// words a "Side A · Track 2" label and needs the track number too.
func sideLetter(of position: String?) -> String? {
    guard let first = position?.first, first.isLetter else { return nil }
    return String(first).uppercased()
}

/// Groups by the leading letter of each track's position (e.g. "A1", "B2") —
/// only when every entry actually has one, otherwise this isn't really a
/// multi-side tracklist (or the data's incomplete) and a flat list is more
/// honest than a half-grouped one.
func tracklistSides(_ tracklist: [TracklistEntry]) -> [(side: String, entries: [TracklistEntry])]? {
    var order: [String] = []
    var bySide: [String: [TracklistEntry]] = [:]
    for entry in tracklist.sorted(by: { $0.ordinal < $1.ordinal }) {
        guard let side = sideLetter(of: entry.position) else { return nil }
        if bySide[side] == nil { order.append(side) }
        bySide[side, default: []].append(entry)
    }
    guard order.count > 1 else { return nil }
    return order.map { (side: $0, entries: bySide[$0] ?? []) }
}

/// Where the record can be put on: one start per side for a sided format
/// whose tracklist splits by side, else the first track. Empty without a
/// tracklist.
func recordStarts(_ tracklist: [TracklistEntry], releaseFormat: String?) -> [RecordStart] {
    if formatHasSides(releaseFormat), let sides = tracklistSides(tracklist) {
        return sides.compactMap { group in
            group.entries.first.map { RecordStart(ordinal: $0.ordinal, label: "Side \(group.side)") }
        }
    }
    guard let first = tracklist.min(by: { $0.ordinal < $1.ordinal }) else { return [] }
    return [RecordStart(ordinal: first.ordinal, label: "From the start")]
}
