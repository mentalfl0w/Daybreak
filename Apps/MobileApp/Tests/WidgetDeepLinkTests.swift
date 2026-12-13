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
