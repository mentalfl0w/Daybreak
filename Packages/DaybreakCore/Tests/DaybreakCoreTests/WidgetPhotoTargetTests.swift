import Foundation
import Testing
@testable import DaybreakCore

@Suite("Widget photo targets")
struct WidgetPhotoTargetTests {
    private func image(_ occurrence: WallpaperOccurrence?) -> DaybreakWidgetImageSnapshot {
        DaybreakWidgetImageSnapshot(
            wallpaperID: occurrence?.wallpaperID ?? WallpaperID(source: .bing, sourceImageID: "undated"),
            occurrence: occurrence,
            title: nil,
            thumbnailFilename: nil
        )
    }

    @Test("today and favorites open the actual displayed identity and preserve safe fallbacks")
    func todayAndFavorites() throws {
        let date = try #require(LocalDate(iso8601: "2026-11-30"))
        let occurrence = WallpaperOccurrence(
            source: .bing, market: .jaJP, localDate: date,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "same image & revision")
        )
        let dated = image(occurrence)
        let undated = image(nil)
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.today(dated)) ==
                .photo(key: occurrence.id, wallpaperID: occurrence.wallpaperID, from: .today))
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.favorites([dated], singlePhoto: true)) ==
                .photo(key: occurrence.id, wallpaperID: occurrence.wallpaperID, from: .favorites))
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.favorites([undated], singlePhoto: true)) ==
                .favoritePhoto(undated.wallpaperID))
        #expect(WidgetPhotoTarget.favorites([dated], singlePhoto: false) == DaybreakWidgetLink.favorites)
        #expect(WidgetPhotoTarget.favorites([], singlePhoto: true) == DaybreakWidgetLink.favorites)
        #expect(WidgetPhotoTarget.today(nil) == DaybreakWidgetLink.today)
        #expect(WidgetPhotoTarget.today(undated) == DaybreakWidgetLink.today)
        #expect(WidgetPhotoTarget.photo(
            occurrence: occurrence, wallpaperID: undated.wallpaperID,
            origin: .month, fallback: DaybreakWidgetLink.recap
        ) == DaybreakWidgetLink.recap)
    }

    @Test("recap backgrounds retain the snapshot period across month and year boundaries")
    func recapBackgrounds() throws {
        let asOf = try #require(LocalDate(iso8601: "2026-11-30"))
        let monthStart = try #require(LocalDate(iso8601: "2026-11-01"))
        let yearStart = try #require(LocalDate(iso8601: "2026-01-01"))
        let yearEnd = try #require(LocalDate(iso8601: "2026-12-31"))
        let monthRange = try #require(LocalDateRange(start: monthStart, end: asOf))
        let yearRange = try #require(LocalDateRange(start: yearStart, end: yearEnd))
        let month = DaybreakWidgetRecapSnapshot(recap: RecapBuilder.monthly(
            occurrences: [], range: monthRange, asOf: asOf, firstObservedDate: nil
        ))
        let year = DaybreakWidgetAnnualRecapSnapshot(RecapBuilder.yearly(
            occurrences: [], range: yearRange, asOf: asOf, firstObservedDate: nil
        ))
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.month(month)) == .month(year: 2026, month: 11))
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.year(year)) == .year(2026))
        #expect(WidgetPhotoTarget.month(nil) == DaybreakWidgetLink.recap)
        #expect(WidgetPhotoTarget.year(nil) == DaybreakWidgetLink.annualRecap)

        let historical = DaybreakWidgetOnThisDaySnapshot(
            asOf: asOf, market: .jaJP, firstObservedDate: nil,
            eligibleYearCount: nil, observedYearCount: 0, images: []
        )
        #expect(DaybreakWidgetLink.destination(for: WidgetPhotoTarget.onThisDay(historical)) ==
                .onThisDay(date: asOf, market: .jaJP))
        #expect(WidgetPhotoTarget.onThisDay(nil) == DaybreakWidgetLink.onThisDay)
    }

    @Test("photo tiles keep their origin and reject oversized identities")
    func tileDestinations() throws {
        let date = try #require(LocalDate(iso8601: "2025-11-30"))
        let occurrence = WallpaperOccurrence(
            source: .bing, market: .jaJP, localDate: date,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "photo")
        )
        for origin in [DaybreakPhotoOrigin.month, .year, .onThisDay] {
            let target = WidgetPhotoTarget.photo(
                occurrence: occurrence, wallpaperID: occurrence.wallpaperID,
                origin: origin, fallback: DaybreakWidgetLink.recap
            )
            #expect(DaybreakWidgetLink.destination(for: target) ==
                    .photo(key: occurrence.id, wallpaperID: occurrence.wallpaperID, from: origin))
        }
        let oversized = WallpaperID(source: .bing, sourceImageID: String(repeating: "x", count: 10_000))
        let invalid = WallpaperOccurrence(source: .bing, market: .jaJP, localDate: date, wallpaperID: oversized)
        #expect(WidgetPhotoTarget.photo(
            occurrence: invalid, wallpaperID: oversized, origin: .year,
            fallback: DaybreakWidgetLink.annualRecap
        ) == DaybreakWidgetLink.annualRecap)
        #expect(WidgetPhotoTarget.favorite(image(invalid)) == DaybreakWidgetLink.favorites)
    }
}
