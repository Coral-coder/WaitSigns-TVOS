// Map check: reads ParkMaps.json with the app's own decoder, finds each park from points inside it,
// draws it with the app's own drawing code and saves a small picture. Exits 1 if any of that fails.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let json = URL(fileURLWithPath: args[1]), outDir = args.count > 2 ? args[2] : nil
do {
    let file = try JSONDecoder().decode(ParkMaps.File.self, from: Data(contentsOf: json))
    var failed = false
    for p in file.parks {
        // Points spread over the middle of the park, as a park's rides would be.
        let pts = (0..<9).map { i in (lat: p.s + (p.n - p.s) * (0.3 + 0.2 * Double(i % 3)),
                                      lon: p.w + (p.e - p.w) * (0.3 + 0.2 * Double(i / 3))) }
        let found = ParkMaps.park(for: pts, in: file.parks)?.name
        guard let img = ParkMaps.render(p, scale: file.scale)?.image else { print("\(p.name): could not draw"); failed = true; continue }
        print("\(p.name): found as \(found ?? "nothing"), drawn \(img.width)x\(img.height)")
        if found != p.name { failed = true }
        if let outDir {
            let small = CGContext(data: nil, width: img.width / 4, height: img.height / 4, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            small.draw(img, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
            let name = p.name.replacingOccurrences(of: "[^A-Za-z]", with: "", options: .regularExpression)
            let url = URL(fileURLWithPath: "\(outDir)/map-\(name).png") as CFURL
            let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, small.makeImage()!, nil)
            CGImageDestinationFinalize(dest)
        }
    }
    // Heat check: the app's own heat field drawn over Magic Kingdom from sample waits spread over the park,
    // so the look can be seen when the park is closed. Only for the picture; nothing here ships.
    if let outDir, let p = file.parks.first(where: { $0.name == "Magic Kingdom" }),
       let drawn = ParkMaps.render(p, scale: file.scale, longSide: 1400) {
        let base = drawn.image
        let waits: [Double] = [5, 10, 20, 35, 45, 60, 75, 90, 15, 30, 50, 70, 25, 40, 55, 85]
        var spots: [HeatSpot] = []
        for i in 0..<waits.count {
            let a = Double(i) / Double(waits.count) * 2 * .pi, r = 0.12 + 0.1 * Double(i % 3)
            spots.append(HeatSpot(id: "\(i)", coordinate: .init(latitude: (p.s + p.n) / 2 + (p.n - p.s) * r * sin(a),
                                                                 longitude: (p.w + p.e) / 2 + (p.e - p.w) * r * cos(a)),
                                  minutes: waits[i]))
        }
        if let f = HeatField.make(spots) {
            let W = Double(base.width), H = Double(base.height)
            let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: W, height: H))
            ctx.interpolationQuality = .high
            ctx.draw(f.image, in: CGRect(x: (f.w - drawn.w) / (drawn.e - drawn.w) * W, y: (f.s - drawn.s) / (drawn.n - drawn.s) * H,
                                         width: (f.e - f.w) / (drawn.e - drawn.w) * W, height: (f.n - f.s) / (drawn.n - drawn.s) * H))
            let url = URL(fileURLWithPath: "\(outDir)/heat-MagicKingdom.png") as CFURL
            let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
            CGImageDestinationFinalize(dest)
            print("Heat check: field \(f.image.width)x\(f.image.height) drawn over Magic Kingdom")
        } else { print("Heat check: no field made"); failed = true }
    }
    exit(failed ? 1 : 0)
} catch {
    print("ParkMaps.json does not read: \(error)")
    exit(1)
}
