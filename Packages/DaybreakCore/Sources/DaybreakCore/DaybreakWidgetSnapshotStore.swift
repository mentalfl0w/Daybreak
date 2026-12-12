import Foundation

/// Atomic, bounded file storage shared by the mobile host and its widget.
///
/// The App Group is only an optional transport. A missing or unauthorized
/// container returns `nil`; it never affects the app's own cache or launch.
public struct DaybreakWidgetSnapshotStore: Sendable {
    public static let todayWidgetKind = "DaybreakWidget"
    public static let favoritesWidgetKind = "DaybreakWidget.Favorites"
    public static let recapWidgetKind = "DaybreakWidget.Recap"
    public static let annualRecapWidgetKind = "DaybreakWidget.AnnualRecap"
    public static let onThisDayWidgetKind = "DaybreakWidget.OnThisDay"
    public static let widgetKinds = [
        todayWidgetKind,
        favoritesWidgetKind,
        recapWidgetKind,
        annualRecapWidgetKind,
        onThisDayWidgetKind
    ]
    /// Kept for callers that refer to the original Today widget kind.
    public static let widgetKind = todayWidgetKind
    public static let maximumSnapshotBytes = 128 * 1_024
    public static let maximumThumbnailBytes = 1_200_000
    public static let maximumQuickFactBytes = 4_096
    public static let maximumFavoriteImages = 6
    public static let maximumOnThisDayImages = 5
    public static let maximumMonthlyRecapImages = 5
    public static let maximumAnnualRecapImages = 5
    public static let maximumRetainedThumbnails =
        maximumFavoriteImages + maximumOnThisDayImages
            + maximumMonthlyRecapImages + maximumAnnualRecapImages + 1

    private static let snapshotFilename = "snapshot.json"
    private let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
            .standardizedFileURL
            .resolvingSymlinksInPath()
    }

    /// Resolves the same cache directory in an optional App Group container.
    /// No default group identifier is embedded in the product.
    public init?(appGroupIdentifier: String?, fileManager: FileManager = .default) {
        let identifier = appGroupIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let identifier, !identifier.isEmpty,
              let containerURL = fileManager.containerURL(
                forSecurityApplicationGroupIdentifier: identifier
              )
        else {
            return nil
        }

        self.init(
            directoryURL: containerURL
                .appendingPathComponent("Library/Caches/DaybreakWidget", isDirectory: true)
        )
    }

    /// Missing, malformed, oversized or unsupported snapshots fail closed.
    /// Version 1 is upgraded in memory and rewritten on the next publication.
    public func read() -> DaybreakWidgetSnapshot? {
        let url = directoryURL.appendingPathComponent(Self.snapshotFilename)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size > 0, size <= Self.maximumSnapshotBytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= Self.maximumSnapshotBytes,
              let snapshot = try? JSONDecoder().decode(DaybreakWidgetSnapshot.self, from: data),
              snapshot.isValid
        else {
            return nil
        }
        return snapshot
    }

    /// Reads only a validated, bounded asset referenced by the supplied image.
    public func readThumbnailData(for image: DaybreakWidgetImageSnapshot) -> Data? {
        guard image.isValid,
              let filename = image.thumbnailFilename,
              DaybreakWidgetImageSnapshot.isSafeThumbnailFilename(filename)
        else {
            return nil
        }

        let url = directoryURL.appendingPathComponent(filename)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size > 0, size <= Self.maximumThumbnailBytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= Self.maximumThumbnailBytes
        else {
            return nil
        }
        return data
    }

    /// Writes immutable thumbnails first, then atomically replaces the
    /// aggregate snapshot. A reader sees one complete publication, never a
    /// partially updated Today/Favorites/Recap combination.
    ///
    /// During offline updates an existing image is retained by wallpaper
    /// content identity. Explicit cache clearing disables retention and removes
    /// every unreferenced widget image after the metadata snapshot is replaced.
    @discardableResult
    public func publish(
        _ input: DaybreakWidgetSnapshotInput,
        retainExistingThumbnails: Bool = true,
        removeUnreferencedThumbnails: Bool = false
    ) throws -> DaybreakWidgetSnapshot {
        if input.favorites.count > Self.maximumFavoriteImages {
            throw DaybreakWidgetSnapshotStoreError.tooManyFavorites
        }
        if input.monthlyImages.count > Self.maximumMonthlyRecapImages {
            throw DaybreakWidgetSnapshotStoreError.tooManyMonthlyImages
        }
        if input.annualImages.count > Self.maximumAnnualRecapImages {
            throw DaybreakWidgetSnapshotStoreError.tooManyAnnualImages
        }
        if input.interfaceLanguageIdentifier.map(DaybreakWidgetSnapshot.isSupportedLanguage) == false {
            throw DaybreakWidgetSnapshotStoreError.invalidLanguage
        }
        if input.recap?.isValid == false
            || input.annualRecap?.isValid == false
            || input.onThisDay?.isValid == false {
            throw DaybreakWidgetSnapshotStoreError.invalidRecap
        }
        for image in input.allImageInputs {
            guard image.wallpaperID.isValid,
                  image.occurrence.map({ $0.isValid && $0.wallpaperID == image.wallpaperID }) ?? true
            else {
                throw DaybreakWidgetSnapshotStoreError.invalidOccurrence
            }
            if image.title?.utf8.count ?? 0 > 2_048
                || image.credit?.utf8.count ?? 0 > 2_048 {
                throw DaybreakWidgetSnapshotStoreError.titleTooLarge
            }
            if image.quickFact?.utf8.count ?? 0 > Self.maximumQuickFactBytes {
                throw DaybreakWidgetSnapshotStoreError.quickFactTooLarge
            }
            if let thumbnailData = image.thumbnailData,
               thumbnailData.isEmpty || thumbnailData.count > Self.maximumThumbnailBytes {
                throw DaybreakWidgetSnapshotStoreError.invalidThumbnailSize
            }
        }
        guard (input.today.map { $0.occurrence != nil } ?? true),
              Set(input.favorites.map { $0.wallpaperID }).count == input.favorites.count,
              Set(input.monthlyImages.map { $0.wallpaperID }).count == input.monthlyImages.count,
              input.monthlyImages.allSatisfy({ image in
                  guard let occurrence = image.occurrence,
                        let recap = input.recap,
                        let range = LocalDateRange(start: recap.rangeStart, end: recap.rangeEnd)
                  else {
                      return false
                  }
                  return range.contains(occurrence.localDate) && occurrence.localDate <= recap.asOf
              }),
              Set(input.annualImages.map { $0.wallpaperID }).count == input.annualImages.count,
              input.annualImages.allSatisfy({ image in
                  guard let occurrence = image.occurrence,
                        let recap = input.annualRecap,
                        let range = LocalDateRange(start: recap.rangeStart, end: recap.rangeEnd)
                  else {
                      return false
                  }
                  return range.contains(occurrence.localDate)
                      && occurrence.localDate <= recap.asOf
                      && recap.months.contains {
                          $0.year == occurrence.localDate.year && $0.month == occurrence.localDate.month
                      }
              }),
              input.totalFavoriteCount >= input.favorites.count,
              input.totalFavoriteCount >= 0
        else {
            throw DaybreakWidgetSnapshotStoreError.invalidSnapshot
        }

        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )

        let previous = read()
        let previousImages = Dictionary(grouping: previous?.allImageSnapshots ?? [], by: \.wallpaperID)
        var thumbnailDataByID: [WallpaperID: Data] = [:]
        for image in input.allImageInputs {
            guard let data = image.thumbnailData else { continue }
            if let existing = thumbnailDataByID[image.wallpaperID], existing != data {
                throw DaybreakWidgetSnapshotStoreError.conflictingThumbnailData
            }
            thumbnailDataByID[image.wallpaperID] = data
        }

        var filenameByID: [WallpaperID: String] = [:]
        for image in input.allImageInputs where filenameByID[image.wallpaperID] == nil {
            let filename: String?
            if removeUnreferencedThumbnails {
                filename = nil
            } else if let data = thumbnailDataByID[image.wallpaperID] {
                filename = try makeFilename(
                    for: image.wallpaperID,
                    data: data,
                    previousImages: previousImages
                )
            } else if retainExistingThumbnails {
                filename = previousImages[image.wallpaperID]?.first(where: { image in
                    readThumbnailData(for: image) != nil
                })?.thumbnailFilename
            } else {
                filename = nil
            }
            if let filename {
                filenameByID[image.wallpaperID] = filename
            }
        }

        let today = input.today.map { image in
            makeSnapshotImage(image, filename: filenameByID[image.wallpaperID])
        }
        let favorites = input.favorites.map { image in
            makeSnapshotImage(image, filename: filenameByID[image.wallpaperID])
        }
        let monthlyImages = input.monthlyImages.map { image in
            makeSnapshotImage(image, filename: filenameByID[image.wallpaperID])
        }
        let annualImages = input.annualImages.map { image in
            makeSnapshotImage(image, filename: filenameByID[image.wallpaperID])
        }
        let onThisDay = input.onThisDay.map { input in
            DaybreakWidgetOnThisDaySnapshot(
                asOf: input.asOf,
                market: input.market,
                firstObservedDate: input.firstObservedDate,
                eligibleYearCount: input.eligibleYearCount,
                observedYearCount: input.observedYearCount,
                images: input.images.map { image in
                    let stored = makeSnapshotImage(
                        image,
                        filename: filenameByID[image.wallpaperID]
                    )
                    return DaybreakWidgetOnThisDayImageSnapshot(
                        wallpaperID: stored.wallpaperID,
                        occurrence: image.occurrence!,
                        title: stored.title,
                        credit: stored.credit,
                        thumbnailFilename: stored.thumbnailFilename
                    )
                },
                eligibleObservedYearCount: input.eligibleObservedYearCount,
                preObservationArchiveYearCount: input.preObservationArchiveYearCount
            )
        }
        let snapshot = DaybreakWidgetSnapshot(
            today: today,
            favorites: favorites,
            totalFavoriteCount: input.totalFavoriteCount,
            recap: input.recap,
            interfaceLanguageIdentifier: input.interfaceLanguageIdentifier,
            annualRecap: input.annualRecap,
            annualImages: annualImages,
            onThisDay: onThisDay,
            monthlyImages: monthlyImages
        )
        guard snapshot.isValid else {
            throw DaybreakWidgetSnapshotStoreError.invalidSnapshot
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        guard data.count <= Self.maximumSnapshotBytes else {
            throw DaybreakWidgetSnapshotStoreError.snapshotTooLarge
        }
        try data.write(
            to: directoryURL.appendingPathComponent(Self.snapshotFilename),
            options: .atomic
        )

        if removeUnreferencedThumbnails {
            try removeAllThumbnails()
        } else {
            pruneThumbnails(keeping: Set(snapshot.allImageSnapshots.compactMap(\.thumbnailFilename)))
        }
        return snapshot
    }

    /// Removes the widget's private copies while retaining source metadata and
    /// recap counts. The app's independent thumbnail cache is not changed here.
    @discardableResult
    public func clearThumbnails() throws -> DaybreakWidgetSnapshot? {
        guard let previous = read() else {
            try removeAllThumbnails()
            return nil
        }
        let input = DaybreakWidgetSnapshotInput(
            today: previous.today.map {
                DaybreakWidgetImageInput(
                    wallpaperID: $0.wallpaperID,
                    occurrence: $0.occurrence,
                    title: $0.title,
                    credit: $0.credit,
                    quickFact: $0.quickFact
                )
            },
            favorites: previous.favorites.map {
                DaybreakWidgetImageInput(
                    wallpaperID: $0.wallpaperID,
                    occurrence: $0.occurrence,
                    title: $0.title,
                    credit: $0.credit,
                    quickFact: $0.quickFact
                )
            },
            totalFavoriteCount: previous.totalFavoriteCount,
            recap: previous.recap,
            interfaceLanguageIdentifier: previous.interfaceLanguageIdentifier,
            annualRecap: previous.annualRecap,
            annualImages: previous.annualImages.map {
                DaybreakWidgetImageInput(
                    wallpaperID: $0.wallpaperID,
                    occurrence: $0.occurrence,
                    title: $0.title,
                    credit: $0.credit,
                    quickFact: $0.quickFact
                )
            },
            onThisDay: previous.onThisDay.map { day in
                DaybreakWidgetOnThisDayInput(
                    asOf: day.asOf,
                    market: day.market,
                    firstObservedDate: day.firstObservedDate,
                    eligibleYearCount: day.eligibleYearCount,
                    observedYearCount: day.observedYearCount,
                    images: day.images.map {
                        DaybreakWidgetImageInput(
                            wallpaperID: $0.wallpaperID,
                            occurrence: $0.occurrence,
                            title: $0.title,
                            credit: $0.credit
                        )
                    },
                    eligibleObservedYearCount: day.eligibleObservedYearCount,
                    preObservationArchiveYearCount: day.preObservationArchiveYearCount
                )
            },
            monthlyImages: previous.monthlyImages.map {
                DaybreakWidgetImageInput(
                    wallpaperID: $0.wallpaperID,
                    occurrence: $0.occurrence,
                    title: $0.title,
                    credit: $0.credit,
                    quickFact: $0.quickFact
                )
            }
        )
        return try publish(
            input,
            retainExistingThumbnails: false,
            removeUnreferencedThumbnails: true
        )
    }

    private func makeFilename(
        for wallpaperID: WallpaperID,
        data: Data,
        previousImages: [WallpaperID: [DaybreakWidgetImageSnapshot]]
    ) throws -> String {
        if let existing = previousImages[wallpaperID]?.first(where: { image in
            readThumbnailData(for: image) == data
        }), let filename = existing.thumbnailFilename {
            return filename
        }

        let newFilename = "thumbnail-\(UUID().uuidString).asset"
        try data.write(
            to: directoryURL.appendingPathComponent(newFilename),
            options: .atomic
        )
        return newFilename
    }

    private func makeSnapshotImage(
        _ image: DaybreakWidgetImageInput,
        filename: String?
    ) -> DaybreakWidgetImageSnapshot {
        DaybreakWidgetImageSnapshot(
            wallpaperID: image.wallpaperID,
            occurrence: image.occurrence,
            title: image.title,
            credit: image.credit,
            thumbnailFilename: filename,
            quickFact: image.quickFact
        )
    }

    private func removeAllThumbnails() throws {
        guard FileManager.default.fileExists(atPath: directoryURL.path) else { return }
        let urls = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for url in urls where DaybreakWidgetImageSnapshot.isSafeThumbnailFilename(url.lastPathComponent) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func pruneThumbnails(keeping currentFilenames: Set<String>) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let thumbnails = urls.filter { url in
            DaybreakWidgetImageSnapshot.isSafeThumbnailFilename(url.lastPathComponent)
        }
        let ordered = thumbnails.sorted { lhs, rhs in
            let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return lhsDate > rhsDate
        }
        var retained = currentFilenames
        for url in ordered where retained.count < Self.maximumRetainedThumbnails {
            retained.insert(url.lastPathComponent)
        }
        for url in thumbnails where !retained.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private extension DaybreakWidgetSnapshotInput {
    var allImageInputs: [DaybreakWidgetImageInput] {
        (today.map { [$0] } ?? []) + favorites + (onThisDay?.images ?? [])
            + monthlyImages + annualImages
    }
}

public enum DaybreakWidgetSnapshotStoreError: Error, Equatable {
    case invalidOccurrence
    case invalidSnapshot
    case invalidRecap
    case invalidLanguage
    case tooManyFavorites
    case tooManyMonthlyImages
    case tooManyAnnualImages
    case conflictingThumbnailData
    case invalidThumbnailSize
    case titleTooLarge
    case quickFactTooLarge
    case snapshotTooLarge

}
