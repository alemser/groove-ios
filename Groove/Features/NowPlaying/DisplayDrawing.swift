import SwiftUI
import UIKit

// groove-display's Now Playing panel drawn on a phone: its geometry, its
// backgrounds, its glyphs and the blurred cover behind the text, ported from
// `internal/fbui` (`scale.go`, `render.go`, `draw.go`, `icons.go`). Lengths in
// the panel's code are reference pixels of its 1024×600 design; here they are
// points, scaled the same way. Android: `DisplayDrawing.kt`.

/// Where everything sits on one screen (`layoutMetrics` and `ScaleFor`).
struct DisplayMetrics {
    /// The panel's reference design.
    static let refW: CGFloat = 1024
    static let refH: CGFloat = 600
    /// Derived: the reference panel's width, a 7" diagonal of square 1024:600 pixels.
    static let refWidthMM = 7 * 25.4 * refW / hypot(refW, refH)
    /// Derived: a point, like an Android dp, is about 1/160 of an inch.
    static let pointMM: CGFloat = 25.4 / 160
    /// The panel's chosen bound: the tallest column takes at most this much of the height.
    static let fitShare: CGFloat = 0.9
    // Reference-pixel sizes the panel's code names.
    static let sourcePillH: CGFloat = 46
    static let barH: CGFloat = 11
    static let cornerPillH: CGFloat = 28
    static let coverRadius: CGFloat = 14

    let size: CGSize
    let isLandscape: Bool
    /// Scale for geometry (`u`) and for text and what is sized around it (`t`).
    let u: CGFloat
    let t: CGFloat
    let padX: CGFloat
    let padY: CGFloat
    let gap: CGFloat
    /// The cover's square slot.
    let cover: CGRect
    /// The text column: its left edge and width; in portrait, its top.
    let metaX: CGFloat
    let metaW: CGFloat
    let metaTop: CGFloat?
    let title: CGFloat
    let artist: CGFloat
    let album: CGFloat
    let chip: CGFloat
    let time: CGFloat
    /// The blurred cover's region (`ambientRegion`), larger than the screen.
    let ambient: CGRect

    init(size: CGSize) {
        self.size = size
        isLandscape = size.width >= size.height
        // A phone upright is scaled as the same phone on its side, so the
        // text reads the same both ways.
        let land = CGSize(width: max(size.width, size.height), height: min(size.width, size.height))
        let scale = Self.scale(land)
        u = scale.layout
        t = scale.type
        let lw = land.width / u, lh = land.height / u
        padX = clamp(14, 0.02 * lw, 22) * u
        padY = 10 * u
        let art = min(clamp(220, 0.48 * lw, 560), lh - 28) * u
        gap = clamp(18, 0.028 * lw, 34) * u
        let type = TypeSizes(width: lw)
        title = type.title * t
        artist = type.artist * t
        album = type.album * t
        chip = TypeSizes.chip * t
        time = TypeSizes.time * t
        let column = type.columnHeight(t: t)
        if isLandscape {
            cover = CGRect(x: padX, y: (size.height - art) / 2, width: art, height: art)
            metaX = padX + art + gap
            metaW = size.width - padX - metaX - clamp(8, 0.015 * lw, 18) * u
            metaTop = nil
            ambient = CGRect(x: metaX - 140 * u, y: (10 - 120) * u,
                             width: size.width - metaX + 280 * u, height: size.height + 220 * u)
        } else {
            // Upright the panel has no layout of its own: the cover above the
            // column, both centred as one block.
            let side = min(art, size.width - 2 * padX)
            let top = max(padY + (Self.cornerPillH + 12) * t, (size.height - side - gap - column) / 2)
            cover = CGRect(x: (size.width - side) / 2, y: top, width: side, height: side)
            metaX = cover.minX
            metaW = side
            metaTop = cover.maxY + gap
            ambient = CGRect(x: -140 * u, y: cover.maxY - 120 * u,
                             width: size.width + 280 * u, height: size.height - cover.maxY + 230 * u)
        }
    }

    /// `ScaleFor`: the largest layout that fits the reference design, with
    /// text grown by the square root of how much smaller the screen is than
    /// the reference panel, as long as the tallest column still fits.
    static func scale(_ s: CGSize) -> (layout: CGFloat, type: CGFloat) {
        let layout = min(s.width / refW, s.height / refH)
        guard layout < 1 else { return (layout, layout) }
        var type = layout
        let ratio = s.width * pointMM / refWidthMM
        if ratio < 1 { type = layout * min(1 / ratio.squareRoot(), 1 / layout) }
        let fit = fitShare * s.height / TypeSizes(width: refW).columnHeight(t: 1)
        return (layout, max(layout, min(type, fit)))
    }
}

/// The column's text sizes in reference pixels for a screen `width` reference
/// pixels wide (`layoutMetrics`).
private struct TypeSizes {
    static let chip: CGFloat = 14.08
    static let time: CGFloat = 15.68
    let title: CGFloat
    let artist: CGFloat
    let album: CGFloat

    init(width lw: CGFloat) {
        title = clamp(30.4, 0.038 * lw, 40)
        artist = clamp(20, 0.026 * lw, 26.4)
        album = clamp(16, 0.02 * lw, 19.52)
    }

    /// The tallest column, two title lines and everything else shown, at text
    /// scale t (`metrics.columnHeight`).
    func columnHeight(t: CGFloat) -> CGFloat {
        typealias M = DisplayMetrics
        var h = M.sourcePillH * t + 14 * t + 2 * title * t * 1.1 + 10 * t
        h += artist * t * 1.2 + 4 * t
        h += album * t * 1.2 + 14 * t
        h += Self.chip * t * 1.2 + 4 * t + 12 * t
        h += 4 * t + M.barH * t + 6 * t + 2 * t + Self.time * t * 1.2
        return h
    }
}

private func clamp(_ lo: CGFloat, _ v: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, hi)) }

/// The panel's backgrounds, full screen: the playing one (`plainBackground`)
/// and the idle clock's (`idleBackground`).
struct DisplayBackdrop: View {
    let idle: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let all = CGRect(origin: .zero, size: size)
            if idle {
                ctx.fill(Path(all), with: .color(DisplayPalette.idleBottom))
                ellipseGradient(&ctx, all, center: CGPoint(x: w / 2, y: 0), rx: 1.2 * w * 0.55, ry: h * 0.55,
                                colors: [DisplayPalette.idleTop, DisplayPalette.idleBottom])
                return
            }
            ctx.fill(Path(all), with: .color(DisplayPalette.bg))
            let blue = Color(hex: 0x4A8CFF, alpha: 0.14), violet = Color(hex: 0x6450B4, alpha: 0.08)
            ellipseGradient(&ctx, all, center: CGPoint(x: 0.08 * w, y: 0), rx: 0.75 * w * 0.52, ry: 0.55 * h * 0.52,
                            colors: [blue, blue.opacity(0)])
            ellipseGradient(&ctx, all, center: CGPoint(x: 0.95 * w, y: h), rx: 0.5 * w * 0.48, ry: 0.45 * h * 0.48,
                            colors: [violet, violet.opacity(0)])
            let shade = Color(hex: 0x05080E)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: 0.28 * h)),
                     with: .linearGradient(Gradient(colors: [shade.opacity(0.35), shade.opacity(0)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: 0.28 * h)))
        }
    }

    /// A radial gradient stretched to an ellipse of radii rx, ry: the colours
    /// run from the centre to the ellipse's edge, the last one beyond it.
    private func ellipseGradient(_ ctx: inout GraphicsContext, _ rect: CGRect, center: CGPoint,
                                 rx: CGFloat, ry: CGFloat, colors: [Color]) {
        var c = ctx
        let sx = rx / ry
        c.scaleBy(x: sx, y: 1)
        let r = CGRect(x: rect.minX / sx, y: rect.minY, width: rect.width / sx, height: rect.height)
        c.fill(Path(r), with: .radialGradient(Gradient(colors: colors),
                                              center: CGPoint(x: center.x / sx, y: center.y),
                                              startRadius: 0, endRadius: ry))
    }
}

/// The cover's shadow (`drawArtworkShadow`: box-shadow 0 8px 40px of black at
/// 0.6 as six soft rings).
struct CoverShadow: View {
    let rect: CGRect
    let u: CGFloat

    var body: some View {
        Canvas { ctx, _ in
            for i in stride(from: 6, through: 1, by: -1) {
                let grow = CGFloat(i * 5) * u
                let r = rect.insetBy(dx: -grow, dy: -grow).offsetBy(dx: 0, dy: 8 * u)
                ctx.fill(Path(roundedRect: r, cornerRadius: DisplayMetrics.coverRadius * u + grow),
                         with: .color(.black.opacity(0.6 / 10)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The panel's source glyphs (`drawIcon`, `drawVinyl`), drawn in a square:
/// each source's own, and the vinyl one in the clock's wordmark.
struct DisplayGlyph: View {
    let kind: DisplayScene.Source
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            if kind == .vinyl {
                Self.vinyl(&ctx, origin: .zero, size: size.width, color: color)
                return
            }
            let s = size.width / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            let w = 1.75 * s
            func line(_ a: CGPoint, _ b: CGPoint) { Self.stroke(&ctx, [a, b], w, color) }
            switch kind {
            case .cd:
                Self.ring(&ctx, p(12, 12), 8 * s, w, color)
                Self.disc(&ctx, p(12, 12), 2.5 * s, color)
            case .airPlay:
                line(p(6, 16), p(18, 16)); line(p(18, 16), p(12, 8)); line(p(12, 8), p(6, 16))
                line(p(5, 19), p(19, 19))
                Self.disc(&ctx, p(12, 7), 1.25 * s, color)
                Self.arc(&ctx, p(12.25, 9.5), 6 * s, -2.1, -1.05, w, color)
            case .bluetooth:
                line(p(8, 8), p(16, 12)); line(p(16, 12), p(8, 16)); line(p(8, 16), p(8, 8))
            case .cassette:
                ctx.stroke(Path(roundedRect: CGRect(x: 5 * s, y: 7 * s, width: 14 * s, height: 10 * s),
                                cornerRadius: 1.5 * s), with: .color(color), lineWidth: 1)
                for hx: CGFloat in [9, 15] { Self.ring(&ctx, p(hx, 12), 1.75 * s, w, color) }
                line(p(8, 7), p(8, 5.5)); line(p(8, 5.5), p(16, 5.5)); line(p(16, 5.5), p(16, 7))
            case .physical:
                Self.ring(&ctx, p(12, 12), 7 * s, w, color)
                line(p(12, 12), p(16, 10))
            case .vinyl:
                break
            }
        }
        .allowsHitTesting(false)
    }

    /// `icons.VINYL_TURNTABLE`: a record with a tonearm, in a size×size square at origin.
    static func vinyl(_ ctx: inout GraphicsContext, origin o: CGPoint, size: CGFloat, color c: Color) {
        let s = size / 32
        let center = CGPoint(x: o.x + 16 * s, y: o.y + 16 * s)
        ring(&ctx, center, 13 * s, 1.5 * s, c)
        ring(&ctx, center, 9.5 * s, 0.8 * s, c.opacity(0.5))
        ring(&ctx, center, 6 * s, 0.8 * s, c.opacity(0.35))
        disc(&ctx, center, 2.5 * s, c.opacity(0.6))
        arc(&ctx, center, 13 * s, -.pi / 2, -.pi / 2 + 0.68, 2.5 * s, c.opacity(0.55))
        let arm = c.opacity(0.9)
        stroke(&ctx, [CGPoint(x: o.x + 23 * s, y: o.y + 6 * s), CGPoint(x: o.x + 28 * s, y: o.y + 11 * s),
                      CGPoint(x: o.x + 22.3 * s, y: o.y + 16.7 * s)], 1.6 * s, arm)
        disc(&ctx, CGPoint(x: o.x + 22.1 * s, y: o.y + 16.9 * s), 1.1 * s, c.opacity(0.95))
    }

    static func stroke(_ ctx: inout GraphicsContext, _ points: [CGPoint], _ width: CGFloat, _ c: Color) {
        var path = Path()
        path.addLines(points)
        ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    static func ring(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ width: CGFloat, _ color: Color) {
        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                   with: .color(color), lineWidth: width)
    }

    static func disc(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ color: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }

    /// An arc from angle a0 to a1, radians clockwise from 3 o'clock on screen.
    static func arc(_ ctx: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat,
                    _ width: CGFloat, _ color: Color) {
        let steps = max(8, Int(abs(a1 - a0) * r / 2))
        let points = (0...steps).map { i -> CGPoint in
            let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
        stroke(&ctx, points, width, color)
    }
}

/// The cover blurred behind the text (`blendSoftBlob` through `edgeFadeMask`):
/// the cover shrunk to a 6×6 grid, stretched smooth over the region and faded
/// out towards its edges.
enum AmbientTint {
    /// The panel's grid: a heavy CSS blur's look at a fraction of its cost.
    static let grid = 6
    /// The panel's feather (reference pixels) and opacity (`#meta-ambient`).
    static let feather: CGFloat = 260
    static let opacity: CGFloat = 0.45
    /// Chosen: the tint is computed at a quarter of the region's points and
    /// stretched; it is a 6×6 grid stretched smooth, so the difference does not
    /// show, and it costs a sixteenth.
    static let step: CGFloat = 4

    /// The tint for a region of this size, to be drawn stretched over it.
    static func image(_ art: UIImage, region: CGSize, feather: CGFloat) -> UIImage? {
        // A screen not laid out yet has no size, and so no scale to feather with.
        guard feather > 0, region.width >= step, region.height >= step, let cells = gridColors(art) else { return nil }
        let w = max(1, Int(region.width / step)), h = max(1, Int(region.height / step))
        let f = feather / step
        var pix = [UInt8](repeating: 0, count: w * h * 4)
        let n = grid
        for y in 0..<h {
            let sy = sample(y, of: h, across: n)
            let fy = min(min(CGFloat(y), CGFloat(h - 1 - y)) / f, 1)
            for x in 0..<w {
                let sx = sample(x, of: w, across: n)
                let fx = min(min(CGFloat(x), CGFloat(w - 1 - x)) / f, 1)
                var a = fx * fy
                a = a * a * (3 - 2 * a) * opacity
                let o = (y * w + x) * 4
                for k in 0..<3 {
                    let v = bilinear(sx, sy) { cells[($1 * n + $0) * 3 + k] }
                    pix[o + k] = UInt8((v * a).rounded())
                }
                pix[o + 3] = UInt8((a * 255).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(pix) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    /// The cover's 6×6 grid, RGB 0…255 per cell: each cell the cover's
    /// colour at the cell's centre, read between its four nearest pixels.
    private static func gridColors(_ art: UIImage) -> [CGFloat]? {
        guard let cg = art.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var out: [CGFloat] = []
        for j in 0..<grid {
            let sy = sample(j, of: grid, across: h)
            for i in 0..<grid {
                let sx = sample(i, of: grid, across: w)
                for k in 0..<3 {
                    out.append(bilinear(sx, sy) { CGFloat(buf[($1 * w + $0) * 4 + k]) })
                }
            }
        }
        return out
    }

    /// Position p of an axis `size` long, mapped onto an axis of n values with
    /// pixel centres aligned (`sampleAxis`): the two values either side and
    /// the second one's weight.
    private static func sample(_ p: Int, of size: Int, across n: Int) -> (i0: Int, i1: Int, w: CGFloat) {
        let s = max(0, min((CGFloat(p) + 0.5) * CGFloat(n) / CGFloat(size) - 0.5, CGFloat(n - 1)))
        let i = Int(s)
        return (i, min(i + 1, n - 1), s - CGFloat(i))
    }

    /// The value between four neighbours, value(x, y) giving each.
    private static func bilinear(_ x: (i0: Int, i1: Int, w: CGFloat), _ y: (i0: Int, i1: Int, w: CGFloat),
                                 _ value: (Int, Int) -> CGFloat) -> CGFloat {
        let top = value(x.i0, y.i0) * (1 - x.w) + value(x.i1, y.i0) * x.w
        let bottom = value(x.i0, y.i1) * (1 - x.w) + value(x.i1, y.i1) * x.w
        return top * (1 - y.w) + bottom * y.w
    }
}
