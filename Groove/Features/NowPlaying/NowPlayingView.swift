import SwiftUI

/// Presented as a `.sheet()` from the mini-bar or Home — the model is app-owned
/// (started/stopped alongside the tab bar in `MainTabView`) so playback keeps
/// polling for the mini-bar even while this sheet is dismissed.
struct NowPlayingView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NowPlayingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showInfo = false
    @State private var isFocused = false

    var body: some View {
        NavigationStack {
            content
                // Floated over the screen rather than tucked under the
                // transport. Until it is answered the album shown may be the
                // wrong pressing, so the question belongs in front of what it
                // calls into doubt — not below it, where it reads as a note.
                .overlay {
                    if let question = model.editionQuestion {
                        editionQuestionOverlay(question)
                    }
                }
                .navigationTitle("Now Playing")
                .navigationBarTitleDisplayMode(.inline)
                .grooveScreenBackground()
                .toolbar {
                    if model.status?.namedPlayback != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                showInfo = true
                            } label: {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(Brand.muted)
                            }
                            .accessibilityLabel("Recognition info")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isFocused = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .foregroundStyle(Brand.muted)
                        }
                        .accessibilityLabel("Focus")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Brand.muted)
                        }
                        .accessibilityLabel("Close")
                    }
                }
                .sheet(isPresented: Binding(
                    // Away while a skip changes the track: there is nothing recognized to tell of.
                    get: { showInfo && model.status?.namedPlayback != nil },
                    set: { showInfo = $0 }
                )) {
                    if let pb = model.status?.namedPlayback {
                        RecognitionInfoSheet(playback: pb)
                    }
                }
                // Focus: this screen as Oceano's display, for a phone left in
                // the room. Closing it comes back here.
                .fullScreenCover(isPresented: $isFocused) {
                    NowPlayingDisplayView()
                }
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasLoadedOnce {
            LoadingView(label: "Connecting…")
        } else if let track = model.track {
            playing(track)
        } else {
            VStack(spacing: 0) {
                editionNotice
                    .frame(maxWidth: 520)
                    .padding()
                if model.isLikelyTransitioning() {
                    recognizing
                } else {
                    idle
                }
            }
        }
    }

    /// The pressing Oceano chose by itself, while that notice stands. A
    /// statement, not a question: it leads the player in the screen's own flow,
    /// scrolls with it and covers nothing.
    @ViewBuilder
    private var editionNotice: some View {
        if let notice = model.editionNotice {
            EditionNoticePrompt(notice: notice)
        }
    }

    /// Between tracks: `playback.active` just went false but was true
    /// moments ago (`NowPlayingModel.isLikelyTransitioning`). Same spinning
    /// glyph as the in-track recognizing state, no progress bar since there's
    /// no live position data for a track that hasn't been identified yet.
    private var recognizing: some View {
        VStack(spacing: 16) {
            Artwork(raw: nil, cornerRadius: 60, isRecognizing: true)
                .frame(width: 120, height: 120)
            Text(NowPlayingTrack.recognizingTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Brand.text)
            Text(NowPlayingTrack.recognizingDetail)
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A record playing or a stream: the stream shows as it comes, with
    /// nothing recognised and nothing in the library to open.
    private func playing(_ track: NowPlayingTrack) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                editionNotice
                Artwork(raw: track.artworkUrl, cornerRadius: 20, label: track.artworkLabel, isRecognizing: track.isRecognizing)
                    .frame(maxWidth: 300, maxHeight: 300)
                    .aspectRatio(1, contentMode: .fit)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                    .padding(.top, 4)

                VStack(spacing: 6) {
                    Text(track.title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Brand.text)
                    if let artist = track.artist {
                        Text(artist)
                            .font(.title3)
                            .foregroundStyle(Brand.teal)
                            .multilineTextAlignment(.center)
                    }
                    if let album = track.album {
                        Text(album)
                            .font(.subheadline)
                            .foregroundStyle(Brand.muted)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal)

                NowPlayingBadges(kind: track.kind)

                PlaybackProgress(durationMs: track.durationMs) { model.interpolatedPositionMs(at: $0) }
                    .padding(.horizontal)
            }
            .padding()
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh(CatalogService(settings: settings)) }
        .safeAreaInset(edge: .bottom) {
            if let trackId = track.trackId {
                NavigationLink {
                    TrackDetailView(trackId: trackId)
                } label: {
                    Label("Open in Library", systemImage: "arrow.up.forward.square")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.accent)
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .background(.ultraThinMaterial)
            }
        }
    }

    private var idle: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Brand.card).frame(width: 120, height: 120)
                Image(systemName: "opticaldisc")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(Brand.muted)
            }
            Text("Nothing playing")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Brand.text)
            Text("Drop the needle — recognitions will appear here live.")
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if let err = model.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(Brand.err)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func editionQuestionOverlay(_ question: EditionQuestion) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            EditionQuestionPrompt(question: question)
            .padding(20)
            .frame(maxWidth: 520)
        }
        .transition(.opacity)
    }
}

/// What plays, as pills: a record's format and side/track, or the stream's
/// name, under the sheet's title.
struct NowPlayingBadges: View {
    let kind: NowPlayingTrack.Kind

    var body: some View {
        switch kind {
        case let .record(mediaFormat, trackPosition):
            HStack(spacing: 8) {
                MediaFormatBadge(raw: mediaFormat, labeled: true)
                if let position = Format.trackPosition(trackPosition) {
                    Badge(text: position, color: Brand.muted)
                }
            }
        case let .stream(source, _):
            Badge(text: source.label, color: Brand.ok)
        }
    }
}
