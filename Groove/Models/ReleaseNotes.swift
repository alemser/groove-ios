import Foundation

/// A release's notes as groove-updater's `docs/contracts.md` ("Release notes") writes
/// them: groups of "- Title: summary" items, each with optional details.
struct ReleaseNotes: Equatable {
    /// The headings, as the text spells them.
    enum Kind: String {
        case new = "New"
        case improved = "Improved"
        case fixed = "Fixed"
    }

    struct Item: Equatable {
        var title: String
        var summary: String
        /// `""` when the summary says it all.
        var details: String = ""
    }

    struct Group: Equatable {
        var kind: Kind
        var items: [Item]
    }

    /// An item with its group, as a notice lists it.
    struct Highlight: Equatable {
        var kind: Kind
        var item: Item
    }

    let groups: [Group]

    /// Chosen: three items and the notice's buttons fit one phone screen.
    static let highlightCount = 3

    /// Nil for text in another form (a release older than the format, or empty): it
    /// is shown as it is.
    init?(_ text: String) {
        var groups: [Group] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if !line.hasPrefix(" "), let kind = Kind(rawValue: trimmed) {
                groups.append(Group(kind: kind, items: []))
                continue
            }
            guard let group = groups.indices.last else { return nil }
            if line.hasPrefix("- ") {
                guard let item = Item(line: line.dropFirst(2)) else { return nil }
                groups[group].items.append(item)
            } else if line.hasPrefix("  "), let item = groups[group].items.indices.last {
                let details = groups[group].items[item].details
                groups[group].items[item].details = details.isEmpty ? trimmed : details + " " + trimmed
            } else {
                return nil
            }
        }
        guard !groups.isEmpty, groups.allSatisfy({ !$0.items.isEmpty }) else { return nil }
        self.groups = groups
    }

    private var all: [Highlight] {
        groups.flatMap { group in group.items.map { Highlight(kind: group.kind, item: $0) } }
    }

    /// What a notice shows: the first items of the text.
    var highlights: [Highlight] { Array(all.prefix(Self.highlightCount)) }

    /// The full list says more than the highlights do.
    var hasMore: Bool {
        all.count > Self.highlightCount || all.contains { !$0.item.details.isEmpty }
    }
}

private extension ReleaseNotes.Item {
    /// "Title: summary", or nil.
    init?(line: Substring) {
        guard let colon = line.range(of: ": ") else { return nil }
        let title = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        let summary = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !summary.isEmpty else { return nil }
        self.init(title: title, summary: summary)
    }
}
