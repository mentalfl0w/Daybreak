import DaybreakCore
import Foundation
import SwiftUI
import Testing
@testable import DaybreakMobile

// MARK: - Fixtures

private func timelineDate(_ year: Int, _ month: Int, _ day: Int) -> LocalDate {
    LocalDate(year: year, month: month, day: day)!
}

private func timelineKey(_ market: Market, _ date: LocalDate) -> OccurrenceKey {
    OccurrenceKey(source: .bing, market: market, localDate: date)
}

private func timelineSnapshot(
    assets: [CachedImageAsset] = [],
    favorites: Set<WallpaperID> = [],
    includeNovember24: Bool = true,
    additionalOccurrences: [WallpaperOccurrence] = []
) -> RepositorySnapshot {
    let imageA = WallpaperID(source: .bing, sourceImageID: "A")
    let imageB = WallpaperID(source: .bing, sourceImageID: "B")
    let imageC = WallpaperID(source: .bing, sourceImageID: "C")
    var occurrences: [WallpaperOccurrence] = [
        WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: timelineDate(2026, 11, 25),
            wallpaperID: imageB
        ),
        WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: timelineDate(2026, 11, 25),
            wallpaperID: imageC
        ),
        WallpaperOccurrence(
            source: .bing,
            market: .jaJP,
            localDate: timelineDate(2026, 11, 25),
            wallpaperID: imageA
        ),
        WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: timelineDate(2026, 10, 3),
            wallpaperID: imageC
        ),
        WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: timelineDate(2026, 12, 1),
            wallpaperID: imageA
        )
    ]
    if includeNovember24 {
        occurrences.append(
            WallpaperOccurrence(
                source: .bing,
                market: .zhCN,
                localDate: timelineDate(2026, 11, 24),
                wallpaperID: imageA,
                revision: 1
            )
        )
    }
    occurrences.append(contentsOf: additionalOccurrences)
    let metadata = [
        WallpaperMetadataRecord(
            key: timelineKey(.zhCN, timelineDate(2026, 11, 25)),
            wallpaperID: imageB,
            title: "ZH B",
            copyright: "© B",
            originalLocale: "zh-Hans",
            fetchedAt: Date(timeIntervalSince1970: 1_000)
        ),
        WallpaperMetadataRecord(
            key: timelineKey(.enUS, timelineDate(2026, 11, 25)),
            wallpaperID: imageC,
            title: "EN C",
            originalLocale: "en-US",
            fetchedAt: Date(timeIntervalSince1970: 1_001)
        )
    ]
    let wrongImageStory = DailyStoryRecord(
        id: "en-wrong-image",
        source: .bing,
        market: .enUS,
        date: timelineDate(2026, 11, 25),
        associatedWallpaperID: imageA,
        headline: "EN headline",
        body: "EN body",
        originalLocale: "en-US",
        fetchedAt: Date(timeIntervalSince1970: 2_000),
        availability: .available
    )!
    return RepositorySnapshot(
        occurrences: occurrences,
        metadata: metadata,
        wallpapers: [
            WallpaperRecord(
                source: .bing,
                wallpaperID: imageA,
                canonicalTitle: "A",
                fetchedAt: Date(timeIntervalSince1970: 10)
            ),
            WallpaperRecord(
                source: .bing,
                wallpaperID: imageB,
                canonicalTitle: "B",
                fetchedAt: Date(timeIntervalSince1970: 11)
            )
        ],
        stories: [wrongImageStory],
        assets: assets,
        favoriteWallpaperIDs: favorites,
        firstObservedDate: timelineDate(2026, 10, 1),
        observationStartedAt: Date(timeIntervalSince1970: 20)
    )
}

private func timelineNow() -> Date {
    ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z")!
}

// MARK: - Calendar and builders

@Suite("Timeline calendar and archive builders")
struct TimelineBuilderTests {
    @MainActor
    @Test("Two-digit favorites show distinct dates in narrow calendar columns", arguments: [36, 46])
    func favoriteDatesRemainDistinct(width: Int) throws {
        func render(_ day: Int, size: DynamicTypeSize) throws -> Data {
            let label = TimelineDayLabel(
                number: day, hasImage: true, isFuture: false, isToday: false, isFavorite: true
            )
            .frame(width: CGFloat(width), height: size.isAccessibilitySize ? 74 : 48)
            .background(.black)
            .environment(\.dynamicTypeSize, size)
            let image = try #require(ImageRenderer(content: label).cgImage)
            return try #require(image.dataProvider?.data) as Data
        }

        for size in [DynamicTypeSize.large, .accessibility5] {
            let fourteen = try render(14, size: size)
            let fifteen = try render(15, size: size)
            #expect(fourteen != fifteen)
        }
    }

    @Test("Monday-first and Sunday-first grids use the same source dates")
    func calendarLeadingBlanks() throws {
        let snapshot = timelineSnapshot()
        let asOf = timelineDate(2026, 11, 25)
        let month = try TimelineBuilder.month(
            year: 2026,
            month: 11,
            market: .zhCN,
            asOf: asOf,
            snapshot: snapshot
        )
        #expect(TimelineCalendarMath.sundayBasedWeekday(for: timelineDate(2026, 11, 1)) == 0)
        #expect(TimelineCalendarMath.leadingBlankCount(for: month, firstWeekday: 1) == 0)
        #expect(TimelineCalendarMath.leadingBlankCount(for: month, firstWeekday: 2) == 6)
        #expect(month.days.count == 30)
        #expect(month.days.last?.state == .future)
    }

    @Test("Gallery month headings preserve source order, dates and cross-market favorites")
    func galleryMonthSections() {
        let favorites = Set(["A", "B", "C"].map { WallpaperID(source: .bing, sourceImageID: $0) })
        let snapshot = timelineSnapshot(favorites: favorites)
        let items = TimelineGalleryBuilder.items(
            snapshot: snapshot, market: .zhCN, asOf: timelineDate(2026, 11, 25), scope: .all
        )
        let months = TimelineGalleryBuilder.months(in: items)
        #expect(months.map(\.id.id) == ["2026-11", "2026-10"])
        #expect(months.map { $0.items.map(\.date.day) } == [[25, 24], [3]])
        let saved = TimelineGalleryBuilder.items(
            snapshot: snapshot, market: .zhCN, asOf: timelineDate(2026, 11, 25), scope: .favorites
        )
        let groups = TimelineGalleryBuilder.months(in: saved)
        #expect(groups.map(\.id.id) == ["2026-12", "2026-11"])
        #expect(Set(groups.flatMap { $0.items.map(\.market) }) == [.zhCN, .enUS])
        #expect(TimelineGalleryBuilder.months(in: []).isEmpty)
    }

    @Test("Future occurrences never appear in gallery or year statistics")
    func futureContentExcluded() throws {
        let snapshot = timelineSnapshot()
        let asOf = timelineDate(2026, 11, 25)
        let all = TimelineGalleryBuilder.items(
            snapshot: snapshot,
            market: .zhCN,
            asOf: asOf,
            scope: .all
        )
        #expect(all.map(\.date) == [
            timelineDate(2026, 11, 25),
            timelineDate(2026, 11, 24),
            timelineDate(2026, 10, 3)
        ])
        #expect(all.allSatisfy { $0.date <= asOf })

        let year = TimelineYearBuilder.summaries(
            year: 2026,
            markets: [.zhCN],
            snapshot: snapshot,
            asOf: asOf
        )
        #expect(year[10].observedDays == 2)
        #expect(year[9].observedDays == 1)
        #expect(year[11].observedDays == 0)
    }

    @Test("Market choices require a locally available picture")
    func marketChoicesUseCachedImages() {
        let zhImage = WallpaperID(source: .bing, sourceImageID: "cached-thumbnail")
        let enImage = WallpaperID(source: .bing, sourceImageID: "cached-original")
        let jaImage = WallpaperID(source: .bing, sourceImageID: "missing-file")
        let unsupportedImage = WallpaperID(source: .bing, sourceImageID: "unsupported")
        let date = timelineDate(2026, 11, 25)

        let missingThumbnail = CachedImageAsset(
            wallpaperID: jaImage,
            kind: .thumbnail,
            relativePath: "missing-thumbnail.jpg",
            byteCount: 100,
            lastAccessedAt: Date(timeIntervalSince1970: 1)
        )
        let snapshot = RepositorySnapshot(
            occurrences: [
                WallpaperOccurrence(source: .bing, market: .zhCN, localDate: date, wallpaperID: zhImage),
                WallpaperOccurrence(source: .bing, market: .zhCN, localDate: date, wallpaperID: zhImage, revision: 1),
                WallpaperOccurrence(source: .bing, market: .enUS, localDate: date, wallpaperID: enImage),
                WallpaperOccurrence(source: .bing, market: .jaJP, localDate: date, wallpaperID: jaImage),
                WallpaperOccurrence(source: .bing, market: Market("xx-XX"), localDate: date, wallpaperID: unsupportedImage)
            ],
            assets: [
                CachedImageAsset(
                    wallpaperID: zhImage,
                    kind: .thumbnail,
                    relativePath: "cached-thumbnail.jpg",
                    byteCount: 100,
                    lastAccessedAt: Date(timeIntervalSince1970: 1)
                ),
                CachedImageAsset(
                    wallpaperID: enImage,
                    kind: .original,
                    relativePath: "cached-original.jpg",
                    byteCount: 100,
                    lastAccessedAt: Date(timeIntervalSince1970: 1)
                ),
                missingThumbnail,
                CachedImageAsset(
                    wallpaperID: unsupportedImage,
                    kind: .thumbnail,
                    relativePath: "unsupported.jpg",
                    byteCount: 100,
                    lastAccessedAt: Date(timeIntervalSince1970: 1)
                )
            ],
            missingAssets: [missingThumbnail]
        )

        #expect(TimelineMarketBuilder.availableMarkets(snapshot: snapshot) == [.zhCN, .enUS])
    }

    @Test("Favorites are image-level and keep the newest cross-market occurrence")
    func favoriteGalleryDeduplicatesImages() throws {
        let imageA = WallpaperID(source: .bing, sourceImageID: "A")
        let imageC = WallpaperID(source: .bing, sourceImageID: "C")
        let undated = WallpaperID(source: .bing, sourceImageID: "UNDATED")
        let snapshot = timelineSnapshot(favorites: [imageA, imageC, undated])
        let asOf = timelineDate(2026, 11, 25)

        let favorites = TimelineGalleryBuilder.items(
            snapshot: snapshot,
            market: .zhCN,
            asOf: asOf,
            scope: .favorites
        )
        #expect(favorites.count == 2)
        #expect(favorites.contains { $0.wallpaperID == imageA && $0.date == timelineDate(2026, 12, 1) })
        #expect(favorites.contains { $0.wallpaperID == imageC && $0.market == .enUS })
        #expect(TimelineGalleryBuilder.undatedFavoriteCount(snapshot: snapshot, asOf: asOf) == 1)
    }

    @Test("Detail keeps every market separate and never borrows a wrong-image story")
    func detailMultiMarketAndStrictStory() throws {
        let snapshot = timelineSnapshot()
        let asOf = timelineDate(2026, 11, 25)

        let zh = TimelineDetailBuilder.detail(
            target: .day(asOf),
            selectedMarket: .zhCN,
            snapshot: snapshot,
            asOf: asOf
        )
        #expect(zh.title == "ZH B")
        #expect(zh.otherMarkets.map(\.market) == [.enUS, .jaJP])
        #expect(zh.storyStatus.record == nil)

        let en = TimelineDetailBuilder.detail(
            target: .day(asOf),
            selectedMarket: .enUS,
            snapshot: snapshot,
            asOf: asOf
        )
        #expect(en.title == "EN C")
        #expect(en.storyStatus.record == nil)
        #expect(!en.storyStatus.isAvailable)

        let missing = TimelineDetailBuilder.detail(
            target: .day(timelineDate(2026, 11, 20)),
            selectedMarket: .zhCN,
            snapshot: snapshot,
            asOf: asOf
        )
        #expect(missing.day.state == .notRecorded)

        let before = TimelineDetailBuilder.detail(
            target: .day(timelineDate(2026, 8, 1)),
            selectedMarket: .zhCN,
            snapshot: snapshot,
            asOf: asOf
        )
        #expect(before.day.state == .beforeObservationStart)
    }

    @Test("Monthly recap uses only the requested market and caps eligible days at asOf")
    func monthlyRecapMarketAndCoverage() throws {
        let snapshot = timelineSnapshot()
        let asOf = timelineDate(2026, 11, 25)
        let month = try TimelineBuilder.month(
            year: 2026,
            month: 11,
            market: .zhCN,
            asOf: asOf,
            snapshot: snapshot
        )
        let recap = try #require(
            TimelineRecapBuilder.month(
                monthKey: TimelineMonthKey(year: 2026, month: 11),
                month: month,
                snapshot: snapshot,
                asOf: asOf,
                markets: [.zhCN]
            )
        )
        #expect(recap.recap.summary.observedDays == 2)
        #expect(recap.recap.summary.totalOccurrences == 2)
        #expect(recap.recap.summary.eligibleDays == 25)
        #expect(recap.recap.summary.favoriteImageCount == 0)
    }

    @Test("Gallery retains dated history while a monthly recap uses its eligible observation window")
    func galleryAndMonthlyRecapUseDifferentObservationWindows() throws {
        let beforeObservation = timelineDate(2026, 10, 31)
        let firstObserved = timelineDate(2026, 11, 24)
        let asOf = timelineDate(2026, 11, 25)
        let future = timelineDate(2026, 11, 26)
        let snapshot = RepositorySnapshot(
            occurrences: [
                WallpaperOccurrence(
                    source: .bing,
                    market: .zhCN,
                    localDate: beforeObservation,
                    wallpaperID: WallpaperID(source: .bing, sourceImageID: "before-observation")
                ),
                WallpaperOccurrence(
                    source: .bing,
                    market: .zhCN,
                    localDate: firstObserved,
                    wallpaperID: WallpaperID(source: .bing, sourceImageID: "first-observed")
                ),
                WallpaperOccurrence(
                    source: .bing,
                    market: .zhCN,
                    localDate: asOf,
                    wallpaperID: WallpaperID(source: .bing, sourceImageID: "as-of")
                ),
                WallpaperOccurrence(
                    source: .bing,
                    market: .zhCN,
                    localDate: future,
                    wallpaperID: WallpaperID(source: .bing, sourceImageID: "future")
                )
            ],
            firstObservedDate: firstObserved
        )

        let gallery = TimelineGalleryBuilder.items(
            snapshot: snapshot,
            market: .zhCN,
            asOf: asOf,
            scope: .all
        )
        #expect(gallery.map(\.date) == [asOf, firstObserved, beforeObservation])

        let month = try TimelineBuilder.month(
            year: 2026,
            month: 11,
            market: .zhCN,
            asOf: asOf,
            snapshot: snapshot
        )
        let recap = try #require(
            TimelineRecapBuilder.month(
                monthKey: TimelineMonthKey(year: 2026, month: 11),
                month: month,
                snapshot: snapshot,
                asOf: asOf,
                markets: [.zhCN]
            )
        )
        #expect(recap.recap.days.map(\.date) == [firstObserved, asOf])
        #expect(recap.recap.summary.effectiveRange?.start == firstObserved)
        #expect(recap.recap.summary.effectiveRange?.end == asOf)
        #expect(recap.recap.summary.eligibleDays == 2)
    }

    @Test("Favorites recap separates dated and undated favorites")
    func favoritesRecap() {
        let imageA = WallpaperID(source: .bing, sourceImageID: "A")
        let undated = WallpaperID(source: .bing, sourceImageID: "UNDATED")
        let snapshot = timelineSnapshot(favorites: [imageA, undated])
        let recap = TimelineRecapBuilder.favorites(
            snapshot: snapshot,
            asOf: timelineDate(2026, 11, 25)
        )
        #expect(recap.recap.favoriteImageCount == 2)
        #expect(recap.recap.datedFavoriteImageCount == 1)
        #expect(recap.recap.undatedFavoriteImageCount == 1)
        #expect(recap.undatedFavoriteCount == 1)
    }
}

@Suite("Timeline responsive presentation")
struct TimelinePresentationTests {
    @Test("Split layout requires both a wide and sufficiently tall window")
    func splitLayoutThresholds() {
        for width: CGFloat in [759, 760, 761] {
            for height: CGFloat in [499, 500, 501] {
                let size = CGSize(width: width, height: height)
                #expect(MobileSplitLayout.fits(size) == (width >= 760 && height >= 500))
            }
        }
        #expect(!MobileSplitLayout.fits(CGSize(width: 759, height: 900)))
        #expect(!MobileSplitLayout.fits(CGSize(width: 844, height: 390)))
        #expect(!MobileSplitLayout.fits(CGSize(width: 1024, height: 499)))
        #expect(MobileSplitLayout.fits(CGSize(width: 760, height: 500)))
        #expect(MobileSplitLayout.fits(CGSize(width: 1024, height: 768)))
    }
    @Test("Occurrence detail navigation follows the measured Timeline layout")
    func occurrenceDetailPathUsesTimelineLayout() {
        let route = TimelineDetailRoute.occurrence(
            timelineKey(.zhCN, timelineDate(2026, 11, 24))
        )

        #expect(
            TimelineLayout.detailNavigationPath(
                for: route,
                in: CGSize(width: 700, height: 700)
            ) == [route]
        )
        #expect(
            TimelineLayout.detailNavigationPath(
                for: route,
                in: CGSize(width: 760, height: 500)
            ).isEmpty
        )
        #expect(
            TimelineLayout.detailNavigationPath(
                for: route,
                in: CGSize(width: 1024, height: 499)
            ) == [route]
        )
    }

    @Test("Split layout keeps the calendar readable without squeezing the detail column")
    func splitColumnWidthsPreserveMinimums() {
        for totalWidth: CGFloat in [760, 834, 1024, 1366] {
            let listWidth = TimelineLayout.listColumnWidth(for: totalWidth)
            #expect(listWidth >= 360)
            #expect(listWidth <= 560)
            #expect(totalWidth - listWidth >= 380)
        }
    }

    @Test("Month header and short date formatting preserve a source-local calendar date")
    func sourceLocalMonthAndDateFormatting() {
        let locale = Locale(identifier: "en_US_POSIX")
        let timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = timelineDate(2026, 11, 25)

        #expect(
            TimelinePresentation.monthTitle(
                TimelineMonthKey(year: date.year, month: date.month),
                locale: locale,
                timeZone: timeZone
            ) == "November 2026"
        )
        let shortDate = TimelinePresentation.shortDate(date, locale: locale, timeZone: timeZone)
        // Foundation's localized month can be numeric or abbreviated across OS versions.
        #expect(shortDate.contains("25"))
        #expect(shortDate.contains("2026"))
        #expect(shortDate.localizedCaseInsensitiveContains("nov") || shortDate.contains("11"))
    }
}


// MARK: - Model

private final class TimelineTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }
    func now() -> Date { lock.withLock { value } }
    func advance(by interval: TimeInterval) {
        lock.withLock { value = value.addingTimeInterval(interval) }
    }
}

@MainActor
private final class TimelineFakeStore: TimelineDataStore {
    var selectedMarket: Market = .zhCN
    var dataRevision = 0
    var timelineEvictionRevision: UInt64 = 0
    var snapshot: RepositorySnapshot
    var failEnsure = false
    private(set) var ensureCalls: [AssetKind] = []
    private(set) var snapshotCalls = 0

    init(snapshot: RepositorySnapshot) {
        self.snapshot = snapshot
    }

    func setSelectedMarket(_ market: Market) async {
        selectedMarket = market
        dataRevision += 1
    }

    func timelineSnapshot() async throws -> RepositorySnapshot {
        snapshotCalls += 1
        return snapshot
    }

    func timelineAssetURL(kind: AssetKind, wallpaperID: WallpaperID) async -> URL? {
        guard let asset = snapshot.asset(kind: kind, for: wallpaperID) else { return nil }
        return URL(fileURLWithPath: "/tmp/timeline-tests/\(asset.relativePath)")
    }

    func timelineEnsureAsset(
        kind: AssetKind,
        for occurrence: WallpaperOccurrence,
        allowNetwork: Bool
    ) async throws -> URL {
        ensureCalls.append(kind)
        if failEnsure { throw CocoaError(.fileNoSuchFile) }
        let url = URL(fileURLWithPath: "/tmp/timeline-tests/\(kind.rawValue)-\(occurrence.wallpaperID.sourceImageID).jpg")
        let asset = CachedImageAsset(
            wallpaperID: occurrence.wallpaperID,
            kind: kind,
            relativePath: url.lastPathComponent,
            byteCount: 100,
            lastAccessedAt: Date()
        )
        replaceSnapshot(assets: snapshot.assets.filter { $0.id != asset.id } + [asset])
        dataRevision += 1
        return url
    }

    private(set) var recordedSelections: [OccurrenceKey] = []
    func recordCurrentSelection(_ key: OccurrenceKey, wallpaperID: WallpaperID) async {
        recordedSelections.append(key)
    }

    func timelineSetFavorite(_ wallpaperID: WallpaperID, isFavorite: Bool) async throws {
        var favorites = snapshot.favoriteWallpaperIDs
        if isFavorite {
            favorites.insert(wallpaperID)
        } else {
            favorites.remove(wallpaperID)
        }
        replaceSnapshot(favorites: favorites)
        dataRevision += 1
    }

    func replaceSnapshot(
        occurrences: [WallpaperOccurrence]? = nil,
        assets: [CachedImageAsset]? = nil,
        favorites: Set<WallpaperID>? = nil
    ) {
        snapshot = RepositorySnapshot(
            occurrences: occurrences ?? snapshot.occurrences,
            metadata: snapshot.metadata,
            wallpapers: snapshot.wallpapers,
            stories: snapshot.stories,
            assets: assets ?? snapshot.assets,
            favoriteWallpaperIDs: favorites ?? snapshot.favoriteWallpaperIDs,
            pinnedOccurrences: snapshot.pinnedOccurrences,
            appliedWallpapers: snapshot.appliedWallpapers,
            firstObservedDate: snapshot.firstObservedDate,
            observationStartedAt: snapshot.observationStartedAt
        )
    }
}

@Suite("Timeline model navigation")
@MainActor
struct TimelineModelTests {
    @Test("Revisits reuse a current snapshot but revalidate images and later revisions")
    func revisitSynchronization() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.synchronize()
        let selected = model.detail?.key
        let imageRevision = model.imageRevision

        await model.synchronize(refreshImages: true)
        #expect(store.snapshotCalls == 1)
        #expect(model.imageRevision != imageRevision)
        #expect(model.detail?.key == selected)

        let image = WallpaperID(source: .bing, sourceImageID: "B")
        store.replaceSnapshot(favorites: [image])
        store.dataRevision += 1
        await model.synchronize()
        #expect(store.snapshotCalls == 2)
        #expect(model.isFavorite(image))
        #expect(model.detail?.key == selected)

        store.selectedMarket = .enUS
        await model.synchronize()
        #expect(store.snapshotCalls == 3)
        #expect(model.market == .enUS)
    }

    @Test("Revisit drops an evicted original without a content change")
    func revisitAfterEviction() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let id = WallpaperID(source: .bing, sourceImageID: "B")
        store.replaceSnapshot(assets: [CachedImageAsset(
            wallpaperID: id, kind: .original, relativePath: "b.jpg",
            byteCount: 100, lastAccessedAt: Date(timeIntervalSince1970: 1)
        )])
        let model = TimelineModel(store: store, now: timelineNow)
        await model.synchronize()
        #expect(model.detail?.hasOriginal == true)
        store.replaceSnapshot(assets: [])
        store.timelineEvictionRevision += 1
        await model.synchronize(refreshImages: true)
        #expect(model.detail?.hasOriginal == false)
    }

    @Test("Revisit checks the market-local day even without a revision")
    func revisitAfterDayChange() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let clock = TimelineTestClock(timelineNow())
        let model = TimelineModel(store: store, now: { clock.now() })
        await model.synchronize()
        let selected = model.detail?.key

        clock.advance(by: 24 * 60 * 60)
        await model.synchronize()
        #expect(store.snapshotCalls == 2)
        #expect(model.asOf == timelineDate(2026, 11, 26))
        #expect(model.detail?.key == selected)
    }

    @Test("Explicit refresh reads changes even when the revision is unchanged")
    func explicitRefreshWithoutRevision() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        let image = WallpaperID(source: .bing, sourceImageID: "B")
        store.replaceSnapshot(favorites: [image])

        await model.refresh()
        #expect(store.snapshotCalls == 2)
        #expect(model.isFavorite(image))
    }

    @Test("Asset-only refresh preserves search and favorite changes invalidate it")
    func searchRefreshDependencies() async throws {
        let id = WallpaperID(source: .bing, sourceImageID: "B")
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        let before = try await model.search(query: "ZH B", scope: .all)
        let revision = model.searchSnapshotRevision

        let asset = CachedImageAsset(
            wallpaperID: id, kind: .thumbnail, relativePath: "b.jpg",
            byteCount: 100, lastAccessedAt: Date(timeIntervalSince1970: 1)
        )
        store.replaceSnapshot(assets: [asset])
        await model.refresh()
        let afterAssetRefresh = try await model.search(query: "ZH B", scope: .all)
        #expect(model.searchSnapshotRevision == revision)
        #expect(afterAssetRefresh == before)
        #expect(model.detail?.hasThumbnail == true)

        store.replaceSnapshot(favorites: [id])
        await model.refresh()
        #expect(model.searchSnapshotRevision != revision)
        let favorites = try await model.search(
            query: "ZH B", scope: TimelineSearchScope(favoritesOnly: true)
        )
        #expect(favorites.contains { $0.occurrence.wallpaperID == id })
    }

    @Test("Read-only cross-market links keep the preference and exact record")
    func readOnlyCrossMarket() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        let key = timelineKey(.jaJP, timelineDate(2026, 11, 25))
        let id = WallpaperID(source: .bing, sourceImageID: "A")
        await model.open(key: key, wallpaperID: id)

        #expect(store.selectedMarket == .zhCN)
        #expect(store.dataRevision == 0)
        #expect(model.market == .zhCN)
        #expect(model.detail?.key == key)
        #expect(model.detail?.wallpaperID == id)

        await model.refresh()
        #expect(model.detail?.key == key)
        #expect(model.detail?.wallpaperID == id)
        #expect(store.dataRevision == 0)

        await store.setSelectedMarket(.enUS)
        await model.refresh()
        #expect(model.detail?.key == key)
        #expect(model.detail?.wallpaperID == id)
        #expect(model.market == .enUS)
    }

    @Test("Viewer keeps search alternatives grouped under their photo")
    func groupedViewerAlternatives() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        let key = timelineKey(.jaJP, timelineDate(2026, 11, 25))
        let id = WallpaperID(source: .bing, sourceImageID: "A")
        let alternative = timelineKey(.zhCN, timelineDate(2026, 11, 24))
        model.activeViewerCollection = [MemoryGalleryItem(
            id: id.description, occurrenceID: key, wallpaperID: id, dateText: "25", title: nil,
            sourceText: nil, isFavorite: false,
            occurrences: [MemoryGalleryOccurrence(id: alternative, dateText: "24", sourceText: "CN", title: nil)]
        )]
        model.selectTarget(.occurrence(alternative), recordSelection: false, wallpaperID: id)
        let items = model.viewerItems(locale: Locale(identifier: "en"))
        #expect(items.count == 1)
        #expect(items.first?.occurrenceID == alternative)
        #expect(items.first?.occurrences.first?.id == alternative)
    }

    @Test("Changed or missing links do not silently select a replacement")
    func changedPhotoRequiresConsent() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        let original = try #require(model.detail?.key)
        let key = timelineKey(.jaJP, timelineDate(2026, 11, 25))
        await model.open(key: key, wallpaperID: WallpaperID(source: .bing, sourceImageID: "removed"))
        #expect(model.detail?.key == original)
        #expect(model.changedPhoto?.id == key)
        model.acceptChangedPhoto()
        #expect(model.detail?.key == key)
        #expect(model.detail?.wallpaperID?.sourceImageID == "A")

        await model.open(key: timelineKey(.jaJP, timelineDate(2025, 11, 25)), wallpaperID: nil)
        #expect(model.detail?.key == key)
        #expect(model.error?.kind == .dateNotAvailable)
        #expect(model.missingPhoto?.key == timelineKey(.jaJP, timelineDate(2025, 11, 25)))
        #expect(store.dataRevision == 0)
    }

    @Test("Exact link retains an older revision rather than today's replacement")
    func oldRevision() async throws {
        let date = timelineDate(2026, 11, 25)
        let key = timelineKey(.jaJP, date)
        let previous = WallpaperID(source: .bing, sourceImageID: "previous")
        let earlier = WallpaperOccurrence(source: .bing, market: .jaJP, localDate: date,
                                          wallpaperID: previous, revision: 0)
        let revised = WallpaperOccurrence(source: .bing, market: .jaJP, localDate: date,
                                          wallpaperID: WallpaperID(source: .bing, sourceImageID: "A"), revision: 1)
        let store = TimelineFakeStore(snapshot: timelineSnapshot(additionalOccurrences: [earlier, revised]))
        let model = TimelineModel(store: store, now: timelineNow)
        await model.open(key: key, wallpaperID: previous)
        #expect(model.detail?.wallpaperID == previous)
        #expect(model.detail?.key == key)
        #expect(store.dataRevision == 0)
    }

    @Test("Archived future occurrence remains accessible without changing market")
    func archivedFuture() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        let key = timelineKey(.zhCN, timelineDate(2026, 12, 1))
        await model.open(key: key, wallpaperID: WallpaperID(source: .bing, sourceImageID: "A"))
        #expect(model.detail?.key == key)
        #expect(model.detail?.wallpaperID?.sourceImageID == "A")
        #expect(store.dataRevision == 0)
    }

    @Test("Initial load selects market-local today and exposes all markets on that date")
    func initialSelection() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()

        #expect(model.loadState == .ready)
        #expect(model.market == .zhCN)
        #expect(model.asOf == timelineDate(2026, 11, 25))
        #expect(model.selectedDate == model.asOf)
        #expect(model.detail?.title == "ZH B")
        #expect(model.detail?.otherMarkets.count == 2)
        #expect(model.galleryItems.count == 3)
        #expect(model.yearMonths.count == 12)
        #expect(model.monthRecap?.recap.summary.observedDays == 2)
    }

    @Test("Choosing another market's gallery item keeps the calendar market")
    func galleryItemDoesNotChangeMarket() async throws {
        let imageC = WallpaperID(source: .bing, sourceImageID: "C")
        let store = TimelineFakeStore(snapshot: timelineSnapshot(favorites: [imageC]))
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        model.setGalleryScope(.favorites)

        let item = try #require(model.galleryItems.first)
        #expect(item.market == .enUS)
        model.selectGalleryItem(item)

        #expect(model.market == .zhCN)
        #expect(model.detail?.market == item.market)
        #expect(model.detail?.date == item.date)
        #expect(model.selectedDate == item.date)
    }

    @Test("Market switch preserves the inspected date and never invents a thumbnail")
    func marketSwitchAndMissingAssets() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()

        await model.setMarket(.enUS)
        #expect(store.selectedMarket == .enUS)
        #expect(model.market == .enUS)
        #expect(model.selectedDate == timelineDate(2026, 11, 25))
        #expect(model.detail?.title == "EN C")
        #expect(model.detail?.hasThumbnail == false)
        #expect(model.detail?.hasOriginal == false)
    }

    @Test("Favorite toggle updates detail and recap, and is image-level")
    func favoriteToggle() async throws {
        let imageB = WallpaperID(source: .bing, sourceImageID: "B")
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()

        #expect(!model.isFavorite(imageB))
        await model.toggleFavorite(imageB)
        #expect(model.isFavorite(imageB))
        #expect(model.detail?.isFavorite == true)

        await model.toggleFavorite(imageB)
        #expect(!model.isFavorite(imageB))
    }

    @Test("Moving to another month clears a selection that is no longer visible")
    func monthNavigationClearsSelection() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        #expect(model.selectedDate != nil)

        model.goToPreviousMonth()
        #expect(model.monthKey == TimelineMonthKey(year: 2026, month: 10))
        #expect(model.selectedDate == nil)
        #expect(model.detail == nil)
        #expect(model.canGoToNextMonth)
    }

    @Test("Navigation snapshots restore detail and collection without changing preference")
    func navigationRestore() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        model.setSection(.recap)
        model.setRecapScope(.year)
        model.setRecapMarketScope(.currentMarket)
        model.setGalleryScope(.favorites)
        model.setOriginalsOnly(true)
        model.readingAnchor = "paragraph-2"
        let saved = model.captureNavigation()
        model.setSection(.calendar)
        model.setRecapScope(.month)
        model.setRecapMarketScope(.allMarkets)
        model.setGalleryScope(.all)
        model.setOriginalsOnly(false)
        model.selectTarget(.occurrence(timelineKey(.jaJP, timelineDate(2026, 11, 25))))
        model.restoreNavigation(saved)
        #expect(model.section == .recap)
        #expect(model.recapScope == .year)
        #expect(model.recapMarketScope == .currentMarket)
        #expect(model.galleryScope == .favorites)
        #expect(model.originalsOnly)
        #expect(model.readingAnchor == "paragraph-2")
        #expect(model.detail?.wallpaperID?.sourceImageID == "B")
        #expect(store.dataRevision == 0)
        #expect(store.recordedSelections.isEmpty)
    }

    @Test("Refresh reports a removed exact photo instead of showing a blank day")
    func refreshMissingExactPhoto() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        let key = timelineKey(.zhCN, timelineDate(2026, 11, 24))
        let image = WallpaperID(source: .bing, sourceImageID: "A")
        await model.open(key: key, wallpaperID: image)
        store.snapshot = timelineSnapshot(includeNovember24: false)
        await model.refresh()
        #expect(model.detail == nil)
        #expect(model.missingPhoto?.key == key)
        #expect(model.missingPhoto?.wallpaperID == image)
        #expect(model.error?.kind == .dateNotAvailable)
        store.snapshot = timelineSnapshot()
        await model.retryMissingPhoto()
        #expect(model.detail?.wallpaperID == image)
        #expect(model.missingPhoto == nil)
    }

    @Test("Refresh requires consent when an exact image was replaced")
    func refreshChangedExactPhoto() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        let key = timelineKey(.jaJP, timelineDate(2026, 11, 25))
        let original = WallpaperID(source: .bing, sourceImageID: "A")
        let replacement = WallpaperID(source: .bing, sourceImageID: "replacement")
        await model.open(key: key, wallpaperID: original)
        let revised = WallpaperOccurrence(source: key.source, market: key.market,
                                          localDate: key.localDate, wallpaperID: replacement, revision: 2)
        store.replaceSnapshot(occurrences: store.snapshot.occurrences.filter { $0.id != key } + [revised])
        await model.refresh()
        #expect(model.detail == nil)
        #expect(model.changedPhoto?.wallpaperID == replacement)
        model.acceptChangedPhoto()
        #expect(model.detail?.wallpaperID == replacement)
    }

    @Test("Other-market selection retains its exact image through a newer revision")
    func marketSelectionKeepsImage() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        await model.load()
        let other = try #require(model.detail?.otherMarkets.first { $0.market == .jaJP })
        let key = other.key
        model.selectMarketOccurrence(other)
        let revised = WallpaperOccurrence(source: key.source, market: key.market,
                                          localDate: key.localDate,
                                          wallpaperID: WallpaperID(source: .bing, sourceImageID: "new"),
                                          revision: 2)
        store.replaceSnapshot(occurrences: store.snapshot.occurrences + [revised])
        await model.refresh()
        #expect(model.detail?.wallpaperID == other.wallpaperID)
        #expect(model.changedPhoto == nil)
    }

    @Test("Missing recap photos return to their requested collection")
    func missingRecapOrigin() async {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let model = TimelineModel(store: store, now: timelineNow)
        let key = timelineKey(.jaJP, timelineDate(2025, 10, 2))
        await model.open(key: key, wallpaperID: nil, origin: .year)
        #expect(model.section == .recap)
        #expect(model.recapScope == .month)
        #expect(model.monthKey == TimelineMonthKey(year: 2025, month: 10))
        #expect(model.annualRecapReturnYear == 2025)
        #expect(store.dataRevision == 0)
    }

    @Test("Offline original download reports failure without creating an asset")
    func offlineOriginalFailure() async throws {
        let store = TimelineFakeStore(snapshot: timelineSnapshot())
        let storeModel = TimelineModel(store: store, now: timelineNow)
        await storeModel.load()
        let detail = try #require(storeModel.detail)

        store.failEnsure = true
        let downloaded = await storeModel.downloadOriginal(for: detail)
        #expect(!downloaded)
        #expect(storeModel.assetError?.kind == .assetUnavailable)
        #expect(store.ensureCalls == [.original])
    }
}
