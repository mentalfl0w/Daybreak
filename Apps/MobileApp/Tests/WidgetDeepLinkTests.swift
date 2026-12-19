import DaybreakCore
import Foundation
import Testing
@testable import DaybreakMobile

@Suite("Widget deep links")
struct WidgetDeepLinkTests {
    @Test("each widget kind routes to its matching app destination")
    func recognizesWidgetDestinations() throws {
        let leapDay = try #require(LocalDate(iso8601: "2020-02-29"))
        let cases: [
            (String, DaybreakWidgetDestination, MobileDeepLink.Destination)
        ] = [
            ("daybreak://today", .today, .today),
            ("daybreak://favorites", .favorites, .favorites),
            ("daybreak://recap", .recap, .recap),
            ("daybreak://annual-recap", .annualRecap, .annualRecap),
            (
                "daybreak://on-this-day",
                .onThisDay(date: nil, market: nil),
                .onThisDay(date: nil, market: nil)
            ),
            (
                "daybreak://on-this-day?date=2020-02-29&market=ja-JP",
                .onThisDay(date: leapDay, market: .jaJP),
                .onThisDay(date: leapDay, market: .jaJP)
            )
        ]
        for (rawURL, expectedShared, expectedMobile) in cases {
            let url = try #require(URL(string: rawURL))
            #expect(DaybreakWidgetLink.destination(for: url) == expectedShared)
            #expect(MobileDeepLink.destination(for: url) == expectedMobile)
        }
    }

    @MainActor
    @Test("Photo and period links route their exact context into the receiving window")
    func exactDestination() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "image")
        let url = try #require(DaybreakWidgetLink.photo(key: key, wallpaperID: id, from: .month))
        #expect(MobileDeepLink.destination(for: url) == .photo(key: key, wallpaperID: id, from: .month))
        let first = MobileNavigationState()
        let second = MobileNavigationState()
        first.open(.photo(key: key, wallpaperID: id, from: .month))
        #expect(first.timelineRequest?.key == key)
        #expect(first.timelineRequest?.wallpaperID == id)
        #expect(first.timelineRequest?.origin == .month)
        #expect(second.timelineRequest == nil)
        first.returnToSearch = true
        first.returnToToday = true
        first.open(.month(year: 2020, month: 2))
        #expect(!first.returnToSearch)
        #expect(!first.returnToToday)
        #expect(first.timelineRequest == nil)
        #expect(first.widgetTimelineRequest?.focus == .month(year: 2020, month: 2))
        first.open(.photo(key: key, wallpaperID: id, from: .shared))
        first.open(.onThisDay(date: nil, market: nil))
        #expect(first.timelineRequest == nil)
        #expect(!first.returnToToday)
    }

    @MainActor
    @Test("Handoff opens the viewer only after the exact photo resolves, including repeated requests")
    func handoffWaitsForExactPhoto() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "image")
        let other = WallpaperID(source: .bing, sourceImageID: "other")
        let nav = MobileNavigationState()
        nav.open(.photo(key: key, wallpaperID: id, from: .shared), fullPhoto: true)
        nav.confirmResolvedPhoto(key: key, wallpaperID: other)
        #expect(nav.fullPhotoRequest == nil)
        nav.confirmResolvedPhoto(key: key, wallpaperID: id)
        let first = try #require(nav.fullPhotoRequest?.id)
        nav.open(.photo(key: key, wallpaperID: id, from: .shared), fullPhoto: true)
        #expect(nav.fullPhotoRequest == nil)
        nav.confirmResolvedPhoto(key: key, wallpaperID: id)
        #expect(nav.fullPhotoRequest?.id != first)
    }

    @MainActor
    @Test("Internal navigation and newer links invalidate pending Handoff requests")
    func invalidatesPendingHandoff() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "image")
        let nav = MobileNavigationState()

        nav.open(.photo(key: key, wallpaperID: id, from: .shared), fullPhoto: true)
        nav.openTimeline(date: date, market: .jaJP, wallpaperID: id)
        nav.confirmResolvedPhoto(key: key, wallpaperID: id)
        #expect(nav.fullPhotoRequest == nil)
        #expect(nav.pendingFullPhoto == nil)

        nav.open(.photo(key: key, wallpaperID: id, from: .shared), fullPhoto: true)
        nav.enqueue(.favorites)
        nav.confirmResolvedPhoto(key: key, wallpaperID: id)
        #expect(nav.fullPhotoRequest == nil)
        #expect(nav.timelineRequest == nil)
        #expect(nav.externalRequest?.destination == .favorites)
    }

    @MainActor
    @Test("A dated favorite keeps the favorites return origin")
    func datedFavoriteOrigin() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "favorite")
        let nav = MobileNavigationState()
        nav.openTimeline(key: key, wallpaperID: id, origin: .favorites)
        #expect(nav.timelineRequest?.origin == .favorites)
        #expect(nav.timelineRequest?.wallpaperID == id)
    }

    @MainActor
    @Test("A stale Today widget offers the latest even before the requested record resolves")
    func staleTodayOffersLatest() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: date)
        let id = WallpaperID(source: .bing, sourceImageID: "old")
        let nav = MobileNavigationState()
        nav.open(.photo(key: key, wallpaperID: id, from: .today))
        #expect(nav.offersLatestToday)
        #expect(nav.timelineRequest?.wallpaperID == id)
        nav.open(.month(year: 2020, month: 2))
        #expect(!nav.offersLatestToday)
    }

    @Test("On This Day links preserve the exact stored date and market")
    func buildsOccurrenceSpecificOnThisDayLink() throws {
        let date = try #require(LocalDate(iso8601: "2020-02-29"))
        let link = DaybreakWidgetLink.onThisDay(date: date, market: .jaJP)

        #expect(link.absoluteString == "daybreak://on-this-day?date=2020-02-29&market=ja-JP")
        #expect(DaybreakWidgetLink.destination(for: link) == .onThisDay(date: date, market: .jaJP))
        #expect(MobileDeepLink.destination(for: link) == .onThisDay(date: date, market: .jaJP))
    }

    @Test("unrecognized or extended widget URLs do not trigger navigation")
    func rejectsUnexpectedURLs() throws {
        for rawURL in [
            "https://example.com/today",
            "daybreak://timeline",
            "daybreak://today/",
            "daybreak://today?date=2026-12-12",
            "daybreak://today#fragment",
            "daybreak:///today",
            "daybreak://on-this-day?date=2021-02-29&market=ja-JP",
            "daybreak://on-this-day?date=2020-02-29&market=",
            "daybreak://on-this-day?date=2020-02-29&market=ja-JP&market=en-US",
            "daybreak://on-this-day?date=2020-02-29&market=ja-JP&extra=1"
        ] {
            let url = try #require(URL(string: rawURL))
            #expect(DaybreakWidgetLink.destination(for: url) == nil, "Unexpected widget route for \(rawURL)")
            #expect(MobileDeepLink.destination(for: url) == nil, "Unexpected mobile route for \(rawURL)")
        }
    }
}
