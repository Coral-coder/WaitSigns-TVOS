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
        guard let img = ParkMaps.render(p, scale: file.scale) else { print("\(p.name): could not draw"); failed = true; continue }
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
    exit(failed ? 1 : 0)
} catch {
    print("ParkMaps.json does not read: \(error)")
    exit(1)
}
