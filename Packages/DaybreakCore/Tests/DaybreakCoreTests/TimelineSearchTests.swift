import Foundation
import Testing
import DaybreakCore

private enum TimelineSearchFixture {
    static let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)

    static func date(_ value: String) -> LocalDate {
        guard let date = LocalDate(iso8601: value) else {
            preconditionFailure("Invalid synthetic date: \(value)")
        }
        return date
    }

    static func image(_ id: String) -> WallpaperID {
        WallpaperID(source: .bing, sourceImageID: id)
    }

    static func occurrence(
        _ date: String,
        market: Market = .zhCN,
        imageID: String
    ) -> WallpaperOccurrence {
        WallpaperOccurrence(
            source: .bing,
            market: market,
            localDate: self.date(date),
            wallpaperID: image(imageID)
        )
    }

    static func metadata(
        for occurrence: WallpaperOccurrence,
        title: String,
        copyright: String? = nil
    ) -> WallpaperMetadataRecord {
        WallpaperMetadataRecord(
            key: occurrence.id,
            wallpaperID: occurrence.wallpaperID,
            title: title,
            copyright: copyright,
            originalLocale: "en",
            fetchedAt: fetchedAt
        )
    }

    static func story(
        for occurrence: WallpaperOccurrence,
        id: String,
        associatedWallpaperID: WallpaperID? = nil,
        headline: String? = nil,
        market: Market? = nil,
        date: LocalDate? = nil,
        copyright: String? = nil,
        body: String
    ) -> DailyStoryRecord {
        guard let story = DailyStoryRecord(
            id: id,
            source: occurrence.source,
            market: market ?? occurrence.market,
            date: date ?? occurrence.localDate,
            associatedWallpaperID: associatedWallpaperID ?? occurrence.wallpaperID,
            headline: headline,
            body: body,
            copyright: copyright,
            originalLocale: "en",
            fetchedAt: fetchedAt,
            availability: .available
        ) else {
            preconditionFailure("Invalid synthetic story fixture")
        }
        return story
    }


}

private actor TimelineSearchGate {
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var waitingContinuation: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
            waitingContinuation?.resume()
            waitingContinuation = nil
        }
    }

    func waitUntilPaused() async {
        guard releaseContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            waitingContinuation = continuation
        }
    }

    func resume() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

struct TimelineSearchTests {
    @Test func sourceYearFiltersEachFavoriteBeforeGrouping() async throws {
        let previous = TimelineSearchFixture.occurrence("2024-12-31", imageID: "shared")
        let next = TimelineSearchFixture.occurrence("2025-01-01", market: .enUS, imageID: "shared")
        let other = TimelineSearchFixture.occurrence("2024-12-30", imageID: "other")
        let rows = [previous, next, other]
        let index = TimelineSearchIndex(snapshot: RepositorySnapshot(
            occurrences: rows, stories: rows.map {
                TimelineSearchFixture.story(for: $0, id: $0.id.description, body: "Iceland")
            }, favoriteWallpaperIDs: [previous.wallpaperID]
        ))
        let results = try await index.search(query: "iceland", scope: .init(favoritesOnly: true, year: 2024))
        #expect(results.map(\.occurrence) == [previous])
        #expect(results.first?.matchedFields == [.storyBody])
        let excluded = try await index.search(query: "Iceland", scope: .init(markets: [.enUS], favoritesOnly: true, year: 2024))
        #expect(excluded.isEmpty)
        let unfiltered = try await index.search(query: "Iceland", scope: .init(favoritesOnly: true))
        #expect(unfiltered.map(\.occurrence) == [next, previous])
    }

    @Test func marketAndFavoriteScopesReturnExactOccurrences() async throws {
        let firstDate = TimelineSearchFixture.occurrence("2025-01-01", imageID: "shared")
        let secondDate = TimelineSearchFixture.occurrence("2025-01-02", imageID: "shared")
        let otherMarket = TimelineSearchFixture.occurrence(
            "2025-01-03",
            market: .enUS,
            imageID: "shared"
        )
        let notFavorite = TimelineSearchFixture.occurrence("2025-01-04", imageID: "other")
        let occurrences = [firstDate, secondDate, otherMarket, notFavorite]
        let lookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: occurrences,
                metadata: occurrences.map {
                    TimelineSearchFixture.metadata(for: $0, title: "scope marker")
                },
                favoriteWallpaperIDs: [firstDate.wallpaperID]
            )
        )

        let allMarkets = try await lookup.search(query: "scope marker")
        let zhCN = try await lookup.search(
            query: "scope marker",
            scope: TimelineSearchScope(markets: [.zhCN])
        )
        let favorites = try await lookup.search(
            query: "scope marker",
            scope: TimelineSearchScope(favoritesOnly: true)
        )
        let zhCNFavorites = try await lookup.search(
            query: "scope marker",
            scope: TimelineSearchScope(markets: [.zhCN], favoritesOnly: true)
        )

        #expect(allMarkets.map(\.id) == [notFavorite.id, otherMarket.id, secondDate.id, firstDate.id])
        #expect(zhCN.map(\.id) == [notFavorite.id, secondDate.id, firstDate.id])
        #expect(favorites.map(\.id) == [otherMarket.id, secondDate.id, firstDate.id])
        #expect(zhCNFavorites.map(\.id) == [secondDate.id, firstDate.id])
    }
    @Test func searchesChineseJapaneseEnglishAndCopyrightFields() async throws {
        let chinese = TimelineSearchFixture.occurrence("2025-01-01", imageID: "chinese")
        let english = TimelineSearchFixture.occurrence("2025-01-02", imageID: "english")
        let japanese = TimelineSearchFixture.occurrence("2025-01-03", imageID: "japanese")
        let japaneseWallpaper = WallpaperRecord(
            source: .bing,
            wallpaperID: japanese.wallpaperID,
            canonicalTitle: "白川郷の冬景色",
            copyright: "© 山田写真館",
            fetchedAt: TimelineSearchFixture.fetchedAt
        )
        let lookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [chinese, english, japanese],
                metadata: [
                    TimelineSearchFixture.metadata(
                        for: chinese,
                        title: "台北夜景 玉山",
                        copyright: "© 林珊摄影"
                    ),
                    TimelineSearchFixture.metadata(for: english, title: "AURORA over Montréal"),
                    TimelineSearchFixture.metadata(for: japanese, title: "日本の風景")
                ],
                wallpapers: [japaneseWallpaper],
                stories: [
                    TimelineSearchFixture.story(
                        for: chinese,
                        id: "chinese-story",
                        copyright: "© 陈女士",
                        body: "清晨的阳光照亮山谷"
                    )
                ]
            )
        )

        let chineseTitle = try await lookup.search(query: "玉山")
        let chineseBody = try await lookup.search(query: "照亮 山谷")
        let englishCase = try await lookup.search(query: "aurora")
        let japaneseTitle = try await lookup.search(query: "白川郷")
        let metadataCopyright = try await lookup.search(query: "林珊")
        let storyCopyright = try await lookup.search(query: "陈女士")
        let wallpaperCopyright = try await lookup.search(query: "山田")

        #expect(chineseTitle.map(\.id) == [chinese.id])
        #expect(chineseTitle.first?.matchedFields.contains(.metadataTitle) == true)
        #expect(chineseBody.map(\.id) == [chinese.id])
        #expect(chineseBody.first?.matchedFields.contains(.storyBody) == true)
        #expect(englishCase.map(\.id) == [english.id])
        #expect(englishCase.first?.matchedFields.contains(.metadataTitle) == true)
        #expect(japaneseTitle.map(\.id) == [japanese.id])
        #expect(japaneseTitle.first?.matchedFields.contains(.wallpaperTitle) == true)
        #expect(metadataCopyright.map(\.id) == [chinese.id])
        #expect(metadataCopyright.first?.matchedFields.contains(.metadataCopyright) == true)
        #expect(storyCopyright.map(\.id) == [chinese.id])
        #expect(storyCopyright.first?.matchedFields.contains(.storyCopyright) == true)
        #expect(wallpaperCopyright.map(\.id) == [japanese.id])
        #expect(wallpaperCopyright.first?.matchedFields.contains(.wallpaperCopyright) == true)
    }
    @Test func unicodeMultiwordSearchKeepsEachFavoriteOccurrenceAndStrictStoryIdentity() async throws {
        let sharedImage = TimelineSearchFixture.image("shared")
        let first = TimelineSearchFixture.occurrence("2025-01-01", imageID: "shared")
        let second = TimelineSearchFixture.occurrence("2025-01-02", imageID: "shared")
        let otherMarket = TimelineSearchFixture.occurrence(
            "2025-01-01",
            market: .enUS,
            imageID: "shared"
        )
        let notFavorite = TimelineSearchFixture.occurrence("2025-01-03", imageID: "other")
        let mismatchedImageStory = TimelineSearchFixture.story(
            for: first,
            id: "wrong-image-story",
            associatedWallpaperID: TimelineSearchFixture.image("wrong"),
            body: "phantom glacier"
        )
        let attachedStory = TimelineSearchFixture.story(
            for: first,
            id: "attached-story",
            body: "verified glacier"
        )
        let wallpaper = WallpaperRecord(
            source: .bing,
            wallpaperID: sharedImage,
            canonicalTitle: "Café 東京 ＴＯＫＹＯ",
            fetchedAt: TimelineSearchFixture.fetchedAt
        )
        let snapshot = RepositorySnapshot(
            occurrences: [first, second, otherMarket, notFavorite],
            metadata: [first, second, otherMarket, notFavorite].map {
                TimelineSearchFixture.metadata(for: $0, title: "Café 東京 ＴＯＫＹＯ")
            },
            wallpapers: [wallpaper],
            stories: [mismatchedImageStory, attachedStory],
            favoriteWallpaperIDs: [sharedImage]
        )
        let lookup = TimelineSearchIndex(snapshot: snapshot)

        let titleResults = try await lookup.search(
            query: "CAFE\u{301} 東京 tokyo",
            scope: TimelineSearchScope(markets: [.zhCN], favoritesOnly: true)
        )
        #expect(titleResults.map(\.id) == [second.id, first.id])
        #expect(titleResults.allSatisfy { $0.occurrence.wallpaperID == sharedImage })
        #expect(titleResults.allSatisfy { $0.matchedFields.contains(.metadataTitle) })

        let allMarkets = try await lookup.search(
            query: "café tokyo",
            scope: TimelineSearchScope(favoritesOnly: true)
        )
        #expect(allMarkets.map(\.id) == [second.id] + [first.id, otherMarket.id].sorted())
        #expect(allMarkets.allSatisfy { $0.matchedFields.contains(.wallpaperTitle) })
        #expect(allMarkets.allSatisfy { $0.wallpaper?.canonicalTitle == wallpaper.canonicalTitle })

        let storyResults = try await lookup.search(query: "verified glacier")
        #expect(storyResults.map(\.id) == [first.id])
        #expect(storyResults.first?.storyMatch?.story?.id == "attached-story")
        #expect(storyResults.first?.matchedFields.contains(.storyBody) == true)

        let mismatchedResults = try await lookup.search(query: "phantom glacier")
        #expect(mismatchedResults.isEmpty)
    }

    @Test func storiesWithWrongDateOrMarketNeverAttach() async throws {
        let occurrence = TimelineSearchFixture.occurrence("2025-01-01", imageID: "target")
        let wrongDateStory = TimelineSearchFixture.story(
            for: occurrence,
            id: "wrong-date",
            date: TimelineSearchFixture.date("2025-01-02"),
            body: "wrongdate marker"
        )
        let wrongMarketStory = TimelineSearchFixture.story(
            for: occurrence,
            id: "wrong-market",
            market: .enUS,
            body: "wrongmarket marker"
        )
        let lookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [occurrence],
                metadata: [TimelineSearchFixture.metadata(for: occurrence, title: "Target")],
                stories: [wrongDateStory, wrongMarketStory]
            )
        )

        let wrongDateResults = try await lookup.search(query: "wrongdate marker")
        let wrongMarketResults = try await lookup.search(query: "wrongmarket marker")
        #expect(wrongDateResults.isEmpty)
        #expect(wrongMarketResults.isEmpty)
    }


    @Test func datesAndLocalizedMarketNamesAreSearchable() async throws {
        let china = TimelineSearchFixture.occurrence(
            "2025-05-06",
            market: .zhCN,
            imageID: "china"
        )
        let japan = TimelineSearchFixture.occurrence(
            "2025-05-06",
            market: .jaJP,
            imageID: "japan"
        )
        let index = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [china, japan],
                metadata: [
                    TimelineSearchFixture.metadata(for: china, title: "Ordinary record"),
                    TimelineSearchFixture.metadata(for: japan, title: "Ordinary record")
                ]
            )
        )

        let dateResults = try await index.search(query: "2025-05-06")
        let mixedDateAndMarket = try await index.search(query: "2025 Japan")
        let chinaName = try await index.search(query: "中国")
        let chinaEnglishName = try await index.search(query: "China")
        let chinaCode = try await index.search(query: "zh-CN")
        let japanName = try await index.search(query: "日本")
        let japanEnglishName = try await index.search(query: "Japan")
        let japanCode = try await index.search(query: "ja-JP")
#expect(dateResults.map(\.id) == [china.id, japan.id].sorted())
        #expect(dateResults.allSatisfy { $0.matchedFields.contains(.localDate) })
        #expect(mixedDateAndMarket.map(\.id) == [japan.id])
        #expect(chinaName.map(\.id) == [china.id])
        #expect(chinaEnglishName.map(\.id) == [china.id])
        #expect(chinaCode.map(\.id) == [china.id])
        #expect(japanName.map(\.id) == [japan.id])
        #expect(japanEnglishName.map(\.id) == [japan.id])
        #expect(japanCode.map(\.id) == [japan.id])
        #expect(chinaName.first?.matchedFields.contains(.market) == true)
        #expect(japanName.first?.matchedFields.contains(.market) == true)
    }

    @Test func searchWorksWhenStoryAndWallpaperRecordsAreMissing() async throws {
        let metadataOnly = TimelineSearchFixture.occurrence("2025-01-01", imageID: "metadata-only")
        let storyOnly = TimelineSearchFixture.occurrence("2025-01-02", imageID: "story-only")
        let lookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [metadataOnly, storyOnly],
                metadata: [
                    TimelineSearchFixture.metadata(for: metadataOnly, title: "Storyless harbor")
                ],
                stories: [
                    TimelineSearchFixture.story(
                        for: storyOnly,
                        id: "story-without-image",
                        body: "A quiet tidal marsh"
                    )
                ]
            )
        )

        let metadataResults = try await lookup.search(query: "storyless")
        let storyResults = try await lookup.search(query: "tidal marsh")

        #expect(metadataResults.map(\.id) == [metadataOnly.id])
        #expect(metadataResults.first?.storyMatch?.story?.id == nil)
        #expect(metadataResults.first?.wallpaper?.wallpaperID == nil)
        #expect(storyResults.map(\.id) == [storyOnly.id])
        #expect(storyResults.first?.metadata?.title == nil)
        #expect(storyResults.first?.storyMatch?.story?.id == "story-without-image")
        #expect(storyResults.first?.wallpaper?.wallpaperID == nil)
    }
    @Test func titleMatchesRankBeforeBodyThenDateOrdersWithinRank() async throws {
        let olderTitle = TimelineSearchFixture.occurrence("2022-01-01", imageID: "old-title")
        let newerBody = TimelineSearchFixture.occurrence("2026-01-01", imageID: "new-body")
        let newerTitle = TimelineSearchFixture.occurrence("2025-01-01", imageID: "new-title")
        let snapshot = RepositorySnapshot(
            occurrences: [olderTitle, newerBody, newerTitle],
            metadata: [
                TimelineSearchFixture.metadata(for: olderTitle, title: "Aurora over the old bay"),
                TimelineSearchFixture.metadata(for: newerTitle, title: "Aurora over the new bay")
            ],
            stories: [
                TimelineSearchFixture.story(
                    for: newerBody,
                    id: "body-story",
                    body: "A quiet aurora appeared above the hills."
                )
            ]
        )
        let lookup = TimelineSearchIndex(snapshot: snapshot)

        let results = try await lookup.search(query: "aurora")
        #expect(results.map(\.id) == [newerTitle.id, olderTitle.id, newerBody.id])
        #expect(results.last?.matchedFields.contains(.storyBody) == true)
    }

    @Test func cancellableConstructionPreservesStrictStoryMatching() async throws {
        let occurrence = TimelineSearchFixture.occurrence("2025-01-01", imageID: "target")
        let matching = TimelineSearchFixture.story(
            for: occurrence, id: "matching", body: "verified marker"
        )
        let wrong = TimelineSearchFixture.story(
            for: occurrence,
            id: "wrong",
            associatedWallpaperID: TimelineSearchFixture.image("other"),
            body: "phantom marker"
        )
        let snapshot = RepositorySnapshot(
            occurrences: [occurrence],
            metadata: [TimelineSearchFixture.metadata(for: occurrence, title: "Target")],
            stories: [wrong, matching]
        )
        let ordinary = TimelineSearchIndex(snapshot: snapshot)
        let cancellable = try TimelineSearchIndex(cancellableSnapshot: snapshot)

        let ordinaryResults = try await ordinary.search(query: "verified")
        let cancellableResults = try await cancellable.search(query: "verified")
        #expect(ordinaryResults.map(\.id) == cancellableResults.map(\.id))
        #expect(cancellableResults.first?.storyMatch?.story?.id == "matching")
        let wrongResults = try await cancellable.search(query: "phantom")
        #expect(wrongResults.isEmpty)
    }

    @Test func cancelledIndexConstructionThrowsCancellationError() async {
        let gate = TimelineSearchGate()
        let task = Task {
            await gate.pause()
            return try TimelineSearchIndex(cancellableSnapshot: RepositorySnapshot())
        }
        await gate.waitUntilPaused()
        task.cancel()
        await gate.resume()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
    }

    @Test func cancelledSearchThrowsCancellationError() async {
        let lookup = TimelineSearchIndex(snapshot: RepositorySnapshot())
        let gate = TimelineSearchGate()
        let task = Task {
            await gate.pause()
            return try await lookup.search(query: "nothing")
        }
        await gate.waitUntilPaused()
        task.cancel()
        await gate.resume()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
    }

    @Test func measuresSyntheticIndexAndHotSearchesAtOneThreeAndFiveYears() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2022, month: 1, day: 1))!
        let configurations = [(years: 1, occurrences: 365), (years: 3, occurrences: 1_096), (years: 5, occurrences: 1_826)]
        let warmupCount = 3
        let sampleCount = 21

        func milliseconds(_ nanoseconds: UInt64) -> String {
            String(Double(nanoseconds) / 1_000_000)
        }

        for configuration in configurations {
            var occurrences: [WallpaperOccurrence] = []
            var metadata: [WallpaperMetadataRecord] = []
            var stories: [DailyStoryRecord] = []
            occurrences.reserveCapacity(configuration.occurrences)
            metadata.reserveCapacity(configuration.occurrences)
            stories.reserveCapacity(configuration.occurrences)

            for offset in 0..<configuration.occurrences {
                let date = calendar.date(byAdding: .day, value: offset, to: start)!
                let components = calendar.dateComponents([.year, .month, .day], from: date)
                guard let localDate = LocalDate(
                    year: components.year!,
                    month: components.month!,
                    day: components.day!
                ) else {
                    preconditionFailure("Could not create synthetic timeline date")
                }
                let occurrence = WallpaperOccurrence(
                    source: .bing,
                    market: .zhCN,
                    localDate: localDate,
                    wallpaperID: TimelineSearchFixture.image("scale-\(offset)")
                )
                occurrences.append(occurrence)
                metadata.append(
                    WallpaperMetadataRecord(
                        key: occurrence.id,
                        wallpaperID: occurrence.wallpaperID,
                        title: "Synthetic fjord marker rare-\(offset)",
                        originalLocale: "en",
                        fetchedAt: TimelineSearchFixture.fetchedAt
                    )
                )
                stories.append(
                    TimelineSearchFixture.story(
                        for: occurrence,
                        id: "scale-story-\(offset)",
                        body: "A fictional aurora over a distant ridge."
                    )
                )
            }
            let snapshot = RepositorySnapshot(
                occurrences: occurrences,
                metadata: metadata,
                stories: stories
            )
            #expect(snapshot.occurrences.count == configuration.occurrences)

            let indexStart = DispatchTime.now().uptimeNanoseconds
            let lookup = TimelineSearchIndex(snapshot: snapshot)
            let indexNanoseconds = DispatchTime.now().uptimeNanoseconds - indexStart

            func measure(query: String, expectedMatches: Int) async throws -> (median: UInt64, p95: UInt64) {
                for _ in 0..<warmupCount {
                    let results = try await lookup.search(query: query)
                    #expect(results.count == expectedMatches)
                }

                var durations: [UInt64] = []
                durations.reserveCapacity(sampleCount)
                for _ in 0..<sampleCount {
                    let searchStart = DispatchTime.now().uptimeNanoseconds
                    let results = try await lookup.search(query: query)
                    durations.append(DispatchTime.now().uptimeNanoseconds - searchStart)
                    #expect(results.count == expectedMatches)
                }
                let sortedDurations = durations.sorted()
                let p95Index = (sortedDurations.count * 95 + 99) / 100 - 1
                return (
                    median: sortedDurations[sortedDurations.count / 2],
                    p95: sortedDurations[p95Index]
                )
            }

            let highFrequency = try await measure(
                query: "fjord",
                expectedMatches: configuration.occurrences
            )
            let rareQuery = "rare-\(configuration.occurrences - 1)"
            let lowFrequency = try await measure(query: rareQuery, expectedMatches: 1)
            let multiKeyword = try await measure(
                query: "fjord \(rareQuery)",
                expectedMatches: 1
            )
            let noResult = try await measure(query: "no-such-tide", expectedMatches: 0)

            print(
                "TIMELINE_SEARCH_SCALE years=\(configuration.years) "
                    + "occurrences=\(snapshot.occurrences.count) "
                    + "index_build_ms=\(milliseconds(indexNanoseconds)) "
                    + "warmup_searches=\(warmupCount) measured_searches=\(sampleCount) "
                    + "high_frequency_matches=\(configuration.occurrences) "
                    + "high_frequency_median_ms=\(milliseconds(highFrequency.median)) "
                    + "high_frequency_p95_ms=\(milliseconds(highFrequency.p95)) "
                    + "low_frequency_matches=1 "
                    + "low_frequency_median_ms=\(milliseconds(lowFrequency.median)) "
                    + "low_frequency_p95_ms=\(milliseconds(lowFrequency.p95)) "
                    + "multi_keyword_matches=1 "
                    + "multi_keyword_median_ms=\(milliseconds(multiKeyword.median)) "
                    + "multi_keyword_p95_ms=\(milliseconds(multiKeyword.p95)) "
                    + "no_result_matches=0 "
                    + "no_result_median_ms=\(milliseconds(noResult.median)) "
                    + "no_result_p95_ms=\(milliseconds(noResult.p95))"
            )
        }
    }


    @Test func measuresThreeMarketReleaseSearchPerformance() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2022, month: 1, day: 1))!
        let markets: [Market] = [.zhCN, .enUS, .jaJP]
        let daysPerMarket = 1_826
        let expectedOccurrenceCount = markets.count * daysPerMarket
        let warmupCount = 3
        let sampleCount = 21

        func milliseconds(_ nanoseconds: UInt64) -> String {
            String(Double(nanoseconds) / 1_000_000)
        }

        var occurrences: [WallpaperOccurrence] = []
        var metadata: [WallpaperMetadataRecord] = []
        occurrences.reserveCapacity(expectedOccurrenceCount)
        metadata.reserveCapacity(expectedOccurrenceCount)

        for offset in 0..<daysPerMarket {
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            guard let localDate = LocalDate(
                year: components.year!,
                month: components.month!,
                day: components.day!
            ) else {
                preconditionFailure("Could not create synthetic timeline date")
            }
            let wallpaperID = TimelineSearchFixture.image("scale-\(offset)")

            for (marketIndex, market) in markets.enumerated() {
                let occurrence = WallpaperOccurrence(
                    source: .bing,
                    market: market,
                    localDate: localDate,
                    wallpaperID: wallpaperID
                )
                occurrences.append(occurrence)
                metadata.append(
                    TimelineSearchFixture.metadata(
                        for: occurrence,
                        title: "Synthetic fjord marker rare-\(marketIndex)-\(offset)"
                    )
                )
            }
        }

        let snapshot = RepositorySnapshot(occurrences: occurrences, metadata: metadata)
        let distinctOccurrenceCount = Set(snapshot.occurrences.map(\.id)).count
        let distinctImageCount = Set(snapshot.occurrences.map(\.wallpaperID)).count
        #expect(snapshot.occurrences.count == expectedOccurrenceCount)
        #expect(distinctOccurrenceCount == expectedOccurrenceCount)
        #expect(distinctImageCount == daysPerMarket)

        let indexStart = DispatchTime.now().uptimeNanoseconds
        let lookup = TimelineSearchIndex(snapshot: snapshot)
        let indexNanoseconds = DispatchTime.now().uptimeNanoseconds - indexStart

        func measure(query: String, expectedMatches: Int) async throws -> (median: UInt64, p95: UInt64) {
            for _ in 0..<warmupCount {
                let results = try await lookup.search(query: query)
                #expect(results.count == expectedMatches)
            }

            var durations: [UInt64] = []
            durations.reserveCapacity(sampleCount)
            for _ in 0..<sampleCount {
                let searchStart = DispatchTime.now().uptimeNanoseconds
                let results = try await lookup.search(query: query)
                durations.append(DispatchTime.now().uptimeNanoseconds - searchStart)
                #expect(results.count == expectedMatches)
            }
            let sortedDurations = durations.sorted()
            let p95Index = (sortedDurations.count * 95 + 99) / 100 - 1
            return (
                median: sortedDurations[sortedDurations.count / 2],
                p95: sortedDurations[p95Index]
            )
        }

        let highFrequency = try await measure(
            query: "fjord",
            expectedMatches: expectedOccurrenceCount
        )
        let rareQuery = "rare-\(markets.count - 1)-\(daysPerMarket - 1)"
        let lowFrequency = try await measure(query: rareQuery, expectedMatches: 1)
        let multiKeyword = try await measure(
            query: "fjord \(rareQuery)",
            expectedMatches: 1
        )
        let noResult = try await measure(query: "no-such-tide", expectedMatches: 0)

        print(
            "TIMELINE_SEARCH_RELEASE markets=\(markets.count) "
                + "days_per_market=\(daysPerMarket) "
                + "occurrences=\(snapshot.occurrences.count) "
                + "distinct_occurrences=\(distinctOccurrenceCount) "
                + "distinct_images=\(distinctImageCount) "
                + "warmup_searches=\(warmupCount) measured_searches=\(sampleCount) "
                + "index_build_ms=\(milliseconds(indexNanoseconds)) "
                + "high_frequency_matches=\(expectedOccurrenceCount) "
                + "high_frequency_median_ms=\(milliseconds(highFrequency.median)) "
                + "high_frequency_p95_ms=\(milliseconds(highFrequency.p95)) "
                + "low_frequency_matches=1 "
                + "low_frequency_median_ms=\(milliseconds(lowFrequency.median)) "
                + "low_frequency_p95_ms=\(milliseconds(lowFrequency.p95)) "
                + "multi_keyword_matches=1 "
                + "multi_keyword_median_ms=\(milliseconds(multiKeyword.median)) "
                + "multi_keyword_p95_ms=\(milliseconds(multiKeyword.p95)) "
                + "no_result_matches=0 "
                + "no_result_median_ms=\(milliseconds(noResult.median)) "
                + "no_result_p95_ms=\(milliseconds(noResult.p95))"
        )
    }


    @Test func consecutiveQueriesDoNotLeakPreviousMatches() async throws {
        let forest = TimelineSearchFixture.occurrence("2025-01-01", imageID: "forest")
        let mountain = TimelineSearchFixture.occurrence("2025-01-02", imageID: "mountain")
        let lookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [forest, mountain],
                metadata: [
                    TimelineSearchFixture.metadata(for: forest, title: "Crimson forest"),
                    TimelineSearchFixture.metadata(for: mountain, title: "Blue mountain")
                ]
            )
        )

        let firstQuery = try await lookup.search(query: "crimson")
        let secondQuery = try await lookup.search(query: "mountain")
        let combinedQuery = try await lookup.search(query: "crimson mountain")
        #expect(firstQuery.map(\.id) == [forest.id])
        #expect(secondQuery.map(\.id) == [mountain.id])
        #expect(combinedQuery.isEmpty)
    }

    @Test func rebuildingLookupMakesUpdatedSnapshotSearchable() async throws {
        let existing = TimelineSearchFixture.occurrence("2025-01-01", imageID: "existing")
        let added = TimelineSearchFixture.occurrence("2025-01-02", imageID: "added")
        let originalLookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [existing],
                metadata: [TimelineSearchFixture.metadata(for: existing, title: "Legacy forest")]
            )
        )
        let updatedLookup = TimelineSearchIndex(
            snapshot: RepositorySnapshot(
                occurrences: [existing, added],
                metadata: [
                    TimelineSearchFixture.metadata(for: existing, title: "Legacy forest"),
                    TimelineSearchFixture.metadata(for: added, title: "Updated mountain")
                ]
            )
        )

        let originalUpdatedResults = try await originalLookup.search(query: "updated")
        let refreshedUpdatedResults = try await updatedLookup.search(query: "updated")
        let refreshedLegacyResults = try await updatedLookup.search(query: "legacy")
        #expect(originalUpdatedResults.isEmpty)
        #expect(refreshedUpdatedResults.map(\.id) == [added.id])
        #expect(refreshedLegacyResults.map(\.id) == [existing.id])
    }
}
