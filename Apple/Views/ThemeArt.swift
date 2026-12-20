import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The chosen theme's background, drawn here: a gradient, stars and the theme's own art.
struct ThemeBackdrop: View {
    var body: some View {
        let p = Palette.current
        ZStack {
            LinearGradient(colors: [p.deep, p.night, p.glow.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            MagicSky(dust: p.gold, spark: p.teal).opacity(p.art == .lagoon ? 0.5 : 1)
            switch p.art {
            case .stars: EmptyView()
            case .castle: CastleArt(fill: p.deep.opacity(0.92), windows: p.gold)
            case .fireworks: FireworksArt(colors: [p.gold, p.rose, p.teal, p.dim])
            case .lagoon: LagoonArt(water: p.teal, sun: p.gold)
            case .rockets: RocketsArt(color: p.gold, planet: p.rose)
            case .photo: PhotoArt()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The magic over every theme: stars that twinkle (the brightest with a four-point glint), gold dust that
/// drifts up and sparkles, and now and then a shooting star. Holds still with Reduce Motion on.
struct MagicSky: View {
    let dust: Color
    let spark: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: still)) { tl in
            let t = still ? 0 : tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                stars(ctx, size, t)
                dustMotes(ctx, size, t)
                shootingStar(ctx, size, t)
            }
        }
        .allowsHitTesting(false)
    }

    private func glint(_ ctx: GraphicsContext, _ c: CGPoint, _ r: Double, _ color: Color) {
        var p = Path()
        p.move(to: CGPoint(x: c.x - r, y: c.y)); p.addLine(to: CGPoint(x: c.x + r, y: c.y))
        p.move(to: CGPoint(x: c.x, y: c.y - r)); p.addLine(to: CGPoint(x: c.x, y: c.y + r))
        ctx.stroke(p, with: .color(color), lineWidth: 1)
    }

    private func stars(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        var rng = SeededRandom(seed: 7)
        for i in 0..<220 {
            let x = rng.next() * size.width
            let y = rng.next() * size.height * 0.85
            let r = 0.6 + rng.next() * 1.8
            let base = 0.25 + rng.next() * 0.6
            let speed = 0.6 + rng.next() * 1.8
            let phase = rng.next() * 6.28
            let a = base * (0.55 + 0.45 * sin(t * speed + phase))
            ctx.fill(Path(ellipseIn: CGRect(x: x - r / 2, y: y - r / 2, width: r, height: r)), with: .color(.white.opacity(a)))
            if i % 18 == 0 {
                glint(ctx, CGPoint(x: x, y: y), 3 + 4 * max(0, sin(t * speed * 0.7 + phase)), .white.opacity(a * 0.8))
            }
        }
    }

    private func dustMotes(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        var rng = SeededRandom(seed: 41)
        for i in 0..<46 {
            let x0 = rng.next() * size.width
            let speed = 0.012 + rng.next() * 0.025
            let phase = rng.next()
            let sway = 8 + rng.next() * 22
            let r = 1.2 + rng.next() * 2.2
            // Rises from the bottom to the top, then starts again.
            let f = (phase + t * speed).truncatingRemainder(dividingBy: 1)
            let y = size.height * (1.05 - f * 1.1)
            let x = x0 + sin(t * 0.5 + phase * 6.28) * sway
            let fade = min(1, f * 4) * min(1, (1 - f) * 4)
            let tw = 0.6 + 0.4 * sin(t * 3 + Double(i))
            let color = i % 5 == 0 ? spark : dust
            ctx.fill(Path(ellipseIn: CGRect(x: x - r * 2.5, y: y - r * 2.5, width: r * 5, height: r * 5)),
                     with: .color(color.opacity(0.12 * fade * tw)))
            ctx.fill(Path(ellipseIn: CGRect(x: x - r / 2, y: y - r / 2, width: r, height: r)),
                     with: .color(color.opacity(0.85 * fade * tw)))
            if i % 6 == 0 { glint(ctx, CGPoint(x: x, y: y), r * 2.2 * tw, color.opacity(0.7 * fade)) }
        }
    }

    private func shootingStar(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        // One every 14 seconds, about a second long, across the upper sky.
        let cycle = 14.0
        let n = floor(t / cycle)
        let k = (t - n * cycle) / 1.1
        guard k >= 0, k <= 1 else { return }
        var rng = SeededRandom(seed: UInt64(abs(n.truncatingRemainder(dividingBy: 997)) + 3))
        let sx = size.width * (0.1 + rng.next() * 0.6)
        let sy = size.height * (0.05 + rng.next() * 0.25)
        let len = size.width * 0.35
        let head = CGPoint(x: sx + len * k, y: sy + len * 0.35 * k)
        let tail = CGPoint(x: head.x - 70, y: head.y - 24)
        let fade = sin(k * .pi)
        var p = Path()
        p.move(to: tail); p.addLine(to: head)
        ctx.stroke(p, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.9 * fade)]),
                                            startPoint: tail, endPoint: head), lineWidth: 1.6)
        glint(ctx, head, 4, .white.opacity(fade))
    }
}

extension View {
    /// A list or form over the theme's background, with see-through rows.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(ThemeBackdrop().id(Palette.current.id))
    }
}

/// A storybook castle on a hill at the bottom of the screen, lit windows, flags. Original drawing.
struct CastleArt: View {
    let fill: Color
    let windows: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let base = h * 0.98
            let unit = min(w / 10, 70)
            let cx = w * 0.72
            var hill = Path()
            hill.move(to: CGPoint(x: 0, y: h))
            hill.addQuadCurve(to: CGPoint(x: w, y: h), control: CGPoint(x: cx, y: base - unit * 1.6))
            ctx.fill(hill, with: .color(fill))
            // Towers: x offset, width, height (in units), roof height.
            let towers: [(Double, Double, Double, Double)] = [
                (-2.4, 0.7, 3.0, 1.3), (-1.4, 0.9, 4.3, 1.7), (0, 1.3, 5.8, 2.4), (1.4, 0.9, 4.0, 1.6),
                (2.3, 0.7, 2.8, 1.2), (-0.7, 0.6, 3.6, 1.2), (0.75, 0.6, 3.4, 1.1),
            ]
            var body = Path()
            body.addRect(CGRect(x: cx - unit * 2.6, y: base - unit * 2.4, width: unit * 5.2, height: unit * 2.4))
            var crenel = Path()
            for i in 0..<13 where i % 2 == 0 {
                crenel.addRect(CGRect(x: cx - unit * 2.6 + Double(i) * unit * 0.4, y: base - unit * 2.65,
                                      width: unit * 0.4, height: unit * 0.25))
            }
            ctx.fill(body, with: .color(fill))
            ctx.fill(crenel, with: .color(fill))
            for (dx, tw, th, rh) in towers {
                let x = cx + dx * unit - tw * unit / 2
                let top = base - th * unit
                ctx.fill(Path(CGRect(x: x, y: top, width: tw * unit, height: th * unit)), with: .color(fill))
                var roof = Path()
                roof.move(to: CGPoint(x: x - unit * 0.12, y: top))
                roof.addLine(to: CGPoint(x: x + tw * unit / 2, y: top - rh * unit))
                roof.addLine(to: CGPoint(x: x + tw * unit + unit * 0.12, y: top))
                roof.closeSubpath()
                ctx.fill(roof, with: .color(fill))
                var flag = Path()
                let fx = x + tw * unit / 2, fy = top - rh * unit
                flag.move(to: CGPoint(x: fx, y: fy))
                flag.addLine(to: CGPoint(x: fx, y: fy - unit * 0.45))
                flag.addLine(to: CGPoint(x: fx + unit * 0.35, y: fy - unit * 0.34))
                flag.addLine(to: CGPoint(x: fx, y: fy - unit * 0.24))
                ctx.stroke(flag, with: .color(windows.opacity(0.8)), lineWidth: 1.2)
                // Lit windows.
                for k in 0..<Int(th / 1.3) {
                    let wy = top + unit * 0.5 + Double(k) * unit * 1.1
                    let win = Path(roundedRect: CGRect(x: x + tw * unit / 2 - unit * 0.09, y: wy,
                                                       width: unit * 0.18, height: unit * 0.32), cornerRadius: unit * 0.09)
                    ctx.fill(win, with: .color(windows.opacity(0.85)))
                }
            }
            // The gate.
            var gate = Path()
            gate.addRoundedRect(in: CGRect(x: cx - unit * 0.35, y: base - unit * 1.0, width: unit * 0.7, height: unit * 1.0),
                                cornerSize: CGSize(width: unit * 0.35, height: unit * 0.35))
            ctx.fill(gate, with: .color(windows.opacity(0.35)))
        }
    }
}

/// Bursts of fireworks over the top of the screen. Original drawing.
struct FireworksArt: View {
    let colors: [Color]

    var body: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: 21)
            for i in 0..<7 {
                let c = CGPoint(x: rng.next() * size.width, y: 40 + rng.next() * size.height * 0.45)
                let r = 30 + rng.next() * 70
                let color = colors[i % colors.count]
                let rays = 18 + Int(rng.next() * 14)
                for k in 0..<rays {
                    let a = Double(k) / Double(rays) * 2 * .pi
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + cos(a) * r * 0.25, y: c.y + sin(a) * r * 0.25))
                    p.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r + r * 0.08))
                    ctx.stroke(p, with: .color(color.opacity(0.55)), lineWidth: 1.4)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * r - 1.8, y: c.y + sin(a) * r + r * 0.08 - 1.8,
                                                    width: 3.6, height: 3.6)), with: .color(color.opacity(0.9)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.8)))
            }
        }
    }
}

/// Waves, a low sun and a palm on an island. Original drawing.
struct LagoonArt: View {
    let water: Color
    let sun: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.62, y: h * 0.62, width: w * 0.28, height: w * 0.28)),
                     with: .color(sun.opacity(0.35)))
            for i in 0..<5 {
                let y = h * 0.78 + Double(i) * 16
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                var x = 0.0
                while x < w {
                    p.addQuadCurve(to: CGPoint(x: x + 40, y: y), control: CGPoint(x: x + 20, y: y - 8))
                    x += 40
                }
                p.addLine(to: CGPoint(x: w, y: h))
                p.addLine(to: CGPoint(x: 0, y: h))
                p.closeSubpath()
                ctx.fill(p, with: .color(water.opacity(0.10 + Double(i) * 0.05)))
            }
            // Island and palm.
            let ix = w * 0.18, iy = h * 0.8
            ctx.fill(Path(ellipseIn: CGRect(x: ix - 60, y: iy - 10, width: 120, height: 26)), with: .color(.black.opacity(0.55)))
            var trunk = Path()
            trunk.move(to: CGPoint(x: ix, y: iy))
            trunk.addQuadCurve(to: CGPoint(x: ix + 18, y: iy - 110), control: CGPoint(x: ix - 12, y: iy - 60))
            ctx.stroke(trunk, with: .color(.black.opacity(0.6)), lineWidth: 6)
            for k in 0..<6 {
                let a = Double(k) / 6 * 2 * .pi
                var leaf = Path()
                let top = CGPoint(x: ix + 18, y: iy - 110)
                leaf.move(to: top)
                leaf.addQuadCurve(to: CGPoint(x: top.x + cos(a) * 60, y: top.y + sin(a) * 26 + 22),
                                  control: CGPoint(x: top.x + cos(a) * 30, y: top.y - 18))
                ctx.stroke(leaf, with: .color(.black.opacity(0.6)), lineWidth: 5)
            }
        }
    }
}

/// Little rockets, a ringed planet and their trails. Original drawing.
struct RocketsArt: View {
    let color: Color
    let planet: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let pc = CGPoint(x: w * 0.8, y: h * 0.18)
            ctx.fill(Path(ellipseIn: CGRect(x: pc.x - 40, y: pc.y - 40, width: 80, height: 80)), with: .color(planet.opacity(0.45)))
            ctx.stroke(Path(ellipseIn: CGRect(x: pc.x - 70, y: pc.y - 14, width: 140, height: 28)),
                       with: .color(color.opacity(0.5)), lineWidth: 2)
            var rng = SeededRandom(seed: 5)
            for _ in 0..<4 {
                let x = rng.next() * w, y = h * 0.35 + rng.next() * h * 0.55
                let a = -0.9 + rng.next() * 0.5
                var trail = Path()
                trail.move(to: CGPoint(x: x, y: y))
                trail.addLine(to: CGPoint(x: x - cos(a) * 120, y: y - sin(a) * 120))
                ctx.stroke(trail, with: .color(color.opacity(0.25)), style: StrokeStyle(lineWidth: 2, dash: [4, 6]))
                var rocket = Path()
                rocket.move(to: CGPoint(x: x + cos(a) * 18, y: y + sin(a) * 18))
                rocket.addLine(to: CGPoint(x: x + cos(a + 2.6) * 9, y: y + sin(a + 2.6) * 9))
                rocket.addLine(to: CGPoint(x: x + cos(a - 2.6) * 9, y: y + sin(a - 2.6) * 9))
                rocket.closeSubpath()
                ctx.fill(rocket, with: .color(color.opacity(0.7)))
            }
        }
    }
}

/// The picture chosen in Settings, under a dark wash so text stays readable.
struct PhotoArt: View {
    var body: some View {
        if let img = Self.load() {
            GeometryReader { g in
                img.resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
            }
            .overlay(Color.black.opacity(0.55))
        }
    }

    static func load() -> Image? {
        guard let d = try? Data(contentsOf: Palette.photoURL) else { return nil }
        #if canImport(UIKit)
        return UIImage(data: d).map { Image(uiImage: $0) }
        #else
        return NSImage(data: d).map { Image(nsImage: $0) }
        #endif
    }
}
