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
