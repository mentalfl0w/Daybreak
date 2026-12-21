import DaybreakCore
import Foundation
import Testing
@testable import DaybreakMobile

@Suite("Widget snapshot publisher")
struct WidgetSnapshotPublisherTests {
    @Test("reuses unchanged sources but invalidates replacements, removal and clear")
    func cachesOnlyCurrentReferencedSources() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("source.image")
        try Data([1]).write(to: sourceURL)
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory.appendingPathComponent("widget"))
        let loader = CountingThumbnailLoader()
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { await loader.read($0) },
            timelineReloader: {}
        )
        let image = WidgetSnapshotImageSource(
            wallpaperID: occurrence("cached").wallpaperID,
            occurrence: occurrence("cached"),
            title: "Cached",
            thumbnailURL: sourceURL
        )
        let publication = WidgetSnapshotPublication(
            today: image,
            favorites: [image],
            totalFavoriteCount: 1,
            recap: nil,
            interfaceLanguageIdentifier: nil
        )

        #expect(await publisher.publish(publication, generation: 1))
        #expect(await publisher.publish(publication, generation: 2))
        #expect(await loader.count == 1)

        try Data([2]).write(to: sourceURL, options: .atomic)
        #expect(await publisher.publish(publication, generation: 3))
        #expect(await loader.count == 2)
        let replaced = try #require(store.read()?.today)
        #expect(store.readThumbnailData(for: replaced) == Data([2]))

        try FileManager.default.removeItem(at: sourceURL)
        #expect(await publisher.publish(publication, generation: 4))
        #expect(await loader.count == 3)
        try Data([3]).write(to: sourceURL)
        #expect(await publisher.publish(publication, generation: 5))
        #expect(await loader.count == 4)
        let recreated = try #require(store.read()?.today)
        #expect(store.readThumbnailData(for: recreated) == Data([3]))

        #expect(await publisher.clearThumbnails(generation: 6))
        #expect(await publisher.publish(publication, generation: 7))
        #expect(await loader.count == 5)
        let empty = WidgetSnapshotPublication(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            interfaceLanguageIdentifier: nil
        )
        #expect(await publisher.publish(empty, generation: 8))
        #expect(await publisher.publish(publication, generation: 9))
        #expect(await loader.count == 6)
    }

    @Test("a later repository generation wins when an older thumbnail read completes last")
    func newerGenerationWinsAfterSuspendedRead() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory)
        let gate = DelayedThumbnailRead()
        let reloader = WidgetTimelineReloader()
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { url in await gate.read(url) },
            timelineReloader: { await reloader.reload() }
        )
        let earlier = occurrence("older")
        let newer = occurrence("newer")

        let olderTask = Task {
            await publisher.publish(
                publication(for: earlier, path: "older"),
                generation: 1
            )
        }
        await gate.waitUntilEntered()

        let newerResult = await publisher.publish(
            publication(for: newer, path: "newer"),
            generation: 2
        )
        await gate.release()
        let olderResult = await olderTask.value

        #expect(newerResult)
        #expect(!olderResult)
        let snapshot = try #require(store.read())
        #expect(snapshot.today?.wallpaperID == newer.wallpaperID)
        #expect(store.readThumbnailData(for: try #require(snapshot.today)) == Data([2]))
        let reloadCount = await reloader.count
        #expect(reloadCount == 1)
    }

    @Test("a delayed older publish cannot restore a thumbnail after a newer explicit clear")
    func newerClearWinsAfterSuspendedRead() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory)
        let existing = occurrence("existing")
        _ = try store.publish(DaybreakWidgetSnapshotInput(
            today: DaybreakWidgetImageInput(
                wallpaperID: existing.wallpaperID,
                occurrence: existing,
                title: "Cached",
                thumbnailData: Data([9])
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil
        ))

        let gate = DelayedThumbnailRead()
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { url in await gate.read(url) },
            timelineReloader: {}
        )
        let stale = occurrence("stale")
        let staleTask = Task {
            await publisher.publish(
                publication(for: stale, path: "older"),
                generation: 1
            )
        }
        await gate.waitUntilEntered()

        let clearResult = await publisher.clearThumbnails(generation: 2)
        await gate.release()
        let staleResult = await staleTask.value

        #expect(clearResult)
        #expect(!staleResult)
        let snapshot = try #require(store.read())
        #expect(snapshot.today?.wallpaperID == existing.wallpaperID)
        #expect(snapshot.today?.thumbnailFilename == nil)
        #expect(store.readThumbnailData(for: try #require(snapshot.today)) == nil)
    }

    @Test("publishes quick facts for today and favorites")
    func publishesQuickFactsAcrossImageCollections() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory)
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { _ in nil },
            timelineReloader: {}
        )
        let today = occurrence("today")
        let favorite = occurrence("favorite", date: "2026-12-11")

        let published = await publisher.publish(
            WidgetSnapshotPublication(
                today: WidgetSnapshotImageSource(
                    wallpaperID: today.wallpaperID,
                    occurrence: today,
                    title: "Today's record",
                    thumbnailURL: nil,
                    quickFact: "Today source fact"
                ),
                favorites: [
                    WidgetSnapshotImageSource(
                        wallpaperID: favorite.wallpaperID,
                        occurrence: favorite,
                        title: "Saved record",
                        thumbnailURL: nil,
                        quickFact: "Favorite source fact"
                    )
                ],
                totalFavoriteCount: 1,
                recap: nil,
                interfaceLanguageIdentifier: "en"
            ),
            generation: 1
        )

        #expect(published)
        let snapshot = try #require(store.read())
        #expect(snapshot.today?.quickFact == "Today source fact")
        #expect(snapshot.favorites.first?.quickFact == "Favorite source fact")
    }

    @Test("publishes monthly, annual and same-date history together from one local snapshot")
    func publishesMonthlyAnnualAndOnThisDayTogether() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory)
        let reloader = WidgetTimelineReloader()
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { _ in Data([3]) },
            timelineReloader: { await reloader.reload() }
        )
        let today = occurrence("today", date: "2026-12-12")
        let earlier = occurrence("earlier", date: "2020-12-12")
        let monthPhoto = occurrence("month-photo", date: "2026-12-10")
        let firstObservedDate = LocalDate(iso8601: "2020-01-01")!
        let monthlyRange = LocalDateRange(
            start: LocalDate(iso8601: "2026-12-01")!,
            end: LocalDate(iso8601: "2026-12-31")!
        )!
        let annualRange = LocalDateRange(
            start: LocalDate(iso8601: "2026-01-01")!,
            end: LocalDate(iso8601: "2026-12-31")!
        )!
        let monthly = DaybreakWidgetRecapSnapshot(recap: RecapBuilder.monthly(
            occurrences: [today, earlier, monthPhoto],
            range: monthlyRange,
            asOf: today.localDate,
            firstObservedDate: firstObservedDate
        ))
        let annual = DaybreakWidgetAnnualRecapSnapshot(RecapBuilder.yearly(
            occurrences: [today, earlier, monthPhoto],
            range: annualRange,
            asOf: today.localDate,
            firstObservedDate: firstObservedDate
        ))
        let onThisDay = RecapBuilder.onThisDay(
            occurrences: [today, earlier],
            asOf: today.localDate,
            firstObservedDate: firstObservedDate,
            market: .enUS
        )
        let result = await publisher.publish(
            WidgetSnapshotPublication(
                today: WidgetSnapshotImageSource(
                    wallpaperID: today.wallpaperID,
                    occurrence: today,
                    title: "Today's record",
                    thumbnailURL: nil,
                    quickFact: "Synthetic source fact for publisher test"
                ),
                favorites: [],
                totalFavoriteCount: 0,
                recap: monthly,
                interfaceLanguageIdentifier: "en",
                annualRecap: annual,
                annualImages: [
                    WidgetSnapshotImageSource(
                        wallpaperID: monthPhoto.wallpaperID,
                        occurrence: monthPhoto,
                        title: "Annual source title",
                        thumbnailURL: URL(fileURLWithPath: "/synthetic/month-photo.jpg")
                    )
                ],
                onThisDay: WidgetSnapshotOnThisDayPublication(
                    recap: onThisDay,
                    images: [
                        WidgetSnapshotImageSource(
                            wallpaperID: earlier.wallpaperID,
                            occurrence: earlier,
                            title: "Earlier record",
                            thumbnailURL: URL(fileURLWithPath: "/synthetic/earlier.jpg"),
                            credit: "Source credit"
                        )
                    ]
                ),
                monthlyImages: [
                    WidgetSnapshotImageSource(
                        wallpaperID: monthPhoto.wallpaperID,
                        occurrence: monthPhoto,
                        title: "Monthly source title",
                        thumbnailURL: URL(fileURLWithPath: "/synthetic/month-photo.jpg")
                    )
                ]
            ),
            generation: 1
        )

        #expect(result)
        let snapshot = try #require(store.read())
        #expect(snapshot.today?.quickFact == "Synthetic source fact for publisher test")
        #expect(snapshot.recap?.observedDays == 2)
        #expect(snapshot.annualRecap?.observedDays == 2)
        #expect(snapshot.annualImages.map(\.occurrence) == [monthPhoto])
        #expect(snapshot.annualImages.first?.title == "Annual source title")
        #expect(store.readThumbnailData(for: try #require(snapshot.annualImages.first)) == Data([3]))
        #expect(snapshot.onThisDay?.observedYearCount == 1)
        #expect(snapshot.onThisDay?.eligibleObservedYearCount == 1)
        #expect(snapshot.onThisDay?.preObservationArchiveYearCount == 0)
        #expect(snapshot.onThisDay?.images.map(\.occurrence) == [earlier])
        #expect(snapshot.onThisDay?.images.first?.credit == "Source credit")
        #expect(snapshot.monthlyImages.map(\.occurrence) == [monthPhoto])
        #expect(snapshot.monthlyImages.first?.title == "Monthly source title")
        let monthPhotoSnapshot = try #require(snapshot.monthlyImages.first)
        #expect(store.readThumbnailData(for: monthPhotoSnapshot) == Data([3]))
        let image = try #require(snapshot.onThisDay?.images.first)
        #expect(store.readThumbnailData(for: DaybreakWidgetImageSnapshot(
            wallpaperID: image.wallpaperID,
            occurrence: image.occurrence,
            title: image.title,
            credit: image.credit,
            thumbnailFilename: image.thumbnailFilename
        )) == Data([3]))
        let reloadCount = await reloader.count
        #expect(reloadCount == 1)
    }

    @Test("uses a source quick fact only from the exact available occurrence story")
    func projectsExactSourceQuickFact() throws {
        let occurrence = occurrence("today", date: "2026-12-12")
        let story = try #require(DailyStoryRecord(
            id: "synthetic-today-story",
            source: occurrence.source,
            market: occurrence.market,
            date: occurrence.localDate,
            associatedWallpaperID: occurrence.wallpaperID,
            quickFact: "合成的来源速览原文",
            originalLocale: "zh-CN",
            fetchedAt: Date(timeIntervalSince1970: 1),
            availability: .available
        ))
        let match = StoryMatcher.match(occurrence: occurrence, stories: [story])
        let today = MobileTodaySnapshot(
            market: occurrence.market,
            marketToday: occurrence.localDate,
            occurrence: occurrence,
            storyMatch: match
        )

        #expect(today.sourceQuickFact == "合成的来源速览原文")
    }

    @Test("missing, stale-date and other-market stories do not create Today quick facts")
    func rejectsMissingOrMismatchedSourceQuickFacts() throws {
        let occurrence = occurrence("today", date: "2026-12-12")
        let mismatchedStories = [
            try #require(DailyStoryRecord(
                id: "synthetic-stale-story",
                source: occurrence.source,
                market: occurrence.market,
                date: LocalDate(iso8601: "2026-12-11")!,
                associatedWallpaperID: occurrence.wallpaperID,
                quickFact: "Stale source fact",
                originalLocale: "en-US",
                fetchedAt: Date(timeIntervalSince1970: 1),
                availability: .available
            )),
            try #require(DailyStoryRecord(
                id: "synthetic-other-market-story",
                source: occurrence.source,
                market: .jaJP,
                date: occurrence.localDate,
                associatedWallpaperID: occurrence.wallpaperID,
                quickFact: "Other market source fact",
                originalLocale: "ja-JP",
                fetchedAt: Date(timeIntervalSince1970: 1),
                availability: .available
            )),
            try #require(DailyStoryRecord(
                id: "synthetic-no-fact-story",
                source: occurrence.source,
                market: occurrence.market,
                date: occurrence.localDate,
                associatedWallpaperID: occurrence.wallpaperID,
                body: "Synthetic source description only",
                originalLocale: "en-US",
                fetchedAt: Date(timeIntervalSince1970: 1),
                availability: .available
            ))
        ]

        for story in mismatchedStories {
            let match = StoryMatcher.match(occurrence: occurrence, stories: [story])
            let today = MobileTodaySnapshot(
                market: occurrence.market,
                marketToday: occurrence.localDate,
                occurrence: occurrence,
                storyMatch: match
            )
            #expect(today.sourceQuickFact == nil)
        }

        let forgedMatch = StoryMatch.matched(
            mismatchedStories[0],
            evidence: .imageIdentityMarketAndDate
        )
        let todayWithForgedMatch = MobileTodaySnapshot(
            market: occurrence.market,
            marketToday: occurrence.localDate,
            occurrence: occurrence,
            storyMatch: forgedMatch
        )
        #expect(todayWithForgedMatch.sourceQuickFact == nil)
    }

    @Test("publishes pre-observation archive history without treating it as local coverage")
    func publishesPreObservationArchiveHistory() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidgetPublisher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DaybreakWidgetSnapshotStore(directoryURL: directory)
        let publisher = WidgetSnapshotPublisher(
            store: store,
            thumbnailDataLoader: { _ in nil },
            timelineReloader: {}
        )
        let today = occurrence("today", date: "2026-12-12")
        let archived = occurrence("archive", date: "2018-12-12")
        let locallyObserved = occurrence("observed", date: "2022-12-12")
        let firstObservedDate = LocalDate(iso8601: "2020-12-13")!
        let recap = RecapBuilder.onThisDay(
            occurrences: [archived, locallyObserved],
            asOf: today.localDate,
            firstObservedDate: firstObservedDate,
            market: .enUS
        )

        let published = await publisher.publish(
            WidgetSnapshotPublication(
                today: WidgetSnapshotImageSource(
                    wallpaperID: today.wallpaperID,
                    occurrence: today,
                    title: "Today's record",
                    thumbnailURL: nil
                ),
                favorites: [],
                totalFavoriteCount: 0,
                recap: nil,
                interfaceLanguageIdentifier: "en",
                onThisDay: WidgetSnapshotOnThisDayPublication(
                    recap: recap,
                    images: recap.occurrences.map {
                        WidgetSnapshotImageSource(
                            wallpaperID: $0.wallpaperID,
                            occurrence: $0,
                            title: $0.localDate.iso8601,
                            thumbnailURL: nil
                        )
                    }
                )
            ),
            generation: 1
        )

        #expect(published)
        let snapshot = store.read()
        #expect(snapshot?.today?.wallpaperID == today.wallpaperID)
        #expect(snapshot?.onThisDay?.eligibleYearCount == 5)
        #expect(snapshot?.onThisDay?.observedYearCount == 2)
        #expect(snapshot?.onThisDay?.eligibleObservedYearCount == 1)
        #expect(snapshot?.onThisDay?.preObservationArchiveYearCount == 1)
        #expect(snapshot?.onThisDay?.images.map(\.occurrence) == [
            locallyObserved,
            archived
        ])
    }

    private func occurrence(
        _ imageID: String,
        date: String = "2026-12-12"
    ) -> WallpaperOccurrence {
        WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: LocalDate(iso8601: date)!,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: imageID)
        )
    }

    private func publication(
        for occurrence: WallpaperOccurrence,
        path: String
    ) -> WidgetSnapshotPublication {
        WidgetSnapshotPublication(
            today: WidgetSnapshotImageSource(
                wallpaperID: occurrence.wallpaperID,
                occurrence: occurrence,
                title: occurrence.wallpaperID.sourceImageID,
                thumbnailURL: URL(fileURLWithPath: "/synthetic/\(path).image")
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            interfaceLanguageIdentifier: nil
        )
    }
}

private actor DelayedThumbnailRead {
    private var isEntered = false
    private var entryContinuation: CheckedContinuation<Void, Never>?
    private var resultContinuation: CheckedContinuation<Data?, Never>?

    func read(_ url: URL?) async -> Data? {
        guard url?.lastPathComponent == "older.image" else { return Data([2]) }
        return await withCheckedContinuation { continuation in
            resultContinuation = continuation
            isEntered = true
            entryContinuation?.resume()
            entryContinuation = nil
        }
    }

    func waitUntilEntered() async {
        guard !isEntered else { return }
        await withCheckedContinuation { continuation in
            entryContinuation = continuation
        }
    }

    func release() {
        resultContinuation?.resume(returning: Data([1]))
        resultContinuation = nil
    }
}

private actor CountingThumbnailLoader {
    private(set) var count = 0

    func read(_ url: URL?) -> Data? {
        count += 1
        guard let url else { return nil }
        return try? Data(contentsOf: url)
    }
}

private actor WidgetTimelineReloader {
    private(set) var count = 0

    func reload() {
        count += 1
    }
}
