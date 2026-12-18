import SwiftUI

private extension ReleaseNotes.Kind {
    var symbol: String {
        switch self {
        case .new: "sparkles"
        case .improved: "arrow.up.circle"
        case .fixed: "checkmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .new: Brand.teal
        case .improved: Brand.gold
        case .fixed: Brand.ok
        }
    }
}

/// Notes in another form than the release notes format, or what empty ones say instead.
private struct PlainReleaseNotes: View {
    let notes: String

    var body: some View {
        Text(notes.nonEmpty ?? "No release notes.")
            .font(.subheadline)
            .foregroundStyle(notes.nonEmpty == nil ? Brand.muted : Brand.text)
            .frame(maxWidth: .infinity, alignment: notes.nonEmpty == nil ? .center : .leading)
    }
}

/// One change: its group's icon, its title and summary, and its details where the
/// screen shows them.
private struct ReleaseNoteRow: View {
    let kind: ReleaseNotes.Kind
    let item: ReleaseNotes.Item
    var showsDetails = false

    @ScaledMetric(relativeTo: .title2) private var iconWidth: CGFloat = 34

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: kind.symbol)
                .font(.title2)
                .foregroundStyle(kind.color)
                .frame(width: iconWidth)
                .accessibilityLabel(kind.rawValue)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(Brand.text)
                Text(item.summary)
                    .font(.subheadline)
                    .foregroundStyle(showsDetails ? Brand.text : Brand.muted)
                if showsDetails, let details = item.details.nonEmpty {
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What an update notice says about its release: the mark, the title, up to three
/// highlights, and the way to every change.
struct ReleaseHighlights: View {
    let title: String
    /// The line under the title, or nil.
    var subtitle: String?
    /// The release carries a security fix.
    var security = false
    let notes: String
    /// The full list's title.
    let notesTitle: String

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                header
                if let parsed = ReleaseNotes(notes) {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(Array(parsed.highlights.enumerated()), id: \.offset) { _, highlight in
                            ReleaseNoteRow(kind: highlight.kind, item: highlight.item)
                        }
                    }
                    if parsed.hasMore {
                        allChangesLink
                    }
                } else {
                    PlainReleaseNotes(notes: notes)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 48)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .grooveScreenBackground()
    }

    private var header: some View {
        VStack(spacing: 10) {
            VinylRecordMark(size: 64)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
                .foregroundStyle(Brand.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
            }
            if security {
                SecurityFixBadge()
            }
        }
    }

    private var allChangesLink: some View {
        NavigationLink {
            ReleaseNotesList(title: notesTitle, notes: notes)
        } label: {
            HStack(spacing: 4) {
                Text("See all changes")
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Brand.accent)
        }
    }
}

/// Every change of a release, by group, with its details.
struct ReleaseNotesList: View {
    let title: String
    let notes: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if let parsed = ReleaseNotes(notes) {
                    ForEach(parsed.groups, id: \.kind) { group in
                        VStack(alignment: .leading, spacing: 18) {
                            SectionLabel(text: group.kind.rawValue)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                                ReleaseNoteRow(kind: group.kind, item: item, showsDetails: true)
                            }
                        }
                    }
                } else {
                    PlainReleaseNotes(notes: notes)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .grooveScreenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings → Updates → "What's new": the available release's notes, on their own
/// sheet so they never fill the Updates card.
struct ReleaseNotesSheet: View {
    let release: UpdateStatus.AvailableRelease

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ReleaseNotesList(title: release.notesTitle, notes: release.notes)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
