import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// The yule log's own switches, kept between launches. Both start off.
enum YuleChoice {
    static let half = "yule.halfSpeed"
    static let brand = "yule.brand"
}

/// What the logs carry on their sawn ends: nothing, one of the app's own two stamps, or the silhouette sent from the phone.
enum YuleMark: Equatable, Sendable { case none, drawn, own(String) }

/// The silhouette sent from Park Pulse on the phone, white where it burns the log. It is small, so it is kept with the
/// app's settings, which the Apple TV does not clear when it runs short of space.
enum YuleStamp {
    static let side = 512
    static let idKey = "yule.stamp.id"
    private static let pictureKey = "yule.stamp.picture"
    /// Settings on an Apple TV hold half a megabyte altogether.
    private static let most = 160 * 1024

    /// Which picture it is; empty when there is none.
    static var id: String { UserDefaults.standard.string(forKey: idKey) ?? "" }

    static func name(_ data: Data) -> String { SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// Takes the picture in and puts it on the logs. False when it isn't one.
    static func keep(_ data: Data) -> Bool {
        guard data.count <= most, read(data) != nil else { return false }
        let d = UserDefaults.standard
        d.set(data, forKey: pictureKey)
        d.set(name(data), forKey: idKey)
        d.set(true, forKey: YuleChoice.brand)
        return true
    }

    static func remove() {
        UserDefaults.standard.removeObject(forKey: idKey)
        UserDefaults.standard.removeObject(forKey: pictureKey)
    }

    static func picture() -> CGImage? { UserDefaults.standard.data(forKey: pictureKey).flatMap(read) }

    /// Never larger than it is burnt, whatever was sent.
    private static func read(_ data: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(s, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary),
            let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return c.makeImage()
    }
}
