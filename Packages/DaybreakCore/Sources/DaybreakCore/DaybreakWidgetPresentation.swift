import Foundation

/// Shared, deterministic layout and formatting policy for WidgetKit presentations.
public enum DaybreakWidgetPresentation {
    public struct RecapLayout: Equatable, Sendable {
        public let contentInset: CGFloat
        public let isCompact: Bool
        public let usesHorizontalLayout: Bool
        public let summaryWidth: CGFloat
        public let gridWidth: CGFloat
    }

    public struct FavoriteStackLayout: Equatable, Sendable {
        public let cardWidth: CGFloat
        public let cardHeight: CGFloat
        public let stackStep: CGFloat
    }

    public struct PhotoGridLayout: Equatable, Sendable {
        public let columns: Int
        public let visibleImageCount: Int
        public let aspectRatio: CGFloat
    }

    public struct MonthlyRecapLayout: Equatable, Sendable {
        public let contentInset: CGFloat
        public let isCompact: Bool
        public let usesLandscapeComposition: Bool
    }
    public struct EditorialRecapLayout: Equatable, Sendable {
        public let contentInset: CGFloat
        public let isCompact: Bool
        public let usesLandscapeComposition: Bool
        public let showsPhotoMosaic: Bool
        public let showsLandscapePhotoStrip: Bool
    }

    private static func widgetContentInset(for widgetSize: CGSize) -> CGFloat {
        let width = finiteNonnegative(widgetSize.width)
        let height = finiteNonnegative(widgetSize.height)
        let shortestSide = min(width, height)
        let compactInset = min(15, shortestSide * 0.095)
        let existingLargeCanvasInset = min(18, shortestSide * 0.055)
        // Raise compact-family margins to about 15 points without changing the
        // existing large-canvas spacing. Scale down for very short canvases.
        return max(compactInset, existingLargeCanvasInset)
    }

    public static func isCompact(widgetSize: CGSize, isSmallFamily: Bool) -> Bool {
        let width = finiteNonnegative(widgetSize.width)
        let height = finiteNonnegative(widgetSize.height)
        let inset = widgetContentInset(for: widgetSize)
        return isSmallFamily
            || width - inset * 2 < 300
            || height - inset * 2 < 180
    }

    /// Splits recap summaries and calendars only when both axes can support the layout.
    public static func recapLayout(
        widgetSize: CGSize,
        hasLargeCanvas: Bool,
        isSmallFamily: Bool
    ) -> RecapLayout {
        let width = finiteNonnegative(widgetSize.width)
        let height = finiteNonnegative(widgetSize.height)
        let inset = widgetContentInset(for: widgetSize)
        let contentWidth = max(0, width - inset * 2)
        let contentHeight = max(0, height - inset * 2)
        let compact = isCompact(widgetSize: widgetSize, isSmallFamily: isSmallFamily)
        let horizontal = hasLargeCanvas && contentWidth >= 500 && contentHeight >= 220

        guard horizontal else {
            return RecapLayout(
                contentInset: inset,
                isCompact: compact,
                usesHorizontalLayout: false,
                summaryWidth: contentWidth,
                gridWidth: contentWidth
            )
        }

        let spacing: CGFloat = 12
        let minimumSummaryWidth: CGFloat = 220
        let gridWidth = min(
            420,
            min(contentWidth * 0.55, max(0, contentWidth - minimumSummaryWidth - spacing))
        )
        return RecapLayout(
            contentInset: inset,
            isCompact: compact,
            usesHorizontalLayout: true,
            summaryWidth: max(0, contentWidth - gridWidth - spacing),
            gridWidth: gridWidth
        )
    }

    /// Selects an editorial composition from measured widget bounds, including short-wide canvases.
    public static func monthlyRecapLayout(widgetSize: CGSize) -> MonthlyRecapLayout {
        let width = finiteNonnegative(widgetSize.width)
        let height = finiteNonnegative(widgetSize.height)
        let inset = widgetContentInset(for: widgetSize)
        let contentWidth = max(0, width - inset * 2)
        let contentHeight = max(0, height - inset * 2)

        return MonthlyRecapLayout(
            contentInset: inset,
            isCompact: contentWidth < 320 || contentHeight < 190,
            usesLandscapeComposition: contentWidth >= 500 && contentWidth >= contentHeight * 1.25
        )
    }

    /// Measures the shared canvas policy used by maximum-size annual and historical
    /// recaps. Short-wide canvases keep a compact horizontal composition instead
    /// of stacking content into a clipped column.
    public static func editorialRecapLayout(widgetSize: CGSize) -> EditorialRecapLayout {
        let width = finiteNonnegative(widgetSize.width)
        let height = finiteNonnegative(widgetSize.height)
        let inset = widgetContentInset(for: widgetSize)
        let contentWidth = max(0, width - inset * 2)
        let contentHeight = max(0, height - inset * 2)
        let landscape = contentWidth >= 500 && contentWidth >= contentHeight * 1.25

        return EditorialRecapLayout(
            contentInset: inset,
            isCompact: contentWidth < 320 || contentHeight < 190,
            usesLandscapeComposition: landscape,
            showsPhotoMosaic: contentWidth >= 300 && contentHeight >= 220,
            showsLandscapePhotoStrip: landscape && contentHeight >= 110
        )
    }

    /// Fits a seven-column month calendar to both the available width and height.
    public static func monthlyGridCellSize(
        in size: CGSize,
        visibleWeekCount: Int
    ) -> CGFloat {
        let width = finiteNonnegative(size.width)
        let height = finiteNonnegative(size.height)
        guard width > 0, height > 0 else { return 0 }

        let weeks = min(6, max(1, visibleWeekCount))
        let widthBound = max(0, (width - 12) / 7)
        let heightBound = max(0, (height - 40) / CGFloat(weeks))
        return min(40, min(widthBound, heightBound))
    }

    /// Fits the annual month grid to available cell width and the number of rows.
    public static func annualMonthCellHeight(
        in size: CGSize,
        columnCount: Int
    ) -> CGFloat {
        let width = finiteNonnegative(size.width)
        let height = finiteNonnegative(size.height)
        let columns = min(12, max(1, columnCount))
        let rows = (12 + columns - 1) / columns
        let widthBound = max(0, (width - CGFloat((columns - 1) * 4)) / CGFloat(columns))
        let heightBound = max(0, (height - 28) / CGFloat(rows))
        return min(64, min(widthBound, heightBound))
    }

    /// Keeps the favorite-card stack within its measured bounds, including rotation allowance.
    public static func favoriteStackLayout(
        in size: CGSize,
        imageCount: Int
    ) -> FavoriteStackLayout {
        let width = finiteNonnegative(size.width)
        let height = finiteNonnegative(size.height)
        guard width > 0, height > 0, imageCount > 0 else {
            return FavoriteStackLayout(cardWidth: 0, cardHeight: 0, stackStep: 0)
        }

        let cardHeight = min(height * 0.9, width * 0.82 / 1.22)
        let cardWidth = cardHeight * 1.22
        let rotationAllowance = cardHeight * 0.04
        let spreadWidth = max(0, width - cardWidth - rotationAllowance)
        let stackStep = imageCount > 1
            ? min(cardWidth * 0.18, spreadWidth / CGFloat(imageCount - 1))
            : 0
        return FavoriteStackLayout(
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            stackStep: stackStep
        )
    }

    /// Selects a bounded, deduplicated photo sample across the observed months
    /// in one annual range. Missing months and duplicate image content do not
    /// receive placeholder entries.
    public static func annualPhotoSample(
        occurrences: [WallpaperOccurrence],
        eligibleMonths: [RecapMonth],
        range: LocalDateRange,
        asOf: LocalDate,
        preferredMarket: Market? = nil,
        maximumImages: Int
    ) -> [WallpaperOccurrence] {
        guard maximumImages > 0, !eligibleMonths.isEmpty else { return [] }

        let eligibleMonthKeys = Set(eligibleMonths.map {
            YearMonth(year: $0.year, month: $0.month)
        })
        let candidates = GalleryOccurrenceSelector.uniqueSorted(
            OccurrenceIndex.latest(occurrences).filter {
                range.contains($0.localDate)
                    && $0.localDate <= asOf
                    && eligibleMonthKeys.contains(
                        YearMonth(year: $0.localDate.year, month: $0.localDate.month)
                    )
            },
            preferredMarket: preferredMarket
        )
        let byMonth = Dictionary(grouping: candidates, by: { $0.localDate.month })
        let months = byMonth.keys.sorted()
        guard !months.isEmpty else { return [] }

        let sampleCount = min(maximumImages, months.count)
        let monthIndexes: [Int]
        if sampleCount == 1 {
            monthIndexes = [months.count - 1]
        } else {
            monthIndexes = (0..<sampleCount).map {
                $0 * (months.count - 1) / (sampleCount - 1)
            }
        }

        return monthIndexes.compactMap { index in
            byMonth[months[index]]?.first
        }
        .sorted { $0.localDate < $1.localDate }
    }

    /// Samples one distinct image/year for the historical timeline, newest
    /// first. Coverage remains calculated from every matching year separately.
    public static func onThisDayPhotoSample(
        occurrences: [WallpaperOccurrence],
        maximumImages: Int
    ) -> [WallpaperOccurrence] {
        guard maximumImages > 0 else { return [] }

        var seenYears = Set<Int>()
        return GalleryOccurrenceSelector.uniqueSorted(OccurrenceIndex.latest(occurrences))
            .filter { seenYears.insert($0.localDate.year).inserted }
            .prefix(maximumImages)
            .map { $0 }
    }

    /// Counts matching years not represented by the visible occurrence sample.
    public static func remainingOnThisDayYearCount(
        observedYearCount: Int,
        representedOccurrences: [WallpaperOccurrence]
    ) -> Int {
        max(0, observedYearCount - Set(representedOccurrences.map(\.localDate.year)).count)
    }

    public static func remainingSampleImageCount(
        sampledImageCount: Int,
        visibleImageCount: Int
    ) -> Int {
        max(0, sampledImageCount - max(0, visibleImageCount))
    }

    /// Reserves the summary rows rendered above an On This Day image grid.
    public static func onThisDayGridReservedHeight(
        isCompact: Bool,
        showsCoverageProgress: Bool,
        showsArchiveRow: Bool
    ) -> CGFloat {
        let headerHeight: CGFloat = isCompact ? 18 : 24
        let metadataRowHeight: CGFloat = isCompact ? 14 : 16
        let progressHeight: CGFloat = showsCoverageProgress ? (isCompact ? 5 : 6) : 0
        let archiveHeight = showsArchiveRow ? metadataRowHeight : 0
        let rowSpacing: CGFloat = isCompact ? 5 : 8
        let spacingCount = 2
            + (showsCoverageProgress ? 1 : 0)
            + (showsArchiveRow ? 1 : 0)

        return headerHeight
            + metadataRowHeight
            + progressHeight
            + archiveHeight
            + rowSpacing * CGFloat(spacingCount)
    }

    public static func photoGridLayout(
        in size: CGSize,
        preferredColumnCount: Int,
        maximumImageCount: Int,
        reservedHeight: CGFloat,
        minimumCellWidth: CGFloat,
        minimumCellHeight: CGFloat = 72,
        targetAspectRatio: CGFloat,
        spacing: CGFloat = 7
    ) -> PhotoGridLayout {
        let width = finiteNonnegative(size.width)
        let height = finiteNonnegative(size.height)
        let imageCount = max(0, maximumImageCount)
        guard width > 0, height > 0, imageCount > 0 else {
            return PhotoGridLayout(columns: 1, visibleImageCount: 0, aspectRatio: 1)
        }

        let gap = finiteNonnegative(spacing)
        let minimumWidth = max(1, finiteNonnegative(minimumCellWidth))
        let availableColumns = max(1, Int((width + gap) / (minimumWidth + gap)))
        let columns = min(max(1, preferredColumnCount), availableColumns)
        let availableHeight = max(0, height - finiteNonnegative(reservedHeight))
        let minimumHeight = max(1, finiteNonnegative(minimumCellHeight))
        guard availableHeight >= minimumHeight else {
            return PhotoGridLayout(columns: columns, visibleImageCount: 0, aspectRatio: 1)
        }
        let maximumRows = Int((availableHeight + gap) / (minimumHeight + gap))
        let visibleImageCount = min(imageCount, columns * maximumRows)
        let rows = (visibleImageCount - 1) / columns + 1
        let rowHeight = max(
            1,
            (availableHeight - gap * CGFloat(rows - 1)) / CGFloat(rows)
        )
        let cellWidth = max(0, (width - gap * CGFloat(columns - 1)) / CGFloat(columns))
        let preferredAspect = max(0.1, finiteNonnegative(targetAspectRatio))
        let fittedAspect = max(preferredAspect, cellWidth / rowHeight)

        return PhotoGridLayout(
            columns: columns,
            visibleImageCount: visibleImageCount,
            aspectRatio: min(3, fittedAspect)
        )
    }

    public static func number(_ value: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.maximumFractionDigits = 0
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    public static func dayCountRatio(
        observed: Int,
        eligible: Int?,
        locale: Locale
    ) -> String {
        let observedValue = number(observed, locale: locale)
        guard let eligible, eligible > 0 else { return observedValue }
        return "\(observedValue) / \(number(eligible, locale: locale))"
    }

    public static func marketName(_ market: Market, locale: Locale) -> String? {
        guard let region = market.rawValue.split(separator: "-").last,
              region.count == 2
        else {
            return nil
        }
        let regionCode = String(region).uppercased()
        guard Locale.Region.isoRegions.contains(where: { $0.identifier == regionCode }) else {
            return nil
        }
        return locale.localizedString(forRegionCode: regionCode)
    }

    public static func occurrence(
        _ occurrence: WallpaperOccurrence,
        locale: Locale,
        dateStyle: DateFormatter.Style = .medium
    ) -> String {
        let formattedDate = date(occurrence.localDate, locale: locale, dateStyle: dateStyle)
        guard let marketName = marketName(occurrence.market, locale: locale) else {
            return formattedDate
        }
        return "\(marketName) · \(formattedDate)"
    }

    public static func month(_ date: LocalDate, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        calendar.timeZone = utc
        calendar.locale = locale
        guard let value = calendar.date(from: DateComponents(
            year: date.year,
            month: date.month,
            day: 1,
            hour: 12
        )) else {
            return date.iso8601
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = utc
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        return formatter.string(from: value)
    }

    public static func date(
        _ date: LocalDate,
        locale: Locale,
        dateStyle: DateFormatter.Style = .medium
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        calendar.timeZone = utc
        calendar.locale = locale
        guard let value = calendar.date(from: DateComponents(
            year: date.year,
            month: date.month,
            day: date.day,
            hour: 12
        )) else {
            return date.iso8601
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = utc
        formatter.dateStyle = dateStyle
        formatter.timeStyle = .none
        return formatter.string(from: value)
    }

    private static func finiteNonnegative(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }
}
