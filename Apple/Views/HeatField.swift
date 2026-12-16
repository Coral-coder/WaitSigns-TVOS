import CoreGraphics
import CoreLocation
import SwiftUI

/// The crowd heat as one smooth thermal field, drawn the way the Hushkeys heat map is: every ride's wait
/// spreads out as warmth and blends with its neighbours, coloured with the thermal-camera ("ironbow")
/// palette. Fades out to clear away from the rides so the map shows through.
struct HeatField: Equatable {
    /// The field picture, north up, covering s...n and w...e.
    let image: CGImage
    let s, w, n, e: Double

    static func == (a: HeatField, b: HeatField) -> Bool { a.image === b.image }

    /// The same palette as Hushkeys: black, deep purple, magenta, red, orange, yellow, white.
    private static let stops: [(Double, Double, Double)] = [
        (0.00, 0.00, 0.02), (0.18, 0.04, 0.38), (0.48, 0.07, 0.52), (0.80, 0.16, 0.36),
        (0.96, 0.42, 0.12), (1.00, 0.78, 0.16), (1.00, 1.00, 0.86),
    ]

    static func ironbow(_ t: Double) -> (Double, Double, Double) {
        let t = min(max(t, 0), 1) * Double(stops.count - 1)
        let i = min(Int(t), stops.count - 2)
        let f = t - Double(i)
        let a = stops[i], b = stops[i + 1]
        return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
    }

    static func color(_ t: Double) -> Color {
        let c = ironbow(t)
        return Color(red: c.0, green: c.1, blue: c.2)
    }

    /// A wait in minutes on the 0...1 scale: 90 minutes and up is the hottest, with the same lift
    /// Hushkeys gives quiet keys so short waits still show.
    static func level(_ minutes: Double) -> Double { pow(min(max(minutes, 0) / 90, 1), 0.55) }

    /// Builds the field for these spots, about 4 m a cell. Nil with no spots.
    static func make(_ spots: [HeatSpot]) -> HeatField? {
        guard !spots.isEmpty else { return nil }
        let lats = spots.map(\.coordinate.latitude), lons = spots.map(\.coordinate.longitude)
        let midLat = (lats.min()! + lats.max()!) / 2
        let k = cos(midLat * .pi / 180)
        let mLat = 110_540.0, mLon = 111_320.0 * k
        let margin = 260.0 // meters past the outermost rides, so the warmth fades out inside the picture
        let s = lats.min()! - margin / mLat, n = lats.max()! + margin / mLat
        let w = lons.min()! - margin / mLon, e = lons.max()! + margin / mLon
        let widthM = (e - w) * mLon, heightM = (n - s) * mLat
        let cellM = max(4, max(widthM, heightM) / 512)
        let cols = max(2, Int(widthM / cellM)), rows = max(2, Int(heightM / cellM))
        // Each spot in cells, with its spread: longer waits spread wider, as before.
        let pts = spots.map { h -> (x: Double, y: Double, m: Double, sig: Double) in
            ((h.coordinate.longitude - w) * mLon / cellM, (n - h.coordinate.latitude) * mLat / cellM,
             h.minutes, h.radius * 0.6 / cellM)
        }
        var pixels = [UInt8](repeating: 0, count: cols * rows * 4)
        for r in 0..<rows {
            let y = Double(r) + 0.5
            for c in 0..<cols {
                let x = Double(c) + 0.5
                var wsum = 0.0, msum = 0.0
                for p in pts {
                    let dx = x - p.x, dy = y - p.y
                    let reach = p.sig * 3
                    if abs(dx) > reach || abs(dy) > reach { continue }
                    let wgt = exp(-(dx * dx + dy * dy) / (2 * p.sig * p.sig))
                    wsum += wgt
                    msum += wgt * p.m
                }
                guard wsum > 0.002 else { continue }
                // Colour from the waits nearby, blended; strength from how much ride is nearby.
                let t = level(msum / wsum)
                let alpha = min(1, wsum) * (0.45 + 0.4 * t)
                let rgb = ironbow(t)
                let i = (r * cols + c) * 4
                // Premultiplied RGBA.
                pixels[i] = UInt8(min(255, rgb.0 * alpha * 255))
                pixels[i + 1] = UInt8(min(255, rgb.1 * alpha * 255))
                pixels[i + 2] = UInt8(min(255, rgb.2 * alpha * 255))
                pixels[i + 3] = UInt8(min(255, alpha * 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: cols, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cols * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return HeatField(image: image, s: s, w: w, n: n, e: e)
    }
}

/// Draws a heat field where three of its corners land on screen (north-west, north-east, south-west),
/// so it follows any map: Apple Maps as it pans, turns and zooms, or a park picture.
struct HeatFieldLayer: View {
    let field: HeatField
    let nw: CGPoint, ne: CGPoint, sw: CGPoint

    var body: some View {
        Canvas { ctx, _ in
            // The picture's pixels to the three corners.
            let cw = CGFloat(field.image.width), ch = CGFloat(field.image.height)
            ctx.transform = CGAffineTransform(a: (ne.x - nw.x) / cw, b: (ne.y - nw.y) / cw,
                                              c: (sw.x - nw.x) / ch, d: (sw.y - nw.y) / ch, tx: nw.x, ty: nw.y)
            ctx.draw(Image(decorative: field.image, scale: 1).resizable().interpolation(.high),
                     in: CGRect(x: 0, y: 0, width: cw, height: ch))
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// Keeps a menu open after this item is tapped (iPhone and iPad), so several layers can be switched in a row.
    @ViewBuilder func keepMenuOpen() -> some View {
        #if os(iOS)
        menuActionDismissBehavior(.disabled)
        #else
        self
        #endif
    }
}
