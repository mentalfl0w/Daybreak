import DaybreakCore
import Foundation
import Observation

enum TimelineLoadState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failed
}

/// Content prepared for the crop/preview surface. The view turns this into the
/// preview module's request; the model never claims a system wallpaper was set.
struct TimelinePreviewContent: Sendable {
    let displayImageURL: URL
    let originalImageURL: URL?
    let wallpaperID: WallpaperID
    let market: Market
    let date: LocalDate
    let title: String?
    let copyright: String?
    let sourcePageURL: URL?
    let assetUseLease: MobileAssetUseLease?
}

private struct TimelineSnapshotDerivations: Sendable {
    let availableMarkets: [Market]
    let marketRecordedDayCounts: [Market: Int]
    let month: TimelineMonth?
    let galleryCandidates: [TimelineGalleryItem]
    let undatedFavoriteIDs: [WallpaperID]
    let yearMonths: [TimelineYearMonthSummary]
    let monthRecap: TimelineMonthRecapData?
    let yearRecap: TimelineYearRecapData?
    let favoritesRecap: TimelineFavoritesRecapData

    init(
        snapshot: RepositorySnapshot,
        market: Market,
        asOf: LocalDate,
        monthKey: TimelineMonthKey,
        year: Int,
        galleryScope: TimelineGalleryScope,
        recapMarketScope: TimelineRecapMarketScope
    ) {
        availableMarkets = TimelineMarketBuilder.availableMarkets(snapshot: snapshot)
        let latest = OccurrenceIndex.latest(snapshot.occurrences)
        var counts: [Market: Set<LocalDate>] = [:]
        for occurrence in latest where occurrence.localDate <= asOf {
            counts[occurrence.market, default: []].insert(occurrence.localDate)
        }
        marketRecordedDayCounts = counts.mapValues(\.count)
        let builtMonth = try? TimelineBuilder.month(
            year: monthKey.year, month: monthKey.month, market: market,
            asOf: asOf, snapshot: snapshot
        )
        month = builtMonth
        galleryCandidates = TimelineGalleryBuilder.items(
            snapshot: snapshot, market: market, asOf: asOf, scope: galleryScope
        )
        let datedIDs = Set(latest.map(\.wallpaperID))
        undatedFavoriteIDs = snapshot.favoriteWallpaperIDs.subtracting(datedIDs).sorted()
        yearMonths = TimelineYearBuilder.summaries(
            year: year, markets: [market], snapshot: snapshot, asOf: asOf
        )
        let recapMarkets: Set<Market>? = recapMarketScope == .currentMarket ? [market] : nil
        monthRecap = builtMonth.flatMap {
            TimelineRecapBuilder.month(
                monthKey: monthKey, month: $0, snapshot: snapshot,
                asOf: asOf, markets: recapMarkets
            )
        }
        yearRecap = TimelineRecapBuilder.year(
            year: year, snapshot: snapshot, asOf: asOf, markets: recapMarkets
        )
        favoritesRecap = TimelineRecapBuilder.favorites(snapshot: snapshot, asOf: asOf)
    }
}

/// Observable state for one scene's timeline.
///
/// The model owns calendar navigation and the selected date/occurrence for a
/// single window. It reads the shared process-wide store and never creates a
/// repository, so two windows and an App Intent cannot open independent
/// writers.
@MainActor
@Observable
final class TimelineModel {
    // MARK: Dependencies

    @ObservationIgnored private let store: any TimelineDataStore
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let imageLoader: TimelineImageLoader

    // MARK: Published state

    private(set) var market: Market
    private(set) var asOf: LocalDate
    private(set) var firstObservedDate: LocalDate?
    private(set) var monthKey: TimelineMonthKey
    private(set) var displayYear: Int
    private(set) var display: TimelineCalendarDisplay = .month
    private(set) var section: TimelineSection = .calendar
    private(set) var galleryScope: TimelineGalleryScope = .all
    private(set) var originalsOnly = false
    private(set) var isCheckingOriginals = false
    private(set) var recapScope: TimelineRecapScope = .month
    var annualRecapReturnYear: Int?
    private(set) var recapMarketScope: TimelineRecapMarketScope = .allMarkets
    private(set) var month: TimelineMonth?
    private(set) var yearMonths: [TimelineYearMonthSummary] = []
    private(set) var galleryItems: [TimelineGalleryItem] = []
    private(set) var galleryMonths: [TimelineGalleryMonth] = []
    private(set) var undatedFavoriteCount = 0
    private(set) var undatedFavoriteIDs: [WallpaperID] = []
    private(set) var visibleUndatedFavoriteIDs: [WallpaperID] = []
    private(set) var marketRecordedDayCounts: [Market: Int] = [:]
    private(set) var availableMarkets: [Market] = []
    private(set) var selectedDate: LocalDate?
    var selectedGalleryDate: LocalDate? {
        guard case .occurrence(let key) = detailTarget,
              let detail, detail.key == key,
              selectedDate == key.localDate else { return nil }
        return key.localDate
    }
    private(set) var detail: TimelineDayDetail?
    private(set) var pastOccurrences: [WallpaperOccurrence] = []
    private(set) var monthRecap: TimelineMonthRecapData?
    private(set) var yearRecap: TimelineYearRecapData?
    private(set) var favoritesRecap: TimelineFavoritesRecapData?
    private(set) var loadState: TimelineLoadState = .idle
    private(set) var isRefreshing = false
    private(set) var error: TimelineFailure?
    private(set) var assetError: TimelineFailure?
    private(set) var banner: TimelineBanner?
    private(set) var favoriteUpdates: Set<WallpaperID> = []
    private(set) var assetRequests: Set<WallpaperID> = []
    private(set) var isPreparingPreview = false
    private(set) var hasLoadedOnce = false
    /// Increments whenever cached assets may have changed, so thumbnail views
    /// can retry after a download or cache cleanup.
    private(set) var imageRevision = 0
    /// Changes when searchable snapshot content changes.
    private(set) var searchSnapshotRevision = 0

    // MARK: Private state

    @ObservationIgnored private var snapshot: RepositorySnapshot?
    @ObservationIgnored private var snapshotMarket: Market?
    @ObservationIgnored private var detailTarget: TimelineDetailTarget?
    @ObservationIgnored private var detailWallpaperID: WallpaperID?
    var changedPhoto: WallpaperOccurrence?
    var missingPhoto: (key: OccurrenceKey, wallpaperID: WallpaperID?, origin: DaybreakPhotoOrigin?)? {
        didSet { missingRequestVersion &+= 1 }
    }
    @ObservationIgnored private var missingRequestVersion = 0
    @ObservationIgnored private var reloadGeneration = 0
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var changedPhotoOrigin: DaybreakPhotoOrigin?
    @ObservationIgnored private var lastObservedRevision = -1
    @ObservationIgnored private var lastEvictionRevision: UInt64 = 0
    @ObservationIgnored private var favoriteOverrides: [WallpaperID: Bool] = [:]
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var originalsTask: Task<Void, Never>?
    @ObservationIgnored private var galleryCandidates: [TimelineGalleryItem] = []
    var activeViewerCollection: [MemoryGalleryItem] = []
    var readingAnchor: String?
    @ObservationIgnored private var searchIndex: TimelineSearchIndex?
    @ObservationIgnored private var searchIndexRevision: Int?
    @ObservationIgnored private var searchIndexTask: Task<TimelineSearchIndex, Error>?
    @ObservationIgnored private var searchIndexTaskRevision: Int?

    private static let earliestYear = 2009

    init(
        store: any TimelineDataStore,
        now: @escaping @Sendable () -> Date = { Date() },
        imageLoader: TimelineImageLoader = .shared
    ) {
        self.store = store
        self.now = now
        self.imageLoader = imageLoader

        let initialMarket = store.selectedMarket
        let profile = BingMarketProfile.profile(for: initialMarket)
        let timeZone = profile?.timeZone ?? .current
        let initialDate = LocalDate(date: now(), timeZone: timeZone)
            ?? LocalDate(year: 2000, month: 1, day: 1)!
        self.market = profile?.market ?? initialMarket
        self.asOf = initialDate
        self.monthKey = TimelineMonthKey(containing: initialDate)
        self.displayYear = initialDate.year
    }

    // MARK: Derived values

    var timeZone: TimeZone {
        BingMarketProfile.profile(for: market)?.timeZone ?? .current
    }

    var canGoToPreviousMonth: Bool {
        monthKey > TimelineMonthKey(year: Self.earliestYear, month: 1)
    }

    var canGoToNextMonth: Bool {
        monthKey < TimelineMonthKey(containing: asOf)
    }

    var canGoToPreviousYear: Bool {
        displayYear > Self.earliestYear
    }

    var canGoToNextYear: Bool {
        displayYear < asOf.year
    }

    var browsableYears: ClosedRange<Int> {
        Self.earliestYear...max(Self.earliestYear, asOf.year)
    }

    func isFavorite(_ wallpaperID: WallpaperID?) -> Bool {
        guard let wallpaperID else { return false }
        if let override = favoriteOverrides[wallpaperID] {
            return override
        }
        return snapshot?.favoriteWallpaperIDs.contains(wallpaperID) ?? false
    }

    func isUpdatingFavorite(_ wallpaperID: WallpaperID?) -> Bool {
        guard let wallpaperID else { return false }
        return favoriteUpdates.contains(wallpaperID)
    }

    func isRequestingAsset(_ wallpaperID: WallpaperID?) -> Bool {
        guard let wallpaperID else { return false }
        return assetRequests.contains(wallpaperID)
    }

    func displayTitle(for key: OccurrenceKey) -> String? {
        guard let snapshot else { return nil }
        if let metadata = snapshot.metadata(for: key), let title = metadata.title {
            return title
        }
        guard let occurrence = snapshot.occurrences.first(where: { $0.id == key }) else {
            return nil
        }
        return snapshot.wallpapers
            .first { $0.wallpaperID == occurrence.wallpaperID }?
            .canonicalTitle
    }

    func wallpaperID(for key: OccurrenceKey) -> WallpaperID? {
        guard let snapshot else { return nil }
        return OccurrenceIndex.latest(snapshot.occurrences)
            .first { $0.id == key }?
            .wallpaperID
    }

    func displayTitle(for wallpaperID: WallpaperID) -> String? {
        guard let snapshot else { return nil }
        return snapshot.wallpapers
            .first { $0.wallpaperID == wallpaperID }?
            .canonicalTitle
    }

    func annualItems(recap: YearlyRecap, locale: Locale) -> [MemoryGalleryItem] {
        guard let snapshot else { return [] }
        let lookup = RepositorySnapshotLookup(snapshot: snapshot)
        return AnnualBentoSelection.candidates(
            snapshot: snapshot, recap: recap,
            markets: recapMarketScope == .currentMarket ? [market] : nil,
            preferredMarket: market
        ).map { occurrence in
            let key = occurrence.id
            let metadata = lookup.metadata(for: key)
            let title = metadata?.wallpaperID == occurrence.wallpaperID
                ? metadata?.title : nil
            return MemoryGalleryItem(
                id: key.description, occurrenceID: key, wallpaperID: occurrence.wallpaperID,
                dateText: TimelinePresentation.fullDate(key.localDate, locale: locale, timeZone: timeZone),
                title: title ?? lookup.firstWallpaper(for: occurrence.wallpaperID)?.canonicalTitle,
                sourceText: TimelinePresentation.marketShortName(for: key.market, in: locale),
                isFavorite: isFavorite(occurrence.wallpaperID)
            )
        }
    }

    // MARK: Loading

    /// Reads the shared repository. Safe on every appearance; older reads never
    /// overwrite a newer one.
    func load() async {
        await reload(pinnedMarket: nil, initial: !hasLoadedOnce)
    }

    func refresh() async {
        await reload(pinnedMarket: nil, initial: false)
    }

    /// Reuse the current snapshot on revisits, but recheck resource versions
    /// when returning to the visible timeline.
    func synchronize(refreshImages: Bool = false) async {
        let profile = BingMarketProfile.profile(for: store.selectedMarket)
        let today = profile.flatMap { LocalDate(date: now(), timeZone: $0.timeZone) }
        guard hasLoadedOnce, lastObservedRevision == store.dataRevision,
              snapshotMarket == profile?.market, market == profile?.market,
              asOf == today, await store.timelineEvictionRevision == lastEvictionRevision else {
            await reload(pinnedMarket: nil, initial: !hasLoadedOnce)
            return
        }
        if refreshImages { imageRevision &+= 1 }
    }

    private func reload(pinnedMarket: Market?, initial: Bool) async {
        reloadGeneration += 1
        let token = reloadGeneration
        isRefreshing = true
        if !hasLoadedOnce {
            loadState = .loading
        }
        if initial {
            error = nil
        }

        let targetMarket = pinnedMarket ?? store.selectedMarket
        guard let profile = BingMarketProfile.profile(for: targetMarket) else {
            fail(.unsupportedMarket, detail: targetMarket.rawValue, token: token)
            return
        }
        guard let today = LocalDate(date: now(), timeZone: profile.timeZone) else {
            fail(.snapshotUnavailable, detail: "source date", token: token)
            return
        }

        do {
            let revisionAtStart = store.dataRevision
            let evictionAtStart = await store.timelineEvictionRevision
            let fresh = try await store.timelineSnapshot()
            try Task.checkCancellation()
            guard token == reloadGeneration else { return }
            let previous = snapshot
            let capturedMonth = monthKey
            let capturedYear = displayYear
            let capturedScope = galleryScope
            let capturedRecapScope = recapMarketScope
            let currentMarket = market
            let appliedMarket = snapshotMarket
            let currentAsOf = asOf
            let preparation = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let searchChanged = previous.map {
                    $0.occurrences != fresh.occurrences
                        || $0.metadata != fresh.metadata
                        || $0.wallpapers != fresh.wallpapers
                        || $0.stories != fresh.stories
                        || $0.favoriteWallpaperIDs != fresh.favoriteWallpaperIDs
                } ?? true
                let unchanged = !initial && !searchChanged
                    && previous?.assets == fresh.assets
                    && previous?.missingAssets == fresh.missingAssets
                    && previous?.firstObservedDate == fresh.firstObservedDate
                    && appliedMarket == profile.market && currentMarket == profile.market
                    && currentAsOf == today
                guard !unchanged else {
                    return (searchChanged, Optional<TimelineSnapshotDerivations>.none)
                }
                let currentMonth = TimelineMonthKey(containing: today)
                let month = initial ? currentMonth : min(capturedMonth, currentMonth)
                let year = initial ? today.year : min(capturedYear, today.year)
                let derived = TimelineSnapshotDerivations(
                    snapshot: fresh, market: profile.market, asOf: today,
                    monthKey: month, year: year, galleryScope: capturedScope,
                    recapMarketScope: capturedRecapScope
                )
                try Task.checkCancellation()
                return (searchChanged, Optional(derived))
            }
            let (searchChanged, derived) = try await withTaskCancellationHandler {
                try await preparation.value
            } onCancel: {
                preparation.cancel()
            }
            try Task.checkCancellation()
            guard token == reloadGeneration else { return }
            lastObservedRevision = revisionAtStart
            lastEvictionRevision = evictionAtStart
            let navigationUnchanged = capturedMonth == monthKey && capturedYear == displayYear
                && capturedScope == galleryScope && capturedRecapScope == recapMarketScope
                && currentMarket == market && currentAsOf == asOf
            apply(
                snapshot: fresh,
                market: profile.market,
                asOf: today,
                initial: initial,
                searchChanged: searchChanged,
                derived: navigationUnchanged ? derived : nil,
                unchanged: navigationUnchanged && derived == nil
            )
            hasLoadedOnce = true
            loadState = .ready
            if missingPhoto == nil { error = nil }
            isRefreshing = false
        } catch is CancellationError {
            if token == reloadGeneration {
                isRefreshing = false
            }
        } catch {
            fail(.snapshotUnavailable, detail: String(describing: error), token: token)
        }
    }

    private func fail(_ kind: TimelineFailureKind, detail: String?, token: Int) {
        guard token == reloadGeneration else { return }
        error = TimelineFailure(kind: kind, detail: detail)
        loadState = .failed
        isRefreshing = false
    }

    private func apply(
        snapshot fresh: RepositorySnapshot,
        market newMarket: Market,
        asOf newAsOf: LocalDate,
        initial: Bool,
        searchChanged: Bool,
        derived: TimelineSnapshotDerivations?,
        unchanged: Bool
    ) {
        let marketChanged = newMarket != market
        let previousTarget = detailTarget
        snapshot = fresh
        snapshotMarket = newMarket
        if searchChanged { invalidateSearchIndex() }
        market = newMarket
        asOf = newAsOf
        firstObservedDate = fresh.firstObservedDate

        let currentMonth = TimelineMonthKey(containing: newAsOf)
        if initial {
            monthKey = currentMonth
            displayYear = newAsOf.year
        } else if monthKey > currentMonth {
            monthKey = currentMonth
        }
        if displayYear > newAsOf.year {
            displayYear = newAsOf.year
        }

        imageRevision &+= 1
        if let derived {
            availableMarkets = derived.availableMarkets
            marketRecordedDayCounts = derived.marketRecordedDayCounts
            month = derived.month
            galleryCandidates = derived.galleryCandidates
            undatedFavoriteIDs = derived.undatedFavoriteIDs
            undatedFavoriteCount = undatedFavoriteIDs.count
            updateGalleryFilter()
            yearMonths = derived.yearMonths
            monthRecap = derived.monthRecap
            yearRecap = derived.yearRecap
            favoritesRecap = derived.favoritesRecap
        } else if !unchanged {
            availableMarkets = TimelineMarketBuilder.availableMarkets(snapshot: fresh)
            rebuildMarketCounts()
            rebuildMonth()
            rebuildGallery()
            rebuildRecaps()
        } else if originalsOnly {
            updateGalleryFilter()
        }

        if marketChanged {
            switch previousTarget {
            case .day(let date):
                detailTarget = .day(date)
                detailWallpaperID = nil
            case .occurrence:
                // An exact browsing target belongs to this window, even if
                // another window changes the shared preferred market.
                break
            case nil:
                detailTarget = nil
            }
        }

        if selectedDate == nil, initial {
            // A useful initial state that is still truthful: today may be
            // unrecorded and then the detail explains exactly that.
            selectedDate = newAsOf
            detailTarget = .day(newAsOf)
        }
        if let selectedDate, selectedDate > newAsOf {
            if case .occurrence = detailTarget {
                // A stored cross-market occurrence may be later than this
                // market's current source-local date.
            } else {
                self.selectedDate = nil
                detailTarget = nil
            }
        }
        if !unchanged { rebuildDetail() }
        favoriteOverrides = favoriteOverrides.filter { id, _ in
            fresh.favoriteWallpaperIDs.contains(id)
                || favoriteUpdates.contains(id)
        }
    }

    private func rebuildMarketCounts() {
        guard let fresh = snapshot else {
            marketRecordedDayCounts = [:]
            return
        }
        var counts: [Market: Set<LocalDate>] = [:]
        for occurrence in OccurrenceIndex.latest(fresh.occurrences) where occurrence.localDate <= asOf {
            counts[occurrence.market, default: []].insert(occurrence.localDate)
        }
        marketRecordedDayCounts = counts.mapValues(\.count)
    }

    func recordedDayCount(for market: Market) -> Int {
        marketRecordedDayCounts[market] ?? 0
    }

    private func rebuildMonth() {
        guard let fresh = snapshot, monthKey.firstDay != nil else {
            month = nil
            return
        }
        month = try? TimelineBuilder.month(
            year: monthKey.year,
            month: monthKey.month,
            market: market,
            asOf: asOf,
            snapshot: fresh
        )
    }

    private func rebuildGallery() {
        guard let fresh = snapshot else {
            galleryItems = []
            galleryMonths = []
            undatedFavoriteCount = 0
            return
        }
        galleryCandidates = TimelineGalleryBuilder.items(
            snapshot: fresh,
            market: market,
            asOf: asOf,
            scope: galleryScope
        )
        let datedIDs = Set(OccurrenceIndex.latest(fresh.occurrences).map(\.wallpaperID))
        undatedFavoriteIDs = fresh.favoriteWallpaperIDs.subtracting(datedIDs).sorted()
        undatedFavoriteCount = undatedFavoriteIDs.count
        updateGalleryFilter()
    }

    private func rebuildRecaps() {
        guard let fresh = snapshot else {
            monthRecap = nil
            yearRecap = nil
            favoritesRecap = nil
            yearMonths = []
            return
        }
        yearMonths = TimelineYearBuilder.summaries(
            year: displayYear,
            markets: [market],
            snapshot: fresh,
            asOf: asOf
        )
        let recapMarkets: Set<Market>? = recapMarketScope == .currentMarket
            ? [market]
            : nil
        if let month {
            monthRecap = TimelineRecapBuilder.month(
                monthKey: monthKey,
                month: month,
                snapshot: fresh,
                asOf: asOf,
                markets: recapMarkets
            )
        } else {
            monthRecap = nil
        }
        yearRecap = TimelineRecapBuilder.year(
            year: displayYear,
            snapshot: fresh,
            asOf: asOf,
            markets: recapMarkets
        )
        favoritesRecap = TimelineRecapBuilder.favorites(
            snapshot: fresh,
            asOf: asOf
        )
    }

    private func rebuildMonthRecap(previousYear: Int) {
        guard let fresh = snapshot else {
            monthRecap = nil
            return
        }
        monthRecap = month.flatMap {
            TimelineRecapBuilder.month(
                monthKey: monthKey, month: $0, snapshot: fresh, asOf: asOf,
                markets: recapMarketScope == .currentMarket ? [market] : nil
            )
        }
        if previousYear != displayYear {
            rebuildYearSummaries()
        }
    }

    private func rebuildDetail() {
        guard let fresh = snapshot, let target = detailTarget else {
            detail = nil
            pastOccurrences = []
            return
        }
        let selectedKey: OccurrenceKey
        switch target {
        case .day(let date):
            selectedKey = OccurrenceKey(source: .bing, market: market, localDate: date)
        case .occurrence(let key):
            selectedKey = key
        }
        if let detailWallpaperID {
            let key = selectedKey
            switch fresh.resolvePhoto(key: key, wallpaperID: detailWallpaperID) {
            case .found:
                break
            case .changed(let replacement):
                detail = nil
                pastOccurrences = []
                changedPhoto = replacement
                return
            case .missing:
                detail = nil
                pastOccurrences = []
                if missingPhoto == nil { missingPhoto = (key, detailWallpaperID, nil) }
                error = TimelineFailure(kind: .dateNotAvailable, detail: key.description)
                return
            }
        }
        detail = TimelineDetailBuilder.detail(
            target: target,
            selectedMarket: market,
            snapshot: fresh,
            asOf: asOf,
            wallpaperID: detailWallpaperID
        )
        if let detail, detail.occurrence != nil {
            if detailWallpaperID == nil {
                detailWallpaperID = detail.wallpaperID
            }
            pastOccurrences = GalleryOccurrenceSelector.onThisDay(
                OccurrenceIndex.latest(fresh.occurrences),
                sourceDate: detail.date,
                preferredMarket: detail.market
            )
        } else {
            pastOccurrences = []
        }
    }
    // MARK: Search

    func search(
        query: String,
        scope: TimelineSearchScope
    ) async throws -> [TimelineSearchResult] {
        try Task.checkCancellation()
        guard let snapshot else { return [] }
        let revision = searchSnapshotRevision
        let index = try await currentSearchIndex(for: snapshot, revision: revision)
        try Task.checkCancellation()
        guard revision == searchSnapshotRevision else {
            throw CancellationError()
        }

        let results = try await index.search(query: query, scope: scope)
        try Task.checkCancellation()
        guard revision == searchSnapshotRevision else {
            throw CancellationError()
        }
        return results
    }

    private func currentSearchIndex(
        for snapshot: RepositorySnapshot,
        revision: Int
    ) async throws -> TimelineSearchIndex {
        if let searchIndex, searchIndexRevision == revision {
            return searchIndex
        }

        let task: Task<TimelineSearchIndex, Error>
        if let searchIndexTask, searchIndexTaskRevision == revision {
            task = searchIndexTask
        } else {
            task = Task.detached(priority: .userInitiated) {
                try TimelineSearchIndex(cancellableSnapshot: snapshot)
            }
            searchIndexTask = task
            searchIndexTaskRevision = revision
        }

        let index = try await task.value
        try Task.checkCancellation()
        guard revision == searchSnapshotRevision else {
            throw CancellationError()
        }
        searchIndex = index
        searchIndexRevision = revision
        if searchIndexTaskRevision == revision {
            searchIndexTask = nil
            searchIndexTaskRevision = nil
        }
        return index
    }

    private func invalidateSearchIndex() {
        searchSnapshotRevision &+= 1
        searchIndexTask?.cancel()
        searchIndexTask = nil
        searchIndexTaskRevision = nil
        searchIndex = nil
        searchIndexRevision = nil
    }

    // MARK: Calendar navigation

    func captureNavigation() -> TimelineNavigationState {
        TimelineNavigationState(
            section: section, display: display, recapScope: recapScope,
            recapMarketScope: recapMarketScope, monthKey: monthKey, displayYear: displayYear,
            galleryScope: galleryScope, originalsOnly: originalsOnly,
            annualRecapReturnYear: annualRecapReturnYear, selectedDate: selectedDate,
            detailTarget: detailTarget, detailWallpaperID: detailWallpaperID,
            readingAnchor: readingAnchor, activeViewerCollection: activeViewerCollection
        )
    }

    func restoreNavigation(_ state: TimelineNavigationState) {
        selectionTask?.cancel()
        clearPhotoNotice()
        section = state.section
        display = state.display
        recapScope = state.recapScope
        recapMarketScope = state.recapMarketScope
        monthKey = state.monthKey
        displayYear = state.displayYear
        galleryScope = state.galleryScope
        originalsOnly = state.originalsOnly
        annualRecapReturnYear = state.annualRecapReturnYear
        selectedDate = state.selectedDate
        detailTarget = state.detailTarget
        detailWallpaperID = state.detailWallpaperID
        readingAnchor = state.readingAnchor
        activeViewerCollection = state.activeViewerCollection
        rebuildMonth()
        rebuildGallery()
        rebuildRecaps()
        rebuildDetail()
    }

    func setSection(_ newSection: TimelineSection) {
        section = newSection
    }

    func setOriginalsOnly(_ enabled: Bool) {
        guard originalsOnly != enabled else { return }
        originalsOnly = enabled
        updateGalleryFilter()
    }

    private func updateGalleryFilter() {
        originalsTask?.cancel()
        guard originalsOnly else {
            isCheckingOriginals = false
            galleryItems = galleryCandidates
            galleryMonths = TimelineGalleryBuilder.months(in: galleryItems)
            visibleUndatedFavoriteIDs = galleryScope == .favorites ? undatedFavoriteIDs : []
            return
        }
        galleryItems = []
        galleryMonths = []
        visibleUndatedFavoriteIDs = []
        isCheckingOriginals = true
        let candidates = galleryCandidates.filter(\.hasOriginal)
        let availableOriginalIDs = snapshot?.availableOriginalIDs ?? []
        let undated = galleryScope == .favorites
            ? undatedFavoriteIDs.filter { availableOriginalIDs.contains($0) }
            : []
        let ids = Set(candidates.map(\.wallpaperID)).union(undated)
        originalsTask = Task { [store] in
            var available: Set<WallpaperID> = []
            for id in ids {
                guard !Task.isCancelled else { return }
                guard let url = await store.timelineAssetURL(kind: .original, wallpaperID: id) else { continue }
                let readable = await Task.detached(priority: .utility) {
                    FileManager.default.isReadableFile(atPath: url.path)
                }.value
                if readable { available.insert(id) }
            }
            guard !Task.isCancelled else { return }
            isCheckingOriginals = false
            galleryItems = candidates.filter { available.contains($0.wallpaperID) }
            galleryMonths = TimelineGalleryBuilder.months(in: galleryItems)
            visibleUndatedFavoriteIDs = undated.filter { available.contains($0) }
        }
    }

    func setGalleryScope(_ scope: TimelineGalleryScope) {
        guard scope != galleryScope else { return }
        galleryScope = scope
        rebuildGallery()
    }

    func setRecapScope(_ scope: TimelineRecapScope) {
        recapScope = scope
    }

    func setRecapMarketScope(_ scope: TimelineRecapMarketScope) {
        guard scope != recapMarketScope else { return }
        recapMarketScope = scope
        rebuildRecaps()
    }

    func setDisplay(_ newDisplay: TimelineCalendarDisplay) {
        display = newDisplay
        if newDisplay == .year {
            displayYear = monthKey.year
            rebuildYearSummaries()
        }
    }

    func goToPreviousMonth() {
        guard canGoToPreviousMonth else { return }
        moveMonth(to: monthKey.adding(months: -1))
    }

    func goToNextMonth() {
        guard canGoToNextMonth else { return }
        moveMonth(to: monthKey.adding(months: 1))
    }

    func goToCurrentMonth() {
        let key = TimelineMonthKey(containing: asOf)
        display = .month
        moveMonth(to: key)
        displayYear = key.year
    }

    func goToMonth(year: Int, month: Int) {
        guard (1...12).contains(month) else { return }
        let key = TimelineMonthKey(year: year, month: month)
        guard key <= TimelineMonthKey(containing: asOf),
              key >= TimelineMonthKey(year: Self.earliestYear, month: 1)
        else { return }
        display = .month
        moveMonth(to: key)
        displayYear = key.year
    }

    func goToPreviousYear() {
        guard canGoToPreviousYear else { return }
        goToYear(displayYear - 1)
    }

    func goToNextYear() {
        guard canGoToNextYear else { return }
        goToYear(displayYear + 1)
    }

    func goToYear(_ year: Int) {
        let clamped = min(max(year, Self.earliestYear), asOf.year)
        displayYear = clamped
        display = .year
        rebuildYearSummaries()
    }

    private func moveMonth(to key: TimelineMonthKey) {
        assetError = nil
        guard key >= TimelineMonthKey(year: Self.earliestYear, month: 1),
              key <= TimelineMonthKey(containing: asOf)
        else { return }
        let previousYear = displayYear
        monthKey = key
        displayYear = key.year
        display = .month
        if let selectedDate,
           TimelineMonthKey(containing: selectedDate) != key {
            self.selectedDate = nil
            detailTarget = nil
            detail = nil
        }
        rebuildMonth()
        rebuildMonthRecap(previousYear: previousYear)
    }

    private func rebuildYearSummaries() {
        guard let fresh = snapshot else {
            yearMonths = []
            return
        }
        yearMonths = TimelineYearBuilder.summaries(
            year: displayYear,
            markets: [market],
            snapshot: fresh,
            asOf: asOf
        )
        yearRecap = TimelineRecapBuilder.year(
            year: displayYear,
            snapshot: fresh,
            asOf: asOf,
            markets: recapMarketScope == .currentMarket ? [market] : nil
        )
    }

    // MARK: Selection

    private func clearPhotoNotice() {
        changedPhoto = nil
        changedPhotoOrigin = nil
        missingPhoto = nil
        if error?.kind == .dateNotAvailable { error = nil }
    }

    @discardableResult
    func selectDate(_ date: LocalDate, recordSelection: Bool = true) -> Bool {
        selectionTask?.cancel()
        guard date <= asOf else { return false }
        clearPhotoNotice()
        assetError = nil
        display = .month
        let key = TimelineMonthKey(containing: date)
        if key != monthKey {
            let previousYear = displayYear
            monthKey = key
            displayYear = key.year
            rebuildMonth()
            rebuildMonthRecap(previousYear: previousYear)
        }
        selectedDate = date
        if detailTarget != .day(date) { readingAnchor = nil }
        detailTarget = .day(date)
        detailWallpaperID = nil
        activeViewerCollection = []
        rebuildDetail()
        if recordSelection {
            recordSelectionIfObserved(
                OccurrenceKey(source: .bing, market: market, localDate: date)
            )
        }
        return true
    }

    func selectGalleryItem(_ item: TimelineGalleryItem) {
        selectionTask?.cancel()
        guard let snapshot,
              case .found = snapshot.resolvePhoto(key: item.key, wallpaperID: item.wallpaperID) else { return }
        clearPhotoNotice()
        assetError = nil
        section = .gallery
        selectedDate = item.date
        let key = TimelineMonthKey(containing: item.date)
        if key != monthKey {
            let previousYear = displayYear
            monthKey = key
            displayYear = key.year
            rebuildMonth()
            rebuildMonthRecap(previousYear: previousYear)
        }
        if detailTarget != .occurrence(item.key) || detailWallpaperID != item.wallpaperID {
            readingAnchor = nil
        }
        detailTarget = .occurrence(item.key)
        detailWallpaperID = item.wallpaperID
        activeViewerCollection = []
        rebuildDetail()
        recordSelectionIfObserved(item.key, wallpaperID: item.wallpaperID)
    }

    func selectMarketOccurrence(_ occurrence: TimelineMarketOccurrence) {
        selectTarget(.occurrence(occurrence.key), wallpaperID: occurrence.wallpaperID)
    }

    func selectTarget(_ target: TimelineDetailTarget, recordSelection: Bool = true, wallpaperID: WallpaperID? = nil) {
        let isArchivedFutureOccurrence: Bool
        switch target {
        case .day(_):
            guard target.date <= asOf else { return }
            isArchivedFutureOccurrence = false
        case .occurrence(let key):
            if key.localDate > asOf {
                guard snapshot?.occurrences.contains(where: { $0.id == key }) == true else {
                    return
                }
                isArchivedFutureOccurrence = true
            } else {
                isArchivedFutureOccurrence = false
            }
        }

        selectionTask?.cancel()
        assetError = nil
        if !isArchivedFutureOccurrence {
            let key = TimelineMonthKey(containing: target.date)
            if key != monthKey {
                let previousYear = displayYear
                monthKey = key
                displayYear = key.year
                rebuildMonth()
                rebuildMonthRecap(previousYear: previousYear)
            }
        }
        selectedDate = target.date
        clearPhotoNotice()
        if detailTarget != target || detailWallpaperID != wallpaperID {
            readingAnchor = nil
        }
        detailTarget = target
        detailWallpaperID = wallpaperID
        rebuildDetail()
        if recordSelection {
            switch target {
            case .day(let date):
                recordSelectionIfObserved(
                    OccurrenceKey(source: .bing, market: market, localDate: date)
                )
            case .occurrence(let key):
                recordSelectionIfObserved(key, wallpaperID: wallpaperID)
            }
        }
    }

    func selectToday() {
        section = .calendar
        display = .month
        _ = selectDate(asOf)
    }

    /// Cross-section hand-off from Today. The request is handled once; the
    /// screen clears it afterwards.
    func open(key: OccurrenceKey, wallpaperID: WallpaperID?, origin: DaybreakPhotoOrigin? = nil) async {
        if snapshot == nil {
            await load()
        }
        guard !Task.isCancelled, let snapshot else { return }
        selectionTask?.cancel()
        changedPhoto = nil
        changedPhotoOrigin = nil
        missingPhoto = nil
        error = nil
        activeViewerCollection = []
        switch snapshot.resolvePhoto(key: key, wallpaperID: wallpaperID) {
        case .found(let occurrence):
            section = .calendar
            display = .month
            selectTarget(.occurrence(key), recordSelection: false, wallpaperID: occurrence.wallpaperID)
            switch origin {
            case .month, .year:
                annualRecapReturnYear = origin == .year ? key.localDate.year : nil
                setRecapMarketScope(.allMarkets)
                setRecapScope(.month)
                setSection(.recap)
            case .favorites:
                annualRecapReturnYear = nil
                setRecapScope(.favorites)
                setSection(.recap)
            default:
                break
            }
        case .changed(let occurrence):
            changedPhoto = occurrence
            changedPhotoOrigin = origin
            prepareOrigin(origin, key: key)
        case .missing:
            missingPhoto = (key, wallpaperID, origin)
            prepareOrigin(origin, key: key)
            error = TimelineFailure(kind: .dateNotAvailable, detail: key.description)
        }
    }

    func acceptChangedPhoto() {
        guard let occurrence = changedPhoto else { return }
        let origin = changedPhotoOrigin
        changedPhoto = nil
        changedPhotoOrigin = nil
        section = .calendar
        display = .month
        selectTarget(.occurrence(occurrence.id), recordSelection: false, wallpaperID: occurrence.wallpaperID)
        prepareOrigin(origin, key: occurrence.id)
    }

    func retryMissingPhoto(ifCurrent: () -> Bool = { true }) async {
        guard let missingPhoto else { return }
        let version = missingRequestVersion
        await refresh()
        guard !Task.isCancelled, version == missingRequestVersion, ifCurrent() else { return }
        await open(key: missingPhoto.key, wallpaperID: missingPhoto.wallpaperID, origin: missingPhoto.origin)
    }

    private func prepareOrigin(_ origin: DaybreakPhotoOrigin?, key: OccurrenceKey) {
        switch origin {
        case .month, .year:
            goToMonth(year: key.localDate.year, month: key.localDate.month)
            annualRecapReturnYear = origin == .year ? key.localDate.year : nil
            setRecapMarketScope(.allMarkets)
            setRecapScope(.month)
            setSection(.recap)
        case .favorites:
            annualRecapReturnYear = nil
            setRecapScope(.favorites)
            setSection(.recap)
        default:
            break
        }
    }

    // MARK: Market

    func setMarket(_ newMarket: Market, preservingTargetDate date: LocalDate? = nil) async {
        let resolved = BingMarketProfile.profile(for: newMarket)?.market ?? newMarket
        guard resolved != market else { return }
        market = resolved
        if let date {
            monthKey = TimelineMonthKey(containing: date)
            displayYear = date.year
        }
        detailTarget = (date ?? selectedDate).map { .day($0) }
        detailWallpaperID = nil
        await store.setSelectedMarket(resolved)
        await reload(pinnedMarket: resolved, initial: false)
        if let date, date <= asOf {
            _ = selectDate(date, recordSelection: false)
        }
    }

    func switchToMarketOfCurrentDetail() async {
        guard let detail, detail.market != market else { return }
        let date = detail.date
        await setMarket(detail.market, preservingTargetDate: date)
    }

    /// Only an observed occurrence becomes Shortcuts' current selection; a
    /// blank calendar cell is not evidence that the source published nothing.
    private func recordSelectionIfObserved(_ key: OccurrenceKey, wallpaperID: WallpaperID? = nil) {
        selectionTask?.cancel()
        guard let snapshot,
              case .found(let occurrence) = snapshot.resolvePhoto(key: key, wallpaperID: wallpaperID)
        else { return }
        selectionTask = Task { [store] in
            guard !Task.isCancelled else { return }
            await store.recordCurrentSelection(key, wallpaperID: occurrence.wallpaperID)
        }
    }

    // MARK: Favorites

    func toggleFavorite(_ wallpaperID: WallpaperID?) async {
        guard let wallpaperID, !favoriteUpdates.contains(wallpaperID) else { return }
        let newValue = !isFavorite(wallpaperID)
        favoriteOverrides[wallpaperID] = newValue
        favoriteUpdates.insert(wallpaperID)
        defer {
            favoriteUpdates.remove(wallpaperID)
        }

        do {
            try await store.timelineSetFavorite(wallpaperID, isFavorite: newValue)
            await reload(pinnedMarket: nil, initial: false)
            favoriteOverrides.removeValue(forKey: wallpaperID)
            showBanner(newValue ? .favorited : .unfavorited)
        } catch {
            favoriteOverrides.removeValue(forKey: wallpaperID)
            self.error = TimelineFailure(
                kind: .favoriteFailed,
                detail: String(describing: error)
            )
        }
    }

    // MARK: Images

    func photoURLs(for id: WallpaperID) async -> (thumbnail: URL?, original: URL?) {
        (thumbnail: await store.timelineAssetURL(kind: .thumbnail, wallpaperID: id),
         original: await store.timelineAssetURL(kind: .original, wallpaperID: id))
    }

    func favoriteItem(_ id: WallpaperID, locale: Locale) -> MemoryGalleryItem? {
        guard let snapshot, snapshot.favoriteWallpaperIDs.contains(id) else { return nil }
        let occurrence = OccurrenceIndex.latest(snapshot.occurrences)
            .filter { $0.wallpaperID == id }
            .sorted { $0.localDate > $1.localDate }.first
        return MemoryGalleryItem(
            id: id.description, occurrenceID: occurrence?.id, wallpaperID: id,
            dateText: occurrence.map {
                TimelinePresentation.fullDate($0.localDate, locale: locale, timeZone: timeZone)
            } ?? MobileLocalizedString.resolve("无日期记录", locale: locale),
            title: occurrence.flatMap { displayTitle(for: $0.id) } ?? displayTitle(for: id),
            sourceText: occurrence.map { TimelinePresentation.marketShortName(for: $0.market, in: locale) },
            isFavorite: true
        )
    }

    func onThisDayItems(for detail: TimelineDayDetail, locale: Locale) -> [MemoryGalleryItem] {
        return pastOccurrences.map { occurrence in
            MemoryGalleryItem(
                id: occurrence.id.description,
                occurrenceID: occurrence.id,
                wallpaperID: occurrence.wallpaperID,
                dateText: TimelinePresentation.fullDate(occurrence.localDate, locale: locale, timeZone: timeZone),
                title: displayTitle(for: occurrence.id),
                sourceText: TimelinePresentation.marketShortName(for: occurrence.market, in: locale),
                isFavorite: isFavorite(occurrence.wallpaperID)
            )
        }
    }

    func viewerItems(locale: Locale) -> [MemoryGalleryItem] {
        guard let detail, let id = detail.wallpaperID else { return [] }
        if activeViewerCollection.contains(where: {
            $0.wallpaperID == id && ($0.occurrenceID == detail.key || $0.occurrences.contains { $0.id == detail.key })
        }) {
            return activeViewerCollection.map { item in
                guard item.wallpaperID == id, item.occurrenceID != detail.key,
                      let alternative = item.occurrences.first(where: { $0.id == detail.key }) else { return item }
                return MemoryGalleryItem(
                    id: item.id, occurrenceID: alternative.id, wallpaperID: item.wallpaperID,
                    dateText: alternative.dateText, title: alternative.title, sourceText: alternative.sourceText,
                    isFavorite: isFavorite(item.wallpaperID), occurrences: item.occurrences
                )
            }
        }
        let candidates: [TimelineGalleryItem] = section == .gallery ? galleryItems : []
        if !candidates.isEmpty, candidates.contains(where: { $0.key == detail.key }) {
            return candidates.map { item in
                MemoryGalleryItem(
                    id: item.key.description, occurrenceID: item.key, wallpaperID: item.wallpaperID,
                    dateText: TimelinePresentation.fullDate(item.date, locale: locale, timeZone: timeZone),
                    title: item.title,
                    sourceText: TimelinePresentation.marketShortName(for: item.market, in: locale),
                    isFavorite: isFavorite(item.wallpaperID)
                )
            }
        }
        return [MemoryGalleryItem(
            id: detail.key.description, occurrenceID: detail.key, wallpaperID: id,
            dateText: TimelinePresentation.fullDate(detail.date, locale: locale, timeZone: timeZone),
            title: detail.title,
            sourceText: TimelinePresentation.marketShortName(for: detail.market, in: locale),
            isFavorite: isFavorite(id)
        )]
    }

    /// Returns the best already-cached local image for a photography surface.
    /// Larger presentation requests prefer the cached original, then fall back
    /// to the thumbnail; no request here downloads or expands cache policy.
    func thumbnail(
        for wallpaperID: WallpaperID?,
        maxPixelSize: CGFloat
    ) async -> TimelineDecodedImage? {
        guard let wallpaperID else { return nil }
        let size = max(64, Int(maxPixelSize.rounded(.up)))
        if size >= 480,
           let url = await store.timelineAssetURL(kind: .original, wallpaperID: wallpaperID),
           let image = try? await imageLoader.image(at: url, maxPixelSize: size) {
            return image
        }
        if let url = await store.timelineAssetURL(kind: .thumbnail, wallpaperID: wallpaperID),
           let image = try? await imageLoader.image(at: url, maxPixelSize: size) {
            return image
        }
        if let url = await store.timelineAssetURL(kind: .original, wallpaperID: wallpaperID) {
            return try? await imageLoader.image(at: url, maxPixelSize: size)
        }
        return nil
    }

    /// Best available local image for the detail hero. Original first, then a
    /// downsample of the cached original behind a thumbnail-only label.
    func detailImage(
        for wallpaperID: WallpaperID?,
        maxPixelSize: CGFloat
    ) async -> TimelineDetailImage? {
        guard let wallpaperID else { return nil }
        let size = max(256, Int(maxPixelSize.rounded(.up)))
        if let url = await store.timelineAssetURL(kind: .original, wallpaperID: wallpaperID),
           let image = try? await imageLoader.image(at: url, maxPixelSize: size) {
            return TimelineDetailImage(image: image, isOriginal: true)
        }
        if let url = await store.timelineAssetURL(kind: .thumbnail, wallpaperID: wallpaperID),
           let image = try? await imageLoader.image(at: url, maxPixelSize: size) {
            return TimelineDetailImage(image: image, isOriginal: false)
        }
        return nil
    }

    /// Ensures a readable original for preview/export. Falls back to the
    /// cached thumbnail only when the original cannot be obtained; the preview
    /// module then labels limited resolution.
    func preparePreview(for day: TimelineDayDetail) async -> TimelinePreviewContent? {
        guard let occurrence = day.occurrence else { return nil }
        let wallpaperID = occurrence.wallpaperID
        guard !isPreparingPreview else { return nil }
        isPreparingPreview = true
        defer { isPreparingPreview = false }
        assetError = nil

        let assetUseLease: MobileAssetUseLease?
        if let mobileStore = store as? MobileStore {
            do {
                assetUseLease = try await mobileStore.acquireAssetUse(for: wallpaperID)
            } catch {
                assetError = TimelineFailure(
                    kind: .assetUnavailable,
                    detail: String(describing: error)
                )
                return nil
            }
        } else {
            assetUseLease = nil
        }

        var originalURL = await store.timelineAssetURL(kind: .original, wallpaperID: wallpaperID)
        if originalURL == nil {
            originalURL = await ensureOriginal(occurrence: occurrence, announce: false)
        }
        let displayURL: URL?
        if let originalURL {
            displayURL = originalURL
        } else {
            displayURL = await store.timelineAssetURL(kind: .thumbnail, wallpaperID: wallpaperID)
        }
        guard !Task.isCancelled else {
            await assetUseLease?.release()
            return nil
        }
        guard let displayURL else {
            await assetUseLease?.release()
            assetError = TimelineFailure(kind: .assetUnavailable, detail: "no local image")
            return nil
        }
        if originalURL != nil {
            await reload(pinnedMarket: nil, initial: false)
        }
        guard !Task.isCancelled else {
            await assetUseLease?.release()
            return nil
        }
        return TimelinePreviewContent(
            displayImageURL: displayURL,
            originalImageURL: originalURL,
            wallpaperID: wallpaperID,
            market: day.market,
            date: day.date,
            title: day.title,
            copyright: day.copyright,
            sourcePageURL: day.metadata?.sourceURL ?? day.wallpaper?.sourceURL,
            assetUseLease: assetUseLease
        )
    }

    /// Explicit user download of the original. Returns `true` only after the
    /// store produced a readable file.
    @discardableResult
    func downloadOriginal(for day: TimelineDayDetail) async -> Bool {
        guard let occurrence = day.occurrence else { return false }
        if await store.timelineAssetURL(kind: .original, wallpaperID: occurrence.wallpaperID) != nil {
            return true
        }
        let url = await ensureOriginal(occurrence: occurrence, announce: true)
        if url != nil {
            await reload(pinnedMarket: nil, initial: false)
            return true
        }
        return false
    }

    private func ensureOriginal(
        occurrence: WallpaperOccurrence,
        announce: Bool
    ) async -> URL? {
        let wallpaperID = occurrence.wallpaperID
        guard !assetRequests.contains(wallpaperID) else { return nil }
        assetRequests.insert(wallpaperID)
        defer { assetRequests.remove(wallpaperID) }
        do {
            let url = try await store.timelineEnsureAsset(
                kind: .original,
                for: occurrence,
                allowNetwork: true
            )
            if announce {
                showBanner(.originalReady)
            }
            return url
        } catch {
            assetError = TimelineFailure(
                kind: .assetUnavailable,
                detail: String(describing: error)
            )
            if announce {
                showBanner(.assetUnavailable)
            }
            return nil
        }
    }

    // MARK: Feedback

    func dismissError() {
        error = nil
    }

    func dismissAssetError() {
        assetError = nil
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
    }

    private func showBanner(_ newBanner: TimelineBanner) {
        bannerTask?.cancel()
        banner = newBanner
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }
}

struct TimelineDetailImage: Sendable {
    let image: TimelineDecodedImage
    let isOriginal: Bool
}
