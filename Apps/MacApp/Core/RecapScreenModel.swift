import AppKit
import DaybreakCore
import Foundation
import Observation

// MARK: - Sections

enum RecapSection: String, CaseIterable, Identifiable, Sendable {
    case monthly
    case yearly
    case favorites

    var id: String { rawValue }

    var title: String {
        title(in: WallpaperInterfaceLocale.current)
    }

    func title(in locale: Locale) -> String {
        switch self {
        case .monthly: return MacLocalizedString.resolve("月度", locale: locale)
        case .yearly: return MacLocalizedString.resolve("年度", locale: locale)
        case .favorites: return MacLocalizedString.resolve("收藏", locale: locale)
        }
    }
}

// MARK: - Destructive actions

enum RecapCleanupAction: Identifiable, Equatable, Sendable {
    case removeFavorite(WallpaperID)

    var id: String {
        switch self {
        case .removeFavorite(let wallpaperID):
            return "remove-favorite:\(wallpaperID.description)"
        }
    }

    var title: String { title(in: WallpaperInterfaceLocale.current) }
    func title(in locale: Locale) -> String {
        MacLocalizedString.resolve("取消这张图片的收藏？", locale: locale)
    }

    var message: String { message(in: WallpaperInterfaceLocale.current) }
    func message(in locale: Locale) -> String {
        MacLocalizedString.resolve("取消收藏后，这张图片不再受收藏保护；之后的缓存清理可能删除缩略图或原图。本机图片信息、介绍以及固定日期/当前壁纸保护不受影响。", locale: locale)
    }

    var confirmLabel: String { confirmLabel(in: WallpaperInterfaceLocale.current) }
    func confirmLabel(in locale: Locale) -> String {
        MacLocalizedString.resolve("取消收藏", locale: locale)
    }
}

// MARK: - Story presentation

/// Mirrors the Today screen's strict story rules: only a matched, available
/// record may expose body text. Unavailable or unmatched records never do.
enum RecapStoryPresentation: Equatable, Sendable {
    case available(StoryText)
    case unavailable(
        reason: StoryUnavailableReason,
        headline: String?,
        copyright: String?,
        sourceURL: URL?
    )
    case unmatched(hasCandidates: Bool)
    case notFetched

    init(
        match: StoryMatch,
        fallbackCopyright: String?,
        fallbackSourceURL: URL?
    ) {
        switch match {
        case .matched(let story, _):
            if story.isAvailable {
                self = .available(StoryText(
                    title: story.title,
                    headline: story.headline,
                    body: story.body,
                    quickFact: story.quickFact,
                    copyright: story.copyright ?? fallbackCopyright,
                    sourceURL: story.sourceURL ?? fallbackSourceURL,
                    locale: story.originalLocale,
                    fetchedAt: story.fetchedAt
                ))
            } else {
                self = .unavailable(
                    reason: Self.reason(for: story.availability),
                    headline: story.headline,
                    copyright: story.copyright ?? fallbackCopyright,
                    sourceURL: story.sourceURL ?? fallbackSourceURL
                )
            }
        case .unavailable(let story):
            self = .unavailable(
                reason: Self.reason(for: story.availability),
                headline: story.headline,
                copyright: story.copyright ?? fallbackCopyright,
                sourceURL: story.sourceURL ?? fallbackSourceURL
            )
        case .unmatched(let failure):
            switch failure {
            case .noCandidate:
                self = .notFetched
            case .imageIdentityMissing, .dateMismatch, .marketMismatch,
                 .imageIdentityConflict, .ambiguousCandidates:
                self = .unmatched(hasCandidates: true)
            }
        }
    }

    private static func reason(for availability: StoryAvailability) -> StoryUnavailableReason {
        switch availability {
        case .available:
            return .emptyContent
        case .unavailable(let reason):
            return reason
        }
    }
}

// MARK: - Errors

enum RecapScreenError: Error, Equatable, LocalizedError, Sendable {
    case clockUnavailable

    var errorDescription: String? {
        description(in: WallpaperInterfaceLocale.current)
    }

    func description(in locale: Locale) -> String {
        switch self {
        case .clockUnavailable:
            return MacLocalizedString.resolve("无法按来源地区换算当前日期，暂不生成回顾。", locale: locale)
        }
    }
}

// MARK: - Screen model

/// Reads recap state from the single shared repository actor and
/// sends every mutation back through that same actor. It never creates another
/// repository and never invents missing days, favorites or stories.
@MainActor
@Observable
final class RecapScreenModel {
    var section: RecapSection = .monthly
    /// The recap screen always renders every locally recorded market and has no
    /// region picker, so this stays `nil` in the app. The setter remains for
    /// model-level tests of source-local date windows; no UI can leave a
    /// filter applied out of sight.
    private(set) var marketFilter: Market?
    private(set) var selectedYear: Int
    private(set) var selectedMonth: Int
    private(set) var asOf: LocalDate?
    private(set) var monthlyRecap: MonthlyRecap?
    private(set) var yearlyRecap: YearlyRecap?
    private(set) var favoriteRecap: FavoriteRecap?
    private(set) var snapshot: RepositorySnapshot?
    private(set) var pendingCleanup: RecapCleanupAction?
    private(set) var isLoading = false
    private(set) var isPerformingAction = false
    private(set) var actionMessage: String?
    private(set) var actionError: String?
    private(set) var loadError: String?

    /// Every catalog market. This is a filter list, not a claim that each
    /// market has distinct or complete provider coverage.
    static let supportedMarkets: [Market] = BingMarketProfile.catalog.map(\.market)

    private let repository: WallpaperRepository
    let now: @Sendable () -> Date
    /// Coalescing hand-off to the one sync controller. Favorite changes are
    /// synchronized content; recap updates never wait for it.
    @ObservationIgnored private let noteSyncActivity: @MainActor () -> Void

    private var didInitializeSelection = false
    private var loadToken = 0
    private var loadedMarket: Market?
    private var loadedMonth: LibraryMonthKey?
    private var loadedAsOf: LocalDate?
    private var thumbnailURLs: [WallpaperID: URL] = [:]
    private var originalURLs: [WallpaperID: URL] = [:]
    private var wallpapersByID: [WallpaperID: WallpaperRecord] = [:]
    private var metadataByKey: [OccurrenceKey: WallpaperMetadataRecord] = [:]
    private var pinnedWallpaperIDs: Set<WallpaperID> = []

    init(
        repository: WallpaperRepository,
        now: @escaping @Sendable () -> Date = { Date() },
        noteSyncActivity: @escaping @MainActor () -> Void = {}
    ) {
        self.repository = repository
        self.now = now
        self.noteSyncActivity = noteSyncActivity

        let reference = LocalDate(date: now(), timeZone: .current)
        self.selectedYear = reference?.year ?? 1970
        self.selectedMonth = reference?.month ?? 1
    }

    // MARK: Derived values

    var marketOptions: [Market] {
        var result = Self.supportedMarkets
        if let marketFilter, !result.contains(marketFilter) {
            result.append(marketFilter)
        }
        guard let snapshot else { return result }
        for market in Set(snapshot.occurrences.map(\.market)).sorted()
        where !result.contains(market) {
            result.append(market)
        }
        return result
    }

    var canGoToNextMonth: Bool {
        guard let asOf else { return false }
        return (selectedYear, selectedMonth) < (asOf.year, asOf.month)
    }

    var canGoToNextYear: Bool {
        guard let asOf else { return false }
        return selectedYear < asOf.year
    }

    var isCurrentMonth: Bool {
        guard let asOf else { return false }
        return selectedYear == asOf.year && selectedMonth == asOf.month
    }

    var isCurrentYear: Bool {
        guard let asOf else { return false }
        return selectedYear == asOf.year
    }

    var isSelectedMonthInFuture: Bool {
        guard let asOf else { return false }
        return (selectedYear, selectedMonth) > (asOf.year, asOf.month)
    }

    var isSelectedYearInFuture: Bool {
        guard let asOf else { return false }
        return selectedYear > asOf.year
    }

    var favoriteImageCount: Int {
        favoriteRecap?.favoriteImageCount ?? snapshot?.favoriteWallpaperIDs.count ?? 0
    }

    var pinnedDateCount: Int {
        snapshot?.pinnedOccurrences.count ?? 0
    }

    /// Images used by currently accessible desktops. In-flight write
    /// reservations are deliberately not counted as visible wallpaper.
    var currentAppliedImageCount: Int {
        snapshot?.appliedWallpapers.count ?? 0
    }

    // MARK: Loading

    func load() async {
        await reload()
    }

    /// Refreshes every recap window from the shared
    /// repository. A newer selection invalidates older in-flight results.
    func reload() async {
        await reload(using: nil)
    }

    func reload(using suppliedSnapshot: RepositorySnapshot?, includeYear: Bool = true) async {
        loadToken += 1
        let token = loadToken
        isLoading = true
        loadError = nil
        defer {
            if token == loadToken { isLoading = false }
        }

        do {
            let snapshot: RepositorySnapshot
            if let suppliedSnapshot {
                snapshot = suppliedSnapshot
            } else {
                snapshot = await repository.snapshot()
            }
            guard !Task.isCancelled else { throw CancellationError() }
            guard let asOf = currentAsOf(snapshot: snapshot) else {
                throw RecapScreenError.clockUnavailable
            }
            guard token == loadToken else { return }

            let sameDay = loadedAsOf == asOf
            self.asOf = asOf
            if !didInitializeSelection {
                selectedYear = asOf.year
                selectedMonth = asOf.month
                didInitializeSelection = true
            } else {
                clampSelection(notAfter: asOf)
            }

            let markets: Set<Market>? = marketFilter.map { Set([$0]) }
            let year = selectedYear
            let month = selectedMonth
            let root = repository.directory
            let key = LibraryMonthKey(year: year, month: month)
            let previous = self.snapshot
            let sameWindow = sameDay && loadedMarket == marketFilter && loadedMonth == key
            let hasRequiredData = !includeYear || yearlyRecap != nil
            let task = Task.detached(priority: .userInitiated) {
                () async throws -> (MonthlyRecap, YearlyRecap?, FavoriteRecap, Presentation?)? in
                let sameSnapshot = previous == snapshot
                if sameSnapshot && sameWindow && hasRequiredData { return nil }
                try Task.checkCancellation()
                let service = RecapService(
                    snapshotProvider: RecapFrozenSnapshotProvider(snapshot: snapshot)
                )
                let monthly = try await service.monthlyRecap(
                    year: year, month: month, asOf: asOf, markets: markets
                )
                try Task.checkCancellation()
                let yearly = includeYear ? try await service.yearlyRecap(
                    year: year, asOf: asOf, markets: markets
                ) : nil
                try Task.checkCancellation()
                let favorites = try await service.favoriteRecap(asOf: asOf, markets: markets)
                try Task.checkCancellation()
                let presentation = sameSnapshot ? nil : Presentation(snapshot: snapshot, root: root)
                return (monthly, yearly, favorites, presentation)
            }
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }

            guard token == loadToken, !Task.isCancelled, let result else { return }
            loadedMarket = marketFilter
            loadedMonth = key
            loadedAsOf = asOf
            self.monthlyRecap = result.0
            self.yearlyRecap = result.1
            self.favoriteRecap = result.2
            if let presentation = result.3 {
                self.snapshot = snapshot
                pinnedWallpaperIDs = presentation.pinned
                wallpapersByID = presentation.wallpapers
                metadataByKey = presentation.metadata
                thumbnailURLs = presentation.thumbnails
                originalURLs = presentation.originals
            }
        } catch is CancellationError {
            // Keep the previously presented data.
        } catch {
            guard token == loadToken else { return }
            loadError = Self.loadDescription(error)
        }

    }

    // MARK: Navigation

    func selectSection(_ section: RecapSection) {
        self.section = section
    }

    func selectMarket(_ market: Market?) async {
        let canonical = market.flatMap { BingMarketProfile.canonicalMarket($0) } ?? market
        guard canonical != marketFilter else { return }
        marketFilter = canonical
        // The previous selection may be a future month/year in the newly
        // selected market (for example Tokyo has already reached the next day).
        // Clamp before querying so the UI never describes a future window as
        // "no local records".
        if let asOf = resolvedAsOf(for: canonical, snapshot: snapshot) {
            clampSelection(notAfter: asOf)
        }
        await reload()
    }

    func showPreviousMonth() async {
        guard selectedYear > 1970 || selectedMonth > 1 else { return }
        if selectedMonth == 1 {
            selectedMonth = 12
            selectedYear -= 1
        } else {
            selectedMonth -= 1
        }
        await reload()
    }

    func showNextMonth() async {
        guard canGoToNextMonth else { return }
        if selectedMonth == 12 {
            selectedMonth = 1
            selectedYear += 1
        } else {
            selectedMonth += 1
        }
        await reload()
    }

    func showPreviousYear() async {
        guard selectedYear > 1970 else { return }
        selectedYear -= 1
        await reload()
    }

    func showNextYear() async {
        guard canGoToNextYear else { return }
        selectedYear += 1
        await reload()
    }

    func goToCurrentMonth() async {
        guard let asOf else { return }
        selectedYear = asOf.year
        selectedMonth = asOf.month
        await reload()
    }

    func goToCurrentYear() async {
        guard let asOf else { return }
        selectedYear = asOf.year
        await reload()
    }

    func openMonth(year: Int, month: Int) async {
        await openMonth(year: year, month: month, using: nil)
    }

    func openMonth(year: Int, month: Int, using snapshot: RepositorySnapshot?, includeYear: Bool = true) async {
        guard (1...12).contains(month), year > 0 else { return }
        section = .monthly
        selectedYear = year
        selectedMonth = month
        didInitializeSelection = true
        await reload(using: snapshot, includeYear: includeYear)
    }

    func openYear(_ year: Int) async {
        guard year > 0 else { return }
        section = .yearly
        selectedYear = year
        didInitializeSelection = true
        await reload()
    }

    // MARK: Favorites

    func isFavorite(_ wallpaperID: WallpaperID) -> Bool {
        snapshot?.favoriteWallpaperIDs.contains(wallpaperID) ?? false
    }

    func reportMissingFavorite() {
        actionMessage = MacLocalizedString.resolve("这台设备没有这张收藏照片", locale: WallpaperInterfaceLocale.current)
    }

    func addFavorite(_ wallpaperID: WallpaperID) async {
        guard !isPerformingAction, !isFavorite(wallpaperID) else { return }
        loadToken += 1
        isPerformingAction = true
        actionMessage = nil
        actionError = nil
        defer { isPerformingAction = false }

        do {
            let changed = try await repository.setFavorite(wallpaperID, isFavorite: true)
            if changed {
                // Favorites are synchronized content; hand the change to the
                // one coalescing controller without delaying the reload.
                noteSyncActivity()
            }
            await reload()
            actionMessage = changed
                ? MacLocalizedString.resolve("已加入收藏。收藏图片不会被自动缓存清理。", locale: WallpaperInterfaceLocale.current)
                : MacLocalizedString.resolve("该图片已在收藏中。", locale: WallpaperInterfaceLocale.current)
        } catch {
            await reload()
            actionError = Self.actionDescription(error, title: MacLocalizedString.resolve("收藏失败", locale: WallpaperInterfaceLocale.current))
        }
    }

    func requestRemoveFavorite(_ wallpaperID: WallpaperID) {
        guard isFavorite(wallpaperID) else { return }
        guard !isPerformingAction else { return }
        actionMessage = nil
        actionError = nil
        pendingCleanup = .removeFavorite(wallpaperID)
    }

    // MARK: Destructive actions

    func cancelPendingCleanup() {
        pendingCleanup = nil
    }

    func confirmPendingCleanup(_ confirmedAction: RecapCleanupAction? = nil) async {
        guard let action = confirmedAction ?? pendingCleanup, !isPerformingAction else { return }
        pendingCleanup = nil
        loadToken += 1
        isPerformingAction = true
        actionMessage = nil
        actionError = nil
        defer { isPerformingAction = false }

        do {
            let message = try await perform(action)
            await reload()
            actionMessage = message
        } catch is CancellationError {
            await reload()
        } catch {
            await reload()
            actionError = Self.actionDescription(error, title: MacLocalizedString.resolve("清理失败", locale: WallpaperInterfaceLocale.current))
        }
    }

    func dismissActionFeedback() {
        actionMessage = nil
        actionError = nil
    }

    private func perform(_ action: RecapCleanupAction) async throws -> String {
        switch action {
        case .removeFavorite(let wallpaperID):
            let changed = try await repository.setFavorite(wallpaperID, isFavorite: false)
            guard changed else { return MacLocalizedString.resolve("该图片已不在收藏中。", locale: WallpaperInterfaceLocale.current) }
            // Removal keeps its delete semantics for sync; the controller
            // coalesces it with any other pending work.
            noteSyncActivity()
            let reasons = await repository.pinReasons(for: wallpaperID)
            if reasons.isEmpty {
                return MacLocalizedString.resolve("已取消收藏；该图片不再受收藏保护，后续缓存清理可能删除其缓存文件。", locale: WallpaperInterfaceLocale.current)
            }
            return MacLocalizedString.resolve("已取消收藏；该图片仍受固定日期或当前壁纸保护。", locale: WallpaperInterfaceLocale.current)
        }
    }

    // MARK: Presentation helpers

    func thumbnailURL(for wallpaperID: WallpaperID) -> URL? {
        thumbnailURLs[wallpaperID]
    }

    func originalURL(for wallpaperID: WallpaperID) -> URL? {
        originalURLs[wallpaperID]
    }

    func protectionReasons(for wallpaperID: WallpaperID) -> Set<PinReason> {
        guard let snapshot else { return [] }
        var reasons: Set<PinReason> = []
        if snapshot.favoriteWallpaperIDs.contains(wallpaperID) { reasons.insert(.favorite) }
        if pinnedWallpaperIDs.contains(wallpaperID) { reasons.insert(.pinnedDate) }
        if snapshot.appliedWallpapers.contains(wallpaperID) { reasons.insert(.currentlyApplied) }
        return reasons
    }

    func title(for wallpaperID: WallpaperID) -> String? {
        wallpapersByID[wallpaperID]?.canonicalTitle
    }

    func title(for occurrence: WallpaperOccurrence) -> String? {
        metadataByKey[occurrence.id]?.title
            ?? wallpapersByID[occurrence.wallpaperID]?.canonicalTitle
    }

    func copyright(for occurrence: WallpaperOccurrence) -> String? {
        metadataByKey[occurrence.id]?.copyright
            ?? wallpapersByID[occurrence.wallpaperID]?.copyright
    }

    func sourceURL(for occurrence: WallpaperOccurrence) -> URL? {
        metadataByKey[occurrence.id]?.sourceURL
            ?? wallpapersByID[occurrence.wallpaperID]?.sourceURL
    }

    func originalLocale(for occurrence: WallpaperOccurrence) -> String? {
        LocalePresentation.determinedLanguageTag(metadataByKey[occurrence.id]?.originalLocale)
    }

    func markets(for day: RecapDay) -> [Market] {
        Set(day.occurrences.map(\.market)).sorted()
    }

    func dayThumbnailURL(for day: RecapDay) -> URL? {
        for occurrence in day.occurrences {
            if let url = thumbnailURL(for: occurrence.wallpaperID) {
                return url
            }
        }
        return nil
    }

    func storyPresentation(for occurrence: WallpaperOccurrence) -> RecapStoryPresentation {
        guard let snapshot else { return .notFetched }
        let match = StoryMatcher.match(
            occurrence: occurrence,
            metadata: metadataByKey[occurrence.id],
            stories: snapshot.stories
        )
        return RecapStoryPresentation(
            match: match,
            fallbackCopyright: copyright(for: occurrence),
            fallbackSourceURL: sourceURL(for: occurrence)
        )
    }

    func eligibleDays(year: Int, month: Int) -> Int? {
        guard let snapshot,
              let firstObservedDate = snapshot.firstObservedDate,
              let asOf,
              let start = LocalDate(year: year, month: month, day: 1),
              let end = LocalDate(
                year: year,
                month: month,
                day: LocalDate.daysInMonth(year: year, month: month)
              )
        else {
            return nil
        }
        let lower = Swift.max(start, firstObservedDate)
        let upper = Swift.min(end, asOf)
        guard let window = LocalDateRange(start: lower, end: upper) else { return 0 }
        return window.dayCount
    }

    func monthCoverage(_ month: RecapMonth) -> Double? {
        guard let eligible = eligibleDays(year: month.year, month: month.month),
              eligible > 0
        else {
            return nil
        }
        return Double(month.observedDays) / Double(eligible)
    }

    func monthEmptyReason(year: Int, month: Int) -> String {
        guard let snapshot else {
            return MacLocalizedString.resolve("尚未读取本地记录。", locale: WallpaperInterfaceLocale.current)
        }
        if let asOf, (year, month) > (asOf.year, asOf.month) {
            return MacLocalizedString.resolve("所选月份晚于当前来源日期（截至 \(asOf.iso8601)），还没有发生，不能据此判断缺失。", locale: WallpaperInterfaceLocale.current)
        }
        guard let firstObservedDate = snapshot.firstObservedDate else {
            return MacLocalizedString.resolve("本机还没有确认第一次记录是哪天，因此不补写任何日期；应用第一次保存记录之前的日期不计入统计。", locale: WallpaperInterfaceLocale.current)
        }
        if let end = LocalDate(
               year: year,
               month: month,
               day: LocalDate.daysInMonth(year: year, month: month)
           ),
           end < firstObservedDate {
            return MacLocalizedString.resolve("这个月早于本机第一次记录（\(firstObservedDate.iso8601)），也就是应用第一次保存记录之前；不计入统计，也不会补造图片。", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("该月没有本机记录。这不代表 Bing 当时没有发布图片：应用可能未运行、未获取该地区内容，或网络请求失败。", locale: WallpaperInterfaceLocale.current)
    }

    func yearEmptyReason(year: Int) -> String {
        guard let snapshot else {
            return MacLocalizedString.resolve("尚未读取本地记录。", locale: WallpaperInterfaceLocale.current)
        }
        if let asOf, year > asOf.year {
            return MacLocalizedString.resolve("所选年份晚于当前来源日期（截至 \(asOf.iso8601)），还没有发生，不能据此判断缺失。", locale: WallpaperInterfaceLocale.current)
        }
        guard let firstObservedDate = snapshot.firstObservedDate else {
            return MacLocalizedString.resolve("本机还没有确认第一次记录是哪天，因此不补写任何月份；应用第一次保存记录之前的月份不计入统计。", locale: WallpaperInterfaceLocale.current)
        }
        if year < firstObservedDate.year {
            return MacLocalizedString.resolve("这一年早于本机第一次记录（\(firstObservedDate.iso8601)），也就是应用第一次保存记录之前；不计入统计，也不会补造月份。", locale: WallpaperInterfaceLocale.current)
        }
        if year == firstObservedDate.year {
            return MacLocalizedString.resolve("本机从 \(firstObservedDate.iso8601) 开始记录；该年此前的日期不计入统计范围。", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("该年没有本机记录。这不代表 Bing 当时没有发布图片：应用可能未运行或未获取内容。", locale: WallpaperInterfaceLocale.current)
    }

    func favoriteEntry(for wallpaperID: WallpaperID) -> FavoriteEntry? {
        favoriteRecap?.entries.first { $0.wallpaperID == wallpaperID }
    }

    func latestOccurrence(for entry: FavoriteEntry) -> WallpaperOccurrence? {
        entry.occurrences.last
    }

    // MARK: Internals

    private func currentAsOf(snapshot: RepositorySnapshot) -> LocalDate? {
        resolvedAsOf(for: marketFilter, snapshot: snapshot)
    }

    /// For one selected market, its catalog time zone bounds the window.
    ///
    /// With no filter, the bound is the latest source-local date among markets
    /// actually observed locally. That keeps an expanded catalog from
    /// declaring an unobserved market's tomorrow as "today". An empty
    /// repository falls back to the catalog maximum as a ceiling; no day is
    /// ever synthesized.
    private func resolvedAsOf(for market: Market?, snapshot: RepositorySnapshot?) -> LocalDate? {
        let instant = now()
        if let market,
           let profile = BingMarketProfile.profile(for: market) {
            return LocalDate(date: instant, timeZone: profile.timeZone)
        }

        let observed = Set(snapshot?.occurrences.map(\.market) ?? [])
        let markets = observed.isEmpty
            ? Set(BingMarketProfile.catalog.map(\.market))
            : observed
        return markets
            .compactMap { observedMarket in
                BingMarketProfile.profile(for: observedMarket)?.timeZone
            }
            .compactMap { LocalDate(date: instant, timeZone: $0) }
            .max()
    }

    /// Keeps the selected window inside dates the source-local clock has
    /// already reached. A past selection is preserved; only a future month or
    /// year is clamped to the current source-local month/year.
    private func clampSelection(notAfter asOf: LocalDate) {
        if selectedYear > asOf.year {
            selectedYear = asOf.year
            selectedMonth = asOf.month
        } else if selectedYear == asOf.year, selectedMonth > asOf.month {
            selectedMonth = asOf.month
        }
    }

    private struct Presentation: Sendable {
        let pinned: Set<WallpaperID>
        var wallpapers: [WallpaperID: WallpaperRecord] = [:]
        var metadata: [OccurrenceKey: WallpaperMetadataRecord] = [:]
        var thumbnails: [WallpaperID: URL] = [:]
        var originals: [WallpaperID: URL] = [:]

        init(snapshot: RepositorySnapshot, root: URL) {
            pinned = Set(snapshot.pinnedOccurrences.lazy.map(\.wallpaperID))
            for record in snapshot.wallpapers { wallpapers[record.wallpaperID] = record }
            for record in snapshot.metadata { metadata[record.key] = record }
            let missing = Set(snapshot.missingAssets.lazy.map(\.id))
            let base = root.standardizedFileURL
            let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
            for asset in snapshot.assets where !missing.contains(asset.id) {
                let url = base.appendingPathComponent(asset.relativePath).standardizedFileURL
                guard url.path.hasPrefix(prefix) else { continue }
                switch asset.kind {
                case .thumbnail: thumbnails[asset.wallpaperID] = url
                case .original: originals[asset.wallpaperID] = url
                }
            }
        }
    }

    private static func loadDescription(_ error: Error) -> String {
        MacLocalizedString.resolve("读取本地回顾数据失败：\(describe(error))", locale: WallpaperInterfaceLocale.current)
    }

    private static func actionDescription(_ error: Error, title: String) -> String {
        String(format: MacLocalizedString.resolve("%@：%@", locale: WallpaperInterfaceLocale.current), title, describe(error))
    }

    private static func describe(_ error: Error) -> String {
        AppErrorCopy.describe(error)
    }
}

// MARK: - Copy

enum RecapCopy {
    static func marketLabel(_ market: Market, in locale: Locale) -> String {
        LocalePresentation.marketName(for: market, in: locale)
    }

    static func marketTag(_ market: Market, in locale: Locale) -> String {
        LocalePresentation.marketTag(for: market, in: locale)
    }

    static func monthTitle(
        year: Int,
        month: Int,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        String(format: MacLocalizedString.resolve("%lld年%lld月", locale: locale), year, month)
    }

    static func dayTitle(
        _ date: LocalDate,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        String(format: MacLocalizedString.resolve("%lld月%lld日", locale: locale), date.month, date.day)
    }

    static func protectionLabel(
        _ reason: PinReason,
        in locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        switch reason {
        case .favorite: return MacLocalizedString.resolve("收藏", locale: locale)
        case .pinnedDate: return MacLocalizedString.resolve("固定日期", locale: locale)
        case .currentlyApplied: return MacLocalizedString.resolve("当前壁纸", locale: locale)
        }
    }

    static func assetKindLabel(
        _ kind: AssetKind,
        in locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        kind == .original
            ? MacLocalizedString.resolve("原图", locale: locale)
            : MacLocalizedString.resolve("缩略图", locale: locale)
    }

    static func coverageStateLabel(
        _ state: CoverageState,
        in locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        switch state {
        case .firstObservedDateUnknown: return MacLocalizedString.resolve("起始日期未知", locale: locale)
        case .noObservation: return MacLocalizedString.resolve("尚无记录", locale: locale)
        case .partial: return MacLocalizedString.resolve("部分日期有记录", locale: locale)
        case .complete: return MacLocalizedString.resolve("每天都有记录", locale: locale)
        }
    }

    static func percentage(
        _ coverage: Double?,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        guard let coverage else { return "—" }
        return coverage.formatted(
            .percent.precision(.fractionLength(0)).locale(locale)
        )
    }

    static func rangeLabel(_ range: LocalDateRange?) -> String {
        guard let range else { return MacLocalizedString.resolve("日期未知", locale: WallpaperInterfaceLocale.current) }
        return String(
            format: MacLocalizedString.resolve("%@ 至 %@", locale: WallpaperInterfaceLocale.current),
            range.start.iso8601,
            range.end.iso8601
        )
    }

    static func favoriteDateRange(_ entry: FavoriteEntry) -> String {
        guard let first = entry.firstObservedDate,
              let latest = entry.latestObservedDate
        else {
            return MacLocalizedString.resolve("无日期记录", locale: WallpaperInterfaceLocale.current)
        }
        if first == latest { return first.iso8601 }
        return "\(first.iso8601) – \(latest.iso8601)"
    }

    static func marketsLabel(_ markets: [Market], in locale: Locale) -> String {
        if markets.isEmpty { return MacLocalizedString.resolve("无地区记录", locale: locale) }
        return LocalePresentation.joined(
            markets.map { marketLabel($0, in: locale) },
            in: locale
        )
    }
}

/// A single immutable snapshot shared by the three recap queries of one
/// refresh, so monthly, yearly and favorite values cannot observe a write in
/// between. The repository actor still owns all reads and writes elsewhere.
private struct RecapFrozenSnapshotProvider: RepositorySnapshotProviding {
    let snapshot: RepositorySnapshot

    func repositorySnapshot() async throws -> RepositorySnapshot {
        snapshot
    }
}
