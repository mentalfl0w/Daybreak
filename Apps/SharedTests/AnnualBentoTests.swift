import CoreGraphics
import DaybreakCore
import Foundation
import ImageIO
import Testing

#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

struct AnnualBentoTests {
    @MainActor @Test func searchUsesSelectedUTF16RangeWithoutChangingSourceText() {
        let story = "𝄞  冰島の馬と Iceland"
        let range = (story as NSString).range(of: "冰島の馬")
        #expect(TimelineSearchText.selection(in: story, range: range) == "冰島の馬")
        #expect(TimelineSearchText.selection(in: story, range: NSRange(location: 0, length: 1)) == nil)
        #expect(TimelineSearchText.selection(in: story, range: NSRange(location: 2, length: 2)) == nil)
    }

    private func date(_ month: Int, _ day: Int, year: Int = 2024) -> LocalDate {
        LocalDate(year: year, month: month, day: day)!
    }

    private func occurrence(_ day: Int, _ market: Market, _ name: String, revision: Int = 0) -> WallpaperOccurrence {
        WallpaperOccurrence(source: .bing, market: market, localDate: date(11, day),
                            wallpaperID: WallpaperID(source: .bing, sourceImageID: name), revision: revision)
    }

    private func item(_ occurrence: WallpaperOccurrence) -> MemoryGalleryItem {
        MemoryGalleryItem(id: occurrence.id.description, occurrenceID: occurrence.id,
                          wallpaperID: occurrence.wallpaperID, dateText: occurrence.localDate.iso8601,
                          title: nil, sourceText: nil, isFavorite: false)
    }

    private func recap(_ snapshot: RepositorySnapshot, markets: Set<Market>? = nil) -> YearlyRecap {
        RecapBuilder.yearly(occurrences: snapshot.occurrences,
                            range: LocalDateRange(start: date(1, 1), end: date(12, 31))!,
                            asOf: date(11, 24), firstObservedDate: snapshot.firstObservedDate,
                            markets: markets)
    }

    @Test func novemberObservationBoundaryAndLocalFileFallback() async {
        let backfill = occurrence(1, .zhCN, "backfill")
        let chinese = occurrence(23, .zhCN, "chinese")
        let english = occurrence(23, .enUS, "english")
        let missing = occurrence(24, .zhCN, "missing")
        let snapshot = RepositorySnapshot(occurrences: [backfill, chinese, english, missing],
                                          firstObservedDate: date(11, 23))
        let summary = recap(snapshot)
        let candidates = AnnualBentoSelection.candidates(snapshot: snapshot, recap: summary,
                                                          markets: nil, preferredMarket: .zhCN)
        #expect(summary.summary.observedDays == 2)
        #expect(summary.months.map(\.month) == [11])
        #expect(candidates == [missing, chinese, english])
        let items = candidates.map(item)
        let groups = AnnualBentoSelection.groups(items)
        #expect(groups.count == 1)
        func selected(_ readable: Set<WallpaperID>) async -> MemoryGalleryItem? {
            await AnnualBentoSelection.firstReadable(in: items, assetURLs: { id in
                readable.contains(id) ? [URL(fileURLWithPath: "/synthetic/\(id.sourceImageID)")] : []
            }, isReadable: { !$0.isEmpty })
        }
        #expect(await selected([chinese.wallpaperID, english.wallpaperID])?.wallpaperID == chinese.wallpaperID)
        #expect(await selected([english.wallpaperID])?.wallpaperID == english.wallpaperID)
        #expect(await selected([backfill.wallpaperID]) == nil)

        let filtered = AnnualBentoSelection.candidates(snapshot: snapshot, recap: recap(snapshot, markets: [.enUS]),
                                                        markets: [.enUS], preferredMarket: .zhCN)
        #expect(filtered == [english])
    }

    @Test func revisionCollapseUnknownBoundaryAndStablePreference() {
        let old = occurrence(23, .zhCN, "old")
        let new = occurrence(23, .zhCN, "new", revision: 1)
        let other = occurrence(23, .enUS, "other")
        let archive = occurrence(1, .zhCN, "archive")
        let future = occurrence(25, .zhCN, "future")
        let snapshot = RepositorySnapshot(occurrences: [old, archive, other, future, new])
        let result = AnnualBentoSelection.candidates(snapshot: snapshot, recap: recap(snapshot),
                                                      markets: nil, preferredMarket: .zhCN)
        #expect(result == [new, other, archive])
        #expect(recap(snapshot).summary.coverage == nil)
        #expect(AnnualBentoSelection.candidates(snapshot: snapshot, recap: recap(snapshot),
                                                markets: [], preferredMarket: nil).isEmpty)
    }

    @Test func syntheticArchivesOnlySelectRequestedYear() {
        for yearCount in [1, 3, 5] {
            var records: [WallpaperOccurrence] = []
            for year in (2025 - yearCount)..<2025 {
                for month in 1...12 {
                    for day in 1...28 {
                        let sourceDate = date(month, day, year: year)
                        records.append(WallpaperOccurrence(
                            source: .bing, market: .zhCN, localDate: sourceDate,
                            wallpaperID: WallpaperID(source: .bing, sourceImageID: sourceDate.iso8601)
                        ))
                    }
                }
            }
            let snapshot = RepositorySnapshot(occurrences: records)
            let asOf = date(12, 31)
            let yearly = RecapBuilder.yearly(
                occurrences: records,
                range: LocalDateRange(start: date(1, 1), end: asOf)!,
                asOf: asOf,
                firstObservedDate: nil
            )
            let result = AnnualBentoSelection.candidates(
                snapshot: snapshot, recap: yearly, markets: nil, preferredMarket: .zhCN
            )
            #expect(result.count == 12 * 28)
            #expect(result.allSatisfy { $0.localDate.year == 2024 })
            #expect(AnnualBentoSelection.groups(result.map(item)).count == 12)
        }
    }

    @Test func cancelledSelectionDoesNotPublishAResult() async {
        let candidate = item(occurrence(23, .zhCN, "cancelled"))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await AnnualBentoSelection.firstReadable(
                in: [candidate],
                assetURLs: { _ in [URL(fileURLWithPath: "/synthetic/image")] },
                isReadable: { _ in true }
            )
        }
        #expect(await task.value == nil)
    }

    @Test func colorContrastFallsBackForLightDarkAndHighContrast() {
        let dark = AnnualBentoRGB(red: 0.1, green: 0.1, blue: 0.1)
        let light = AnnualBentoRGB(red: 0.95, green: 0.95, blue: 0.95)
        #expect(dark.usable(inDarkMode: false, increasedContrast: false))
        #expect(!dark.usable(inDarkMode: true, increasedContrast: false))
        #expect(light.usable(inDarkMode: true, increasedContrast: false))
        #expect(!light.usable(inDarkMode: false, increasedContrast: false))
        #expect(!dark.usable(inDarkMode: false, increasedContrast: true))
    }

    private func writePNG(_ url: URL, red: CGFloat, blue: CGFloat) throws {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: red, green: 0, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test func thumbnailCacheTracksFileVersionAndRejectsMissingOrCorruptFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("thumbnail.png")
        let id = WallpaperID(source: .bing, sourceImageID: "color")
        let cache = AnnualBentoImageCache()
        #expect(await cache.color(for: id, thumbnail: url) == nil)
        try writePNG(url, red: 1, blue: 0)
        let red = await cache.color(for: id, thumbnail: url)
        #expect((red?.red ?? 0) > 0.9)
        try writePNG(url, red: 0, blue: 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: url.path)
        let blue = await cache.color(for: id, thumbnail: url)
        #expect((blue?.blue ?? 0) > 0.9)
        try Data("not an image".utf8).write(to: url)
        #expect(await cache.color(for: id, thumbnail: url) == nil)
        #expect(!(await cache.readable([url])))
        let valid = directory.appendingPathComponent("original.png")
        try writePNG(valid, red: 1, blue: 0)
        #expect(await cache.readable([url, valid]))
    }
}
