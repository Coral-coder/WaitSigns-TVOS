import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Turns any picture into a silhouette: white where the shape is, black round it. A picture with a clear background keeps
/// its own outline, a drawing on a plain background gives what is drawn, and from a photo it takes whoever or whatever
/// stands in front.
enum Silhouette {
    static let side = 512

    struct Mask {
        var w: Int, h: Int
        var on: [Float]
        var share: Float { on.isEmpty ? 0 : on.reduce(0, +) / Float(on.count) }
        /// Nothing at all, or everything, is no shape.
        var isShape: Bool { share > 0.004 && share < 0.97 }
    }

    /// The silhouette of the picture in `data` as a small PNG, or nil when no shape can be told in it.
    static func make(from data: Data) -> Data? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1200] as CFDictionary),
              let mask = shape(in: image) else { return nil }
        return png(mask)
    }

    static func shape(in image: CGImage) -> Mask? {
        guard let p = pixels(image) else { return nil }
        if let m = cutOut(p), m.isShape { return m }
        let plain = drawn(p)
        // Two colours and little else is a drawing; anything else is a photo, and what stands in front is asked for first.
        if let plain, plain.sure, plain.mask.isShape { return plain.mask }
        if let m = inFront(image), m.isShape { return m }
        if let plain, plain.mask.isShape { return plain.mask }
        return nil
    }

    // MARK: Three ways to tell the shape

    private struct Pixels { var w: Int, h: Int, rgba: [UInt8] }

    private static func pixels(_ image: CGImage) -> Pixels? {
        let w = image.width, h = image.height
        guard w > 1, h > 1 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let ok = rgba.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? Pixels(w: w, h: h, rgba: rgba) : nil
    }

    /// The outline of a picture whose background is clear.
    private static func cutOut(_ p: Pixels) -> Mask? {
        var on = [Float](repeating: 0, count: p.w * p.h), clear = 0
        for i in 0..<on.count {
            let a = p.rgba[i * 4 + 3]
            if a < 25 { clear += 1 }
            on[i] = Float(a) / 255
        }
        return clear > on.count / 50 ? Mask(w: p.w, h: p.h, on: on) : nil
    }

    /// Whatever differs from an even background. `sure` when the picture is only that background and one other colour.
    private static func drawn(_ p: Pixels) -> (mask: Mask, sure: Bool)? {
        func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let i = (y * p.w + x) * 4
            return SIMD3(Float(p.rgba[i]), Float(p.rgba[i + 1]), Float(p.rgba[i + 2])) / 255
        }
        func apart(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { let d = a - b; return (d * d).sum().squareRoot() }
        var rim: [SIMD3<Float>] = []
        for x in stride(from: 0, to: p.w, by: 3) { rim.append(at(x, 0)); rim.append(at(x, p.h - 1)) }
        for y in stride(from: 0, to: p.h, by: 3) { rim.append(at(0, y)); rim.append(at(p.w - 1, y)) }
        func middle(_ k: Int) -> Float { rim.map { $0[k] }.sorted()[rim.count / 2] }
        let back = SIMD3(middle(0), middle(1), middle(2))
        guard rim.filter({ apart($0, back) < 0.12 }).count > rim.count * 8 / 10 else { return nil }
        var on = [Float](repeating: 0, count: p.w * p.h), sum = SIMD3<Float>.zero, many = Float(0)
        for y in 0..<p.h { for x in 0..<p.w {
            let c = at(x, y), d = apart(c, back)
            if d > 0.35 { sum += c; many += 1 }
            on[y * p.w + x] = min(1, max(0, (d - 0.14) / 0.24))
        } }
        guard many > 0 else { return nil }
        let ink = sum / many
        var neither = 0
        for y in stride(from: 0, to: p.h, by: 2) { for x in stride(from: 0, to: p.w, by: 2) {
            let c = at(x, y)
            // On the way between the two is only a soft edge.
            let t = min(1, max(0, ((c - back) * (ink - back)).sum() / max(0.001, ((ink - back) * (ink - back)).sum())))
            if apart(c, back + (ink - back) * t) > 0.16 || (t > 0.2 && t < 0.8) { neither += 1 }
        } }
        return (Mask(w: p.w, h: p.h, on: on), neither * 4 < p.w * p.h / 12)
    }

    /// Whoever or whatever stands in front in a photo.
    private static func inFront(_ image: CGImage) -> Mask? {
        let ask = VNGenerateForegroundInstanceMaskRequest()
        let on = VNImageRequestHandler(cgImage: image)
        guard (try? on.perform([ask])) != nil, let found = ask.results?.first, !found.allInstances.isEmpty,
              let b = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: on) else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent32Float, let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var m = Mask(w: w, h: h, on: [Float](repeating: 0, count: w * h))
        for y in 0..<h {
            let r = (base + y * row).assumingMemoryBound(to: Float.self)
            for x in 0..<w { m.on[y * w + x] = min(1, max(0, r[x])) }
        }
        return m
    }

    // MARK: The stamp

    /// The shape alone, as large as fits, in the middle of a square.
    private static func png(_ m: Mask) -> Data? {
        var x0 = m.w, x1 = -1, y0 = m.h, y1 = -1
        for y in 0..<m.h { for x in 0..<m.w where m.on[y * m.w + x] > 0.5 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        guard x1 > x0 + 3, y1 > y0 + 3 else { return nil }
        let grey = m.on.map { UInt8($0 * 255) }
        guard let from = CGDataProvider(data: Data(grey) as CFData),
              let all = CGImage(width: m.w, height: m.h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: m.w, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: from, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let cut = all.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)),
              let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        c.interpolationQuality = .high
        let k = Double(side) * 0.94 / Double(max(cut.width, cut.height)), w = Double(cut.width) * k, h = Double(cut.height) * k
        c.draw(cut, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        guard let image = c.makeImage() else { return nil }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, nil)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }
}
