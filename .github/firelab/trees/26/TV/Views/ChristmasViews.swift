import SwiftUI

// The Christmas look and the yule log. The still pictures are drawn by Art/christmas_art.py and kept in the app;
// everything that moves is drawn here.

/// A snowy night with pines, and snow falling behind the sign's cards.
struct ChristmasNight: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Image("ChristmasNight")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    .clipped()
                Snowfall()
            }
        }
        .allowsHitTesting(false)
    }
}

/// Far flakes small, faint and slow; near ones larger.
private struct Snowfall: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            Canvas { gc, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let dot = gc.resolve(Image(uiImage: SoftDot.white))
                var rng = SeededRandom(seed: 25)
                let w = Double(size.width) + 80, h = Double(size.height) + 40
                for _ in 0..<90 {
                    let near = rng.next()
                    let d = 5 + near * near * 13
                    let x0 = rng.next() * w, y0 = rng.next() * h
                    let swing = rng.next() * 6.28
                    let sway = sin(t * (0.25 + near * 0.3) + swing) * (14 + near * 26)
                    let x = (x0 + sway + t * 6).truncatingRemainder(dividingBy: w) - 40
                    let y = (y0 + t * (26 + near * 62)).truncatingRemainder(dividingBy: h) - 20
                    gc.opacity = 0.22 + near * 0.47
                    gc.draw(dot, in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                }
            }
        }
    }
}

/// The evergreen garland in the streamers' place; its bulbs glow and dim in turn.
struct Garland: View {
    private static let hues: [Color] = [Color(red: 1.0, green: 0.25, blue: 0.20), Color(red: 1.0, green: 0.76, blue: 0.30),
                                        Color(red: 0.30, green: 0.88, blue: 0.46), Color(red: 0.40, green: 0.68, blue: 1.0)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                Image("ChristmasGarland").resizable()
                Canvas { gc, size in
                    // The bulbs hang where Art/christmas_art.py drew them: 4 swags, 6 bulbs on each.
                    for i in 0..<4 {
                        for n in 1...6 {
                            let q = Double(n) / 7
                            let x = (Double(i) + q) * Double(size.width) / 4
                            let y = 6 + 200 * q * (1 - q) + 25
                            let beat = 0.5 + 0.5 * sin(t * 1.4 + Double((n + i) % 4) * .pi / 2 + Double(i) * 0.7)
                            let r = 18 + 14 * beat
                            let hue = Self.hues[(n + i) % 4]
                            let a = 0.24 + 0.51 * beat
                            gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                                    with: .radialGradient(Gradient(stops: [.init(color: hue.opacity(a), location: 0),
                                                                           .init(color: hue.opacity(a * 0.55), location: 0.4),
                                                                           .init(color: hue.opacity(0), location: 1)]),
                                                          center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                        }
                    }
                }
            }
            // It hangs there all December, so it slides a little from side to side, very slowly: no bulb
            // or bow sits on the same spot of the panel for the month.
            .padding(.horizontal, -16)
            .offset(x: sin(t / 41) * 14)
        }
    }
}

/// A white dot that fades out to its edge.
private enum SoftDot {
    static let white: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { r in
            let colors = [UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 0.55), UIColor(white: 1, alpha: 0)].map(\.cgColor)
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.4, 1]) else { return }
            let c = CGPoint(x: 16, y: 16)
            r.cgContext.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: 16, options: [])
        }
    }()
}

/// The yule log, full screen: a fire that is worked out as it burns, so it never repeats.
struct YuleLogView: View {
    @State private var fire = FireLoop()

    var body: some View {
        GeometryReader { geo in
            // The picture is 1920 x 1080 and covers the screen with a little to spare, so it can wander a
            // few pixels: nothing bright stays on the same spot of the panel for hours.
            let fit = max(geo.size.width / 1920, geo.size.height / 1080) * 1.035
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                scene(t, fire.latest())
                    .scaleEffect(fit)
                    .offset(x: sin(t / 37) * 26, y: sin(t / 53 + 1) * 13)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .background(Color.black)
        .clipped()
        .task { await fire.burn() }
    }

    private func scene(_ t: Double, _ now: (image: CGImage?, strength: Double)) -> some View {
        let flicker = min(1, max(0, now.strength * 0.8 + 0.10 + 0.05 * sin(t * 9.1) * sin(t * 5.3) + 0.04 * sin(t * 15.7)))
        return ZStack {
            Image("YuleHearth").resizable()
            Color.black.opacity((1 - flicker) * 0.41)
            RadialGradient(stops: [.init(color: Color(red: 0.59, green: 0.24, blue: 0.06), location: 0),
                                   .init(color: Color(red: 0.24, green: 0.08, blue: 0.02), location: 0.45),
                                   .init(color: .black, location: 1)],
                           center: UnitPoint(x: 0.5, y: 700.0 / 1080), startRadius: 0, endRadius: 900)
                .opacity(flicker * 0.84)
                .blendMode(.screen)
            if let image = now.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    .frame(width: 1360, height: 900)
                    .position(x: 960, y: 350)
                    .blendMode(.screen)
            }
            Image("YuleLogs").resizable()
            if let image = now.image {
                // The same fire, mirrored and lower, licks up in front of the logs.
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                    .scaleEffect(x: -1)
                    .frame(width: 1080, height: 430)
                    .position(x: 960, y: 685)
                    .opacity(0.75)
                    .blendMode(.screen)
            }
            sparks(t).blendMode(.screen)
        }
        .frame(width: 1920, height: 1080)
        .compositingGroup()
    }

    /// A few sparks that lift off, waver and go out.
    private func sparks(_ t: Double) -> some View {
        Canvas { gc, _ in
            for slot in 0..<12 {
                let period = 3.1 + Double(slot) * 0.43
                let shifted = t + Double(slot) * 1.7
                let cycle = floor(shifted / period)
                var rng = SeededRandom(seed: UInt64(max(0, cycle)) &* 53 &+ UInt64(slot) &* 911 &+ 5)
                let life = 1.3 + rng.next() * 1.5
                let age = shifted - cycle * period
                if rng.next() < 0.35 || age >= life { continue }
                let q = age / life
                let lean = (rng.next() - 0.5) * 220
                let wave = 3 + rng.next() * 4
                let x = 960 + (rng.next() - 0.5) * 640 + lean * q + sin(age * wave + Double(slot)) * 16 * q
                let y = 720 - (260 + rng.next() * 330) * (1 - (1 - q) * (1 - q))
                let fade = 1 - q
                let r = 1.6 + 1.8 * fade
                gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                        with: .color(Color(red: min(1, fade * 1.6), green: 0.67 * fade, blue: 0.24 * fade * fade)))
            }
        }
    }
}

/// Keeps the flames going off the main thread while the yule log is on screen, and hands over the newest picture.
final class FireLoop: @unchecked Sendable {
    private let lock = NSLock()
    private var image: CGImage?
    private var strength = 0.0

    func latest() -> (image: CGImage?, strength: Double) {
        lock.withLock { (image, strength) }
    }

    /// Runs until the view goes away (its task is cancelled then).
    func burn() async {
        let sim = FireSim(seed: UInt64(Date().timeIntervalSince1970 * 1000) | 1)
        // Let it catch before it is first seen.
        for _ in 0..<90 { sim.step() }
        while !Task.isCancelled {
            let began = Date()
            sim.step()
            let picture = sim.picture()
            let glow = Double(sim.strength)
            lock.withLock {
                image = picture
                strength = glow
            }
            // Thirty steps a second, and never more than about half of one core.
            let took = Date().timeIntervalSince(began)
            try? await Task.sleep(nanoseconds: UInt64(max(1.0 / 30 - took, took, 0.001) * 1_000_000_000))
        }
        lock.withLock { image = nil }
    }
}
