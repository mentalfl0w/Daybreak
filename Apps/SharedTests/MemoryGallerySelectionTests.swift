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
}
