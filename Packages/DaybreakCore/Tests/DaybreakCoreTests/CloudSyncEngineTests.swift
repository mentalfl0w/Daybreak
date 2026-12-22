import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DaybreakCore

// MARK: - Fixtures

private enum CloudSyncFixture {
    static let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)
    static let fixedNow = Date(timeIntervalSince1970: 1_800_000_100)
    static let pngData = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
    )!

    /// Distinct bytes from `pngData` so thumbnail and original cannot collapse
    /// into one content-addressed blob.
    static let originalPNGData = makePNG(width: 2, height: 2, red: 0.7, green: 0.25, blue: 0.1)

    private static func makePNG(
        width: Int,
        height: Int,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            preconditionFailure("Synthetic CGContext could not be created")
        }
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            preconditionFailure("Synthetic CGImage could not be created")
        }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            "public.png" as CFString,
            1,
            nil
        ) else {
            preconditionFailure("Synthetic CGImageDestination could not be created")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            preconditionFailure("Synthetic PNG could not be finalized")
        }
        return mutable as Data
    }

    static func date(_ iso8601: String) -> LocalDate {
        guard let value = LocalDate(iso8601: iso8601) else {
            preconditionFailure("Invalid synthetic date")
        }
        return value
    }

    static func image(_ sourceImageID: String, source: SourceID = .bing) -> WallpaperID {
        WallpaperID(source: source, sourceImageID: sourceImageID)
    }

    static func occurrence(
        _ iso8601: String,
        market: Market = .zhCN,
        imageID: String
    ) -> WallpaperOccurrence {
        WallpaperOccurrence(
            source: .bing,
            market: market,
            localDate: date(iso8601),
            wallpaperID: image(imageID),
            publisherTime: fetchedAt,
            revision: 0
        )
    }

    static func metadata(
        _ iso8601: String,
        market: Market = .zhCN,
        imageID: String,
        title: String = "Synthetic metadata title"
    ) -> WallpaperMetadataRecord {
        WallpaperMetadataRecord(
            key: OccurrenceKey(source: .bing, market: market, localDate: date(iso8601)),
            wallpaperID: image(imageID),
            title: title,
            copyright: "Synthetic copyright",
            sourceURL: URL(string: "https://example.invalid/synthetic-content")!,
            originalLocale: market.rawValue,
            fetchedAt: fetchedAt,
            contentHash: "synthetic-content-hash"
        )
    }

    static func story(
        _ iso8601: String,
        market: Market = .zhCN,
        imageID: String?
    ) -> DailyStoryRecord {
        let identifier = "story:\(market.rawValue):\(iso8601):\(imageID ?? "unbound")"
        guard let story = DailyStoryRecord(
            id: identifier,
            source: .bing,
            market: market,
            date: date(iso8601),
            associatedWallpaperID: imageID.map { image($0) },
            title: "Synthetic story title",
            headline: "Synthetic headline",
            body: "Synthetic story body.",
            quickFact: nil,
            copyright: "Synthetic copyright",
            originalLocale: market.rawValue,
            sourceURL: URL(string: "https://example.invalid/synthetic-content")!,
            fetchedAt: fetchedAt,
            contentHash: "synthetic-\(identifier)",
            sourceFields: ["Synthetic.ImageContent.Headline"],
            availability: .available
        ) else {
            preconditionFailure("Invalid synthetic story fixture")
        }
        return story
    }

    static func wallpaper(_ imageID: String) -> WallpaperRecord {
        WallpaperRecord(
            source: .bing,
            wallpaperID: image(imageID),
            canonicalTitle: "Synthetic wallpaper title",
            copyright: "Synthetic copyright",
            sourceURL: URL(string: "https://example.invalid/synthetic-wallpaper"),
            fetchedAt: fetchedAt
        )
    }

    static func makeDirectory(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "DaybreakSyncTests-\(name)-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private struct SyncSeed {
    let wallpaper: WallpaperRecord
    let occurrence: WallpaperOccurrence
    let metadata: WallpaperMetadataRecord
    let story: DailyStoryRecord
    let pin: PinnedOccurrence
    let localDate: LocalDate

    var wallpaperID: WallpaperID { wallpaper.wallpaperID }
}

private enum SyncSeeder {
    @discardableResult
    static func populate(
        _ repository: WallpaperRepository,
        market: Market = .zhCN,
        imageID: String = "image-A",
        iso8601: String = "2026-11-23",
        includeOriginal: Bool = false,
        thumbnailData: Data = CloudSyncFixture.pngData
    ) async throws -> SyncSeed {
        let wallpaper = CloudSyncFixture.wallpaper(imageID)
        let occurrence = CloudSyncFixture.occurrence(iso8601, market: market, imageID: imageID)
        let metadata = CloudSyncFixture.metadata(iso8601, market: market, imageID: imageID)
        let story = CloudSyncFixture.story(iso8601, market: market, imageID: imageID)
        _ = try await repository.upsertWallpapers([wallpaper])
        _ = try await repository.upsertOccurrences([occurrence])
        _ = try await repository.upsertMetadata([metadata])
        _ = try await repository.upsertStories([story])
        _ = try await repository.setFavorite(wallpaper.wallpaperID, isFavorite: true)
        _ = try await repository.setPinned(occurrence, isPinned: true)
        _ = try await repository.storeAsset(
            thumbnailData,
            kind: .thumbnail,
            for: wallpaper.wallpaperID,
            fileExtension: thumbnailData == CloudSyncFixture.pngData ? "png" : "bin"
        )
        if includeOriginal {
            _ = try await repository.storeAsset(
                CloudSyncFixture.originalPNGData,
                kind: .original,
                for: wallpaper.wallpaperID,
                fileExtension: "png"
            )
        }
        return SyncSeed(
            wallpaper: wallpaper,
            occurrence: occurrence,
            metadata: metadata,
            story: story,
            pin: PinnedOccurrence(key: occurrence.id, wallpaperID: wallpaper.wallpaperID),
            localDate: occurrence.localDate
        )
    }
}

// MARK: - Folder double

private actor TestGate {
    private var isOpen = false
    private var waitingCount = 0
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        waitingCount += 1
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        waitingCount = 0
        let pending = continuations
        continuations = []
        for continuation in pending {
            continuation.resume()
        }
    }

    func waiting() -> Int {
        waitingCount
    }
}

private actor TestCloudFolderStore: CloudSyncFolderAccessing {
    let root: URL
    private var stateValue: CloudSyncFolderState = .notAuthorized
    private var failIO = false
    private var gate: TestGate?
    private var gatePrefix: String?
    private(set) var writeCount = 0
    private(set) var operationListings = 0
    private(set) var operationReads = 0
    private(set) var operationPublications = 0
    private(set) var downloadRequests: [String] = []
    private(set) var blobListings = 0
    private var notDownloadedPaths: Set<String> = []
    private var transientReadPaths: Set<String> = []
    private var syntheticListings: [String: [CloudSyncFolderEntry]] = [:]

    init(root: URL) {
        self.root = root
        if !FileManager.default.fileExists(atPath: root.path) {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }

    func setState(_ state: CloudSyncFolderState) {
        stateValue = state
    }

    func setNotDownloadedPaths(_ paths: Set<String>) {
        notDownloadedPaths = paths
    }
    func setTransientReadPaths(_ paths: Set<String>) {
        transientReadPaths = paths
    }

    func setSyntheticListing(_ entries: [CloudSyncFolderEntry], at relativePath: String) {
        syntheticListings[relativePath] = entries
    }


    func setFailIO(_ value: Bool) {
        failIO = value
    }

    func setGate(_ gate: TestGate?, prefix: String? = nil) {
        self.gate = gate
        self.gatePrefix = prefix
    }

    func resetCounters() {
        writeCount = 0
        operationListings = 0
        operationReads = 0
        operationPublications = 0
        downloadRequests = []
        blobListings = 0
    }

    func currentState() async -> CloudSyncFolderState {
        stateValue
    }

    func openIfNeeded() async -> CloudSyncFolderState {
        stateValue
    }

    func authorizeFolder(_ folderURL: URL) async throws -> String {
        stateValue = .active(displayName: "SyntheticSync")
        return "SyntheticSync"
    }

    func replaceFolderAuthorization(with folderURL: URL) async throws -> String {
        stateValue = .active(displayName: "SyntheticSync")
        return "SyntheticSync"
    }

    func disableFolder() async throws {
        stateValue = .notAuthorized
    }

    func readFile(relativePath: String, maxBytes: Int) async throws -> Data {
        if relativePath.hasPrefix("operations/") { operationReads += 1 }
        if failIO { throw CloudSyncFolderAccessError.retryable }
        if notDownloadedPaths.contains(relativePath) {
            throw CloudSyncFolderAccessError.notDownloaded
        }
        if transientReadPaths.contains(relativePath) {
            throw CloudSyncFolderAccessError.retryable
        }

        let url = root.appendingPathComponent(relativePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            throw CloudSyncFolderAccessError.notFound
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CloudSyncFolderAccessError.other
        }
        guard data.count <= maxBytes else {
            throw CloudSyncFolderAccessError.tooLarge
        }
        return data
    }

    func writeFile(_ data: Data, relativePath: String) async throws {
        if let gate, gatePrefix.map({ relativePath.hasPrefix($0) }) ?? true {
            await gate.wait()
        }
        if failIO { throw CloudSyncFolderAccessError.retryable }
        let url = root.appendingPathComponent(relativePath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw CloudSyncFolderAccessError.other
        }
        writeCount += 1
    }
    func writePublicationFile(
        _ data: Data,
        relativePath: String,
        classifyExisting: @escaping @Sendable (URL) -> CloudSyncPublicationFileDisposition
    ) async throws -> CloudSyncPublicationWriteResult {
        if relativePath.hasPrefix("operations/") { operationPublications += 1 }
        if let gate, gatePrefix.map({ relativePath.hasPrefix($0) }) ?? true {
            await gate.wait()
        }
        if failIO { throw CloudSyncFolderAccessError.retryable }
        let url = root.appendingPathComponent(relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            if notDownloadedPaths.contains(relativePath) {
                throw CloudSyncFolderAccessError.notDownloaded
            }
            if transientReadPaths.contains(relativePath) {
                return .deferred
            }
            switch classifyExisting(url) {
            case .exactMatch:
                return .matched
            case .validConflict:
                return .conflict
            case .unavailable:
                return .deferred
            case .corrupt:
                break
            }
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw CloudSyncFolderAccessError.other
        }
        writeCount += 1
        guard !transientReadPaths.contains(relativePath) else { return .deferred }
        switch classifyExisting(url) {
        case .exactMatch:
            return .written
        case .validConflict:
            return .conflict
        case .corrupt, .unavailable:
            return .deferred
        }
    }


    func directoryEntries(relativePath: String) async throws -> [CloudSyncFolderEntry] {
        if failIO { throw CloudSyncFolderAccessError.retryable }
        if relativePath == CloudSyncFolderLayoutForTests.operationsDirectory {
            operationListings += 1
        }
        if relativePath == CloudSyncFolderLayoutForTests.blobsDirectory {
            blobListings += 1
        }
        if let gate, let gatePrefix, relativePath == gatePrefix {
            await gate.wait()
        }
        if let synthetic = syntheticListings[relativePath] {
            return synthetic
        }
        let url = relativePath.isEmpty
            ? root
            : root.appendingPathComponent(relativePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            throw CloudSyncFolderAccessError.notFound
        }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey
                ],
                options: []
            )
        } catch {
            throw CloudSyncFolderAccessError.retryable
        }
        return children.compactMap { child in
            guard let values = try? child.resourceValues(forKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .fileSizeKey
            ]), values.isSymbolicLink != true
            else {
                return nil
            }
            if values.isDirectory == true {
                return CloudSyncFolderEntry(
                    name: child.lastPathComponent,
                    kind: .directory,
                    byteCount: nil,
                    isDownloaded: true
                )
            }
            let childPath = relativePath.isEmpty
                ? child.lastPathComponent
                : "\(relativePath)/\(child.lastPathComponent)"
            return CloudSyncFolderEntry(
                name: child.lastPathComponent,
                kind: .file,
                byteCount: values.fileSize,
                isDownloaded: !notDownloadedPaths.contains(childPath)
            )
        }
        .sorted { $0.name < $1.name }
    }

    func directoryEntries(
        relativePath: String,
        matching kind: CloudSyncFolderEntry.Kind,
        maximumCount: Int
    ) async throws -> CloudSyncFolderDirectoryListing {
        guard maximumCount >= 0 else {
            throw CloudSyncFolderAccessError.other
        }
        let all = try await directoryEntries(relativePath: relativePath)
        let matching = all.filter { $0.kind == kind }
        return CloudSyncFolderDirectoryListing(
            entries: Array(matching.prefix(maximumCount)),
            isComplete: matching.count <= maximumCount
        )
    }


    func requestFileDownload(relativePath: String) async throws {
        downloadRequests.append(relativePath)
    }
}

/// The folder layout constants are internal to DaybreakCore; tests only need
/// the one directory name they assert on.
private enum CloudSyncFolderLayoutForTests {
    static let markerFileName = "daybreak-sync.json"
    static let markerFormat = "daybreak.sync.folder"
    static let markerVersion = 1
    static let operationsDirectory = "operations"
    static let blobsDirectory = "blobs"
}

/// The on-disk marker contract. Decoding a dedicated shape (instead of the
/// internal product type) keeps the assertion independent of `@testable`
/// visibility while still failing when the encoded format drifts.
private struct ExpectedFolderMarker: Decodable {
    let format: String
    let version: Int
}

// MARK: - Helpers

private func allFiles(in directory: URL) -> [URL] {
    guard let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: []
    ) else {
        return []
    }
    var result: [URL] = []
    for case let url as URL in enumerator {
        if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            result.append(url)
        }
    }
    return result.sorted { $0.path < $1.path }
}

private func relativeNames(in directory: URL) -> Set<String> {
    let prefix = directory.standardizedFileURL.path + "/"
    return Set(allFiles(in: directory).compactMap { url -> String? in
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    })
}

private func blobFiles(in root: URL) -> [URL] {
    allFiles(in: root.appendingPathComponent(CloudSyncFolderLayoutForTests.blobsDirectory))
}

private func operationFiles(in root: URL) -> [URL] {
    allFiles(in: root.appendingPathComponent(CloudSyncFolderLayoutForTests.operationsDirectory))
}

private func makeRepository(at directory: URL) throws -> WallpaperRepository {
    try WallpaperRepository(directory: directory)
}

private func makeEngine(
    repository: WallpaperRepository,
    folder: TestCloudFolderStore,
    stateDirectory: URL
) -> CloudSyncEngine {
    CloudSyncEngine(
        repository: repository,
        folder: folder,
        stateDirectory: stateDirectory,
        now: { CloudSyncFixture.fixedNow }
    )
}

private func waitUntil(
    timeout: TimeInterval = 3,
    _ condition: @escaping @MainActor () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return await condition()
}

// MARK: - Engine tests

struct CloudSyncEngineTests {
    private func changing<T: Codable>(_ value: T, fields: [String: Any]) throws -> T {
        let data = try JSONEncoder().encode(value)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, field) in fields { object[key] = field }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test func publishedJournalIsRevalidatedOnceAndRepairsMissingOrCorruptFiles() async throws {
        let root = try CloudSyncFixture.makeDirectory("journal-revalidation")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        _ = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(
            repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state")
        )
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)
        let file = try #require(operationFiles(in: shared).first)
        let original = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        await store.resetCounters()
        #expect(await engine.synchronize(scope: scope).status == .completed)
        #expect(try Data(contentsOf: file) == original)
        #expect(await store.operationPublications == 1)
        await store.resetCounters()
        #expect(await engine.synchronize(scope: scope).status == .completed)
        #expect(await store.operationPublications == 0)

        try Data("corrupt".utf8).write(to: file)
        await store.resetCounters()
        #expect(await engine.synchronize(scope: scope).status == .completed)
        #expect(try Data(contentsOf: file) == original)
        #expect(await store.operationPublications == 1)

        // A stale directory listing can omit an existing, valid local file.
        // A coordinated exact match is sufficient even if the listing stays stale.
        let directory = "operations/" + file.deletingLastPathComponent().lastPathComponent
        let listing = try await store.directoryEntries(relativePath: directory)
        await store.setSyntheticListing(listing.filter { $0.name != file.lastPathComponent }, at: directory)
        await store.resetCounters()
        let verified = await engine.synchronize(scope: scope)
        #expect(verified.status == .completed)
        #expect(verified.uploadedOperationCount == 0)
        #expect(await store.operationListings == 1)
        #expect(await store.operationPublications == 1)
    }

    @Test func legacyCheckpointIgnoresFetchRefreshButPublishesRealEdits() async throws {
        let root = try CloudSyncFixture.makeDirectory("legacy-content-digest")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let stateDirectory = root.appendingPathComponent("state")
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: stateDirectory)
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)

        let checkpoint = stateDirectory.appendingPathComponent("daybreak-sync-state.json")
        var state = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: checkpoint)) as? [String: Any]
        )
        var digests = try #require(state["publishedRecordDigests"] as? [String: String])
        for key in digests.keys {
            if key.hasPrefix("m:") {
                digests[key] = try #require(CloudSyncContentHashing.digest(of: .metadata(seed.metadata)))
            } else if key.hasPrefix("w:") {
                digests[key] = try #require(CloudSyncContentHashing.digest(of: .wallpaper(seed.wallpaper)))
            } else if key.hasPrefix("s:") {
                digests[key] = try #require(CloudSyncContentHashing.digest(of: .story(seed.story)))
            }
        }
        state["publishedRecordDigests"] = digests
        try JSONSerialization.data(withJSONObject: state).write(to: checkpoint)

        let later = CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        let metadata: WallpaperMetadataRecord = try changing(seed.metadata, fields: ["fetchedAt": later])
        let wallpaper: WallpaperRecord = try changing(seed.wallpaper, fields: ["fetchedAt": later])
        let story: DailyStoryRecord = try changing(seed.story, fields: ["fetchedAt": later])
        _ = try await repository.upsertMetadata([metadata])
        _ = try await repository.upsertWallpapers([wallpaper])
        _ = try await repository.upsertStories([story])
        let before = await repository.syncLocalOperations().count
        let restarted = makeEngine(repository: repository, folder: store, stateDirectory: stateDirectory)
        #expect(await restarted.synchronize(scope: scope).status == .completed)
        #expect(await repository.syncLocalOperations().count == before)

        let edited: WallpaperMetadataRecord = try changing(metadata, fields: [
            "fetchedAt": later + 100, "title": "A real edit"
        ])
        _ = try await repository.upsertMetadata([edited])
        #expect(await restarted.synchronize(scope: scope).status == .completed)
        let operations = await repository.syncLocalOperations()
        #expect(operations.count == before + 1)
        #expect(operations.contains {
            if case .metadata(let value) = $0.payload { return value == edited }
            return false
        })
    }

    @Test(arguments: [0.0, 100.0])
    func oversizedLocalStoryDoesNotLoseCompetingMetadataOrOtherChanges(remoteOffset: TimeInterval) async throws {
        let root = try CloudSyncFixture.makeDirectory("oversized-story-conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        let local = try makeRepository(at: root.appendingPathComponent("local"))
        let seed = try await SyncSeeder.populate(local)
        let localStore = TestCloudFolderStore(root: shared)
        await localStore.setState(.active(displayName: "Shared"))
        let localEngine = makeEngine(
            repository: local, folder: localStore, stateDirectory: root.appendingPathComponent("local-state")
        )
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await localEngine.synchronize(scope: scope).status == .completed)

        let remote = try makeRepository(at: root.appendingPathComponent("remote"))
        let remoteStore = TestCloudFolderStore(root: shared)
        await remoteStore.setState(.active(displayName: "Shared"))
        let remoteEngine = makeEngine(
            repository: remote, folder: remoteStore, stateDirectory: root.appendingPathComponent("remote-state")
        )
        #expect(await remoteEngine.synchronize(scope: scope).status == .completed)
        let base = CloudSyncFixture.fetchedAt.timeIntervalSinceReferenceDate
        let remoteMetadata: WallpaperMetadataRecord = try changing(seed.metadata, fields: [
            "title": "Remote edit", "fetchedAt": base + 200 + remoteOffset
        ])
        _ = try await remote.upsertMetadata([remoteMetadata])
        #expect(await remoteEngine.synchronize(scope: scope).status == .completed)

        let localMetadata: WallpaperMetadataRecord = try changing(seed.metadata, fields: [
            "title": "Local edit", "fetchedAt": base + 200
        ])
        let localWallpaper: WallpaperRecord = try changing(seed.wallpaper, fields: [
            "canonicalTitle": "Local wallpaper edit", "fetchedAt": base + 200
        ])
        let oversized: DailyStoryRecord = try changing(seed.story, fields: [
            "body": String(repeating: "x", count: SyncProtocolValidation.maxBodyBytes + 1),
            "contentHash": "oversized-story", "fetchedAt": base + 200
        ])
        _ = try await local.upsertMetadata([localMetadata])
        _ = try await local.upsertWallpapers([localWallpaper])
        _ = try await local.upsertStories([oversized])

        let result = await localEngine.synchronize(scope: scope)
        #expect(result.status == .completed)
        #expect(result.issue == .rejectedRecords)
        #expect(result.rejectedRecordCount == 1)
        let journal = await local.syncLocalOperations()
        #expect(journal.contains { if case .metadata(let value) = $0.payload { value == localMetadata } else { false } })
        #expect(journal.contains { if case .wallpaper(let value) = $0.payload { value == localWallpaper } else { false } })
        #expect(!journal.contains { if case .story(let value) = $0.payload { value == oversized } else { false } })
        #expect(await local.snapshot().stories.contains(oversized))
        #expect(await local.pendingSyncOperations().isEmpty)
        #expect(result.uploadedOperationCount >= 2)

        let repeatResult = await localEngine.synchronize(scope: scope)
        #expect(repeatResult.issue == .rejectedRecords)
        #expect(await local.syncLocalOperations().count == journal.count)
        #expect(await remoteEngine.synchronize(scope: scope).status == .completed)
        #expect(await remote.snapshot().wallpapers.contains(localWallpaper))
    }

    @Test func oversizedStoryDoesNotBlockBootstrapOfValidContent() async throws {
        let root = try CloudSyncFixture.makeDirectory("oversized-bootstrap")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let oversized: DailyStoryRecord = try changing(seed.story, fields: [
            "body": String(repeating: "x", count: SyncProtocolValidation.maxBodyBytes + 1),
            "contentHash": "oversized-story",
            "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        _ = try await repository.upsertStories([oversized])
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(
            repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state")
        )
        let result = await engine.synchronize(scope: SyncScope(markets: [], includesOriginals: false))
        #expect(result.status == .completed)
        #expect(result.issue == .rejectedRecords)
        #expect(result.rejectedRecordCount == 1)
        #expect(await repository.snapshot().stories.contains(oversized))
        #expect(await repository.syncLocalOperations().contains {
            if case .metadata(let value) = $0.payload { value == seed.metadata } else { false }
        })
        #expect(await repository.pendingSyncOperations().isEmpty)
    }

    @Test func restoredCheckpointReservesSequencesFromScannedHistory() async throws {
        let root = try CloudSyncFixture.makeDirectory("restored-sequence")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state"))
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)

        let device = try await repository.syncDeviceIdentifier()
        let reserved = await repository.syncNextLocalSequence()
        let restoredOperation = try SyncOperationFactory.metadata(
            seed.metadata, deviceID: device, sequence: reserved,
            knownContext: await repository.syncCausalContext()
        )
        let file = SyncOperationFile(operation: restoredOperation)
        try await store.writeFile(
            file.encoded(), relativePath: "operations/\(device.rawValue)/\(file.fileName)"
        )
        let edited: WallpaperRecord = try changing(seed.wallpaper, fields: [
            "canonicalTitle": "After restore",
            "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        _ = try await repository.upsertWallpapers([edited])
        let result = await engine.synchronize(scope: scope)
        #expect(result.status == .completed)
        let local = try #require(await repository.syncLocalOperations().first {
            if case .wallpaper(let record) = $0.payload { return record == edited }
            return false
        })
        #expect(local.sequence > reserved)
        #expect(await repository.pendingSyncOperations().isEmpty)
        #expect(SyncMergeEngine.merge(await repository.syncLocalOperations() + [restoredOperation])
            .rejectedOperations.isEmpty)
        #expect(await engine.synchronize(scope: scope).status == .completed)
    }

    @Test func restoredCheckpointDoesNotPublishConflictingPendingOperation() async throws {
        let root = try CloudSyncFixture.makeDirectory("restored-pending-conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state"))
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)
        _ = try await repository.setFavorite(CloudSyncFixture.image("pending"), isFavorite: true)
        let pending = try #require(await repository.pendingSyncOperations().first)
        let remote = try SyncOperationFactory.favorite(
            wallpaperID: CloudSyncFixture.image("archived"), isFavorite: true,
            deviceID: pending.deviceID, sequence: pending.sequence, knownContext: SyncVersionVector()
        )
        let remoteFile = SyncOperationFile(operation: remote)
        try await store.writeFile(
            remoteFile.encoded(),
            relativePath: "operations/\(pending.deviceID.rawValue)/\(remoteFile.fileName)"
        )
        let result = await engine.synchronize(scope: scope)
        #expect(result.status == .failed)
        #expect(result.issue == .planningFailure)
        #expect(await repository.pendingSyncOperations() == [pending])
        let pendingFile = SyncOperationFile(operation: pending)
        let path = root.appendingPathComponent("shared/operations/\(pending.deviceID.rawValue)/\(pendingFile.fileName)")
        #expect(!FileManager.default.fileExists(atPath: path.path))
        #expect(await repository.syncPublishedThroughSequence() < pending.sequence)
    }

    @Test func bootstrapDoesNotCheckpointDependenciesDroppedWithOversizedStory() async throws {
        let root = try CloudSyncFixture.makeDirectory("bootstrap-dependencies")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let wallpaper = CloudSyncFixture.wallpaper("story-only")
        let validStory = CloudSyncFixture.story("2026-11-24", imageID: nil)
        let story = CloudSyncFixture.story("2026-11-23", imageID: "story-only")
        let oversized: DailyStoryRecord = try changing(story, fields: [
            "body": String(repeating: "x", count: SyncProtocolValidation.maxBodyBytes + 1),
            "contentHash": "oversized"
        ])
        _ = try await repository.upsertWallpapers([wallpaper])
        _ = try await repository.upsertStories([validStory, oversized])
        _ = try await repository.storeAsset(
            CloudSyncFixture.pngData, kind: .thumbnail, for: wallpaper.wallpaperID, fileExtension: "png"
        )
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state"))
        let scope = SyncScope(markets: [.zhCN], includesOriginals: false)
        let first = await engine.synchronize(scope: scope)
        #expect(first.status == .completed)
        #expect(first.issue == .rejectedRecords)
        let firstJournal = await repository.syncLocalOperations()
        #expect(!firstJournal.contains {
            if case .wallpaper(let value) = $0.payload { return value == wallpaper }
            return false
        })
        #expect(!firstJournal.contains {
            if case .assets(let assets) = $0.payload { return assets.contains { $0.wallpaperID == wallpaper.wallpaperID } }
            return false
        })

        let fixed: DailyStoryRecord = try changing(story, fields: [
            "contentHash": "fixed", "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        _ = try await repository.upsertStories([fixed])
        #expect(await engine.synchronize(scope: scope).status == .completed)
        let journal = await repository.syncLocalOperations()
        #expect(journal.contains {
            if case .wallpaper(let value) = $0.payload { return value == wallpaper }
            return false
        })
        #expect(journal.contains {
            if case .assets(let assets) = $0.payload { return assets.contains { $0.wallpaperID == wallpaper.wallpaperID } }
            return false
        })
        let peer = try makeRepository(at: root.appendingPathComponent("peer"))
        let peerEngine = makeEngine(repository: peer, folder: store, stateDirectory: root.appendingPathComponent("peer-state"))
        #expect(await peerEngine.synchronize(scope: scope).status == .completed)
        #expect(await peer.snapshot().wallpapers.contains(wallpaper))
        #expect(await peer.assetURL(kind: .thumbnail, for: wallpaper.wallpaperID) != nil)
    }

    @Test(arguments: [false, true])
    func rejectedStagedUnionNeverPublishesOnRetry(cancelBeforeValidation: Bool) async throws {
        let root = try CloudSyncFixture.makeDirectory("staged-limit")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state"))
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)
        let context = await repository.syncCausalContext()
        for index in 0..<64 {
            let device = try #require(SyncDeviceID("staged-peer-\(index)"))
            let operation = try SyncOperationFactory.metadata(
                seed.metadata, deviceID: device, sequence: 1, knownContext: context
            )
            let file = SyncOperationFile(operation: operation)
            try await store.writeFile(
                file.encoded(), relativePath: "operations/\(device.rawValue)/\(file.fileName)"
            )
        }
        let local: WallpaperMetadataRecord = try changing(seed.metadata, fields: [
            "title": "Unvalidated local edit",
            "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        _ = try await repository.upsertMetadata([local])
        let before = await repository.syncLocalOperations()
        if cancelBeforeValidation {
            let gate = TestGate()
            await store.setGate(gate, prefix: "operations")
            let task = Task { await engine.synchronize(scope: scope) }
            #expect(await waitUntil { await gate.waiting() > 0 })
            task.cancel()
            await gate.open()
            #expect(await task.value.status == .cancelled)
            await store.setGate(nil)
            #expect(await repository.syncLocalOperations() == before)
            #expect(await repository.pendingSyncOperations().isEmpty)
        }
        for _ in 0..<2 {
            let result = await engine.synchronize(scope: scope)
            #expect(result.status == .failed)
            #expect(result.issue == .planningFailure)
            #expect(await repository.syncLocalOperations() == before)
            #expect(await repository.pendingSyncOperations().isEmpty)
            #expect(await repository.snapshot().metadata.contains(local))
        }
    }

    @Test func previouslyPendingOverLimitOperationIsNotPublished() async throws {
        let root = try CloudSyncFixture.makeDirectory("pending-limit")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(repository: repository, folder: store, stateDirectory: root.appendingPathComponent("state"))
        let scope = SyncScope(markets: [], includesOriginals: false)
        #expect(await engine.synchronize(scope: scope).status == .completed)
        let context = await repository.syncCausalContext()
        for index in 0..<64 {
            let device = try #require(SyncDeviceID("pending-peer-\(index)"))
            let operation = try SyncOperationFactory.metadata(
                seed.metadata, deviceID: device, sequence: 1, knownContext: context
            )
            let file = SyncOperationFile(operation: operation)
            try await store.writeFile(
                file.encoded(), relativePath: "operations/\(device.rawValue)/\(file.fileName)"
            )
        }
        let edited: WallpaperMetadataRecord = try changing(seed.metadata, fields: [
            "title": "Previously staged",
            "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        let staged = try await repository.stageLocalSyncOperations(
            [.metadata(edited)], minimumSequence: await repository.syncNextLocalSequence()
        )
        try await repository.commitStagedLocalSyncOperations(staged)
        let pending = try #require(staged.operations.first)
        let cursor = await repository.syncPublishedThroughSequence()
        for _ in 0..<2 {
            let result = await engine.synchronize(scope: scope)
            #expect(result.status == .failed)
            #expect(result.issue == .planningFailure)
            #expect(await repository.pendingSyncOperations() == [pending])
            #expect(await repository.syncPublishedThroughSequence() == cursor)
        }
        let file = SyncOperationFile(operation: pending)
        let path = root.appendingPathComponent("shared/operations/\(pending.deviceID.rawValue)/\(file.fileName)")
        #expect(!FileManager.default.fileExists(atPath: path.path))
    }

    @Test func importedContentRefreshIsNotRepublished() async throws {
        let root = try CloudSyncFixture.makeDirectory("import-refresh")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        let source = try makeRepository(at: root.appendingPathComponent("source"))
        let seed = try await SyncSeeder.populate(source)
        let sourceStore = TestCloudFolderStore(root: shared)
        await sourceStore.setState(.active(displayName: "Shared"))
        let scope = SyncScope(markets: [], includesOriginals: false)
        let sourceEngine = makeEngine(
            repository: source, folder: sourceStore, stateDirectory: root.appendingPathComponent("source-state")
        )
        #expect(await sourceEngine.synchronize(scope: scope).status == .completed)

        let receiver = try makeRepository(at: root.appendingPathComponent("receiver"))
        let receiverStore = TestCloudFolderStore(root: shared)
        await receiverStore.setState(.active(displayName: "Shared"))
        let receiverEngine = makeEngine(
            repository: receiver, folder: receiverStore, stateDirectory: root.appendingPathComponent("receiver-state")
        )
        #expect(await receiverEngine.synchronize(scope: scope).status == .completed)
        let count = await receiver.syncLocalOperations().count
        let refreshed: DailyStoryRecord = try changing(seed.story, fields: [
            "fetchedAt": CloudSyncFixture.fetchedAt.addingTimeInterval(100).timeIntervalSinceReferenceDate
        ])
        _ = try await receiver.upsertStories([refreshed])
        #expect(await receiverEngine.synchronize(scope: scope).status == .completed)
        #expect(await receiver.syncLocalOperations().count == count)
    }

    @Test func bootstrapRoundTripRestoresPeerContentAndThumbnail() async throws {
        let root = try CloudSyncFixture.makeDirectory("roundtrip")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let aDirectory = try CloudSyncFixture.makeDirectory("roundtrip-a")
        let a = try makeRepository(at: aDirectory)
        let seed = try await SyncSeeder.populate(a)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        let scope = SyncScope(markets: [], includesOriginals: false)

        let resultA = await engineA.synchronize(scope: scope)
        #expect(resultA.status == .completed)
        #expect(resultA.issue == .none)
        #expect(!operationFiles(in: shared).isEmpty)
        #expect(blobFiles(in: shared).count == 1)

        let bDirectory = try CloudSyncFixture.makeDirectory("roundtrip-b")
        let b = try makeRepository(at: bDirectory)
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let resultB = await engineB.synchronize(scope: scope)
        #expect(resultB.status == .completed)
        #expect(resultB.importedRecordCount > 0)
        #expect(resultB.didChangeLocalData)
        #expect(resultB.storedAssetCount == 1)

        let snapshotB = await b.snapshot()
        #expect(snapshotB.favoriteWallpaperIDs.contains(seed.wallpaperID))
        #expect(snapshotB.pinnedOccurrences.contains(seed.pin))
        #expect(snapshotB.occurrences.contains(seed.occurrence))
        #expect(snapshotB.metadata.contains(seed.metadata))
        #expect(snapshotB.stories.contains { $0.id == seed.story.id })
        #expect(snapshotB.wallpapers.contains { $0.id == seed.wallpaperID })

        let thumbnailURL = await b.assetURL(kind: .thumbnail, for: seed.wallpaperID)
        let unwrappedThumbnailURL = try #require(thumbnailURL)
        let thumbnailData = try Data(contentsOf: unwrappedThumbnailURL)
        #expect(thumbnailData == CloudSyncFixture.pngData)

        // Imported records must not be re-authored as local operations.
        let journalAfterImport = await b.syncLocalOperations().count
        let secondB = await engineB.synchronize(scope: scope)
        #expect(secondB.status == .completed)
        #expect(secondB.uploadedOperationCount == 0)
        #expect(secondB.importedRecordCount == 0)
        #expect(await b.syncLocalOperations().count == journalAfterImport)
    }

    @Test func repeatedPassIsIdempotent() async throws {
        let root = try CloudSyncFixture.makeDirectory("idempotent")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("idempotent-a"))
        _ = try await SyncSeeder.populate(a)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(
            repository: a,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )
        let scope = SyncScope(markets: [], includesOriginals: false)

        let first = await engine.synchronize(scope: scope)
        #expect(first.status == .completed)
        let firstNames = relativeNames(in: shared)
        let journalAfterFirst = await a.syncLocalOperations().count

        let second = await engine.synchronize(scope: scope)
        #expect(second.status == .completed)
        #expect(second.uploadedOperationCount == 0)
        #expect(second.uploadedAssetCount == 0)
        #expect(relativeNames(in: shared) == firstNames)
        #expect(await a.syncLocalOperations().count == journalAfterFirst)
    }

    @Test func favoriteRemovalConvergesAndNeverDeletesRemoteFiles() async throws {
        let root = try CloudSyncFixture.makeDirectory("favorite-removal")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("favorite-a"))
        let seed = try await SyncSeeder.populate(a)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("favorite-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )
        #expect(await engineB.synchronize(scope: scope).status == .completed)
        #expect(await b.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))

        let namesBeforeRemoval = relativeNames(in: shared)
        _ = try await b.setFavorite(seed.wallpaperID, isFavorite: false)
        #expect(await engineB.synchronize(scope: scope).status == .completed)
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        #expect(await a.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID) == false)
        let namesAfterRemoval = relativeNames(in: shared)
        #expect(namesBeforeRemoval.isSubset(of: namesAfterRemoval))
        #expect(namesAfterRemoval.count > namesBeforeRemoval.count)
    }

    @Test func missingBlobKeepsPendingUntilItAppears() async throws {
        let root = try CloudSyncFixture.makeDirectory("missing-blob")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("missing-a"))
        let seed = try await SyncSeeder.populate(a)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        let blobs = blobFiles(in: shared)
        #expect(blobs.count == 1)
        let blobURL = try #require(blobs.first)
        let blobData = try Data(contentsOf: blobURL)
        try FileManager.default.removeItem(at: blobURL)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("missing-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let pending = await engineB.synchronize(scope: scope)
        #expect(pending.status == .pending)
        #expect(pending.storedAssetCount == 0)
        #expect(pending.pendingAssetCount == 1)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) == nil)

        try blobData.write(to: blobURL, options: .atomic)
        let recovered = await engineB.synchronize(scope: scope)
        #expect(recovered.status == .completed)
        #expect(recovered.storedAssetCount == 1)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) != nil)
    }

    @Test func corruptBlobIsRetriedAfterReplacement() async throws {
        let root = try CloudSyncFixture.makeDirectory("corrupt-blob")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("corrupt-a"))
        let seed = try await SyncSeeder.populate(a)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        let blobURL = try #require(blobFiles(in: shared).first)
        let validBlob = try Data(contentsOf: blobURL)
        try Data(repeating: 0, count: validBlob.count).write(to: blobURL, options: .atomic)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("corrupt-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let pending = await engineB.synchronize(scope: scope)
        #expect(pending.status == .pending)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) == nil)

        try validBlob.write(to: blobURL, options: .atomic)
        let recovered = await engineB.synchronize(scope: scope)
        #expect(recovered.status == .completed)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) != nil)
    }

    @Test func hostileAndInvalidOperationFilesAreIgnoredWithoutDeletion() async throws {
        let root = try CloudSyncFixture.makeDirectory("hostile")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("hostile-a"))
        _ = try await SyncSeeder.populate(a)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        let operations = shared.appendingPathComponent("operations")
        try Data("not json".utf8).write(
            to: operations.appendingPathComponent("loose.json"),
            options: .atomic
        )
        let disguised = operations.appendingPathComponent("evil.device", isDirectory: true)
        try FileManager.default.createDirectory(at: disguised, withIntermediateDirectories: true)
        try Data("{}".utf8).write(
            to: disguised.appendingPathComponent("notes.txt"),
            options: .atomic
        )
        let zeros = String(repeating: "0", count: 64)
        let wrongDevice = operations.appendingPathComponent("bad-device", isDirectory: true)
        try FileManager.default.createDirectory(at: wrongDevice, withIntermediateDirectories: true)
        try Data("{}".utf8).write(
            to: wrongDevice.appendingPathComponent("bad-device.\(zeros).json"),
            options: .atomic
        )
        try Data("{}".utf8).write(
            to: wrongDevice.appendingPathComponent("other-device.\(zeros).json"),
            options: .atomic
        )
        let hostileNames = relativeNames(in: shared)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("hostile-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let result = await engineB.synchronize(scope: scope)
        #expect(result.status == .completed)
        #expect(result.issue == .invalidOperationFiles)
        #expect(result.rejectedFileCount >= 2)
        // No remote deletion or repair: every hostile file is still present.
        #expect(hostileNames.isSubset(of: relativeNames(in: shared)))
    }

    @Test func originalScopeIsOptInAndNeverDeletesPreviouslySyncedBlobs() async throws {
        let root = try CloudSyncFixture.makeDirectory("originals")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("originals-a"))
        let seed = try await SyncSeeder.populate(a, includeOriginal: true)
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )

        let thumbnailsOnly = SyncScope(markets: [], includesOriginals: false)
        #expect(await engineA.synchronize(scope: thumbnailsOnly).status == .completed)
        #expect(blobFiles(in: shared).count == 1)

        let withOriginals = SyncScope(markets: [], includesOriginals: true)
        #expect(await engineA.synchronize(scope: withOriginals).status == .completed)
        #expect(blobFiles(in: shared).count == 2)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("originals-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let bThumbnailsOnly = await engineB.synchronize(scope: thumbnailsOnly)
        #expect(bThumbnailsOnly.status == .completed)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) != nil)
        #expect(await b.assetURL(kind: .original, for: seed.wallpaperID) == nil)

        #expect(await engineB.synchronize(scope: withOriginals).status == .completed)
        #expect(await b.assetURL(kind: .original, for: seed.wallpaperID) != nil)

        // Turning originals back off must not delete blobs already shared.
        #expect(await engineA.synchronize(scope: thumbnailsOnly).status == .completed)
        #expect(blobFiles(in: shared).count == 2)
        #expect(await a.assetURL(kind: .original, for: seed.wallpaperID) != nil)
    }

    @Test func marketScopeFiltersContentUntilOptedIn() async throws {
        let root = try CloudSyncFixture.makeDirectory("markets")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("markets-a"))
        let zhSeed = try await SyncSeeder.populate(a, market: .zhCN, imageID: "image-zh")
        let enSeed = try await SyncSeeder.populate(
            a,
            market: .enUS,
            imageID: "image-en",
            iso8601: "2026-11-24"
        )
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )

        let zhOnly = SyncScope(markets: [.zhCN], includesOriginals: false)
        #expect(await engineA.synchronize(scope: zhOnly).status == .completed)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("markets-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )
        #expect(await engineB.synchronize(scope: zhOnly).status == .completed)
        let restricted = await b.snapshot()
        #expect(restricted.occurrences.contains { $0.wallpaperID == zhSeed.wallpaperID })
        #expect(restricted.occurrences.contains { $0.wallpaperID == enSeed.wallpaperID } == false)
        #expect(restricted.metadata.contains { $0.wallpaperID == enSeed.wallpaperID } == false)

        let allMarkets = SyncScope(markets: [], includesOriginals: false)
        #expect(await engineA.synchronize(scope: allMarkets).status == .completed)
        #expect(await engineB.synchronize(scope: allMarkets).status == .completed)
        let merged = await b.snapshot()
        #expect(merged.occurrences.contains { $0.wallpaperID == enSeed.wallpaperID })
        #expect(merged.metadata.contains { $0.wallpaperID == enSeed.wallpaperID })
    }

    @Test func restartAndFolderReselectDoNotDuplicateOperations() async throws {
        let root = try CloudSyncFixture.makeDirectory("restart")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("restart-a"))
        let seed = try await SyncSeeder.populate(a)
        let stateDirectory = root.appendingPathComponent("state-a")
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let firstEngine = makeEngine(
            repository: a,
            folder: store,
            stateDirectory: stateDirectory
        )
        #expect(await firstEngine.synchronize(scope: scope).status == .completed)
        let namesAfterFirst = relativeNames(in: shared)

        let restarted = makeEngine(
            repository: a,
            folder: store,
            stateDirectory: stateDirectory
        )
        #expect(await restarted.synchronize(scope: scope).status == .completed)
        #expect(relativeNames(in: shared) == namesAfterFirst)

        let newFavorite = CloudSyncFixture.image("image-new")
        let addedFavorite = try await a.setFavorite(newFavorite, isFavorite: true)
        #expect(addedFavorite)
        #expect(await restarted.synchronize(scope: scope).status == .completed)
        #expect(relativeNames(in: shared).count == namesAfterFirst.count + 1)

        // A second, empty folder replays the immutable journal instead of
        // creating a second bootstrap of the same content.
        let secondFolder = root.appendingPathComponent("shared-2", isDirectory: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        let secondStore = TestCloudFolderStore(root: secondFolder)
        await secondStore.setState(.active(displayName: "Shared2"))
        let reselected = makeEngine(
            repository: a,
            folder: secondStore,
            stateDirectory: stateDirectory
        )
        #expect(await reselected.synchronize(scope: scope).status == .completed)
        let journal = await a.syncLocalOperations()
        #expect(relativeNames(in: secondFolder).count >= journal.count)
        // The old folder is untouched by the reselect.
        #expect(namesAfterFirst.isSubset(of: relativeNames(in: shared)))
        #expect(await a.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))
    }

    @Test func nonImageBlobIsRejectedPermanently() async throws {
        let root = try CloudSyncFixture.makeDirectory("non-image")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("non-image-a"))
        let seed = try await SyncSeeder.populate(
            a,
            thumbnailData: Data([0x00, 0x01, 0x02, 0x03, 0x04, 0x05])
        )
        let storeA = TestCloudFolderStore(root: shared)
        await storeA.setState(.active(displayName: "Shared"))
        let engineA = makeEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a")
        )
        #expect(await engineA.synchronize(scope: scope).status == .completed)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("non-image-b"))
        let storeB = TestCloudFolderStore(root: shared)
        await storeB.setState(.active(displayName: "Shared"))
        let engineB = makeEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b")
        )

        let rejected = await engineB.synchronize(scope: scope)
        #expect(rejected.status == .completed)
        #expect(rejected.issue == .rejectedAssets)
        #expect(rejected.rejectedAssetCount == 1)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) == nil)

        let retried = await engineB.synchronize(scope: scope)
        #expect(retried.status == .completed)
        #expect(retried.rejectedAssetCount == 1)
        #expect(await b.assetURL(kind: .thumbnail, for: seed.wallpaperID) == nil)
    }

    @Test func revokeAndUnavailableStatesKeepLocalData() async throws {
        let root = try CloudSyncFixture.makeDirectory("revoked")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("revoked-a"))
        let seed = try await SyncSeeder.populate(a)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.revoked(.bookmarkCorrupted))
        let engine = makeEngine(
            repository: a,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let unauthorized = await engine.synchronize(scope: scope)
        #expect(unauthorized.status == .unauthorized)
        #expect(await a.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))

        await store.setState(.revoked(.targetMissing))
        let unavailable = await engine.synchronize(scope: scope)
        #expect(unavailable.status == .unavailable)
        #expect(await a.snapshot().occurrences.contains(seed.occurrence))

        await store.setState(.active(displayName: "Shared"))
        await store.setFailIO(true)
        let offline = await engine.synchronize(scope: scope)
        #expect(offline.status == .pending)

        await store.setFailIO(false)
        let recovered = await engine.synchronize(scope: scope)
        #expect(recovered.status == .completed)
        #expect(await a.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))
    }

    @Test func concurrentSynchronizeCallsAreSingleFlight() async throws {
        let root = try CloudSyncFixture.makeDirectory("singleflight")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("singleflight-a"))
        _ = try await SyncSeeder.populate(a)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let engine = makeEngine(
            repository: a,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let gate = TestGate()
        await store.setGate(gate)
        let first = Task { await engine.synchronize(scope: scope) }
        let waiting = await waitUntil { await gate.waiting() > 0 }
        #expect(waiting)
        let second = await engine.synchronize(scope: scope)
        #expect(second.status == .pending)
        #expect(second.issue == .passInProgress)
        await gate.open()
        let firstResult = await first.value
        #expect(firstResult.status == .completed)
        await store.setGate(nil)
    }
}

// MARK: - Publication and scan safety

struct CloudSyncPublicationSafetyTests {
    private let scope = SyncScope(markets: [], includesOriginals: false)

    private func activeFolder(at root: URL) async -> TestCloudFolderStore {
        let folder = TestCloudFolderStore(root: root)
        await folder.setState(.active(displayName: "Shared"))
        return folder
    }

    private func pendingFavorite(
        in repository: WallpaperRepository,
        imageID: String = "publication-favorite"
    ) async throws -> SyncOperation {
        _ = try await repository.setFavorite(
            CloudSyncFixture.image(imageID),
            isFavorite: true
        )
        _ = try await repository.bootstrapSyncJournal()
        return try #require(await repository.pendingSyncOperations().first)
    }

    private func operationPath(_ operation: SyncOperation) -> String {
        "operations/\(operation.deviceID.rawValue)/"
            + SyncOperationFile(operation: operation).fileName
    }

    private func write(_ data: Data, at root: URL, relativePath: String) throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    private func syntheticFiles(
        _ count: Int,
        prefix: String
    ) -> [CloudSyncFolderEntry] {
        (0..<count).map { index in
            CloudSyncFolderEntry(
                name: "\(prefix)-\(index).json",
                kind: .file,
                byteCount: 1
            )
        }
    }

    @Test func cachedRemoteOperationStillChecksCurrentBytesAndAvailability() async throws {
        let root = try CloudSyncFixture.makeDirectory("cached-remote-operation")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let source = try makeRepository(at: root.appendingPathComponent("source"))
        let operation = try await pendingFavorite(in: source)
        let path = operationPath(operation)
        let original = try SyncOperationFile(operation: operation).encoded()
        try write(original, at: shared, relativePath: path)

        let repository = try makeRepository(at: root.appendingPathComponent("reader"))
        let store = await activeFolder(at: shared)
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )
        #expect(await engine.synchronize(scope: scope).status == .completed)
        await store.resetCounters()
        #expect(await engine.synchronize(scope: scope).status == .completed)
        #expect(await store.operationReads > 0)

        await store.setNotDownloadedPaths([path])
        let delayed = await engine.synchronize(scope: scope)
        #expect(delayed.status == .pending)
        #expect(delayed.issue == .pendingDownloads)
        #expect(await store.downloadRequests.contains(path))
        await store.setNotDownloadedPaths([])

        let corrupt = Data(repeating: 0x20, count: original.count)
        try write(corrupt, at: shared, relativePath: path)
        let invalid = await engine.synchronize(scope: scope)
        #expect(invalid.issue == .invalidOperationFiles)
        #expect(invalid.rejectedFileCount > 0)

        try write(original, at: shared, relativePath: path)
        #expect(await engine.synchronize(scope: scope).status == .completed)
        try FileManager.default.removeItem(at: shared.appendingPathComponent(path))
        #expect(await engine.synchronize(scope: scope).status == .completed)
    }

    @Test func corruptOperationIsAtomicallyRepairedBeforeAcknowledgement() async throws {
        let root = try CloudSyncFixture.makeDirectory("publication-repair")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("publication-repair-repository")
        )
        let operation = try await pendingFavorite(in: repository)
        let path = operationPath(operation)
        try write(Data("{broken".utf8), at: shared, relativePath: path)
        let store = await activeFolder(at: shared)
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )
        let expected = try SyncOperationFile(operation: operation).encoded()

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .completed)
        #expect(result.uploadedOperationCount == 1)
        #expect(try Data(contentsOf: shared.appendingPathComponent(path)) == expected)
        #expect(await repository.pendingSyncOperations().isEmpty)
        #expect(await repository.syncPublishedThroughSequence() == operation.sequence)
        let repeated = await engine.synchronize(scope: scope)
        #expect(repeated.status == .completed)
        #expect(repeated.uploadedOperationCount == 0)
    }

    @Test func pendingDownloadIsPreservedAndNotAcknowledged() async throws {
        let root = try CloudSyncFixture.makeDirectory("publication-pending")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("publication-pending-repository")
        )
        let operation = try await pendingFavorite(in: repository)
        let path = operationPath(operation)
        let original = try SyncOperationFile(operation: operation).encoded()
        try write(original, at: shared, relativePath: path)
        let store = await activeFolder(at: shared)
        await store.setNotDownloadedPaths([path])
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let pending = await engine.synchronize(scope: scope)

        #expect(pending.status == .pending)
        #expect(pending.issue == .pendingDownloads)
        #expect(await store.downloadRequests.contains(path))
        #expect(try Data(contentsOf: shared.appendingPathComponent(path)) == original)
        #expect(await repository.syncPublishedThroughSequence() == 0)
        #expect(await repository.pendingSyncOperations().count == 1)

        await store.setNotDownloadedPaths([])
        let recovered = await engine.synchronize(scope: scope)
        #expect(recovered.status == .completed)
        #expect(await repository.pendingSyncOperations().isEmpty)
    }

    @Test func transientPublicationReadDoesNotOverwriteOrAcknowledge() async throws {
        let root = try CloudSyncFixture.makeDirectory("publication-transient")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("publication-transient-repository")
        )
        let operation = try await pendingFavorite(in: repository)
        let path = operationPath(operation)
        let original = try SyncOperationFile(operation: operation).encoded()
        try write(original, at: shared, relativePath: path)
        let store = await activeFolder(at: shared)
        await store.setTransientReadPaths([path])
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let pending = await engine.synchronize(scope: scope)

        #expect(pending.status == .pending)
        #expect(pending.issue == .journalBacklog)
        #expect(try Data(contentsOf: shared.appendingPathComponent(path)) == original)
        #expect(await repository.syncPublishedThroughSequence() == 0)

        await store.setTransientReadPaths([])
        let recovered = await engine.synchronize(scope: scope)
        #expect(recovered.status == .completed)
        #expect(await repository.syncPublishedThroughSequence() == operation.sequence)
    }

    @Test func validConflictingOperationIsPreservedAndNotAcknowledged() async throws {
        let root = try CloudSyncFixture.makeDirectory("publication-conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("publication-conflict-repository")
        )
        let operation = try await pendingFavorite(in: repository, imageID: "local-favorite")
        let conflicting = try SyncOperationFactory.favorite(
            wallpaperID: CloudSyncFixture.image("conflicting-favorite"),
            isFavorite: true,
            deviceID: operation.deviceID,
            sequence: operation.sequence,
            knownContext: SyncVersionVector()
        )
        let path = operationPath(operation)
        let conflictingBytes = try SyncOperationFile(operation: conflicting).encoded()
        try write(conflictingBytes, at: shared, relativePath: path)
        let store = await activeFolder(at: shared)
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .pending)
        #expect(result.issue == .journalBacklog)
        #expect(try Data(contentsOf: shared.appendingPathComponent(path)) == conflictingBytes)
        #expect(await repository.syncPublishedThroughSequence() == 0)
        #expect(await repository.pendingSyncOperations().count == 1)
    }

    @Test func corruptMarkerIsRepairedButValidIncompatibleMarkerIsPreserved() async throws {
        let root = try CloudSyncFixture.makeDirectory("marker-repair")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("marker-repair-repository")
        )
        let brokenFolder = root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: brokenFolder, withIntermediateDirectories: true)
        let markerPath = CloudSyncFolderLayoutForTests.markerFileName
        try write(Data("{broken".utf8), at: brokenFolder, relativePath: markerPath)
        let brokenStore = await activeFolder(at: brokenFolder)
        let brokenEngine = makeEngine(
            repository: repository,
            folder: brokenStore,
            stateDirectory: root.appendingPathComponent("state-broken")
        )
        #expect(await brokenEngine.synchronize(scope: scope).status == .completed)
        let repairedMarker = try JSONDecoder().decode(
            ExpectedFolderMarker.self,
            from: Data(contentsOf: brokenFolder.appendingPathComponent(markerPath))
        )
        #expect(repairedMarker.version == CloudSyncFolderLayoutForTests.markerVersion)

        let conflictFolder = root.appendingPathComponent("conflict", isDirectory: true)
        try FileManager.default.createDirectory(at: conflictFolder, withIntermediateDirectories: true)
        let conflictBytes = Data(
            #"{"format":"daybreak.sync.folder","version":99}"#.utf8
        )
        try write(conflictBytes, at: conflictFolder, relativePath: markerPath)
        let conflictStore = await activeFolder(at: conflictFolder)
        let conflictEngine = makeEngine(
            repository: repository,
            folder: conflictStore,
            stateDirectory: root.appendingPathComponent("state-conflict")
        )
        let conflict = await conflictEngine.synchronize(scope: scope)
        #expect(conflict.status == .failed)
        #expect(conflict.issue == .incompatibleFolder)
        #expect(try Data(contentsOf: conflictFolder.appendingPathComponent(markerPath)) == conflictBytes)
    }

    @Test func publishingDeviceRepairsCorruptBlob() async throws {
        let root = try CloudSyncFixture.makeDirectory("blob-publication-repair")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("blob-publication-repair-repository")
        )
        _ = try await SyncSeeder.populate(repository)
        let store = await activeFolder(at: shared)
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )
        #expect(await engine.synchronize(scope: scope).status == .completed)
        let blob = try #require(blobFiles(in: shared).first)
        try Data(repeating: 0, count: CloudSyncFixture.pngData.count)
            .write(to: blob, options: .atomic)

        let repaired = await engine.synchronize(scope: scope)

        #expect(repaired.status == .completed)
        #expect(repaired.uploadedAssetCount == 1)
        #expect(try Data(contentsOf: blob) == CloudSyncFixture.pngData)
    }

    @Test func materializationUsesOneBlobDirectoryListingPerPass() async throws {
        let root = try CloudSyncFixture.makeDirectory("blob-listing-once")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let source = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("blob-listing-once-source")
        )
        _ = try await SyncSeeder.populate(source, includeOriginal: true)
        let sourceStore = await activeFolder(at: shared)
        let sourceEngine = makeEngine(
            repository: source,
            folder: sourceStore,
            stateDirectory: root.appendingPathComponent("source-state")
        )
        let allAssets = SyncScope(markets: [], includesOriginals: true)
        #expect(await sourceEngine.synchronize(scope: allAssets).status == .completed)

        let receiver = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("blob-listing-once-receiver")
        )
        let receiverStore = await activeFolder(at: shared)
        let receiverEngine = makeEngine(
            repository: receiver,
            folder: receiverStore,
            stateDirectory: root.appendingPathComponent("receiver-state")
        )
        let imported = await receiverEngine.synchronize(scope: allAssets)

        #expect(imported.status == .completed)
        #expect(imported.storedAssetCount == 2)
        #expect(await receiverStore.blobListings == 1)
    }

    @Test func delayedAssetMaterializationRotatesThroughBoundedWork() async throws {
        let root = try CloudSyncFixture.makeDirectory("fair-materialization")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("fair-materialization-repository")
        )
        let deviceID = try #require(SyncDeviceID("fair-remote"))
        var references: [SyncAssetReference] = []
        for index in 0..<257 {
            let bytes = index == 256
                ? CloudSyncFixture.pngData
                : Data("not-yet-materialized-\(index)".utf8)
            references.append(
                SyncAssetReference(
                    wallpaperID: CloudSyncFixture.image(
                        String(format: "fair-%03d", index)
                    ),
                    kind: .thumbnail,
                    contentSHA256: SyncContentDigest.hashing(bytes),
                    byteCount: bytes.count
                )
            )
        }
        let operationsDirectory = shared
            .appendingPathComponent(CloudSyncFolderLayoutForTests.operationsDirectory)
            .appendingPathComponent(deviceID.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(
            at: operationsDirectory,
            withIntermediateDirectories: true
        )
        var context = SyncVersionVector()
        for offset in stride(from: 0, to: references.count, by: SyncWireProtocol.maxAssetReferencesPerOperation) {
            let end = min(offset + SyncWireProtocol.maxAssetReferencesPerOperation, references.count)
            let operation = try SyncOperationFactory.assets(
                Array(references[offset..<end]),
                deviceID: deviceID,
                sequence: UInt64(offset / SyncWireProtocol.maxAssetReferencesPerOperation + 1),
                knownContext: context
            )
            context = operation.context
            let file = SyncOperationFile(operation: operation)
            try file.encoded().write(
                to: operationsDirectory.appendingPathComponent(file.fileName),
                options: .atomic
            )
        }
        let store = await activeFolder(at: shared)
        let stateDirectory = root.appendingPathComponent("state")
        let firstEngine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: stateDirectory
        )

        let first = await firstEngine.synchronize(scope: scope)

        #expect(first.status == .pending)
        #expect(first.pendingAssetCount == 256)
        let lastReference = try #require(references.last)
        let blobURL = shared
            .appendingPathComponent(CloudSyncFolderLayoutForTests.blobsDirectory)
            .appendingPathComponent(
                SyncAssetBlobNaming.fileName(for: lastReference.contentSHA256)
            )
        try FileManager.default.createDirectory(
            at: blobURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try CloudSyncFixture.pngData.write(to: blobURL, options: .atomic)
        await store.resetCounters()

        let restartedEngine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: stateDirectory
        )
        let second = await restartedEngine.synchronize(scope: scope)

        #expect(second.status == .pending)
        #expect(second.storedAssetCount == 1)
        #expect(second.pendingAssetCount == 255)
        #expect(await store.blobListings == 1)
        #expect(await repository.assetURL(kind: .thumbnail, for: lastReference.wallpaperID) != nil)
    }

    @Test func deviceDirectoryLimitFailsClosedAndPreservesLocalFavorites() async throws {
        let root = try CloudSyncFixture.makeDirectory("capacity-devices")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("capacity-devices-repository")
        )
        let localID = CloudSyncFixture.image("capacity-local")
        _ = try await repository.setFavorite(localID, isFavorite: true)
        let store = await activeFolder(at: shared)
        let devices = (0..<129).map { index in
            CloudSyncFolderEntry(
                name: "device-\(index)",
                kind: .directory,
                byteCount: nil
            )
        }
        await store.setSyntheticListing(
            devices,
            at: CloudSyncFolderLayoutForTests.operationsDirectory
        )
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .failed)
        #expect(result.issue == .tooManyDevices)
        #expect(await repository.snapshot().favoriteWallpaperIDs == Set([localID]))
        #expect(await engine.lastFailureDetail?.contains("device-directory-limit=128") == true)
    }

    @Test func perDeviceOperationFileLimitFailsBeforeImport() async throws {
        let root = try CloudSyncFixture.makeDirectory("capacity-per-device")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("capacity-per-device-repository")
        )
        let localID = CloudSyncFixture.image("capacity-local")
        let remoteID = CloudSyncFixture.image("capacity-remote")
        _ = try await repository.setFavorite(localID, isFavorite: true)
        let remoteDevice = try #require(SyncDeviceID("remote-per-device"))
        let remoteOperation = try SyncOperationFactory.favorite(
            wallpaperID: remoteID,
            isFavorite: true,
            deviceID: remoteDevice,
            sequence: 1,
            knownContext: SyncVersionVector()
        )
        let remoteFile = SyncOperationFile(operation: remoteOperation)
        let remoteData = try remoteFile.encoded()
        try write(
            remoteData,
            at: shared,
            relativePath: "operations/\(remoteDevice.rawValue)/\(remoteFile.fileName)"
        )
        let store = await activeFolder(at: shared)
        await store.setSyntheticListing(
            [
                CloudSyncFolderEntry(
                    name: remoteDevice.rawValue,
                    kind: .directory,
                    byteCount: nil
                )
            ],
            at: CloudSyncFolderLayoutForTests.operationsDirectory
        )
        await store.setSyntheticListing(
            [
                CloudSyncFolderEntry(
                    name: remoteFile.fileName,
                    kind: .file,
                    byteCount: remoteData.count
                )
            ] + syntheticFiles(20_000, prefix: "per-device-fill"),
            at: "operations/\(remoteDevice.rawValue)"
        )
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .failed)
        #expect(result.issue == .tooManyOperationFiles)
        #expect(await repository.snapshot().favoriteWallpaperIDs == Set([localID]))
        #expect(await repository.snapshot().favoriteWallpaperIDs.contains(remoteID) == false)
        #expect(await engine.lastFailureDetail?.contains("per-device-operation-file-limit=20000") == true)
    }

    @Test func totalOperationFileLimitFailsClosed() async throws {
        let root = try CloudSyncFixture.makeDirectory("capacity-total")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("capacity-total-repository")
        )
        let localID = CloudSyncFixture.image("capacity-total-local")
        _ = try await repository.setFavorite(localID, isFavorite: true)
        let store = await activeFolder(at: shared)
        let deviceEntries = (0..<3).map { index in
            CloudSyncFolderEntry(
                name: "total-\(index)",
                kind: .directory,
                byteCount: nil
            )
        }
        await store.setSyntheticListing(
            deviceEntries,
            at: CloudSyncFolderLayoutForTests.operationsDirectory
        )
        for index in 0..<3 {
            await store.setSyntheticListing(
                syntheticFiles(20_000, prefix: "total-\(index)-fill"),
                at: "operations/total-\(index)"
            )
        }
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .failed)
        #expect(result.issue == .tooManyOperationFiles)
        #expect(await repository.snapshot().favoriteWallpaperIDs == Set([localID]))
        #expect(await engine.lastFailureDetail?.contains("total-operation-file-limit=50000") == true)
    }

    @Test func versionVectorAndAssetReferenceProtocolLimitsFailClosed() async throws {
        let root = try CloudSyncFixture.makeDirectory("capacity-protocol")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("capacity-protocol-repository")
        )
        let store = await activeFolder(at: shared)
        let device = try #require(SyncDeviceID("protocol-limit-device"))
        let operation = try SyncOperationFactory.favorite(
            wallpaperID: CloudSyncFixture.image("protocol-limit"),
            isFavorite: true,
            deviceID: device,
            sequence: 1,
            knownContext: SyncVersionVector()
        )
        let file = SyncOperationFile(operation: operation)
        var envelope = try #require(
            JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any]
        )
        var encodedOperation = try #require(envelope["operation"] as? [String: Any])
        var context = try #require(encodedOperation["context"] as? [String: Any])
        context["counters"] = (0..<129).map { index in
            ["device": "vector-\(index)", "counter": 1] as [String: Any]
        }
        encodedOperation["context"] = context
        envelope["operation"] = encodedOperation
        let tooManyVectorDevices = try JSONSerialization.data(
            withJSONObject: envelope,
            options: [.sortedKeys]
        )
        try write(
            tooManyVectorDevices,
            at: shared,
            relativePath: "operations/\(device.rawValue)/\(file.fileName)"
        )
        let vectorEngine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("vector-state")
        )
        let vectorResult = await vectorEngine.synchronize(scope: scope)
        #expect(vectorResult.status == .failed)
        #expect(vectorResult.issue == .tooManyDevices)
        #expect(await repository.snapshot().favoriteWallpaperIDs.isEmpty)
        try FileManager.default.removeItem(
            at: shared.appendingPathComponent(
                "operations/\(device.rawValue)/\(file.fileName)"
            )
        )


        let assetDevice = try #require(SyncDeviceID("asset-limit-device"))
        let assetBytes = CloudSyncFixture.pngData
        let reference = SyncAssetReference(
            wallpaperID: CloudSyncFixture.image("asset-limit"),
            kind: .thumbnail,
            contentSHA256: SyncContentDigest.hashing(assetBytes),
            byteCount: assetBytes.count
        )
        let assetOperation = try SyncOperationFactory.assets(
            [reference],
            deviceID: assetDevice,
            sequence: 1,
            knownContext: SyncVersionVector()
        )
        let assetFile = SyncOperationFile(operation: assetOperation)
        var assetEnvelope = try #require(
            JSONSerialization.jsonObject(with: assetFile.encoded()) as? [String: Any]
        )
        var encodedAssetOperation = try #require(assetEnvelope["operation"] as? [String: Any])
        var payload = try #require(encodedAssetOperation["payload"] as? [String: Any])
        let oneReference = try #require(payload["assets"] as? [[String: Any]])
        payload["assets"] = Array(repeating: oneReference[0], count: 33)
        encodedAssetOperation["payload"] = payload
        assetEnvelope["operation"] = encodedAssetOperation
        let tooManyReferences = try JSONSerialization.data(
            withJSONObject: assetEnvelope,
            options: [.sortedKeys]
        )
        try write(
            tooManyReferences,
            at: shared,
            relativePath: "operations/\(assetDevice.rawValue)/\(assetFile.fileName)"
        )
        let assetEngine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("asset-state")
        )
        let assetResult = await assetEngine.synchronize(scope: scope)
        #expect(assetResult.status == .failed)
        #expect(assetResult.issue == .invalidOperationFiles)
        #expect(await repository.snapshot().favoriteWallpaperIDs.isEmpty)
        #expect(
            await assetEngine.lastFailureDetail?
                .contains("maxAssetReferencesPerOperation=32") == true
        )
    }

    @Test func concurrentVersionLimitFailsBeforeApplyingAnyRemoteFavorites() async throws {
        let root = try CloudSyncFixture.makeDirectory("capacity-concurrent")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("capacity-concurrent-repository")
        )
        let wallpaperID = CloudSyncFixture.image("concurrent-capacity")
        for index in 0..<65 {
            let device = try #require(SyncDeviceID("concurrent-\(index)"))
            let operation = try SyncOperationFactory.favorite(
                wallpaperID: wallpaperID,
                isFavorite: true,
                deviceID: device,
                sequence: 1,
                knownContext: SyncVersionVector()
            )
            let file = SyncOperationFile(operation: operation)
            try write(
                file.encoded(),
                at: shared,
                relativePath: "operations/\(device.rawValue)/\(file.fileName)"
            )
        }
        let store = await activeFolder(at: shared)
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state")
        )

        let result = await engine.synchronize(scope: scope)

        #expect(result.status == .failed)
        #expect(result.issue == .planningFailure)
        #expect(await repository.snapshot().favoriteWallpaperIDs.isEmpty)
        #expect(
            await engine.lastFailureDetail?
                .contains("maxConcurrentVersionsPerKey=64") == true
        )
    }
    @Test func oldSyncCheckpointWithoutMaterializationCursorStillLoads() async throws {
        let root = try CloudSyncFixture.makeDirectory("legacy-sync-checkpoint")
        defer { try? FileManager.default.removeItem(at: root) }
        let stateDirectory = root.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stateDirectory,
            withIntermediateDirectories: true
        )
        let legacyState = Data(
            """
            {
              "schemaVersion": 1,
              "enabled": true,
              "syncOriginals": true,
              "syncMarket": false,
              "folderName": "LegacyShared",
              "assetDigestCache": {},
              "publishedRecordDigests": {},
              "publishedAssetDigests": {},
              "rejectedAssetKeys": []
            }
            """.utf8
        )
        try legacyState.write(
            to: stateDirectory.appendingPathComponent("daybreak-sync-state.json"),
            options: .atomic
        )
        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("legacy-sync-checkpoint-repository")
        )
        let store = await activeFolder(
            at: root.appendingPathComponent("shared", isDirectory: true)
        )
        let engine = makeEngine(
            repository: repository,
            folder: store,
            stateDirectory: stateDirectory
        )

        let restored = await engine.localState()

        #expect(restored.enabled)
        #expect(restored.syncOriginals)
        #expect(restored.syncMarket == false)
        #expect(restored.folderName == "LegacyShared")
    }

}

// MARK: - Controller tests

struct DaybreakSyncControllerTests {
    @MainActor
    @Test func enablingWithoutFolderNeverReportsEnabled() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-no-folder")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-no-folder-repo"))
        _ = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.prepare()
        await controller.setEnabled(true)
        #expect(controller.enabled == false)
        #expect(controller.status == .awaitingFolder)
    }

    @MainActor
    @Test func selectFolderEnablesAndCompletesLocalPass() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-select")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-select-repo"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.prepare()
        #expect(controller.status == .disabled)

        await controller.selectFolder(root.appendingPathComponent("shared"))
        #expect(controller.enabled)
        #expect(controller.folderName == "SyntheticSync")
        await controller.syncNow()
        #expect(controller.status == .completed)
        #expect(controller.lastSyncAt == CloudSyncFixture.fixedNow)
        #expect(controller.dataRevision == 0)
        #expect(controller.syncOriginals == false)
        #expect(controller.syncMarket == false)
        #expect(await repository.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))
    }

    @MainActor
    @Test func persistedOptionsSurviveRestart() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-persist")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-persist-repo"))
        _ = try await SyncSeeder.populate(repository, includeOriginal: true)
        let stateDirectory = root.appendingPathComponent("state")
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: stateDirectory,
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.prepare()
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        await controller.setSyncOriginals(true)
        await controller.setSyncMarket(true)
        await controller.syncNow()
        #expect(controller.syncOriginals)
        #expect(controller.syncMarket)
        #expect(controller.enabled)

        let restoredStore = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        await restoredStore.setState(.active(displayName: "SyntheticSync"))
        let restored = DaybreakSyncController(
            repository: repository,
            stateDirectory: stateDirectory,
            folderStore: restoredStore,
            now: { CloudSyncFixture.fixedNow }
        )
        await restored.prepare()
        await restored.syncNow()
        #expect(restored.enabled)
        #expect(restored.folderName == "SyntheticSync")
        #expect(restored.syncOriginals)
        #expect(restored.syncMarket)
        #expect(restored.status == .completed)
    }

    @MainActor
    @Test func automaticBurstEventuallyRunsOnePass() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-automatic-coalesce")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        await store.resetCounters()

        _ = try await repository.setFavorite(seed.wallpaperID, isFavorite: false)
        for _ in 0..<5 {
            await controller.noteForegroundActivity()
        }
        let completed = await waitUntil {
            await store.operationListings > 0 && controller.status == .completed
        }
        #expect(completed)
        #expect(await store.operationListings == 1)
        #expect(await repository.syncPublishedThroughSequence() > 0)
    }

    @MainActor
    @Test func automaticBurstIsAbsorbedByManualSync() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-automatic-burst")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        await store.resetCounters()

        _ = try await repository.setFavorite(seed.wallpaperID, isFavorite: false)
        for _ in 0..<5 {
            await controller.noteForegroundActivity()
        }
        await controller.syncNow()
        #expect(controller.status == .completed)
        #expect(await store.operationListings == 1)
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(await store.operationListings == 1)
    }

    @MainActor
    @Test func disablingCancelsQueuedAutomaticSync() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-automatic-disable")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        await store.resetCounters()

        await controller.noteForegroundActivity()
        await controller.setEnabled(false)
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(controller.status == .disabled)
        #expect(await store.operationListings == 0)
    }

    @MainActor
    @Test func foregroundTriggersCoalesceIntoAtMostOneExtraPass() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-coalesce")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-coalesce-repo"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        #expect(controller.status == .completed)
        await store.resetCounters()

        let gate = TestGate()
        await store.setGate(gate)
        _ = try await repository.setFavorite(seed.wallpaperID, isFavorite: false)
        for _ in 0..<5 {
            await controller.noteForegroundActivity()
        }
        let started = await waitUntil { await gate.waiting() > 0 }
        #expect(started)
        await store.setGate(nil)
        await gate.open()
        let settled = await waitUntil { controller.status != .syncing }
        #expect(settled)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let listings = await store.operationListings
        #expect(listings >= 1)
        #expect(listings <= 2)
        #expect(controller.status == .completed)
        await store.setGate(nil)
    }

    @MainActor
    @Test func localChangeDuringPassGetsFollowUp() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-inflight-change")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: root.appendingPathComponent("repository"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        await store.resetCounters()

        let gate = TestGate()
        await store.setGate(gate, prefix: CloudSyncFolderLayoutForTests.operationsDirectory)
        await controller.noteForegroundActivity()
        let blocked = await waitUntil { await gate.waiting() > 0 }
        #expect(blocked)
        _ = try await repository.setFavorite(seed.wallpaperID, isFavorite: false)
        let changedSequence = await repository.syncNextLocalSequence() - 1
        await controller.noteForegroundActivity()
        await store.setGate(nil)
        await gate.open()

        let completed = await waitUntil {
            await store.operationListings >= 2 && controller.status == .completed
        }
        #expect(completed)
        #expect(await repository.syncPublishedThroughSequence() >= changedSequence)
    }

    @MainActor
    @Test func disableCancelsInFlightPassAndKeepsStatusDisabled() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-cancel-repo"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        #expect(controller.status == .completed)

        let gate = TestGate()
        await store.setGate(gate)
        _ = try await repository.setFavorite(seed.wallpaperID, isFavorite: false)
        await controller.noteForegroundActivity()
        let blocked = await waitUntil { await gate.waiting() > 0 }
        #expect(blocked)

        let disableTask = Task { await controller.setEnabled(false) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await gate.open()
        await disableTask.value
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(controller.enabled == false)
        #expect(controller.status == .disabled)

        await store.setGate(nil)
        await controller.setEnabled(true)
        await controller.syncNow()
        #expect(controller.enabled)
        #expect(controller.status == .completed)
        #expect(await repository.syncPublishedThroughSequence() > 0)
    }

    @MainActor
    @Test func dataRevisionAdvancesWhenRemoteContentIsImported() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-revision")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let sourceRepository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-revision-a"))
        _ = try await SyncSeeder.populate(sourceRepository)
        let sourceStore = TestCloudFolderStore(root: shared)
        await sourceStore.setState(.active(displayName: "Shared"))
        let sourceEngine = makeEngine(
            repository: sourceRepository,
            folder: sourceStore,
            stateDirectory: root.appendingPathComponent("source-state")
        )
        #expect(await sourceEngine.synchronize(
            scope: SyncScope(markets: [], includesOriginals: false)
        ).status == .completed)

        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-revision-b"))
        let store = TestCloudFolderStore(root: shared)
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("receiver-state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        #expect(controller.dataRevision == 0)
        await controller.selectFolder(shared)
        await controller.syncNow()
        #expect(controller.status == .completed)
        #expect(controller.dataRevision >= 1)
    }

    @MainActor
    @Test func revokedAuthorizationDisablesAndReportsUnauthorized() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-revoked")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-revoked-repo"))
        _ = try await SyncSeeder.populate(repository)
        let stateDirectory = root.appendingPathComponent("state")
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: stateDirectory,
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        #expect(controller.enabled)

        await store.setState(.revoked(.bookmarkCorrupted))
        await controller.syncNow()
        #expect(controller.status == .unauthorized)
        #expect(controller.enabled == false)
    }

    @MainActor
    @Test func unavailableFolderRecoversWithoutLosingLocalData() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-offline")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("controller-offline-repo"))
        let seed = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: root.appendingPathComponent("shared"))
        let controller = DaybreakSyncController(
            repository: repository,
            stateDirectory: root.appendingPathComponent("state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await controller.selectFolder(root.appendingPathComponent("shared"))
        await controller.syncNow()
        #expect(controller.status == .completed)

        await store.setFailIO(true)
        await controller.syncNow()
        #expect(controller.status == .pending)
        #expect(controller.enabled)

        await store.setFailIO(false)
        await controller.syncNow()
        #expect(controller.status == .completed)
        #expect(await repository.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))
    }

    @MainActor
    @Test func pendingDownloadsRetryAfterMaterializationAndCancelOnDisable() async throws {
        let root = try CloudSyncFixture.makeDirectory("controller-pending-downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let scope = SyncScope(markets: [], includesOriginals: false)

        let sourceRepository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("controller-pending-source")
        )
        let seed = try await SyncSeeder.populate(sourceRepository)
        let sourceStore = TestCloudFolderStore(root: shared)
        await sourceStore.setState(.active(displayName: "Shared"))
        let sourceEngine = makeEngine(
            repository: sourceRepository,
            folder: sourceStore,
            stateDirectory: root.appendingPathComponent("source-state")
        )
        #expect(await sourceEngine.synchronize(scope: scope).status == .completed)

        let operation = try #require(operationFiles(in: shared).first)
        let sharedPath = shared.standardizedFileURL.path
        let operationPath = operation.standardizedFileURL.path
        let relativeOperationPath = String(operationPath.dropFirst(sharedPath.count + 1))

        let receiver = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("controller-pending-receiver")
        )
        let store = TestCloudFolderStore(root: shared)
        let controller = DaybreakSyncController(
            repository: receiver,
            stateDirectory: root.appendingPathComponent("receiver-state"),
            folderStore: store,
            now: { CloudSyncFixture.fixedNow }
        )
        await store.setState(.active(displayName: "Shared"))
        await store.setNotDownloadedPaths([relativeOperationPath])
        await controller.prepare()
        await controller.selectFolder(shared)
        await controller.syncNow()

        #expect(controller.status == .pending)
        #expect(controller.lastIssue == .pendingDownloads)
        #expect(await store.downloadRequests.contains(relativeOperationPath))
        let pendingListings = await store.operationListings

        await store.setNotDownloadedPaths([])
        let recovered = await waitUntil(timeout: 10) {
            controller.status == .completed
        }
        #expect(recovered)
        #expect(await store.operationListings > pendingListings)
        #expect(await receiver.snapshot().favoriteWallpaperIDs.contains(seed.wallpaperID))

        await store.setNotDownloadedPaths([relativeOperationPath])
        let gate = TestGate()
        await store.setGate(gate, prefix: CloudSyncFolderLayoutForTests.operationsDirectory)
        let listingsBeforePendingPass = await store.operationListings
        await controller.noteForegroundActivity()
        let blocked = await waitUntil { await gate.waiting() > 0 }
        #expect(blocked)
        await controller.noteForegroundActivity()
        await store.setGate(nil)
        await gate.open()
        let followedUp = await waitUntil(timeout: 0.8) {
            await store.operationListings >= listingsBeforePendingPass + 2
        }
        #expect(followedUp)
        let pendingAgain = await waitUntil { controller.status == .pending }
        #expect(pendingAgain)
        let listingsBeforeDisable = await store.operationListings
        await controller.setEnabled(false)
        #expect(controller.status == .disabled)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(await store.operationListings == listingsBeforeDisable)
    }

}

/// End-to-end through the production folder adapter: real bookmark file,
/// real directory coordination and real repository directories.
struct CloudSyncRealFolderTests {
    @Test func realAuthorizedFolderRoundTripsBetweenTwoRepositories() async throws {
        let root = try CloudSyncFixture.makeDirectory("real-folder")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        let a = try makeRepository(at: try CloudSyncFixture.makeDirectory("real-a"))
        let seed = try await SyncSeeder.populate(a)
        let storeA = AuthorizedFolderStore(
            bookmarkDirectory: root.appendingPathComponent("bookmarks-a", isDirectory: true)
        )
        _ = await storeA.open()
        _ = try await storeA.authorize(shared)
        let engineA = CloudSyncEngine(
            repository: a,
            folder: storeA,
            stateDirectory: root.appendingPathComponent("state-a", isDirectory: true),
            now: { CloudSyncFixture.fixedNow }
        )
        let scope = SyncScope(markets: [], includesOriginals: false)
        let resultA = await engineA.synchronize(scope: scope)
        #expect(resultA.status == .completed)
        #expect(!operationFiles(in: shared).isEmpty)
        #expect(blobFiles(in: shared).count == 1)

        let b = try makeRepository(at: try CloudSyncFixture.makeDirectory("real-b"))
        let storeB = AuthorizedFolderStore(
            bookmarkDirectory: root.appendingPathComponent("bookmarks-b", isDirectory: true)
        )
        _ = await storeB.open()
        _ = try await storeB.authorize(shared)
        let engineB = CloudSyncEngine(
            repository: b,
            folder: storeB,
            stateDirectory: root.appendingPathComponent("state-b", isDirectory: true),
            now: { CloudSyncFixture.fixedNow }
        )
        let resultB = await engineB.synchronize(scope: scope)
        #expect(resultB.status == .completed)
        #expect(resultB.didChangeLocalData)
        let snapshotB = await b.snapshot()
        #expect(snapshotB.favoriteWallpaperIDs.contains(seed.wallpaperID))
        #expect(snapshotB.occurrences.contains(seed.occurrence))
        let thumbnailURL = await b.assetURL(kind: .thumbnail, for: seed.wallpaperID)
        let unwrapped = try #require(thumbnailURL)
        #expect(try Data(contentsOf: unwrapped) == CloudSyncFixture.pngData)
    }

    @Test func firstSyncOnAnEmptyAuthorizedFolderCreatesTheMarker() async throws {
        let root = try CloudSyncFixture.makeDirectory("real-folder-marker")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)

        // The reported device scenario: a user-selected folder with no files
        // and no local content. The first pass must create the versioned marker
        // before it does anything else.
        let before = try FileManager.default.contentsOfDirectory(atPath: shared.path)
        #expect(before.isEmpty)

        let repository = try makeRepository(
            at: try CloudSyncFixture.makeDirectory("real-folder-marker-repo")
        )
        let store = AuthorizedFolderStore(
            bookmarkDirectory: root.appendingPathComponent("bookmarks", isDirectory: true)
        )
        _ = await store.open()
        _ = try await store.authorize(shared)
        let engine = CloudSyncEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state", isDirectory: true),
            now: { CloudSyncFixture.fixedNow }
        )

        let result = await engine.synchronize(
            scope: SyncScope(markets: [], includesOriginals: false)
        )
        #expect(result.status == .completed)

        let markerURL = shared.appendingPathComponent(
            CloudSyncFolderLayoutForTests.markerFileName
        )
        #expect(FileManager.default.fileExists(atPath: markerURL.path))
        let marker = try JSONDecoder().decode(
            ExpectedFolderMarker.self,
            from: Data(contentsOf: markerURL)
        )
        #expect(marker.format == CloudSyncFolderLayoutForTests.markerFormat)
        #expect(marker.version == CloudSyncFolderLayoutForTests.markerVersion)
    }
}

/// User options written while a pass is suspended must survive that pass.
struct CloudSyncOptionRaceTests {
    @Test func optionChangesDuringAPassAreNotReverted() async throws {
        let root = try CloudSyncFixture.makeDirectory("option-race")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let repository = try makeRepository(at: try CloudSyncFixture.makeDirectory("option-race-repo"))
        _ = try await SyncSeeder.populate(repository)
        let store = TestCloudFolderStore(root: shared)
        await store.setState(.active(displayName: "Shared"))
        let engine = CloudSyncEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state", isDirectory: true),
            now: { CloudSyncFixture.fixedNow }
        )
        try await engine.setEnabled(true)
        try await engine.setScope(syncOriginals: false, syncMarket: false)

        let gate = TestGate()
        await store.setGate(gate, prefix: "operations/")
        let pass = Task { await engine.synchronize(scope: SyncScope(markets: [], includesOriginals: false)) }
        let blocked = await waitUntil { await gate.waiting() > 0 }
        #expect(blocked)

        try await engine.setEnabled(false)
        try await engine.setScope(syncOriginals: true, syncMarket: true)
        await gate.open()
        _ = await pass.value
        await store.setGate(nil)

        let state = await engine.localState()
        #expect(state.enabled == false)
        #expect(state.syncOriginals)
        #expect(state.syncMarket)

        let restarted = CloudSyncEngine(
            repository: repository,
            folder: store,
            stateDirectory: root.appendingPathComponent("state", isDirectory: true),
            now: { CloudSyncFixture.fixedNow }
        )
        let reloaded = await restarted.localState()
        #expect(reloaded.enabled == false)
        #expect(reloaded.syncOriginals)
        #expect(reloaded.syncMarket)
    }
}
