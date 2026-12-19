import DaybreakCore
import SwiftUI

struct TimelineRecapView: View {
    let onOpenOccurrence: (OccurrenceKey, WallpaperID) -> Void
    let onOpenMonth: (Int, Int) -> Void
    var onSearchYear: () -> Void = {}

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale
    @Environment(MobileNavigationState.self) private var navigation
    @State private var viewportHeight: CGFloat?

    private let contentMargin: CGFloat = 16

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        scopeMenu
                        Spacer(minLength: 0)
                        periodNavigation
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        scopeMenu
                        periodNavigation
                    }
                }
                .padding(.horizontal, contentMargin)

                switch model.recapScope {
                case .month:
                    monthContent
                case .year:
                    VStack(alignment: .leading, spacing: 16) { yearContent }
                        .padding(.horizontal, contentMargin)
                        .task(id: "\(model.displayYear)-\(navigation.annualReturnMonth?.month ?? 0)-\(model.yearRecap != nil)") {
                            guard let target = navigation.annualReturnMonth,
                                  target.year == model.displayYear, model.yearRecap != nil else { return }
                            await Task.yield()
                            proxy.scrollTo(AnnualMonthAnchor(year: target.year, month: target.month), anchor: .center)
                            navigation.annualReturnMonth = nil
                        }
                case .favorites:
                    favoritesContent
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            viewportHeight = height
        }
        .refreshable {
            await model.refresh()
        }
        .wideShellTabBarInset()
        }
    }

    private var scopeMenu: some View {
        Picker("回顾范围", selection: Binding(
            get: { model.recapScope },
            set: { model.setRecapScope($0) }
        )) {
            Text("月度").tag(TimelineRecapScope.month)
            Text("年度").tag(TimelineRecapScope.year)
            Text("收藏").tag(TimelineRecapScope.favorites)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(.title3.weight(.semibold))
        .tint(.primary)
        .accessibilityLabel(Text("回顾范围"))
    }

    @ViewBuilder
    private var periodNavigation: some View {
        if model.recapScope != .favorites {
            let monthly = model.recapScope == .month
            let date = TimelineDateText(locale: locale, timeZone: model.timeZone)
            HStack(spacing: 4) {
                Button {
                    if monthly { model.goToPreviousMonth() } else { model.goToPreviousYear() }
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(monthly ? !model.canGoToPreviousMonth : !model.canGoToPreviousYear)
                .accessibilityLabel(monthly ? Text("上个月") : Text("上一年"))

                Group {
                    if monthly { date.month(model.monthKey) } else { date.year(model.displayYear) }
                }
                .font(.headline)

                Button {
                    if monthly { model.goToNextMonth() } else { model.goToNextYear() }
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(monthly ? !model.canGoToNextMonth : !model.canGoToNextYear)
                .accessibilityLabel(monthly ? Text("下个月") : Text("下一年"))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Month

    @ViewBuilder
    private var monthContent: some View {
        if let data = model.monthRecap {
            if data.recap.summary.observedDays > 0 {
                memorySurfaces(data)
            } else {
                Label("本月没有本地记录", systemImage: "calendar")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
                    .padding(.horizontal, contentMargin)
            }

            TimelineRecordSummary(summary: data.recap.summary)
                .padding(.horizontal, contentMargin)
        } else {
            ProgressView("正在读取本月记录")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
        }
    }

    private func memorySurfaces(_ data: TimelineMonthRecapData) -> some View {
        let items = memoryItems(from: data)
        return MemoryGalleryView(
            items: items,
            monthID: data.monthKey.id,
            title: "月度留影",
            showsHeader: false,
            contentMargin: contentMargin,
            viewportHeight: viewportHeight,
            artwork: { item, maxPixelSize in
                AnyView(
                    TimelineThumbnailView(
                        wallpaperID: item.wallpaperID,
                        maxPixelSize: maxPixelSize,
                        showsPlaceholder: true
                    )
                )
            },
            onOpen: { item in
                if let occurrenceID = item.occurrenceID {
                    model.activeViewerCollection = items
                    onOpenOccurrence(occurrenceID, item.wallpaperID)
                }
            },
            requestedItemID: model.detail?.key.description
        )

    }

    private func memoryItems(from data: TimelineMonthRecapData) -> [MemoryGalleryItem] {
        let occurrences = GalleryOccurrenceSelector.uniqueSorted(
            data.recap.days.flatMap(\.occurrences),
            preferredMarket: model.market
        )
        let favoriteIDs = Set(data.recap.days.flatMap(\.favoriteImageIDs))
        return occurrences.map { occurrence in
            MemoryGalleryItem(
                id: occurrence.id.description,
                occurrenceID: occurrence.id,
                wallpaperID: occurrence.wallpaperID,
                dateText: TimelinePresentation.fullDate(
                    occurrence.localDate,
                    locale: locale,
                    timeZone: model.timeZone
                ),
                title: model.displayTitle(for: occurrence.id),
                sourceText: TimelinePresentation.marketShortName(
                    for: occurrence.market,
                    in: locale
                ),
                isFavorite: favoriteIDs.contains(occurrence.wallpaperID)
                    || model.isFavorite(occurrence.wallpaperID)
            )
        }
    }



    // MARK: Year

    @ViewBuilder
    private var yearContent: some View {
        if let data = model.yearRecap {
            if data.recap.summary.observedDays == 0 {
                Label("没有本地记录", systemImage: "chart.bar.xaxis")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
            } else {
                annualBentoGallery(data)
            }

            Button {
                onSearchYear()
            } label: {
                Label("在本年收藏中查找", systemImage: "magnifyingglass")
            }
            TimelineRecordSummary(summary: data.recap.summary)
        } else {
            ProgressView("正在读取本地时光")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
        }
    }

    @ViewBuilder
    private func annualBentoGallery(_ data: TimelineYearRecapData) -> some View {
        let items = model.annualItems(recap: data.recap, locale: locale)

        AnnualBentoGalleryView(
            items: items,
            artwork: { item, maxPixelSize in
                AnyView(
                    TimelineThumbnailView(
                        wallpaperID: item.wallpaperID,
                        maxPixelSize: maxPixelSize,
                        showsPlaceholder: true
                    )
                )
            },
            onOpenMonth: onOpenMonth,
            assetURLs: { id in
                let urls = await model.photoURLs(for: id)
                return [urls.thumbnail, urls.original].compactMap { $0 }
            },
            thumbnailURL: { id in
                await model.photoURLs(for: id).thumbnail
            },
            assetVersion: model.imageRevision
        )
    }



    // MARK: Favorites

    @ViewBuilder
    private var favoritesContent: some View {
        if let data = model.favoritesRecap {
            if data.recap.favoriteImageCount == 0 {
                Label("还没有收藏", systemImage: "heart")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
            } else {
                favoritePhotos(data)
                favoriteSummary(data)
                    .padding(.horizontal, contentMargin)
            }
        } else {
            ProgressView("正在整理收藏")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
        }
    }

    private func favoritePhotos(_ data: TimelineFavoritesRecapData) -> some View {
        let entriesByMonth = favoriteEntriesByMonth(data.recap)
        let undatedEntries = data.recap.entries.filter { !$0.isDated }

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Label("收藏图片", systemImage: "heart.fill")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(verbatim: "\(data.recap.favoriteImageCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, contentMargin)

            ForEach(data.recap.months) { month in
                if let entries = entriesByMonth[month.id], !entries.isEmpty {
                    favoriteMonthSection(entries, month: month)
                }
            }

            if !undatedEntries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("已收藏 \(undatedEntries.count) 张，暂无来源日期")
                        .font(.subheadline.weight(.medium))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, contentMargin)
                    favoriteMemoryGallery(undatedEntries, monthID: "favorite-undated")
                }
            }
        }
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
    private func favoriteMonthSection(
        _ entries: [FavoriteEntry],
        month: FavoriteMonth
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TimelineDateText(locale: locale, timeZone: model.timeZone)
                    .monthName(month.month, year: month.year)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: "\(entries.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, contentMargin)

            favoriteMemoryGallery(entries, monthID: month.id)
        }
    }

    private func favoriteMemoryGallery(
        _ entries: [FavoriteEntry],
        monthID: String
    ) -> some View {
        let items = entries.map { entry in
            let occurrence = entry.occurrences.last
            let marketNames = entry.markets.map {
                TimelinePresentation.marketName(for: $0, in: locale)
            }
            let observations = entry.occurrences.map { occurrence in
                MemoryGalleryOccurrence(
                    id: occurrence.id,
                    dateText: TimelinePresentation.fullDate(
                        occurrence.localDate,
                        locale: locale,
                        timeZone: model.timeZone
                    ),
                    sourceText: TimelinePresentation.marketName(for: occurrence.market, in: locale),
                    title: model.displayTitle(for: occurrence.id)
                )
            }
            return MemoryGalleryItem(
                favorite: entry,
                dateText: favoriteDateText(for: entry),
                title: occurrence.flatMap { model.displayTitle(for: $0.id) }
                    ?? model.displayTitle(for: entry.wallpaperID),
                sourceText: marketNames.isEmpty ? nil : marketNames.joined(separator: "，"),
                isFavorite: model.isFavorite(entry.wallpaperID),
                occurrences: observations
            )
        }

        return MemoryGalleryView(
            items: items,
            monthID: monthID,
            title: "收藏图片",
            showsHeader: false,
            contentMargin: contentMargin,
            viewportHeight: viewportHeight,
            artwork: { item, maxPixelSize in
                AnyView(
                    TimelineThumbnailView(
                        wallpaperID: item.wallpaperID,
                        maxPixelSize: maxPixelSize,
                        showsPlaceholder: true
                    )
                )
            },
            onOpen: { item in
                if let occurrenceID = item.occurrenceID {
                    model.activeViewerCollection = items
                    onOpenOccurrence(occurrenceID, item.wallpaperID)
                } else {
                    navigation.viewerPresentation = .init(
                        items: items.filter { $0.occurrenceID == nil }, initial: item,
                        urls: { await model.photoURLs(for: $0) },
                        isFavorite: { model.isFavorite($0) },
                        toggleFavorite: { id in Task { await model.toggleFavorite(id) } },
                        download: nil, onSelect: { _ in }
                    )
                }
            },
            onOpenOccurrence: { key, wallpaperID in
                model.activeViewerCollection = items
                onOpenOccurrence(key, wallpaperID)
            },
            onToggleFavorite: { item in
                Task { await model.toggleFavorite(item.wallpaperID) }
            },
            requestedItemID: model.detail?.wallpaperID?.description
        )
    }

    private func favoriteDateText(for entry: FavoriteEntry) -> String {
        guard let first = entry.firstObservedDate,
              let latest = entry.latestObservedDate
        else {
            return MobileLocalizedString.resolve("无日期记录", locale: locale)
        }

        let firstText = TimelinePresentation.fullDate(
            first,
            locale: locale,
            timeZone: model.timeZone
        )
        guard first != latest else { return firstText }

        let latestText = TimelinePresentation.fullDate(
            latest,
            locale: locale,
            timeZone: model.timeZone
        )
        return "\(firstText) – \(latestText)"
    }


    private func favoriteSummary(_ data: TimelineFavoritesRecapData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                favoriteStat("有日期记录", value: data.recap.datedFavoriteImageCount)
                Divider()
                    .frame(height: 34)
                favoriteStat("无日期记录", value: data.recap.undatedFavoriteImageCount)
            }

            DisclosureGroup("收藏时间线") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("按每张图片最早的本地记录月份整理，不代表点按收藏的时间。")
                    Text("按图片收藏，同一张图片跨日期或跨地区只计一次。没有本地出现记录的收藏仍会保留。")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            }
            .font(.subheadline)
        }
        .padding(.top, 4)
    }

    private func favoriteStat(_ title: LocalizedStringKey, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: "\(value)")
                .font(.headline)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

// MARK: - Local coverage

private struct TimelineRecordSummary: View {
    let summary: RecapSummary

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                if let range = summary.effectiveRange {
                    Text("记录范围：\(rangeText(range))")
                }
                if summary.firstObservedDate != nil {
                    Text("统计从首次记录当天开始，更早的补录不计入。")
                }
                if model.recapMarketScope == .allMarkets {
                    Text("同一天在多个地区有记录，只计一天。日历显示当前地区的记录。")
                }
                Text("覆盖率仅反映本机记录，不代表 Bing 的发布数量。")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if let total = summary.eligibleDays {
                        Text("记录 \(summary.observedDays)/\(total) 天")
                    } else {
                        Text("\(summary.observedDays) 天记录")
                    }
                }
                .font(.headline)
                .monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        region
                        coverage
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        region
                        coverage
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .tint(.secondary)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider() }
    }

    private var region: Text {
        model.recapMarketScope == .allMarkets
            ? Text("所有地区")
            : Text(verbatim: TimelinePresentation.marketShortName(for: model.market, in: locale))
    }

    @ViewBuilder
    private var coverage: some View {
        if let fraction = summary.coverage {
            Text("覆盖率 \(fraction, format: .percent.precision(.fractionLength(0)))")
        } else if summary.coverageState == .firstObservedDateUnknown {
            Text("首次记录日期未知，无法计算覆盖率")
        } else {
            Text("暂无可统计的日期")
        }
    }

    private func rangeText(_ range: LocalDateRange) -> String {
        let start = TimelinePresentation.shortDate(range.start, locale: locale, timeZone: model.timeZone)
        let end = TimelinePresentation.shortDate(range.end, locale: locale, timeZone: model.timeZone)
        return "\(start) – \(end)"
    }
}




