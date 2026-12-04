import DaybreakCore
import Foundation
import Testing

#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

private enum GalleryBuilderFixture {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)

    static func date(_ value: String) -> LocalDate {
        LocalDate(iso8601: value)!
    }

    static func equivalenceSnapshot() -> RepositorySnapshot {
        let day20 = date("2026-11-20")
        let day21 = date("2026-11-21")
        let day22 = date("2026-11-22")
        let future = date("2026-11-24")
        let imageA = wallpaperID("gallery-a")
        let imageB = wallpaperID("gallery-b")
        let imageC = wallpaperID("gallery-c")
        let imageD = wallpaperID("gallery-d")
        let futureImage = wallpaperID("gallery-future")
        let undatedImage = wallpaperID("gallery-undated")
        let occurrenceA = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day20,
            wallpaperID: imageA,
            revision: 0
        )
        let occurrenceB = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day20,
            wallpaperID: imageB,
            revision: 1
        )
        let occurrenceEN = WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: day20,
            wallpaperID: imageA
        )
        let occurrenceC = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day21,
            wallpaperID: imageC
        )
        let occurrenceD = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day21,
            wallpaperID: imageD
        )
        let occurrenceB2 = WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: day21,
            wallpaperID: imageB
        )
        let occurrenceC2 = WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: day22,
            wallpaperID: imageC
        )
        let occurrenceA2 = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day22,
            wallpaperID: imageA
        )
        let occurrenceFuture = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: future,
            wallpaperID: futureImage
        )

        let aThumbnail = asset(imageA, .thumbnail)
        let bThumbnail = asset(imageB, .thumbnail)
        let bOriginal = asset(imageB, .original)
        let cOriginal = asset(imageC, .original)
        let dThumbnail = asset(imageD, .thumbnail)

        return RepositorySnapshot(
            occurrences: [
                occurrenceA,
                occurrenceB,
                occurrenceEN,
                occurrenceC,
                occurrenceD,
                occurrenceB2,
                occurrenceC2,
                occurrenceA2,
                occurrenceFuture
            ],
            metadata: [
                metadata(occurrenceA, wallpaperID: imageA, title: "First metadata"),
                metadata(occurrenceA, wallpaperID: imageB, title: "Later metadata"),
                metadata(
                    occurrenceC,
                    wallpaperID: imageC,
                    title: "URL-correlated metadata",
                    sourceURL: URL(string: "https://example.test/story-c")!
                )
            ],
            wallpapers: [
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: imageA,
                    canonicalTitle: "First wallpaper title",
                    copyright: "First wallpaper copyright",
                    fetchedAt: now
                ),
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: imageA,
                    canonicalTitle: "Last wallpaper title",
                    copyright: "Last wallpaper copyright",
                    fetchedAt: now.addingTimeInterval(1)
                ),
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: imageB,
                    canonicalTitle: "Wallpaper B",
                    fetchedAt: now
                ),
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: imageC,
                    canonicalTitle: "Wallpaper C",
                    fetchedAt: now
                )
            ],
            stories: [
                story("wrong-image", market: .zhCN, date: day20, wallpaperID: imageA,
                      availability: .unavailable(.notProvidedBySource)),
                story("unavailable-b", market: .zhCN, date: day20, wallpaperID: imageB,
                      availability: .unavailable(.notProvidedBySource)),
                story("en-a", market: .enUS, date: day20, wallpaperID: imageA),
                story("url-c", market: .zhCN, date: day21, wallpaperID: nil,
                      sourceURL: URL(string: "https://example.test/story-c")!),
                story("wrong-market-c", market: .zhCN, date: day22, wallpaperID: imageC),
                story("wrong-image-d", market: .zhCN, date: day21, wallpaperID: imageA),
                story("future", market: .zhCN, date: future, wallpaperID: futureImage)
            ],
            assets: [aThumbnail, bThumbnail, bOriginal, cOriginal, dThumbnail],
            missingAssets: [aThumbnail, dThumbnail],
            favoriteWallpaperIDs: [imageA, imageB, imageC, futureImage, undatedImage],
            firstObservedDate: day20
        )
    }

    static func benchmarkSnapshot(years: Int) -> RepositorySnapshot {
        let dates = benchmarkDates(years: years)
        let markets: [Market] = [.zhCN, .enUS, .jaJP]
        var occurrences: [WallpaperOccurrence] = []
        var metadata: [WallpaperMetadataRecord] = []
        var stories: [DailyStoryRecord] = []
        var wallpapers: [WallpaperRecord] = []
        var wallpaperIDs: [WallpaperID] = []

        for (index, date) in dates.enumerated() {
            let wallpaperID = wallpaperID("bench-\(date.iso8601)")
            wallpaperIDs.append(wallpaperID)
            wallpapers.append(
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: wallpaperID,
                    canonicalTitle: "Synthetic \(date.iso8601)",
                    fetchedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
                )
            )
            for (marketIndex, market) in markets.enumerated() {
                let occurrence = WallpaperOccurrence(
                    source: .bing,
                    market: market,
                    localDate: date,
                    wallpaperID: wallpaperID
                )
                let fetchedAt = Date(
                    timeIntervalSince1970: 1_700_000_000 + Double(index * markets.count + marketIndex)
                )
                occurrences.append(occurrence)
                metadata.append(
                    WallpaperMetadataRecord(
                        key: occurrence.id,
                        wallpaperID: wallpaperID,
                        title: "Synthetic \(market.rawValue)",
                        originalLocale: market.rawValue,
                        fetchedAt: fetchedAt
                    )
                )
                stories.append(
                    story(
                        "story-\(date.iso8601)-\(market.rawValue)",
                        market: market,
                        date: date,
                        wallpaperID: wallpaperID,
                        title: "Synthetic title",
                        body: "Synthetic benchmark story text.",
                        fetchedAt: fetchedAt
                    )
                )
            }
        }

        let assets = wallpaperIDs.flatMap { id in
            [AssetKind.thumbnail, .original].map { kind in
                asset(id, kind)
            }
        }
        let favorites = Set(
            wallpaperIDs.enumerated().compactMap { index, id in
                index.isMultiple(of: 10) ? id : nil
            }
        )

        return RepositorySnapshot(
            occurrences: occurrences,
            metadata: metadata,
            wallpapers: wallpapers,
            stories: stories,
            assets: assets,
            favoriteWallpaperIDs: favorites,
            firstObservedDate: dates.first
        )
    }

    static func benchmarkDates(years: Int) -> [LocalDate] {
        var date = LocalDate(year: 2026 - years, month: 1, day: 1)!
        let end = LocalDate(year: 2025, month: 12, day: 31)!
        var dates: [LocalDate] = []
        while date <= end {
            dates.append(date)
            date = date.nextDay!
        }
        return dates
    }

    private static func wallpaperID(_ sourceImageID: String) -> WallpaperID {
        WallpaperID(source: .bing, sourceImageID: sourceImageID)
    }

    private static func metadata(
        _ occurrence: WallpaperOccurrence,
        wallpaperID: WallpaperID,
        title: String,
        sourceURL: URL? = nil
    ) -> WallpaperMetadataRecord {
        WallpaperMetadataRecord(
            key: occurrence.id,
            wallpaperID: wallpaperID,
            title: title,
            sourceURL: sourceURL,
            originalLocale: occurrence.market.rawValue,
            fetchedAt: now
        )
    }

    private static func story(
        _ id: String,
        market: Market,
        date: LocalDate,
        wallpaperID: WallpaperID?,
        sourceURL: URL? = nil,
        title: String = "Synthetic story title",
        body: String? = "Synthetic story body",
        fetchedAt: Date = now,
        availability: StoryAvailability = .available
    ) -> DailyStoryRecord {
        DailyStoryRecord(
            id: id,
            source: .bing,
            market: market,
            date: date,
            associatedWallpaperID: wallpaperID,
            title: title,
            body: availability == .available ? body : nil,
            originalLocale: market.rawValue,
            sourceURL: sourceURL,
            fetchedAt: fetchedAt,
            availability: availability
        )!
    }

    private static func asset(_ wallpaperID: WallpaperID, _ kind: AssetKind) -> CachedImageAsset {
        CachedImageAsset(
            wallpaperID: wallpaperID,
            kind: kind,
            relativePath: "Assets/\(kind.rawValue)/\(AssetIdentity.id(kind: kind, wallpaperID: wallpaperID)).jpg",
            byteCount: 128,
            lastAccessedAt: now
        )
    }
}

// Opt in with DAYBREAK_GALLERY_BENCHMARK=1 in Release; each case measures
// three builder calls. Compare medians only on the same machine/configuration;
// timing is diagnostic, not an assertion.
private func medianMilliseconds(_ operation: () -> Int) -> (milliseconds: Double, outputCount: Int) {
    let clock = ContinuousClock()
    var samples: [Double] = []
    var outputCount = 0
    for _ in 0..<3 {
        let start = clock.now
        outputCount += operation()
        let components = start.duration(to: clock.now).components
        samples.append(
            Double(components.seconds) * 1_000
                + Double(components.attoseconds) / 1e15
        )
    }
    return (samples.sorted()[samples.count / 2], outputCount)
}

#if os(iOS)
private struct MobileGalleryProjection: Equatable {
    let key: OccurrenceKey
    let wallpaperID: WallpaperID
    let title: String?
    let copyright: String?
    let hasThumbnail: Bool
    let hasOriginal: Bool
    let isFavorite: Bool
    let hasAvailableStory: Bool
    let hasUnavailableStory: Bool

    init(_ item: TimelineGalleryItem) {
        key = item.key
        wallpaperID = item.wallpaperID
        title = item.title
        copyright = item.copyright
        hasThumbnail = item.hasThumbnail
        hasOriginal = item.hasOriginal
        isFavorite = item.isFavorite
        hasAvailableStory = item.hasAvailableStory
        hasUnavailableStory = item.hasUnavailableStory
    }
}

private func referenceMobileGallery(
    snapshot: RepositorySnapshot,
    market: Market,
    asOf: LocalDate,
    scope: TimelineGalleryScope
) -> [MobileGalleryProjection] {
    let latest = OccurrenceIndex.latest(snapshot.occurrences)
    let candidates: [WallpaperOccurrence]
    switch scope {
    case .all:
        candidates = latest.filter { $0.market == market && $0.localDate <= asOf }
    case .favorites:
        candidates = latest.filter {
            snapshot.favoriteWallpaperIDs.contains($0.wallpaperID) && $0.localDate <= asOf
        }
    }
    let ordered = candidates.sorted { lhs, rhs in
        if lhs.localDate != rhs.localDate { return lhs.localDate > rhs.localDate }
        if lhs.market != rhs.market { return lhs.market < rhs.market }
        return lhs.wallpaperID < rhs.wallpaperID
    }

    var seenFavorites: Set<WallpaperID> = []
    var result: [MobileGalleryProjection] = []
    for occurrence in ordered {
        if scope == .favorites,
           !seenFavorites.insert(occurrence.wallpaperID).inserted {
            continue
        }
        let metadata = snapshot.metadata(for: occurrence.id)
        let wallpaper = snapshot.wallpapers.first { $0.wallpaperID == occurrence.wallpaperID }
        let match = StoryMatcher.match(
            occurrence: occurrence,
            metadata: metadata,
            stories: snapshot.stories
        )
        let hasUnavailableStory: Bool
        if case .unavailable = match {
            hasUnavailableStory = true
        } else {
            hasUnavailableStory = false
        }
        result.append(
            MobileGalleryProjection(
                TimelineGalleryItem(
                    key: occurrence.id,
                    wallpaperID: occurrence.wallpaperID,
                    title: metadata?.title ?? wallpaper?.canonicalTitle,
                    copyright: metadata?.copyright ?? wallpaper?.copyright,
                    hasThumbnail: snapshot.availableThumbnailIDs.contains(occurrence.wallpaperID),
                    hasOriginal: snapshot.availableOriginalIDs.contains(occurrence.wallpaperID),
                    isFavorite: snapshot.favoriteWallpaperIDs.contains(occurrence.wallpaperID),
                    hasAvailableStory: match.availableStory != nil,
                    hasUnavailableStory: hasUnavailableStory
                )
            )
        )
    }
    return result
}

@Suite("Mobile gallery builder optimization")
struct MobileGalleryBuilderOptimizationTests {
    @Test("indexed gallery output matches the scan-based reference")
    func galleryOutputEquivalence() {
        let snapshot = GalleryBuilderFixture.equivalenceSnapshot()
        let asOf = GalleryBuilderFixture.date("2026-11-22")

        for scope in TimelineGalleryScope.allCases {
            let actual = TimelineGalleryBuilder.items(
                snapshot: snapshot,
                market: .zhCN,
                asOf: asOf,
                scope: scope
            )
            let expected = referenceMobileGallery(
                snapshot: snapshot,
                market: .zhCN,
                asOf: asOf,
                scope: scope
            )
            #expect(actual.map { MobileGalleryProjection($0) } == expected)
        }

        let datedIDs = Set(
            OccurrenceIndex.latest(snapshot.occurrences)
                .filter { $0.localDate <= asOf }
                .map(\.wallpaperID)
        )
        #expect(
            TimelineGalleryBuilder.undatedFavoriteCount(snapshot: snapshot, asOf: asOf)
                == snapshot.favoriteWallpaperIDs.subtracting(datedIDs).count
        )
    }

    @Test("release gallery benchmark uses the shared 1, 3 and 5 year fixture")
    func releaseGalleryBenchmark() {
        guard ProcessInfo.processInfo.environment["DAYBREAK_GALLERY_BENCHMARK"] == "1" else {
            return
        }
        #if DEBUG
        Issue.record("Run DAYBREAK_GALLERY_BENCHMARK with -configuration Release")
        #else
        for years in [1, 3, 5] {
            let snapshot = GalleryBuilderFixture.benchmarkSnapshot(years: years)
            let dates = GalleryBuilderFixture.benchmarkDates(years: years)
            let asOf = dates.last!
            let all = medianMilliseconds {
                TimelineGalleryBuilder.items(
                    snapshot: snapshot,
                    market: .zhCN,
                    asOf: asOf,
                    scope: .all
                ).count
            }
            let favorites = medianMilliseconds {
                TimelineGalleryBuilder.items(
                    snapshot: snapshot,
                    market: .zhCN,
                    asOf: asOf,
                    scope: .favorites
                ).count
            }
            print(
                String(
                    format: "gallery-benchmark target=Mobile years=%d occurrences=%d stories=%d wallpapers=%d assets=%d favorites=%d all=%.2fms favorites=%.2fms",
                    years,
                    snapshot.occurrences.count,
                    snapshot.stories.count,
                    snapshot.wallpapers.count,
                    snapshot.assets.count,
                    snapshot.favoriteWallpaperIDs.count,
                    all.milliseconds,
                    favorites.milliseconds
                )
            )
            #expect(all.outputCount == dates.count)
            #expect(favorites.outputCount == snapshot.favoriteWallpaperIDs.count)
        }
        #endif
    }
}
#elseif os(macOS)
private func referenceMacGallery(
    snapshot: RepositorySnapshot,
    market: Market
) -> [LibraryGalleryItem] {
    var wallpapers: [WallpaperID: WallpaperRecord] = [:]
    for wallpaper in snapshot.wallpapers {
        wallpapers[wallpaper.wallpaperID] = wallpaper
    }
    let thumbnails = snapshot.availableThumbnailIDs
    let originals = snapshot.availableOriginalIDs
    let favorites = snapshot.favoriteWallpaperIDs

    return snapshot.occurrences
        .filter { $0.market == market }
        .sorted { lhs, rhs in
            if lhs.localDate != rhs.localDate { return lhs.localDate > rhs.localDate }
            return lhs.wallpaperID < rhs.wallpaperID
        }
        .map { occurrence in
            let metadata = snapshot.metadata(for: occurrence.id)
            let wallpaper = wallpapers[occurrence.wallpaperID]
            let match = StoryMatcher.match(
                occurrence: occurrence,
                metadata: metadata,
                stories: snapshot.stories
            )
            let hasUnavailableStory: Bool
            if case .unavailable = match {
                hasUnavailableStory = true
            } else {
                hasUnavailableStory = false
            }
            return LibraryGalleryItem(
                occurrence: occurrence,
                title: metadata?.title ?? wallpaper?.canonicalTitle,
                copyright: metadata?.copyright ?? wallpaper?.copyright,
                hasThumbnail: thumbnails.contains(occurrence.wallpaperID),
                hasOriginal: originals.contains(occurrence.wallpaperID),
                isFavorite: favorites.contains(occurrence.wallpaperID),
                hasStory: match.availableStory != nil,
                hasUnavailableStory: hasUnavailableStory
            )
        }
}

@Suite("Mac gallery builder optimization")
struct MacGalleryBuilderOptimizationTests {
    @Test("indexed gallery output matches the scan-based reference")
    func galleryOutputEquivalence() {
        let snapshot = GalleryBuilderFixture.equivalenceSnapshot()
        let actual = LibraryGalleryBuilder.items(snapshot: snapshot, market: .zhCN)
        #expect(actual == referenceMacGallery(snapshot: snapshot, market: .zhCN))
    }

    @Test("release gallery benchmark uses the shared 1, 3 and 5 year fixture")
    func releaseGalleryBenchmark() {
        guard ProcessInfo.processInfo.environment["DAYBREAK_GALLERY_BENCHMARK"] == "1" else {
            return
        }
        #if DEBUG
        Issue.record("Run DAYBREAK_GALLERY_BENCHMARK with -configuration Release")
        #else
        for years in [1, 3, 5] {
            let snapshot = GalleryBuilderFixture.benchmarkSnapshot(years: years)
            let dates = GalleryBuilderFixture.benchmarkDates(years: years)
            let gallery = medianMilliseconds {
                LibraryGalleryBuilder.items(snapshot: snapshot, market: .zhCN).count
            }
            print(
                String(
                    format: "gallery-benchmark target=Mac years=%d occurrences=%d stories=%d wallpapers=%d assets=%d favorites=%d gallery=%.2fms",
                    years,
                    snapshot.occurrences.count,
                    snapshot.stories.count,
                    snapshot.wallpapers.count,
                    snapshot.assets.count,
                    snapshot.favoriteWallpaperIDs.count,
                    gallery.milliseconds
                )
            )
            #expect(gallery.outputCount == dates.count)
        }
        #endif
    }
}
#endif
