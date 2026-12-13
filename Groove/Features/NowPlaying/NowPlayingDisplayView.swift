import SwiftUI

/// Now Playing in focus (its toolbar's Focus button): groove-display's panel
/// on the phone, for a phone left in the room as the board's screen. A copy
/// of the panel's drawing (`DisplayScene`, `DisplayDrawing.swift`): the cover
/// with its shadow, the cover blurred behind the text, the source pill, the
/// format chips, the panel's progress bar and its clock when nothing plays, in
/// the panel's DejaVu faces. Upright, the cover sits above the text. Nothing
/// on it asks for a tap: a tap only shows the close button for a moment.
/// While it is open the phone does not sleep, unless the owner turned that off.
/// Android: `NowPlayingDisplay`.
struct NowPlayingDisplayView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NowPlayingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsClose = false
    @State private var cover: (url: URL, image: UIImage)?

    /// Chosen: long enough to reach the button after the tap that showed it.
    private static let closeVisibleFor: Duration = .seconds(4)

    var body: some View {
        let scene = model.track.map(DisplayScene.init) ?? (model.isLikelyTransitioning() ? .betweenTracks : nil)
        let url = settings.resolveArtwork(scene?.artworkUrl)
        let art = cover.flatMap { $0.url == url ? $0.image : nil }
        GeometryReader { geo in
            let m = DisplayMetrics(size: geo.size)
            if !model.hasLoadedOnce || geo.size.width <= 0 || geo.size.height <= 0 {
                ProgressView().tint(DisplayPalette.time).frame(width: geo.size.width, height: geo.size.height)
            } else if let scene {
                DisplayPlaying(scene: scene, m: m, art: art)
            } else {
                DisplayClock(m: m, error: model.errorMessage)
            }
        }
        .background { DisplayBackdrop(idle: model.hasLoadedOnce && scene == nil).ignoresSafeArea() }
        .task(id: url) {
            guard let url, cover?.url != url else { return }
            if let image = await ArtworkLoader.image(at: url) { cover = (url, image) }
        }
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

/// The panel's faces: Debian's DejaVu Sans, which groove-display draws with.
private enum DisplayFont {
    static func regular(_ size: CGFloat) -> Font { .custom("DejaVuSans", fixedSize: size) }
    static func bold(_ size: CGFloat) -> Font { .custom("DejaVuSans-Bold", fixedSize: size) }
    /// The face's ascent, to put a baseline where the panel puts it.
    static func ascent(_ size: CGFloat, bold: Bool = false) -> CGFloat {
        UIFont(name: bold ? "DejaVuSans-Bold" : "DejaVuSans", size: size)?.ascender ?? size * 0.93
    }
}

/// The panel while something plays (`buildPlaying`).
private struct DisplayPlaying: View {
    @Environment(NowPlayingModel.self) private var model
    let scene: DisplayScene
    let m: DisplayMetrics
    let art: UIImage?
    @State private var tint: (key: TintKey, image: UIImage)?

    private struct TintKey: Equatable {
        let image: ObjectIdentifier
        let size: CGSize
    }

    var body: some View {
        let frame = coverFrame
        let key = art.map { TintKey(image: ObjectIdentifier($0), size: m.ambient.size) }
        ZStack(alignment: .topLeading) {
            CoverShadow(rect: frame, u: m.u)
            if let tint, tint.key == key {
                Image(uiImage: tint.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: m.ambient.width, height: m.ambient.height)
                    .offset(x: m.ambient.minX, y: m.ambient.minY)
                    .allowsHitTesting(false)
            }
            DisplayCover(art: art, size: frame.size, m: m)
                .offset(x: frame.minX, y: frame.minY)
            column
                .frame(width: m.metaW, height: m.metaTop == nil ? m.size.height : nil, alignment: .leading)
                .offset(x: m.metaX, y: m.metaTop ?? 0)
            if let corner = scene.corner {
                cornerPill(corner)
                    .frame(width: m.size.width - m.padX, alignment: .trailing)
                    .offset(y: m.padY)
            }
        }
        .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)
        .task(id: key) {
            guard let art, let key, tint?.key != key else { return }
            let region = m.ambient.size, feather = AmbientTint.feather * m.u
            if let image = await Task.detached(priority: .utility, operation: {
                AmbientTint.image(art, region: region, feather: feather)
            }).value {
                tint = (key, image)
            }
        }
    }

    /// The cover's frame: the square slot, or for a cover that is clearly not
    /// square the largest rectangle of its own proportions in it (`shapeFor`).
    private var coverFrame: CGRect {
        let slot = m.cover
        guard let art, art.size.height > 0 else { return slot }
        let aspect = art.size.width / art.size.height
        if aspect > 1 / Artwork.squareTolerance && aspect < Artwork.squareTolerance { return slot }
        let w = aspect > 1 ? slot.width : (slot.height * aspect).rounded()
        let h = aspect > 1 ? (slot.width / aspect).rounded() : slot.height
        return CGRect(x: slot.minX + (slot.width - w) / 2, y: slot.minY + (slot.height - h) / 2, width: w, height: h)
    }

    private var column: some View {
        let t = m.t
        return VStack(alignment: .leading, spacing: 0) {
            sourcePill
            Text(scene.title)
                .font(DisplayFont.bold(m.title))
                .tracking(-0.01 * m.title)
                .foregroundStyle(DisplayPalette.text)
                .lineLimit(2)
                .padding(.top, 14 * t)
                .padding(.bottom, 10 * t)
            if let artist = scene.artist {
                line(artist, DisplayFont.bold(m.artist), DisplayPalette.artist, height: m.artist * 1.2)
                    .padding(.bottom, 4 * t)
            }
            if let album = scene.album {
                line(album, DisplayFont.regular(m.album), DisplayPalette.album, height: m.album * 1.2)
                    .padding(.bottom, 14 * t)
            }
            if !scene.chips.isEmpty {
                HStack(spacing: 10 * t) {
                    ForEach(scene.chips, id: \.label) { chip in
                        Text(chip.label.uppercased())
                            .font(DisplayFont.regular(m.chip))
                            .tracking(0.06 * m.chip)
                            .foregroundStyle(chip.quality
                                ? DisplayPalette.mix(DisplayPalette.chipHex, scene.source.accentHex, 0.72)
                                : DisplayPalette.chip)
                    }
                }
                .lineLimit(1)
                .frame(height: m.chip * 1.2 + 4 * t)
                .padding(.bottom, 12 * t)
            }
            if let duration = scene.durationMs, duration > 0 {
                progress(duration).padding(.top, 4 * t)
            }
        }
    }

    private func line(_ text: String, _ font: Font, _ color: Color, height: CGFloat) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .frame(height: height)
    }

    /// The source pill (`drawPill`): the glyph, the source's name and the
    /// playing dot.
    private var sourcePill: some View {
        let t = m.t
        let size: CGFloat = 14.08 * t
        return HStack(spacing: 0) {
            DisplayGlyph(kind: glyph, color: DisplayPalette.icon)
                .frame(width: 30 * t, height: 30 * t)
                .padding(.leading, 15 * t)
            Text(scene.source.rawValue.uppercased())
                .font(DisplayFont.bold(size))
                .tracking(0.11 * size)
                .foregroundStyle(DisplayPalette.label)
                .padding(.leading, 8 * t)
            Circle()
                .fill(scene.playDot ? DisplayPalette.dot : Color.white.opacity(0.15))
                .frame(width: 7 * t, height: 7 * t)
                .padding(.leading, 12 * t)
                .padding(.trailing, 15 * t)
        }
        .frame(height: DisplayMetrics.sourcePillH * t)
        .background(Capsule().fill(DisplayPalette.pillBG))
        .overlay(Capsule().strokeBorder(DisplayPalette.pillEdge, lineWidth: 1))
        .fixedSize()
    }

    private var glyph: DisplayGlyph.Kind {
        switch scene.source {
        case .airPlay: .airPlay
        case .bluetooth: .bluetooth
        case .cd: .cd
        case .vinyl: .vinyl
        case .cassette: .cassette
        case .physical: .physical
        }
    }

    /// The corner pill (`cornerPill`) in the source's accent, as the panel
    /// draws it while it works on something.
    private func cornerPill(_ label: String) -> some View {
        let size = 11.52 * m.t
        let accent = scene.source.accent
        return Text(label.uppercased())
            .font(DisplayFont.bold(size))
            .tracking(0.1 * size)
            .foregroundStyle(accent)
            .padding(.horizontal, 13 * m.t)
            .frame(height: DisplayMetrics.cornerPillH * m.t)
            .background(Capsule().fill(DisplayPalette.cornerBG))
            .overlay(Capsule().strokeBorder(accent.opacity(0.35), lineWidth: 1))
            .fixedSize()
    }

    /// The panel's bar (`drawProgress`): a rounded track, the gradient fill
    /// inside it, the times under it.
    private func progress(_ duration: Int64) -> some View {
        let t = m.t
        let barH = DisplayMetrics.barH * t
        return TimelineView(.periodic(from: .now, by: PlaybackProgress.tick)) { context in
            let pos = min(max(model.interpolatedPositionMs(at: context.date) ?? 0, 0), duration)
            let fraction = PlaybackProgress.fraction(pos: pos, dur: duration)
            VStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6 * t).fill(DisplayPalette.track)
                        .overlay(RoundedRectangle(cornerRadius: 6 * t).strokeBorder(DisplayPalette.trackEdge, lineWidth: 1))
                    let fill = (m.metaW - 2) * fraction
                    if fill > 0 {
                        Capsule()
                            .fill(LinearGradient(colors: [DisplayPalette.fillA, DisplayPalette.fillB],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: fill, height: barH - 2)
                            .offset(x: 1)
                    }
                }
                .frame(width: m.metaW, height: barH)
                HStack {
                    Text(pos > 0 ? Format.duration(pos) : "0:00")
                    Spacer()
                    Text(Format.duration(duration))
                }
                .font(DisplayFont.regular(m.time))
                .tracking(0.06 * m.time)
                .foregroundStyle(DisplayPalette.time)
                .frame(height: m.time * 1.2)
                .padding(.top, 8 * t)
            }
        }
    }
}

/// The cover in its frame (`drawArtwork`), or the panel's "No artwork" card.
private struct DisplayCover: View {
    let art: UIImage?
    let size: CGSize
    let m: DisplayMetrics

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DisplayMetrics.coverRadius * m.u)
        Group {
            if let art {
                Image(uiImage: art).resizable().scaledToFill()
            } else {
                noArtwork
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.04), lineWidth: 1))
    }

    private var noArtwork: some View {
        let side = size.width, c = side / 2, k = side / 120 * 0.5
        let cy = c - 12 * m.u
        let label: CGFloat = 10.88 * m.t
        let dim = DisplayPalette.textDim
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(DisplayPalette.surface))
                let center = CGPoint(x: c, y: cy)
                DisplayGlyph.ring(&ctx, center, 52 * k, 1.25 * m.u, dim.opacity(0.35))
                DisplayGlyph.ring(&ctx, center, 34 * k, 1 * m.u, dim.opacity(0.2))
                DisplayGlyph.disc(&ctx, center, 5 * k, dim.opacity(0.4))
            }
            Text("NO ARTWORK")
                .font(DisplayFont.regular(label))
                .tracking(0.18 * label)
                .foregroundStyle(dim)
                .frame(width: side)
                .offset(y: c + 52 * k + 10 * m.t - DisplayFont.ascent(label))
        }
    }
}

/// The panel's idle screen (`buildIdle`, `drawClock`): the wordmark, the time
/// with its seconds, the date. Under it, why the board can't be read, so a
/// phone that lost the board does not pass for one where nothing plays.
private struct DisplayClock: View {
    let m: DisplayMetrics
    let error: String?

    private static let time: DateFormatter = formatter("HH:mm")
    private static let seconds: DateFormatter = formatter("ss")
    private static let date: DateFormatter = formatter("EEEE, d MMMM")

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    var body: some View {
        let t = m.t
        let brand: CGFloat = 21.6 * t, clock: CGFloat = 112 * t, secs: CGFloat = 32 * t, dateSize: CGFloat = 13.6 * t
        let top = (m.size.height - (32 + 24 + 144) * t) / 2
        let brandBase = top + 24 * t
        let clockBase = top + (32 + 24 + 100) * t
        let dateBase = clockBase + 40 * t
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            ZStack(alignment: .top) {
                wordmark(size: brand)
                    .offset(y: brandBase - DisplayFont.ascent(brand))
                HStack(alignment: .firstTextBaseline, spacing: 10 * t) {
                    Text(Self.time.string(from: context.date))
                        .font(DisplayFont.regular(clock))
                        .tracking(-0.02 * clock)
                        .foregroundStyle(DisplayPalette.text)
                    Text(Self.seconds.string(from: context.date))
                        .font(DisplayFont.regular(secs))
                        .foregroundStyle(DisplayPalette.idleSeconds)
                }
                .offset(y: clockBase - DisplayFont.ascent(clock))
                VStack(spacing: 12 * t) {
                    Text(Self.date.string(from: context.date).uppercased())
                        .font(DisplayFont.regular(dateSize))
                        .tracking(0.2 * dateSize)
                        .foregroundStyle(DisplayPalette.idleDate)
                    if let error {
                        Text(error)
                            .font(DisplayFont.regular(dateSize))
                            .foregroundStyle(Brand.err)
                            .multilineTextAlignment(.center)
                    }
                }
                .offset(y: dateBase - DisplayFont.ascent(dateSize))
            }
            .lineLimit(1)
            .frame(width: m.size.width, height: m.size.height, alignment: .top)
        }
    }

    /// "Ocean" with a record for the final "o" (`drawWordmark`).
    private func wordmark(size: CGFloat) -> some View {
        let disc = size * 1.55
        return HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text("Ocean")
                .font(DisplayFont.regular(size))
                .tracking(0.14 * size)
                .foregroundStyle(DisplayPalette.brand)
            DisplayGlyph(kind: .vinyl, color: DisplayPalette.brand)
                .frame(width: disc, height: disc)
                .alignmentGuide(.firstTextBaseline) { _ in disc * 0.78 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Oceano")
    }
}
