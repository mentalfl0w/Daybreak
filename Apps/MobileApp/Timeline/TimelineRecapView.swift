import DaybreakCore
import SwiftUI

struct TimelineRecapView: View {
    let onOpenOccurrence: (OccurrenceKey) -> Void
    let onOpenMonth: (Int, Int) -> Void

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale
    @State private var viewportHeight: CGFloat?

    private let contentMargin: CGFloat = 16

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(
                    "回顾范围",
                    selection: Binding(
                        get: { model.recapScope },
                        set: { model.setRecapScope($0) }
                    )
                ) {
                    Text("月度").tag(TimelineRecapScope.month)
                    Text("年度").tag(TimelineRecapScope.year)
                    Text("收藏").tag(TimelineRecapScope.favorites)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(Text("回顾范围"))
                .padding(.horizontal, contentMargin)


                switch model.recapScope {
                case .month:
                    monthContent
                case .year:
                    VStack(alignment: .leading, spacing: 16) { yearContent }
                        .padding(.horizontal, contentMargin)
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

    // MARK: Month

    @ViewBuilder
    private var monthContent: some View {
        HStack(spacing: 10) {
            Button {
                model.goToPreviousMonth()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!model.canGoToPreviousMonth)
            .accessibilityLabel(Text("上个月"))

            TimelineDateText(locale: locale, timeZone: model.timeZone)
                .month(model.monthKey)
                .font(.title3.weight(.semibold))

            Button {
                model.goToNextMonth()
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!model.canGoToNextMonth)
            .accessibilityLabel(Text("下个月"))

            Spacer(minLength: 8)

        }
        .padding(.horizontal, contentMargin)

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

            VStack(alignment: .leading, spacing: 16) {
                TimelineRecapStatsGrid(summary: data.recap.summary)
                TimelineCoverageNote(summary: data.recap.summary)
            }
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
                onOpenOccurrence(item.occurrenceID)
            }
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
        HStack(spacing: 10) {
            Button {
                model.goToPreviousYear()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!model.canGoToPreviousYear)
            .accessibilityLabel(Text("上一年"))

            TimelineDateText(locale: locale, timeZone: model.timeZone)
                .year(model.displayYear)
                .font(.title3.weight(.semibold))

            Button {
                model.goToNextYear()
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!model.canGoToNextYear)
            .accessibilityLabel(Text("下一年"))

            Spacer(minLength: 8)

        }
        if let data = model.yearRecap {
            if data.recap.summary.observedDays == 0 {
                Label("没有本地记录", systemImage: "chart.bar.xaxis")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
            } else {
                annualBentoGallery(data)
            }

            TimelineRecapStatsGrid(summary: data.recap.summary, isSubdued: true)
            TimelineCoverageNote(summary: data.recap.summary, isSubdued: true)
        } else {
            ProgressView("正在读取本地时光")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
        }
    }

    @ViewBuilder
    private func annualBentoGallery(_ data: TimelineYearRecapData) -> some View {
        let keys = AnnualBentoSelection.representativeKeys(
            from: model.yearImageKeys(limit: Int.max),
            year: data.year,
            asOf: model.asOf,
            observedMonths: Set(data.recap.months.map(\.month)),
            preferredMarket: model.market
        )
        let items = keys.compactMap { key -> MemoryGalleryItem? in
            guard let wallpaperID = model.wallpaperID(for: key) else { return nil }
            return MemoryGalleryItem(
                id: key.description,
                occurrenceID: key,
                wallpaperID: wallpaperID,
                dateText: TimelinePresentation.fullDate(
                    key.localDate,
                    locale: locale,
                    timeZone: model.timeZone
                ),
                title: model.displayTitle(for: key),
                sourceText: TimelinePresentation.marketShortName(for: key.market, in: locale),
                isFavorite: model.isFavorite(wallpaperID)
            )
        }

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
            onOpenMonth: onOpenMonth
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
                    Text("无日期记录")
                        .font(.subheadline.weight(.medium))
                        .accessibilityAddTraits(.isHeader)
                    favoriteEntryGrid(undatedEntries)
                }
                .padding(.horizontal, contentMargin)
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
        let galleryEntries = entries.count <= 3
            ? entries.filter { $0.isDated && $0.markets.count == 1 }
            : []
        let galleryImageIDs = Set(galleryEntries.map(\.wallpaperID))
        let gridEntries = entries.filter { !galleryImageIDs.contains($0.wallpaperID) }

        return VStack(alignment: .leading, spacing: 8) {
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

            if !galleryEntries.isEmpty {
                favoriteMemoryGallery(galleryEntries, month: month)
            }
            if !gridEntries.isEmpty {
                favoriteEntryGrid(gridEntries)
                    .padding(.horizontal, contentMargin)
            }
        }
    }

    private func favoriteMemoryGallery(
        _ entries: [FavoriteEntry],
        month: FavoriteMonth
    ) -> some View {
        let items = entries.compactMap { entry -> MemoryGalleryItem? in
            guard let occurrence = entry.occurrences.last else { return nil }
            return MemoryGalleryItem(
                id: entry.wallpaperID.description,
                occurrenceID: occurrence.id,
                wallpaperID: entry.wallpaperID,
                dateText: TimelinePresentation.fullDate(
                    occurrence.localDate,
                    locale: locale,
                    timeZone: model.timeZone
                ),
                title: model.displayTitle(for: occurrence.id)
                    ?? model.displayTitle(for: entry.wallpaperID),
                sourceText: TimelinePresentation.marketShortName(
                    for: occurrence.market,
                    in: locale
                ),
                isFavorite: model.isFavorite(entry.wallpaperID)
            )
        }

        return MemoryGalleryView(
            items: items,
            monthID: month.id,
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
                onOpenOccurrence(item.occurrenceID)
            },
            onToggleFavorite: { item in
                Task { await model.toggleFavorite(item.wallpaperID) }
            }
        )
    }


    private func favoriteEntryGrid(_ entries: [FavoriteEntry]) -> some View {
        let isSmallSet = entries.count <= 3
        return LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(
                        minimum: isSmallSet ? 220 : 156,
                        maximum: isSmallSet ? 340 : 260
                    ),
                    spacing: 10
                )
            ],
            alignment: .leading,
            spacing: 10
        ) {
            ForEach(entries) { entry in
                TimelineFavoriteEntryCell(
                    entry: entry,
                    onOpen: {
                        if let latest = entry.occurrences.last {
                            onOpenOccurrence(latest.id)
                        }
                    }
                )
            }
        }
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

// MARK: - Stats

struct TimelineRecapStatTile: Identifiable {
    let title: LocalizedStringKey
    let value: String
    var caption: LocalizedStringKey? = nil
    var systemImage: String? = nil

    var id: String { "\(title)-\(value)-\(caption.map(String.init(describing:)) ?? "")" }
}

struct TimelineRecapStatsGrid: View {
    let tiles: [TimelineRecapStatTile]
    private var isSubdued = false
    init(summary: RecapSummary, isSubdued: Bool = false) {
        self.isSubdued = isSubdued
        self.tiles = [
            .init(
                title: "有记录的日期",
                value: summary.eligibleDays.map { "\(summary.observedDays)/\($0) 天" }
                    ?? "\(summary.observedDays) 天",
                caption: "观察窗口内",
                systemImage: "calendar"
            ),
            .init(
                title: "覆盖率",
                value: summary.coverage.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                caption: Self.coverageCaption(summary.coverageState),
                systemImage: "chart.pie"
            )
        ]
    }

    init(tiles: [TimelineRecapStatTile]) {
        self.tiles = tiles
    }

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            ForEach(tiles) { tile in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if let systemImage = tile.systemImage {
                            Image(systemName: systemImage)
                                .font(.caption2)
                        }
                        Text(tile.title)
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    Text(verbatim: tile.value)
                        .font(isSubdued ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
                        .monospacedDigit()
                    if let caption = tile.caption {
                        Text(caption)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, isSubdued ? 6 : 10)
        .overlay(alignment: .top) {
            Divider().opacity(0.5)
        }
        .opacity(isSubdued ? 0.82 : 1)
    }

    private static func coverageCaption(_ state: CoverageState) -> LocalizedStringKey? {
        switch state {
        case .firstObservedDateUnknown: return "缺少观察起点"
        case .noObservation: return "窗口内无记录"
        case .partial: return "部分日期有记录"
        case .complete: return "窗口内完整"
        }
    }
}

struct TimelineCoverageNote: View {
    let summary: RecapSummary
    private var isSubdued: Bool

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale

    init(summary: RecapSummary, isSubdued: Bool = false) {
        self.summary = summary
        self.isSubdued = isSubdued
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if summary.firstObservedDate != nil {
                Text("首次观察日前的补录不计入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.recapMarketScope == .allMarkets {
                Text("统计涵盖本机有记录的所有地区；同一天只计一次，日期格仍显示当前地区。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let range = summary.effectiveRange {
                Text("观察窗口：\(rangeText(range))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isSubdued ? 2 : 4)
        .opacity(isSubdued ? 0.76 : 1)
    }

    private func rangeText(_ range: LocalDateRange) -> String {
        let start = TimelinePresentation.shortDate(range.start, locale: locale, timeZone: model.timeZone)
        let end = TimelinePresentation.shortDate(range.end, locale: locale, timeZone: model.timeZone)
        return "\(start) – \(end)"
    }
}


// MARK: - Favorites

struct TimelineFavoriteEntryCell: View {
    let entry: FavoriteEntry
    let onOpen: () -> Void

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale

    var body: some View {
        let latestKey = entry.occurrences.last?.id
        let title = latestKey.flatMap { model.displayTitle(for: $0) }
            ?? model.displayTitle(for: entry.wallpaperID)
        let actionTitle = title ?? MobileLocalizedString.resolve("未保存标题", locale: locale)
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemFill))
                        .aspectRatio(3.0 / 2.0, contentMode: .fit)
                        .overlay {
                            TimelineThumbnailView(
                                wallpaperID: entry.wallpaperID,
                                maxPixelSize: 320,
                                showsPlaceholder: false
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .overlay {
                            if !entry.isDated {
                                Label("无日期记录", systemImage: "questionmark.folder")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                    Text(title ?? MobileLocalizedString.resolve("未保存标题", locale: locale))
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(title == nil ? .secondary : .primary)

                    HStack(spacing: 4) {
                        if let latest = entry.latestObservedDate {
                            TimelineDateText(locale: locale, timeZone: model.timeZone)
                                .short(latest)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if entry.markets.count > 1 {
                            TimelineBadge(
                                Text("\(entry.markets.count) 个地区"),
                                systemImage: "globe"
                            )
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!entry.isDated)

            Button {
                Task { await model.toggleFavorite(entry.wallpaperID) }
            } label: {
                Image(systemName: "heart.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.pink)
                    .padding(9)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.isUpdatingFavorite(entry.wallpaperID))
            .help("取消收藏")
            .accessibilityLabel(Text("取消收藏 \(actionTitle)"))
            .accessibilityHint(Text("只更改收藏状态"))
            .padding(8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: accessibilityLabel(title: title)))
        .accessibilityValue(entry.isDated ? Text("有日期记录") : Text("没有日期记录"))
    }

    private func accessibilityLabel(title: String?) -> String {
        let display = title ?? MobileLocalizedString.resolve("未保存标题", locale: locale)
        if let latest = entry.latestObservedDate {
            let date = TimelinePresentation.fullDate(latest, locale: locale, timeZone: model.timeZone)
            var parts = [display, date]
            if entry.markets.count > 1 {
                parts.append(
                    entry.markets
                        .map { TimelinePresentation.marketName(for: $0, in: locale) }
                        .joined(separator: "，")
                )
            }
            return parts.joined(separator: "，")
        }
        return "\(display)，\(MobileLocalizedString.resolve("没有日期记录", locale: locale))"
    }
}
