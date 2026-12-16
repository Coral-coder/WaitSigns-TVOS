import CoreGraphics
import Foundation

/// Clean park maps, drawn on the device from OpenStreetMap shapes that the build fetches
/// (Apple/Maps/ParkMaps.json): water, green, plazas, paths, rails and buildings, with no names or
/// labels, drawn as a cartoon guide map of the inside of the park. Waits, heat, closures and you are
/// drawn on top by the map picture view.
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
        let r = await Task.detached(priority: .userInitiated) { render(p, scale: scale) }.value
        guard let r else { return nil }
        let d = Drawn(name: p.name, image: r.image, s: r.s, w: r.w, n: r.n, e: r.e, credit: credit)
        cache[p.name] = d
        return d
    }

    // MARK: Drawing

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// A drawn park and the area it covers (the park itself, a little past its edge).
    struct Rendered {
        let image: CGImage
        let s, w, n, e: Double
    }

    /// Draws the park as a cartoon guide map, about 4096 pixels across its long side, north up: only
    /// the inside of the park, cropped to its edge, in park colours with no text.
    static func render(_ p: Park, scale: Double, longSide: Double = 4096) -> Rendered? {
        // The park's own edge, in stored units (x east, y south from the stored corner).
        let outlinePts = p.outline.flatMap { r in stride(from: 0, to: r.count - 1, by: 2).map { (Double(r[$0]), Double(r[$0 + 1])) } }
        guard let minX = outlinePts.map(\.0).min(), let maxX = outlinePts.map(\.0).max(),
              let minY = outlinePts.map(\.1).min(), let maxY = outlinePts.map(\.1).max(),
              maxX > minX, maxY > minY else { return nil }
        let pad = 0.03 * max(maxX - minX, maxY - minY)
        let x0 = minX - pad, x1 = maxX + pad, y0 = minY - pad, y1 = maxY + pad
        let w = p.w + x0 / scale, e = p.w + x1 / scale, n = p.n - y0 / scale, s = p.n - y1 / scale
        let k = cos((s + n) / 2 * .pi / 180)
        let wide = (e - w) * k, tall = n - s
        let W = (wide >= tall ? longSide : longSide * wide / tall).rounded()
        let H = (wide >= tall ? longSide * tall / wide : longSide).rounded()
        guard let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Top-left origin, y down, like the stored shapes.
        ctx.translateBy(x: 0, y: H)
        ctx.scaleBy(x: 1, y: -1)
        let sx = W / (x1 - x0), sy = H / (y1 - y0)
        let perMeter = W / ((e - w) * 111_320 * k)
        func m(_ meters: Double, min lo: Double = 1) -> Double { max(lo, meters * perMeter) }

        func path(_ flat: [Int], close: Bool) -> CGMutablePath {
            let mp = CGMutablePath()
            var i = 0
            while i + 1 < flat.count {
                let pt = CGPoint(x: (Double(flat[i]) - x0) * sx, y: (Double(flat[i + 1]) - y0) * sy)
                if i == 0 { mp.move(to: pt) } else { mp.addLine(to: pt) }
                i += 2
            }
            if close { mp.closeSubpath() }
            return mp
        }
        func shape(_ rings: [[Int]]) -> CGMutablePath {
            let mp = CGMutablePath()
            for r in rings { mp.addPath(path(r, close: true)) }
            return mp
        }
        func fill(_ mp: CGPath, _ color: CGColor) {
            ctx.addPath(mp); ctx.setFillColor(color); ctx.fillPath(using: .evenOdd)
        }
        func stroke(_ mp: CGPath, _ color: CGColor, _ width: Double) {
            ctx.addPath(mp); ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
        }
        func lines(_ list: [[Int]], _ color: CGColor, _ width: Double, dash: [CGFloat] = [], cap: CGLineCap = .round) {
            ctx.setStrokeColor(color)
            ctx.setLineWidth(width)
            ctx.setLineCap(cap)
            ctx.setLineJoin(.round)
            ctx.setLineDash(phase: 0, lengths: dash)
            for l in list { ctx.addPath(path(l, close: false)) }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        /// A steady pseudo-random number in 0..<1 for a place, so the trees fall the same way every time.
        func noise(_ a: Int, _ b: Int, _ c: Int = 0) -> Double {
            var h = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791))
            h ^= h >> 33; h &*= 0xff51afd7ed558ccd; h ^= h >> 33; h &*= 0xc4ceb9fe1a85ec53; h ^= h >> 33
            return Double(h % 10_000) / 10_000
        }

        // Outside the park: plain, nothing drawn.
        ctx.setFillColor(rgb(0x0E1524))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

        let park = shape(p.outline)
        ctx.saveGState()
        ctx.addPath(park)
        ctx.clip()
        // Lawn.
        fill(park, rgb(0x8CC86A))
        // Gardens and woods: a canopy of round cartoon trees.
        let treeStep = m(9, min: 6), treeR = m(5.5, min: 4)
        for rings in p.layers.green {
            let g = shape(rings)
            fill(g, rgb(0x63A852))
            let box = g.boundingBoxOfPath
            guard box.width > 0, box.height > 0 else { continue }
            ctx.saveGState()
            ctx.addPath(g)
            ctx.clip(using: .evenOdd)
            var row = Int((box.minY / treeStep).rounded(.down))
            while Double(row) * treeStep < box.maxY + treeStep {
                var col = Int((box.minX / treeStep).rounded(.down))
                while Double(col) * treeStep < box.maxX + treeStep {
                    let jx = (noise(col, row, 1) - 0.5) * treeStep * 0.8, jy = (noise(col, row, 2) - 0.5) * treeStep * 0.8
                    let r = treeR * (0.8 + 0.4 * noise(col, row, 3))
                    let c = CGPoint(x: Double(col) * treeStep + jx + (row % 2 == 0 ? 0 : treeStep / 2), y: Double(row) * treeStep + jy)
                    ctx.setFillColor(rgb(0x2E6B33, 0.45))
                    ctx.fillEllipse(in: CGRect(x: c.x - r + r * 0.25, y: c.y - r + r * 0.3, width: 2 * r, height: 2 * r))
                    let shade: [UInt32] = [0x4E9A45, 0x5BAA4C, 0x6CB957, 0x479040]
                    ctx.setFillColor(rgb(shade[Int(noise(col, row, 4) * 4) % 4]))
                    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                    ctx.setFillColor(rgb(0xA6DB7E, 0.55))
                    ctx.fillEllipse(in: CGRect(x: c.x - r * 0.55, y: c.y - r * 0.6, width: r * 0.7, height: r * 0.6))
                    col += 1
                }
                row += 1
            }
            ctx.restoreGState()
        }
        // Water: bright, with a pale shore inside its edge.
        for rings in p.layers.water {
            let wtr = shape(rings)
            fill(wtr, rgb(0x4FB6EA))
            ctx.saveGState()
            ctx.addPath(wtr)
            ctx.clip(using: .evenOdd)
            stroke(wtr, rgb(0xA8E3F8), m(5, min: 3))
            ctx.restoreGState()
            stroke(wtr, rgb(0x2F8FC8), m(0.8))
        }
        // Squares and walkway areas.
        for rings in p.layers.plaza {
            let pl = shape(rings)
            fill(pl, rgb(0xF4E6C3))
            stroke(pl, rgb(0xD8C08E), m(0.6))
        }
        // Backstage roads, quiet.
        lines(p.layers.service, rgb(0xC9C2A4), m(4, min: 2))
        // Walkways: cream with a sandy edge.
        lines(p.layers.path, rgb(0xCDB27E), m(4.6, min: 3))
        lines(p.layers.path, rgb(0xFCF1D2), m(3.2, min: 2))
        // Railroad: wooden ties with a rail on top.
        lines(p.layers.rail, rgb(0x5A3B22), m(3.6, min: 3), dash: [CGFloat(m(0.7)), CGFloat(m(1.4))], cap: .butt)
        lines(p.layers.rail, rgb(0x9A7650), m(1.2))
        // Buildings: bright rooftops with a drop shadow.
        let roofs: [(UInt32, UInt32)] = [(0xE9786B, 0xB4534A), (0xF2B35B, 0xC0843A), (0x7FA9E1, 0x557FB6),
                                         (0xB78BD7, 0x8A62AB), (0xEDD46B, 0xBFA445), (0xE690B1, 0xB66586),
                                         (0x7BC8B6, 0x51998A)]
        let off = m(1.6, min: 1.5)
        for (i, rings) in p.layers.building.enumerated() {
            let b = shape(rings)
            ctx.saveGState()
            ctx.translateBy(x: off, y: off)
            fill(b, rgb(0x1E3A22, 0.35))
            ctx.restoreGState()
            let first = rings.first ?? []
            let (top, edge) = roofs[Int(noise(first.first ?? i, first.count, i) * Double(roofs.count)) % roofs.count]
            fill(b, rgb(top))
            stroke(b, rgb(edge), m(0.7))
        }
        ctx.restoreGState()
        // The park's edge: a hedge.
        stroke(park, rgb(0x3D7A3A), m(6, min: 4))
        stroke(park, rgb(0x5E9E4E), m(2.5, min: 2))
        guard let image = ctx.makeImage() else { return nil }
        return Rendered(image: image, s: s, w: w, n: n, e: e)
    }
}
