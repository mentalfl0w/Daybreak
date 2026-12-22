import DaybreakCore
import Foundation
import Testing
@testable import Daybreak

// MARK: - Synthetic refresh transport

/// Serves a two-day synthetic archive, an empty story feed and a synthetic
/// 1×1 PNG for every image request. No real Bing media or copy is used.
private actor LibraryThumbnailTransport: BingHTTPTransport {
    private let archive: Data
    private let stories: Data
    private let image: Data
    private(set) var imageRequests: [URL] = []

    init(archive: Data, stories: Data, image: Data) {
        self.archive = archive
        self.stories = stories
        self.image = image
    }

    func perform(_ request: BingHTTPRequest) async throws -> BingHTTPResponse {
        let url = request.url
        if url.path.contains("HPImageArchive") {
            return BingHTTPResponse(
                data: archive,
                statusCode: 200,
                headers: ["Content-Type": "application/json"],
                finalURL: url
            )
        }
        if url.path.contains("hp/api/model") {
            return BingHTTPResponse(
                data: stories,
                statusCode: 200,
                headers: ["Content-Type": "application/json"],
                finalURL: url
            )
        }
        if url.host == "www.bing.com", url.path == "/th" {
            imageRequests.append(url)
            return BingHTTPResponse(
                data: image,
                statusCode: 200,
                headers: ["Content-Type": "image/png"],
                finalURL: url
            )
        }
        return BingHTTPResponse(
            data: Data(),
            statusCode: 404,
            headers: [:],
            finalURL: url
        )
    }

    func recordedImageRequests() -> [URL] {
        imageRequests
    }
}

/// Synthetic fixtures only. No real Bing media, story text or metadata is used.
@Suite("Library history")
struct LibraryTests {
    private static let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    /// 2026-11-24 12:00 UTC, i.e. 20:00 in the zh-CN source time zone.
    private static let refreshNow = Date(timeIntervalSince1970: 1_795_521_600)
    private static let syntheticPNGBase64 =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="

    private func date(_ value: String) -> LocalDate {
        LocalDate(iso8601: value)!
    }

    private func image(_ id: String) -> WallpaperID {
        WallpaperID(source: .bing, sourceImageID: id)
    }

    private func occurrence(
        _ iso8601: String,
        market: Market = .zhCN,
        imageID: String
    ) -> WallpaperOccurrence {
        WallpaperOccurrence(
            source: .bing,
            market: market,
            localDate: date(iso8601),
            wallpaperID: image(imageID)
        )
    }

    private func galleryItem(
        _ iso8601: String,
        imageID: String
    ) -> LibraryGalleryItem {
        let occurrence = occurrence(iso8601, imageID: imageID)
        return LibraryGalleryItem(
            occurrence: occurrence,
            title: nil,
            copyright: nil,
            hasThumbnail: false,
            hasOriginal: false,
            isFavorite: false,
            hasStory: false,
            hasUnavailableStory: false
        )
    }
    @MainActor
    private func waitForSearch(_ model: LibraryModel) async {
        for _ in 0..<100 {
            if model.searchState != .loading { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }



    @Test("exact photo links require confirmation after a record changes")
    @MainActor
    func changedPhotoRequiresConfirmation() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakChangedPhoto-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let old = occurrence("2027-01-14", market: .enUS, imageID: "old")
        let replacement = occurrence("2027-01-14", market: .enUS, imageID: "new")
        _ = try await service.repository.upsertOccurrences([replacement])
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()

        await model.reveal(key: old.id, wallpaperID: old.wallpaperID)
        #expect(model.changedPhoto?.wallpaperID == replacement.wallpaperID)
        #expect(model.market == .zhCN)
        #expect(model.selection == nil)

        await model.openChangedPhoto()
        #expect(model.selection?.payload?.wallpaperID == replacement.wallpaperID)
        #expect(model.market == .enUS)
    }

    @Test("cold exact photo survives a concurrent appearance reload")
    @MainActor
    func coldPhotoSurvivesAppearanceLoad() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakColdPhoto-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let target = occurrence("2027-01-14", market: .enUS, imageID: "cold-photo")
        _ = try await service.repository.upsertOccurrences([target])
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        async let destination: Void = model.reveal(key: target.id, wallpaperID: target.wallpaperID)
        async let appearance: Void = model.load()
        _ = await (destination, appearance)
        #expect(model.selection?.payload?.key == target.id)
        #expect(model.selection?.payload?.wallpaperID == target.wallpaperID)
        #expect(model.market == .enUS)
    }

    @Test("returning to library preserves selection and imports hidden changes")
    @MainActor
    func appearanceReloadPreservesSelectionAndImportsChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakLibraryRevisit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let selected = occurrence("2027-01-14", imageID: "selected")
        let imported = occurrence("2027-01-13", imageID: "imported")
        _ = try await service.repository.upsertOccurrences([selected])
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        await model.reveal(key: selected.id, wallpaperID: selected.wallpaperID)

        await model.load(onAppearance: true)
        #expect(model.selection?.payload?.wallpaperID == selected.wallpaperID)

        _ = try await service.repository.upsertOccurrences([imported])
        await model.load(onAppearance: true)
        #expect(model.selection?.payload?.wallpaperID == selected.wallpaperID)
        #expect(model.galleryItems.contains { $0.wallpaperID == imported.wallpaperID })
    }

    @Test("legacy dated link resolves the requested market without switching the preference")
    @MainActor
    func legacyDatedLinkIsReadOnly() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakLegacyPhoto-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let target = occurrence("2027-01-14", market: .enUS, imageID: "legacy-photo")
        _ = try await service.repository.upsertOccurrences([target])
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.reveal(key: target.id)
        #expect(model.selection?.payload?.wallpaperID == target.wallpaperID)
        let absent = occurrence("2027-01-13", market: .enUS, imageID: "absent")
        await model.reveal(key: absent.id)
        #expect(model.missingPhotoKey == absent.id)
        #expect(model.market == .enUS)
        #expect(model.selection == nil)
        _ = try await service.repository.upsertOccurrences([absent])
        await model.retryMissingPhoto()
        #expect(model.selection?.payload?.occurrence == absent)
        #expect(model.missingPhotoKey == nil)
    }

    @Test("missing linked photo can be retried after import")
    @MainActor
    func retryPhotoAfterImport() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakPhotoRetry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let target = occurrence("2027-01-14", market: .enUS, imageID: "imported")
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        await model.reveal(key: target.id, wallpaperID: target.wallpaperID)
        #expect(model.missingPhotoKey == target.id)
        #expect(model.market == .zhCN)
        _ = try await service.repository.upsertOccurrences([target])
        await model.retryMissingPhoto()
        #expect(model.missingPhotoKey == nil)
        #expect(model.selection?.payload?.wallpaperID == target.wallpaperID)
        #expect(model.selection?.payload?.market == .enUS)
    }

    @Test("original filter excludes a file removed after the snapshot")
    @MainActor
    func originalFilterChecksLocalFile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakOriginalFilter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let target = occurrence("2027-01-14", imageID: "original-filter")
        _ = try await service.repository.upsertOccurrences([target])
        _ = try await service.repository.storeAsset(
            Data(base64Encoded: Self.syntheticPNGBase64)!,
            kind: .original,
            for: target.wallpaperID,
            fileExtension: "png"
        )
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        let url = try #require(await service.repository.assetURL(kind: .original, for: target.wallpaperID))
        try FileManager.default.removeItem(at: url)
        model.setOriginalsOnly(true)
        for _ in 0..<100 where model.isVerifyingOriginals {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!model.isVerifyingOriginals)
        #expect(model.visibleGalleryItems.isEmpty)
        model.setOriginalsOnly(false)
        #expect(model.visibleGalleryItems.contains { $0.wallpaperID == target.wallpaperID })
    }

    @Test("year filter restricts favorites without changing the query")
    @MainActor
    func searchYearCanBeRemoved() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakYearSearch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let older = occurrence("2025-01-14", imageID: "older")
        let newer = occurrence("2026-01-14", imageID: "newer")
        _ = try await service.repository.upsertOccurrences([older, newer])
        _ = try await service.repository.setFavorite(older.wallpaperID, isFavorite: true)
        _ = try await service.repository.setFavorite(newer.wallpaperID, isFavorite: true)
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchFavoritesOnly(true)
        model.setSearchYear(2025)
        model.setSearchQuery("01-14")
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [older.id])
        model.setSearchYear(nil)
        await waitForSearch(model)
        #expect(Set(model.searchResults.map(\.occurrence.id)) == Set([older.id, newer.id]))
        #expect(model.searchQuery == "01-14")
    }

    // MARK: Month and weekday math

    @Test("month keys normalize and step across year boundaries")
    func monthKeyArithmetic() {
        #expect(
            LibraryMonthKey(year: 2026, month: 11).adding(months: 1)
                == LibraryMonthKey(year: 2026, month: 12)
        )
        #expect(
            LibraryMonthKey(year: 2026, month: 12).adding(months: 1)
                == LibraryMonthKey(year: 2027, month: 1)
        )
        #expect(
            LibraryMonthKey(year: 2026, month: 1).adding(months: -1)
                == LibraryMonthKey(year: 2025, month: 12)
        )
        #expect(
            LibraryMonthKey(year: 2026, month: 13)
                == LibraryMonthKey(year: 2027, month: 1)
        )
        #expect(
            LibraryMonthKey(year: 2026, month: 0)
                == LibraryMonthKey(year: 2025, month: 12)
        )
        #expect(
            LibraryMonthKey(containing: date("2024-02-29"))
                == LibraryMonthKey(year: 2024, month: 2)
        )
    }

    @Test("search market and favorite filters combine independently")
    func searchFilterCombinations() {
        #expect(
            LibrarySearchFilter.allMarkets.scope(for: .zhCN, favoritesOnly: false)
                == TimelineSearchScope(markets: [], favoritesOnly: false)
        )
        #expect(
            LibrarySearchFilter.allMarkets.scope(for: .zhCN, favoritesOnly: true)
                == TimelineSearchScope(markets: [], favoritesOnly: true)
        )
        #expect(
            LibrarySearchFilter.currentMarket.scope(for: .zhCN, favoritesOnly: false)
                == TimelineSearchScope(markets: [.zhCN], favoritesOnly: false)
        )
        #expect(
            LibrarySearchFilter.currentMarket.scope(for: .zhCN, favoritesOnly: true)
                == TimelineSearchScope(markets: [.zhCN], favoritesOnly: true)
        )
    }

    @Test("weekday index is Monday-first and stable")
    func weekdayMath() {
        #expect(LibraryCalendarMath.weekdayIndex(for: date("1970-01-01")) == 3)
        #expect(LibraryCalendarMath.weekdayIndex(for: date("2026-11-23")) == 0)
        #expect(LibraryCalendarMath.weekdayIndex(for: date("2026-11-29")) == 6)
    }

    @Test("market choices require a locally available picture")
    func marketChoicesUseCachedImages() {
        let missingThumbnail = CachedImageAsset(
            wallpaperID: image("missing-thumbnail"),
            kind: .thumbnail,
            relativePath: "missing-thumbnail.jpg",
            byteCount: 100,
            lastAccessedAt: Self.fixedNow
        )
        let snapshot = RepositorySnapshot(
            occurrences: [
                occurrence("2026-11-25", market: .zhCN, imageID: "cached-thumbnail"),
                occurrence("2026-11-24", market: .zhCN, imageID: "cached-thumbnail"),
                occurrence("2026-11-25", market: .enUS, imageID: "cached-original"),
                occurrence("2026-11-25", market: .jaJP, imageID: "missing-thumbnail"),
                occurrence("2026-11-25", market: Market("xx-XX"), imageID: "unsupported")
            ],
            assets: [
                CachedImageAsset(
                    wallpaperID: image("cached-thumbnail"),
                    kind: .thumbnail,
                    relativePath: "cached-thumbnail.jpg",
                    byteCount: 100,
                    lastAccessedAt: Self.fixedNow
                ),
                CachedImageAsset(
                    wallpaperID: image("cached-original"),
                    kind: .original,
                    relativePath: "cached-original.jpg",
                    byteCount: 100,
                    lastAccessedAt: Self.fixedNow
                ),
                missingThumbnail,
                CachedImageAsset(
                    wallpaperID: image("unsupported"),
                    kind: .thumbnail,
                    relativePath: "unsupported.jpg",
                    byteCount: 100,
                    lastAccessedAt: Self.fixedNow
                )
            ],
            missingAssets: [missingThumbnail]
        )

        #expect(LibraryMarketBuilder.availableMarkets(snapshot: snapshot) == [.zhCN, .enUS])
    }

    // MARK: Gallery joins

    @Test("gallery filters market, sorts by source date and joins strict stories")
    func galleryStrictAssociations() throws {
        let imageA = image("image-a")
        let imageB = image("image-b")
        let imageC = image("image-c")
        let newest = occurrence("2026-11-23", imageID: "image-a")
        let older = occurrence("2026-11-22", imageID: "image-b")
        let otherMarket = occurrence("2026-11-23", market: .enUS, imageID: "image-c")

        let storyA = try #require(
            DailyStoryRecord(
                id: "story-a",
                source: .bing,
                market: .zhCN,
                date: newest.localDate,
                associatedWallpaperID: imageA,
                headline: "合成导语",
                body: "合成正文",
                originalLocale: "zh-Hans",
                fetchedAt: Self.fixedNow,
                availability: .available
            )
        )
        let storyB = try #require(
            DailyStoryRecord(
                id: "story-b",
                source: .bing,
                market: .zhCN,
                date: older.localDate,
                associatedWallpaperID: imageB,
                copyright: "合成版权",
                originalLocale: "zh-Hans",
                fetchedAt: Self.fixedNow,
                availability: .unavailable(.notProvidedBySource)
            )
        )
        let storyForAnotherImage = try #require(
            DailyStoryRecord(
                id: "story-conflict",
                source: .bing,
                market: .zhCN,
                date: newest.localDate,
                associatedWallpaperID: imageC,
                headline: "不应挂载",
                body: "合成正文",
                originalLocale: "zh-Hans",
                fetchedAt: Self.fixedNow,
                availability: .available
            )
        )

        let snapshot = RepositorySnapshot(
            occurrences: [older, otherMarket, newest],
            metadata: [
                WallpaperMetadataRecord(
                    key: newest.id,
                    wallpaperID: imageA,
                    title: "合成标题",
                    copyright: "合成版权",
                    originalLocale: "zh-Hans",
                    fetchedAt: Self.fixedNow
                )
            ],
            wallpapers: [
                WallpaperRecord(
                    source: .bing,
                    wallpaperID: imageB,
                    canonicalTitle: "合成镜像标题",
                    fetchedAt: Self.fixedNow
                )
            ],
            stories: [storyA, storyB, storyForAnotherImage],
            assets: [
                CachedImageAsset(
                    wallpaperID: imageA,
                    kind: .thumbnail,
                    relativePath: "thumbnails/image-a.jpg",
                    byteCount: 10,
                    lastAccessedAt: Self.fixedNow
                )
            ],
            favoriteWallpaperIDs: [imageB, imageC]
        )

        let items = LibraryGalleryBuilder.items(snapshot: snapshot, market: .zhCN)
        #expect(items.map(\.date) == [date("2026-11-23"), date("2026-11-22")])
        #expect(!items.contains { $0.wallpaperID == imageC })

        let first = try #require(items.first)
        #expect(first.wallpaperID == imageA)
        #expect(first.title == "合成标题")
        #expect(first.hasThumbnail)
        #expect(!first.hasOriginal)
        #expect(first.hasStory)
        #expect(!first.hasUnavailableStory)
        #expect(!first.isFavorite)

        let second = try #require(items.last)
        #expect(second.wallpaperID == imageB)
        #expect(second.title == "合成镜像标题")
        #expect(second.isFavorite)
        #expect(!second.hasStory)
        #expect(second.hasUnavailableStory)
    }

    @Test("a story from another market is never attached")
    func marketIsolation() throws {
        let occurrence = occurrence("2026-11-23", imageID: "image-a")
        let foreignStory = try #require(
            DailyStoryRecord(
                id: "story-en",
                source: .bing,
                market: .enUS,
                date: occurrence.localDate,
                associatedWallpaperID: occurrence.wallpaperID,
                headline: "Synthetic headline",
                body: "Synthetic body",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow,
                availability: .available
            )
        )
        let snapshot = RepositorySnapshot(
            occurrences: [occurrence],
            stories: [foreignStory]
        )

        let item = try #require(
            LibraryGalleryBuilder.items(snapshot: snapshot, market: .zhCN).first
        )
        #expect(!item.hasStory)
        #expect(!item.hasUnavailableStory)
    }

    @Test("gallery sections preserve descending month order")
    func gallerySections() {
        let items = [
            galleryItem("2026-11-23", imageID: "image-a"),
            galleryItem("2026-10-05", imageID: "image-b"),
            galleryItem("2026-10-01", imageID: "image-c")
        ]
        let sections = LibraryGallerySection.sections(from: items)

        #expect(
            sections.map(\.key)
                == [
                    LibraryMonthKey(year: 2026, month: 11),
                    LibraryMonthKey(year: 2026, month: 10)
                ]
        )
        #expect(sections.map { $0.items.count } == [1, 2])
    }

    // MARK: Model and shared repository

    @Test("favorites persist through the shared repository and reload")
    @MainActor
    func favoriteRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryTests-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let imageID = image("favorite-round-trip")
        let day = date("2027-01-14")
        let earlierDay = date("2027-01-13")
        let occurrence = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: day,
            wallpaperID: imageID
        )
        let earlierOccurrence = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: earlierDay,
            wallpaperID: imageID
        )
        let repository = await service.repository
        _ = try await repository.upsertOccurrences([occurrence, earlierOccurrence])

        let recap = RecapScreenModel(repository: repository, now: now)
        await recap.reload()
        let model = LibraryModel(
            service: service, market: .zhCN, now: now,
            favoritesDidChange: { await recap.reload() }
        )
        await model.load()
        #expect(model.galleryItems.count == 2)
        #expect(model.month?.observedDayCount == 2)

        await model.selectDate(day)
        let selection = try #require(model.selection)
        guard case .observed(_, let payload) = selection else {
            Issue.record("Expected an observed day with a cached payload")
            return
        }
        #expect(payload.wallpaperID == imageID)
        #expect(!payload.hasThumbnail)
        #expect(!payload.hasOriginal)

        await model.toggleFavorite(imageID)
        #expect(model.galleryItems.allSatisfy { $0.isFavorite })
        #expect(model.favoriteImageCount == 1)
        #expect(recap.favoriteRecap?.entries.map(\.wallpaperID) == [imageID])

        model.setScope(.favorites)
        #expect(model.visibleGalleryItems.count == 1)
        #expect(model.visibleGalleryItems.first?.date == day)
        model.setScope(.all)

        await model.reload()
        #expect(model.galleryItems.allSatisfy { $0.isFavorite })

        await model.toggleFavorite(imageID)
        #expect(model.favoriteImageCount == 0)
        #expect(model.galleryItems.allSatisfy { !$0.isFavorite })
        #expect(recap.favoriteRecap?.entries.isEmpty == true)
    }
    @Test("equivalent reload preserves completed search results and index version")
    @MainActor
    func equivalentReloadPreservesSearchResults() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryEquivalentSearch-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let target = occurrence("2027-01-14", imageID: "equivalent-search")
        _ = try await service.repository.upsertOccurrences([target])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: target.id,
                wallpaperID: target.wallpaperID,
                title: "Equivalent reload title",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchQuery("equivalent reload")
        await waitForSearch(model)
        #expect(model.searchState == .ready)
        #expect(model.searchResults.count == 1)
        let results = model.searchResults
        let version = model.searchSnapshotVersion

        await model.reload()

        #expect(model.searchState == .ready)
        #expect(model.searchResults == results)
        #expect(model.searchSnapshotVersion == version)
    }

    @Test("asset revisions refresh search rows without rebuilding the text index")
    @MainActor
    func assetOnlyReloadRefreshesSearchRows() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySearchAssetRevision-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let imageID = image("search-asset-revision")
        let target = occurrence("2027-01-14", imageID: "search-asset-revision")
        _ = try await service.repository.upsertOccurrences([target])
        let imageData = Data(base64Encoded: Self.syntheticPNGBase64)!
        _ = try await service.repository.storeAsset(
            imageData,
            kind: .thumbnail,
            for: imageID,
            fileExtension: "png"
        )

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchQuery("2027-01-14")
        await waitForSearch(model)
        #expect(model.searchResults.count == 1)
        let version = model.searchSnapshotVersion

        _ = try await service.repository.markAssetAccessed(
            kind: .thumbnail,
            for: imageID,
            at: Self.fixedNow.addingTimeInterval(60)
        )
        await model.reload()
        #expect(model.searchState == .ready)
        #expect(model.searchResults.count == 1)
        #expect(model.searchSnapshotVersion == version)

        _ = try await service.repository.storeAsset(
            imageData,
            kind: .thumbnail,
            for: imageID,
            fileExtension: "png"
        )
        await model.reload()

        #expect(model.searchState == .loading)
        #expect(model.searchResults.isEmpty)
        #expect(model.searchSnapshotVersion == version)
        await waitForSearch(model)
        #expect(model.searchState == .ready)
        #expect(model.searchResults.count == 1)
        #expect(model.searchSnapshotVersion == version)
    }

    @Test("favorite, story and archive changes refresh search results")
    @MainActor
    func favoriteStoryAndArchiveChangesRefreshSearchResults() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySearchContentChanges-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let seed = occurrence("2027-01-14", imageID: "search-content-seed")
        _ = try await service.repository.upsertOccurrences([seed])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: seed.id,
                wallpaperID: seed.wallpaperID,
                title: "Favorite search marker",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchFavoritesOnly(true)
        model.setSearchQuery("favorite search marker")
        await waitForSearch(model)
        #expect(model.searchResults.isEmpty)
        let beforeFavorite = model.searchSnapshotVersion

        await model.toggleFavorite(seed.wallpaperID)
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [seed.id])
        #expect(model.searchSnapshotVersion != beforeFavorite)

        model.setSearchFavoritesOnly(false)
        model.setSearchQuery("attached story marker")
        await waitForSearch(model)
        #expect(model.searchResults.isEmpty)
        let beforeStory = model.searchSnapshotVersion
        let story = try #require(
            DailyStoryRecord(
                id: "library-search-story-update",
                source: seed.source,
                market: seed.market,
                date: seed.localDate,
                associatedWallpaperID: seed.wallpaperID,
                headline: "Attached story marker",
                body: "A newly archived story",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow,
                availability: .available
            )
        )
        _ = try await service.repository.upsertStories([story])
        await model.reload()
        await waitForSearch(model)
        #expect(model.searchResults.count == 1)
        #expect(model.searchResults.first?.storyMatch?.story?.id == story.id)
        #expect(model.searchSnapshotVersion != beforeStory)

        model.setSearchQuery("fresh archive marker")
        await waitForSearch(model)
        #expect(model.searchResults.isEmpty)
        let beforeArchive = model.searchSnapshotVersion
        let archived = occurrence("2027-01-15", imageID: "search-content-archive")
        _ = try await service.repository.upsertOccurrences([archived])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: archived.id,
                wallpaperID: archived.wallpaperID,
                title: "Fresh archive marker",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])
        await model.reload()
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [archived.id])
        #expect(model.searchSnapshotVersion != beforeArchive)
    }

    @Test("latest query wins across reloads and market changes")
    @MainActor
    func latestQueryWinsAcrossReloadAndMarketChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySearchQueryRace-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let zhOccurrence = occurrence("2027-01-14", market: .zhCN, imageID: "query-race-zh")
        _ = try await service.repository.upsertOccurrences([zhOccurrence])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: zhOccurrence.id,
                wallpaperID: zhOccurrence.wallpaperID,
                title: "Old query marker",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchFilter(.currentMarket)
        model.setSearchQuery("old query marker")
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [zhOccurrence.id])

        let enOccurrence = occurrence("2027-01-15", market: .enUS, imageID: "query-race-en")
        _ = try await service.repository.upsertOccurrences([enOccurrence])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: enOccurrence.id,
                wallpaperID: enOccurrence.wallpaperID,
                title: "New query marker",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])
        model.setSearchQuery("stale request marker")
        let reload = Task { await model.reload() }
        await Task.yield()
        model.setSearchQuery("new query marker")
        await reload.value
        await waitForSearch(model)
        #expect(model.searchResults.isEmpty)

        model.updateMarket(.enUS)
        await model.load()
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [enOccurrence.id])

        model.setSearchQuery("old query marker")
        model.setSearchQuery("new query marker")
        let firstReload = Task { await model.reload() }
        let secondReload = Task { await model.reload() }
        await firstReload.value
        await secondReload.value
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [enOccurrence.id])
    }


    @Test("revealing results preserves global search and refilters the current market")
    @MainActor
    func revealKeepsOrRefiltersSearchResultsByScope() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySearchRevealScope-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let zhOccurrence = occurrence("2027-01-14", market: .zhCN, imageID: "reveal-scope-zh")
        let enOccurrence = occurrence("2027-01-15", market: .enUS, imageID: "reveal-scope-en")
        _ = try await service.repository.upsertOccurrences([zhOccurrence, enOccurrence])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: zhOccurrence.id,
                wallpaperID: zhOccurrence.wallpaperID,
                title: "Shared reveal phrase",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            ),
            WallpaperMetadataRecord(
                key: enOccurrence.id,
                wallpaperID: enOccurrence.wallpaperID,
                title: "Shared reveal phrase",
                copyright: "Local source",
                originalLocale: "en-US",
                fetchedAt: Self.fixedNow
            )
        ])

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        model.setSearchQuery("shared reveal phrase")
        await waitForSearch(model)
        #expect(model.searchResults.count == 2)
        let globalResults = model.searchResults
        let searchVersion = model.searchSnapshotVersion

        await model.reveal(occurrence: enOccurrence)
        #expect(model.market == .enUS)
        #expect(model.searchState == .ready)
        #expect(model.searchResults == globalResults)
        #expect(model.searchSnapshotVersion == searchVersion)

        model.setSearchFilter(.currentMarket)
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [enOccurrence.id])
        let currentMarketVersion = model.searchSnapshotVersion

        await model.reveal(occurrence: zhOccurrence)
        await waitForSearch(model)
        #expect(model.market == .zhCN)
        #expect(model.searchResults.map(\.occurrence.id) == [zhOccurrence.id])
        #expect(model.searchSnapshotVersion == currentMarketVersion)

        let sameMarketResults = model.searchResults
        await model.reveal(occurrence: zhOccurrence)
        #expect(model.searchState == .ready)
        #expect(model.searchResults == sameMarketResults)
        #expect(model.searchSnapshotVersion == currentMarketVersion)

        model.setSearchMarket(.enUS)
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [enOccurrence.id])
        await model.reveal(occurrence: zhOccurrence)
        await waitForSearch(model)
        #expect(model.searchResults.map(\.occurrence.id) == [enOccurrence.id])
    }

    @Test("missing external photo replaces the previously selected photo and can be retried")
    @MainActor
    func missingPhotoReplacesPreviousSelection() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakMissingPhoto-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let previous = occurrence("2027-01-13", imageID: "previous")
        let missing = occurrence("2027-01-14", market: .enUS, imageID: "missing")
        _ = try await service.repository.upsertOccurrences([previous])
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        await model.reveal(key: previous.id, wallpaperID: previous.wallpaperID)
        #expect(model.selection?.payload?.wallpaperID == previous.wallpaperID)

        await model.reveal(key: missing.id, wallpaperID: missing.wallpaperID)
        #expect(model.selection == nil)
        #expect(model.missingPhotoKey == missing.id)

        _ = try await service.repository.upsertOccurrences([missing])
        await model.retryMissingPhoto()
        #expect(model.selection?.payload?.wallpaperID == missing.wallpaperID)
        #expect(model.selection?.payload?.key == missing.id)
    }

    @Test("search results reveal the exact source and stored future occurrence")
    @MainActor
    func searchResultsRevealExactOccurrence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySearchReveal-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let source = SourceID("synthetic")
        let sourceOccurrence = WallpaperOccurrence(
            source: source,
            market: .zhCN,
            localDate: date("2027-01-14"),
            wallpaperID: WallpaperID(source: source, sourceImageID: "search-source")
        )
        let futureOccurrence = occurrence("2027-02-01", imageID: "search-future")
        _ = try await service.repository.upsertOccurrences([
            sourceOccurrence,
            futureOccurrence
        ])

        let snapshot = await service.repository.snapshot()
        let index = TimelineSearchIndex(snapshot: snapshot)
        let sourceResults = try await index.search(query: "2027-01-14")
        let sourceResult = try #require(sourceResults.first)
        let futureResults = try await index.search(query: "2027-02-01")
        let futureResult = try #require(futureResults.first)

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()

        await model.reveal(occurrence: sourceResult.occurrence)
        let sourceSelection = try #require(model.selection)
        guard case .observed(let sourceDay, let sourcePayload) = sourceSelection else {
            Issue.record("Expected search to reveal the exact non-Bing occurrence")
            return
        }
        #expect(sourceDay.id == sourceOccurrence.id)
        #expect(sourcePayload.occurrence.id == sourceOccurrence.id)

        await model.toggleFavorite(sourceOccurrence.wallpaperID)
        let favoritedSelection = try #require(model.selection)
        guard case .observed(let favoritedDay, let favoritedPayload) = favoritedSelection else {
            Issue.record("Expected favoriting to preserve the exact search occurrence")
            return
        }
        #expect(favoritedDay.id == sourceOccurrence.id)
        #expect(favoritedDay.content?.isFavorite == true)
        #expect(favoritedPayload.occurrence.id == sourceOccurrence.id)
        model.goToCurrentMonth()
        await model.reload()
        guard case .observed(let reloadedDay, _) = model.selection else {
            Issue.record("Expected same-month navigation to preserve the search occurrence")
            return
        }
        #expect(reloadedDay.id == sourceOccurrence.id)


        await model.reveal(occurrence: futureResult.occurrence)
        let futureSelection = try #require(model.selection)
        guard case .observed(let futureDay, let futurePayload) = futureSelection else {
            Issue.record("Expected search to reveal a stored future occurrence")
            return
        }
        #expect(futureDay.id == futureOccurrence.id)
        #expect(futurePayload.occurrence.id == futureOccurrence.id)
        await model.toggleFavorite(futureOccurrence.wallpaperID)
        guard case .observed(let favoritedFutureDay, _) = model.selection else {
            Issue.record("Expected favoriting to preserve the future search occurrence")
            return
        }
        #expect(favoritedFutureDay.id == futureOccurrence.id)
        #expect(favoritedFutureDay.content?.isFavorite == true)
    }

    @Test("search opens exact unsupported local occurrences and keeps the chosen detail")
    @MainActor
    func searchRevealsUnsupportedLocalOccurrence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryUnsupportedSearch-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let unsupportedMarket = Market("pt-PT")
        let source = SourceID("legacy-source")
        let targetImage = WallpaperID(source: source, sourceImageID: "exact-search")
        let target = WallpaperOccurrence(
            source: source,
            market: unsupportedMarket,
            localDate: date("2026-12-29"),
            wallpaperID: targetImage
        )
        let neighborSource = SourceID("neighbor-source")
        let neighborImage = WallpaperID(source: neighborSource, sourceImageID: "neighbor")
        let neighbor = WallpaperOccurrence(
            source: neighborSource,
            market: unsupportedMarket,
            localDate: target.localDate,
            wallpaperID: neighborImage
        )
        let neighborStory = try #require(
            DailyStoryRecord(
                id: "unsupported-neighbor-story",
                source: neighborSource,
                market: unsupportedMarket,
                date: target.localDate,
                associatedWallpaperID: neighborImage,
                headline: "Neighbor story",
                body: "Must not be borrowed",
                originalLocale: "pt-PT",
                fetchedAt: Self.fixedNow,
                availability: .available
            )
        )
        _ = try await service.repository.upsertOccurrences([target, neighbor])
        _ = try await service.repository.upsertMetadata([
            WallpaperMetadataRecord(
                key: target.id,
                wallpaperID: targetImage,
                title: "Exact local title",
                copyright: "Local photographer",
                originalLocale: "pt-PT",
                fetchedAt: Self.fixedNow
            )
        ])
        _ = try await service.repository.upsertStories([neighborStory])
        _ = try await service.repository.storeAsset(
            Data([0x01]),
            kind: .thumbnail,
            for: targetImage,
            fileExtension: "png"
        )

        let snapshot = await service.repository.snapshot()
        let index = TimelineSearchIndex(snapshot: snapshot)
        let results = try await index.search(query: "Exact local title")
        let result = try #require(results.first { $0.occurrence.id == target.id })

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()
        #expect(model.searchFilter == .allMarkets)
        #expect(!model.searchFavoritesOnly)

        let browserDate = date("2027-01-14")
        await model.selectDate(browserDate)
        let browserMonth = model.monthKey
        let browserSelection = model.selection
        model.setSearchQuery("Exact local title")
        model.setSearchFilter(.currentMarket)
        model.setSearchFavoritesOnly(true)
        #expect(model.monthKey == browserMonth)
        #expect(model.selectedDate == browserDate)
        #expect(model.selection == browserSelection)
        model.setSearchQuery("")
        model.setSearchFilter(.allMarkets)
        model.setSearchFavoritesOnly(false)

        model.setSearchQuery("Exact local title")
        await model.reveal(occurrence: result.occurrence)
        guard case .observed(let day, let payload) = model.selection else {
            Issue.record("Expected the stored unsupported occurrence detail")
            return
        }
        #expect(model.market == unsupportedMarket)
        #expect(model.month == nil)
        #expect(day.id == target.id)
        #expect(payload.key == target.id)
        #expect(payload.wallpaperID == targetImage)
        #expect(payload.sourceDate == target.localDate)
        #expect(payload.marketToday == nil)
        #expect(payload.isSourceDateToday == nil)
        #expect(payload.thumbnailURL != nil)
        #expect(payload.storyMatch?.story?.id != neighborStory.id)

        await model.toggleFavorite(targetImage)
        guard case .observed(let favoritedDay, let favoritedPayload) = model.selection else {
            Issue.record("Expected favorite reload to preserve the exact local occurrence")
            return
        }
        #expect(favoritedDay.id == target.id)
        #expect(favoritedDay.content?.isFavorite == true)
        #expect(favoritedPayload.key == target.id)

        model.setSearchQuery("")
        #expect(!model.hasSearchQuery)
        #expect(model.market == unsupportedMarket)
        #expect(model.selectedDate == target.localDate)
        guard case .observed(let closedSearchDay, let closedSearchPayload) = model.selection else {
            Issue.record("Closing search must keep its explicitly selected local detail")
            return
        }
        #expect(closedSearchDay.id == target.id)
        #expect(closedSearchPayload.key == target.id)
    }

    @Test("a reload after a completed market switch sees newer repository records")
    @MainActor
    func reloadAfterMarketSwitchSeesNewRecords() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryMarketReload-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let model = LibraryModel(service: service, market: .zhCN, now: now)

        model.updateMarket(.enUS)
        await model.load()
        #expect(model.loadState == .ready)

        let added = occurrence("2027-01-15", market: .enUS, imageID: "market-reload-added")
        _ = try await service.repository.upsertOccurrences([added])

        await model.reload()

        #expect(model.galleryItems.map(\.occurrence.id) == [added.id])
    }

    @Test("rapid market switches keep the latest market reload")
    @MainActor
    func rapidMarketSwitchesKeepLatestReload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryMarketSwitchRace-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let zhOccurrence = occurrence(
            "2027-01-14",
            market: .zhCN,
            imageID: "market-race-zh"
        )
        let enOccurrence = occurrence(
            "2027-01-15",
            market: .enUS,
            imageID: "market-race-en"
        )
        _ = try await service.repository.upsertOccurrences([zhOccurrence, enOccurrence])

        let model = LibraryModel(service: service, market: .zhCN, now: now)
        model.updateMarket(.enUS)
        model.updateMarket(.zhCN)
        await model.load()

        #expect(model.market == .zhCN)
        #expect(model.galleryItems.map(\.occurrence.id) == [zhOccurrence.id])
    }

    @Test("market switches preserve the calendar month and selected date")
    @MainActor
    func marketSwitchPreservesCalendarNavigation() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibraryMarketNavigation-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let model = LibraryModel(service: service, market: .zhCN, now: now)
        await model.load()

        let selectedDate = date("2026-12-17")
        await model.selectDate(selectedDate)
        let selectedMonth = model.monthKey
        model.updateMarket(.enUS)
        await model.load()

        #expect(model.monthKey == selectedMonth)
        #expect(model.selectedDate == selectedDate)
    }


    @Test("favorite changes hand exactly one coalesced signal to sync")
    @MainActor
    func favoriteChangesSignalSync() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakLibrarySyncSignal-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let now: @Sendable () -> Date = { Self.fixedNow }
        let service = try TodayService(directory: directory, now: now)
        let imageID = image("favorite-sync-signal")
        let occurrence = WallpaperOccurrence(
            source: .bing,
            market: .zhCN,
            localDate: date("2027-01-15"),
            wallpaperID: imageID
        )
        _ = try await service.repository.upsertOccurrences([occurrence])

        let recorder = SyncSignalRecorder()
        let model = LibraryModel(
            service: service,
            market: .zhCN,
            now: now,
            noteSyncActivity: { recorder.note() }
        )
        await model.load()

        await model.toggleFavorite(imageID)
        #expect(model.favoriteImageCount == 1)
        // One user change, one hand-off; the controller owns coalescing.
        #expect(recorder.count == 1)

        await model.toggleFavorite(imageID)
        #expect(model.favoriteImageCount == 0)
        #expect(recorder.count == 2)

        // Re-adding is another local change and hands off again.
        await model.toggleFavorite(imageID)
        #expect(model.favoriteImageCount == 1)
        #expect(recorder.count == 3)
    }

    // MARK: Thumbnail backfill

    @Test("one refresh caches thumbnails for every archived day, not only today")
    @MainActor
    func refreshBackfillsArchiveThumbnails() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakThumbnailBackfill-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: directory) }

        let png = try #require(Data(base64Encoded: Self.syntheticPNGBase64))
        let archive = try JSONSerialization.data(withJSONObject: [
            "images": [
                [
                    "fullstartdate": "202611221600",
                    "urlbase": "/th?id=OHR.SyntheticFern_ZH-CN123456789_1920x1080",
                    "hsh": "synthetic-fern",
                    "title": "Synthetic fern title",
                    "copyright": "Synthetic fern copyright",
                    "copyrightlink": "https://www.bing.com/search?q=synthetic"
                ],
                [
                    "fullstartdate": "202611231600",
                    "urlbase": "/th?id=OHR.SyntheticOwl_ZH-CN987654321_1920x1080",
                    "hsh": "synthetic-owl",
                    "title": "Synthetic owl title",
                    "copyright": "Synthetic owl copyright",
                    "copyrightlink": "https://www.bing.com/search?q=synthetic"
                ]
            ]
        ])
        let stories = try JSONSerialization.data(
            withJSONObject: ["MediaContents": [Any]()]
        )

        let transport = LibraryThumbnailTransport(
            archive: archive,
            stories: stories,
            image: png
        )
        let provider = BingProvider(
            profile: .zhCN,
            configuration: BingProviderConfiguration(
                maximumAttempts: 1,
                initialRetryDelay: .zero,
                maximumRetryDelay: .zero
            ),
            transport: transport,
            now: { Self.refreshNow },
            sleep: { _ in }
        )
        let service = try TodayService(
            directory: directory,
            now: { Self.refreshNow },
            providerFactory: { _ in provider }
        )

        let (updates, continuation) = AsyncStream.makeStream(of: TodayRefreshOutcome.self)
        let outcome = try await service.refreshToday(market: .zhCN) { current in
            let requests = await transport.recordedImageRequests()
            #expect(requests.count == 1)
            continuation.yield(current)
            do {
                _ = try await service.repository.storeAsset(
                    png, kind: .original, for: current.payload.wallpaperID, fileExtension: "png"
                )
            } catch {
                Issue.record(error)
            }
        }
        continuation.finish()
        var iterator = updates.makeAsyncIterator()
        let early = try #require(await iterator.next())
        #expect(early.payload.hasThumbnail)
        #expect(!early.payload.hasOriginal)
        #expect(outcome.payload.hasOriginal)
        #expect(early.payload.wallpaperID == image("SyntheticOwl"))
        #expect(await iterator.next() == nil)
        #expect(outcome.payload.occurrence.localDate == date("2026-11-24"))
        #expect(outcome.payload.hasThumbnail)

        let snapshot = await service.repository.snapshot()
        #expect(snapshot.occurrences.count == 2)
        #expect(
            snapshot.availableThumbnailIDs
                == Set([image("SyntheticFern"), image("SyntheticOwl")])
        )
        #expect(snapshot.missingAssets.isEmpty)

        let gallery = LibraryGalleryBuilder.items(snapshot: snapshot, market: .zhCN)
        #expect(gallery.count == 2)
        #expect(gallery.allSatisfy { $0.hasThumbnail })

        for wallpaperID in snapshot.availableThumbnailIDs {
            let url = await service.repository.assetURL(kind: .thumbnail, for: wallpaperID)
            if let url {
                #expect(FileManager.default.fileExists(atPath: url.path))
            } else {
                Issue.record("thumbnail asset has no file URL for \(wallpaperID.sourceImageID)")
            }
        }

        let firstRequests = await transport.recordedImageRequests()
        #expect(firstRequests.count == 2)

        // A second refresh must reuse the stored thumbnails instead of
        // downloading them again.
        let secondOutcome = try await service.refreshToday(market: .zhCN)
        #expect(secondOutcome.payload.hasThumbnail)
        let secondRequests = await transport.recordedImageRequests()
        #expect(secondRequests.count == 2)

        let libraryModel = LibraryModel(
            service: service,
            market: .zhCN,
            now: { Self.refreshNow }
        )
        await libraryModel.load()
        await libraryModel.selectDate(date("2026-11-23"))
        guard case .observed(_, let selectedPayload) = libraryModel.selection else {
            Issue.record("The selected historical day did not provide its cached payload.")
            return
        }
        #expect(selectedPayload.wallpaperID == image("SyntheticFern"))
        #expect(!selectedPayload.hasOriginal)

        let downloaded = await libraryModel.downloadOriginal(for: selectedPayload)
        #expect(downloaded)

        guard case .observed(_, let refreshedPayload) = libraryModel.selection else {
            Issue.record("The selected historical detail was not refreshed after download.")
            return
        }
        #expect(refreshedPayload.hasOriginal)
        #expect(
            libraryModel.galleryItems.contains {
                $0.wallpaperID == selectedPayload.wallpaperID && $0.hasOriginal
            }
        )
        let requestsAfterDownload = await transport.recordedImageRequests()
        #expect(requestsAfterDownload.count == 3)
    }
}

/// Counts local sync hand-offs without creating a controller or touching a
/// folder. `AppModel` passes its own main-actor trigger in production.
@MainActor
private final class SyncSignalRecorder {
    private(set) var count = 0

    func note() {
        count += 1
    }
}
