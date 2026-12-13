import SwiftUI

/// Groove's visual language, mirroring the groove-catalog studio brand so the
/// phone app and the web studio read as one product: near-black surfaces, a
/// teal primary accent, and a warm gold for confirmed / owned states.
enum Brand {
    static let bg = Color(hex: 0x0B0B0B)
    static let surface = Color(hex: 0x121212)
    static let card = Color(hex: 0x161616)
    static let cardElevated = Color(hex: 0x1E1E1E)
    static let border = Color(hex: 0x252525)
    static let text = Color(hex: 0xF2F2F2)
    static let muted = Color(hex: 0x8A8A8A)

    static let teal = Color(hex: 0x4FD1D9)
    static let gold = Color(hex: 0xC5A059)
    static let ok = Color(hex: 0x6BC9A8)
    static let warn = Color(hex: 0xE8A04A)
    static let err = Color(hex: 0xE07070)

    /// Primary interactive accent.
    static let accent = teal
}

/// groove-display's Now Playing palette, for the phone's full-screen display
/// that mirrors the panel. The panel's values live in groove-display
/// `internal/fbui/render.go` (taken from its page's CSS); change both together.
/// Android: `DisplayPalette` in `Theme.kt`.
enum DisplayPalette {
    static let bg = Color(hex: 0x06080E)
    static let surface = Color(hex: 0x10131C)
    static let text = Color(hex: 0xEEF1F8)
    static let artist = Color(hex: 0xAAB5D4)
    static let album = Color(hex: 0x8D9AB8)
    static let chipHex: UInt32 = 0xAEB8D5
    static let chip = Color(hex: chipHex)
    static let time = Color(hex: 0x7F8CB0)
    static let label = Color(hex: 0xA7B2D1)
    static let icon = Color(hex: 0x9FB2E2)
    static let dot = Color(hex: 0x5ECB80)
    static let textDim = Color(hex: 0x7C839A)
    static let fillA = Color(hex: 0x4A9EFF)
    static let fillB = Color(hex: 0x73D4FF)
    static let track = Color(hex: 0x4A5F8B, alpha: 0.22)
    static let trackEdge = Color(hex: 0x495E8A, alpha: 0.4)
    static let pillBG = Color(hex: 0x12192A, alpha: 0.22)
    static let pillEdge = Color(hex: 0x546A9C, alpha: 0.28)
    static let cornerBG = Color(hex: 0x080A10, alpha: 0.72)
    static let brand = Color(hex: 0x7A8EBC, alpha: 0.85)
    static let idleSeconds = Color(hex: 0x7A8EBC, alpha: 0.75)
    static let idleDate = Color(hex: 0xB0BEDC, alpha: 0.8)
    /// The idle screen's gradient, top centre to the edges.
    static let idleTop = Color(hex: 0x0C1220)
    static let idleBottom = Color(hex: 0x07090F)

    /// a and b mixed, t of the way to b, channel by channel (`render.go` `mix`).
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x * (1 - t) + y * t).rounded()) << shift
        }
        return Color(hex: channel(16) | channel(8) | channel(0))
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

// MARK: - Card surface

private struct CardBackground: ViewModifier {
    var elevated = false
    func body(content: Content) -> some View {
        content
            .background(elevated ? Brand.cardElevated : Brand.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Brand.border, lineWidth: 1)
            )
    }
}

extension View {
    /// Wrap content in the standard Groove card surface.
    func grooveCard(elevated: Bool = false) -> some View {
        modifier(CardBackground(elevated: elevated))
    }

    /// Standard screen background that ignores safe areas.
    func grooveScreenBackground() -> some View {
        background(Brand.bg.ignoresSafeArea())
    }
}
