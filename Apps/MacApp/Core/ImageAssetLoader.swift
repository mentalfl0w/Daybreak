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

/// Process-wide budgets prevent multiple windows and image loaders from
/// independently retaining full-sized decoded images.
final class MacDecodedImageCache: @unchecked Sendable {
    enum Category: Hashable {
        case gallery, hero

        var byteLimit: Int {
            switch self {
            case .gallery: 32 * 1_024 * 1_024
            case .hero: 64 * 1_024 * 1_024
            }
        }

        var entryLimit: Int {
            switch self {
            case .gallery: 128
            case .hero: 4
            }
        }
    }

    struct Key: Hashable {
        let path: String
        let maxPixelSize: Int
        let modifiedAt: Date?
        let fileNumber: UInt64?
        let fileSize: UInt64?
        let category: Category
    }

    private struct Entry {
        let image: DecodedImage
        let cost: Int
    }

    static let shared = MacDecodedImageCache()

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private var costs: [Category: Int] = [:]
    private var generation = 0
    private var pressureSource: DispatchSourceMemoryPressure?
    private var closeObserver: NSObjectProtocol?

    init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .global(qos: .utility)
        )
        source.setEventHandler { [weak self] in self?.removeAll() }
        source.resume()
        pressureSource = source
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.removeAll() }
    }

    deinit {
        pressureSource?.cancel()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    func lookup(_ key: Key) -> (DecodedImage?, Int) {
        lock.withLock {
            (entries[key]?.image, generation)
        }
    }

    func insert(_ image: DecodedImage, cost: Int, for key: Key, generation: Int) {
        lock.withLock {
            guard generation == self.generation, cost <= key.category.byteLimit else { return }
            if let previous = entries.removeValue(forKey: key) {
                costs[key.category, default: 0] -= previous.cost
                order.removeAll { $0 == key }
            }
            entries[key] = Entry(image: image, cost: cost)
            order.append(key)
            costs[key.category, default: 0] += cost
            while (costs[key.category, default: 0] > key.category.byteLimit
                   || order.lazy.filter({ $0.category == key.category }).count > key.category.entryLimit),
                  let index = order.firstIndex(where: { $0.category == key.category }) {
                let oldest = order.remove(at: index)
                if let removed = entries.removeValue(forKey: oldest) {
                    costs[key.category, default: 0] -= removed.cost
                }
            }
        }
    }

    func removeAll() {
        lock.withLock {
            generation &+= 1
            entries.removeAll()
            order.removeAll()
            costs.removeAll()
        }
    }
}

/// Reads and downsamples cached images away from the main actor.
actor ImageAssetLoader {
    private let category: MacDecodedImageCache.Category

    init(category: MacDecodedImageCache.Category = .hero) {
        self.category = category
    }

    func image(at url: URL, maxPixelSize: Int) throws -> DecodedImage {
        try Task.checkCancellation()
        let boundedSize = max(128, min(maxPixelSize, 6_144))
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = MacDecodedImageCache.Key(
            path: url.path,
            maxPixelSize: boundedSize,
            modifiedAt: attributes?[.modificationDate] as? Date,
            fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
            fileSize: (attributes?[.size] as? NSNumber)?.uint64Value,
            category: category
        )
        let (cached, generation) = MacDecodedImageCache.shared.lookup(key)
        if attributes != nil, let cached {
            return cached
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
            MacDecodedImageCache.shared.insert(
                decoded, cost: cgImage.bytesPerRow * cgImage.height, for: key, generation: generation
            )
        }
        return decoded
    }

    func removeAll() {
        MacDecodedImageCache.shared.removeAll()
    }
}
