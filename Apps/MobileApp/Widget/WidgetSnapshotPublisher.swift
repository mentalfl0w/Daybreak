import CoreFoundation
import Darwin
import DaybreakCore
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers
import WidgetKit

struct WidgetSnapshotImageSource: Sendable {
    let wallpaperID: WallpaperID
    let occurrence: WallpaperOccurrence?
    let title: String?
    let credit: String?
    let quickFact: String?
    /// A local cache URL only; the widget publisher never performs network I/O.
    let thumbnailURL: URL?

    init(
        wallpaperID: WallpaperID,
        occurrence: WallpaperOccurrence?,
        title: String?,
        thumbnailURL: URL?,
        credit: String? = nil,
        quickFact: String? = nil
    ) {
        self.wallpaperID = wallpaperID
        self.occurrence = occurrence
        self.title = title
        self.credit = credit
        self.quickFact = quickFact
        self.thumbnailURL = thumbnailURL
    }
}

struct WidgetSnapshotOnThisDayPublication: Sendable {
    let recap: OnThisDayRecap
    let images: [WidgetSnapshotImageSource]
}

struct WidgetSnapshotPublication: Sendable {
    let today: WidgetSnapshotImageSource?
    let favorites: [WidgetSnapshotImageSource]
    let totalFavoriteCount: Int
    let recap: DaybreakWidgetRecapSnapshot?
    let monthlyImages: [WidgetSnapshotImageSource]
    let annualRecap: DaybreakWidgetAnnualRecapSnapshot?
    let annualImages: [WidgetSnapshotImageSource]
    let onThisDay: WidgetSnapshotOnThisDayPublication?
    let interfaceLanguageIdentifier: String?

    init(
        today: WidgetSnapshotImageSource?,
        favorites: [WidgetSnapshotImageSource],
        totalFavoriteCount: Int,
        recap: DaybreakWidgetRecapSnapshot?,
        interfaceLanguageIdentifier: String?,
        annualRecap: DaybreakWidgetAnnualRecapSnapshot? = nil,
        annualImages: [WidgetSnapshotImageSource] = [],
        onThisDay: WidgetSnapshotOnThisDayPublication? = nil,
        monthlyImages: [WidgetSnapshotImageSource] = []
    ) {
        self.today = today
        self.favorites = favorites
        self.totalFavoriteCount = totalFavoriteCount
        self.recap = recap
        self.monthlyImages = monthlyImages
        self.annualRecap = annualRecap
        self.annualImages = annualImages
        self.onThisDay = onThisDay
        self.interfaceLanguageIdentifier = interfaceLanguageIdentifier
    }

    var imageSources: [WidgetSnapshotImageSource] {
        (today.map { [$0] } ?? []) + favorites + (onThisDay?.images ?? [])
            + monthlyImages + annualImages
    }
}

/// Best-effort bridge from the mobile repository into the optional App Group
/// cache consumed by all widget kinds. Newer repository generations always win.
actor WidgetSnapshotPublisher {
    private static let maximumSourceThumbnailBytes = 16_000_000
    private static let maximumThumbnailPixelSize = 1_280
    private static let maximumCachedThumbnailBytes = 16_000_000

    private struct SourceRevision: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init?(url: URL) {
            guard url.isFileURL else { return nil }
            var attributes = stat()
            let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return Darwin.fstatat(AT_FDCWD, path, &attributes, 0)
            }
            guard result == 0, attributes.st_mode & S_IFMT == S_IFREG else { return nil }
            device = attributes.st_dev
            inode = attributes.st_ino
            size = attributes.st_size
            modifiedSeconds = attributes.st_mtimespec.tv_sec
            modifiedNanoseconds = attributes.st_mtimespec.tv_nsec
            changedSeconds = attributes.st_ctimespec.tv_sec
            changedNanoseconds = attributes.st_ctimespec.tv_nsec
        }
    }

    private struct CachedThumbnail {
        let revision: SourceRevision
        let data: Data
    }

    private let store: DaybreakWidgetSnapshotStore?
    private let thumbnailDataLoader: @Sendable (URL?) async -> Data?
    private let timelineReloader: @Sendable () async -> Void
    private let logger = Logger(subsystem: "dev.daybreak", category: "WidgetSnapshot")
    private var newestGeneration: UInt64 = 0
    private var thumbnailCache: [URL: CachedThumbnail] = [:]
    private var thumbnailCacheBytes = 0

    init(bundle: Bundle = .main) {
        let identifier = DaybreakWidgetAppGroupIdentifier.resolve(bundle: bundle)
        self.store = identifier.flatMap {
            DaybreakWidgetSnapshotStore(appGroupIdentifier: $0)
        }
        self.thumbnailDataLoader = { url in
            await Self.readThumbnail(at: url)
        }
        self.timelineReloader = Self.reloadWidgetTimelines
    }

    init(
        store: DaybreakWidgetSnapshotStore?,
        thumbnailDataLoader: @escaping @Sendable (URL?) async -> Data?,
        timelineReloader: @escaping @Sendable () async -> Void
    ) {
        self.store = store
        self.thumbnailDataLoader = thumbnailDataLoader
        self.timelineReloader = timelineReloader
    }

    func isConfigured() -> Bool {
        store != nil
    }

    /// Returns true when this generation was applied or there is no configured
    /// shared container. File reads are awaited off-actor and checked again
    /// before the atomic snapshot write so stale work cannot publish last.
    @discardableResult
    func publish(
        _ publication: WidgetSnapshotPublication,
        generation: UInt64,
        clearThumbnails: Bool = false
    ) async -> Bool {
        guard generation > newestGeneration else { return false }
        newestGeneration = generation
        guard let store else { return true }

        var thumbnailDataByID: [WallpaperID: Data] = [:]
        let sources = publication.imageSources
        if clearThumbnails {
            removeCachedThumbnails()
        } else {
            let referencedURLs = Set(sources.compactMap(\.thumbnailURL))
            for url in thumbnailCache.keys where !referencedURLs.contains(url) {
                removeCachedThumbnail(for: url)
            }
            var unavailableURLs: Set<URL> = []
            for image in sources where thumbnailDataByID[image.wallpaperID] == nil {
                guard generation == newestGeneration else { return false }
                guard let url = image.thumbnailURL, !unavailableURLs.contains(url) else { continue }
                let revision = SourceRevision(url: url)
                if let cached = thumbnailCache[url], cached.revision == revision {
                    thumbnailDataByID[image.wallpaperID] = cached.data
                    continue
                }
                removeCachedThumbnail(for: url)
                guard let data = await thumbnailDataLoader(url) else {
                    unavailableURLs.insert(url)
                    continue
                }
                guard generation == newestGeneration else { return false }
                if let revision, revision == SourceRevision(url: url),
                   !data.isEmpty, data.count <= Self.maximumCachedThumbnailBytes {
                    if thumbnailCacheBytes + data.count > Self.maximumCachedThumbnailBytes {
                        removeCachedThumbnails()
                    }
                    thumbnailCache[url] = CachedThumbnail(revision: revision, data: data)
                    thumbnailCacheBytes += data.count
                }
                thumbnailDataByID[image.wallpaperID] = data
            }
        }
        guard generation == newestGeneration else { return false }

        let input = DaybreakWidgetSnapshotInput(
            today: publication.today.map { image in
                DaybreakWidgetImageInput(
                    wallpaperID: image.wallpaperID,
                    occurrence: image.occurrence,
                    title: image.title,
                    credit: image.credit,
                    thumbnailData: thumbnailDataByID[image.wallpaperID],
                    quickFact: image.quickFact
                )
            },
            favorites: publication.favorites.map { image in
                DaybreakWidgetImageInput(
                    wallpaperID: image.wallpaperID,
                    occurrence: image.occurrence,
                    title: image.title,
                    credit: image.credit,
                    thumbnailData: thumbnailDataByID[image.wallpaperID],
                    quickFact: image.quickFact
                )
            },
            totalFavoriteCount: publication.totalFavoriteCount,
            recap: publication.recap,
            interfaceLanguageIdentifier: publication.interfaceLanguageIdentifier,
            annualRecap: publication.annualRecap,
            annualImages: publication.annualImages.map { image in
                DaybreakWidgetImageInput(
                    wallpaperID: image.wallpaperID,
                    occurrence: image.occurrence,
                    title: image.title,
                    credit: image.credit,
                    thumbnailData: thumbnailDataByID[image.wallpaperID],
                    quickFact: image.quickFact
                )
            },
            onThisDay: publication.onThisDay.map { day in
                DaybreakWidgetOnThisDayInput(
                    asOf: day.recap.asOf,
                    market: day.recap.market,
                    firstObservedDate: day.recap.firstObservedDate,
                    eligibleYearCount: day.recap.eligibleYearCount,
                    observedYearCount: day.recap.observedYearCount,
                    images: day.images.map { image in
                        DaybreakWidgetImageInput(
                            wallpaperID: image.wallpaperID,
                            occurrence: image.occurrence,
                            title: image.title,
                            credit: image.credit,
                            thumbnailData: thumbnailDataByID[image.wallpaperID],
                            quickFact: image.quickFact

                        )
                    },
                    eligibleObservedYearCount: day.recap.eligibleObservedYearCount,
                    preObservationArchiveYearCount: day.recap.preObservationArchiveYearCount
                )
            },
            monthlyImages: publication.monthlyImages.map { image in
                DaybreakWidgetImageInput(
                    wallpaperID: image.wallpaperID,
                    occurrence: image.occurrence,
                    title: image.title,
                    credit: image.credit,
                    thumbnailData: thumbnailDataByID[image.wallpaperID],
                    quickFact: image.quickFact
                )
            }
        )

        do {
            let previous = store.read()
            let published = try store.publish(
                input,
                retainExistingThumbnails: !clearThumbnails,
                removeUnreferencedThumbnails: clearThumbnails
            )
            guard previous != published else { return true }
            await timelineReloader()
            return true
        } catch {
            logFailure(error, operation: "Widget snapshot publication")
            return false
        }
    }

    /// Clears only the widget's image copies; metadata and recap values remain.
    @discardableResult
    func clearThumbnails(generation: UInt64) async -> Bool {
        guard generation > newestGeneration else { return false }
        newestGeneration = generation
        removeCachedThumbnails()
        guard let store else { return true }

        do {
            let previous = store.read()
            let cleared = try store.clearThumbnails()
            guard previous != cleared else { return true }
            await timelineReloader()
            return true
        } catch {
            logFailure(error, operation: "Widget thumbnail clearing")
            return false
        }
    }

    private func removeCachedThumbnail(for url: URL) {
        if let removed = thumbnailCache.removeValue(forKey: url) {
            thumbnailCacheBytes -= removed.data.count
        }
    }

    private func removeCachedThumbnails() {
        thumbnailCache.removeAll()
        thumbnailCacheBytes = 0
    }

    /// Logs validation failures by case and system failures by safe error
    /// metadata only; filesystem paths and user content are never exposed.
    private func logFailure(_ error: Error, operation: String) {
        if let storeError = error as? DaybreakWidgetSnapshotStoreError {
            logger.error(
                "\(operation, privacy: .public) failed: \(String(describing: storeError), privacy: .public). The host app continues without updating the widgets."
            )
            return
        }

        let underlying = error as NSError
        let errorType = String(reflecting: type(of: error))
        logger.error(
            "\(operation, privacy: .public) failed (type: \(errorType, privacy: .public), domain: \(underlying.domain, privacy: .public), code: \(underlying.code, privacy: .public)). The host app continues without updating the widgets."
        )
    }

    private static func reloadWidgetTimelines() async {
        await MainActor.run {
            for kind in DaybreakWidgetSnapshotStore.widgetKinds {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
    }

    private static func readThumbnail(at url: URL?) async -> Data? {
        guard let url else { return nil }
        return await Task.detached(priority: .utility) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.intValue,
                  size > 0,
                  size <= Self.maximumSourceThumbnailBytes,
                  let sourceData = try? Data(contentsOf: url, options: .mappedIfSafe),
                  sourceData.count <= Self.maximumSourceThumbnailBytes,
                  let source = CGImageSourceCreateWithData(sourceData as CFData, nil)
            else {
                return nil
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Self.maximumThumbnailPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else {
                return nil
            }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                return nil
            }
            CGImageDestinationAddImage(
                destination,
                image,
                [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination) else { return nil }
            let data = output as Data
            guard !data.isEmpty,
                  data.count <= DaybreakWidgetSnapshotStore.maximumThumbnailBytes
            else {
                return nil
            }
            return data
        }.value
    }
}
