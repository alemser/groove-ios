import SwiftUI

/// "Up next": the record the owner said goes on next, with a way to take it
/// back. Home and the release's own screen show it while the board waits.
struct NextRecordRow: View {
    let nextRecord: NextRecord
    /// Shows the album and artist; off on the release's own screen, which already does.
    var showsRelease = true
    let onCancel: () -> Void

    private var detail: String {
        let start = nextRecord.sideLabel ?? nextRecord.title?.nonEmpty.map { "From \"\($0)\"" }
        let names = Format.clockTime(nextRecord.expiresAt).map { "Oceano names it if it starts by \($0)" }
            ?? "Oceano names it when it starts"
        return [names, start].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            if showsRelease {
                Artwork(raw: nextRecord.artworkUrl, cornerRadius: 8)
                    .frame(width: 48, height: 48)
            } else {
                Image(systemName: "opticaldisc")
                    .foregroundStyle(Brand.teal)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(showsRelease ? (nextRecord.album?.nonEmpty ?? "Next record") : "Up next")
                    .font(.headline)
                    .foregroundStyle(Brand.text)
                    .lineLimit(1)
                if showsRelease, let artist = nextRecord.artist?.nonEmpty {
                    Text(artist).font(.subheadline).foregroundStyle(Brand.muted).lineLimit(1)
                }
                Text(detail).font(.caption).foregroundStyle(Brand.muted)
            }
            Spacer()
            Button("Cancel", action: onCancel)
                .buttonStyle(.borderless)
                .font(.subheadline)
        }
    }
}

extension View {
    /// Asks which side goes on first, when the record has more than one, and
    /// calls `onPick` with it. Shown while `starts` is set; `onDecline` runs
    /// when the owner backs out.
    func nextRecordPicker(
        _ title: String,
        starts: Binding<[RecordStart]?>,
        declineLabel: String = "Cancel",
        onPick: @escaping (RecordStart) -> Void,
        onDecline: @escaping () -> Void = {}
    ) -> some View {
        confirmationDialog(
            title,
            isPresented: Binding(get: { starts.wrappedValue != nil }, set: { if !$0 { starts.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: starts.wrappedValue
        ) { options in
            ForEach(options) { start in
                Button(start.label) { onPick(start) }
            }
            Button(declineLabel, role: .cancel) { onDecline() }
        } message: { _ in
            Text("Oceano names it when it starts, even the first time it hears it.")
        }
    }
}

extension NextRecord {
    /// Whole minutes the board waits for the record, from the times it sent; nil without them.
    var waitMinutes: Int? {
        guard let armed = Format.date(armedAt), let expires = Format.date(expiresAt) else { return nil }
        return Int((expires.timeIntervalSince(armed) / 60).rounded())
    }

    /// What the owner is told once the board waits: for how long, and until when.
    var armedNotice: String {
        guard let minutes = waitMinutes, let by = Format.clockTime(expiresAt) else {
            return "Put it on now: the next record that starts is named as this one."
        }
        return "Put it on within \(minutes) minutes (by \(by)): the next record that starts in that time is named as this one."
    }
}

/// Why "Play Next" waits: the board takes it only while nothing plays (no
/// record, no AirPlay or Bluetooth), as it refuses an arm otherwise.
let playNextWaitsNotice = "Available once nothing is playing."

/// The side question when "Play Next" is tapped on a release with more than one.
let whichSideFirst = "Which side goes on first?"
