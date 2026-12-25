import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import PasteMateCore

/// Builds bounded thumbnails off the main thread and keeps a small, discardable cache.
enum ImagePreview {
    private static let imageTypes: Set<String> = ["public.png", "public.jpeg", "public.tiff"]
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func mayHaveImage(_ entry: HistoryEntry) -> Bool {
        entry.items.contains { item in
            item.representations.contains { imageTypes.contains($0.type) || $0.type == "public.file-url" }
        }
    }

    static func thumbnail(for entry: HistoryEntry) -> CGImage? {
        let key = entry.id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }

        // Prefer image data stored in the history; it survives changes to source files.
        for item in entry.items {
            for representation in item.representations where imageTypes.contains(representation.type) {
                if let source = CGImageSourceCreateWithData(representation.data as CFData, nil),
                   let thumbnail = makeThumbnail(source) {
                    cacheThumbnail(thumbnail, for: key)
                    return thumbnail
                }
            }
        }
        // Finder often copies image files as URLs rather than embedding image data.
        for item in entry.items {
            for representation in item.representations where representation.type == "public.file-url" {
                guard let string = String(data: representation.data, encoding: .utf8),
                      let url = URL(string: string), url.isFileURL,
                      let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
                      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let thumbnail = makeThumbnail(source) else { continue }
                // File references can change or disappear after they were copied.
                return thumbnail
            }
        }
        return nil
    }

    private static func makeThumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 600,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func cacheThumbnail(_ image: CGImage, for key: NSString) {
        let cost = image.width * image.height * 4
        cache.setObject(image, forKey: key, cost: cost)
    }
}
