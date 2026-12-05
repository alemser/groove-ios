import SwiftUI

/// "Playing the VINYL · 2016 pressing": tells the owner that Oceano chose the
/// pressing by itself, and why, with every other pressing the record could be
/// one tap away and "Keep" to accept the choice.
///
/// A statement, not a question: it takes a place of its own in the screen's
/// flow and covers nothing, so the screen under it stays in use while it stands.
struct EditionNoticeCard: View {
    let notice: EditionNotice
    let onChoose: (EditionOption) async -> Void
    let onKeep: () async -> Void

    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            BannerLabel(systemImage: "opticaldisc", tint: Brand.teal, title: notice.heading, subtitle: notice.albumLabel)

            if let why = notice.why?.nonEmpty {
                Text(why)
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }

            // Side by side while they fit; several pressings stack instead of
            // running off the card.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bannerSurface(tint: Brand.teal)
    }

    @ViewBuilder
    private var actions: some View {
        ForEach(notice.others) { option in
            Button(option.label) { run { await onChoose(option) } }
                .tint(Brand.teal)
                .accessibilityLabel("Change to the \(option.label) pressing")
        }
        Button("Keep") { run { await onKeep() } }
            .tint(Brand.muted)
            .accessibilityLabel("Keep the pressing that is showing")
    }

    /// One request at a time. One that failed leaves the notice to act on again;
    /// one that went through takes the notice away.
    private func run(_ action: @escaping () async -> Void) {
        busy = true
        Task {
            await action()
            busy = false
        }
    }
}

/// The notice wired to the app's Now Playing model: the one wiring every screen
/// that shows it uses.
struct EditionNoticePrompt: View {
    let notice: EditionNotice

    @Environment(AppSettings.self) private var settings
    @Environment(NowPlayingModel.self) private var model
    @Environment(MessageCenter.self) private var messages

    var body: some View {
        EditionNoticeCard(notice: notice, onChoose: { option in
            await model.chooseEdition(option, settings: settings, messages: messages)
        }, onKeep: {
            await model.keepEdition(settings: settings, messages: messages)
        })
    }
}
