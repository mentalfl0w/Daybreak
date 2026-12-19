import DaybreakCore
import Foundation
import SwiftUI
import WidgetKit

struct OnThisDayWidgetView: View {
    let entry: DaybreakWidgetEntry
    init(entry: DaybreakWidgetEntry) {
        self.entry = entry
    }
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var primaryDestination: URL {
        WidgetPhotoTarget.onThisDay(entry.snapshot?.onThisDay)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.recapLayout(
                widgetSize: geometry.size,
                hasLargeCanvas: family.hasLargeCanvas,
                isSmallFamily: family == .systemSmall
            )
            ZStack {
                if let recap = entry.snapshot?.onThisDay {
                    onThisDayContent(recap, size: geometry.size)
                } else {
                    emptyState(
                        entry: entry,
                        noSnapshot: "Open Daybreak to refresh local widget data",
                        noContent: "Open Daybreak to build On This Day data",
                        symbol: "clock.arrow.circlepath"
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
        .widgetURL(primaryDestination)
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func onThisDayContent(
        _ recap: DaybreakWidgetOnThisDaySnapshot,
        size: CGSize
    ) -> some View {
        if family.isMaximumRecapFamily {
            onThisDayEditorialContent(recap, size: size)
        } else {
            legacyOnThisDayContent(recap, size: size)
        }
    }

    private func legacyOnThisDayContent(
        _ recap: DaybreakWidgetOnThisDaySnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.recapLayout(
            widgetSize: size,
            hasLargeCanvas: family.hasLargeCanvas,
            isSmallFamily: family == .systemSmall
        )
        let contentSize = CGSize(
            width: max(0, size.width - layout.contentInset * 2),
            height: max(0, size.height - layout.contentInset * 2)
        )
        let compact = layout.isCompact
        let hasCoverageProgress = (recap.eligibleYearCount ?? 0) > 0
            && recap.eligibleObservedYearCount != nil
        let hasArchiveRow = (recap.preObservationArchiveYearCount ?? 0) > 0
        let gridLayout = DaybreakWidgetPresentation.photoGridLayout(
            in: contentSize,
            preferredColumnCount: family.favoriteColumns,
            maximumImageCount: family == .systemSmall
                ? 0 : min(recap.images.count, family.maximumOnThisDayImages),
            reservedHeight: DaybreakWidgetPresentation.onThisDayGridReservedHeight(
                isCompact: compact,
                showsCoverageProgress: hasCoverageProgress,
                showsArchiveRow: hasArchiveRow
            ),
            minimumCellWidth: compact ? 96 : 112,
            minimumCellHeight: compact ? 56 : 72,
            targetAspectRatio: compact ? 1.7 : 1.3
        )
        let hiddenSampleImageCount = DaybreakWidgetPresentation.remainingSampleImageCount(
            sampledImageCount: recap.images.count,
            visibleImageCount: gridLayout.visibleImageCount
        )

        return ViewThatFits(in: .vertical) {
            onThisDayPresentation(
                recap,
                compact: compact,
                hiddenSampleImageCount: hiddenSampleImageCount,
                gridLayout: gridLayout
            )
            onThisDayPresentation(
                recap,
                compact: true,
                hiddenSampleImageCount: recap.images.count,
                gridLayout: nil
            )
        }
        .padding(layout.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func onThisDayEditorialContent(
        _ recap: DaybreakWidgetOnThisDaySnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.editorialRecapLayout(widgetSize: size)
        let contentHeight = max(0, size.height - layout.contentInset * 2)
        let imagesByOccurrenceID = Dictionary(uniqueKeysWithValues: recap.images.map {
            ($0.id, $0)
        })
        let distinctYearImages = DaybreakWidgetPresentation.onThisDayPhotoSample(
            occurrences: recap.images.map(\.occurrence),
            maximumImages: family.maximumOnThisDayImages
        )
        .compactMap { imagesByOccurrenceID[$0.id] }

        let visibleImageCount: Int
        if layout.usesLandscapeComposition {
            visibleImageCount = layout.showsLandscapePhotoStrip
                ? min(distinctYearImages.count, dynamicTypeSize.isAccessibilitySize ? 1 : family.maximumOnThisDayImages)
                : 0
        } else if dynamicTypeSize.isAccessibilitySize {
            visibleImageCount = min(distinctYearImages.count, 1)
        } else {
            let summaryHeight: CGFloat = layout.isCompact ? 130 : 190
            let remainingHeight = max(0, contentHeight - summaryHeight)
            let galleryCapacity = remainingHeight < 110
                ? 0
                : 1 + Int((remainingHeight - 110) / 52)
            visibleImageCount = min(distinctYearImages.count, galleryCapacity)
        }
        let visibleImages = Array(distinctYearImages.prefix(visibleImageCount))
        let hiddenYearCount = DaybreakWidgetPresentation.remainingOnThisDayYearCount(
            observedYearCount: recap.observedYearCount,
            representedOccurrences: visibleImages.map(\.occurrence)
        )

        return Group {
        if layout.usesLandscapeComposition {
            HStack(alignment: .center, spacing: 12) {
                OnThisDayEditorialSummary(
                    recap: recap,
                    locale: entry.locale,
                    hiddenYearCount: hiddenYearCount,
                    compact: layout.isCompact
                )
                .frame(
                    width: dynamicTypeSize.isAccessibilitySize
                        ? min(360, max(260, (size.width - layout.contentInset * 2) * 0.52))
                        : min(250, max(190, (size.width - layout.contentInset * 2) * 0.35))
                )
                .frame(maxHeight: .infinity, alignment: .leading)

                if !visibleImages.isEmpty {
                    OnThisDayEditorialTimeline(
                        images: visibleImages,
                        thumbnailDataByID: entry.thumbnailDataByID,
                        locale: entry.locale,
                        fallback: DaybreakWidgetLink.onThisDay(date: recap.asOf, market: recap.market),
                        isLandscape: true,
                        isCompact: layout.isCompact
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(layout.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            VStack(alignment: .leading, spacing: layout.isCompact ? 5 : 9) {
                OnThisDayEditorialSummary(
                    recap: recap,
                    locale: entry.locale,
                    hiddenYearCount: hiddenYearCount,
                    compact: layout.isCompact
                )
                if !visibleImages.isEmpty {
                    OnThisDayEditorialTimeline(
                        images: visibleImages,
                        thumbnailDataByID: entry.thumbnailDataByID,
                        locale: entry.locale,
                        fallback: DaybreakWidgetLink.onThisDay(date: recap.asOf, market: recap.market),
                        isLandscape: false,
                        isCompact: layout.isCompact
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(layout.contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        }
    }

    @ViewBuilder
    private func onThisDayPresentation(
        _ recap: DaybreakWidgetOnThisDaySnapshot,
        compact: Bool,
        hiddenSampleImageCount: Int,
        gridLayout: DaybreakWidgetPresentation.PhotoGridLayout?
    ) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            OnThisDayWidgetSummary(
                recap: recap,
                locale: entry.locale,
                compact: compact,
                hiddenSampleImageCount: hiddenSampleImageCount
            )

            if recap.images.isEmpty {
                Text(recap.eligibleYearCount == 0
                    ? "No earlier dates are eligible yet"
                    : "No earlier wallpapers recorded for this date")
                    .font(compact ? .caption : .subheadline.weight(.medium))
                    .foregroundStyle(WidgetTheme.text)
                    .lineLimit(compact ? 3 : 4)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if let gridLayout, gridLayout.visibleImageCount > 0 {
                let visibleImages = Array(recap.images.prefix(gridLayout.visibleImageCount))
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 7),
                        count: gridLayout.columns
                    ),
                    spacing: 7
                ) {
                    ForEach(visibleImages) { image in
                        Link(destination: WidgetPhotoTarget.photo(
                            occurrence: image.occurrence,
                            wallpaperID: image.wallpaperID,
                            origin: .onThisDay,
                            fallback: DaybreakWidgetLink.onThisDay(date: recap.asOf, market: recap.market)
                        )) {
                            WidgetImageTile(
                                data: entry.thumbnailDataByID[image.wallpaperID],
                                symbol: "clock.arrow.circlepath"
                            ) {
                                OnThisDayImageCaption(
                                    title: image.title,
                                    occurrence: image.occurrence,
                                    locale: entry.locale
                                )
                            }
                            .aspectRatio(gridLayout.aspectRatio, contentMode: .fit)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                Text("Open Daybreak to view these sampled wallpapers")
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

private struct OnThisDayWidgetSummary: View {
    let recap: DaybreakWidgetOnThisDaySnapshot
    let locale: Locale
    let compact: Bool
    let hiddenSampleImageCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("On This Day")
                    .font(compact ? .caption.weight(.semibold) : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if hiddenSampleImageCount > 0 {
                    HStack(spacing: 3) {
                        Text(verbatim: "+" + DaybreakWidgetPresentation.number(
                            hiddenSampleImageCount,
                            locale: locale
                        ))
                        Text("more in sample")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WidgetTheme.text.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .accessibilityElement(children: .combine)
                }
                Text(DaybreakWidgetPresentation.date(
                    recap.asOf,
                    locale: locale,
                    dateStyle: .short
                ))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(WidgetTheme.text.opacity(0.82))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            }
            .foregroundStyle(WidgetTheme.text)

            if let eligibleYears = recap.eligibleYearCount, eligibleYears > 0 {
                if let locallyObservedYears = recap.eligibleObservedYearCount {
                    HStack(spacing: 4) {
                        Text("Local coverage")
                            .font(.caption2)
                            .foregroundStyle(WidgetTheme.text.opacity(0.82))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        Text(verbatim: DaybreakWidgetPresentation.dayCountRatio(
                            observed: locallyObservedYears,
                            eligible: eligibleYears,
                            locale: locale
                        ))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WidgetTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    }
                    ProgressView(
                        value: Double(locallyObservedYears),
                        total: Double(eligibleYears)
                    )
                    .tint(WidgetTheme.accent)
                    .accessibilityLabel("Local observation coverage")
                } else {
                    Text("Coverage unavailable")
                        .font(.caption2)
                        .foregroundStyle(WidgetTheme.text.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else if recap.eligibleYearCount == 0 {
                Text("No eligible years")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text("Coverage unavailable")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if let archivedYears = recap.preObservationArchiveYearCount, archivedYears > 0 {
                HStack(spacing: 4) {
                    Text("Archived years")
                        .font(.caption2)
                        .foregroundStyle(WidgetTheme.text.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text(verbatim: DaybreakWidgetPresentation.number(archivedYears, locale: locale))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WidgetTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
        }
    }
}

private struct OnThisDayEditorialSummary: View {
    let recap: DaybreakWidgetOnThisDaySnapshot
    let locale: Locale
    let hiddenYearCount: Int
    let compact: Bool

    private var dateAndMarket: String {
        let date = DaybreakWidgetPresentation.date(
            recap.asOf,
            locale: locale,
            dateStyle: compact ? .medium : .long
        )
        let market = DaybreakWidgetPresentation.marketName(recap.market, locale: locale)
            ?? recap.market.rawValue
        return "\(date) · \(market)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 7) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On This Day")
                        .font(compact ? .caption.weight(.semibold) : .headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(verbatim: dateAndMarket)
                        .font(compact ? .caption2 : .subheadline)
                        .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        .lineLimit(compact ? 2 : 2)
                        .minimumScaleFactor(0.65)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: DaybreakWidgetPresentation.number(
                        recap.observedYearCount,
                        locale: locale
                    ))
                    .font(compact ? .title2.weight(.semibold) : .largeTitle.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    Text("Earlier years")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .accessibilityElement(children: .combine)
            }

            if let eligibleYears = recap.eligibleYearCount, eligibleYears > 0 {
                if let observedYears = recap.eligibleObservedYearCount {
                    let coverage = DaybreakWidgetPresentation.dayCountRatio(
                        observed: observedYears,
                        eligible: eligibleYears,
                        locale: locale
                    )
                    HStack(spacing: 4) {
                        Text("Local coverage")
                            .font(.caption2)
                            .foregroundStyle(WidgetTheme.text.opacity(0.78))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        Text(verbatim: coverage)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(WidgetTheme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    ProgressView(
                        value: Double(observedYears),
                        total: Double(eligibleYears)
                    )
                    .tint(WidgetTheme.accent)
                    .accessibilityLabel("Local observation coverage")
                    .accessibilityValue(Text(verbatim: coverage))
                } else {
                    Text("Coverage unavailable")
                        .font(.caption2)
                        .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else if recap.eligibleYearCount == 0 {
                Text("No eligible years")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
            } else {
                Text("Coverage unavailable")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if let archivedYears = recap.preObservationArchiveYearCount, archivedYears > 0 {
                HStack(spacing: 4) {
                    Text("Archived years")
                        .font(.caption2)
                        .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(verbatim: DaybreakWidgetPresentation.number(archivedYears, locale: locale))
                        .font(.caption2.monospacedDigit())
                }
            }

            if hiddenYearCount > 0 {
                HStack(spacing: 4) {
                    Text(verbatim: "+" + DaybreakWidgetPresentation.number(hiddenYearCount, locale: locale))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                    Text("years not shown")
                        .font(.caption2)
                }
                .foregroundStyle(WidgetTheme.text.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
            }

            if recap.observedYearCount == 0 {
                Text(recap.eligibleYearCount == 0
                    ? "No earlier dates are eligible yet"
                    : "No earlier wallpapers recorded for this date")
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(WidgetTheme.text)
                    .lineLimit(compact ? 2 : 3)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(WidgetTheme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private struct OnThisDayEditorialTimeline: View {
    let images: [DaybreakWidgetOnThisDayImageSnapshot]
    let thumbnailDataByID: [WallpaperID: Data]
    let locale: Locale
    let fallback: URL
    let isLandscape: Bool
    let isCompact: Bool

    var body: some View {
        GeometryReader { geometry in
            if let hero = images.first {
                if isLandscape {
                    HStack(spacing: 8) {
                        photoLink(hero, isHero: true)
                            .frame(
                                width: images.count > 1 ? geometry.size.width * 0.5 : geometry.size.width,
                                height: geometry.size.height
                            )
                        if images.count > 1 {
                            VStack(spacing: isCompact ? 3 : 6) {
                                ForEach(Array(images.dropFirst()), id: \.id) { image in
                                    timelineRow(image)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        photoLink(hero, isHero: true)
                            .frame(height: images.count > 1
                                ? min(220, max(95, geometry.size.height * 0.34))
                                : geometry.size.height)
                        if images.count > 1 {
                            VStack(spacing: 3) {
                                ForEach(Array(images.dropFirst()), id: \.id) { image in
                                    timelineRow(image)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func photoLink(
        _ image: DaybreakWidgetOnThisDayImageSnapshot,
        isHero: Bool
    ) -> some View {
        Link(destination: WidgetPhotoTarget.photo(
            occurrence: image.occurrence,
            wallpaperID: image.wallpaperID,
            origin: .onThisDay,
            fallback: fallback
        )) {
            WidgetEditorialPhotoTile(
                data: thumbnailDataByID[image.wallpaperID],
                title: image.title,
                occurrence: image.occurrence,
                locale: locale,
                symbol: "clock.arrow.circlepath",
                isHero: isHero
            )
        }
        .buttonStyle(.plain)
    }

    private func timelineRow(_ image: DaybreakWidgetOnThisDayImageSnapshot) -> some View {
        Link(destination: WidgetPhotoTarget.photo(
            occurrence: image.occurrence,
            wallpaperID: image.wallpaperID,
            origin: .onThisDay,
            fallback: fallback
        )) {
            OnThisDayEditorialRow(
                image: image,
                thumbnailData: thumbnailDataByID[image.wallpaperID],
                locale: locale,
                isCompact: isCompact
            )
        }
        .buttonStyle(.plain)
    }
}

private struct OnThisDayEditorialRow: View {
    let image: DaybreakWidgetOnThisDayImageSnapshot
    let thumbnailData: Data?
    let locale: Locale
    let isCompact: Bool

    private var thumbnailSize: CGSize {
        isCompact ? CGSize(width: 34, height: 26) : CGSize(width: 48, height: 40)
    }

    var body: some View {
        HStack(spacing: isCompact ? 5 : 7) {
            if let thumbnailData {
                WidgetImageTile(
                    data: thumbnailData,
                    symbol: "clock.arrow.circlepath",
                    cornerRadius: 8
                ) {
                    EmptyView()
                }
                .frame(width: thumbnailSize.width, height: thumbnailSize.height)
                .accessibilityHidden(true)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.1))
                    .overlay {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption)
                            .foregroundStyle(WidgetTheme.accent)
                    }
                    .frame(width: thumbnailSize.width, height: thumbnailSize.height)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                widgetTitle(image.title)
                    .font(isCompact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(DaybreakWidgetPresentation.occurrence(
                    image.occurrence,
                    locale: locale,
                    dateStyle: .short
                ))
                .font(.caption2)
                .foregroundStyle(WidgetTheme.text.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                if !isCompact,
                   let credit = image.credit,
                   !credit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(credit)
                        .font(.caption2)
                        .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, isCompact ? 3 : 5)
        .padding(.vertical, isCompact ? 1 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct OnThisDayImageCaption: View {
    let title: String?
    let occurrence: WallpaperOccurrence
    let locale: Locale

    private var occurrenceText: String {
        DaybreakWidgetPresentation.occurrence(
            occurrence,
            locale: locale,
            dateStyle: .short
        )
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            caption(titleLineLimit: 2, occurrenceLineLimit: 2)
            caption(titleLineLimit: 1, occurrenceLineLimit: 1)
            widgetTitle(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Image(systemName: "clock.arrow.circlepath")
                .font(.caption2)
                .imageScale(.small)
        }
        .foregroundStyle(WidgetTheme.text)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func caption(
        titleLineLimit: Int,
        occurrenceLineLimit: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            widgetTitle(title)
                .font(.caption.weight(.semibold))
                .lineLimit(titleLineLimit)
                .minimumScaleFactor(0.65)
            Text(occurrenceText)
                .font(.caption2)
                .lineLimit(occurrenceLineLimit)
                .minimumScaleFactor(0.65)
        }
    }
}

