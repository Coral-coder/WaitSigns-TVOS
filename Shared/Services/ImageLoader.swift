import Foundation
import ImageIO
import CoreGraphics

enum ImageLoader {
    /// Loads a photo scaled to fit the screen, so a 48 MP picture never sits in memory whole.
    nonisolated static func loadScaled(_ url: URL, maxPixel: Int = 3840) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
