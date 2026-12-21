import AppKit
import ImageIO

/// Immutable decoded image handed from a background actor to SwiftUI.
///
/// `NSImage` is created once from a private `CGImage` and is only read after
/// construction, so sharing this box across isolation boundaries is safe.
struct DecodedImage: @unchecked Sendable {
    let image: NSImage
    let pixelWidth: Int
    let pixelHeight: Int
}

enum ImageDecodeError: Error, LocalizedError {
    case unreadableFile
    case unsupportedImage

    var errorDescription: String? {
        description(in: WallpaperInterfaceLocale.current)
    }

    func description(in locale: Locale) -> String {
        switch self {
        case .unreadableFile: return MacLocalizedString.resolve("无法读取缓存图片", locale: locale)
        case .unsupportedImage: return MacLocalizedString.resolve("缓存图片无法打开", locale: locale)
        }
    }
}

/// Reads and downsamples cached images away from the main actor.
///
/// ImageIO is asked for a bounded thumbnail instead of decoding a full UHD
/// bitmap for the window preview.
actor ImageAssetLoader {
    private struct Key: Hashable {
        let path: String
        let maxPixelSize: Int
        let modifiedAt: Date?
        let fileNumber: UInt64?
        let fileSize: UInt64?
    }

    private struct CacheEntry {
        let image: DecodedImage
        let cost: Int
    }

    private var cache: [Key: CacheEntry] = [:]
    private var insertionOrder: [Key] = []
    private let maximumEntries = 4
    private let maximumBytes = 128 * 1_024 * 1_024
    private var cachedBytes = 0

    func image(at url: URL, maxPixelSize: Int) throws -> DecodedImage {
        try Task.checkCancellation()
        let boundedSize = max(128, min(maxPixelSize, 8_192))
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = Key(
            path: url.path,
            maxPixelSize: boundedSize,
            modifiedAt: attributes?[.modificationDate] as? Date,
            fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
            fileSize: (attributes?[.size] as? NSNumber)?.uint64Value
        )
        if attributes != nil, let cached = cache[key] {
            return cached.image
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ImageDecodeError.unreadableFile
        }

        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), CGImageSourceGetCount(source) > 0 else {
            throw ImageDecodeError.unsupportedImage
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: boundedSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            throw ImageDecodeError.unsupportedImage
        }

        try Task.checkCancellation()
        let decoded = DecodedImage(
            image: NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            ),
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
        if attributes != nil {
            insert(decoded, cost: cgImage.bytesPerRow * cgImage.height, for: key)
        }
        return decoded
    }

    func removeAll() {
        cache.removeAll()
        insertionOrder.removeAll()
        cachedBytes = 0
    }

    private func insert(_ image: DecodedImage, cost: Int, for key: Key) {
        guard cost <= maximumBytes else { return }
        if let previous = cache[key] {
            cachedBytes -= previous.cost
            insertionOrder.removeAll { $0 == key }
        }
        insertionOrder.append(key)
        cache[key] = CacheEntry(image: image, cost: cost)
        cachedBytes += cost
        while insertionOrder.count > maximumEntries || cachedBytes > maximumBytes {
            let oldest = insertionOrder.removeFirst()
            if let removed = cache.removeValue(forKey: oldest) {
                cachedBytes -= removed.cost
            }
        }
    }
}
