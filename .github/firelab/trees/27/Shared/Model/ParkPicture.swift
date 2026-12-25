import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A map picture you add for one park, kept on this device only, and the points that line it up with the real
/// park. Each anchor ties a spot on the picture (as a fraction of its width and height, top-left 0,0) to a
/// place's latitude and longitude. Two anchors fit a turn, scale and shift; three or more also fit a stretch
/// (pictures that aren't drawn to scale), by least squares.
struct ParkPicture: Codable, Equatable {
    struct Anchor: Codable, Equatable, Identifiable {
        var id: String          // the place the anchor is (a ride id)
        var name: String
        var x: Double           // 0...1 across the picture
        var y: Double           // 0...1 down the picture
        var lat: Double
        var lon: Double
    }

    let parkId: String
    var anchors: [Anchor] = []
    /// Who the picture belongs to, shown under it (set to "Map © Disney" for a park map PDF).
    var credit: String?

    // MARK: Storage (this device only)

    static func fileURL(_ park: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = park.replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("park-picture-\(safe).img")
    }

    static func hasImage(_ park: String) -> Bool { FileManager.default.fileExists(atPath: fileURL(park).path) }

    static func load(_ park: String) -> ParkPicture {
        if let d = UserDefaults.standard.data(forKey: "parkPicture.\(park)"),
           let p = try? JSONDecoder().decode(ParkPicture.self, from: d), p.parkId == park { return p }
        return ParkPicture(parkId: park)
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "parkPicture.\(parkId)") }
    }

    static func remove(_ park: String) {
        try? FileManager.default.removeItem(at: fileURL(park))
        UserDefaults.standard.removeObject(forKey: "parkPicture.\(park)")
    }

    /// The first page of a PDF map drawn as a picture, 4096 pixels on its long side, as JPEG.
    static func renderPDF(_ url: URL, longSide: CGFloat = 4096) -> Data? {
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let s = longSide / max(box.width, box.height)
        let w = Int(box.width * s), h = Int(box.height * s)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        guard let img = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    // MARK: Fit

    /// Latitude/longitude to a spot on the picture, or nil until there are two anchors.
    var fit: Fit? { Fit(anchors) }

    struct Fit {
        // x = a*e + b*n + c, y = d*e + f*n + g, with e,n meters east/north of the anchors' middle.
        let a, b, c, d, f, g: Double
        let lat0, lon0: Double
        /// Average distance, as a fraction of the picture, between where anchors are and where the fit puts
        /// them. 0 with two anchors (they always fit exactly).
        let error: Double

        init?(_ anchors: [Anchor]) {
            guard anchors.count >= 2 else { return nil }
            let la0 = anchors.map(\.lat).reduce(0, +) / Double(anchors.count)
            let lo0 = anchors.map(\.lon).reduce(0, +) / Double(anchors.count)
            lat0 = la0
            lon0 = lo0
            let k = cos(la0 * .pi / 180)
            let en = anchors.map { (($0.lon - lo0) * 111_320 * k, ($0.lat - la0) * 110_540) }
            if anchors.count == 2 {
                // Turn, scale and shift. North on the picture is up, so the picture's y runs against north:
                // use z = e - i*n for the ground and z = x + i*y for the picture.
                let (g1, g2) = (en[0], en[1])
                let (p1, p2) = ((anchors[0].x, anchors[0].y), (anchors[1].x, anchors[1].y))
                let gz = (g2.0 - g1.0, -(g2.1 - g1.1))
                let pz = (p2.0 - p1.0, p2.1 - p1.1)
                let den = gz.0 * gz.0 + gz.1 * gz.1
                guard den > 1 else { return nil } // anchors less than a meter apart
                let s = ((pz.0 * gz.0 + pz.1 * gz.1) / den, (pz.1 * gz.0 - pz.0 * gz.1) / den)
                // x + iy = s * (e - i n) + t
                a = s.0; b = s.1; d = s.1; f = -s.0
                c = p1.0 - (a * g1.0 + b * g1.1)
                g = p1.1 - (d * g1.0 + f * g1.1)
                error = 0
                return
            }
            // Least squares for each row: [e n 1] * [a b c]' = x.
            var m = [[Double]](repeating: [0, 0, 0], count: 3)
            var vx = [0.0, 0.0, 0.0], vy = [0.0, 0.0, 0.0]
            for (i, p) in en.enumerated() {
                let r = [p.0, p.1, 1.0]
                for u in 0..<3 {
                    for v in 0..<3 { m[u][v] += r[u] * r[v] }
                    vx[u] += r[u] * anchors[i].x
                    vy[u] += r[u] * anchors[i].y
                }
            }
            guard let sx = Self.solve(m, vx), let sy = Self.solve(m, vy) else { return nil }
            a = sx[0]; b = sx[1]; c = sx[2]; d = sy[0]; f = sy[1]; g = sy[2]
            var err = 0.0
            for (i, p) in en.enumerated() {
                let x = a * p.0 + b * p.1 + c, y = d * p.0 + f * p.1 + g
                err += hypot(x - anchors[i].x, y - anchors[i].y)
            }
            error = err / Double(anchors.count)
        }

        /// The spot on the picture (fractions, may fall outside 0...1) for a place.
        func spot(lat: Double, lon: Double) -> (x: Double, y: Double) {
            let k = cos(lat0 * .pi / 180)
            let e = (lon - lon0) * 111_320 * k, n = (lat - lat0) * 110_540
            return (a * e + b * n + c, d * e + f * n + g)
        }

        /// Picture fractions per meter, roughly, for drawing circles of a real size.
        var perMeter: Double { sqrt(abs(a * f - b * d)) }

        private static func solve(_ m: [[Double]], _ v: [Double]) -> [Double]? {
            func det(_ q: [[Double]]) -> Double {
                q[0][0] * (q[1][1] * q[2][2] - q[1][2] * q[2][1])
                    - q[0][1] * (q[1][0] * q[2][2] - q[1][2] * q[2][0])
                    + q[0][2] * (q[1][0] * q[2][1] - q[1][1] * q[2][0])
            }
            let D = det(m)
            guard abs(D) > 1e-9 else { return nil } // anchors in a straight line
            return (0..<3).map { col in
                var q = m
                for r in 0..<3 { q[r][col] = v[r] }
                return det(q) / D
            }
        }
    }
}
