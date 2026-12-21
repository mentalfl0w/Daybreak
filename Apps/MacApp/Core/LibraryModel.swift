import AppKit
import DaybreakCore
import Foundation
import ImageIO
import Observation

// MARK: - Image decoding

/// Bounded thumbnail decoder for the history grid and calendar.
///
/// `ImageAssetLoader` is tuned for one hero image and keeps only four decoded
/// entries. A gallery can show dozens of thumbnails at once, so this loader
/// uses the same ImageIO downsampling rules with a larger bounded cache.
actor LibraryImageLoader {
    private var cache: [String: DecodedImage] = [:]
    private var costs: [String: Int] = [:]
    private var totalCost = 0
    private var insertionOrder: [String] = []
    private let maximumEntries: Int
    private let maximumBytes: Int

    init(maximumEntries: Int = 64, maximumBytes: Int = 128 * 1024 * 1024) {
        self.maximumEntries = max(8, maximumEntries)
        self.maximumBytes = max(0, maximumBytes)
    }

    func image(at url: URL, maxPixelSize: Int) throws -> DecodedImage {
        let boundedSize = max(64, min(maxPixelSize, 8_192))
        let key = "\(url.path)#\(boundedSize)"
        if let cached = cache[key] {
            return cached
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ImageDecodeError.unreadableFile
        }

        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), CGImageSourceGetCount(source) > 0 else {
            throw ImageDecodeError.unsupportedImage
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: boundedSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            throw ImageDecodeError.unsupportedImage
        }

        let decoded = DecodedImage(
            image: NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            ),
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
        insert(decoded, for: key, cost: cgImage.bytesPerRow * cgImage.height)
        return decoded
    }

    private func insert(_ image: DecodedImage, for key: String, cost: Int) {
        guard cost <= maximumBytes else { return }
        insertionOrder.append(key)
        cache[key] = image
        costs[key] = cost
        totalCost += cost
        while insertionOrder.count > maximumEntries || totalCost > maximumBytes {
            let oldest = insertionOrder.removeFirst()
            cache[oldest] = nil
            totalCost -= costs.removeValue(forKey: oldest) ?? 0
        }
    }
}


enum LibraryMarketBuilder {
    static func availableMarkets(snapshot: RepositorySnapshot) -> [Market] {
        let availableImages = snapshot.availableThumbnailIDs
            .union(snapshot.availableOriginalIDs)
        let marketsWithImages = Set(
            snapshot.occurrences
                .filter { availableImages.contains($0.wallpaperID) }
                .map(\.market)
        )
        return BingMarketProfile.catalog.compactMap { profile in
            marketsWithImages.contains(profile.market) ? profile.market : nil
        }
    }
}


enum LibraryCalendarMath {
    /// Monday-first weekday index: `0` is Monday and `6` is Sunday.
    ///
    /// 1970-01-01 (`dayNumber == 0`) was a Thursday, so `+3` aligns the
    /// proleptic Gregorian day number with a Monday-first column.
    static func weekdayIndex(for date: LocalDate) -> Int {
        let raw = (date.dayNumber + 3) % 7
        return raw >= 0 ? raw : raw + 7
    }

    static func leadingBlankCount(in month: TimelineMonth) -> Int {
        guard let first = month.days.first else { return 0 }
        return weekdayIndex(for: first.date)
    }
}

// MARK: - Selection

enum LibrarySelection: Equatable, Sendable {
    case observed(TimelineDay, TodayPayload)
    case observedWithoutPayload(TimelineDay)
    case notRecorded(TimelineDay)
    case beforeObservationStart(TimelineDay)
    case future(TimelineDay)

    var day: TimelineDay {
        switch self {
        case .observed(let day, _),
             .observedWithoutPayload(let day),
             .notRecorded(let day),
             .beforeObservationStart(let day),
             .future(let day):
            return day
        }
    }

    var payload: TodayPayload? {
        if case .observed(_, let payload) = self { return payload }
        return nil
    }
}

enum LibraryLoadState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failed(String)
}
enum LibrarySearchState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failed(String)
}

// MARK: - Model

/// Reads one market's local history through the shared `TodayService`
/// repository. It never creates a second repository and never invents a date,
/// image, story or favorite.
@MainActor
@Observable
final class LibraryModel {
    let service: TodayService
    private(set) var market: Market
    private(set) var availableMarkets: [Market] = []
    private(set) var monthKey: LibraryMonthKey
    private(set) var scope: LibraryScope = .all { didSet { updateVisibleGallery() } }
    private(set) var searchQuery = ""
    private(set) var searchFilter: LibrarySearchFilter = .allMarkets
    private(set) var searchMarket: Market?
    private(set) var searchFavoritesOnly = false
    private(set) var searchYear: Int?
    private(set) var originalsOnly = false { didSet { updateVisibleGallery() } }
    private(set) var verifiedOriginalIDs: Set<WallpaperID> = [] { didSet { updateVisibleGallery() } }
    private(set) var isVerifyingOriginals = false
    private(set) var searchState: LibrarySearchState = .idle
    private(set) var searchResults: [TimelineSearchResult] = [] {
        didSet { searchResultGroups = LibrarySearchResultGroup.groups(from: searchResults) }
    }
    private(set) var searchResultGroups: [LibrarySearchResultGroup] = []
    private(set) var month: TimelineMonth?
    private(set) var galleryItems: [LibraryGalleryItem] = [] { didSet { updateVisibleGallery() } }
    private(set) var visibleGalleryItems: [LibraryGalleryItem] = []
    private(set) var gallerySections: [LibraryGallerySection] = []
    private(set) var selectedDate: LocalDate?
    private(set) var selection: LibrarySelection?
    private(set) var loadState: LibraryLoadState = .idle
    private(set) var isUpdatingFavorite = false
    private(set) var downloadingOriginalKeys: Set<OccurrenceKey> = []
    private(set) var originalDownloadErrors: [OccurrenceKey: String] = [:]
    private(set) var isLoadingSelection = false
    private(set) var message: String?
    private(set) var errorMessage: String?
    private(set) var asOf: LocalDate?
    private(set) var changedPhoto: WallpaperOccurrence?
    private(set) var missingPhotoKey: OccurrenceKey?
    private var missingPhotoWallpaperID: WallpaperID?

    @ObservationIgnored private let now: @Sendable () -> Date
    /// Coalescing hand-off to the one sync controller. Favorites are
    /// synchronized content; the gallery update never waits for folder IO.
    @ObservationIgnored private let noteSyncActivity: @MainActor () -> Void
    @ObservationIgnored private let favoritesDidChange: @MainActor () async -> Void
    @ObservationIgnored private let imageLoader = LibraryImageLoader()
    @ObservationIgnored private(set) var snapshot: RepositorySnapshot?
    @ObservationIgnored private var availableThumbnailIDs: Set<WallpaperID> = []
    @ObservationIgnored private var searchSelectionKey: OccurrenceKey?
    @ObservationIgnored private var searchSelectionWallpaperID: WallpaperID?
    @ObservationIgnored private var timelineSearchIndex: TimelineSearchIndex?
    @ObservationIgnored private var timelineSearchIndexTask: Task<TimelineSearchIndex, Error>?
    @ObservationIgnored private var searchIndexSnapshotVersion: Int?
    @ObservationIgnored private var searchIndexBuildVersion: Int?
    @ObservationIgnored private(set) var searchSnapshotVersion = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var originalFilterTask: Task<Void, Never>?
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var activeRevealID: UUID?
    @ObservationIgnored private var reloadTaskID: UUID?
    @ObservationIgnored private var generation = 0

    init(
        service: TodayService,
        market: Market,
        now: @escaping @Sendable () -> Date = { Date() },
        noteSyncActivity: @escaping @MainActor () -> Void = {},
        favoritesDidChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.service = service
        self.noteSyncActivity = noteSyncActivity
        self.favoritesDidChange = favoritesDidChange
        let profile = BingMarketProfile.profile(for: market)
        self.market = profile?.market ?? market
        self.now = now
        if let profile,
           let today = LocalDate(date: now(), timeZone: profile.timeZone) {
            self.asOf = today
            self.monthKey = LibraryMonthKey(containing: today)
        } else {
            self.asOf = nil
            self.monthKey = LibraryMonthKey(year: 2000, month: 1)
        }
    }

    // MARK: Derived values

    var observedDayCount: Int { galleryItems.count }
    var hasSearchQuery: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var availableSearchYears: [Int] {
        Array(Set(snapshot?.occurrences.map { $0.localDate.year } ?? [])).sorted(by: >)
    }

    func setSearchQuery(_ query: String) {
        guard query != searchQuery else { return }
        searchQuery = query
        scheduleSearch()
    }

    func setSearchFilter(_ filter: LibrarySearchFilter) {
        guard filter != searchFilter else { return }
        searchFilter = filter
        scheduleSearch()
    }

    func setSearchMarket(_ market: Market?) {
        guard searchMarket != market else { return }
        searchMarket = market
        scheduleSearch()
    }

    func setSearchFavoritesOnly(_ favoritesOnly: Bool) {
        guard favoritesOnly != searchFavoritesOnly else { return }
        searchFavoritesOnly = favoritesOnly
        scheduleSearch()
    }

    func setSearchYear(_ year: Int?) {
        guard searchYear != year else { return }
        searchYear = year
        scheduleSearch()
    }

    func setOriginalsOnly(_ enabled: Bool) {
        originalsOnly = enabled
        if enabled {
            verifyOriginals()
        } else {
            originalFilterTask?.cancel()
            originalFilterTask = nil
            verifiedOriginalIDs = []
            isVerifyingOriginals = false
        }
    }

    private func verifyOriginals() {
        originalFilterTask?.cancel()
        verifiedOriginalIDs = []
        isVerifyingOriginals = true
        let ids = Set(galleryItems.lazy.filter(\.hasOriginal).map(\.wallpaperID))
        let repository = service.repository
        originalFilterTask = Task { [weak self] in
            var urls: [(WallpaperID, URL)] = []
            for id in ids {
                guard !Task.isCancelled else { return }
                if let url = await repository.assetURL(kind: .original, for: id) {
                    urls.append((id, url))
                }
            }
            let resolvedURLs = urls
            let valid = await Task.detached(priority: .utility) {
                Set(resolvedURLs.compactMap { id, url in
                    FileManager.default.fileExists(atPath: url.path) ? id : nil
                })
            }.value
            guard !Task.isCancelled, let self, self.originalsOnly else { return }
            self.verifiedOriginalIDs = valid
            self.isVerifyingOriginals = false
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration &+= 1
        let token = searchGeneration
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else {
            searchResults = []
            searchState = .idle
            return
        }
        guard let snapshot else {
            searchResults = []
            searchState = .loading
            return
        }

        let snapshotVersion = searchSnapshotVersion
        let scope = TimelineSearchScope(
            markets: searchFilter == .currentMarket ? [searchMarket ?? market] : [],
            favoritesOnly: searchFavoritesOnly,
            year: searchYear
        )
        searchResults = []
        searchState = .loading
        searchTask = Task { [weak self, snapshot] in
            do {
                try await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                let index = try await self.searchIndex(for: snapshot, version: snapshotVersion)
                try Task.checkCancellation()
                guard self.searchGeneration == token,
                      self.searchSnapshotVersion == snapshotVersion
                else {
                    return
                }
                let results = try await index.search(query: query, scope: scope)
                try Task.checkCancellation()
                guard self.searchGeneration == token,
                      self.searchSnapshotVersion == snapshotVersion
                else {
                    return
                }
                self.searchResults = results
                self.searchState = .ready
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.searchGeneration == token else { return }
                self.searchState = .failed(Self.describe(error))
            }
        }
    }

    private func searchIndex(
        for snapshot: RepositorySnapshot,
        version: Int
    ) async throws -> TimelineSearchIndex {
        if let timelineSearchIndex, searchIndexSnapshotVersion == version {
            return timelineSearchIndex
        }
        if searchIndexBuildVersion != version || timelineSearchIndexTask == nil {
            searchIndexBuildVersion = version
            timelineSearchIndexTask = Task.detached(priority: .userInitiated) {
                try TimelineSearchIndex(cancellableSnapshot: snapshot)
            }
        }
        let buildTask = timelineSearchIndexTask!
        let index = try await buildTask.value
        guard searchSnapshotVersion == version else { return index }
        timelineSearchIndex = index
        searchIndexSnapshotVersion = version
        timelineSearchIndexTask = nil
        searchIndexBuildVersion = nil
        return index
    }

    /// Fields consumed by TimelineSearchIndex, including the source records
    /// retained in each TimelineSearchResult. Asset revisions are separate:
    /// they refresh the image view without rebuilding this index.
    nonisolated private static func searchInputsChanged(
        from previous: RepositorySnapshot?,
        to current: RepositorySnapshot
    ) -> Bool {
        guard let previous else { return true }
        return previous.occurrences != current.occurrences
            || previous.metadata != current.metadata
            || previous.wallpapers != current.wallpapers
            || previous.stories != current.stories
            || previous.favoriteWallpaperIDs != current.favoriteWallpaperIDs
    }

    nonisolated private static func sameSearchResources(
        _ lhs: [CachedImageAsset], _ rhs: [CachedImageAsset]
    ) -> Bool {
        lhs.elementsEqual(rhs) {
            $0.wallpaperID == $1.wallpaperID
                && $0.kind == $1.kind
                && $0.relativePath == $1.relativePath
                && $0.byteCount == $1.byteCount
        }
    }

    private func invalidateSearchIndex(restartSearch: Bool = true) {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration &+= 1
        timelineSearchIndexTask?.cancel()
        timelineSearchIndexTask = nil
        timelineSearchIndex = nil
        searchIndexSnapshotVersion = nil
        searchIndexBuildVersion = nil
        searchSnapshotVersion &+= 1
        searchResults = []
        if hasSearchQuery {
            searchState = .loading
            if restartSearch { scheduleSearch() }
        } else {
            searchState = .idle
        }
    }

    var favoriteImageCount: Int {
        Set(galleryItems.filter(\.isFavorite).map(\.wallpaperID)).count
    }

    /// Favorites are image-level. The favorites scope shows each favorite
    /// image once (its newest occurrence) so the displayed collection matches
    /// the deduplicated favorite-image count instead of repeating the same
    /// image for every date it appeared on.
    private func updateVisibleGallery() {
        let items = originalsOnly ? galleryItems.filter { verifiedOriginalIDs.contains($0.wallpaperID) } : galleryItems
        if scope == .favorites {
            var seen: Set<WallpaperID> = []
            visibleGalleryItems = items.filter { item in
                item.isFavorite && seen.insert(item.wallpaperID).inserted
            }
        } else {
            visibleGalleryItems = items
        }
        gallerySections = LibraryGallerySection.sections(from: visibleGalleryItems)
    }

    var isShowingCurrentMonth: Bool {
        guard let asOf else { return false }
        return monthKey == LibraryMonthKey(containing: asOf)
    }

    var canGoToNextMonth: Bool {
        guard let asOf else { return false }
        return monthKey < LibraryMonthKey(containing: asOf)
    }

    var monthTitle: String {
        monthTitle(in: WallpaperInterfaceLocale.current)
    }

    func monthTitle(in locale: Locale) -> String {
        String(
            format: MacLocalizedString.resolve("%lld年%lld月", locale: locale),
            monthKey.year,
            monthKey.month
        )
    }

    // MARK: Search

    // MARK: Loading

    func load(onAppearance: Bool = false) async {
        while let task = reloadTask {
            await task.value
        }
        // The active reveal performs its own fresh reload. Starting an
        // ordinary appearance reload here would invalidate that request.
        guard activeRevealID == nil else { return }
        await performReload(onAppearance: onAppearance)
    }

    func reload() async {
        await load()
    }

    /// Synchronously switches market and starts a fresh repository read.
    func updateMarket(_ newMarket: Market) {
        let resolved = BingMarketProfile.profile(for: newMarket)?.market ?? newMarket
        guard resolved != market else { return }
        market = resolved
        resetForMarketChange()
        asOf = nil
        if let profile = BingMarketProfile.profile(for: resolved),
           let today = LocalDate(date: now(), timeZone: profile.timeZone) {
            asOf = today
            let currentMonth = LibraryMonthKey(containing: today)
            if monthKey > currentMonth {
                monthKey = currentMonth
            }
            if let selectedDate, selectedDate > today {
                self.selectedDate = nil
            }
        }
        reloadTask?.cancel()
        let taskID = UUID()
        reloadTaskID = taskID
        reloadTask = Task { [weak self] in
            guard let self else { return }
            defer { self.finishReloadTask(id: taskID) }
            await self.performReload()
        }
    }
    private func finishReloadTask(id: UUID) {
        guard reloadTaskID == id else { return }
        reloadTask = nil
        reloadTaskID = nil
    }

    private func resetForMarketChange() {
        generation += 1
        invalidateSearchIndex(restartSearch: false)
        snapshot = nil
        availableThumbnailIDs = []
        galleryItems = []
        month = nil
        selection = nil
        errorMessage = nil
        loadState = .loading
    }

    private func performReload(onAppearance: Bool = false) async {
        guard !Task.isCancelled else { return }

        generation += 1
        let token = generation
        errorMessage = nil
        if loadState == .idle || (galleryItems.isEmpty && month == nil) {
            loadState = .loading
        }
        if case .failed = loadState {
            loadState = .loading
        }

        let profile = BingMarketProfile.profile(for: market)
        let today = profile.flatMap { LocalDate(date: now(), timeZone: $0.timeZone) }
        let canReuse = onAppearance && loadState == .ready && asOf == today && !isLoadingSelection
        asOf = today
        if let today,
           monthKey > LibraryMonthKey(containing: today),
           searchSelectionKey.map({ LibraryMonthKey(containing: $0.localDate) != monthKey }) ?? true {
            monthKey = LibraryMonthKey(containing: today)
        }

        do {
            let repository = service.repository
            let snapshot = await repository.snapshot()
            try Task.checkCancellation()
            guard token == generation else { return }
            let previous = self.snapshot
            let selectedMarket = market
            let key = monthKey
            if canReuse {
                let unchanged = await Task.detached(priority: .userInitiated) { previous == snapshot }.value
                try Task.checkCancellation()
                guard token == generation, !unchanged else { return }
            }
            let derived = try await Task.detached(priority: .userInitiated) {
                let inputsChanged = Self.searchInputsChanged(from: previous, to: snapshot)
                let resourcesChanged = !inputsChanged && (previous.map {
                    !Self.sameSearchResources($0.assets, snapshot.assets)
                        || !Self.sameSearchResources($0.missingAssets, snapshot.missingAssets)
                } ?? false)
                let month = try today.map {
                    try TimelineBuilder.month(
                        year: key.year, month: key.month, market: selectedMarket, asOf: $0, snapshot: snapshot
                    )
                }
                return (
                    markets: LibraryMarketBuilder.availableMarkets(snapshot: snapshot),
                    gallery: LibraryGalleryBuilder.items(snapshot: snapshot, market: selectedMarket),
                    thumbnails: snapshot.availableThumbnailIDs,
                    month: month, inputsChanged: inputsChanged, resourcesChanged: resourcesChanged
                )
            }.value
            try Task.checkCancellation()
            guard token == generation else { return }
            self.snapshot = snapshot
            availableMarkets = derived.markets
            galleryItems = derived.gallery
            availableThumbnailIDs = derived.thumbnails
            if originalsOnly { verifyOriginals() }
            if derived.inputsChanged {
                invalidateSearchIndex()
            } else if derived.resourcesChanged && hasSearchQuery {
                // The search view loads images in a task keyed by wallpaper ID.
                // Re-running the query remounts those rows when the asset
                // revision changes, while retaining the text index and version.
                scheduleSearch()
            }
            if let today {
                // Navigation can change the selected month while the snapshot builds.
                month = monthKey == key ? derived.month : try TimelineBuilder.month(
                    year: monthKey.year, month: monthKey.month,
                    market: market, asOf: today, snapshot: snapshot
                )
                loadState = .ready
            } else {
                month = nil
                let message = profile == nil
                    ? MacLocalizedString.resolve("不支持这个地区，它不在可选的 Bing 地区中。", locale: WallpaperInterfaceLocale.current)
                    : MacLocalizedString.resolve("无法计算该地区的来源日期", locale: WallpaperInterfaceLocale.current)
                loadState = .failed(message)
            }

            if let searchSelectionKey {
                let keyMarket = BingMarketProfile.profile(for: searchSelectionKey.market)?.market
                    ?? searchSelectionKey.market
                if keyMarket == market {
                    guard selectedDate == searchSelectionKey.localDate else { return }
                    switch snapshot.resolvePhoto(
                        key: searchSelectionKey,
                        wallpaperID: searchSelectionWallpaperID
                    ) {
                    case .found(let occurrence):
                        await rebuildSearchSelection(for: occurrence, expectedGeneration: token)
                    case .changed(let occurrence):
                        changedPhoto = occurrence
                    case .missing:
                        missingPhotoKey = searchSelectionKey
                        missingPhotoWallpaperID = searchSelectionWallpaperID
                        message = MacLocalizedString.resolve("这台设备还没有这条记录", locale: WallpaperInterfaceLocale.current)
                    }
                    return
                }
                self.searchSelectionKey = nil
            }

            if let selectedDate, let month {
                if month.days.contains(where: { $0.date == selectedDate }) {
                    await rebuildSelection(for: selectedDate, expectedGeneration: token)
                } else {
                    self.selectedDate = nil
                    selection = nil
                }
            } else {
                selection = nil
                if month == nil {
                    selectedDate = nil
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            loadState = .failed(MacLocalizedString.resolve("无法读取本地历史：\(Self.describe(error))", locale: WallpaperInterfaceLocale.current))
        }
    }

    // MARK: Navigation

    func selectDate(_ date: LocalDate) async {
        searchSelectionKey = nil
        searchSelectionWallpaperID = nil
        let targetMonth = LibraryMonthKey(containing: date)
        if month == nil || monthKey != targetMonth {
            if snapshot == nil || asOf == nil {
                monthKey = targetMonth
                selectedDate = date
                await performReload()
                return
            }
            monthKey = targetMonth
            selection = nil
            guard rebuildMonthFromCachedSnapshot() else { return }
        }

        if selectedDate != date {
            selection = nil
        }
        selectedDate = date
        isLoadingSelection = true
        defer { isLoadingSelection = false }
        await rebuildSelection(for: date)
    }

    func selectGalleryItem(_ occurrence: WallpaperOccurrence) async {
        guard occurrence.market == market else { return }
        await reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID)
    }

    /// External navigation entry for menu commands and window restoration.
    ///
    /// Opens the library at one source-local date, switching the visible month
    /// and loading that day's cached payload. The date is never adjusted to a
    /// nearby observed day.
    func reveal(date: LocalDate) async {
        await selectDate(date)
    }

    /// External navigation entry that also switches market before opening the
    /// requested date.
    func reveal(date: LocalDate, market newMarket: Market) async {
        let resolved = BingMarketProfile.profile(for: newMarket)?.market ?? newMarket
        guard resolved != market else {
            await selectDate(date)
            return
        }
        reloadTask?.cancel()
        reloadTask = nil
        reloadTaskID = nil
        market = resolved
        resetForMarketChange()
        selectedDate = date
        monthKey = LibraryMonthKey(containing: date)
        asOf = BingMarketProfile.profile(for: resolved)
            .flatMap { LocalDate(date: now(), timeZone: $0.timeZone) }
        await performReload()
    }

    /// Resolve an incoming identity against the local repository without changing
    /// the user's preferred market. A newer request invalidates an older read.
    func reveal(key: OccurrenceKey, wallpaperID: WallpaperID? = nil) async {
        let requestID = UUID()
        activeRevealID = requestID
        defer {
            if activeRevealID == requestID { activeRevealID = nil }
        }
        reloadTask?.cancel()
        reloadTask = nil
        reloadTaskID = nil
        generation += 1
        let token = generation
        selection = nil
        let current = await service.repository.snapshot()
        guard token == generation, !Task.isCancelled else { return }
        changedPhoto = nil
        if missingPhotoKey != nil { message = nil }
        missingPhotoKey = nil
        missingPhotoWallpaperID = nil
        switch current.resolvePhoto(key: key, wallpaperID: wallpaperID) {
        case .found(let occurrence):
            await reveal(occurrence: occurrence)
        case .changed(let occurrence):
            changedPhoto = occurrence
            if snapshot == nil { await performReload() }
        case .missing:
            missingPhotoKey = key
            missingPhotoWallpaperID = wallpaperID
            message = MacLocalizedString.resolve("这台设备还没有这条记录", locale: WallpaperInterfaceLocale.current)
            if snapshot == nil { await performReload() }
        }
    }

    func retryMissingPhoto() async {
        guard let key = missingPhotoKey else { return }
        let wallpaperID = missingPhotoWallpaperID
        message = nil
        await reveal(key: key, wallpaperID: wallpaperID)
    }

    func dismissChangedPhoto() {
        changedPhoto = nil
    }

    func openChangedPhoto() async {
        guard let occurrence = changedPhoto else { return }
        changedPhoto = nil
        await reveal(occurrence: occurrence)
    }

    /// Search results identify one stored occurrence, including its source,
    /// market and source-local date.
    func reveal(occurrence: WallpaperOccurrence) async {
        reloadTask?.cancel()
        reloadTask = nil
        reloadTaskID = nil
        let resolvedMarket = BingMarketProfile.profile(for: occurrence.market)?.market
            ?? occurrence.market
        if resolvedMarket != market {
            market = resolvedMarket
            // A global search is independent of the browsing market. Keep its
            // results mounted; only a current-market query needs a new scope.
            if searchFilter == .currentMarket && searchMarket == nil {
                scheduleSearch()
            }
            selection = nil
        }
        searchSelectionKey = occurrence.id
        searchSelectionWallpaperID = occurrence.wallpaperID
        selectedDate = occurrence.localDate
        monthKey = LibraryMonthKey(containing: occurrence.localDate)
        asOf = BingMarketProfile.profile(for: resolvedMarket)
            .flatMap { LocalDate(date: now(), timeZone: $0.timeZone) }
        await performReload()
    }

    func goToPreviousMonth() {
        moveMonth(to: monthKey.adding(months: -1))
    }

    func goToNextMonth() {
        guard canGoToNextMonth else { return }
        moveMonth(to: monthKey.adding(months: 1))
    }

    func goToCurrentMonth() {
        guard let asOf else { return }
        moveMonth(to: LibraryMonthKey(containing: asOf))
    }

    /// Opens a concrete month selected from integrated yearly statistics.
    /// Future months are rejected instead of presenting unobserved dates as
    /// empty records.
    func goToMonth(year: Int, month: Int) {
        guard (1...12).contains(month), year > 0, let asOf else { return }
        let key = LibraryMonthKey(year: year, month: month)
        guard key <= LibraryMonthKey(containing: asOf) else { return }
        moveMonth(to: key)
    }

    private func moveMonth(to key: LibraryMonthKey) {
        guard let snapshot, let asOf else { return }
        if let selectedDate, LibraryMonthKey(containing: selectedDate) != key {
            searchSelectionKey = nil
        }
        do {
            let newMonth = try TimelineBuilder.month(
                year: key.year,
                month: key.month,
                market: market,
                asOf: asOf,
                snapshot: snapshot
            )
            monthKey = key
            month = newMonth
            if let selectedDate,
               !newMonth.days.contains(where: { $0.date == selectedDate }) {
                self.selectedDate = nil
                selection = nil
            }
        } catch {
            errorMessage = MacLocalizedString.resolve("无法生成 \(key.year)年\(key.month)月 的日历：\(Self.describe(error))", locale: WallpaperInterfaceLocale.current)
        }
    }

    @discardableResult
    private func rebuildMonthFromCachedSnapshot() -> Bool {
        guard let snapshot, let asOf else { return false }
        do {
            month = try TimelineBuilder.month(
                year: monthKey.year,
                month: monthKey.month,
                market: market,
                asOf: asOf,
                snapshot: snapshot
            )
            return true
        } catch {
            errorMessage = MacLocalizedString.resolve("无法生成该月日历：\(Self.describe(error))", locale: WallpaperInterfaceLocale.current)
            return false
        }
    }

    // MARK: Selection

    private func rebuildSelection(
        for date: LocalDate,
        expectedGeneration: Int? = nil
    ) async {
        guard let month,
              let day = month.days.first(where: { $0.date == date })
        else {
            selection = nil
            return
        }

        switch day.state {
        case .observed:
            let payload = await service.cachedPayload(for: day.id)
            if Task.isCancelled { return }
            if let expectedGeneration, expectedGeneration != generation { return }
            guard selectedDate == date, market == day.market else { return }
            if let payload {
                selection = .observed(day, payload)
            } else {
                selection = .observedWithoutPayload(day)
            }
        case .notRecorded:
            selection = .notRecorded(day)
        case .beforeObservationStart:
            selection = .beforeObservationStart(day)
        case .future:
            selection = .future(day)
        }
    }

    private func rebuildSearchSelection(
        for occurrence: WallpaperOccurrence,
        expectedGeneration: Int? = nil
    ) async {
        let resolvedMarket = BingMarketProfile.profile(for: occurrence.market)?.market ?? occurrence.market
        guard resolvedMarket == market,
              selectedDate == occurrence.localDate,
              searchSelectionKey == occurrence.id,
              let snapshot,
              case .found(let storedOccurrence) = snapshot.resolvePhoto(
                  key: occurrence.id,
                  wallpaperID: occurrence.wallpaperID
              )
        else {
            return
        }

        // Without a Bing profile, the source date is only an anchor for
        // classifying this exact stored day; it is not presented as market today.
        let detailAsOf = max(asOf ?? storedOccurrence.localDate, storedOccurrence.localDate)
        let day = TimelineBuilder.day(
            for: storedOccurrence.localDate,
            market: storedOccurrence.market,
            asOf: detailAsOf,
            source: storedOccurrence.source,
            snapshot: snapshot,
            wallpaperID: storedOccurrence.wallpaperID
        )
        guard day.content?.occurrence.id == storedOccurrence.id else { return }
        if let expectedGeneration, expectedGeneration != generation { return }

        selection = nil
        isLoadingSelection = true
        defer { isLoadingSelection = false }

        let payload = await service.cachedPayload(
            for: storedOccurrence.id,
            wallpaperID: storedOccurrence.wallpaperID
        )
        if Task.isCancelled { return }
        if let expectedGeneration, expectedGeneration != generation { return }
        guard selectedDate == storedOccurrence.localDate,
              market == resolvedMarket,
              searchSelectionKey == storedOccurrence.id,
              searchSelectionWallpaperID == storedOccurrence.wallpaperID
        else {
            return
        }
        if let payload {
            selection = .observed(day, payload)
        } else {
            selection = .observedWithoutPayload(day)
        }
    }

    // MARK: Original downloads

    func isDownloadingOriginal(for payload: TodayPayload) -> Bool {
        downloadingOriginalKeys.contains(payload.key)
    }

    func originalDownloadError(for payload: TodayPayload) -> String? {
        originalDownloadErrors[payload.key]
    }

    func downloadOriginal(for payload: TodayPayload) async -> Bool {
        let key = payload.key
        guard downloadingOriginalKeys.insert(key).inserted else { return false }
        originalDownloadErrors[key] = nil
        defer { downloadingOriginalKeys.remove(key) }

        do {
            _ = try await service.downloadOriginal(for: payload)
            await reload()
            return !Task.isCancelled
        } catch is CancellationError {
            return false
        } catch {
            originalDownloadErrors[key] = Self.describe(error)
            return false
        }
    }

    // MARK: Favorites

    func setScope(_ scope: LibraryScope) {
        self.scope = scope
    }

    func toggleFavorite(_ wallpaperID: WallpaperID) async {
        guard !isUpdatingFavorite else { return }
        isUpdatingFavorite = true
        errorMessage = nil
        defer { isUpdatingFavorite = false }

        do {
            let repository = service.repository
            let wasFavorite = await repository.favoriteWallpaperIDs().contains(wallpaperID)
            let changed = try await repository.setFavorite(
                wallpaperID,
                isFavorite: !wasFavorite
            )
            if changed {
                // Favorites are synchronized content; hand the change to the
                // one coalescing controller without blocking the gallery
                // update below.
                noteSyncActivity()
            }
            message = wasFavorite
                ? MacLocalizedString.resolve("已取消收藏。收藏按图片记录，同一图片的其他日期也已同步更新。", locale: WallpaperInterfaceLocale.current)
                : MacLocalizedString.resolve("已收藏这张图片。收藏按图片计算，不会因跨日期或跨地区重复计数。", locale: WallpaperInterfaceLocale.current)
            await performReload()
            if changed { await favoritesDidChange() }
        } catch {
            errorMessage = MacLocalizedString.resolve("收藏状态未能保存：\(Self.describe(error))", locale: WallpaperInterfaceLocale.current)
        }
    }

    func dismissMessages() {
        message = nil
        errorMessage = nil
        missingPhotoKey = nil
        missingPhotoWallpaperID = nil
    }

    // MARK: Images

    func image(at url: URL?, maxPixelSize: Int) async -> NSImage? {
        guard let url else { return nil }
        return try? await imageLoader.image(at: url, maxPixelSize: maxPixelSize).image
    }

    func galleryImage(
        for item: LibraryGalleryItem,
        maxPixelSize: Int = 480
    ) async -> NSImage? {
        guard item.hasThumbnail else { return nil }
        guard let url = await thumbnailURL(for: item.wallpaperID) else { return nil }
        return await image(at: url, maxPixelSize: maxPixelSize)
    }
    func searchThumbnail(
        for wallpaperID: WallpaperID,
        maxPixelSize: Int = 480
    ) async -> NSImage? {
        guard availableThumbnailIDs.contains(wallpaperID) else { return nil }
        return await image(at: await thumbnailURL(for: wallpaperID), maxPixelSize: maxPixelSize)
    }

    func calendarImage(
        for day: TimelineDay,
        maxPixelSize: Int = 200
    ) async -> NSImage? {
        guard day.content?.thumbnailCached == true else { return nil }
        guard let url = await thumbnailURL(for: day.content?.wallpaperID) else { return nil }
        return await image(at: url, maxPixelSize: maxPixelSize)
    }

    func detailImage(
        for payload: TodayPayload,
        maxPixelSize: Int = 2_560
    ) async -> NSImage? {
        await image(
            at: payload.originalURL ?? payload.thumbnailURL,
            maxPixelSize: maxPixelSize
        )
    }

    private func thumbnailURL(for wallpaperID: WallpaperID?) async -> URL? {
        guard let wallpaperID else { return nil }
        let repository = service.repository
        return await repository.assetURL(kind: .thumbnail, for: wallpaperID)
    }

    // MARK: Helpers

    private static func describe(_ error: Error) -> String {
        AppErrorCopy.describe(error)
    }
}
