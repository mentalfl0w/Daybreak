import Testing
import DaybreakCore

struct GalleryOccurrenceSelectorTests {
    @Test func selectedLeapDayExcludesLaterAndAdjacentDates() {
        let earlier = Fixture.occurrence("2020-02-29", market: .enUS, imageID: "leap")
        let rows = [earlier, Fixture.occurrence("2023-02-28", market: .jaJP, imageID: "near"),
                    Fixture.occurrence("2028-02-29", market: .zhCN, imageID: "future")]
        #expect(GalleryOccurrenceSelector.onThisDay(rows, sourceDate: Fixture.date("2024-02-29"),
                                                    preferredMarket: .jaJP) == [earlier])
    }

    @Test func historyUsesSourceAnniversaryAcrossMarketsBeforeChoosingRepresentatives() {
        let preferred = Fixture.occurrence("2024-02-29", market: .jaJP, imageID: "shared")
        let earlier = Fixture.occurrence("2020-02-29", market: .enUS, imageID: "earlier")
        let selected = GalleryOccurrenceSelector.onThisDay(
            [
                Fixture.occurrence("2028-02-29", market: .jaJP, imageID: "shared"),
                Fixture.occurrence("2024-02-29", market: .enUS, imageID: "shared"),
                Fixture.occurrence("2020-02-29", market: .zhCN, imageID: "shared"),
                Fixture.occurrence("2027-02-28", market: .jaJP, imageID: "not-a-leap-day"),
                Fixture.occurrence("2024-03-29", market: .jaJP, imageID: "other-month"),
                Fixture.occurrence("2032-02-29", market: .jaJP, imageID: "future"),
                earlier, preferred
            ],
            sourceDate: Fixture.date("2028-02-29"),
            preferredMarket: .jaJP
        )

        #expect(selected.map(\.id) == [preferred.id, earlier.id])
    }

    @Test func sortsNewestFirstAndRetainsThePreferredMarketRepresentative() {
        let selected = GalleryOccurrenceSelector.uniqueSorted(
            [
                Fixture.occurrence("2026-12-02", market: .enUS, imageID: "shared"),
                Fixture.occurrence("2026-12-04", market: .zhCN, imageID: "newest"),
                Fixture.occurrence("2026-12-02", market: .zhCN, imageID: "shared"),
                Fixture.occurrence("2026-12-03", market: .jaJP, imageID: "middle")
            ],
            preferredMarket: .zhCN
        )

        #expect(selected.map(\.wallpaperID.sourceImageID) == ["newest", "middle", "shared"])
        #expect(selected[2].market == .zhCN)
        #expect(selected[2].id.market == .zhCN)
    }

    @Test func usesDeterministicTieBreakersWhenNoPreferredMarketExists() {
        let selected = GalleryOccurrenceSelector.uniqueSorted([
            Fixture.occurrence("2026-12-02", market: .jaJP, imageID: "z-image"),
            Fixture.occurrence("2026-12-02", market: .enUS, imageID: "a-image"),
            Fixture.occurrence("2026-12-02", market: .enUS, imageID: "b-image")
        ])

        #expect(selected.map(\.wallpaperID.sourceImageID) == ["a-image", "b-image", "z-image"])
    }

    @Test func keepsOccurrenceIdentityForTheSelectedImage() {
        let selected = GalleryOccurrenceSelector.uniqueSorted([
            Fixture.occurrence("2026-12-01", market: .zhCN, imageID: "same"),
            Fixture.occurrence("2026-12-04", market: .zhCN, imageID: "same")
        ])

        #expect(selected.count == 1)
        #expect(selected[0].localDate == Fixture.date("2026-12-04"))
        #expect(selected[0].id.localDate == Fixture.date("2026-12-04"))
    }
}
