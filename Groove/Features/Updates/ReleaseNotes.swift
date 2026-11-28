import SwiftUI

/// A release's notes, or what an empty one says instead: the update notice and the
/// "What's new" sheet show them the same way.
struct ReleaseNotesText: View {
    let notes: String

    var body: some View {
        Text(notes.nonEmpty ?? "No release notes.")
            .font(.subheadline)
            .foregroundStyle(notes.nonEmpty == nil ? Brand.muted : Brand.text)
    }
}

/// Settings → Updates → "What's new": the available release's notes, on their own
/// sheet so they never fill the Updates card.
struct ReleaseNotesSheet: View {
    let release: UpdateStatus.AvailableRelease

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ReleaseNotesText(notes: release.notes)
                }
            }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("What's new in \(release.release)")
            .navigationBarTitleDisplayMode(.inline)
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
