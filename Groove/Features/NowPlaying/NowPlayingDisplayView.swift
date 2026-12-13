import SwiftUI

/// Now Playing in focus (its toolbar's Focus button): the screen as a display,
/// for a phone left in the room as the board's screen. It mirrors groove-display's panel: the
/// cover with the track beside it in landscape, above it in portrait, in the
/// panel's palette, and the panel's clock when nothing plays. Nothing on it
/// asks for a tap: a tap only shows the close button for a moment. While it is
/// open the phone does not sleep, unless the owner turned that off.
/// Android: `NowPlayingDisplay`.
struct NowPlayingDisplayView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NowPlayingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsClose = false

    /// Chosen: long enough to reach the button after the tap that showed it.
    private static let closeVisibleFor: Duration = .seconds(4)

    var body: some View {
        GeometryReader { geo in
            let layout = DisplayLayout(size: geo.size)
            content(layout)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(DisplayPalette.bg.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { showsClose.toggle() }
        .overlay(alignment: .topTrailing) { closeButton }
        .task(id: showsClose) {
            guard showsClose else { return }
            try? await Task.sleep(for: Self.closeVisibleFor)
            showsClose = false
        }
        .onAppear {
            keepAwake(true)
            MessageBannerWindow.hidesSystemOverlays = true
        }
        .onDisappear {
            keepAwake(false)
            MessageBannerWindow.hidesSystemOverlays = false
        }
        .onChange(of: scenePhase) { _, phase in keepAwake(phase == .active) }
    }

    @ViewBuilder
    private func content(_ layout: DisplayLayout) -> some View {
        if !model.hasLoadedOnce {
            ProgressView().tint(DisplayPalette.time)
        } else if let track = model.track {
            playing(track, layout)
        } else if model.isLikelyTransitioning() {
            recognizing(layout)
        } else {
            DisplayClock(layout: layout, error: model.errorMessage)
        }
    }

    private func playing(_ track: NowPlayingTrack, _ layout: DisplayLayout) -> some View {
        let cover = Artwork(raw: track.artworkUrl, cornerRadius: layout.coverRadius,
                            label: track.artworkLabel, isRecognizing: track.isRecognizing)
            .frame(width: layout.cover, height: layout.cover)
            .shadow(color: .black.opacity(0.6), radius: 28, y: 14)
        let alignment: HorizontalAlignment = layout.isLandscape ? .leading : .center
        let details = VStack(alignment: alignment, spacing: layout.unit * 0.35) {
            NowPlayingBadges(kind: track.kind)
                .padding(.bottom, layout.unit * 0.2)
            Text(track.title)
                .font(.system(size: layout.unit, weight: .bold))
                .foregroundStyle(DisplayPalette.text)
                .lineLimit(2)
            if let artist = track.artist {
                Text(artist)
                    .font(.system(size: layout.unit * 0.68))
                    .foregroundStyle(DisplayPalette.artist)
                    .lineLimit(2)
            }
            if let album = track.album {
                Text(album)
                    .font(.system(size: layout.unit * 0.5))
                    .foregroundStyle(DisplayPalette.album)
                    .lineLimit(1)
            }
            PlaybackProgress(durationMs: track.durationMs, style: .display) { model.interpolatedPositionMs(at: $0) }
                .padding(.top, layout.unit * 0.4)
        }
        .multilineTextAlignment(layout.isLandscape ? .leading : .center)
        .minimumScaleFactor(0.7)

        return Group {
            if layout.isLandscape {
                HStack(spacing: layout.gap) {
                    cover
                    details.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: layout.gap) {
                    cover
                    details
                }
            }
        }
    }

    /// Between tracks: the record is still on but the next track is not named yet.
    private func recognizing(_ layout: DisplayLayout) -> some View {
        VStack(spacing: layout.unit * 0.6) {
            Artwork(raw: nil, cornerRadius: layout.cover * 0.2, isRecognizing: true)
                .frame(width: layout.cover * 0.4, height: layout.cover * 0.4)
            Text(NowPlayingTrack.recognizingTitle)
                .font(.system(size: layout.unit * 0.8, weight: .semibold))
                .foregroundStyle(DisplayPalette.text)
        }
    }

    @ViewBuilder
    private var closeButton: some View {
        if showsClose {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(DisplayPalette.time)
            }
            .padding(20)
            .accessibilityLabel("Close")
            .transition(.opacity)
        }
    }

    /// The idle timer is the app's, not this view's: it is held off only while
    /// this view is open, in the foreground, with the setting on.
    private func keepAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on && settings.nowPlayingKeepScreenOn
    }
}

/// Sizes for one screen, so portrait and landscape and every phone read alike.
/// `unit` is the title's size: groove-display's 3.8 % of the panel's long side
/// (`fbui/render.go` `layoutMetrics`), bounded by the short side so a phone in
/// portrait still fits two title lines; the other text is sized from it in the
/// panel's proportions.
private struct DisplayLayout {
    let isLandscape: Bool
    let unit: CGFloat
    let cover: CGFloat
    let gap: CGFloat
    let coverRadius: CGFloat

    init(size: CGSize) {
        isLandscape = size.width > size.height
        let long = max(size.width, size.height)
        let short = min(size.width, size.height)
        unit = min(long * 0.038, short * 0.075)
        // The panel's cover: 48 % of the width, never taller than the screen.
        cover = isLandscape ? min(size.width * 0.48, size.height) : min(size.width, size.height * 0.5)
        gap = unit
        coverRadius = cover * 0.04
    }

    /// The clock's hours and minutes.
    var clock: CGFloat { unit * 4 }
}

/// groove-display's idle screen: the wordmark, the time with its seconds, the
/// date. Under it, why the board can't be read, so a phone that lost the board
/// does not pass for one where nothing plays.
private struct DisplayClock: View {
    let layout: DisplayLayout
    let error: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: layout.unit * 0.5) {
                OceanoWordmark(fontSize: layout.unit * 0.9, color: DisplayPalette.brand)
                HStack(alignment: .firstTextBaseline, spacing: layout.unit * 0.3) {
                    Text(context.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: layout.clock, weight: .light).monospacedDigit())
                        .foregroundStyle(DisplayPalette.text)
                    Text(context.date.formatted(.dateTime.second(.twoDigits)))
                        .font(.system(size: layout.clock * 0.3, weight: .light).monospacedDigit())
                        .foregroundStyle(DisplayPalette.idleSeconds)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.system(size: layout.unit * 0.7))
                    .foregroundStyle(DisplayPalette.idleDate)
                if let error {
                    Text(error)
                        .font(.system(size: layout.unit * 0.45))
                        .foregroundStyle(Brand.err)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }
}
