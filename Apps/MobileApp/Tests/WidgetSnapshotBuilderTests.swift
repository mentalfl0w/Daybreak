import DaybreakCore
import Foundation
import Testing
@testable import DaybreakMobile

@Suite("Widget snapshot builder")
struct WidgetSnapshotBuilderTests {
    @Test("a stale publication retains its month, year, markets and undated favorites")
    func keepsDisplayedArchiveContext() async throws {
        let asOf = try #require(LocalDate(iso8601: "2026-11-30"))
        let japanese = WallpaperOccurrence(
            source: .bing,
            market: .jaJP,
            localDate: try #require(LocalDate(iso8601: "2026-11-28")),
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "japanese")
        )
        let american = WallpaperOccurrence(
            source: .bing,
            market: .enUS,
            localDate: try #require(LocalDate(iso8601: "2026-11-29")),
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "american")
        )
        let historical = WallpaperOccurrence(
            source: .bing,
            market: .jaJP,
            localDate: try #require(LocalDate(iso8601: "2025-11-30")),
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "historical")
        )
        let undated = WallpaperID(source: .bing, sourceImageID: "undated")
        let repository = RepositorySnapshot(
            occurrences: [japanese, american, historical],
            favoriteWallpaperIDs: [undated, american.wallpaperID],
            firstObservedDate: historical.localDate
        )
        let publication = try #require(await DaybreakWidgetSnapshotBuilder.makePublication(
            repository: repository,
            market: .jaJP,
            asOf: asOf,
            today: nil,
            interfaceLanguageIdentifier: "en",
            thumbnailURL: { id in URL(fileURLWithPath: "/synthetic/\(id.sourceImageID)") }
        ))

        #expect(publication.recap?.rangeStart == LocalDate(iso8601: "2026-11-01"))
        #expect(publication.recap?.asOf == asOf)
        #expect(publication.recap?.observedDays == 2)
        #expect(publication.annualRecap?.rangeStart == LocalDate(iso8601: "2026-01-01"))
        #expect(Set(publication.monthlyImages.compactMap(\.occurrence)) == [japanese, american])
        let annualOccurrence = try #require(publication.annualImages.first?.occurrence)
        #expect([japanese, american].contains(annualOccurrence))
        #expect(publication.onThisDay?.recap.asOf == asOf)
        #expect(publication.onThisDay?.images.first?.occurrence == historical)
        #expect(publication.totalFavoriteCount == 2)
        let undatedFavorite = try #require(publication.favorites.first { $0.wallpaperID == undated })
        #expect(undatedFavorite.occurrence == nil)
        #expect(publication.favorites.first { $0.wallpaperID == american.wallpaperID }?.occurrence == american)
    }
}
