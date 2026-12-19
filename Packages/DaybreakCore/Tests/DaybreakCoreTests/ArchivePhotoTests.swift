import DaybreakCore
import Foundation
import Testing

@Suite("Archive navigation")
struct ArchivePhotoTests {
    @Test func widgetAndSharedRoutes() throws {
        let date = try #require(LocalDate(iso8601: "2026-11-23"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "hsh:123ABC")
        for origin in DaybreakPhotoOrigin.allCases {
            let url = try #require(DaybreakWidgetLink.photo(key: key, wallpaperID: id, from: origin))
            #expect(DaybreakWidgetLink.destination(for: url) == .photo(key: key, wallpaperID: id, from: origin))
        }
        let favorite = try #require(DaybreakWidgetLink.favoritePhoto(id))
        #expect(DaybreakWidgetLink.destination(for: favorite) == .favoritePhoto(id))
        #expect(DaybreakWidgetLink.destination(for: DaybreakWidgetLink.month(year: 2026, month: 11)) == .month(year: 2026, month: 11))
        #expect(DaybreakWidgetLink.destination(for: DaybreakWidgetLink.year(2025)) == .year(2025))
        #expect(DaybreakWidgetLink.destination(for: DaybreakWidgetLink.month(year: 2026, month: 13)) == .recap)
        #expect(DaybreakWidgetLink.favoritePhoto(WallpaperID(source: .bing, sourceImageID: String(repeating: "x", count: 769))) == nil)
        for (url, expected) in [(DaybreakWidgetLink.today, DaybreakWidgetDestination.today),
                                (.init(string: "daybreak://favorites")!, .favorites),
                                (DaybreakWidgetLink.recap, .recap), (DaybreakWidgetLink.annualRecap, .annualRecap),
                                (DaybreakWidgetLink.onThisDay, .onThisDay(date: nil, market: nil)),
                                (DaybreakWidgetLink.onThisDay(date: date, market: .jaJP), .onThisDay(date: date, market: .jaJP))] {
            #expect(DaybreakWidgetLink.destination(for: url) == expected)
        }
    }

    @Test func rejectMalformedLinks() throws {
        let photo = "photo?source=bing&market=ja-JP&date=2024-02-29&image=old&from=shared"
        for value in ["today/", "today:", "today:443", "user@today", "today#", "today?", "%74oday",
                      "recap?year=2026&month=13&scope=all", "annual-recap?year=02026&scope=all",
                      "annual-recap?year=2026&scope=ja-JP", "favorite-photo?source=bing&image=%252F",
                      "favorite-photo?source=other&image=ok", photo + "&image=other", photo + "&extra=x",
                      photo + "#x", photo + "x", photo.replacingOccurrences(of: "ja-JP", with: "invalid"),
                      photo.replacingOccurrences(of: "2024", with: "2023"), photo.replacingOccurrences(of: "old", with: "%FF")] {
            let url = try #require(URL(string: "daybreak://" + value))
            #expect(DaybreakWidgetLink.destination(for: url) == nil, "\(value)")
        }
    }
    @Test func exactRevisionAndImportRetry() throws {
        let date = try #require(LocalDate(iso8601: "2024-02-29"))
        func row(_ id: String, _ market: Market, _ revision: Int) -> WallpaperOccurrence {
            WallpaperOccurrence(source: .bing, market: market, localDate: date,
                                wallpaperID: WallpaperID(source: .bing, sourceImageID: id), revision: revision)
        }
        let old = row("old", .jaJP, 1), current = row("new", .jaJP, 2)
        let other = row("old", .zhCN, 3)
        let recipient = RepositorySnapshot(occurrences: [other])
        #expect(recipient.resolvePhoto(key: old.id, wallpaperID: old.wallpaperID) == .missing)
        let changed = RepositorySnapshot(occurrences: [current, other])
        #expect(changed.resolvePhoto(key: old.id, wallpaperID: old.wallpaperID) == .changed(current))
        let imported = RepositorySnapshot(occurrences: [other, current, old])
        #expect(imported.resolvePhoto(key: old.id, wallpaperID: old.wallpaperID) == .found(old))
        #expect(imported.resolvePhoto(key: old.id, wallpaperID: nil) == .found(current))
        #expect(imported.resolvePhoto(key: other.id, wallpaperID: old.wallpaperID) == .found(other))
        let earlier = try #require(LocalDate(iso8601: "2024-02-28"))
        let detail = TimelineBuilder.day(for: date, market: .jaJP, asOf: earlier,
                                         snapshot: imported, wallpaperID: old.wallpaperID)
        #expect(detail.content?.occurrence == old)
        #expect(TimelineBuilder.day(for: date, market: .jaJP, asOf: earlier, snapshot: imported).state == .future)
        #expect(TimelineBuilder.day(for: date, market: .jaJP, asOf: date,
                                    snapshot: changed, wallpaperID: old.wallpaperID).content == nil)
    }
}
