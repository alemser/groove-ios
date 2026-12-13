import SwiftUI

/// The progress bar with elapsed and total time under it, advancing between
/// polls: `position` gives the position at each tick (the model's
/// interpolation), `durationMs` the track length. Android: `PlaybackProgress`.
struct PlaybackProgress: View {
    enum Style {
        /// Now Playing's sheet.
        case standard
        /// A row inside a busier screen (the catalog session).
        case compact
        /// The full-screen display: groove-display's bar and colours.
        case display
    }

    let durationMs: Int64?
    var style: Style = .standard
    let position: (Date) -> Int64?

    /// Chosen: smooth enough for a seconds readout without redrawing every frame.
    private static let tick: TimeInterval = 0.5

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { context in
            let pos = position(context.date)
            let dur = durationMs ?? 0
            VStack(spacing: style == .compact ? 4 : 6) {
                bar(Self.fraction(pos: pos, dur: dur))
                HStack {
                    Text(Format.duration(pos))
                    Spacer()
                    Text(dur > 0 ? Format.duration(dur) : "—")
                }
                .font(timeFont)
                .foregroundStyle(style == .display ? DisplayPalette.time : Brand.muted)
            }
        }
    }

    @ViewBuilder
    private func bar(_ fraction: Double) -> some View {
        if style == .display {
            // groove-display's bar: a pill track with a blue gradient fill.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(DisplayPalette.track)
                        .overlay(Capsule().strokeBorder(DisplayPalette.trackEdge, lineWidth: 1))
                    Capsule()
                        .fill(LinearGradient(colors: [DisplayPalette.fillA, DisplayPalette.fillB],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 8)
        } else {
            ProgressView(value: fraction).tint(Brand.teal)
        }
    }

    private var timeFont: Font {
        switch style {
        case .standard: .caption.monospacedDigit()
        case .compact: .caption2.monospacedDigit()
        case .display: .callout.monospacedDigit()
        }
    }

    private static func fraction(pos: Int64?, dur: Int64) -> Double {
        guard let pos, dur > 0 else { return 0 }
        return min(1, max(0, Double(pos) / Double(dur)))
    }
}
