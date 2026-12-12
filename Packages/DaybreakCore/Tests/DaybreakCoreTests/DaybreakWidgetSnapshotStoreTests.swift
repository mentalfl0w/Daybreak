import Foundation
import Testing
@testable import DaybreakCore

@Suite("Daybreak widget snapshot store")
struct DaybreakWidgetSnapshotStoreTests {
    private func occurrence(
        _ date: String,
        market: Market = .zhCN,
        imageID: String = "synthetic-image"
    ) -> WallpaperOccurrence {
        guard let localDate = LocalDate(iso8601: date) else {
            preconditionFailure("Invalid synthetic date: \(date)")
        }
        return WallpaperOccurrence(
            source: .bing,
            market: market,
            localDate: localDate,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: imageID)
        )
    }

    private func image(
        id: WallpaperID,
        occurrence: WallpaperOccurrence? = nil,
        title: String? = nil,
        credit: String? = nil,
        data: Data? = nil,
        quickFact: String? = nil
    ) -> DaybreakWidgetImageInput {
        DaybreakWidgetImageInput(
            wallpaperID: id,
            occurrence: occurrence,
            title: title,
            credit: credit,
            thumbnailData: data,
            quickFact: quickFact
        )
    }

    private func temporaryStore() -> (DaybreakWidgetSnapshotStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakWidget-\(UUID().uuidString)", isDirectory: true)
        return (DaybreakWidgetSnapshotStore(directoryURL: directory), directory)
    }

    private func monthlyRecap(
        occurrences: [WallpaperOccurrence],
        favoriteIDs: Set<WallpaperID> = [],
        firstObservedDate: LocalDate? = LocalDate(iso8601: "2026-12-01")
    ) -> DaybreakWidgetRecapSnapshot {
        let start = LocalDate(iso8601: "2026-12-01")!
        let end = LocalDate(iso8601: "2026-12-31")!
        let asOf = LocalDate(iso8601: "2026-12-12")!
        let recap = RecapBuilder.monthly(
            occurrences: occurrences,
            favoriteImageIDs: favoriteIDs,
            range: LocalDateRange(start: start, end: end)!,
            asOf: asOf,
            firstObservedDate: firstObservedDate
        )
        return DaybreakWidgetRecapSnapshot(recap: recap)
    }

    @Test("returns only the exact available story's source quick fact")
    func projectsExactSourceQuickFact() throws {
        let occurrence = self.occurrence("2026-12-12", market: .enUS)
        let story = try #require(DailyStoryRecord(
            id: "synthetic-quick-fact",
            source: occurrence.source,
            market: occurrence.market,
            date: occurrence.localDate,
            associatedWallpaperID: occurrence.wallpaperID,
            quickFact: "Synthetic original-language quick fact",
            originalLocale: "en-US",
            fetchedAt: Date(timeIntervalSince1970: 1),
            availability: .available
        ))
        let match = StoryMatcher.match(occurrence: occurrence, stories: [story])
        #expect(match.availableQuickFact(for: occurrence) == "Synthetic original-language quick fact")

        let sourceURL = URL(string: "https://www.bing.com/backstage/synthetic")!
        let metadata = WallpaperMetadataRecord(
            key: occurrence.id,
            wallpaperID: occurrence.wallpaperID,
            sourceURL: sourceURL,
            originalLocale: "en-US",
            fetchedAt: Date(timeIntervalSince1970: 1)
        )
        let urlStory = try #require(DailyStoryRecord(
            id: "synthetic-url-corroborated",
            source: occurrence.source,
            market: occurrence.market,
            date: occurrence.localDate,
            quickFact: "Synthetic URL-corroborated quick fact",
            originalLocale: "en-US",
            sourceURL: sourceURL,
            fetchedAt: Date(timeIntervalSince1970: 1),
            availability: .available
        ))
        let urlMatch = StoryMatcher.match(
            occurrence: occurrence,
            metadata: metadata,
            stories: [urlStory]
        )
        #expect(urlMatch.availableQuickFact(for: occurrence, metadata: metadata)
            == "Synthetic URL-corroborated quick fact")

        let mismatchedMetadata = WallpaperMetadataRecord(
            key: occurrence.id,
            wallpaperID: occurrence.wallpaperID,
            sourceURL: URL(string: "https://www.bing.com/backstage/other")!,
            originalLocale: "en-US",
            fetchedAt: Date(timeIntervalSince1970: 1)
        )
        #expect(urlMatch.availableQuickFact(for: occurrence, metadata: mismatchedMetadata) == nil)

        let noFactStory = try #require(DailyStoryRecord(
            id: "synthetic-description-only",
            source: occurrence.source,
            market: occurrence.market,
            date: occurrence.localDate,
            associatedWallpaperID: occurrence.wallpaperID,
            body: "Synthetic source description",
            originalLocale: "en-US",
            fetchedAt: Date(timeIntervalSince1970: 2),
            availability: .available
        ))
        let noFactMatch = StoryMatcher.match(occurrence: occurrence, stories: [noFactStory])
        #expect(noFactMatch.availableQuickFact(for: occurrence) == nil)
    }

    @Test("does not expose quick facts from another source date, market or image")
    func rejectsMismatchedQuickFactEvidence() throws {
        let occurrence = self.occurrence("2026-12-12", market: .enUS)
        let candidateDate = LocalDate(iso8601: "2026-12-11")!
        let candidates = [
            try #require(DailyStoryRecord(
                id: "synthetic-wrong-date",
                source: occurrence.source,
                market: occurrence.market,
                date: candidateDate,
                associatedWallpaperID: occurrence.wallpaperID,
                quickFact: "Stale source fact",
                originalLocale: "en-US",
                fetchedAt: Date(timeIntervalSince1970: 1),
                availability: .available
            )),
            try #require(DailyStoryRecord(
                id: "synthetic-wrong-market",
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
                id: "synthetic-wrong-image",
                source: occurrence.source,
                market: occurrence.market,
                date: occurrence.localDate,
                associatedWallpaperID: WallpaperID(source: occurrence.source, sourceImageID: "another-image"),
                quickFact: "Other image source fact",
                originalLocale: "en-US",
                fetchedAt: Date(timeIntervalSince1970: 1),
                availability: .available
            ))
        ]

        for candidate in candidates {
            let match = StoryMatcher.match(occurrence: occurrence, stories: [candidate])
            #expect(match.availableQuickFact(for: occurrence) == nil)
        }

        let forgedMatch = StoryMatch.matched(
            candidates[0],
            evidence: .imageIdentityMarketAndDate
        )
        #expect(forgedMatch.availableQuickFact(for: occurrence) == nil)
    }

    @Test("publishes Today, Favorites, monthly and annual recaps, On This Day and bounded thumbnails together")
    func roundTripsAggregateSnapshot() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = occurrence("2026-12-12", market: Market("ja-JP"), imageID: "today")
        let favorite = occurrence("2026-12-09", market: .zhCN, imageID: "favorite")
        let monthPhoto = occurrence("2026-12-10", market: .enUS, imageID: "monthly-photo")
        let todayImage = Data([0x89, 0x50, 0x4E, 0x47])
        let favoriteImage = Data([0xFF, 0xD8, 0xFF])
        let monthPhotoData = Data([0x42, 0x24])
        let recap = monthlyRecap(
            occurrences: [today, favorite, monthPhoto],
            favoriteIDs: [favorite.wallpaperID]
        )
        let annualRange = LocalDateRange(
            start: LocalDate(iso8601: "2026-01-01")!,
            end: LocalDate(iso8601: "2026-12-31")!
        )!
        let annualSource = RecapBuilder.yearly(
            occurrences: [today, favorite, monthPhoto],
            favoriteImageIDs: [favorite.wallpaperID],
            range: annualRange,
            asOf: today.localDate,
            firstObservedDate: LocalDate(iso8601: "2026-12-01")
        )
        let annual = DaybreakWidgetAnnualRecapSnapshot(annualSource)
        let onThisDayOccurrence = occurrence(
            "2020-12-12",
            market: .enUS,
            imageID: "on-this-day"
        )
        let onThisDaySource = RecapBuilder.onThisDay(
            occurrences: [onThisDayOccurrence],
            asOf: today.localDate,
            firstObservedDate: LocalDate(iso8601: "2018-01-01"),
            market: .enUS
        )
        let onThisDay = DaybreakWidgetOnThisDayInput(
            asOf: onThisDaySource.asOf,
            market: onThisDaySource.market,
            firstObservedDate: onThisDaySource.firstObservedDate,
            eligibleYearCount: onThisDaySource.eligibleYearCount,
            observedYearCount: onThisDaySource.observedYearCount,
            images: onThisDaySource.occurrences.map {
                image(
                    id: $0.wallpaperID,
                    occurrence: $0,
                    title: "Earlier source title",
                    credit: "Earlier source credit",
                    data: Data([0xAA])
                )
            },
            eligibleObservedYearCount: onThisDaySource.eligibleObservedYearCount,
            preObservationArchiveYearCount: onThisDaySource.preObservationArchiveYearCount
        )
        let input = DaybreakWidgetSnapshotInput(
            today: image(
                id: today.wallpaperID,
                occurrence: today,
                title: "Synthetic source title",
                data: todayImage,
                quickFact: "Synthetic source quick fact"
            ),
            favorites: [image(
                id: favorite.wallpaperID,
                occurrence: favorite,
                title: "Saved source title",
                data: favoriteImage
            )],
            totalFavoriteCount: 1,
            recap: recap,
            interfaceLanguageIdentifier: "ja",
            annualRecap: annual,
            annualImages: [image(
                id: today.wallpaperID,
                occurrence: today,
                title: "Annual source title",
                data: todayImage
            )],
            onThisDay: onThisDay,
            monthlyImages: [image(
                id: monthPhoto.wallpaperID,
                occurrence: monthPhoto,
                title: "Monthly source title",
                data: monthPhotoData
            )]
        )

        let published = try store.publish(input)
        let loaded = try #require(store.read())
        #expect(loaded == published)
        #expect(loaded.today?.occurrence?.id == today.id)
        #expect(loaded.today?.wallpaperID == today.wallpaperID)
        #expect(loaded.today?.quickFact == "Synthetic source quick fact")
        #expect(loaded.favorites.map(\.wallpaperID) == [favorite.wallpaperID])
        #expect(loaded.totalFavoriteCount == 1)
        #expect(loaded.interfaceLanguageIdentifier == "ja")
        #expect(loaded.recap?.observedDays == 3)
        #expect(loaded.recap?.eligibleDays == 12)
        #expect(loaded.recap?.uniqueImageCount == 3)
        #expect(loaded.recap?.favoriteImageCount == 1)
        #expect(loaded.recap?.observedDates.map(\.date) == [
            LocalDate(iso8601: "2026-12-09")!,
            LocalDate(iso8601: "2026-12-10")!,
            LocalDate(iso8601: "2026-12-12")!
        ])
        #expect(loaded.monthlyImages.map(\.occurrence) == [monthPhoto])
        #expect(loaded.monthlyImages.first?.title == "Monthly source title")
        #expect(loaded.annualRecap?.observedDays == 3)
        #expect(loaded.annualRecap?.months.map(\.month) == [12])
        #expect(loaded.annualImages.map(\.occurrence) == [today])
        #expect(loaded.annualImages.first?.title == "Annual source title")
        #expect(loaded.onThisDay?.observedYearCount == 1)
        #expect(loaded.onThisDay?.images.map(\.occurrence) == [onThisDayOccurrence])
        #expect(loaded.onThisDay?.images.first?.credit == "Earlier source credit")
        #expect(store.readThumbnailData(for: try #require(loaded.today)) == todayImage)
        #expect(store.readThumbnailData(for: loaded.favorites[0]) == favoriteImage)
        #expect(store.readThumbnailData(for: try #require(loaded.monthlyImages.first)) == monthPhotoData)
        #expect(store.readThumbnailData(for: try #require(loaded.annualImages.first)) == todayImage)
        let historicalImage = try #require(loaded.onThisDay?.images.first)
        #expect(store.readThumbnailData(for: DaybreakWidgetImageSnapshot(
            wallpaperID: historicalImage.wallpaperID,
            occurrence: historicalImage.occurrence,
            title: historicalImage.title,
            credit: historicalImage.credit,
            thumbnailFilename: historicalImage.thumbnailFilename
        )) == Data([0xAA]))
    }

    @Test("rejects annual photo samples from months with no local observations")
    func rejectsAnnualPhotoOutsideObservedMonths() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let observed = occurrence("2026-12-12", imageID: "observed-month")
        let unobserved = occurrence("2026-11-12", imageID: "unobserved-month")
        let annualRange = LocalDateRange(
            start: LocalDate(iso8601: "2026-01-01")!,
            end: LocalDate(iso8601: "2026-12-31")!
        )!
        let annual = DaybreakWidgetAnnualRecapSnapshot(RecapBuilder.yearly(
            occurrences: [observed],
            range: annualRange,
            asOf: observed.localDate,
            firstObservedDate: LocalDate(iso8601: "2026-01-01")
        ))

        #expect(throws: DaybreakWidgetSnapshotStoreError.invalidSnapshot) {
            try store.publish(DaybreakWidgetSnapshotInput(
                today: nil,
                favorites: [],
                totalFavoriteCount: 0,
                recap: nil,
                annualRecap: annual,
                annualImages: [image(
                    id: unobserved.wallpaperID,
                    occurrence: unobserved,
                    title: "Must not appear",
                    data: Data([1])
                )]
            ))
        }
    }

    @Test("publishes annual photos only from observed dates after installation")
    func publishesAnnualSampleAfterObservationStart() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let januaryArchive = occurrence("2025-01-08", imageID: "cached-january")
        let marchObservation = occurrence("2025-03-08", imageID: "observed-march")
        let range = LocalDateRange(
            start: LocalDate(iso8601: "2025-01-01")!,
            end: LocalDate(iso8601: "2025-12-31")!
        )!
        let asOf = LocalDate(iso8601: "2025-12-13")!
        let recap = RecapBuilder.yearly(
            occurrences: [januaryArchive, marchObservation],
            range: range,
            asOf: asOf,
            firstObservedDate: LocalDate(iso8601: "2025-03-01")
        )
        let annual = DaybreakWidgetAnnualRecapSnapshot(recap)
        let sample = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: [januaryArchive, marchObservation],
            eligibleMonths: recap.months,
            range: range,
            asOf: asOf,
            maximumImages: 5
        )
        let cachedDataByID = [
            januaryArchive.wallpaperID: Data([1]),
            marchObservation.wallpaperID: Data([2])
        ]
        let input = DaybreakWidgetSnapshotInput(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            annualRecap: annual,
            annualImages: sample.map { occurrence in
                image(
                    id: occurrence.wallpaperID,
                    occurrence: occurrence,
                    title: occurrence.wallpaperID.sourceImageID,
                    data: cachedDataByID[occurrence.wallpaperID]
                )
            }
        )

        let published = try store.publish(input)

        #expect(published.annualRecap?.months.map(\.month) == [3])
        #expect(published.annualImages.map(\.occurrence) == [marchObservation])
        let marchImage = try #require(published.annualImages.first)
        #expect(store.readThumbnailData(for: marchImage) == Data([2]))
    }

    @Test("reads schema version five snapshots without annual photo samples")
    func migratesSchemaFiveWithoutAnnualImages() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = occurrence("2026-12-12", imageID: "migration-today")
        let published = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(
                id: today.wallpaperID,
                occurrence: today,
                title: "Cached title",
                data: Data([1, 2, 3])
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [today])
        ))

        var legacy = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(published)) as? [String: Any]
        )
        legacy["schemaVersion"] = 5
        legacy.removeValue(forKey: "annualImages")
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        try legacyData.write(
            to: directory.appendingPathComponent("snapshot.json"),
            options: .atomic
        )

        let migrated = try #require(store.read())
        #expect(migrated.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(migrated.annualImages.isEmpty)
        #expect(migrated.today?.wallpaperID == today.wallpaperID)
    }

    @Test("offline publication retains a cached image by content identity, not occurrence date")
    func offlineRetentionUsesWallpaperIdentity() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = occurrence("2026-12-01", imageID: "same-content")
        let imageData = Data([1, 2, 3])
        let initial = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(
                id: first.wallpaperID,
                occurrence: first,
                title: "First source title",
                data: imageData
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [first])
        ))

        let later = occurrence("2026-12-02", market: .enUS, imageID: "same-content")
        let offline = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(
                id: later.wallpaperID,
                occurrence: later,
                title: "Updated source title"
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [first, later])
        ))
        #expect(offline.today?.thumbnailFilename == initial.today?.thumbnailFilename)
        #expect(store.readThumbnailData(for: try #require(offline.today)) == imageData)
        #expect(offline.today?.occurrence?.id == later.id)

        let differentContent = occurrence("2026-12-03", imageID: "different-content")
        let noReuse = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(
                id: differentContent.wallpaperID,
                occurrence: differentContent,
                title: nil
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [differentContent])
        ))
        #expect(noReuse.today?.thumbnailFilename == nil)
        #expect(store.readThumbnailData(for: try #require(noReuse.today)) == nil)
    }

    @Test("an explicit thumbnail clear removes every shared image but keeps widget data")
    func explicitThumbnailClear() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = occurrence("2026-12-12", imageID: "today")
        let favorite = occurrence("2026-12-10", imageID: "favorite")
        let monthPhoto = occurrence("2026-12-08", imageID: "monthly-photo")
        let input = DaybreakWidgetSnapshotInput(
            today: image(
                id: today.wallpaperID,
                occurrence: today,
                title: "Today",
                credit: "Today credit",
                data: Data([1]),
                quickFact: "Synthetic cached Today quick fact"
            ),
            favorites: [image(
                id: favorite.wallpaperID,
                occurrence: favorite,
                title: "Saved",
                credit: "Saved credit",
                data: Data([2]),
                quickFact: "Synthetic cached favorite quick fact"
            )],
            totalFavoriteCount: 1,
            recap: monthlyRecap(
                occurrences: [today, favorite, monthPhoto],
                favoriteIDs: [favorite.wallpaperID]
            ),
            annualRecap: DaybreakWidgetAnnualRecapSnapshot(RecapBuilder.yearly(
                occurrences: [today, favorite, monthPhoto],
                favoriteImageIDs: [favorite.wallpaperID],
                range: LocalDateRange(
                    start: LocalDate(iso8601: "2026-01-01")!,
                    end: LocalDate(iso8601: "2026-12-31")!
                )!,
                asOf: today.localDate,
                firstObservedDate: LocalDate(iso8601: "2026-01-01")
            )),
            annualImages: [image(
                id: today.wallpaperID,
                occurrence: today,
                title: "Annual photo",
                data: Data([1])
            )],
            monthlyImages: [image(
                id: monthPhoto.wallpaperID,
                occurrence: monthPhoto,
                title: "Month photo title",
                data: Data([3])
            )]
        )
        let published = try store.publish(input)

        let cleared = try #require(try store.clearThumbnails())
        #expect(cleared.today?.wallpaperID == published.today?.wallpaperID)
        #expect(cleared.favorites.map(\.wallpaperID) == published.favorites.map(\.wallpaperID))
        #expect(cleared.monthlyImages.map(\.wallpaperID) == published.monthlyImages.map(\.wallpaperID))
        #expect(cleared.monthlyImages.first?.title == "Month photo title")
        #expect(cleared.annualImages.map(\.wallpaperID) == published.annualImages.map(\.wallpaperID))
        #expect(cleared.annualImages.first?.title == "Annual photo")
        #expect(cleared.today?.quickFact == "Synthetic cached Today quick fact")
        #expect(cleared.favorites.first?.quickFact == "Synthetic cached favorite quick fact")
        #expect(cleared.recap == published.recap)
        #expect(cleared.today?.thumbnailFilename == nil)
        #expect(cleared.favorites.allSatisfy { $0.thumbnailFilename == nil })
        #expect(cleared.monthlyImages.allSatisfy { $0.thumbnailFilename == nil })
        #expect(cleared.annualImages.allSatisfy { $0.thumbnailFilename == nil })
        #expect(store.read() == cleared)
        #expect(store.readThumbnailData(for: try #require(cleared.today)) == nil)
        #expect(store.readThumbnailData(for: try #require(cleared.monthlyImages.first)) == nil)
        #expect(store.readThumbnailData(for: try #require(cleared.annualImages.first)) == nil)
        let filenames = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!filenames.contains(where: { $0.hasPrefix("thumbnail-") }))
    }

    @Test("rejects oversized images without replacing the last complete snapshot")
    func oversizedThumbnailKeepsPreviousSnapshot() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let previousOccurrence = occurrence("2026-12-01")
        let previous = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(
                id: previousOccurrence.wallpaperID,
                occurrence: previousOccurrence,
                title: "Still available offline",
                data: Data([1, 2, 3])
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [previousOccurrence])
        ))
        let next = occurrence("2026-12-02", imageID: "next")
        let oversized = DaybreakWidgetSnapshotInput(
            today: image(
                id: next.wallpaperID,
                occurrence: next,
                title: "New source",
                data: Data(count: DaybreakWidgetSnapshotStore.maximumThumbnailBytes + 1)
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [next])
        )

        #expect(throws: DaybreakWidgetSnapshotStoreError.invalidThumbnailSize) {
            try store.publish(oversized)
        }
        #expect(store.read() == previous)
    }

    @Test("rejects invalid counts, versions and path-traversing assets")
    func rejectsInvalidSnapshotFiles() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = occurrence("2026-12-01")
        let valid = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(id: today.wallpaperID, occurrence: today, title: "Valid"),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [today])
        ))
        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        let validData = try #require(try? Data(contentsOf: snapshotURL))
        let validText = try #require(String(data: validData, encoding: .utf8))
        let futureVersion = validText.replacingOccurrences(
            of: "\"schemaVersion\":\(DaybreakWidgetSnapshot.currentSchemaVersion)",
            with: "\"schemaVersion\":999"
        )
        try Data(futureVersion.utf8).write(to: snapshotURL, options: .atomic)
        #expect(store.read() == nil)

        let traversal = DaybreakWidgetSnapshot(
            today: DaybreakWidgetImageSnapshot(
                wallpaperID: today.wallpaperID,
                occurrence: today,
                title: "Invalid asset path",
                thumbnailFilename: "../outside.asset"
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: valid.recap,
            interfaceLanguageIdentifier: nil
        )
        try JSONEncoder().encode(traversal).write(to: snapshotURL, options: .atomic)
        #expect(store.read() == nil)

        try Data("not json".utf8).write(to: snapshotURL, options: .atomic)
        #expect(store.read() == nil)
    }

    @Test("migrates the previous Today-only schema without inventing other widget content")
    func migratesTodayOnlySnapshot() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let expectedOccurrence = occurrence("2026-12-01")
        let filename = "thumbnail-\(UUID().uuidString).asset"
        let image = Data([1, 2, 3])
        try image.write(to: directory.appendingPathComponent(filename))
        let legacy = LegacyWidgetSnapshot(
            schemaVersion: 1,
            occurrence: expectedOccurrence,
            title: "Legacy cached title",
            thumbnailFilename: filename
        )
        let encoded = try JSONEncoder().encode(legacy)
        try encoded.write(to: directory.appendingPathComponent("snapshot.json"))

        let migrated = try #require(store.read())
        #expect(migrated.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(migrated.today?.occurrence == expectedOccurrence)
        #expect(migrated.today?.title == "Legacy cached title")
        #expect(migrated.favorites.isEmpty)
        #expect(migrated.totalFavoriteCount == 0)
        #expect(migrated.recap == nil)
        #expect(store.readThumbnailData(for: try #require(migrated.today)) == image)
    }

    @Test("migrates a v2 aggregate without fabricating annual or On This Day data")
    func migratesAggregateSnapshotV2() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = Data("""
        {
          "schemaVersion": 2,
          "today": null,
          "favorites": [],
          "totalFavoriteCount": 0,
          "recap": null,
          "interfaceLanguageIdentifier": null
        }
        """.utf8)
        try legacy.write(to: directory.appendingPathComponent("snapshot.json"))

        let migrated = try #require(store.read())
        #expect(migrated.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(migrated.today == nil)
        #expect(migrated.favorites.isEmpty)
        #expect(migrated.recap == nil)
        #expect(migrated.annualRecap == nil)
        #expect(migrated.onThisDay == nil)
    }

    @Test("migrates a v4 aggregate without inventing monthly photos")
    func migratesSchemaV4WithoutMonthlyPhotos() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = Data("""
        {
          "schemaVersion": 4,
          "today": null,
          "favorites": [],
          "totalFavoriteCount": 0,
          "recap": null,
          "interfaceLanguageIdentifier": null
        }
        """.utf8)
        try legacy.write(to: directory.appendingPathComponent("snapshot.json"))

        let migrated = try #require(store.read())
        #expect(migrated.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(migrated.monthlyImages.isEmpty)
        #expect(migrated.today == nil)
        #expect(migrated.recap == nil)
    }

    @Test("migrates v3 image snapshots with absent quick facts as unavailable")
    func migratesSchemaV3WithoutQuickFact() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let today = occurrence("2026-12-01")
        _ = try store.publish(DaybreakWidgetSnapshotInput(
            today: image(id: today.wallpaperID, occurrence: today, title: "Legacy title"),
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil
        ))

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        let current = try String(contentsOf: snapshotURL, encoding: .utf8)
        let previousSchema = current.replacingOccurrences(
            of: "\"schemaVersion\":\(DaybreakWidgetSnapshot.currentSchemaVersion)",
            with: "\"schemaVersion\":3"
        )
        #expect(previousSchema != current)
        try Data(previousSchema.utf8).write(to: snapshotURL, options: .atomic)

        let migrated = try #require(store.read())
        #expect(migrated.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(migrated.today?.occurrence == today)
        #expect(migrated.today?.quickFact == nil)
    }

    @Test("decodes schema-compatible On This Day snapshots without additive coverage fields")
    func decodesOnThisDaySnapshotWithoutCoverageFields() throws {
        let asOf = LocalDate(iso8601: "2026-12-12")!
        let firstObservedDate = LocalDate(iso8601: "2025-12-12")!
        let onThisDay = DaybreakWidgetOnThisDaySnapshot(
            asOf: asOf,
            market: .jaJP,
            firstObservedDate: firstObservedDate,
            eligibleYearCount: 1,
            observedYearCount: 1,
            images: []
        )
        let snapshot = DaybreakWidgetSnapshot(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            interfaceLanguageIdentifier: nil,
            onThisDay: onThisDay
        )
        let data = try JSONEncoder().encode(snapshot)
        let encoded = String(decoding: data, as: UTF8.self)
        #expect(!encoded.contains("eligibleObservedYearCount"))
        #expect(!encoded.contains("preObservationArchiveYearCount"))

        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        try data.write(to: directory.appendingPathComponent("snapshot.json"))
        let decoded = try #require(store.read())
        #expect(decoded.schemaVersion == DaybreakWidgetSnapshot.currentSchemaVersion)
        #expect(decoded.onThisDay?.eligibleObservedYearCount == nil)
        #expect(decoded.onThisDay?.preObservationArchiveYearCount == nil)
    }

    @Test("February 29 history includes only eligible leap years in the exact market")
    func preservesLeapDayHistoryAndCoverage() throws {
        let asOf = LocalDate(iso8601: "2024-02-29")!
        let oldestDate = LocalDate(iso8601: "2016-01-01")!
        let matching = [
            occurrence("2020-02-29", market: .jaJP, imageID: "leap-2020"),
            occurrence("2016-02-29", market: .jaJP, imageID: "leap-2016"),
            occurrence("2020-02-29", market: .enUS, imageID: "other-market"),
            occurrence("2020-02-28", market: .jaJP, imageID: "neighboring-day"),
            occurrence("2024-02-29", market: .jaJP, imageID: "current-year")
        ]
        let recap = RecapBuilder.onThisDay(
            occurrences: matching,
            asOf: asOf,
            firstObservedDate: oldestDate,
            market: .jaJP
        )
        #expect(recap.eligibleYearCount == 2)
        #expect(recap.observedYearCount == 2)
        #expect(recap.eligibleObservedYearCount == 2)
        #expect(recap.preObservationArchiveYearCount == 0)
        #expect(recap.occurrences.map(\.localDate) == [
            LocalDate(iso8601: "2020-02-29")!,
            LocalDate(iso8601: "2016-02-29")!
        ])

        let input = DaybreakWidgetSnapshotInput(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            onThisDay: DaybreakWidgetOnThisDayInput(
                asOf: recap.asOf,
                market: recap.market,
                firstObservedDate: recap.firstObservedDate,
                eligibleYearCount: recap.eligibleYearCount,
                observedYearCount: recap.observedYearCount,
                images: recap.occurrences.map {
                    image(id: $0.wallpaperID, occurrence: $0, title: $0.localDate.iso8601)
                },
                eligibleObservedYearCount: recap.eligibleObservedYearCount,
                preObservationArchiveYearCount: recap.preObservationArchiveYearCount
            )
        )
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stored = try store.publish(input)
        #expect(stored.onThisDay?.images.map(\.occurrence.localDate) == [
            LocalDate(iso8601: "2020-02-29")!,
            LocalDate(iso8601: "2016-02-29")!
        ])
    }

    @Test("keeps pre-observation archive history while excluding it from local coverage")
    func publishesPreObservationArchiveHistory() throws {
        let asOf = LocalDate(iso8601: "2026-12-12")!
        let firstObservedDate = LocalDate(iso8601: "2025-12-12")!
        let archived = occurrence("2018-12-12", market: .jaJP, imageID: "archive")
        let locallyObserved = occurrence("2025-12-12", market: .jaJP, imageID: "local")
        let recap = RecapBuilder.onThisDay(
            occurrences: [archived, locallyObserved],
            asOf: asOf,
            firstObservedDate: firstObservedDate,
            market: .jaJP
        )
        let input = DaybreakWidgetSnapshotInput(
            today: image(
                id: WallpaperID(source: .bing, sourceImageID: "today"),
                occurrence: occurrence("2026-12-12", market: .jaJP, imageID: "today")
            ),
            favorites: [],
            totalFavoriteCount: 0,
            recap: nil,
            onThisDay: DaybreakWidgetOnThisDayInput(
                asOf: recap.asOf,
                market: recap.market,
                firstObservedDate: recap.firstObservedDate,
                eligibleYearCount: recap.eligibleYearCount,
                observedYearCount: recap.observedYearCount,
                images: recap.occurrences.map {
                    image(id: $0.wallpaperID, occurrence: $0, title: $0.localDate.iso8601)
                },
                eligibleObservedYearCount: recap.eligibleObservedYearCount,
                preObservationArchiveYearCount: recap.preObservationArchiveYearCount
            )
        )
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let published = try store.publish(input)
        #expect(published.isValid)
        let loaded = try #require(store.read())
        #expect(loaded == published)
        #expect(loaded.onThisDay?.eligibleYearCount == 1)
        #expect(loaded.onThisDay?.observedYearCount == 2)
        #expect(loaded.onThisDay?.eligibleObservedYearCount == 1)
        #expect(loaded.onThisDay?.preObservationArchiveYearCount == 1)
        #expect(loaded.onThisDay?.images.map(\.occurrence) == [
            locallyObserved,
            archived
        ])
    }

    @Test("rejects excessive or out-of-month photo samples without replacing the last snapshot")
    func rejectsInvalidMonthlyPhotoSamples() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let previous = try store.publish(DaybreakWidgetSnapshotInput(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [])
        ))

        let excessiveOccurrences = (1...(DaybreakWidgetSnapshotStore.maximumMonthlyRecapImages + 1)).map {
            day in
            occurrence(
                String(format: "2026-12-%02d", day),
                imageID: "month-\(day)"
            )
        }
        let excessive = DaybreakWidgetSnapshotInput(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: excessiveOccurrences),
            monthlyImages: excessiveOccurrences.map {
                image(id: $0.wallpaperID, occurrence: $0, data: Data([1]))
            }
        )
        #expect(throws: DaybreakWidgetSnapshotStoreError.tooManyMonthlyImages) {
            try store.publish(excessive)
        }
        #expect(store.read() == previous)

        let outsideMonth = occurrence("2026-11-30", imageID: "outside-month")
        let invalidDate = DaybreakWidgetSnapshotInput(
            today: nil,
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: []),
            monthlyImages: [image(id: outsideMonth.wallpaperID, occurrence: outsideMonth)]
        )
        #expect(throws: DaybreakWidgetSnapshotStoreError.invalidSnapshot) {
            try store.publish(invalidDate)
        }
        #expect(store.read() == previous)
    }

    @Test("bounds retained image files and preserves all images referenced by the current snapshot")
    func boundsRetainedThumbnails() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var latest: DaybreakWidgetSnapshot?
        for day in 1...12 {
            let current = occurrence(
                String(format: "2026-12-%02d", day),
                imageID: "image-\(day)"
            )
            latest = try store.publish(DaybreakWidgetSnapshotInput(
                today: image(
                    id: current.wallpaperID,
                    occurrence: current,
                    data: Data([UInt8(day)])
                ),
                favorites: [],
                totalFavoriteCount: 0,
                recap: monthlyRecap(occurrences: [current])
            ))
        }

        let filenames = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let thumbnails = filenames.filter { $0.hasPrefix("thumbnail-") }
        #expect(thumbnails.count <= DaybreakWidgetSnapshotStore.maximumRetainedThumbnails)
        let current = try #require(latest)
        #expect(store.read() == current)
        #expect(store.readThumbnailData(for: try #require(current.today)) == Data([12]))
    }

    @Test("rejects unsupported interface languages and impossible recap coverage")
    func validatesWidgetPresentationData() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = occurrence("2026-12-12")
        let invalidLanguage = DaybreakWidgetSnapshotInput(
            today: image(id: current.wallpaperID, occurrence: current),
            favorites: [],
            totalFavoriteCount: 0,
            recap: monthlyRecap(occurrences: [current]),
            interfaceLanguageIdentifier: "fr"
        )
        #expect(throws: DaybreakWidgetSnapshotStoreError.invalidLanguage) {
            try store.publish(invalidLanguage)
        }

        let invalidRecap = DaybreakWidgetRecapSnapshot(
            rangeStart: LocalDate(iso8601: "2026-12-01")!,
            rangeEnd: LocalDate(iso8601: "2026-12-31")!,
            asOf: LocalDate(iso8601: "2026-12-12")!,
            eligibleDays: 2,
            observedDays: 3,
            uniqueImageCount: 1,
            favoriteImageCount: 0,
            coverageState: .partial
        )
        let badCoverage = DaybreakWidgetSnapshotInput(
            today: image(id: current.wallpaperID, occurrence: current),
            favorites: [],
            totalFavoriteCount: 0,
            recap: invalidRecap
        )
        #expect(throws: DaybreakWidgetSnapshotStoreError.invalidRecap) {
            try store.publish(badCoverage)
        }
        #expect(store.read() == nil)
    }

    @Test("a missing app-group identifier disables only the optional shared store")
    func appGroupResolutionIsOptional() {
        let missing = DaybreakWidgetSnapshotStore(appGroupIdentifier: nil)
        let blank = DaybreakWidgetSnapshotStore(appGroupIdentifier: "  ")
        #expect(missing == nil)
        #expect(blank == nil)
    }
}

private struct LegacyWidgetSnapshot: Encodable {
    let schemaVersion: Int
    let occurrence: WallpaperOccurrence
    let title: String?
    let thumbnailFilename: String?
}
