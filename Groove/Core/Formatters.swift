import Foundation

enum Format {
    /// Milliseconds → `m:ss` (or `h:mm:ss`).
    static func duration(_ ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "—" }
        let totalSeconds = Int(ms / 1000)
        let s = totalSeconds % 60
        let m = (totalSeconds / 60) % 60
        let h = totalSeconds / 3600
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func date(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return iso.date(from: raw) ?? isoPlain.date(from: raw)
    }

    /// Relative "2h ago" style string for a wire timestamp.
    static func relative(_ raw: String?) -> String {
        guard let date = date(raw) else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// Absolute "Jul 12, 2026 at 3:14 PM" style for detail rows.
    static func absolute(_ raw: String?) -> String {
        guard let date = date(raw) else { return "—" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// The day alone, "Dec 3, 2026", for a wire timestamp.
    static func day(_ raw: String?) -> String {
        guard let date = date(raw) else { return "—" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// A moment as the catalog takes it: RFC3339 in UTC.
    static func wire(_ date: Date) -> String {
        isoPlain.string(from: date)
    }

    /// Stylus hours: to a tenth, "312.4 h", in the usage lines, history and
    /// gaps, as the Studio shows them; whole, "312 h", in the big stats and
    /// the Hi-Fi card (`fractionDigits: 0`).
    static func hours(_ value: Double, fractionDigits: Int = 1) -> String {
        "\(hoursNumber(value, fractionDigits)) h"
    }

    /// The same hours as VoiceOver says them: "312 hours".
    static func hoursSpoken(_ value: Double, fractionDigits: Int) -> String {
        "\(hoursNumber(value, fractionDigits)) hours"
    }

    private static func hoursNumber(_ value: Double, _ fractionDigits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...fractionDigits)))
    }

    /// Time only for today ("18:07"), date and time otherwise; nil for no date.
    static func clockTime(_ raw: String?) -> String? {
        guard let date = date(raw) else { return nil }
        return Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Relative under an hour ("12 min ago"), then switches to an absolute
    /// clock time with seconds — past the 1h mark, rounding to "2h ago" loses
    /// the precision needed to tell apart two same-session unresolved plays.
    static func preciseWhen(_ raw: String?) -> String {
        guard let date = date(raw) else { return "" }
        let diffMin = Date().timeIntervalSince(date) / 60
        if diffMin < 1 { return "just now" }
        if diffMin < 60 { return "\(Int(diffMin.rounded())) min ago" }
        let sameDay = Calendar.current.isDateInToday(date)
        let time = date.formatted(date: .omitted, time: .standard)
        return sameDay ? "at \(time)" : "\(date.formatted(date: .abbreviated, time: .omitted)) at \(time)"
    }

    static func confidence(_ value: Double?) -> String? {
        guard let value, value > 0 else { return nil }
        return "\(Int((value * 100).rounded()))%"
    }

    static func mediaFormat(_ raw: String?) -> String? {
        guard let raw = raw?.nonEmpty else { return nil }
        switch raw.lowercased() {
        case "vinyl": return "Vinyl"
        case "cd": return "CD"
        case "digital": return "Digital"
        case "cassette": return "Cassette"
        default: return raw.capitalized
        }
    }

    /// "Side A · Track 2" for a vinyl position like "A2", "Track 3" for a
    /// plain numeric CD/digital position — nil when there's nothing to show.
    static func trackPosition(_ raw: String?) -> String? {
        guard let pos = raw?.nonEmpty else { return nil }
        let letters = pos.prefix { $0.isLetter }
        let rest = pos.dropFirst(letters.count)
        if !letters.isEmpty, !rest.isEmpty, rest.allSatisfy(\.isNumber) {
            return "Side \(letters.uppercased()) · Track \(rest)"
        }
        return "Track \(pos)"
    }

    /// A side reference like "A1", "a-02" or "1-B" as side and track, or nil
    /// for anything else: sides A to D, as groove-display's panel reads them
    /// (`fbui/format.go` `parseVinylRef`). The tracklist editor renumbers
    /// only what this accepts; Now Playing in focus shows it as the panel does.
    static func vinylSideAndTrack(_ raw: String?) -> (side: String, track: Int)? {
        guard let value = raw?.uppercased().nonEmpty else { return nil }
        if let m = value.wholeMatch(of: /([A-D])\s*[-.]?\s*(\d{1,2})/), let n = Int(m.2) { return (String(m.1), n) }
        if let m = value.wholeMatch(of: /(\d{1,2})\s*[-.]?\s*([A-D])/), let n = Int(m.1) { return (String(m.2), n) }
        return nil
    }
}
