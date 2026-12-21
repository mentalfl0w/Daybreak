import AppKit
import DaybreakCore
import SwiftUI

/// Monthly, yearly and favorite recaps reconstructed from local records only.
///
/// Missing days are never filled with zero-valued rows, and no story text is
/// presented unless the repository's strict matcher returned an available
/// record for that exact source/market/date and image.
///
/// Layout note: the scroll content is measured against the actual scroll
/// viewport and the card grids derive a fixed column count from that width.
/// The previous implicitly sized adaptive grid could report a width wider than
/// the detail column; the vertical scroll view then centred that content and
/// clipped the leading edge of the first observation card. Explicit column
/// counts and a capped content column keep every card inside the viewport.
struct RecapView: View {
    let model: RecapScreenModel
    @Binding private var favoritePhoto: WallpaperID?
    let preferredMarket: Market?
    let navigationVersion: Int
    @Binding private var annualReturnYear: Int?
    let selectedPhoto: WallpaperOccurrence?
    let onOpenPhoto: (MemoryGalleryItem, [MemoryGalleryItem]) -> Void
    let onSearchYear: (Int) -> Void
    let onOpenOccurrence: (OccurrenceKey, WallpaperID) -> Void
    let onOpenCalendar: () -> Void
    let onOpenGallery: () -> Void
    let onDownloadFavorite: (WallpaperID) async -> Void

    @State private var viewedFavorite: MemoryGalleryItem?
    @State private var viewedFavoriteCollection: [MemoryGalleryItem] = []
    @State private var viewedFavoriteLastID: String?
    @State private var returnYear: Int?
    @State private var returnMonth: Int?
    @State private var viewportWidth: CGFloat = 0
    @State private var viewportHeight: CGFloat?
    @Environment(\.locale) private var locale

    init(
        model: RecapScreenModel,
        favoritePhoto: Binding<WallpaperID?> = .constant(nil),
        preferredMarket: Market? = nil,
        navigationVersion: Int = 0,
        annualReturnYear: Binding<Int?> = .constant(nil),
        selectedPhoto: WallpaperOccurrence? = nil,
        onOpenPhoto: @escaping (MemoryGalleryItem, [MemoryGalleryItem]) -> Void = { _, _ in },
        onSearchYear: @escaping (Int) -> Void = { _ in },
        onOpenOccurrence: @escaping (OccurrenceKey, WallpaperID) -> Void = { _, _ in },
        onOpenCalendar: @escaping () -> Void = {},
        onOpenGallery: @escaping () -> Void = {},
        onDownloadFavorite: @escaping (WallpaperID) async -> Void = { _ in }
    ) {
        self.model = model
        self._favoritePhoto = favoritePhoto
        self.preferredMarket = preferredMarket
        self.navigationVersion = navigationVersion
        self._annualReturnYear = annualReturnYear
        self.selectedPhoto = selectedPhoto
        self.onOpenPhoto = onOpenPhoto
        self.onSearchYear = onSearchYear
        self.onOpenOccurrence = onOpenOccurrence
        self.onOpenCalendar = onOpenCalendar
        self.onOpenGallery = onOpenGallery
        self.onDownloadFavorite = onDownloadFavorite
    }

    var body: some View {
        VStack(spacing: 0) {
            if let loadError = model.loadError {
                loadErrorBanner(loadError)
                Divider()
            }
            content
        }
        .task(id: favoritePhoto) {
            guard let id = favoritePhoto else { return }
            await model.reload()
            guard !Task.isCancelled, favoritePhoto == id,
                  model.loadError == nil, model.snapshot != nil else { return }
            favoritePhoto = nil
            guard let entry = model.favoriteEntry(for: id) else {
                model.reportMissingFavorite()
                return
            }
            let month = model.favoriteRecap?.months.first { $0.imageIDs.contains(entry.wallpaperID) }
            let entries = model.favoriteRecap?.entries.filter { candidate in
                month.map { $0.imageIDs.contains(candidate.wallpaperID) } ?? !candidate.isDated
            } ?? [entry]
            viewedFavoriteCollection = entries.map(favoriteItem)
            viewedFavorite = favoriteItem(entry)
        }
        .onChange(of: navigationVersion) {
            viewedFavorite = nil
            viewedFavoriteCollection = []
        }
        .photoViewerOverlay(item: $viewedFavorite) { item, close in
            FullPhotoViewer(
                items: viewedFavoriteCollection.isEmpty ? [item] : viewedFavoriteCollection,
                initial: item,
                urls: { id in (thumbnail: model.thumbnailURL(for: id), original: model.originalURL(for: id)) },
                isFavorite: { model.isFavorite($0) },
                toggleFavorite: { id in
                    if model.isFavorite(id) { model.requestRemoveFavorite(id) }
                    else { Task { await model.addFavorite(id) } }
                },
                download: item.occurrenceID == nil ? nil : onDownloadFavorite,
                onSelect: { viewedFavoriteLastID = $0.id },
                onClose: close
            )
        }
    }


    // MARK: Content

    private var isLoadingWithoutData: Bool {
        model.isLoading
            && model.monthlyRecap == nil
            && model.yearlyRecap == nil
            && model.favoriteRecap == nil
    }

    @ViewBuilder
    private var content: some View {
        if isLoadingWithoutData {
            loadingState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        sectionContent(width: contentWidth)
                    }
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    viewportWidth = size.width
                    viewportHeight = size.height
                }
                .task(id: "\(model.section)-\(model.isLoading)-\(model.selectedYear)") {
                    guard model.section == .yearly, !model.isLoading, let month = returnMonth else { return }
                    await Task.yield()
                    proxy.scrollTo(AnnualMonthAnchor(year: model.selectedYear, month: month), anchor: .center)
                    returnMonth = nil
                }
            }
        }
    }

    private var sectionMenu: some View {
        Menu {
            Picker("回顾视图", selection: Binding(
                get: { model.section },
                set: { model.selectSection($0) }
            )) {
                ForEach(RecapSection.allCases) { section in
                    Text(verbatim: section.title(in: locale)).tag(section)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if model.section == .favorites {
                Text("收藏图片")
            } else {
                Text(verbatim: model.section.title(in: locale))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .font(.title2.weight(.semibold))
        .fixedSize()
        .frame(minHeight: 32)
        .accessibilityLabel("回顾视图")
        .accessibilityValue(Text(verbatim: model.section.title(in: locale)))
        .help("回顾视图")
    }

    private var horizontalPadding: CGFloat {
        viewportWidth < 760 ? 16 : 24
    }

    private var contentWidth: CGFloat {
        min(max(1, viewportWidth - horizontalPadding * 2), 1_080)
    }

    private func insetContent(_ content: some View) -> some View {
        content
            .frame(maxWidth: 1_080, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    @ViewBuilder
    private func sectionContent(width: CGFloat) -> some View {
        switch model.section {
        case .monthly:
            monthlyContent(width: width)
        case .yearly:
            insetContent(VStack(alignment: .leading, spacing: 26) { yearlyContent() })
        case .favorites:
            insetContent(HStack(spacing: 10) {
                sectionMenu
                if let count = model.favoriteRecap?.favoriteImageCount {
                    Text("\(count) 张")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            })
            favoritesContent()
        }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("正在读取本地记录并计算回顾…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inlineLoading(_ message: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(message)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    // MARK: Monthly

    @ViewBuilder
    private func monthlyContent(width: CGFloat) -> some View {
        if let year = returnYear ?? annualReturnYear {
            insetContent(Button {
                returnMonth = model.selectedMonth
                returnYear = nil
                annualReturnYear = nil
                Task { await model.openYear(year) }
            } label: {
                Label("返回年度回顾", systemImage: "chevron.left")
            })
        }
        insetContent(monthNavigator)

        if let recap = model.monthlyRecap {
            if recap.days.isEmpty {
                insetContent(emptyMonthState)
            } else {
                monthlyMemoryGallery(recap)
                insetContent(monthlyFavorites(recap, width: width))
            }

            insetContent(RecapCoverageCard(summary: recap.summary, context: .month))
            insetContent(monthlyEntryPoints)

        } else if model.isLoading {
            inlineLoading("正在计算本月回顾…")
        } else {
            unavailableState
        }
    }

    private var monthlyEntryPoints: some View {
        HStack(spacing: 10) {
            Button { onOpenCalendar() } label: {
                Label("查看本月日历", systemImage: "calendar")
            }
            Button { onOpenGallery() } label: {
                Label("浏览本月图库", systemImage: "square.grid.2x2")
            }
        }
        .buttonStyle(.borderless)
        .font(.subheadline.weight(.medium))
    }

    @ViewBuilder
    private func monthlyMemoryGallery(_ recap: MonthlyRecap) -> some View {
        let occurrences = GalleryOccurrenceSelector.uniqueSorted(
            recap.days.flatMap(\.occurrences),
            preferredMarket: model.marketFilter
        )
        let items = occurrences.map { occurrence in
            MemoryGalleryItem(
                id: occurrence.id.description,
                occurrenceID: occurrence.id,
                wallpaperID: occurrence.wallpaperID,
                dateText: RecapCopy.dayTitle(occurrence.localDate),
                title: model.title(for: occurrence),
                sourceText: LocalePresentation.marketName(for: occurrence.market, in: locale),
                isFavorite: model.isFavorite(occurrence.wallpaperID)
            )
        }

        if !items.isEmpty {
            MemoryGalleryView(
                items: items,
                monthID: "\(model.selectedYear)-\(model.selectedMonth)",
                title: "月度留影",
                contentMargin: max(0, (viewportWidth - contentWidth) / 2),
                viewportHeight: viewportHeight,
                artwork: { item, maxPixelSize in
                    AnyView(
                        RecapThumbnail(
                            url: model.originalURL(for: item.wallpaperID),
                            fallbackURL: model.thumbnailURL(for: item.wallpaperID),
                            maxPixelSize: Int(maxPixelSize.rounded(.up)),
                            cornerRadius: 14
                        )
                    )
                },
                onOpen: { item in
                    onOpenPhoto(item, items)
                },
                requestedItemID: selectedPhoto?.id.description
            )
        }
    }

    @ViewBuilder
    private func monthlyFavorites(_ recap: MonthlyRecap, width: CGFloat) -> some View {
        let favoriteIDs = Set(recap.days.flatMap { $0.favoriteImageIDs })
        let entries = model.favoriteRecap?.entries.filter {
            favoriteIDs.contains($0.wallpaperID)
        } ?? []

        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("本月收藏")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("\(entries.count) 张")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(
                    columns: cardColumns(
                        for: width,
                        minimumItemWidth: 230,
                        maximumColumns: 4,
                        spacing: 14
                    ),
                    alignment: .leading,
                    spacing: 14
                ) {
                    ForEach(entries) { entry in
                        FavoriteTile(entry: entry, model: model)
                    }
                }
            }
        }
    }


    private var monthNavigator: some View {
        HStack(alignment: .center, spacing: 12) {
            sectionMenu
            Spacer(minLength: 10)
            Text(RecapCopy.monthTitle(year: model.selectedYear, month: model.selectedMonth, locale: locale))
                .font(.headline)
                .monospacedDigit()

            HStack(spacing: 6) {
                Button {
                    Task {
                        await model.showPreviousMonth()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("上一个月")
                .help("上一个月")

                Button {
                    Task {
                        await model.showNextMonth()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canGoToNextMonth)
                .accessibilityLabel("下一个月")
                .help(model.canGoToNextMonth ? MacLocalizedString.resolve("下一个月", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("不能浏览未来月份", locale: WallpaperInterfaceLocale.current))
            }
            .padding(.leading, 4)

            if !model.isCurrentMonth {
                Button("回到本月") {
                    Task {
                        await model.goToCurrentMonth()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }



    private var emptyMonthState: some View {
        let isCurrent = model.isCurrentMonth
        let action: (() -> Void)?
        if isCurrent {
            action = nil
        } else {
            action = {
                Task {
                    await model.goToCurrentMonth()
                }
            }
        }

        return RecapEmptyState(
            icon: "calendar.badge.exclamationmark",
            title: MacLocalizedString.resolve("该月没有本地记录", locale: WallpaperInterfaceLocale.current),
            message: model.monthEmptyReason(year: model.selectedYear, month: model.selectedMonth),
            actionTitle: isCurrent ? nil : MacLocalizedString.resolve("回到本月", locale: WallpaperInterfaceLocale.current),
            action: action
        )
    }

    // MARK: Yearly

    @ViewBuilder
    private func yearlyContent() -> some View {
        yearNavigator

        if let recap = model.yearlyRecap {
            if recap.months.isEmpty {
                emptyYearState
            } else {
                annualBentoGallery(recap)
            }

            if recap.summary.hasObservations && !recap.summary.hasComparableObservations {
                insufficientYearBanner(recap.summary)
            }
            Button("在本年收藏中查找") { onSearchYear(model.selectedYear) }
            RecapCoverageCard(summary: recap.summary, context: .year)
        } else if model.isLoading {
            inlineLoading("正在计算年度回顾…")
        } else {
            unavailableState
        }
    }

    @ViewBuilder
    private func annualBentoGallery(_ recap: YearlyRecap) -> some View {
        if let snapshot = model.snapshot {
            let candidates = AnnualBentoSelection.candidates(
                snapshot: snapshot,
                recap: recap,
                markets: model.marketFilter.map { Set([$0]) },
                preferredMarket: preferredMarket
            )
            let items = candidates.map { occurrence in
                MemoryGalleryItem(
                    id: occurrence.id.description,
                    occurrenceID: occurrence.id,
                    wallpaperID: occurrence.wallpaperID,
                    dateText: RecapCopy.dayTitle(occurrence.localDate),
                    title: model.title(for: occurrence),
                    sourceText: LocalePresentation.marketName(for: occurrence.id.market, in: locale),
                    isFavorite: model.isFavorite(occurrence.wallpaperID)
                )
            }

            AnnualBentoGalleryView(
                items: items,
                artwork: { item, maxPixelSize in
                    AnyView(
                        RecapThumbnail(
                            url: model.originalURL(for: item.wallpaperID),
                            fallbackURL: model.thumbnailURL(for: item.wallpaperID),
                            maxPixelSize: Int(maxPixelSize.rounded(.up)),
                            cornerRadius: 14
                        )
                    )
                },
                onOpenMonth: { year, month in
                    returnYear = year
                    returnMonth = month
                    Task {
                        await model.openMonth(year: year, month: month)
                    }
                },
                assetURLs: { id in
                    [model.thumbnailURL(for: id), model.originalURL(for: id)].compactMap { $0 }
                },
                thumbnailURL: { id in model.thumbnailURL(for: id) },
                assetVersion: snapshot.assets.hashValue ^ snapshot.missingAssets.hashValue
            )
        }
    }

    private var yearNavigator: some View {
        HStack(alignment: .center, spacing: 12) {
            sectionMenu
            Spacer(minLength: 10)
            Text("\(String(model.selectedYear))年")
                .font(.headline)
                .monospacedDigit()
                .accessibilityLabel("\(String(model.selectedYear))年")

            HStack(spacing: 6) {
                Button {
                    Task {
                        await model.showPreviousYear()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("上一年")
                .help("上一年")

                Button {
                    Task {
                        await model.showNextYear()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canGoToNextYear)
                .accessibilityLabel("下一年")
                .help(model.canGoToNextYear ? MacLocalizedString.resolve("下一年", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("不能浏览未来年份", locale: WallpaperInterfaceLocale.current))
            }
            .padding(.leading, 4)

            if !model.isCurrentYear {
                Button("回到今年") {
                    Task {
                        await model.goToCurrentYear()
                    }
                }
                .buttonStyle(.bordered)
            }

            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func insufficientYearBanner(_ summary: RecapSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("本机记录不足以生成年度精选")
                    .font(.callout.weight(.semibold))
                Text("只有 \(summary.observedDays) 个有记录的日期。这里只展示实际存在的内容，不生成“全年最佳”或“完整年度”结论。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.accentColor.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private var emptyYearState: some View {
        let isCurrent = model.isCurrentYear
        let action: (() -> Void)?
        if isCurrent {
            action = nil
        } else {
            action = {
                Task {
                    await model.goToCurrentYear()
                }
            }
        }

        return RecapEmptyState(
            icon: "calendar.badge.exclamationmark",
            title: MacLocalizedString.resolve("该年没有本地记录", locale: WallpaperInterfaceLocale.current),
            message: model.yearEmptyReason(year: model.selectedYear),
            actionTitle: isCurrent ? nil : MacLocalizedString.resolve("回到今年", locale: WallpaperInterfaceLocale.current),
            action: action
        )
    }

    // MARK: Favorites

    @ViewBuilder
    private func favoritesContent() -> some View {
        if let recap = model.favoriteRecap {
            if recap.entries.isEmpty {
                insetContent(emptyFavoritesState)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    favoritePhotos(recap)
                    insetContent(FavoriteSummaryCard(recap: recap))
                }
            }
        } else if model.isLoading {
            inlineLoading("正在读取收藏…")
        } else {
            unavailableState
        }
    }

    private func favoritePhotos(_ recap: FavoriteRecap) -> some View {
        let entriesByMonth = favoriteEntriesByMonth(recap)
        let undatedEntries = recap.entries.filter { !$0.isDated }

        return VStack(alignment: .leading, spacing: 18) {
            ForEach(recap.months) { month in
                if let entries = entriesByMonth[month.id], !entries.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        insetContent(
                            Text(RecapCopy.monthTitle(year: month.year, month: month.month, locale: locale))
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                        )
                        favoriteMemoryGallery(entries, monthID: month.id)
                    }
                }
            }

            if !undatedEntries.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    insetContent(Text("已收藏 \(undatedEntries.count) 张，暂无来源日期").font(.headline).accessibilityAddTraits(.isHeader))
                    favoriteMemoryGallery(undatedEntries, monthID: "favorite-undated")
                }
            }
        }
    }

    @ViewBuilder
    private func favoriteMemoryGallery(_ entries: [FavoriteEntry], monthID: String) -> some View {
        let items = entries.map { entry in
            let occurrence = model.latestOccurrence(for: entry)
            let observations = entry.occurrences.map { observation in
                MemoryGalleryOccurrence(
                    id: observation.id,
                    dateText: observation.localDate.iso8601,
                    sourceText: RecapCopy.marketLabel(observation.market, in: locale),
                    title: model.title(for: observation)
                        ?? MacLocalizedString.resolve("来源未提供标题", locale: locale)
                )
            }
            return MemoryGalleryItem(
                favorite: entry,
                dateText: RecapCopy.favoriteDateRange(entry),
                title: occurrence.flatMap { model.title(for: $0) }
                    ?? model.title(for: entry.wallpaperID)
                    ?? MacLocalizedString.resolve("来源未提供标题", locale: locale),
                sourceText: RecapCopy.marketsLabel(entry.markets, in: locale),
                isFavorite: model.isFavorite(entry.wallpaperID),
                occurrences: observations
            )
        }

        if !items.isEmpty {
            MemoryGalleryView(
                items: items,
                monthID: monthID,
                title: "收藏图片",
                showsHeader: false,
                contentMargin: max(0, (viewportWidth - contentWidth) / 2),
                viewportHeight: viewportHeight,
                artwork: { item, maxPixelSize in
                    AnyView(
                        RecapThumbnail(
                            url: model.originalURL(for: item.wallpaperID),
                            fallbackURL: model.thumbnailURL(for: item.wallpaperID),
                            maxPixelSize: Int(maxPixelSize.rounded(.up)),
                            cornerRadius: 24
                        )
                    )
                },
                onOpen: { item in
                    if item.occurrenceID != nil {
                        viewedFavoriteLastID = nil
                        onOpenPhoto(item, items)
                    } else {
                        viewedFavoriteCollection = items
                        viewedFavorite = item
                    }
                },
                onOpenOccurrence: onOpenOccurrence,
                onToggleFavorite: { item in
                    model.requestRemoveFavorite(item.wallpaperID)
                },
                requestedItemID: viewedFavoriteLastID ?? selectedPhoto?.wallpaperID.description
            )
        }
    }

    private func favoriteItem(_ entry: FavoriteEntry) -> MemoryGalleryItem {
        let occurrence = model.latestOccurrence(for: entry)
        return MemoryGalleryItem(
            favorite: entry,
            dateText: RecapCopy.favoriteDateRange(entry),
            title: occurrence.flatMap { model.title(for: $0) } ?? model.title(for: entry.wallpaperID),
            sourceText: RecapCopy.marketsLabel(entry.markets, in: locale),
            isFavorite: model.isFavorite(entry.wallpaperID),
            occurrences: entry.occurrences.map {
                MemoryGalleryOccurrence(
                    id: $0.id,
                    dateText: $0.localDate.iso8601,
                    sourceText: RecapCopy.marketLabel($0.market, in: locale),
                    title: model.title(for: $0)
                )
            }
        )
    }

    private func favoriteEntriesByMonth(_ recap: FavoriteRecap) -> [String: [FavoriteEntry]] {
        var monthByImageID: [WallpaperID: String] = [:]
        for month in recap.months {
            for wallpaperID in month.imageIDs {
                monthByImageID[wallpaperID] = month.id
            }
        }

        var entriesByMonth: [String: [FavoriteEntry]] = [:]
        for entry in recap.entries {
            if let monthID = monthByImageID[entry.wallpaperID] {
                entriesByMonth[monthID, default: []].append(entry)
            }
        }
        return entriesByMonth
    }


    @ViewBuilder
    private var emptyFavoritesState: some View {
        RecapEmptyState(
            icon: "heart",
            title: MacLocalizedString.resolve("还没有收藏", locale: WallpaperInterfaceLocale.current),
            message: MacLocalizedString.resolve("收藏后该图片不会被自动缓存清理", locale: WallpaperInterfaceLocale.current)
        )
    }
    private var unavailableState: some View {
        RecapEmptyState(
            icon: "calendar.badge.exclamationmark",
            title: MacLocalizedString.resolve("暂无可显示的回顾数据", locale: WallpaperInterfaceLocale.current),
            message: MacLocalizedString.resolve("回顾只读取本机已经保存的记录。没有记录时不会补写图片、日期或介绍。", locale: WallpaperInterfaceLocale.current),
            actionTitle: MacLocalizedString.resolve("重新读取", locale: WallpaperInterfaceLocale.current),
            action: {
                Task {
                    await model.reload()
                }
            },
            isActionDisabled: model.isLoading
        )
    }

    // MARK: Banners



    private func loadErrorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重试") {
                Task {
                    await model.reload()
                }
            }
            .disabled(model.isLoading)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }

    // MARK: Layout

    private func cardColumns(
        for width: CGFloat,
        minimumItemWidth: CGFloat,
        maximumColumns: Int,
        spacing: CGFloat
    ) -> [GridItem] {
        let fitting = Int((max(width, 1) + spacing) / (minimumItemWidth + spacing))
        let count = max(1, min(maximumColumns, fitting))
        return Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: spacing),
            count: count
        )
    }
}

/// Measures the scroll view's content viewport rather than the outer split
/// view. A macOS scroll view that reserves legacy scroller space proposes a
/// narrower content width, and using the outer width there would push the
/// trailing edge of every grid outside the visible area.
private struct RecapViewportWidthKey: SwiftUI.PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Coverage card

/// A measured, content-first coverage summary. The denominator and its dates
/// sit beside the recorded-day count, and an em dash replaces the percentage
/// when the repository cannot establish a first observed date.
struct RecapCoverageCard: View {
    enum Context {
        case month
        case year
    }

    let summary: RecapSummary
    let context: Context
    @Environment(\.locale) private var locale
    @State private var isDetailsExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text(context == .month ? MacLocalizedString.resolve("记录概况", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("本年留影", locale: WallpaperInterfaceLocale.current))
                    .font(context == .month ? .subheadline.weight(.semibold) : .headline)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 5) {
                    Circle()
                        .fill(stateTint)
                        .frame(width: 6, height: 6)
                    Text(RecapCopy.coverageStateLabel(summary.coverageState))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(stateTint.opacity(0.12), in: Capsule())

                Spacer(minLength: 8)
            }

            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text("\(summary.observedDays)")
                    .font(.system(
                        context == .month ? .title2 : .largeTitle,
                        design: .rounded,
                        weight: .bold
                    ))
                    .monospacedDigit()

                Text("个有记录的日期")
                    .font(context == .month ? .callout.weight(.semibold) : .title3.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 16)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(RecapCopy.percentage(summary.coverage))
                        .font(.system(
                            context == .month ? .title3 : .title,
                            design: .rounded,
                            weight: .semibold
                        ))
                        .monospacedDigit()
                    Text("覆盖率")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("覆盖率")
                .accessibilityValue(RecapCopy.percentage(summary.coverage))
            }

            denominatorSummary

            if let coverage = summary.coverage {
                ProgressView(value: coverage)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .accessibilityLabel("记录覆盖率")
                    .accessibilityValue(RecapCopy.percentage(coverage))
            }

            DisclosureGroup(isExpanded: $isDetailsExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 0) {
                        RecapFigure(title: "图片", value: "\(summary.uniqueImageCount)", unit: "张")
                        divider
                        RecapFigure(title: "出现次数", value: "\(summary.totalOccurrences)", unit: "次")
                        divider
                        RecapFigure(title: "有介绍", value: "\(summary.storyCoveredDays)", unit: "天")
                        divider
                        RecapFigure(title: "收藏图片", value: "\(summary.favoriteImageCount)", unit: "张")
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        if marketLines.isEmpty {
                            Text("统计范围内没有记录到任何地区。")
                        } else {
                            Text("涉及 \(summary.distinctMarketCount) 个地区 · 各地区有记录的天数：\(marketLines)")
                        }
                        if context == .year {
                            Text("年度回顾统计本机观察窗口内各地区的不同日期；图库统计当前地区所有年份的出现次数。")
                        } else {
                            Text("总天数按不同日期计，同一天跨地区只算一次。")
                        }
                        if summary.firstObservedDate != nil {
                            Text("首次观察日前的补录不计入。")
                        }
                        Text("本机未记录，不代表当天没有发布图片。")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            } label: {
                Label("统计详情", systemImage: "info.circle")
                    .font(.caption.weight(.medium))
            }
        }
        .padding(context == .month ? 14 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.06), lineWidth: 1)
        }
    }

    /// Shows the denominator and its dates in the same place as the recorded
    /// day count. When no honest denominator exists the text says why instead
    /// of presenting a percentage with a guessed total.
    @ViewBuilder
    private var denominatorSummary: some View {
        if let eligible = summary.eligibleDays {
            if eligible == 0 {
                if let firstObservedDate = summary.firstObservedDate {
                    Text("该范围与本机可统计的区间（首次记录 \(firstObservedDate.iso8601) 至统计截止 \(summary.asOf.iso8601)）没有重叠，因此没有可统计的日期。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("该范围没有可统计的日期。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else if let range = summary.effectiveRange {
                VStack(alignment: .leading, spacing: 2) {
                    Text("统计范围 \(RecapCopy.rangeLabel(range))，共 \(eligible) 天")
                    if let unobserved = summary.unobservedDays, unobserved > 0 {
                        Text("其余 \(unobserved) 天没有本机记录")
                    }
                }
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        } else {
            Text("还不知道本机从哪天开始有记录，因此没有总天数可对照。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var divider: some View {
        Divider()
            .frame(height: 30)
            .padding(.horizontal, 14)
    }

    private var marketLines: String {
        summary.marketDayCounts
            .keys
            .sorted()
            .map { market in
                String(
                    format: MacLocalizedString.resolve("%@ %lld 天", locale: locale),
                    RecapCopy.marketLabel(market, in: locale),
                    summary.marketDayCounts[market] ?? 0
                )
            }
            .joined(separator: " · ")
    }

    private var stateTint: Color {
        switch summary.coverageState {
        case .complete: return .green
        case .partial: return .accentColor
        case .noObservation, .firstObservedDateUnknown: return .secondary
        }
    }
}

struct RecapFigure: View {
    let title: LocalizedStringKey
    let value: String
    var unit: LocalizedStringKey? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Empty states

private struct RecapEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var isActionDisabled: Bool = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)

            Text(title)
                .font(.title3.weight(.semibold))

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 520)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .disabled(isActionDisabled)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}


// MARK: - Day detail


struct RecapStoryDetailView: View {
    let story: StoryText
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("本日介绍", systemImage: "text.book.closed")
                .font(.caption.weight(.semibold))

            if let headline = story.headline, !headline.isEmpty {
                Text(headline)
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let title = story.title, !title.isEmpty {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let quickFact = story.quickFact, !quickFact.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("来源速览")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(quickFact)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let body = story.body, !body.isEmpty {
                Text(body)
                    .font(.callout)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let copyright = story.copyright, !copyright.isEmpty {
                Text(copyright)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                if let sourceURL = story.sourceURL {
                    SourceLink(destination: sourceURL, label: Text("查看原文"))
                        .font(.caption)
                }
                Text(StoryCopy.provenance(localeTag: story.locale, fetchedAt: story.fetchedAt, in: locale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A quiet note treatment with a single leading rule. It keeps story text and
/// honest unavailability explanations from turning the page into a stack of
/// bordered boxes.
private struct RecapNoteBlock<Content: View>: View {
    var tint: Color = .secondary
    let content: Content

    init(tint: Color = .secondary, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(.leading, 11)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(tint.opacity(0.32))
                    .frame(width: 2)
            }
    }
}

private struct RecapChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Color(nsColor: .quaternaryLabelColor).opacity(0.18),
                in: Capsule()
            )
    }
}


// MARK: - Favorite cards

struct FavoriteSummaryCard: View {
    let recap: FavoriteRecap

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RecapFigure(title: "有日期记录", value: "\(recap.datedFavoriteImageCount)", unit: "张")
                Divider()
                    .frame(height: 34)
                    .padding(.horizontal, 4)
                RecapFigure(title: "无日期记录", value: "\(recap.undatedFavoriteImageCount)", unit: "张")
            }

            DisclosureGroup("收藏概览") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("按图片去重，不按收藏操作计数")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        RecapFigure(title: "出现次数", value: "\(recap.totalOccurrences)", unit: "次")
                        Divider()
                            .frame(height: 34)
                            .padding(.horizontal, 4)
                        RecapFigure(title: "出现天数", value: "\(recap.distinctObservedDays)", unit: "天")
                        Divider()
                            .frame(height: 34)
                            .padding(.horizontal, 4)
                        RecapFigure(title: "地区", value: "\(recap.distinctMarketCount)", unit: "个")
                    }

                    Text("月份按每张图片最早的本地记录归组，不是收藏操作的时间。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("收藏数量按图片去重；同一图片在不同地区或日期出现只算一张。这里不推测收藏操作的时间。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}


struct FavoriteTile: View {
    let entry: FavoriteEntry
    let model: RecapScreenModel
    var appModel: AppModel? = nil
    var onOpenOccurrence: ((OccurrenceKey, WallpaperID) -> Void)? = nil
    @Environment(\.locale) private var locale

    private var latestOccurrence: WallpaperOccurrence? {
        model.latestOccurrence(for: entry)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RecapThumbnail(
                    url: model.thumbnailURL(for: entry.wallpaperID),
                    maxPixelSize: 640,
                    cornerRadius: 11
                )
                .aspectRatio(16.0 / 10.0, contentMode: .fit)

                Button {
                    model.requestRemoveFavorite(entry.wallpaperID)
                } label: {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.44), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.isPerformingAction || model.isLoading)
                .help("取消收藏（需要确认）")
                .accessibilityLabel("取消收藏 \(displayTitle)")
                .padding(7)
            }

            Text(displayTitle)
                .font(.headline)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(RecapCopy.favoriteDateRange(entry))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if !entry.markets.isEmpty {
                Text(RecapCopy.marketsLabel(entry.markets, in: locale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if !entry.isDated {
                Text("本机没有这张图片的日期记录。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                if let appModel,
                   let occurrence = latestOccurrence,
                   let payload = model.applyPayload(for: occurrence) {
                    ArchivedWallpaperApplyControl(
                        appModel: appModel,
                        payload: payload,
                        compact: true
                    )
                }

                if let onOpenOccurrence {
                    FavoriteEntryControls(
                        entry: entry,
                        model: model,
                        onOpenOccurrence: onOpenOccurrence,
                        showsRemoval: false,
                        showsLatestNavigation: true
                    )
                }
            }

        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private var displayTitle: String {
        if let occurrence = latestOccurrence,
           let title = model.title(for: occurrence),
           !title.isEmpty {
            return title
        }
        if let title = model.title(for: entry.wallpaperID), !title.isEmpty {
            return title
        }
        return MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current)
    }
}
private struct FavoriteEntryControls: View {
    let entry: FavoriteEntry
    let model: RecapScreenModel
    let onOpenOccurrence: (OccurrenceKey, WallpaperID) -> Void
    let showsRemoval: Bool
    let showsLatestNavigation: Bool

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsRemoval {
                Button {
                    model.requestRemoveFavorite(entry.wallpaperID)
                } label: {
                    Label("取消收藏", systemImage: "heart.fill")
                }
                .buttonStyle(.borderless)
                .disabled(model.isPerformingAction || model.isLoading)
                .help("取消收藏（需要确认）")
                .accessibilityLabel("取消收藏 \(displayTitle)")
            }

            if showsLatestNavigation, let latestOccurrence {
                occurrenceNavigationButton(latestOccurrence)
            }

            if entry.occurrences.count > 1 {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(entry.occurrences, id: \.id) { occurrence in
                            occurrenceNavigationButton(occurrence)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Label {
                        HStack(spacing: 6) {
                            Text("出现次数")
                            Text(verbatim: "\(entry.occurrences.count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
            }
        }
    }

    private var latestOccurrence: WallpaperOccurrence? {
        entry.occurrences.last
    }

    private var displayTitle: String {
        if let latestOccurrence,
           let title = model.title(for: latestOccurrence),
           !title.isEmpty {
            return title
        }
        if let title = model.title(for: entry.wallpaperID), !title.isEmpty {
            return title
        }
        return MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current)
    }

    private func occurrenceNavigationButton(_ occurrence: WallpaperOccurrence) -> some View {
        let market = LocalePresentation.marketName(for: occurrence.market, in: locale)
        let title = model.title(for: occurrence)
            ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current)

        return Button {
            onOpenOccurrence(occurrence.id, occurrence.wallpaperID)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(occurrence.localDate.iso8601) · \(market)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开这张图片的详情")
        .accessibilityHint(Text("打开这张图片的详情"))
    }
}

// MARK: - Thumbnail

/// Bounded, off-main-thread decode of an already cached image. File existence
/// is derived from the repository snapshot, so this view performs no direct
/// disk checks on the main actor.
struct RecapThumbnail: View {
    let url: URL?
    let fallbackURL: URL?
    private static let loader = ImageAssetLoader()
    let maxPixelSize: Int
    let cornerRadius: CGFloat

    @State private var image: NSImage? = nil

    init(
        url: URL?,
        fallbackURL: URL? = nil,
        maxPixelSize: Int,
        cornerRadius: CGFloat
    ) {
        self.url = url
        self.fallbackURL = fallbackURL
        self.maxPixelSize = maxPixelSize
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.16))

            if let image {
                GeometryReader { proxy in
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else if url == nil && fallbackURL == nil {
                VStack(spacing: 3) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    Text("未缓存")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: "\(url?.path ?? "nil")-\(fallbackURL?.path ?? "nil")-\(maxPixelSize)") {
            await load()
        }
        .accessibilityHidden(true)
    }

    @MainActor
    private func load() async {
        guard let primaryURL = url ?? fallbackURL else {
            image = nil
            return
        }
        var loaded = try? await Self.loader.image(at: primaryURL, maxPixelSize: maxPixelSize)
        if loaded == nil, !Task.isCancelled, let fallbackURL, fallbackURL != primaryURL {
            loaded = try? await Self.loader.image(at: fallbackURL, maxPixelSize: maxPixelSize)
        }
        guard !Task.isCancelled else { return }
        image = loaded?.image
    }
}

// MARK: - Apply support

extension RecapScreenModel {
    /// Rebuilds the exact archive payload for one recorded occurrence. The
    /// payload points at the cached thumbnail/original when present; the app
    /// model downloads that same image's original when it is missing. The
    /// current Today payload is never consulted.
    func applyPayload(for occurrence: WallpaperOccurrence) -> TodayPayload? {
        guard let snapshot else { return nil }
        let metadata = snapshot.metadata(for: occurrence.id)
        let wallpaper = snapshot.wallpapers.first {
            $0.wallpaperID == occurrence.wallpaperID
        }
        let marketToday = BingMarketProfile.profile(for: occurrence.market)
            .flatMap { LocalDate(date: now(), timeZone: $0.timeZone) }
        return TodayPayload(
            market: occurrence.market,
            marketToday: marketToday,
            occurrence: occurrence,
            metadata: metadata,
            wallpaper: wallpaper,
            storyMatch: snapshot.storyMatch(for: occurrence.id),
            thumbnailURL: thumbnailURL(for: occurrence.wallpaperID),
            originalURL: originalURL(for: occurrence.wallpaperID),
            cachedAt: metadata?.fetchedAt ?? wallpaper?.fetchedAt
        )
    }
}
