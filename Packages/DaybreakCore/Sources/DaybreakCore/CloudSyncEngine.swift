import Foundation

// MARK: - Engine

/// Serial, single-flight shared-folder synchronizer.
///
/// One pass:
/// 1. Opens the user-authorized folder and verifies the versioned folder marker.
/// 2. Scans and validates `operations/<device>/<device>.<operation>.json`.
/// 3. Publishes immutable local journal operations missing from the folder.
/// 4. Reconciles the remote archive with the local repository snapshot.
/// 5. Journals genuinely local content changes and remote-import results.
/// 6. Publishes content-addressed blobs and verifies/materializes remote blobs.
/// 7. Persists a device-local checkpoint and reports a local-only status.
///
/// Nothing here logs, returns or stores an absolute folder path. The folder is
/// never deleted, moved or repaired destructively.
public actor CloudSyncEngine {
    private let repository: WallpaperRepository
    private let folder: any CloudSyncFolderAccessing
    private let stateStore: CloudSyncStateStore
    private let stateDirectory: URL
    private let now: @Sendable () -> Date
    private var persisted: CloudSyncPersistedState
    private var didLoadPersisted = false
    private var isRunning = false
    private struct CachedOperation: Sendable {
        let data: Data
        let operation: SyncOperation
    }
    private var operationCache: [String: CachedOperation] = [:]
    private var operationCacheBytes = 0
    private static let operationCacheByteLimit = 8 * 1024 * 1024
    private static let operationCacheEntryLimit = 1024
    /// Short technical cause of the last failed pass. Relative file names and
    /// error cases only; never an absolute path or content.
    public private(set) var lastFailureDetail: String?
    private var passStage = "idle"

    public init(
        repository: WallpaperRepository,
        folder: any CloudSyncFolderAccessing,
        stateDirectory: URL,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.folder = folder
        self.stateStore = CloudSyncStateStore(directory: stateDirectory)
        self.stateDirectory = stateDirectory
        self.now = now
        self.persisted = CloudSyncPersistedState()
    }

    /// Checkpoint IO stays off the main actor: every public entry point runs on
    /// the engine actor and loads the state on first use.
    private func loadPersistedIfNeeded() {
        guard !didLoadPersisted else { return }
        didLoadPersisted = true
        persisted = stateStore.load().state
    }

    // MARK: Local options

    public func localState() -> CloudSyncLocalState {
        loadPersistedIfNeeded()
        return persisted.localState
    }

    public func folderAvailability() async -> CloudSyncFolderState {
        var state = await folder.currentState()
        if case .notLoaded = state {
            state = await folder.openIfNeeded()
        }
        return state
    }

    public func setEnabled(_ enabled: Bool) throws {
        loadPersistedIfNeeded()
        SyncDiagnostics.record("set-enabled:\(enabled)", in: stateDirectory)
        var next = persisted
        next.enabled = enabled
        try commit(next)
    }

    public func setScope(syncOriginals: Bool, syncMarket: Bool) throws {
        loadPersistedIfNeeded()
        var next = persisted
        next.syncOriginals = syncOriginals
        next.syncMarket = syncMarket
        try commit(next)
    }

    // MARK: Authorization

    public func authorizeFolder(_ folderURL: URL) async -> CloudSyncFolderAuthorizationResult {
        let result = await authorizeFolderOnce(folderURL)
        SyncDiagnostics.record("authorize:\(result.diagnosticName)", in: stateDirectory)
        return result
    }

    private func authorizeFolderOnce(_ folderURL: URL) async -> CloudSyncFolderAuthorizationResult {
        loadPersistedIfNeeded()
        do {
            let current = await folder.openIfNeeded()
            let displayName: String
            switch current {
            case .active:
                displayName = try await folder.replaceFolderAuthorization(with: folderURL)
            case .notAuthorized, .revoked, .notLoaded:
                displayName = try await folder.authorizeFolder(folderURL)
            case .transitioning:
                return .unavailable
            }
            operationCache.removeAll()
            operationCacheBytes = 0
            var next = persisted
            next.folderName = displayName
            do {
                try commit(next)
            } catch {
                return .failed
            }
            return .authorized(displayName: displayName)
        } catch let error as CloudSyncFolderAccessError {
            SyncDiagnostics.record("authorize-error:\(error.diagnosticName)", in: stateDirectory)
            switch error {
            case .unauthorized, .notAuthorized:
                return .unauthorized
            case .retryable, .notFound, .notDownloaded:
                return .unavailable
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    // MARK: Pass

    public func synchronize(scope: SyncScope) async -> CloudSyncPassResult {
        guard !isRunning else {
            return CloudSyncPassResult(
                status: .pending,
                issue: .passInProgress,
                folderName: persisted.folderName
            )
        }
        isRunning = true
        defer { isRunning = false }
        loadPersistedIfNeeded()
        lastFailureDetail = nil

        do {
            let result = try await runPass(scope: scope)
            SyncDiagnostics.record(
                "pass:\(result.status)/\(result.issue)/finished=\(result.finishedAt != nil)",
                in: stateDirectory
            )
            return result
        } catch is CancellationError {
            SyncDiagnostics.record("pass:cancelled", in: stateDirectory)
            lastFailureDetail = "cancelled"
            return CloudSyncPassResult(
                status: .cancelled,
                folderName: persisted.folderName
            )
        } catch let abort as CloudSyncAbort {
            let detail = "\(passStage)/" + (abort.detail ?? "abort:\(abort.issue.rawValue)")
            lastFailureDetail = detail
            SyncDiagnostics.record(
                "pass-abort:\(abort.status)/\(abort.issue)/\(detail)",
                in: stateDirectory
            )
            return CloudSyncPassResult(
                status: abort.status,
                issue: abort.issue,
                folderName: persisted.folderName
            )
        } catch let error as CloudSyncFolderAccessError {
            lastFailureDetail = "\(passStage)/folder:\(error.diagnosticName)"
            SyncDiagnostics.record(
                "pass-folder-error:\(error.diagnosticName)",
                in: stateDirectory
            )
            return Self.result(forFolderError: error, folderName: persisted.folderName)
        } catch {
            lastFailureDetail = "error:\(type(of: error))"
            SyncDiagnostics.record("pass-error:\(type(of: error))", in: stateDirectory)
            return CloudSyncPassResult(
                status: .failed,
                issue: .repositoryFailure,
                folderName: persisted.folderName
            )
        }
    }

    // MARK: Pass implementation

    private func runPass(scope: SyncScope) async throws -> CloudSyncPassResult {
        passStage = "ready-folder"
        let displayName = try await readyFolder()
        try Task.checkCancellation()
        passStage = "marker"
        try await ensureMarker()
        try Task.checkCancellation()

        passStage = "snapshot"
        var state = persisted
        let snapshot = await repository.snapshot()
        let deviceID = try await repository.syncDeviceIdentifier()
        let journal = await repository.syncLocalOperations()

        let baselineEstablished = await repository.syncDidBootstrapBaseline()
        var journaledFavorites: Set<WallpaperID> = []
        var journaledPinKeys: Set<OccurrenceKey> = []
        for operation in baselineEstablished ? [] : journal {
            switch operation.payload {
            case .favorite(let change):
                journaledFavorites.insert(change.wallpaperID)
            case .pin(let change):
                journaledPinKeys.insert(change.key)
            default:
                break
            }
        }

        var operationRequestBudget = CloudSyncFolderLayout.maxDownloadRequestsPerPass
        var blobRequestBudget = CloudSyncFolderLayout.maxDownloadRequestsPerPass
        var materializationRequestBudget = CloudSyncFolderLayout.maxDownloadRequestsPerPass
        let localAssets = await localAssetReferences(snapshot: snapshot, scope: scope, state: &state)
        let fullLocal = SyncLocalSnapshot(
            favorites: snapshot.favoriteWallpaperIDs,
            pinnedOccurrences: snapshot.pinnedOccurrences,
            occurrences: snapshot.occurrences,
            metadata: snapshot.metadata,
            wallpapers: snapshot.wallpapers,
            stories: snapshot.stories,
            assets: localAssets.map(\.reference)
        )
        var projected = SyncScopeProjection.local(fullLocal, scope: scope)
        let projectedHasContent = !projected.occurrences.isEmpty
            || !projected.metadata.isEmpty
            || !projected.wallpapers.isEmpty
            || !projected.stories.isEmpty
            || !projected.assets.isEmpty
        let hasUnjournaledState = !fullLocal.favorites.subtracting(journaledFavorites).isEmpty
            || fullLocal.pinnedOccurrences.contains { !journaledPinKeys.contains($0.key) }
        // The baseline is a one-time pre-journal snapshot. Once the repository
        // records that it ran, later content — including records imported from
        // a peer — must never be re-authored as a local bootstrap operation.
        let needsBootstrap = !baselineEstablished
            && (projectedHasContent || hasUnjournaledState)

        passStage = "scan"
        var scan = try await scanOperations(requestBudget: &operationRequestBudget)
        try Task.checkCancellation()
        if scan.pendingDownloadCount > 0 || scan.retryableReadFailures > 0 {
            let pending = await repository.pendingSyncOperations()
            let pendingReadFailed = pending.contains { operation in
                let name = SyncOperationFile(operation: operation).fileName
                return scan.retryableOperationPaths.contains(
                    "\(CloudSyncFolderLayout.operationsDirectory)/\(operation.deviceID.rawValue)/\(name)"
                )
            }
            return CloudSyncPassResult(
                status: .pending,
                issue: scan.pendingDownloadCount > 0
                    ? .pendingDownloads : (pendingReadFailed ? .journalBacklog : .folderAccess),
                folderName: displayName
            )
        }

        // No unjournaled preference or projected content remains in this case.
        if !baselineEstablished && !needsBootstrap {
            do {
                _ = try await repository.bootstrapSyncJournal()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
            }
        }

        // A restored repository can already have a pending row whose sequence
        // was used by a different operation in the shared folder. Never write
        // and acknowledge that conflict merely because its filename differs.
        let pending = await repository.pendingSyncOperations()
        let pendingIDs = Dictionary(
            pending.map { ($0.sequence, $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        guard !scan.operations.contains(where: { operation in
            operation.deviceID == deviceID
                && pendingIDs[operation.sequence].map { $0 != operation.id } == true
        }) else {
            throw CloudSyncAbort(status: .failed, issue: .planningFailure)
        }
        if !pending.isEmpty {
            let pendingIDs = Set(pending.map(\.id))
            let outcome = SyncMergeEngine.merge(scan.operations + pending)
            guard !outcome.rejectedOperations.contains(where: { rejection in
                if case .concurrentVersionLimit = rejection.reason { return true }
                return pendingIDs.contains(rejection.operationID)
            }) else {
                throw CloudSyncAbort(status: .failed, issue: .planningFailure)
            }
        }
        try Task.checkCancellation()

        passStage = "publish-journal"
        let initialPublish = try await publishJournal(
            pending,
            deviceID: deviceID,
            requestBudget: &operationRequestBudget
        )
        if initialPublish.backlog {
            lastFailureDetail = "publish-journal/unverified=\(initialPublish.unverifiedCount)"
                + "/conflicts=\(initialPublish.conflictCount)"
                + "/deferred=\(initialPublish.deferredCount)"
                + "/unsupported=\(initialPublish.unsupportedCount)"
            return CloudSyncPassResult(
                status: .pending,
                issue: initialPublish.pendingDownloadCount > 0
                    ? .pendingDownloads
                    : .journalBacklog,
                uploadedOperationCount: initialPublish.written,
                folderName: displayName
            )
        }
        scan.operations.append(contentsOf: pending)
        for row in pending where scan.invalidOperationNames.contains(SyncOperationFile(operation: row).fileName) {
            scan.invalidFileCount -= 1
        }

        // The coordinated scan already checks path, version, checksum and bytes.
        // Only republish missing or mismatched local rows. Never merge a partial
        // history while a repair is blocked (in particular, a missing removal).
        let repairs = Self.missingLocalOperations(journal, in: scan, deviceID: deviceID)
        var repaired = 0
        if !repairs.isEmpty {
            let repair = try await publishJournal(
                repairs, deviceID: deviceID, requestBudget: &operationRequestBudget,
                acknowledge: false
            )
            repaired = repair.written
            guard !repair.backlog else {
                return CloudSyncPassResult(
                    status: .pending,
                    issue: repair.pendingDownloadCount > 0 || scan.pendingDownloadCount > 0
                        ? .pendingDownloads : .journalBacklog,
                    uploadedOperationCount: initialPublish.written + repaired,
                    folderName: displayName
                )
            }
            // Publication verified each repair under coordination. A second
            // listing could lose a peer removal already observed in this pass.
            scan.operations.append(contentsOf: repairs)
            for row in repairs where scan.invalidOperationNames.contains(SyncOperationFile(operation: row).fileName) {
                scan.invalidFileCount -= 1
            }
        }

        var rejectedBootstrapRecords = 0
        if needsBootstrap {
            func syncable(_ payload: SyncOperationPayload) -> Bool {
                (try? SyncPayloadValidation.validate(payload)) != nil
            }
            let originalCount = projected.occurrences.count + projected.metadata.count
                + projected.wallpapers.count + projected.stories.count + projected.assets.count
            projected = SyncScopeProjection.Content(
                favorites: projected.favorites,
                pins: projected.pins,
                occurrences: projected.occurrences.filter { syncable(.occurrence($0)) },
                metadata: projected.metadata.filter { syncable(.metadata($0)) },
                wallpapers: projected.wallpapers.filter { syncable(.wallpaper($0)) },
                stories: projected.stories.filter { syncable(.story($0)) },
                assets: projected.assets.filter { syncable(.assets([$0])) }
            )
            rejectedBootstrapRecords = originalCount - projected.occurrences.count - projected.metadata.count
                - projected.wallpapers.count - projected.stories.count - projected.assets.count
        }

        let planLocal: SyncLocalSnapshot
        if needsBootstrap {
            planLocal = SyncLocalSnapshot(
                favorites: fullLocal.favorites.subtracting(journaledFavorites),
                pinnedOccurrences: Set(fullLocal.pinnedOccurrences.filter {
                    !journaledPinKeys.contains($0.key)
                }),
                occurrences: projected.occurrences,
                metadata: projected.metadata,
                wallpapers: projected.wallpapers,
                stories: projected.stories,
                assets: projected.assets
            )
        } else {
            planLocal = fullLocal
        }

        // Older checkpoints stored the complete wire payload hash. Recover its
        // business-content hash from the original operation before comparing
        // the current snapshot, so a fetch-only refresh is not republished.
        var legacyKeys = Set(state.publishedRecordDigests.compactMap { key, value in
            !value.hasPrefix("content:") && !key.hasPrefix("o:") ? key : nil
        })
        // The validated scan includes our own journal. Try newest revisions first.
        for operation in scan.operations.reversed() {
            if legacyKeys.isEmpty { break }
            guard let key = Self.contentRecordKey(operation.payload), legacyKeys.contains(key),
                  state.publishedRecordDigests[key] == Self.digest(operation.payload)
            else { continue }
            state.publishedRecordDigests[key] = Self.contentDigest(operation.payload)
            legacyKeys.remove(key)
        }

        let candidates = needsBootstrap
            ? []
            : incrementalChanges(local: fullLocal, scope: scope, state: state)
        var incrementalChanges: [IncrementalChange] = []
        var rejectedLocalRecords = rejectedBootstrapRecords
        for change in candidates {
            try Task.checkCancellation()
            do {
                try SyncPayloadValidation.validate(change.payload)
                incrementalChanges.append(change)
            } catch is SyncProtocolError {
                rejectedLocalRecords += 1
            }
        }

        // Reserve against every scanned row, including rows the merge may
        // reject: a restored checkpoint must never reuse an archived sequence.
        let ownMaximum = scan.operations.lazy.filter { $0.deviceID == deviceID }
            .map(\.sequence).max() ?? 0
        guard ownMaximum < SyncWireProtocol.maxSequence else {
            throw CloudSyncAbort(status: .failed, issue: .planningFailure)
        }
        let staged: StagedLocalSyncOperations
        do {
            staged = try await repository.stageLocalSyncOperations(
                incrementalChanges.map(\.payload), minimumSequence: ownMaximum + 1
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
        }
        scan.operations.append(contentsOf: staged.operations)
        try Task.checkCancellation()

        let nextLocalSequence = max(
            await repository.syncNextLocalSequence(),
            (staged.operations.last?.sequence ?? ownMaximum) + 1
        )
        let input = SyncReconciliationInput(
            deviceID: deviceID,
            local: planLocal,
            nextLocalSequence: nextLocalSequence,
            bootstrapLocalState: needsBootstrap,
            scope: scope
        )
        let plan: SyncMergePlan
        do {
            plan = try SyncMergePlanner.plan(input: input, remoteOperations: scan.operations)
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .planningFailure)
        }
        if plan.mergeOutcome.rejectedOperations.contains(where: {
            if case .concurrentVersionLimit = $0.reason { return true }
            return false
        }) {
            throw CloudSyncAbort(
                status: .failed,
                issue: .planningFailure,
                detail: "planning/protocol-limit=maxConcurrentVersionsPerKey="
                    + "\(SyncWireProtocol.maxConcurrentVersionsPerKey)"
            )
        }
        let stagedIDs = Set(staged.operations.map(\.id))
        if plan.mergeOutcome.rejectedOperations.contains(where: {
            stagedIDs.contains($0.operationID)
        }) {
            throw CloudSyncAbort(status: .failed, issue: .planningFailure)
        }
        try Task.checkCancellation()
        do {
            try await repository.commitStagedLocalSyncOperations(staged)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
        }
        for change in incrementalChanges {
            for update in change.recordUpdates where !update.digest.isEmpty {
                state.publishedRecordDigests[update.key] = update.digest
            }
            for update in change.assetUpdates {
                state.publishedAssetDigests[update.key] = update.digest
            }
        }
        if !incrementalChanges.isEmpty {
            try commitPassState(state)
        }
        try Task.checkCancellation()

        let importResult: RepositorySyncImportResult
        do {
            importResult = try await repository.applySyncMergePlan(plan)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
        }
        try Task.checkCancellation()

        // Persist the echo-suppression checkpoint before folder publication:
        // journal entries are already durable in the repository, so a partial
        // folder write must not cause duplicate operations on the next pass.
        var recordDigests = state.publishedRecordDigests
        var assetDigests = state.publishedAssetDigests
        if needsBootstrap {
            for operation in plan.bootstrapOperations {
                switch operation.payload {
                case .occurrence(let occurrence):
                    recordDigests[Self.occurrenceKey(occurrence.id)] = Self.digest(operation.payload)
                case .metadata(let record):
                    recordDigests[Self.metadataKey(record.key)] = Self.contentDigest(operation.payload)
                case .wallpaper(let record):
                    recordDigests[Self.wallpaperKey(record.wallpaperID)] = Self.contentDigest(operation.payload)
                case .story(let story):
                    recordDigests[Self.storyKey(story)] = Self.contentDigest(operation.payload)
                case .assets(let assets):
                    for asset in assets {
                        assetDigests[Self.assetKey(asset)] = asset.contentSHA256.hex
                    }
                case .favorite, .pin:
                    break
                }
            }
        }
        for change in incrementalChanges {
            for update in change.recordUpdates where !update.digest.isEmpty {
                recordDigests[update.key] = update.digest
            }
            for update in change.assetUpdates {
                assetDigests[update.key] = update.digest
            }
        }
        // Imported winners overwrite echo digests: an imported change must not
        // be re-authored as a local operation on the next pass.
        for occurrence in plan.repositoryMutation.occurrencesToUpsert {
            recordDigests[Self.occurrenceKey(occurrence.id)] = Self.digest(.occurrence(occurrence))
        }
        for record in plan.repositoryMutation.metadataToUpsert {
            recordDigests[Self.metadataKey(record.key)] = Self.contentDigest(.metadata(record))
        }
        for record in plan.repositoryMutation.wallpapersToUpsert {
            recordDigests[Self.wallpaperKey(record.wallpaperID)] = Self.contentDigest(.wallpaper(record))
        }
        for story in plan.repositoryMutation.storiesToUpsert {
            recordDigests[Self.storyKey(story)] = Self.contentDigest(.story(story))
        }
        for asset in localAssets {
            if plan.archive.assetReference(for: asset.reference.id)?.contentSHA256
                == asset.reference.contentSHA256 {
                assetDigests[Self.assetKey(asset.reference)] = asset.reference.contentSHA256.hex
            }
        }
        state.publishedRecordDigests = recordDigests
        state.publishedAssetDigests = assetDigests
        state.folderName = displayName
        passStage = "commit"
        try commitPassState(state)
        state = persisted
        try Task.checkCancellation()

        passStage = "final-publish"
        let finalPublish = try await publishJournal(
            await repository.pendingSyncOperations(),
            deviceID: deviceID,
            requestBudget: &operationRequestBudget
        )
        if finalPublish.unverifiedCount > 0 {
            let detail = "publish-journal/unverified=\(finalPublish.unverifiedCount)"
                + "/conflicts=\(finalPublish.conflictCount)"
                + "/deferred=\(finalPublish.deferredCount)"
                + "/unsupported=\(finalPublish.unsupportedCount)"
            lastFailureDetail = [lastFailureDetail, detail]
                .compactMap { $0 }
                .joined(separator: ";")
        }
        try Task.checkCancellation()
        passStage = "blobs"
        let blobPublish = try await publishBlobs(
            localAssets: localAssets,
            requestBudget: &blobRequestBudget
        )
        try Task.checkCancellation()
        passStage = "materialize"
        let materialized = try await materializeAssets(
            plan.assetsMissingLocally,
            state: &state,
            requestBudget: &materializationRequestBudget
        )
        try Task.checkCancellation()

        let pendingCount = (initialPublish.backlog || finalPublish.backlog ? 1 : 0)
            + scan.pendingDownloadCount
            + scan.retryableReadFailures
            + blobPublish.pendingCount
            + materialized.pendingCount
        let finishedAt = now()
        state.lastSyncAt = finishedAt
        state.folderName = displayName
        try commitPassState(state)

        let status: CloudSyncPassStatus = pendingCount > 0 ? .pending : .completed
        let issue = Self.issue(
            scan: scan,
            pendingCount: pendingCount,
            pendingDownloads: initialPublish.pendingDownloadCount
                + scan.pendingDownloadCount
                + finalPublish.pendingDownloadCount
                + blobPublish.pendingDownloadCount
                + materialized.pendingDownloadCount,
            journalBacklog: initialPublish.backlog || finalPublish.backlog,
            rejectedRecords: importResult.rejectedRecords + rejectedLocalRecords,
            rejectedAssets: materialized.rejectedCount
        )
        return CloudSyncPassResult(
            status: status,
            issue: issue,
            uploadedOperationCount: initialPublish.written + repaired + finalPublish.written,
            uploadedAssetCount: blobPublish.writtenCount,
            importedOperationCount: plan.mergeOutcome.acceptedCount,
            importedRecordCount: Self.changeCount(of: importResult),
            storedAssetCount: materialized.storedCount,
            pendingAssetCount: blobPublish.pendingCount + materialized.pendingCount,
            rejectedAssetCount: materialized.rejectedCount,
            rejectedFileCount: scan.invalidFileCount,
            rejectedRecordCount: importResult.rejectedRecords + rejectedLocalRecords,
            folderName: displayName,
            finishedAt: finishedAt
        )
    }

    // MARK: Folder readiness

    private func readyFolder() async throws -> String {
        var state = await folder.currentState()
        if case .notLoaded = state {
            state = await folder.openIfNeeded()
        }
        switch state {
        case .active(let displayName):
            return displayName
        case .transitioning:
            throw CloudSyncAbort(status: .pending, issue: .folderAccess)
        case .revoked(let reason):
            switch reason {
            case .targetMissing, .notDirectory, .unsupportedLocation, .storageUnavailable:
                throw CloudSyncAbort(status: .unavailable, issue: .folderUnavailable)
            default:
                throw CloudSyncAbort(status: .unauthorized, issue: .unauthorized)
            }
        case .notAuthorized, .notLoaded:
            throw CloudSyncAbort(status: .awaitingFolder, issue: .none)
        }
    }

    private func ensureMarker() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(CloudSyncFolderMarker.current)
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .incompatibleFolder)
        }
        let result: CloudSyncPublicationWriteResult
        do {
            result = try await folder.writePublicationFile(
                data,
                relativePath: CloudSyncFolderLayout.markerFileName
            ) { url in
                let markerData: Data
                do {
                    markerData = try AuthorizedFolderPath.readBounded(
                        url,
                        maxBytes: CloudSyncFolderLayout.maxMarkerBytes,
                        relativePath: CloudSyncFolderLayout.markerFileName
                    )
                } catch let error as AuthorizedFolderError {
                    if case .fileTooLarge = error { return .validConflict }
                    return .unavailable
                } catch {
                    return .unavailable
                }
                guard let marker = try? JSONDecoder().decode(
                    CloudSyncFolderMarker.self,
                    from: markerData
                ) else {
                    return .corrupt
                }
                return marker.isCompatible ? .exactMatch : .validConflict
            }
        } catch let error as CloudSyncFolderAccessError {
            if case .notDownloaded = error {
                try? await folder.requestFileDownload(
                    relativePath: CloudSyncFolderLayout.markerFileName
                )
            }
            throw error
        }
        switch result {
        case .written, .matched:
            return
        case .conflict:
            throw CloudSyncAbort(
                status: .failed,
                issue: .incompatibleFolder,
                detail: "marker/valid-conflict"
            )
        case .deferred:
            throw CloudSyncAbort(
                status: .pending,
                issue: .folderAccess,
                detail: "marker/transient-read"
            )
        case .unsupported:
            throw CloudSyncAbort(
                status: .pending,
                issue: .folderAccess,
                detail: "marker/conditional-write-unavailable"
            )
        }
    }


    // MARK: Folder listing

    private func entries(_ relativePath: String) async throws -> [CloudSyncFolderEntry]? {
        do {
            return try await folder.directoryEntries(relativePath: relativePath)
        } catch let error as CloudSyncFolderAccessError {
            if case .notFound = error { return nil }
            throw error
        }
    }



    // MARK: Journal publication

    private struct JournalPublishResult: Sendable {
        let written: Int
        let backlog: Bool
        let unverifiedCount: Int
        let conflictCount: Int
        let deferredCount: Int
        let unsupportedCount: Int
        let pendingDownloadCount: Int
    }

    private static func missingLocalOperations(
        _ journal: [SyncOperation], in scan: ScanResult, deviceID: SyncDeviceID
    ) -> [SyncOperation] {
        // Both inputs are in sequence order for this device. A duplicate sequence
        // from another writer must still reach the merge planner for validation.
        var remote = scan.operations.lazy.filter { $0.deviceID == deviceID }.makeIterator()
        var candidate = remote.next()
        var missing: [SyncOperation] = []
        for operation in journal {
            while let row = candidate, row.sequence < operation.sequence {
                candidate = remote.next()
            }
            while let row = candidate, row.sequence == operation.sequence, row != operation {
                candidate = remote.next()
            }
            if candidate != operation { missing.append(operation) }
        }
        return missing
    }

    private func publishJournal(
        _ journal: [SyncOperation],
        deviceID: SyncDeviceID,
        requestBudget: inout Int,
        acknowledge: Bool = true
    ) async throws -> JournalPublishResult {
        guard !journal.isEmpty else {
            return JournalPublishResult(
                written: 0,
                backlog: false,
                unverifiedCount: 0,
                conflictCount: 0,
                deferredCount: 0,
                unsupportedCount: 0,
                pendingDownloadCount: 0
            )
        }
        var written = 0
        var unverifiedCount = 0
        var conflictCount = 0
        var deferredCount = 0
        var unsupportedCount = 0
        var pendingDownloadCount = 0

        for operation in journal {
            try Task.checkCancellation()
            let file = SyncOperationFile(operation: operation)
            guard CloudSyncFolderLayout.isSafeLeafName(file.fileName) else {
                throw CloudSyncAbort(status: .failed, issue: .invalidOperationFiles)
            }
            let data: Data
            do {
                data = try file.encoded()
            } catch {
                throw CloudSyncAbort(status: .failed, issue: .invalidOperationFiles)
            }
            let relativePath = CloudSyncFolderLayout.operationPath(
                deviceID: deviceID,
                fileName: file.fileName
            )
            let cached = operationCache[relativePath]
            let writeResult: CloudSyncPublicationWriteResult
            do {
                writeResult = try await folder.writePublicationFile(
                    data,
                    relativePath: relativePath
                ) { url in
                    let existingData: Data
                    do {
                        existingData = try AuthorizedFolderPath.readBounded(
                            url,
                            maxBytes: SyncWireProtocol.maxOperationFileBytes,
                            relativePath: relativePath
                        )
                    } catch let error as AuthorizedFolderError {
                        if case .fileTooLarge = error { return .corrupt }
                        return .unavailable
                    } catch {
                        return .unavailable
                    }
                    if let cached, cached.data == existingData {
                        return cached.operation == operation ? .exactMatch : .validConflict
                    }
                    do {
                        let existing = try SyncOperationFile.decode(existingData)
                        return existing.operation == operation
                            && existing.fileName == file.fileName
                            ? .exactMatch
                            : .validConflict
                    } catch let error as SyncProtocolError {
                        switch error {
                        case .unsupportedFormat, .unsupportedProtocolVersion:
                            return .validConflict
                        default:
                            return .corrupt
                        }
                    } catch {
                        return .corrupt
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CloudSyncFolderAccessError {
                switch error {
                case .notAuthorized, .unauthorized:
                    throw error
                case .notDownloaded:
                    await requestDownload(
                        relativePath: relativePath,
                        requestBudget: &requestBudget
                    )
                    pendingDownloadCount += 1
                default:
                    break
                }
                unverifiedCount += 1
                deferredCount += 1
                continue
            } catch {
                unverifiedCount += 1
                deferredCount += 1
                continue
            }

            switch writeResult {
            case .written:
                written += 1
            case .matched:
                break
            case .conflict:
                unverifiedCount += 1
                conflictCount += 1
            case .deferred:
                unverifiedCount += 1
                deferredCount += 1
            case .unsupported:
                unverifiedCount += 1
                unsupportedCount += 1
            }
        }

        if acknowledge, unverifiedCount == 0, let lastPending = journal.last?.sequence {
            do {
                try await repository.acknowledgeSyncOperationsPublished(through: lastPending)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
            }
        }

        return JournalPublishResult(
            written: written,
            backlog: unverifiedCount > 0,
            unverifiedCount: unverifiedCount,
            conflictCount: conflictCount,
            deferredCount: deferredCount,
            unsupportedCount: unsupportedCount,
            pendingDownloadCount: pendingDownloadCount
        )
    }


    // MARK: Operation scan

    private struct ScanResult: Sendable {
        var operations: [SyncOperation]
        var invalidFileCount: Int
        let invalidOperationNames: Set<String>
        let pendingDownloadCount: Int
        let retryableReadFailures: Int
        let retryableOperationPaths: Set<String>
    }

    private struct OperationDirectoryListing: Sendable {
        let deviceID: SyncDeviceID
        let name: String
        let files: [CloudSyncFolderEntry]
    }

    private func scanOperations(
        requestBudget: inout Int
    ) async throws -> ScanResult {
        let directoryListing: CloudSyncFolderDirectoryListing
        do {
            directoryListing = try await folder.directoryEntries(
                relativePath: CloudSyncFolderLayout.operationsDirectory,
                matching: .directory,
                maximumCount: CloudSyncFolderLayout.maxDeviceDirectories
            )
        } catch let error as CloudSyncFolderAccessError {
            if case .notFound = error {
                return ScanResult(
                    operations: [],
                    invalidFileCount: 0,
                    invalidOperationNames: [],
                    pendingDownloadCount: 0,
                    retryableReadFailures: 0,
                    retryableOperationPaths: []
                )
            }
            throw error
        }
        guard directoryListing.isComplete,
              directoryListing.entries.count <= CloudSyncFolderLayout.maxDeviceDirectories
        else {
            throw CloudSyncAbort(
                status: .failed,
                issue: .tooManyDevices,
                detail: "scan/device-directory-limit="
                    + "\(CloudSyncFolderLayout.maxDeviceDirectories)"
                    + " observedAtLeast=\(CloudSyncFolderLayout.maxDeviceDirectories + 1)"
            )
        }

        let devices = directoryListing.entries
            .compactMap { entry -> (SyncDeviceID, String)? in
                guard CloudSyncFolderLayout.isSafeLeafName(entry.name),
                      let identifier = SyncDeviceID(entry.name)
                else {
                    return nil
                }
                return (identifier, entry.name)
            }
            .sorted { $0.1 < $1.1 }

        var totalFiles = 0
        var directories: [OperationDirectoryListing] = []
        directories.reserveCapacity(devices.count)
        for (identifier, name) in devices {
            try Task.checkCancellation()
            let remaining = CloudSyncFolderLayout.maxTotalOperationFiles - totalFiles
            let maximumCount = min(
                CloudSyncFolderLayout.maxOperationFilesPerDevice,
                remaining
            )
            let relativePath = "\(CloudSyncFolderLayout.operationsDirectory)/\(name)"
            let listing = try await folder.directoryEntries(
                relativePath: relativePath,
                matching: .file,
                maximumCount: maximumCount
            )
            guard listing.isComplete, listing.entries.count <= maximumCount else {
                let detail: String
                if remaining < CloudSyncFolderLayout.maxOperationFilesPerDevice {
                    detail = "scan/total-operation-file-limit="
                        + "\(CloudSyncFolderLayout.maxTotalOperationFiles)"
                        + " observedAtLeast=\(CloudSyncFolderLayout.maxTotalOperationFiles + 1)"
                } else {
                    detail = "scan/per-device-operation-file-limit="
                        + "\(CloudSyncFolderLayout.maxOperationFilesPerDevice)"
                        + " device=\(name)"
                        + " observedAtLeast=\(CloudSyncFolderLayout.maxOperationFilesPerDevice + 1)"
                }
                throw CloudSyncAbort(
                    status: .failed,
                    issue: .tooManyOperationFiles,
                    detail: detail
                )
            }
            totalFiles += listing.entries.count
            directories.append(
                OperationDirectoryListing(
                    deviceID: identifier,
                    name: name,
                    files: listing.entries.sorted { $0.name < $1.name }
                )
            )
        }

        var operations: [SyncOperation] = []
        var invalidFileCount = 0
        var invalidOperationNames = Set<String>()
        var pendingDownloadCount = 0
        var retryableReadFailures = 0
        var retryableOperationPaths = Set<String>()
        for directory in directories {
            try Task.checkCancellation()
            let relativeDirectory = "\(CloudSyncFolderLayout.operationsDirectory)/\(directory.name)"
            for entry in directory.files {
                try Task.checkCancellation()
                guard CloudSyncFolderLayout.isSafeLeafName(entry.name),
                      let parsed = SyncOperationFile.parseFileName(entry.name),
                      parsed.deviceID == directory.deviceID
                else {
                    invalidFileCount += 1
                    continue
                }
                let relativePath = "\(relativeDirectory)/\(entry.name)"
                if !entry.isDownloaded {
                    pendingDownloadCount += 1
                    await requestDownload(
                        relativePath: relativePath,
                        requestBudget: &requestBudget
                    )
                    continue
                }
                if let size = entry.byteCount,
                   size <= 0 || size > SyncWireProtocol.maxOperationFileBytes {
                    invalidFileCount += 1
                    invalidOperationNames.insert(entry.name)
                    continue
                }
                let data: Data
                do {
                    data = try await folder.readFile(
                        relativePath: relativePath,
                        maxBytes: SyncWireProtocol.maxOperationFileBytes
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as CloudSyncFolderAccessError {
                    switch error {
                    case .tooLarge, .invalidPath:
                        invalidFileCount += 1
                        invalidOperationNames.insert(entry.name)
                    case .notDownloaded:
                        pendingDownloadCount += 1
                        await requestDownload(
                            relativePath: relativePath,
                            requestBudget: &requestBudget
                        )
                    case .notAuthorized, .unauthorized:
                        throw error
                    case .notFound, .retryable, .other:
                        retryableReadFailures += 1
                        retryableOperationPaths.insert(relativePath)
                    }
                    continue
                } catch {
                    retryableReadFailures += 1
                    retryableOperationPaths.insert(relativePath)
                    continue
                }
                do {
                    if let cached = operationCache[relativePath], cached.data == data {
                        operations.append(cached.operation)
                        continue
                    }
                    if let old = operationCache.removeValue(forKey: relativePath) {
                        operationCacheBytes -= old.data.count
                    }
                    let file = try SyncOperationFile.decode(data, fileName: entry.name)
                    operations.append(file.operation)
                    if operationCache.count < Self.operationCacheEntryLimit,
                       data.count <= Self.operationCacheByteLimit - operationCacheBytes {
                        operationCache[relativePath] = CachedOperation(
                            data: data,
                            operation: file.operation
                        )
                        operationCacheBytes += data.count
                    }
                } catch let error as SyncProtocolError {
                    switch error {
                    case .invalidVersionVector(let detail)
                        where detail == "more than \(SyncWireProtocol.maxVersionVectorDevices) devices":
                        throw CloudSyncAbort(
                            status: .failed,
                            issue: .tooManyDevices,
                            detail: "scan/version-vector-device-limit="
                                + "\(SyncWireProtocol.maxVersionVectorDevices)"
                        )
                    case .limitExceeded:
                        throw CloudSyncAbort(
                            status: .failed,
                            issue: .invalidOperationFiles,
                            detail: "scan/protocol-limit=maxAssetReferencesPerOperation="
                                + "\(SyncWireProtocol.maxAssetReferencesPerOperation)"
                        )
                    default:
                        invalidFileCount += 1
                        invalidOperationNames.insert(entry.name)
                    }
                } catch {
                    invalidFileCount += 1
                    invalidOperationNames.insert(entry.name)
                }
            }
        }

        operations.sort { lhs, rhs in
            if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
            if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
            return lhs.id < rhs.id
        }
        return ScanResult(
            operations: operations,
            invalidFileCount: invalidFileCount,
            invalidOperationNames: invalidOperationNames,
            pendingDownloadCount: pendingDownloadCount,
            retryableReadFailures: retryableReadFailures,
            retryableOperationPaths: retryableOperationPaths
        )
    }

    private func requestDownload(relativePath: String, requestBudget: inout Int) async {
        guard requestBudget > 0 else { return }
        requestBudget -= 1
        try? await folder.requestFileDownload(relativePath: relativePath)
    }

    // MARK: Local assets

    private struct LocalAsset: Sendable {
        let reference: SyncAssetReference
        let relativePath: String
        let fileURL: URL
    }

    private func localAssetReferences(
        snapshot: RepositorySnapshot,
        scope: SyncScope,
        state: inout CloudSyncPersistedState
    ) async -> [LocalAsset] {
        let base = SyncLocalSnapshot(
            favorites: snapshot.favoriteWallpaperIDs,
            pinnedOccurrences: snapshot.pinnedOccurrences,
            occurrences: snapshot.occurrences,
            metadata: snapshot.metadata,
            wallpapers: snapshot.wallpapers,
            stories: snapshot.stories
        )
        let projected = SyncScopeProjection.local(base, scope: scope)
        var referenced = projected.favorites
        referenced.formUnion(projected.occurrences.map(\.wallpaperID))
        referenced.formUnion(projected.metadata.map(\.wallpaperID))
        referenced.formUnion(projected.stories.compactMap(\.associatedWallpaperID))
        referenced.formUnion(projected.pins.map(\.wallpaperID))

        var cache = state.assetDigestCache
        var result: [LocalAsset] = []
        for asset in snapshot.assets.sorted(by: { $0.id < $1.id }) {
            guard scope.includes(asset.kind) else { continue }
            guard scope.includesAllMarkets || referenced.contains(asset.wallpaperID) else {
                continue
            }
            guard let fileURL = await repository.assetURL(for: asset) else { continue }
            let digest: SyncContentDigest
            let byteCount: Int
            if let cached = cache[asset.relativePath],
               let parsed = Self.parseCacheEntry(cached) {
                digest = parsed.digest
                byteCount = parsed.byteCount
            } else {
                guard let hashed = try? CloudSyncContentHashing.digest(ofFileAt: fileURL)
                else {
                    continue
                }
                digest = hashed.digest
                byteCount = hashed.byteCount
                cache[asset.relativePath] = "\(digest.hex):\(byteCount)"
            }
            let reference = SyncAssetReference(
                wallpaperID: asset.wallpaperID,
                kind: asset.kind,
                contentSHA256: digest,
                byteCount: byteCount
            )
            guard reference.isValid else { continue }
            result.append(LocalAsset(
                reference: reference,
                relativePath: asset.relativePath,
                fileURL: fileURL
            ))
        }
        state.assetDigestCache = cache
        return result
    }

    private static func parseCacheEntry(
        _ value: String
    ) -> (digest: SyncContentDigest, byteCount: Int)? {
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let digest = SyncContentDigest(hex: String(parts[0])),
              let byteCount = Int(parts[1]),
              byteCount > 0
        else {
            return nil
        }
        return (digest, byteCount)
    }

    // MARK: Incremental local changes

    private struct IncrementalChange: Sendable {
        let payload: SyncOperationPayload
        let recordUpdates: [(key: String, digest: String)]
        let assetUpdates: [(key: String, digest: String)]
    }

    private func incrementalChanges(
        local: SyncLocalSnapshot,
        scope: SyncScope,
        state: CloudSyncPersistedState
    ) -> [IncrementalChange] {
        let projected = SyncScopeProjection.local(local, scope: scope)
        var changes: [IncrementalChange] = []
        let publishedRecords = state.publishedRecordDigests
        let publishedAssets = state.publishedAssetDigests

        for occurrence in projected.occurrences {
            let key = Self.occurrenceKey(occurrence.id)
            let digest = Self.digest(.occurrence(occurrence))
            guard publishedRecords[key] != digest else {
                continue
            }
            changes.append(IncrementalChange(
                payload: .occurrence(occurrence),
                recordUpdates: [(key, digest)],
                assetUpdates: []
            ))
        }
        for record in projected.metadata {
            let key = Self.metadataKey(record.key)
            let digest = Self.contentDigest(.metadata(record))
            guard publishedRecords[key] != digest,
                  publishedRecords[key] != Self.digest(.metadata(record)) else {
                continue
            }
            changes.append(IncrementalChange(
                payload: .metadata(record),
                recordUpdates: [(key, digest)],
                assetUpdates: []
            ))
        }
        for record in projected.wallpapers {
            let key = Self.wallpaperKey(record.wallpaperID)
            let digest = Self.contentDigest(.wallpaper(record))
            guard publishedRecords[key] != digest,
                  publishedRecords[key] != Self.digest(.wallpaper(record)) else {
                continue
            }
            changes.append(IncrementalChange(
                payload: .wallpaper(record),
                recordUpdates: [(key, digest)],
                assetUpdates: []
            ))
        }
        for story in projected.stories {
            let key = Self.storyKey(story)
            let digest = Self.contentDigest(.story(story))
            guard publishedRecords[key] != digest,
                  publishedRecords[key] != Self.digest(.story(story)) else {
                continue
            }
            changes.append(IncrementalChange(
                payload: .story(story),
                recordUpdates: [(key, digest)],
                assetUpdates: []
            ))
        }

        var pendingAssets: [SyncAssetReference] = []
        for asset in projected.assets {
            let key = Self.assetKey(asset)
            guard publishedAssets[key] != asset.contentSHA256.hex else { continue }
            pendingAssets.append(asset)
        }
        var index = 0
        while index < pendingAssets.count {
            let end = min(index + SyncWireProtocol.maxAssetReferencesPerOperation, pendingAssets.count)
            let chunk = Array(pendingAssets[index..<end])
            changes.append(IncrementalChange(
                payload: .assets(chunk),
                recordUpdates: [],
                assetUpdates: chunk.map {
                    (Self.assetKey($0), $0.contentSHA256.hex)
                }
            ))
            index = end
        }
        return changes
    }

    // MARK: Blob publication

    private func publishBlobs(
        localAssets: [LocalAsset],
        requestBudget: inout Int
    ) async throws -> (
        writtenCount: Int,
        pendingCount: Int,
        pendingDownloadCount: Int
    ) {
        guard !localAssets.isEmpty else { return (0, 0, 0) }
        var written = 0
        var pending = 0
        var pendingDownloadCount = 0
        for asset in localAssets {
            try Task.checkCancellation()
            guard let hashed = try? CloudSyncContentHashing.digest(ofFileAt: asset.fileURL),
                  hashed.digest == asset.reference.contentSHA256,
                  hashed.byteCount == asset.reference.byteCount,
                  let data = try? Data(contentsOf: asset.fileURL, options: .mappedIfSafe)
            else {
                pending += 1
                continue
            }
            let relativePath = CloudSyncFolderLayout.blobPath(
                asset.reference.contentSHA256
            )
            let writeResult: CloudSyncPublicationWriteResult
            do {
                writeResult = try await folder.writePublicationFile(
                    data,
                    relativePath: relativePath
                ) { url in
                    let values: URLResourceValues
                    do {
                        values = try url.resourceValues(forKeys: [.fileSizeKey])
                    } catch {
                        return .unavailable
                    }
                    guard let size = values.fileSize else { return .unavailable }
                    guard size == asset.reference.byteCount else { return .corrupt }
                    let existing: (digest: SyncContentDigest, byteCount: Int)
                    do {
                        guard let hashed = try CloudSyncContentHashing.digest(ofFileAt: url)
                        else {
                            return .unavailable
                        }
                        existing = hashed
                    } catch {
                        return .unavailable
                    }
                    guard existing.digest == asset.reference.contentSHA256,
                          existing.byteCount == asset.reference.byteCount
                    else {
                        return .corrupt
                    }
                    return .exactMatch
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CloudSyncFolderAccessError {
                switch error {
                case .notAuthorized, .unauthorized:
                    throw error
                case .notDownloaded:
                    await requestDownload(
                        relativePath: relativePath,
                        requestBudget: &requestBudget
                    )
                    pendingDownloadCount += 1
                default:
                    break
                }
                pending += 1
                continue
            } catch {
                pending += 1
                continue
            }
            switch writeResult {
            case .written:
                written += 1
            case .matched:
                break
            case .conflict, .deferred, .unsupported:
                pending += 1
            }
        }
        return (written, pending, pendingDownloadCount)
    }


    // MARK: Asset materialization

    private struct MaterializationResult: Sendable {
        let storedCount: Int
        let pendingCount: Int
        let rejectedCount: Int
        let pendingDownloadCount: Int
    }

    private func materializeAssets(
        _ references: [SyncAssetReference],
        state: inout CloudSyncPersistedState,
        requestBudget: inout Int
    ) async throws -> MaterializationResult {
        guard !references.isEmpty else {
            return MaterializationResult(
                storedCount: 0,
                pendingCount: 0,
                rejectedCount: 0,
                pendingDownloadCount: 0
            )
        }
        let blobEntries = try await entries(CloudSyncFolderLayout.blobsDirectory) ?? []
        var blobsByName: [String: CloudSyncFolderEntry] = [:]
        for entry in blobEntries where entry.kind == .file {
            blobsByName[entry.name] = entry
        }
        let ordered = references.sorted {
            Self.materializationCursorKey($0) < Self.materializationCursorKey($1)
        }
        let startIndex: Int
        if let cursor = state.assetMaterializationCursor,
           let nextIndex = ordered.firstIndex(where: {
               Self.materializationCursorKey($0) > cursor
           }) {
            startIndex = nextIndex
        } else {
            startIndex = 0
        }
        let attemptCount = min(
            CloudSyncFolderLayout.maxAssetMaterializationsPerPass,
            ordered.count
        )
        var rejected = Set(state.rejectedAssetKeys)
        var stored = 0
        var pending = 0
        var rejectedCount = 0
        var pendingDownloadCount = 0

        for offset in 0..<attemptCount {
            try Task.checkCancellation()
            let reference = ordered[(startIndex + offset) % ordered.count]
            let cursorKey = Self.materializationCursorKey(reference)
            state.assetMaterializationCursor = cursorKey
            let rejectionKey = "\(reference.id)|\(reference.contentSHA256.hex)"
            if rejected.contains(rejectionKey) {
                rejectedCount += 1
                continue
            }
            let name = SyncAssetBlobNaming.fileName(for: reference.contentSHA256)
            guard let entry = blobsByName[name] else {
                pending += 1
                continue
            }
            let relativePath = CloudSyncFolderLayout.blobPath(reference.contentSHA256)
            if !entry.isDownloaded {
                await requestDownload(relativePath: relativePath, requestBudget: &requestBudget)
                pendingDownloadCount += 1
                pending += 1
                continue
            }
            if let size = entry.byteCount, size != reference.byteCount {
                pending += 1
                continue
            }
            let data: Data
            do {
                data = try await folder.readFile(
                    relativePath: relativePath,
                    maxBytes: max(reference.byteCount, 1)
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as CloudSyncFolderAccessError {
                switch error {
                case .notFound, .retryable, .other:
                    pending += 1
                case .notDownloaded:
                    await requestDownload(relativePath: relativePath, requestBudget: &requestBudget)
                    pendingDownloadCount += 1
                    pending += 1
                case .tooLarge, .invalidPath:
                    rejected.insert(rejectionKey)
                    rejectedCount += 1
                case .notAuthorized, .unauthorized:
                    throw error
                }
                continue
            } catch {
                pending += 1
                continue
            }
            let validated: CloudSyncValidatedAsset
            do {
                validated = try CloudSyncAssetValidation.validate(data: data, reference: reference)
            } catch let error as CloudSyncAssetValidationError {
                switch error {
                case .byteCountMismatch, .digestMismatch:
                    pending += 1
                case .unreadableImage, .unsupportedImageType, .mimeTypeMismatch,
                     .dimensionMismatch, .dimensionsOutOfBounds:
                    rejected.insert(rejectionKey)
                    rejectedCount += 1
                }
                continue
            } catch {
                pending += 1
                continue
            }
            do {
                let storedAsset = try await repository.importSyncAsset(
                    data,
                    reference: reference,
                    fileExtension: validated.fileExtension,
                    accessedAt: now()
                )
                state.publishedAssetDigests[Self.assetKey(reference)] =
                    reference.contentSHA256.hex
                state.assetDigestCache[storedAsset.relativePath] =
                    "\(reference.contentSHA256.hex):\(data.count)"
                stored += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as RepositoryError {
                if case .protectedAsset = error {
                    rejected.insert(rejectionKey)
                    rejectedCount += 1
                } else {
                    throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
                }
            } catch {
                throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
            }
        }
        state.rejectedAssetKeys = Array(rejected).sorted()
        return MaterializationResult(
            storedCount: stored,
            pendingCount: pending,
            rejectedCount: rejectedCount,
            pendingDownloadCount: pendingDownloadCount
        )
    }



    // MARK: Helpers

    private func commit(_ state: CloudSyncPersistedState) throws {
        var normalized = state
        normalized.normalize()
        do {
            try stateStore.save(normalized)
        } catch {
            throw CloudSyncAbort(status: .failed, issue: .repositoryFailure)
        }
        persisted = normalized
    }

    /// Commits pass progress without reverting options the user changed while
    /// this pass was suspended on IO. `setEnabled`/`setScope` run on the same
    /// actor and must always win over a pass's older copy.
    private func commitPassState(_ state: CloudSyncPersistedState) throws {
        var next = state
        next.enabled = persisted.enabled
        next.syncOriginals = persisted.syncOriginals
        next.syncMarket = persisted.syncMarket
        try commit(next)
    }

    private static func result(
        forFolderError error: CloudSyncFolderAccessError,
        folderName: String?
    ) -> CloudSyncPassResult {
        switch error {
        case .notAuthorized, .unauthorized:
            return CloudSyncPassResult(status: .unauthorized, issue: .unauthorized, folderName: folderName)
        case .notFound, .retryable, .notDownloaded:
            // Offline, coordinated-access pressure and not-yet-materialized
            // items keep pending work instead of failing the pass.
            return CloudSyncPassResult(status: .pending, issue: .folderAccess, folderName: folderName)
        case .tooLarge, .invalidPath, .other:
            return CloudSyncPassResult(status: .failed, issue: .folderAccess, folderName: folderName)
        }
    }

    private static func issue(
        scan: ScanResult,
        pendingCount: Int,
        pendingDownloads: Int,
        journalBacklog: Bool,
        rejectedRecords: Int,
        rejectedAssets: Int
    ) -> CloudSyncIssueCode {
        if scan.invalidFileCount > 0 { return .invalidOperationFiles }
        if rejectedRecords > 0 { return .rejectedRecords }
        if rejectedAssets > 0 { return .rejectedAssets }
        if pendingDownloads > 0 { return .pendingDownloads }
        if scan.retryableReadFailures > 0 { return .folderAccess }
        if journalBacklog { return .journalBacklog }
        if pendingCount > 0 { return .pendingAssets }
        return .none
    }


    private static func changeCount(of result: RepositorySyncImportResult) -> Int {
        result.occurrences.inserted + result.occurrences.updated
            + result.metadata.inserted + result.metadata.updated
            + result.wallpapers.inserted + result.wallpapers.updated
            + result.stories.inserted + result.stories.updated
            + result.favoritesAdded + result.favoritesRemoved
            + result.pinsAdded + result.pinsRemoved
    }

    private static func digest(_ payload: SyncOperationPayload) -> String {
        CloudSyncContentHashing.digest(of: payload) ?? ""
    }

    private static func contentRecordKey(_ payload: SyncOperationPayload) -> String? {
        switch payload {
        case .metadata(let record): metadataKey(record.key)
        case .wallpaper(let record): wallpaperKey(record.wallpaperID)
        case .story(let story): storyKey(story)
        default: nil
        }
    }

    // Only the checkpoint comparison strips fetch time; operations and merge
    // ordering continue to carry the original timestamp unchanged.
    private static func contentDigest(_ payload: SyncOperationPayload) -> String {
        let epoch = Date(timeIntervalSince1970: 0)
        let normalized: SyncOperationPayload
        switch payload {
        case .metadata(let record):
            normalized = .metadata(WallpaperMetadataRecord(
                key: record.key, wallpaperID: record.wallpaperID, title: record.title,
                copyright: record.copyright, sourceURL: record.sourceURL,
                originalLocale: record.originalLocale, fetchedAt: epoch,
                contentHash: record.contentHash, variants: record.variants
            ))
        case .wallpaper(let record):
            normalized = .wallpaper(WallpaperRecord(
                source: record.source, wallpaperID: record.wallpaperID,
                canonicalTitle: record.canonicalTitle, copyright: record.copyright,
                sourceURL: record.sourceURL, fetchedAt: epoch, variants: record.variants
            ))
        case .story(let story):
            guard let record = DailyStoryRecord(
                id: story.id, source: story.source, market: story.market, date: story.date,
                associatedWallpaperID: story.associatedWallpaperID, title: story.title,
                headline: story.headline, body: story.body, quickFact: story.quickFact,
                copyright: story.copyright, originalLocale: story.originalLocale,
                sourceURL: story.sourceURL, fetchedAt: epoch, contentHash: story.contentHash,
                sourceFields: story.sourceFields, availability: story.availability
            ) else { return digest(payload) }
            normalized = .story(record)
        default:
            return digest(payload)
        }
        let value = digest(normalized)
        return value.isEmpty ? "" : "content:\(value)"
    }

    private static func occurrenceKey(_ key: OccurrenceKey) -> String {
        "o:\(key.source.rawValue)|\(key.market.rawValue)|\(key.localDate.iso8601)"
    }

    private static func metadataKey(_ key: OccurrenceKey) -> String {
        "m:\(key.source.rawValue)|\(key.market.rawValue)|\(key.localDate.iso8601)"
    }

    private static func wallpaperKey(_ id: WallpaperID) -> String {
        "w:\(id.source.rawValue)|\(id.sourceImageID)"
    }

    private static func storyKey(_ story: DailyStoryRecord) -> String {
        "s:\(SyncStoryKey(story: story).description)"
    }

    private static func assetKey(_ reference: SyncAssetReference) -> String {
        "a:\(reference.wallpaperID.source.rawValue)|\(reference.wallpaperID.sourceImageID)|\(reference.kind.rawValue)"
    }
    private static func materializationCursorKey(_ reference: SyncAssetReference) -> String {
        let source = reference.wallpaperID.source.rawValue
        let image = reference.wallpaperID.sourceImageID
        let kind = reference.kind.rawValue
        return "\(source.utf8.count):\(source)\(image.utf8.count):\(image)"
            + "\(kind.utf8.count):\(kind)\(reference.contentSHA256.hex)"
    }

}

// MARK: - Internal errors

struct CloudSyncAbort: Error {
    let status: CloudSyncPassStatus
    let issue: CloudSyncIssueCode
    var detail: String? = nil
}

// MARK: - Payload classification

extension SyncOperationPayload {
    /// User content (everything except favorite/pin tombstones). Used to decide
    /// whether pre-existing repository content already has a journal baseline.
    var isContentPayload: Bool {
        switch self {
        case .occurrence, .metadata, .wallpaper, .story, .assets:
            return true
        case .favorite, .pin:
            return false
        }
    }
}
