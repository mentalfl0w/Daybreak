import DaybreakCore
import Foundation
import Testing
@testable import DaybreakMobile

@Suite("Mobile data store")
struct MobileDataStoreTests {
    @Test("refresh persists the archive, joins the story and backfills thumbnails")
    func refreshPersistsArchiveStoryAndThumbnails() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("Refresh")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )

        let (updates, continuation) = AsyncStream.makeStream(of: MobileTodaySnapshot.self)
        let today = try await store.refreshToday(market: .zhCN) { current in
            let counts = await transport.counts()
            #expect(counts.images == 1)
            continuation.yield(current)
        }
        continuation.finish()
        var iterator = updates.makeAsyncIterator()
        let early = try #require(await iterator.next())
        #expect(early.wallpaperID == MobileSyntheticFixture.owlID)
        #expect(early.hasThumbnail)
        #expect(early.storyMatch?.isMatched == true)
        #expect(await iterator.next() == nil)

        #expect(today.market == .zhCN)
        #expect(today.sourceDate == MobileSyntheticFixture.date("2026-11-24"))
        #expect(today.wallpaperID == MobileSyntheticFixture.owlID)
        #expect(today.hasThumbnail)
        #expect(!today.hasOriginal)
        #expect(today.storyMatch?.isMatched == true)
        #expect(
            today.storyMatch?.availableStory?.headline
                == "Synthetic owl story headline"
        )

        let snapshot = try await store.repositorySnapshot()
        #expect(snapshot.occurrences.count == 2)
        #expect(snapshot.stories.count == 1)
        #expect(
            snapshot.availableThumbnailIDs
                == Set([MobileSyntheticFixture.fernID, MobileSyntheticFixture.owlID])
        )
        #expect(snapshot.missingAssets.isEmpty)

        let cached = try await store.cachedTodaySnapshot(market: .zhCN)
        #expect(cached?.key == today.key)
        #expect(cached?.hasThumbnail == true)

        let counts = await transport.counts()
        #expect(counts.archive == 1)
        #expect(counts.stories == 1)
        #expect(counts.images == 2)
    }

    @Test("an original download is verified, recorded and reused")
    func originalDownloadIsVerifiedAndReused() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("Original")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)

        let firstURL = try await store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )
        let values = try firstURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        #expect(values.isRegularFile == true)
        #expect((values.fileSize ?? 0) > 0)

        let day = try await store.daySnapshot(for: today.key)
        #expect(day?.hasOriginal == true)
        #expect(day?.hasThumbnail == true)

        let firstCounts = await transport.counts()
        let secondURL = try await store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )
        let secondCounts = await transport.counts()
        #expect(secondURL == firstURL)
        #expect(secondCounts.images == firstCounts.images)
    }

    @Test("offline and cancelled refreshes keep cached records")
    func failedRefreshesKeepCache() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("Offline")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let original = try await store.refreshToday(market: .zhCN)

        await transport.setMode(.failure)
        do {
            _ = try await store.refreshToday(market: .zhCN)
            Issue.record("Offline refresh unexpectedly succeeded")
        } catch let error as MobileStoreError {
            guard case .offline = error else {
                Issue.record("Expected an offline error, got \(error)")
                return
            }
        }

        let cached = try await store.cachedTodaySnapshot(market: .zhCN)
        #expect(cached?.key == original.key)
        #expect(cached?.hasThumbnail == true)

        await transport.setMode(.cancellation)
        do {
            _ = try await store.refreshToday(market: .zhCN)
            Issue.record("Cancelled refresh unexpectedly succeeded")
        } catch is CancellationError {
            // Expected: cancellation is not converted into a data loss error.
        }

        let afterCancellation = try await store.cachedTodaySnapshot(market: .zhCN)
        #expect(afterCancellation?.key == original.key)
    }

    @Test("parallel original requests for one image share a single download")
    func concurrentOriginalRequestsAreCoalesced() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("Coalesce")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        await transport.setImageDelay(.milliseconds(500))
        let before = await transport.counts()

        async let first = store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )
        async let second = store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )
        let urls = try await (first, second)
        let after = await transport.counts()

        #expect(urls.0 == urls.1)
        #expect(after.images == before.images + 1)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == urls.0
        )
    }

    @Test("cancelling the sole waiter cancels the shared download")
    func cancellationCancelsSharedDownload() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("CancelDownload")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        await transport.setImageDelay(.milliseconds(500))

        let request = Task {
            try await store.ensureImage(
                kind: .original,
                for: today.occurrence,
                allowNetwork: true
            )
        }
        try await Task.sleep(for: .milliseconds(100))
        request.cancel()

        do {
            _ = try await request.value
            Issue.record("Cancelled image request unexpectedly succeeded")
        } catch is CancellationError {
            // Expected: cancellation is not hidden behind a successful file.
        }

        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }

    @Test("refresh keeps archive data when automatic cleanup removes over-budget thumbnails")
    func refreshEvictsOverBudgetThumbnails() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("RefreshEviction")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.thumbnailCacheLimitBytes = 0
        environment.settingsStore.save(settings)

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )

        let today = try await store.refreshToday(market: .zhCN)
        let snapshot = try await store.repositorySnapshot()
        let counts = await transport.counts()

        #expect(!today.hasThumbnail)
        #expect(snapshot.occurrences.count == 2)
        #expect(snapshot.stories.count == 1)
        #expect(snapshot.assets.filter { $0.kind == .thumbnail }.isEmpty)
        #expect(counts.images == 2)
    }

    @Test("an on-demand download evicts older local assets to configured limits")
    func downloadedOriginalTriggersAutomaticEviction() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("DownloadEviction")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = MobileSyntheticFixture.syntheticPNG.count
        environment.settingsStore.save(settings)

        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: MobileSyntheticFixture.fernID,
            fileExtension: "png",
            accessedAt: Date(timeIntervalSince1970: 1)
        )

        let downloadedURL = try await store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )

        #expect(FileManager.default.fileExists(atPath: downloadedURL.path))
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: MobileSyntheticFixture.fernID
            ) == nil
        )
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == downloadedURL
        )
        #expect(try await store.repositorySnapshot().occurrences.count == 2)
    }

    @Test("automatic cleanup failure does not fail a successful image download")
    func automaticCleanupFailureDoesNotFailImageDownload() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("CleanupFailure")
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = 0
        let settingsStore = AutomaticCacheEvictionFailureSettingsStore(
            settings: settings,
            repositoryDirectory: directory
        )
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: MobileSyntheticFixture.fernID,
            fileExtension: "png",
            accessedAt: Date(timeIntervalSince1970: 1)
        )
        settingsStore.failNextEvictionCommit()

        let downloadedURL = try await store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )

        #expect(settingsStore.madeRepositoryReadOnly)
        #expect(FileManager.default.fileExists(atPath: downloadedURL.path))
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == downloadedURL
        )
    }

    @Test("cached data is copied before bounded cleanup removes its source")
    func cachedImageDataCompletesBeforeEviction() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("DataReadLease")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = 0
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: today.wallpaperID,
            fileExtension: "png"
        )

        let data = try await store.cachedImageData(
            kind: .original,
            for: today.wallpaperID
        )

        #expect(data == MobileSyntheticFixture.syntheticPNG)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }

    @Test("An original miss leaves the fallback thumbnail readable before cleanup")
    func originalMissPreservesThumbnailUntilRead() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("ThumbnailFallback")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }
        var settings = MobileSettings()
        settings.thumbnailCacheLimitBytes = 0
        environment.settingsStore.save(settings)
        let store = MobileDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore
        )
        let repository = try await store.processRepository()
        let image = MobileSyntheticFixture.fernID
        try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG, kind: .thumbnail, for: image, fileExtension: "png"
        )

        #expect(try await store.cachedImageData(kind: .original, for: image) == nil)
        let fallback = try await store.cachedImageData(kind: .thumbnail, for: image)
        #expect(fallback == MobileSyntheticFixture.syntheticPNG)
        #expect(try await store.cachedImageURL(kind: .thumbnail, for: image) == nil)
    }

    @Test("intent source copies survive bounded cleanup without evicting favorites")
    func intentCopySurvivesBoundedCapacity() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("IntentCapacity")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = MobileSyntheticFixture.syntheticPNG.count
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let snapshot = try await store.repositorySnapshot()
        let fern = try #require(
            snapshot.occurrences.first {
                $0.wallpaperID == MobileSyntheticFixture.fernID
            }
        )
        _ = try await store.ensureImage(
            kind: .original,
            for: fern,
            allowNetwork: true
        )
        _ = try await store.setFavorite(fern.wallpaperID, isFavorite: true)
        let service = MobileIntentService(
            dataStore: store,
            settingsStore: environment.settingsStore
        )

        let prepared = try await service.prepareIntentImage(
            .occurrence(today.key, today.wallpaperID),
            variant: .original
        )
        defer { try? FileManager.default.removeItem(at: prepared.fileURL) }

        #expect(try Data(contentsOf: prepared.fileURL) == MobileSyntheticFixture.syntheticPNG)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: fern.wallpaperID
            ) != nil
        )
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }


    @Test("ordinary downloads survive cleanup when protected assets fill capacity")
    func downloadedOriginalSurvivesProtectionPressure() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("ProtectedCapacity")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = MobileSyntheticFixture.syntheticPNG.count
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let snapshot = try await store.repositorySnapshot()
        let fern = try #require(
            snapshot.occurrences.first {
                $0.wallpaperID == MobileSyntheticFixture.fernID
            }
        )
        _ = try await store.ensureImage(
            kind: .original,
            for: fern,
            allowNetwork: true
        )
        _ = try await store.setFavorite(fern.wallpaperID, isFavorite: true)

        let downloadedURL = try await store.ensureImage(
            kind: .original,
            for: today.occurrence,
            allowNetwork: true
        )

        #expect(FileManager.default.fileExists(atPath: downloadedURL.path))
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == downloadedURL
        )
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: fern.wallpaperID
            ) != nil
        )
    }
    @Test("concurrent intent copies hold independent source-use leases")
    func concurrentIntentCopiesKeepSourcesUntilBothCopiesFinish() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("IntentConcurrent")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = MobileSyntheticFixture.syntheticPNG.count
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let snapshot = try await store.repositorySnapshot()
        let fern = try #require(
            snapshot.occurrences.first {
                $0.wallpaperID == MobileSyntheticFixture.fernID
            }
        )
        _ = try await store.ensureImage(
            kind: .original,
            for: fern,
            allowNetwork: true
        )
        _ = try await store.setFavorite(fern.wallpaperID, isFavorite: true)
        await transport.setImageDelay(.milliseconds(150))
        let before = await transport.counts()
        let service = MobileIntentService(
            dataStore: store,
            settingsStore: environment.settingsStore
        )

        async let first = service.prepareIntentImage(
            .occurrence(today.key, today.wallpaperID),
            variant: .original
        )
        async let second = service.prepareIntentImage(
            .occurrence(today.key, today.wallpaperID),
            variant: .original
        )
        let copies = try await (first, second)
        defer {
            try? FileManager.default.removeItem(at: copies.0.fileURL)
            try? FileManager.default.removeItem(at: copies.1.fileURL)
        }
        let after = await transport.counts()

        #expect(after.images == before.images + 1)
        #expect(try Data(contentsOf: copies.0.fileURL) == MobileSyntheticFixture.syntheticPNG)
        #expect(try Data(contentsOf: copies.1.fileURL) == MobileSyntheticFixture.syntheticPNG)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: fern.wallpaperID
            ) != nil
        )
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }
    @Test("preview leases hold bounded-cache files until the consumer closes")
    func previewLeaseProtectsSourceUntilRelease() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("PreviewLease")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = 0
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: today.wallpaperID,
            fileExtension: "png"
        )
        let lease = try await store.acquireAssetUse(for: today.wallpaperID)

        await store.evictCacheAutomatically()
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) != nil
        )

        await lease.release()
        await lease.release()
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }

    @Test("scoped image use releases its lease after cancellation or failure")
    func scopedImageUseReleasesLeaseOnCancellationAndFailure() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("ScopedUseRelease")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = 0
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: today.wallpaperID,
            fileExtension: "png"
        )

        let failureWasPropagated: Bool
        do {
            try await store.withImageFile(
                kind: .original,
                for: today.occurrence,
                allowNetwork: false
            ) { _ in
                throw MobileImageUseTestFailure.expected
            }
            failureWasPropagated = false
        } catch {
            failureWasPropagated = error is MobileImageUseTestFailure
        }
        #expect(failureWasPropagated)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )

        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: today.wallpaperID,
            fileExtension: "png"
        )
        let cancellationTask = Task {
            try await store.withImageFile(
                kind: .original,
                for: today.occurrence,
                allowNetwork: false
            ) { _ in
                try await Task.sleep(for: .seconds(30))
            }
        }
        await Task.yield()
        cancellationTask.cancel()

        let cancellationWasPropagated: Bool
        do {
            try await cancellationTask.value
            cancellationWasPropagated = false
        } catch is CancellationError {
            cancellationWasPropagated = true
        } catch {
            cancellationWasPropagated = false
        }
        #expect(cancellationWasPropagated)
        #expect(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            ) == nil
        )
    }

    @Test("intent copies refresh modification dates before stale-copy cleanup")
    func intentCopyRefreshesModificationDate() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("IntentCopyMTime")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }

        var settings = MobileSettings()
        settings.originalCacheLimitBytes = MobileSyntheticFixture.syntheticPNG.count * 4
        environment.settingsStore.save(settings)
        let transport = MobileSyntheticTransport(
            archive: MobileSyntheticFixture.archiveData,
            stories: MobileSyntheticFixture.storyData,
            image: MobileSyntheticFixture.syntheticPNG
        )
        let store = MobileSyntheticFixture.makeDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore,
            transport: transport
        )
        let today = try await store.refreshToday(market: .zhCN)
        let repository = try await store.processRepository()
        _ = try await repository.storeAsset(
            MobileSyntheticFixture.syntheticPNG,
            kind: .original,
            for: today.wallpaperID,
            fileExtension: "png"
        )
        let sourceURL = try #require(
            try await store.cachedImageURL(
                kind: .original,
                for: today.wallpaperID
            )
        )
        let oldDate = Date(timeIntervalSince1970: 1)
        try FileManager.default.setAttributes(
            [.modificationDate: oldDate],
            ofItemAtPath: sourceURL.path
        )
        let service = MobileIntentService(
            dataStore: store,
            settingsStore: environment.settingsStore
        )

        let first = try await service.prepareIntentImage(
            .occurrence(today.key, today.wallpaperID),
            variant: .original
        )
        defer { try? FileManager.default.removeItem(at: first.fileURL) }
        let attributes = try FileManager.default.attributesOfItem(
            atPath: first.fileURL.path
        )
        let copiedDate = try #require(attributes[.modificationDate] as? Date)
        #expect(copiedDate > Date().addingTimeInterval(-24 * 60 * 60))

        let second = try await service.prepareIntentImage(
            .occurrence(today.key, today.wallpaperID),
            variant: .original
        )
        defer { try? FileManager.default.removeItem(at: second.fileURL) }
        #expect(FileManager.default.fileExists(atPath: first.fileURL.path))
    }
}


private enum MobileImageUseTestFailure: Error {
    case expected
}
private final class AutomaticCacheEvictionFailureSettingsStore:
    MobileSettingsPersisting,
    @unchecked Sendable
{
    private let repositoryDirectory: URL
    private let lock = NSLock()
    private var settings: MobileSettings
    private var readsUntilFailure: Int?
    private var didMakeRepositoryReadOnly = false

    init(settings: MobileSettings, repositoryDirectory: URL) {
        self.settings = settings
        self.repositoryDirectory = repositoryDirectory
    }

    var madeRepositoryReadOnly: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didMakeRepositoryReadOnly
    }

    func failNextEvictionCommit() {
        lock.lock()
        readsUntilFailure = 2
        didMakeRepositoryReadOnly = false
        lock.unlock()
    }

    func load() -> MobileSettings {
        let shouldMakeReadOnly: Bool
        let settings: MobileSettings
        lock.lock()
        if let readsUntilFailure {
            shouldMakeReadOnly = readsUntilFailure == 1
            self.readsUntilFailure = readsUntilFailure > 1
                ? readsUntilFailure - 1
                : nil
        } else {
            shouldMakeReadOnly = false
        }
        settings = self.settings
        lock.unlock()

        if shouldMakeReadOnly {
            do {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o500],
                    ofItemAtPath: repositoryDirectory.path
                )
                lock.lock()
                didMakeRepositoryReadOnly = true
                lock.unlock()
            } catch {
                // The test assertion reports if the failure could not be armed.
            }
        }
        return settings
    }

    func save(_ settings: MobileSettings) {
        lock.lock()
        self.settings = settings
        lock.unlock()
    }
}
