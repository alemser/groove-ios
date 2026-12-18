import SwiftUI

/// The update question or notice the app puts in front of the person when it
/// reaches a board (`UpdateCenter.notice`). Swiping it away is the same as
/// "Remind me tomorrow" for an available release and the button for an install's outcome;
/// for the question it leaves the choice unanswered, and the app asks again on the
/// next connection.
struct UpdateNoticeSheet: View {
    let notice: UpdateNotice

    @Environment(UpdateCenter.self) private var updates
    @State private var choice = UpdatePreference.preselected
    @State private var sending = false

    var body: some View {
        NavigationStack {
            content.safeAreaInset(edge: .bottom) { actions }
        }
        // A swipe while an answer travels would send a second one.
        .interactiveDismissDisabled(sending)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    /// A release's highlights and their buttons need the whole screen.
    private var detents: Set<PresentationDetent> {
        switch notice {
        case .available, .installed: [.large]
        case .question, .failed, .restore: [.medium, .large]
        }
    }

    @ViewBuilder
    private var content: some View {
        switch notice {
        case .question:
            form { UpdatePreferenceOptions(selection: choice) { choice = $0 } }
        case let .available(available):
            ReleaseHighlights(
                title: notice.title,
                subtitle: "Update available",
                security: available.security,
                notes: available.notes,
                notesTitle: available.notesTitle
            )
        case let .installed(label, notes):
            ReleaseHighlights(title: notice.title, notes: notes, notesTitle: whatsNewIn(label))
        case .failed, .restore:
            form {
                Text(notice.message)
                    .font(.subheadline)
                    .foregroundStyle(Brand.text)
            }
        }
    }

    private func form(@ViewBuilder _ rows: () -> some View) -> some View {
        Form { Section(content: rows) }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle(notice.title)
            .navigationBarTitleDisplayMode(.inline)
    }

    private var actions: some View {
        VStack(spacing: 14) {
            switch notice {
            case .question:
                answerButton("Continue") { _ = await updates.setPreference(choice) }
            case let .available(available):
                answerButton("Update") { await updates.approve() }
                ForEach(UpdateReminder.choices(security: available.security), id: \.self) { reminder in
                    answerButton(reminder.title, prominent: false) { await updates.remind(reminder) }
                        .tint(reminder == .never ? Brand.muted : Brand.accent)
                }
            case .installed:
                answerButton("Continue") { updates.dismiss(notice) }
            case .failed, .restore:
                answerButton("OK") { updates.dismiss(notice) }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(Brand.bg)
    }

    /// The answer closes the sheet on its own: the status it brings back no longer
    /// calls for this notice.
    @ViewBuilder
    private func answerButton(
        _ title: String,
        prominent: Bool = true,
        _ action: @escaping @MainActor () async -> Void
    ) -> some View {
        let button = Button {
            sending = true
            Task {
                await action()
                sending = false
            }
        } label: {
            Text(title)
                .font(prominent ? .headline : .subheadline)
                .frame(maxWidth: .infinity)
        }
        .disabled(sending)
        if prominent {
            button.buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            button.buttonStyle(.borderless)
        }
    }
}
