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
    }

    let durationMs: Int64?
    var style: Style = .standard
    let position: (Date) -> Int64?

    var body: some View {
        PlaybackTimeline(durationMs: durationMs, position: position) { pos, dur, fraction in
            VStack(spacing: style == .compact ? 4 : 6) {
                ProgressView(value: fraction).tint(Brand.teal)
                HStack {
                    Text(Format.duration(pos))
                    Spacer()
                    Text(dur > 0 ? Format.duration(dur) : "—")
                }
                .font(style == .compact ? .caption2.monospacedDigit() : .caption.monospacedDigit())
                .foregroundStyle(Brand.muted)
            }
        }
    }
}

/// What every progress bar draws from, redrawn as playback advances: the
/// position at each tick, the track length (0 when unknown) and how far
/// through it the position is, 0…1. `PlaybackProgress` draws the app's bar
/// with it, Now Playing in focus groove-display's.
struct PlaybackTimeline<Content: View>: View {
    let durationMs: Int64?
    let position: (Date) -> Int64?
    @ViewBuilder let content: (_ pos: Int64?, _ dur: Int64, _ fraction: Double) -> Content

    /// Chosen: smooth enough for a seconds readout without redrawing every frame.
    private static var tick: TimeInterval { 0.5 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { context in
            let pos = position(context.date)
            let dur = durationMs ?? 0
            content(pos, dur, Self.fraction(pos: pos, dur: dur))
        }
    }

    private static func fraction(pos: Int64?, dur: Int64) -> Double {
        guard let pos, dur > 0 else { return 0 }
        return min(1, max(0, Double(pos) / Double(dur)))
    }
}
