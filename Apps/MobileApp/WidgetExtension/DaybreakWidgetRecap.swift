import DaybreakCore
import Foundation
import SwiftUI
import WidgetKit

private struct WidgetRecapMetric: View {
    let value: Int
    let label: LocalizedStringKey
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(WidgetTheme.text.opacity(0.78))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            Text(value, format: .number)
                .font((compact ? Font.headline : Font.title3).weight(.semibold).monospacedDigit())
                .foregroundStyle(WidgetTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 5 : 7)
        .background(
            Color.white.opacity(0.09),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

private struct WidgetRecapSummary: View {
    let recap: DaybreakWidgetRecapSnapshot
    let locale: Locale
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 10) {
            Text(DaybreakWidgetPresentation.dayCountRatio(
                observed: recap.observedDays,
                eligible: recap.eligibleDays,
                locale: locale
            ))
            .font(compact ? .title2.weight(.semibold) : .largeTitle.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(WidgetTheme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .allowsTightening(true)

            Text("Observed days")
                .font(.caption.weight(.medium))
                .foregroundStyle(WidgetTheme.text.opacity(0.84))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)

            if recap.observedDays == 0 {
                Text("No wallpapers recorded locally this month")
                    .font(compact ? .caption : .subheadline.weight(.medium))
                    .foregroundStyle(WidgetTheme.text)
                    .lineLimit(compact ? 2 : 3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let eligibleDays = recap.eligibleDays, eligibleDays > 0 {
                ProgressView(
                    value: Double(recap.observedDays),
                    total: Double(eligibleDays)
                )
                .tint(WidgetTheme.accent)
                .accessibilityLabel("Local observation coverage")
            } else if recap.eligibleDays == nil {
                Text("Coverage unavailable")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                Text("No eligible days")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            if recap.observedDays > 0 {
                HStack(spacing: compact ? 6 : 8) {
                    WidgetRecapMetric(value: recap.uniqueImageCount, label: "Unique images", compact: compact)
                    WidgetRecapMetric(value: recap.favoriteImageCount, label: "Favorites", compact: compact)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MonthlyRecapPhoto: Identifiable {
    let wallpaperID: WallpaperID
    let title: String?
    let occurrence: WallpaperOccurrence
    let data: Data

    var id: WallpaperID { wallpaperID }
}

private struct MonthlyRecapPhotoTile: View {
    let photo: MonthlyRecapPhoto
    let locale: Locale
    let isFeatured: Bool

    private var occurrenceText: String {
        DaybreakWidgetPresentation.occurrence(
            photo.occurrence,
            locale: locale,
            dateStyle: .medium
        )
    }

    private var accessibilityText: String {
        let title = photo.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? String(localized: "Untitled wallpaper", locale: locale)
        let sourceOccurrence = DaybreakWidgetPresentation.occurrence(
            photo.occurrence,
            locale: locale,
            dateStyle: .full
        )
        return "\(title), \(sourceOccurrence)"
    }

    var body: some View {
        WidgetImageTile(
            data: photo.data,
            symbol: "photo",
            cornerRadius: isFeatured ? 16 : 12
        ) {
            if isFeatured {
                VStack(alignment: .leading, spacing: 4) {
                    Spacer(minLength: 0)
                    widgetTitle(photo.title)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: occurrenceText)
                        .font(.caption)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(WidgetTheme.text)
                .padding(12)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .widgetPhotoLink(WidgetPhotoTarget.photo(
            occurrence: photo.occurrence,
            wallpaperID: photo.wallpaperID,
            origin: .month,
            fallback: DaybreakWidgetLink.month(
                year: photo.occurrence.localDate.year,
                month: photo.occurrence.localDate.month
            )
        ))
    }
}

private struct MonthlyPhotoMosaic: View {
    let photos: [MonthlyRecapPhoto]
    let locale: Locale

    var body: some View {
        GeometryReader { geometry in
            let columnCount = photos.count == 1 ? 1 : 2
            let rowCount = max(1, (photos.count + columnCount - 1) / columnCount)
            let spacing: CGFloat = 8
            let rowSpacing = CGFloat(max(0, rowCount - 1)) * spacing
            let cardHeight = max(0, (geometry.size.height - rowSpacing) / CGFloat(rowCount))
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: spacing),
                    count: columnCount
                ),
                alignment: .leading,
                spacing: spacing
            ) {
                ForEach(photos) { photo in
                    MonthlyRecapPhotoTile(photo: photo, locale: locale, isFeatured: false)
                        .frame(height: cardHeight)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct MonthlyRecapEditorialView: View {
    let recap: DaybreakWidgetRecapSnapshot
    let photos: [MonthlyRecapPhoto]
    let locale: Locale

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.monthlyRecapLayout(widgetSize: geometry.size)
            VStack(alignment: .leading, spacing: layout.isCompact ? 6 : 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("This month's recap")
                        .font(layout.isCompact ? .caption.weight(.semibold) : .headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(DaybreakWidgetPresentation.month(recap.rangeStart, locale: locale))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WidgetTheme.text.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .foregroundStyle(WidgetTheme.text)

                if photos.isEmpty {
                    emptyPhotoContent(layout: layout, size: geometry.size)
                } else if layout.usesLandscapeComposition {
                    landscapePhotoContent(layout: layout)
                } else {
                    portraitPhotoContent(layout: layout)
                }
            }
            .padding(layout.contentInset)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func emptyPhotoContent(
        layout: DaybreakWidgetPresentation.MonthlyRecapLayout,
        size: CGSize
    ) -> some View {
        if layout.usesLandscapeComposition && !layout.isCompact {
            HStack(spacing: 12) {
                WidgetRecapSummary(recap: recap, locale: locale, compact: true)
                    .frame(width: size.width * 0.38)
                MonthlyObservationGrid(recap: recap, locale: locale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if layout.isCompact {
            WidgetRecapSummary(recap: recap, locale: locale, compact: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 8) {
                WidgetRecapSummary(recap: recap, locale: locale, compact: false)
                MonthlyObservationGrid(recap: recap, locale: locale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func landscapePhotoContent(
        layout: DaybreakWidgetPresentation.MonthlyRecapLayout
    ) -> some View {
        GeometryReader { geometry in
            let spacing: CGFloat = 10
            let availableWidth = max(0, geometry.size.width - spacing)
            let heroWidth = availableWidth * (layout.isCompact ? 0.53 : 0.54)
            HStack(spacing: spacing) {
                MonthlyRecapPhotoTile(photo: photos[0], locale: locale, isFeatured: true)
                    .frame(width: heroWidth)
                VStack(alignment: .leading, spacing: 8) {
                    WidgetRecapSummary(recap: recap, locale: locale, compact: true)
                    if !layout.isCompact && photos.count > 1 {
                        MonthlyPhotoMosaic(photos: Array(photos.dropFirst()), locale: locale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if !layout.isCompact {
                        MonthlyObservationGrid(recap: recap, locale: locale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func portraitPhotoContent(
        layout: DaybreakWidgetPresentation.MonthlyRecapLayout
    ) -> some View {
        GeometryReader { geometry in
            let heroHeight = geometry.size.height * (layout.isCompact ? 0.38 : 0.43)
            let summaryWidth = min(150, geometry.size.width * 0.40)
            VStack(spacing: 8) {
                MonthlyRecapPhotoTile(photo: photos[0], locale: locale, isFeatured: true)
                    .frame(height: heroHeight)
                HStack(spacing: 8) {
                    WidgetRecapSummary(recap: recap, locale: locale, compact: true)
                        .frame(width: summaryWidth)
                    if photos.count > 1 {
                        MonthlyPhotoMosaic(photos: Array(photos.dropFirst()), locale: locale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        MonthlyObservationGrid(recap: recap, locale: locale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

struct RecapWidgetView: View {

    let entry: DaybreakWidgetEntry
    init(entry: DaybreakWidgetEntry) {
        self.entry = entry
    }
    @Environment(\.widgetFamily) private var family

    private var monthlyPhotos: [MonthlyRecapPhoto] {
        guard family.isMaximumRecapFamily,
              let snapshot = entry.snapshot
        else {
            return []
        }
        return snapshot.monthlyImages.compactMap { image in
            guard let occurrence = image.occurrence,
                  let data = entry.thumbnailDataByID[image.wallpaperID]
            else {
                return nil
            }
            return MonthlyRecapPhoto(
                wallpaperID: image.wallpaperID,
                title: image.title,
                occurrence: occurrence,
                data: data
            )
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.recapLayout(
                widgetSize: geometry.size,
                hasLargeCanvas: family.hasLargeCanvas,
                isSmallFamily: family == .systemSmall
            )
            ZStack {
                if let recap = entry.snapshot?.recap {
                    if family.isMaximumRecapFamily {
                        MonthlyRecapEditorialView(
                            recap: recap,
                            photos: monthlyPhotos,
                            locale: entry.locale
                        )
                    } else {
                        recapContent(recap, size: geometry.size)
                    }
                } else {
                    emptyState(
                        entry: entry,
                        noSnapshot: "Open Daybreak to refresh local widget data",
                        noContent: "Open Daybreak to update this month's recap",
                        symbol: "chart.bar.xaxis"
                    )
                    .padding(layout.contentInset)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .containerBackground(for: .widget) {
            WidgetTheme.background
        }
        .widgetURL(WidgetPhotoTarget.month(entry.snapshot?.recap))
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func recapContent(
        _ recap: DaybreakWidgetRecapSnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.recapLayout(
            widgetSize: size,
            hasLargeCanvas: family.hasLargeCanvas,
            isSmallFamily: family == .systemSmall
        )

        VStack(alignment: .leading, spacing: layout.isCompact ? 7 : 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("This month's recap")
                    .font(layout.isCompact ? .caption.weight(.semibold) : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text(DaybreakWidgetPresentation.month(recap.rangeStart, locale: entry.locale))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .foregroundStyle(WidgetTheme.text)

            if layout.usesHorizontalLayout {
                HStack(alignment: .center, spacing: 12) {
                    WidgetRecapSummary(recap: recap, locale: entry.locale, compact: layout.isCompact)
                        .frame(width: layout.summaryWidth)
                        .frame(maxHeight: .infinity, alignment: .center)
                    MonthlyObservationGrid(recap: recap, locale: entry.locale)
                        .frame(width: layout.gridWidth)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if family.hasLargeCanvas {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetRecapSummary(recap: recap, locale: entry.locale, compact: layout.isCompact)
                    MonthlyObservationGrid(recap: recap, locale: entry.locale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                WidgetRecapSummary(recap: recap, locale: entry.locale, compact: layout.isCompact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(layout.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

}

struct AnnualRecapWidgetView: View {
    let entry: DaybreakWidgetEntry
    init(entry: DaybreakWidgetEntry) {
        self.entry = entry
    }
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.recapLayout(
                widgetSize: geometry.size,
                hasLargeCanvas: family.hasLargeCanvas,
                isSmallFamily: family == .systemSmall
            )
            ZStack {
                if let recap = entry.snapshot?.annualRecap {
                    if family.isMaximumRecapFamily {
                        annualEditorialContent(recap, size: geometry.size)
                    } else {
                        annualContent(recap, size: geometry.size)
                    }
                } else {
                    emptyState(
                        entry: entry,
                        noSnapshot: "Open Daybreak to refresh local widget data",
                        noContent: "Open Daybreak to build this year's recap",
                        symbol: "calendar"
                    )
                    .padding(layout.contentInset)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .containerBackground(for: .widget) {
            WidgetTheme.background
        }
        .widgetURL(WidgetPhotoTarget.year(entry.snapshot?.annualRecap))
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func annualContent(
        _ recap: DaybreakWidgetAnnualRecapSnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.recapLayout(
            widgetSize: size,
            hasLargeCanvas: family.hasLargeCanvas,
            isSmallFamily: family == .systemSmall
        )
        let showsMonths = recap.observedDays > 0

        VStack(alignment: .leading, spacing: layout.isCompact ? 6 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("This year's recap")
                    .font(layout.isCompact ? .caption.weight(.semibold) : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text(verbatim: DaybreakWidgetPresentation.number(recap.rangeStart.year, locale: entry.locale))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(WidgetTheme.text)

            if layout.usesHorizontalLayout, showsMonths {
                HStack(alignment: .center, spacing: 12) {
                    annualSummary(recap, compact: layout.isCompact)
                        .frame(width: layout.summaryWidth)
                        .frame(maxHeight: .infinity, alignment: .center)
                    AnnualMonthGrid(recap: recap, locale: entry.locale, columns: family.recapMonthColumns)
                        .frame(width: layout.gridWidth)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if family.hasLargeCanvas, showsMonths {
                VStack(alignment: .leading, spacing: 8) {
                    annualSummary(recap, compact: layout.isCompact)
                    AnnualMonthGrid(recap: recap, locale: entry.locale, columns: family.recapMonthColumns)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                annualSummary(recap, compact: layout.isCompact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(layout.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func annualSummary(
        _ recap: DaybreakWidgetAnnualRecapSnapshot,
        compact: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 10) {
            Text(DaybreakWidgetPresentation.dayCountRatio(
                observed: recap.observedDays,
                eligible: recap.eligibleDays,
                locale: entry.locale
            ))
            .font(compact ? .title2.weight(.semibold) : .largeTitle.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(WidgetTheme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .allowsTightening(true)

            Text("Observed days")
                .font(.caption.weight(.medium))
                .foregroundStyle(WidgetTheme.text.opacity(0.84))
                .lineLimit(2)
                .minimumScaleFactor(0.75)

            if recap.observedDays == 0 {
                Text("No wallpapers recorded locally this year")
                    .font(compact ? .caption : .subheadline.weight(.medium))
                    .foregroundStyle(WidgetTheme.text)
                    .lineLimit(compact ? 2 : 3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let eligibleDays = recap.eligibleDays, eligibleDays > 0 {
                ProgressView(
                    value: Double(recap.observedDays),
                    total: Double(eligibleDays)
                )
                .tint(.white)
                .accessibilityLabel("Local observation coverage")
                .accessibilityValue(Text(verbatim: DaybreakWidgetPresentation.dayCountRatio(
                    observed: recap.observedDays,
                    eligible: eligibleDays,
                    locale: entry.locale
                )))
            } else if recap.eligibleDays == nil {
                Text("Coverage unavailable")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                Text("No eligible days")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            if recap.observedDays > 0 {
                HStack(spacing: compact ? 6 : 10) {
                    WidgetRecapMetric(value: recap.uniqueImageCount, label: "Unique images", compact: compact)
                    WidgetRecapMetric(value: recap.favoriteImageCount, label: "Favorites", compact: compact)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension AnnualRecapWidgetView {
    @ViewBuilder
    private func annualEditorialContent(
        _ recap: DaybreakWidgetAnnualRecapSnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.editorialRecapLayout(widgetSize: size)
        let contentHeight = max(0, size.height - layout.contentInset * 2)
        let images = (entry.snapshot?.annualImages ?? []).filter {
            $0.occurrence != nil && entry.thumbnailDataByID[$0.wallpaperID] != nil
        }
        let canShowPhotos = layout.showsPhotoMosaic
            && (layout.usesLandscapeComposition || contentHeight >= 340)
            && !dynamicTypeSize.isAccessibilitySize
        let monthColumns = dynamicTypeSize.isAccessibilitySize && !layout.usesLandscapeComposition
            ? 4
            : family.recapMonthColumns

        if layout.usesLandscapeComposition {
            HStack(alignment: .center, spacing: 12) {
                if canShowPhotos, !images.isEmpty {
                    AnnualRecapPhotoMosaic(
                        images: images,
                        thumbnailDataByID: entry.thumbnailDataByID,
                        locale: entry.locale,
                        isLandscape: true
                    )
                    .frame(maxWidth: size.width * 0.5, maxHeight: .infinity)
                }

                VStack(alignment: .leading, spacing: layout.isCompact ? 5 : 8) {
                    annualEditorialHeader(recap, compact: layout.isCompact)
                    annualSummary(recap, compact: true)
                    if recap.observedDays > 0 {
                        AnnualMonthGrid(
                            recap: recap,
                            locale: entry.locale,
                            columns: monthColumns
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if recap.observedDays > 0 && images.isEmpty {
                        annualPhotoCacheNote(compact: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .padding(layout.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            VStack(alignment: .leading, spacing: layout.isCompact ? 5 : 8) {
                annualEditorialHeader(recap, compact: layout.isCompact)
                if canShowPhotos, !images.isEmpty {
                    AnnualRecapPhotoMosaic(
                        images: images,
                        thumbnailDataByID: entry.thumbnailDataByID,
                        locale: entry.locale,
                        isLandscape: false
                    )
                    .frame(height: min(260, contentHeight * 0.36))
                } else if recap.observedDays > 0 && images.isEmpty {
                    annualPhotoCacheNote(compact: layout.isCompact)
                }
                annualSummary(recap, compact: true)
                if recap.observedDays > 0 {
                    AnnualMonthGrid(
                        recap: recap,
                        locale: entry.locale,
                        columns: family.recapMonthColumns
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(layout.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func annualEditorialHeader(
        _ recap: DaybreakWidgetAnnualRecapSnapshot,
        compact: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("This year's recap")
                .font(compact ? .caption.weight(.semibold) : .headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Text(verbatim: DaybreakWidgetPresentation.number(recap.rangeStart.year, locale: entry.locale))
                .font(compact
                    ? .title3.weight(.bold).monospacedDigit()
                    : .largeTitle.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .foregroundStyle(WidgetTheme.text)
        .accessibilityElement(children: .combine)
    }

    private func annualPhotoCacheNote(compact: Bool) -> some View {
        Label("No photos from this year are cached locally", systemImage: "photo")
            .font(compact ? .caption2 : .caption)
            .foregroundStyle(WidgetTheme.text.opacity(0.82))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

