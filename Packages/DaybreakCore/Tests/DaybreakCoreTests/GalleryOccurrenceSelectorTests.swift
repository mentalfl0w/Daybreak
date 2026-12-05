import Testing
import DaybreakCore

struct GalleryOccurrenceSelectorTests {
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
