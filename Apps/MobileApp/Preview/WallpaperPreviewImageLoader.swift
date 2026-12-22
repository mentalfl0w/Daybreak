import ImageIO
import UIKit

/// Immutable decoded image handed from a background actor to SwiftUI.
///
/// `UIImage` is created from a private `CGImage` and only read afterwards; the
/// box is safe to pass across isolation boundaries.
struct WallpaperPreviewImage: @unchecked Sendable {
    let image: UIImage
    let pixelSize: WallpaperPixelSize
}

private final class PreviewMemoryWarningObserver: @unchecked Sendable {
    private let token: NSObjectProtocol

    init(onWarning: @escaping @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in onWarning() }
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

/// Loads a bounded preview image away from the main actor.
///
/// ImageIO is asked for a transformed thumbnail instead of a full UHD bitmap.
/// Export re-reads the original at export time; this cache only feeds the
/// on-screen composition.
actor WallpaperPreviewImageLoader {
    private struct CacheKey: Hashable {
        let path: String
        let modifiedAt: Date?
        let fileNumber: UInt64?
        let fileSize: UInt64?
        let maximumPixelSize: Int
    }

    private struct Entry {
        let image: WallpaperPreviewImage
        let cost: Int
    }

    private var cache: [CacheKey: Entry] = [:]
    private var insertionOrder: [CacheKey] = []
    private var cachedBytes = 0
    private var memoryWarningObserver: PreviewMemoryWarningObserver?
    private let maximumEntries = 2
    private let maximumBytes = 32 * 1_024 * 1_024

    func load(
        url: URL,
        maximumPixelSize: Int = 3_000
    ) async throws -> WallpaperPreviewImage {
        if memoryWarningObserver == nil {
            memoryWarningObserver = PreviewMemoryWarningObserver { [weak self] in
                Task { await self?.removeAll() }
            }
        }
        guard url.isFileURL else { throw WallpaperPreviewError.notAFileURL }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw WallpaperPreviewError.unreadableFile
        }

        let boundedSize = min(max(maximumPixelSize, 720), 4_096)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = CacheKey(
            path: url.path,
            modifiedAt: attributes?[.modificationDate] as? Date,
            fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
            fileSize: (attributes?[.size] as? NSNumber)?.uint64Value,
            maximumPixelSize: boundedSize
        )
        if attributes != nil, let cached = cache[key] {
            return cached.image
        }

        try Task.checkCancellation()

        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), CGImageSourceGetCount(source) > 0 else {
            throw WallpaperPreviewError.unreadableFile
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
            throw WallpaperPreviewError.unsupportedImage
        }

        try Task.checkCancellation()

        let image = WallpaperPreviewImage(
            image: UIImage(cgImage: cgImage, scale: 1, orientation: .up),
            pixelSize: WallpaperPixelSize(width: cgImage.width, height: cgImage.height)
        )
        if attributes != nil {
            insert(image, cost: cgImage.bytesPerRow * cgImage.height, for: key)
        }
        return image
    }

    func removeAll() {
        cache.removeAll()
        insertionOrder.removeAll()
        cachedBytes = 0
    }

    private func insert(_ image: WallpaperPreviewImage, cost: Int, for key: CacheKey) {
        guard cost <= maximumBytes else { return }
        if let previous = cache.removeValue(forKey: key) {
            cachedBytes -= previous.cost
            insertionOrder.removeAll { $0 == key }
        }
        cache[key] = Entry(image: image, cost: cost)
        cachedBytes += cost
        insertionOrder.append(key)
        while insertionOrder.count > maximumEntries || cachedBytes > maximumBytes {
            let oldest = insertionOrder.removeFirst()
            if let removed = cache.removeValue(forKey: oldest) {
                cachedBytes -= removed.cost
            }
        }
    }
}
