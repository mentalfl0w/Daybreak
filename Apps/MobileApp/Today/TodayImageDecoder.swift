import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Bounded, off-main image decoding for the Today photograph.
///
/// The cached files are full-resolution wallpapers; decoding them at screen
/// size keeps scrolling and window resizing responsive. The decoder returns a
/// `CGImage` so it can cross the concurrency boundary without carrying a UIKit
/// object between actors.
struct TodayImageResourceVersion: Equatable, Sendable {
    let path: String
    let fileNumber: UInt64
    let size: UInt64
    let modifiedAt: Date
    let createdAt: Date?
}

enum TodayImageDecoder {
    nonisolated static func resourceVersion(at url: URL) async -> TodayImageResourceVersion? {
        let task = Task.detached(priority: .utility) { () -> TodayImageResourceVersion? in
            guard !Task.isCancelled,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let fileNumber = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modifiedAt = attributes[.modificationDate] as? Date else { return nil }
            return TodayImageResourceVersion(
                path: url.path,
                fileNumber: fileNumber.uint64Value,
                size: size.uint64Value,
                modifiedAt: modifiedAt,
                createdAt: attributes[.creationDate] as? Date
            )
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
    nonisolated static func downsample(
        at url: URL,
        maxPixelSize: Int
    ) async -> CGImage? {
        let clampedSize = max(64, min(maxPixelSize, 4096))
        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithURL(url as CFURL, [
                kCGImageSourceShouldCache: false
            ] as CFDictionary) else {
                return nil
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: clampedSize
            ]

            guard !Task.isCancelled else { return nil }
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            return Task.isCancelled ? nil : image
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    nonisolated static func downsample(
        data: Data,
        maxPixelSize: Int
    ) async -> CGImage? {
        let clampedSize = max(64, min(maxPixelSize, 4096))
        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(data as CFData, [
                kCGImageSourceShouldCache: false
            ] as CFDictionary) else {
                return nil
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: clampedSize
            ]

            guard !Task.isCancelled else { return nil }
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            return Task.isCancelled ? nil : image
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    @MainActor
    static func image(from cgImage: CGImage?) -> UIImage? {
        guard let cgImage else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
