import Foundation
import Testing
@testable import DaybreakCore

@Suite("Daybreak widget presentation")
struct DaybreakWidgetPresentationTests {
    private func sampleOccurrence(
        _ imageID: String,
        date: String,
        market: Market = .enUS,
        revision: Int = 1
    ) -> WallpaperOccurrence {
        guard let localDate = LocalDate(iso8601: date) else {
            preconditionFailure("Invalid synthetic date: \(date)")
        }
        return WallpaperOccurrence(
            source: .bing,
            market: market,
            localDate: localDate,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: imageID),
            revision: revision
        )
    }

    @Test("chooses recap layout from both widget axes")
    func recapLayoutUsesWidthAndHeight() {
        let compact = DaybreakWidgetPresentation.recapLayout(
            widgetSize: CGSize(width: 338, height: 158),
            hasLargeCanvas: false,
            isSmallFamily: false
        )
        let shortWide = DaybreakWidgetPresentation.recapLayout(
            widgetSize: CGSize(width: 720, height: 160),
            hasLargeCanvas: true,
            isSmallFamily: false
        )
        let largeSquare = DaybreakWidgetPresentation.recapLayout(
            widgetSize: CGSize(width: 360, height: 360),
            hasLargeCanvas: true,
            isSmallFamily: false
        )
        let wideLarge = DaybreakWidgetPresentation.recapLayout(
            widgetSize: CGSize(width: 720, height: 320),
            hasLargeCanvas: true,
            isSmallFamily: false
        )

        #expect(compact.isCompact)
        #expect(shortWide.isCompact)
        #expect(!shortWide.usesHorizontalLayout)
        #expect(!largeSquare.usesHorizontalLayout)
        #expect(wideLarge.usesHorizontalLayout)
        #expect(wideLarge.summaryWidth >= 220)
        #expect(wideLarge.gridWidth > 0)
        #expect(abs(wideLarge.summaryWidth + wideLarge.gridWidth + 12 - (720 - wideLarge.contentInset * 2)) < 0.01)

        let zeroSize = DaybreakWidgetPresentation.recapLayout(
            widgetSize: .zero,
            hasLargeCanvas: true,
            isSmallFamily: true
        )
        #expect(zeroSize.contentInset == 0)
        #expect(zeroSize.summaryWidth == 0)
        #expect(zeroSize.gridWidth == 0)
        #expect(!zeroSize.usesHorizontalLayout)
    }

    @Test("widget text insets scale consistently and preserve large-canvas spacing")
    func widgetContentInsetsScaleAcrossLayouts() {
        let compactSize = CGSize(width: 338, height: 158)
        let smallSize = CGSize(width: 158, height: 158)
        let compactRecap = DaybreakWidgetPresentation.recapLayout(
            widgetSize: compactSize,
            hasLargeCanvas: false,
            isSmallFamily: false
        )
        let smallRecap = DaybreakWidgetPresentation.recapLayout(
            widgetSize: smallSize,
            hasLargeCanvas: false,
            isSmallFamily: true
        )
        let monthlyCompact = DaybreakWidgetPresentation.monthlyRecapLayout(widgetSize: compactSize)
        let editorialCompact = DaybreakWidgetPresentation.editorialRecapLayout(widgetSize: compactSize)

        #expect(abs(compactRecap.contentInset - 15) < 0.1)
        #expect(abs(smallRecap.contentInset - compactRecap.contentInset) < 0.01)
        #expect(abs(monthlyCompact.contentInset - compactRecap.contentInset) < 0.01)
        #expect(abs(editorialCompact.contentInset - compactRecap.contentInset) < 0.01)

        let largeSize = CGSize(width: 720, height: 320)
        let largeRecap = DaybreakWidgetPresentation.recapLayout(
            widgetSize: largeSize,
            hasLargeCanvas: true,
            isSmallFamily: false
        )
        let monthlyLarge = DaybreakWidgetPresentation.monthlyRecapLayout(widgetSize: largeSize)
        let editorialLarge = DaybreakWidgetPresentation.editorialRecapLayout(widgetSize: largeSize)
        let previousLargeCanvasInset: CGFloat = min(18, 320 * 0.055)
        #expect(abs(largeRecap.contentInset - previousLargeCanvasInset) < 0.01)
        #expect(monthlyLarge.contentInset == largeRecap.contentInset)
        #expect(editorialLarge.contentInset == largeRecap.contentInset)

        let tiny = DaybreakWidgetPresentation.recapLayout(
            widgetSize: CGSize(width: 80, height: 80),
            hasLargeCanvas: false,
            isSmallFamily: true
        )
        #expect(tiny.contentInset > 0)
        #expect(tiny.contentInset < compactRecap.contentInset)
    }

    @Test("maximum recap compositions fit wide, portrait and short-wide canvases")
    func editorialRecapLayoutAdaptsToMeasuredBounds() {
        let landscape = DaybreakWidgetPresentation.editorialRecapLayout(
            widgetSize: CGSize(width: 720, height: 320)
        )
        let portrait = DaybreakWidgetPresentation.editorialRecapLayout(
            widgetSize: CGSize(width: 360, height: 720)
        )
        let shortWide = DaybreakWidgetPresentation.editorialRecapLayout(
            widgetSize: CGSize(width: 720, height: 160)
        )
        let narrow = DaybreakWidgetPresentation.editorialRecapLayout(
            widgetSize: CGSize(width: 280, height: 360)
        )
        let zero = DaybreakWidgetPresentation.editorialRecapLayout(widgetSize: .zero)

        #expect(landscape.usesLandscapeComposition)
        #expect(landscape.showsPhotoMosaic)
        #expect(landscape.showsLandscapePhotoStrip)
        #expect(!portrait.usesLandscapeComposition)
        #expect(portrait.showsPhotoMosaic)
        #expect(!portrait.showsLandscapePhotoStrip)
        #expect(shortWide.usesLandscapeComposition)
        #expect(shortWide.isCompact)
        #expect(!shortWide.showsPhotoMosaic)
        #expect(shortWide.showsLandscapePhotoStrip)
        #expect(!narrow.showsPhotoMosaic)
        #expect(zero.contentInset == 0)
        #expect(!zero.usesLandscapeComposition)
        #expect(!zero.showsPhotoMosaic)
        #expect(!zero.showsLandscapePhotoStrip)
    }

    @Test("annual photo samples span observed months and deduplicate image revisions")
    func annualPhotoSampleIsDatedDeduplicatedAndBounded() {
        let range = LocalDateRange(
            start: LocalDate(iso8601: "2025-01-01")!,
            end: LocalDate(iso8601: "2025-12-31")!
        )!
        let asOf = LocalDate(iso8601: "2025-12-13")!
        let oldRevision = sampleOccurrence("revision-old", date: "2025-06-12", revision: 1)
        let newRevision = sampleOccurrence("revision-new", date: "2025-06-12", revision: 2)
        let occurrences = [
            sampleOccurrence("january", date: "2025-01-08"),
            sampleOccurrence("shared-image", date: "2025-03-08"),
            sampleOccurrence("shared-image", date: "2025-04-08"),
            oldRevision,
            newRevision,
            sampleOccurrence("september", date: "2025-09-08"),
            sampleOccurrence("december", date: "2025-12-08"),
            sampleOccurrence("outside-year", date: "2024-12-08"),
            sampleOccurrence("future", date: "2025-12-20")
        ]
        let annualMonths = RecapBuilder.yearly(
            occurrences: occurrences,
            range: range,
            asOf: asOf,
            firstObservedDate: nil
        ).months

        let sample = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: occurrences,
            eligibleMonths: annualMonths,
            range: range,
            asOf: asOf,
            preferredMarket: .enUS,
            maximumImages: 5
        )

        #expect(sample.map(\.localDate.month) == [1, 4, 6, 9, 12])
        #expect(sample.map(\.wallpaperID.sourceImageID) == [
            "january",
            "shared-image",
            "revision-new",
            "september",
            "december"
        ])
        #expect(Set(sample.map(\.wallpaperID)).count == sample.count)
        #expect(!sample.contains(oldRevision))
        #expect(!sample.contains { $0.wallpaperID.sourceImageID == "future" })

        let limited = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: occurrences,
            eligibleMonths: annualMonths,
            range: range,
            asOf: asOf,
            maximumImages: 3
        )
        #expect(limited.map(\.localDate.month) == [1, 6, 12])

        let marketAlternates = [
            sampleOccurrence("shared-market", date: "2025-05-12", market: .jaJP),
            sampleOccurrence("shared-market", date: "2025-05-12", market: .enUS)
        ]
        let preferredMarketSample = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: marketAlternates,
            eligibleMonths: RecapBuilder.yearly(
                occurrences: marketAlternates,
                range: range,
                asOf: asOf,
                firstObservedDate: nil
            ).months,
            range: range,
            asOf: asOf,
            preferredMarket: .enUS,
            maximumImages: 1
        )
        #expect(preferredMarketSample.first?.market == .enUS)
        #expect(DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: [],
            eligibleMonths: [],
            range: range,
            asOf: asOf,
            maximumImages: 5
        ).isEmpty)
    }

    @Test("annual photo samples exclude records before observation begins")
    func annualPhotoSampleExcludesPreObservationArchive() {
        let range = LocalDateRange(
            start: LocalDate(iso8601: "2025-01-01")!,
            end: LocalDate(iso8601: "2025-12-31")!
        )!
        let asOf = LocalDate(iso8601: "2025-12-13")!
        let firstObservedDate = LocalDate(iso8601: "2025-03-01")!
        let januaryArchive = sampleOccurrence("january-archive", date: "2025-01-08")
        let marchObservation = sampleOccurrence("march-observation", date: "2025-03-08")
        let annualRecap = RecapBuilder.yearly(
            occurrences: [januaryArchive, marchObservation],
            range: range,
            asOf: asOf,
            firstObservedDate: firstObservedDate
        )

        #expect(annualRecap.months.map(\.month) == [3])
        let sample = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: [januaryArchive, marchObservation],
            eligibleMonths: annualRecap.months,
            range: range,
            asOf: asOf,
            maximumImages: 5
        )

        #expect(sample == [marchObservation])
    }

    @Test("annual photo samples use the recap's effective start when an anchor is after as-of")
    func annualPhotoSampleIncludesRecordsWhenFutureAnchorIsIgnored() {
        let range = LocalDateRange(
            start: LocalDate(iso8601: "2025-01-01")!,
            end: LocalDate(iso8601: "2025-12-31")!
        )!
        let asOf = LocalDate(iso8601: "2025-12-13")!
        let januaryObservation = sampleOccurrence("january-observation", date: "2025-01-08")
        let annualRecap = RecapBuilder.yearly(
            occurrences: [januaryObservation],
            range: range,
            asOf: asOf,
            firstObservedDate: LocalDate(iso8601: "2025-12-20")
        )

        #expect(annualRecap.summary.firstObservedDate == nil)
        let sample = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: [januaryObservation],
            eligibleMonths: annualRecap.months,
            range: range,
            asOf: asOf,
            maximumImages: 5
        )

        #expect(sample == [januaryObservation])
    }

    @Test("On This Day photo timeline shows one distinct image per prior year")
    func onThisDayPhotoSampleDoesNotDuplicateYearsOrImages() {
        let occurrences = [
            sampleOccurrence("repeated", date: "2024-12-13"),
            sampleOccurrence("repeated", date: "2023-12-13"),
            sampleOccurrence("year-2022-first", date: "2022-12-13"),
            sampleOccurrence("year-2022-second", date: "2022-12-13", revision: 2),
            sampleOccurrence("year-2021", date: "2021-12-13"),
            sampleOccurrence("year-2020", date: "2020-12-13")
        ]

        let sample = DaybreakWidgetPresentation.onThisDayPhotoSample(
            occurrences: occurrences,
            maximumImages: 5
        )

        #expect(sample.map(\.localDate.year) == [2024, 2022, 2021, 2020])
        #expect(Set(sample.map(\.wallpaperID)).count == sample.count)
        #expect(DaybreakWidgetPresentation.remainingOnThisDayYearCount(
            observedYearCount: 5,
            representedOccurrences: Array(sample.prefix(2))
        ) == 3)
        #expect(DaybreakWidgetPresentation.onThisDayPhotoSample(
            occurrences: occurrences,
            maximumImages: 0
        ).isEmpty)
        #expect(DaybreakWidgetPresentation.remainingOnThisDayYearCount(
            observedYearCount: 0,
            representedOccurrences: []
        ) == 0)
    }

    @Test("monthly recap composition adapts to wide, portrait and short canvases")
    func monthlyRecapCompositionUsesMeasuredAxes() {
        let wide = DaybreakWidgetPresentation.monthlyRecapLayout(
            widgetSize: CGSize(width: 720, height: 320)
        )
        let portrait = DaybreakWidgetPresentation.monthlyRecapLayout(
            widgetSize: CGSize(width: 360, height: 720)
        )
        let shortWide = DaybreakWidgetPresentation.monthlyRecapLayout(
            widgetSize: CGSize(width: 720, height: 160)
        )
        let zeroSize = DaybreakWidgetPresentation.monthlyRecapLayout(widgetSize: .zero)

        #expect(wide.usesLandscapeComposition)
        #expect(!wide.isCompact)
        #expect(!portrait.usesLandscapeComposition)
        #expect(!portrait.isCompact)
        #expect(shortWide.usesLandscapeComposition)
        #expect(shortWide.isCompact)
        #expect(zeroSize.contentInset == 0)
        #expect(!zeroSize.usesLandscapeComposition)
    }

    @Test("photo grids keep family-specific image counts inside measured cells")
    func photoGridAdaptsToWidgetFamilies() {
        let cases: [(CGSize, Int, Int, CGFloat, CGFloat, CGFloat, Int)] = [
            (CGSize(width: 140, height: 140), 1, 1, 50, 100, 1.6, 1),
            (CGSize(width: 320, height: 140), 2, 2, 50, 100, 1.7, 2),
            (CGSize(width: 324, height: 324), 2, 4, 68, 110, 1.3, 4),
            (CGSize(width: 680, height: 284), 3, 12, 68, 110, 1.3, 6),
            (CGSize(width: 320, height: 700), 2, 12, 68, 110, 1.3, 12)
        ]

        for (size, columns, imageCount, reservedHeight, minimumCellWidth, aspectRatio, expectedCount) in cases {
            let layout = DaybreakWidgetPresentation.photoGridLayout(
                in: size,
                preferredColumnCount: columns,
                maximumImageCount: imageCount,
                reservedHeight: reservedHeight,
                minimumCellWidth: minimumCellWidth,
                targetAspectRatio: aspectRatio
            )
            #expect(layout.columns == columns)
            #expect(layout.visibleImageCount == expectedCount)
            #expect(layout.aspectRatio >= aspectRatio)
            #expect(layout.aspectRatio <= 3)
            #expect(layout.aspectRatio.isFinite)
        }

        let noImages = DaybreakWidgetPresentation.photoGridLayout(
            in: .zero,
            preferredColumnCount: 3,
            maximumImageCount: 0,
            reservedHeight: 50,
            minimumCellWidth: 100,
            targetAspectRatio: 1.4
        )
        #expect(noImages.visibleImageCount == 0)
        #expect(noImages.aspectRatio == 1)
    }

    @Test("sample overflow labels count only the capped image sample")
    func remainingSampleImageCountIgnoresOccurrencesOutsideTheSample() {
        let localOccurrenceCount = 14
        let sampledImageCount = min(
            localOccurrenceCount,
            DaybreakWidgetSnapshotStore.maximumOnThisDayImages
        )
        let visibleImageCount = 2

        #expect(localOccurrenceCount > sampledImageCount)
        #expect(DaybreakWidgetPresentation.remainingSampleImageCount(
            sampledImageCount: sampledImageCount,
            visibleImageCount: visibleImageCount
        ) == 3)
        #expect(DaybreakWidgetPresentation.remainingSampleImageCount(
            sampledImageCount: sampledImageCount,
            visibleImageCount: sampledImageCount
        ) == 0)
    }

    @Test("On This Day grid sizing reserves progress and archive rows")
    func onThisDayGridReservesOptionalRows() {
        let baseReservation = DaybreakWidgetPresentation.onThisDayGridReservedHeight(
            isCompact: false,
            showsCoverageProgress: false,
            showsArchiveRow: false
        )
        let progressReservation = DaybreakWidgetPresentation.onThisDayGridReservedHeight(
            isCompact: false,
            showsCoverageProgress: true,
            showsArchiveRow: false
        )
        let archiveReservation = DaybreakWidgetPresentation.onThisDayGridReservedHeight(
            isCompact: false,
            showsCoverageProgress: false,
            showsArchiveRow: true
        )
        let fullReservation = DaybreakWidgetPresentation.onThisDayGridReservedHeight(
            isCompact: false,
            showsCoverageProgress: true,
            showsArchiveRow: true
        )

        #expect(progressReservation > baseReservation)
        #expect(archiveReservation > baseReservation)
        #expect(fullReservation > progressReservation)
        #expect(fullReservation > archiveReservation)

        let size = CGSize(width: 320, height: 225)
        func grid(reservedHeight: CGFloat) -> DaybreakWidgetPresentation.PhotoGridLayout {
            DaybreakWidgetPresentation.photoGridLayout(
                in: size,
                preferredColumnCount: 2,
                maximumImageCount: 5,
                reservedHeight: reservedHeight,
                minimumCellWidth: 100,
                targetAspectRatio: 1.3
            )
        }
        let withoutArchive = grid(reservedHeight: progressReservation)
        let withArchive = grid(reservedHeight: fullReservation)
        #expect(withoutArchive.visibleImageCount == 4)
        #expect(withArchive.visibleImageCount == 2)

        let tooShort = DaybreakWidgetPresentation.photoGridLayout(
            in: CGSize(width: 320, height: 100),
            preferredColumnCount: 2,
            maximumImageCount: 5,
            reservedHeight: 80,
            minimumCellWidth: 100,
            targetAspectRatio: 1.3
        )
        #expect(tooShort.visibleImageCount == 0)
    }

    @Test("month and annual calendar cells fit both measured axes")
    func calendarCellSizesFitEdgeSizes() {
        #expect(DaybreakWidgetPresentation.monthlyGridCellSize(
            in: .zero,
            visibleWeekCount: 6
        ) == 0)

        let monthSize = CGSize(width: 302, height: 144)
        for weeks in [0, 1, 2, 6, 12] {
            let cell = DaybreakWidgetPresentation.monthlyGridCellSize(
                in: monthSize,
                visibleWeekCount: weeks
            )
            let effectiveWeeks = min(6, max(1, weeks))
            #expect(cell >= 0)
            #expect(cell <= 40)
            #expect(cell * 7 <= monthSize.width - 12 + 0.01)
            #expect(cell * CGFloat(effectiveWeeks) <= monthSize.height - 40 + 0.01)
        }

        let annualSize = CGSize(width: 300, height: 168)
        for columns in [1, 4, 6, 12] {
            let cellHeight = DaybreakWidgetPresentation.annualMonthCellHeight(
                in: annualSize,
                columnCount: columns
            )
            let effectiveColumns = min(12, max(1, columns))
            let rows = (12 + effectiveColumns - 1) / effectiveColumns
            #expect(cellHeight >= 0)
            #expect(cellHeight <= 64)
            #expect(cellHeight * CGFloat(rows) <= annualSize.height - 28 + 0.01)
        }
    }

    @Test("favorite stacks remain bounded from a single card through the six-image cap")
    func favoriteStackFitsMeasuredSize() {
        let bounds = CGSize(width: 138, height: 114)
        let single = DaybreakWidgetPresentation.favoriteStackLayout(in: bounds, imageCount: 1)
        let six = DaybreakWidgetPresentation.favoriteStackLayout(in: bounds, imageCount: 6)
        let empty = DaybreakWidgetPresentation.favoriteStackLayout(in: .zero, imageCount: 6)
        let tooSmall = DaybreakWidgetPresentation.favoriteStackLayout(
            in: CGSize(width: 8, height: 6),
            imageCount: 6
        )

        #expect(single.cardWidth > 0)
        #expect(single.stackStep == 0)
        #expect(six.cardWidth + six.stackStep * 5 + six.cardHeight * 0.04 <= bounds.width + 0.01)
        #expect(six.cardHeight <= bounds.height)
        #expect(empty == .init(cardWidth: 0, cardHeight: 0, stackStep: 0))
        #expect(tooSmall.cardWidth >= 0)
        #expect(tooSmall.cardHeight >= 0)
        #expect(tooSmall.stackStep >= 0)
    }

    @Test("large widget counts retain locale grouping in one-line ratio text")
    func formatsLargeCountsByLocale() {
        let english = Locale(identifier: "en-US")
        let german = Locale(identifier: "de-DE")

        #expect(DaybreakWidgetPresentation.number(1_234_567, locale: english) == "1,234,567")
        #expect(DaybreakWidgetPresentation.number(1_234_567, locale: german) == "1.234.567")
        #expect(!DaybreakWidgetPresentation.number(Int.max, locale: english).isEmpty)
        #expect(DaybreakWidgetPresentation.dayCountRatio(
            observed: 123_456,
            eligible: 789_012,
            locale: english
        ) == "123,456 / 789,012")
        #expect(DaybreakWidgetPresentation.dayCountRatio(
            observed: 123_456,
            eligible: nil,
            locale: english
        ) == "123,456")
    }

    @Test("compact occurrence strings localize market and source date")
    func localizesCompactOccurrenceStrings() throws {
        let localDate = try #require(LocalDate(iso8601: "2026-12-12"))
        let occurrence = WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: localDate,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "widget-locale-test")
        )
        let locales = [
            Locale(identifier: "en-US"),
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "ja-JP")
        ]
        let strings = locales.map {
            DaybreakWidgetPresentation.occurrence(occurrence, locale: $0, dateStyle: .short)
        }

        #expect(strings.allSatisfy { !$0.isEmpty && $0.contains(" · ") })
        #expect(Set(strings).count == 3)
        #expect(strings[0].hasPrefix(try #require(DaybreakWidgetPresentation.marketName(.enUS, locale: locales[0]))))
        #expect(strings.allSatisfy { !$0.contains("…") })
        #expect(locales.allSatisfy {
            !DaybreakWidgetPresentation.month(localDate, locale: $0).isEmpty
        })
    }
}
