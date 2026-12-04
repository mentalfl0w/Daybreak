import Foundation
import Testing
import DaybreakCore

/// Synthetic local-filesystem probe for the sync engine's operation scan.
/// Elapsed time is diagnostic output only; correctness and scan counts are asserted.
private actor CloudSyncScaleProbeFolder: CloudSyncFolderAccessing {
    let root: URL
    private var reads = 0
    private var operationListings = 0
    private var deviceListings = 0

    init(root: URL) { self.root = root }

    func currentState() async -> CloudSyncFolderState { .active(displayName: "Synthetic") }
    func openIfNeeded() async -> CloudSyncFolderState { .active(displayName: "Synthetic") }
    func authorizeFolder(_ folderURL: URL) async throws -> String { "Synthetic" }
    func replaceFolderAuthorization(with folderURL: URL) async throws -> String { "Synthetic" }
    func disableFolder() async throws {}

    func readFile(relativePath: String, maxBytes: Int) async throws -> Data {
        reads += 1
        let url = root.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url) else { throw CloudSyncFolderAccessError.notFound }
        guard data.count <= maxBytes else { throw CloudSyncFolderAccessError.tooLarge }
        return data
    }

    func writeFile(_ data: Data, relativePath: String) async throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    func directoryEntries(relativePath: String) async throws -> [CloudSyncFolderEntry] {
        if relativePath == "operations" { operationListings += 1 }
        if relativePath.hasPrefix("operations/") { deviceListings += 1 }
        let url = root.appendingPathComponent(relativePath)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { throw CloudSyncFolderAccessError.notFound }
        return children.compactMap { child in
            guard let values = try? child.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey
            ]), values.isSymbolicLink != true
            else { return nil }
            return CloudSyncFolderEntry(
                name: child.lastPathComponent,
                kind: values.isDirectory == true ? .directory : .file,
                byteCount: values.fileSize
            )
        }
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

    func writePublicationFile(
        _ data: Data,
        relativePath: String,
        classifyExisting: @escaping @Sendable (URL) -> CloudSyncPublicationFileDisposition
    ) async throws -> CloudSyncPublicationWriteResult {
        let url = root.appendingPathComponent(relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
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
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        switch classifyExisting(url) {
        case .exactMatch:
            return .written
        case .validConflict:
            return .conflict
        case .corrupt, .unavailable:
            return .deferred
        }
    }


    func requestFileDownload(relativePath: String) async throws {}

    func metrics() -> (reads: Int, operationListings: Int, deviceListings: Int) {
        (reads, operationListings, deviceListings)
    }
}

struct CloudSyncScaleProbeTests {
    @Test func scansSyntheticOperationFolderAtScale() async throws {
        let count = 2_000
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakSyncScaleProbe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        let device = try #require(SyncDeviceID("audit-device"))
        let deviceDirectory = shared
            .appendingPathComponent("operations", isDirectory: true)
            .appendingPathComponent(device.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: deviceDirectory, withIntermediateDirectories: true)
        try Data("{\"format\":\"daybreak.sync.folder\",\"version\":1}".utf8)
            .write(to: shared.appendingPathComponent("daybreak-sync.json"))

        var totalRecordBytes = 0
        var minimumRecordBytes = Int.max
        var maximumRecordBytes = 0
        var context = SyncVersionVector()
        for sequence in 1...count {
            let wallpaper = WallpaperID(source: .bing, sourceImageID: "audit-\(sequence)")
            let operation = try SyncOperationFactory.favorite(
                wallpaperID: wallpaper,
                isFavorite: true,
                deviceID: device,
                sequence: UInt64(sequence),
                knownContext: context
            )
            context = operation.context
            let file = SyncOperationFile(operation: operation)
            let encoded = try file.encoded()
            let fileURL = deviceDirectory.appendingPathComponent(file.fileName)
            try encoded.write(to: fileURL, options: .atomic)
            let fileSizeValues = try fileURL.resourceValues(forKeys: [.fileSizeKey])
            let recordBytes = try #require(fileSizeValues.fileSize)
            totalRecordBytes += recordBytes
            minimumRecordBytes = min(minimumRecordBytes, recordBytes)
            maximumRecordBytes = max(maximumRecordBytes, recordBytes)
        }

        let repository = try WallpaperRepository(directory: root.appendingPathComponent("repository"))
        let folder = CloudSyncScaleProbeFolder(root: shared)
        let engine = CloudSyncEngine(
            repository: repository,
            folder: folder,
            stateDirectory: root.appendingPathComponent("state")
        )
        let start = DispatchTime.now().uptimeNanoseconds
        let result = await engine.synchronize(scope: SyncScope(markets: [], includesOriginals: false))
        let elapsed = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let metrics = await folder.metrics()
        let averageRecordBytes = Double(totalRecordBytes) / Double(count)
        let stateURL = root.appendingPathComponent("state/daybreak-sync-state.json")
        let indexURL = root.appendingPathComponent("repository/repository.json")
        let stateBytes = try stateURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let indexBytes = try indexURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        print(
            "SYNC_SCALE_PROBE files=\(count) "
                + "record_bytes_total=\(totalRecordBytes) "
                + "record_bytes_min=\(minimumRecordBytes) "
                + "record_bytes_max=\(maximumRecordBytes) "
                + "record_bytes_mean=\(averageRecordBytes) "
                + "state_bytes=\(stateBytes ?? 0) index_bytes=\(indexBytes ?? 0) "
                + "elapsed_ms=\(elapsed) reads=\(metrics.reads) "
                + "operation_listings=\(metrics.operationListings) "
                + "device_listings=\(metrics.deviceListings) "
                + "imported=\(result.importedOperationCount) status=\(result.status)"
        )

        #expect(result.status == .completed)
        #expect(result.importedOperationCount == count)
        #expect(metrics.reads == count) // every operation file; marker verifies in-place
        #expect(metrics.operationListings == 1)
        #expect(metrics.deviceListings == 1)
    }
}
