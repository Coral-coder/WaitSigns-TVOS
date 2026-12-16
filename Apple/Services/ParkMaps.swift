import CoreGraphics
import Foundation

/// Clean park maps, drawn on the device from OpenStreetMap shapes that the build fetches
/// (Apple/Maps/ParkMaps.json): water, green, plazas, paths, rails and buildings, with no names or
/// labels. Waits, heat, closures and you are drawn on top by the map picture view.
enum ParkMaps {
    struct File: Decodable {
        let credit: String
        let scale: Double
        let parks: [Park]
    }

    struct Layers: Decodable {
        let water, green, plaza, building: [[[Int]]]
        let path, service, rail: [[Int]]
    }

    struct Park: Decodable {
        let name: String
        let s, w, n, e: Double
        let outline: [[Int]]
        let layers: Layers

        func contains(lat: Double, lon: Double) -> Bool { lat >= s && lat <= n && lon >= w && lon <= e }
        var spanMeters: Double { (e - w) * 111_320 * cos((s + n) / 2 * .pi / 180) }
    }

    /// The maps that came with this build, or nil if this build has none.
    static let file: File? = {
        guard let url = Bundle.main.url(forResource: "ParkMaps", withExtension: "json"),
              let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(File.self, from: d)
    }()

    /// The drawn park whose map covers most of these places (a park's rides), if any.
    static func park(for points: [(lat: Double, lon: Double)], in list: [Park]? = nil) -> Park? {
        guard let parks = list ?? file?.parks, !points.isEmpty else { return nil }
        var best: Park?
        var bestCount = 0
        for p in parks {
            var count = 0
            for pt in points where p.contains(lat: pt.lat, lon: pt.lon) { count += 1 }
            guard count * 2 >= points.count else { continue }
            if count > bestCount || (count == bestCount && p.spanMeters < (best?.spanMeters ?? .infinity)) {
                best = p
                bestCount = count
            }
        }
        return best
    }

    /// One drawn map, ready to show: the picture and the three corners that line it up.
    struct Drawn: Equatable {
        let name: String
        let image: CGImage
        let s, w, n, e: Double
        let credit: String

        var anchors: [ParkPicture.Anchor] {
            [.init(id: "corner-nw", name: "", x: 0, y: 0, lat: n, lon: w),
             .init(id: "corner-ne", name: "", x: 1, y: 0, lat: n, lon: e),
             .init(id: "corner-sw", name: "", x: 0, y: 1, lat: s, lon: w)]
        }

        static func == (a: Drawn, b: Drawn) -> Bool { a.name == b.name && a.image === b.image }
    }

    @MainActor private static var cache: [String: Drawn] = [:]

    /// The map for these places, drawn once and kept for the session.
    @MainActor static func drawn(for points: [(lat: Double, lon: Double)]) async -> Drawn? {
        guard let p = park(for: points), let credit = file?.credit, let scale = file?.scale else { return nil }
        if let d = cache[p.name] { return d }
        let image = await Task.detached(priority: .userInitiated) { render(p, scale: scale) }.value
        guard let image else { return nil }
        let d = Drawn(name: p.name, image: image, s: p.s, w: p.w, n: p.n, e: p.e, credit: credit)
        cache[p.name] = d
        return d
    }

    // MARK: Drawing

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Draws the park about 4096 pixels across its long side, north up.
    static func render(_ p: Park, scale: Double, longSide: Double = 4096) -> CGImage? {
        let k = cos((p.s + p.n) / 2 * .pi / 180)
        let wide = (p.e - p.w) * k, tall = p.n - p.s
        guard wide > 0, tall > 0 else { return nil }
        let W = wide >= tall ? longSide : longSide * wide / tall
        let H = wide >= tall ? longSide * tall / wide : longSide
        guard let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Top-left origin, y down, like the stored shapes.
        ctx.translateBy(x: 0, y: H)
        ctx.scaleBy(x: 1, y: -1)
        let sx = W / ((p.e - p.w) * scale), sy = H / ((p.n - p.s) * scale)
        let perMeter = W / (p.spanMeters)

        func path(_ flat: [Int], close: Bool) -> CGMutablePath {
            let m = CGMutablePath()
            var i = 0
            while i + 1 < flat.count {
                let pt = CGPoint(x: Double(flat[i]) * sx, y: Double(flat[i + 1]) * sy)
                if i == 0 { m.move(to: pt) } else { m.addLine(to: pt) }
                i += 2
            }
            if close { m.closeSubpath() }
            return m
        }
        func fill(_ polys: [[[Int]]], _ color: CGColor, stroke: CGColor? = nil, width: Double = 0) {
            for rings in polys {
                let m = CGMutablePath()
                for r in rings { m.addPath(path(r, close: true)) }
                ctx.addPath(m)
                ctx.setFillColor(color)
                ctx.fillPath(using: .evenOdd)
                if let stroke {
                    ctx.addPath(m)
                    ctx.setStrokeColor(stroke)
                    ctx.setLineWidth(width)
                    ctx.strokePath()
                }
            }
        }
        func lines(_ list: [[Int]], _ color: CGColor, meters: Double, minPx: Double, dash: [CGFloat] = []) {
            ctx.setStrokeColor(color)
            ctx.setLineWidth(max(minPx, meters * perMeter))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineDash(phase: 0, lengths: dash)
            for l in list { ctx.addPath(path(l, close: false)) }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        ctx.setFillColor(rgb(0x0E1524))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        fill([p.outline], rgb(0x1B2539), stroke: rgb(0x34405A), width: max(2, 1.5 * perMeter))
        fill(p.layers.green, rgb(0x1F3F2C))
        fill(p.layers.water, rgb(0x1C4C78))
        fill(p.layers.plaza, rgb(0x3B4152))
        lines(p.layers.service, rgb(0x2F3646), meters: 6, minPx: 2)
        lines(p.layers.path, rgb(0x6C7386), meters: 3.5, minPx: 2)
        lines(p.layers.rail, rgb(0xC08A55), meters: 1.8, minPx: 1.5, dash: [CGFloat(6 * perMeter), CGFloat(3 * perMeter)])
        fill(p.layers.building, rgb(0x4B4560), stroke: rgb(0x625B7A), width: max(1, 0.5 * perMeter))
        return ctx.makeImage()
    }
}
