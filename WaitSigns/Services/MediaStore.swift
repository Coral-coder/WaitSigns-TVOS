import Foundation
import Observation
import ImageIO
import UIKit

/// Photos and show files sent from the phone. tvOS gives apps no lasting storage beyond the
/// Caches folder, and the system can clear it when the Apple TV runs short of space.
@MainActor
@Observable
final class MediaStore {
    private(set) var photos: [String] = []

    nonisolated static let root: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WaitSigns", isDirectory: true)
    }()
    nonisolated static let photosDir = root.appendingPathComponent("Photos", isDirectory: true)
    nonisolated static let showsDir = root.appendingPathComponent("Shows", isDirectory: true)
    nonisolated static let incomingDir = root.appendingPathComponent("Incoming", isDirectory: true)

    nonisolated static let photoExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif"]
    nonisolated static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    init() {
        for dir in [Self.photosDir, Self.showsDir, Self.incomingDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        reloadPhotos()
    }

    func reloadPhotos() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.photosDir.path)) ?? []
        photos = names.filter { Self.photoExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
    }

    func photoURL(_ name: String) -> URL { Self.photosDir.appendingPathComponent(name) }

    func showFileURL(_ name: String) -> URL { Self.showsDir.appendingPathComponent(name) }

    /// Moves an uploaded file into the photos folder under a safe, unique name.
    @discardableResult
    func addPhoto(from temp: URL, originalName: String) -> String? {
        let ext = (originalName as NSString).pathExtension.lowercased()
        guard Self.photoExtensions.contains(ext) else {
            try? FileManager.default.removeItem(at: temp)
            return nil
        }
        let stem = Self.safeStem(originalName)
        var name = "\(stem).\(ext)"
        var n = 2
        while FileManager.default.fileExists(atPath: Self.photosDir.appendingPathComponent(name).path) {
            name = "\(stem)-\(n).\(ext)"
            n += 1
        }
        do {
            try FileManager.default.moveItem(at: temp, to: Self.photosDir.appendingPathComponent(name))
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return nil
        }
        reloadPhotos()
        return name
    }

    func deletePhoto(_ name: String) {
        guard photos.contains(name) else { return }
        try? FileManager.default.removeItem(at: photoURL(name))
        reloadPhotos()
    }

    /// Moves an uploaded show file into place as `<show id>.<ext>`, replacing the old one.
    func placeShowFile(from temp: URL, showId: UUID, ext: String, replacing old: String?) -> String? {
        let name = "\(showId.uuidString).\(ext)"
        let dest = Self.showsDir.appendingPathComponent(name)
        if let old { try? FileManager.default.removeItem(at: Self.showsDir.appendingPathComponent(old)) }
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: temp, to: dest)
            return name
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return nil
        }
    }

    func deleteShowFiles(_ show: ShowItem) {
        for name in [show.videoFile, show.cueFile].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: Self.showsDir.appendingPathComponent(name))
        }
    }

    func fileExists(_ name: String?) -> Bool {
        guard let name else { return false }
        return FileManager.default.fileExists(atPath: Self.showsDir.appendingPathComponent(name).path)
    }

    nonisolated static func safeStem(_ name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = String(stem.unicodeScalars.filter { allowed.contains($0) }).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "photo" : String(cleaned.prefix(60))
    }

    /// Free space left for uploads, in bytes, or nil when the system won't say.
    nonisolated static func freeSpace() -> Int64? {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Loads a photo scaled to fit the screen, so a 48 MP picture never sits in memory whole.
    nonisolated static func loadScaled(_ url: URL, maxPixel: Int = 3840) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
