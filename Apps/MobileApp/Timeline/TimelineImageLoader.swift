import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// A decoded image that can cross actor boundaries safely.
///
/// `CGImage` is immutable after creation; the wrapper only exists so the
/// compiler does not have to infer sendability for CoreGraphics.
struct TimelineDecodedImage: @unchecked Sendable {
    let cgImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

enum TimelineImageError: Error, Equatable, Sendable {
    case unreadableFile
    case unsupportedImage
    case tooLarge
}

/// Bounded ImageIO decoder for calendar and gallery thumbnails plus the
/// detail hero image.
///
/// Decoding happens off the main actor. Thumbnails are always downsampled and
/// the cache is capped so a long month grid cannot hold full-size bitmaps.
/// One process-wide instance is shared by every scene; decoded entries are
/// keyed by file path, target pixel size and modification date so a refreshed
/// file is not served from a stale cache.
actor TimelineImageLoader {
    static let shared: TimelineImageLoader = {
        let loader = TimelineImageLoader()
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            Task { await loader.removeAll() }
        }
        return loader
    }()

    private struct Key: Hashable {
        let path: String
        let maxPixelSize: Int
        let modifiedAt: Date?
        let fileNumber: UInt64?
        let fileSize: UInt64?
    }

    private var cache: [Key: TimelineDecodedImage] = [:]
    private var insertionOrder: [Key] = []
    private let maximumEntries: Int
    private let maximumBytes = 64 * 1_024 * 1_024
    private var cachedBytes = 0

    init(maximumEntries: Int = 128) {
        self.maximumEntries = max(16, maximumEntries)
    }

    func image(at url: URL, maxPixelSize: Int) throws -> TimelineDecodedImage {
        try Task.checkCancellation()
        let boundedSize = max(64, min(maxPixelSize, 4_096))
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = Key(
            path: url.path,
            maxPixelSize: boundedSize,
            modifiedAt: attributes?[.modificationDate] as? Date,
            fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
            fileSize: (attributes?[.size] as? NSNumber)?.uint64Value
        )
        if attributes != nil, let cached = cache[key] {
            return cached
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw TimelineImageError.unreadableFile
        }

        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), CGImageSourceGetCount(source) > 0 else {
            throw TimelineImageError.unsupportedImage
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
            throw TimelineImageError.unsupportedImage
        }
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw TimelineImageError.unsupportedImage
        }

        try Task.checkCancellation()
        let decoded = TimelineDecodedImage(
            cgImage: cgImage,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
        if attributes != nil { insert(decoded, for: key) }
        return decoded
    }

    func removeAll() {
        cache.removeAll()
        insertionOrder.removeAll()
        cachedBytes = 0
    }

    private func insert(_ image: TimelineDecodedImage, for key: Key) {
        let cost = image.cgImage.bytesPerRow * image.cgImage.height
        guard cost <= maximumBytes else { return }
        if let previous = cache[key] {
            cachedBytes -= previous.cgImage.bytesPerRow * previous.cgImage.height
            insertionOrder.removeAll { $0 == key }
        }
        insertionOrder.append(key)
        cache[key] = image
        cachedBytes += cost
        while insertionOrder.count > maximumEntries || cachedBytes > maximumBytes {
            let oldest = insertionOrder.removeFirst()
            if let removed = cache.removeValue(forKey: oldest) {
                cachedBytes -= removed.cgImage.bytesPerRow * removed.cgImage.height
            }
        }
    }
}
