import DaybreakCore
import Testing

#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

struct MemoryGallerySelectionTests {
    private func item(_ day: Int) -> MemoryGalleryItem {
        let date = LocalDate(year: 2026, month: 12, day: day)!
        let key = OccurrenceKey(source: .bing, market: .zhCN, localDate: date)
        return MemoryGalleryItem(
            id: key.description,
            occurrenceID: key,
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "synthetic-\(day)"),
            dateText: date.iso8601,
            title: nil,
            sourceText: nil,
            isFavorite: false
        )
    }

    @Test func retainsSelectionOnRefreshAndResetsForNewMonth() {
        let entries = [item(4), item(3), item(2)]
        #expect(MemoryGallerySelection.reconcile(selectedID: entries[1].id, previousItems: entries, updatedItems: entries) == entries[1].id)
        #expect(MemoryGallerySelection.reconcile(selectedID: entries[1].id, previousItems: entries, updatedItems: entries, monthChanged: true) == entries[0].id)
    }

    @Test func selectsSurvivingNeighborAndHandlesEmptyContent() {
        let entries = [item(4), item(3), item(2)]
        #expect(MemoryGallerySelection.reconcile(selectedID: entries[1].id, previousItems: entries, updatedItems: [entries[0], entries[2]]) == entries[2].id)
        #expect(MemoryGallerySelection.reconcile(selectedID: entries[1].id, previousItems: entries, updatedItems: []) == nil)
    }

    @Test func removingLastFavoriteChoosesNearestSurvivingPredecessor() {
        let previous = [item(4), item(3), item(2), item(1)]
        let refreshed = [item(5), item(4), item(3)]
        #expect(MemoryGallerySelection.reconcile(selectedID: item(1).id, previousItems: previous,
                                                  updatedItems: refreshed) == item(3).id)
    }

    @Test func favoriteItemsKeepStableIdentityAndAllObservationsWithoutInventingDates() throws {
        let firstDate = LocalDate(year: 2026, month: 12, day: 1)!
        let lastDate = LocalDate(year: 2026, month: 12, day: 2)!
        let datedID = WallpaperID(source: .bing, sourceImageID: "favorite-with-history")
        let undatedID = WallpaperID(source: .bing, sourceImageID: "favorite-without-history")
        let extraID1 = WallpaperID(source: .bing, sourceImageID: "favorite-over-limit-1")
        let extraID2 = WallpaperID(source: .bing, sourceImageID: "favorite-over-limit-2")
        let observations = [
            WallpaperOccurrence(
                source: .bing,
                market: .zhCN,
                localDate: firstDate,
                wallpaperID: datedID
            ),
            WallpaperOccurrence(
                source: .bing,
                market: .enUS,
                localDate: firstDate,
                wallpaperID: datedID
            ),
            WallpaperOccurrence(
                source: .bing,
                market: .zhCN,
                localDate: lastDate,
                wallpaperID: datedID
            ),
            WallpaperOccurrence(
                source: .bing,
                market: .zhCN,
                localDate: LocalDate(year: 2026, month: 11, day: 29)!,
                wallpaperID: extraID1
            ),
            WallpaperOccurrence(
                source: .bing,
                market: .enUS,
                localDate: LocalDate(year: 2026, month: 11, day: 30)!,
                wallpaperID: extraID2
            )
        ]
        let recap = RecapBuilder.favorites(
            occurrences: observations,
            favoriteImageIDs: [datedID, undatedID, extraID1, extraID2],
            asOf: lastDate
        )
        let items = recap.entries.map { entry in
            MemoryGalleryItem(
                favorite: entry,
                dateText: entry.isDated ? "已有日期记录" : "无日期记录",
                title: nil,
                sourceText: nil,
                occurrences: entry.occurrences.map { observation in
                    MemoryGalleryOccurrence(
                        id: observation.id,
                        dateText: observation.localDate.iso8601,
                        sourceText: observation.market.rawValue,
                        title: nil
                    )
                }
            )
        }

        let datedItem = try #require(items.first { $0.wallpaperID == datedID })
        let undatedItem = try #require(items.first { $0.wallpaperID == undatedID })

        #expect(items.count == 4)
        #expect(Set(items.map(\.wallpaperID)) == Set([datedID, undatedID, extraID1, extraID2]))
        #expect(datedItem.id == datedID.description)
        #expect(datedItem.occurrenceID == datedItem.occurrences.last?.id)
        let expectedOccurrences = observations.filter { $0.wallpaperID == datedID }
        #expect(Set(datedItem.occurrences.map(\.id)) == Set(expectedOccurrences.map(\.id)))
        #expect(undatedItem.id == undatedID.description)
        #expect(undatedItem.dateText == "无日期记录")
        #expect(undatedItem.occurrenceID == nil)
        #expect(undatedItem.occurrences.isEmpty)
        #expect(
            MemoryGallerySelection.reconcile(
                selectedID: undatedItem.id,
                previousItems: [undatedItem],
                updatedItems: [undatedItem]
            ) == undatedItem.id
        )
    }
}
