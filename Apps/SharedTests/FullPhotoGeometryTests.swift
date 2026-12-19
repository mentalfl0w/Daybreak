import CoreGraphics
import DaybreakCore
import Testing

#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

struct FullPhotoGeometryTests {
    @Test func decodeWaitsForRealLayoutAndTracksRetinaAndZoom() {
        let size = CGSize(width: 1140, height: 800)
        #expect(FullPhotoGeometry.decodePixels(viewport: .zero, displayScale: 2, zoom: 1) == nil)
        let initial = FullPhotoGeometry.decodePixels(viewport: size, displayScale: 2, zoom: 1) ?? 0
        #expect(initial >= 2280)
        let expanded = FullPhotoGeometry.decodePixels(viewport: CGSize(width: 1800, height: 1000), displayScale: 2, zoom: 1) ?? 0
        #expect(expanded >= 3600 && expanded > initial)
        let zoomed = FullPhotoGeometry.decodePixels(viewport: size, displayScale: 2, zoom: 2.5) ?? 0
        #expect(zoomed >= 5700 && zoomed <= 8192)
    }

    @Test func fitsWideAndPortraitPhotosWithoutCropping() {
        let viewport = CGSize(width: 320, height: 480)
        #expect(FullPhotoGeometry.fittedSize(image: CGSize(width: 1600, height: 900), viewport: viewport) == CGSize(width: 320, height: 180))
        #expect(FullPhotoGeometry.fittedSize(image: CGSize(width: 900, height: 1600), viewport: viewport) == CGSize(width: 270, height: 480))
        #expect(FullPhotoGeometry.fittedSize(image: .zero, viewport: viewport) == .zero)
    }

    @Test func limitsPanToImageEdgesAndCentersAtFit() {
        let image = CGSize(width: 1600, height: 900)
        let viewport = CGSize(width: 320, height: 480)
        #expect(FullPhotoGeometry.clamped(CGSize(width: 400, height: -400), image: image, viewport: viewport, scale: 2) == CGSize(width: 160, height: 0))
        #expect(FullPhotoGeometry.clamped(CGSize(width: 100, height: 100), image: image, viewport: viewport, scale: 1) == .zero)
        #expect(FullPhotoGeometry.clamped(CGSize(width: -500, height: 500), image: image, viewport: viewport, scale: 4) == CGSize(width: -480, height: 120))
    }

    @Test func resizePreservesSubjectUntilNewBoundsRequireClamping() {
        let image = CGSize(width: 1600, height: 900)
        let old = CGSize(width: 320, height: 480)
        let wider = CGSize(width: 640, height: 480)
        #expect(FullPhotoGeometry.resized(CGSize(width: 80, height: 0), from: old, to: wider, image: image, scale: 2) == CGSize(width: 160, height: 0))
        #expect(FullPhotoGeometry.resized(CGSize(width: 1000, height: 1000), from: old, to: wider, image: image, scale: 2) == CGSize(width: 320, height: 120))
    }

    @Test func staleRequestsDistinguishOccurrenceImageAndRetry() {
        let wallpaper = WallpaperID(source: .bing, sourceImageID: "same")
        let otherWallpaper = WallpaperID(source: .bing, sourceImageID: "other")
        let firstKey = OccurrenceKey(source: .bing, market: .zhCN, localDate: LocalDate(year: 2026, month: 12, day: 1)!)
        let secondKey = OccurrenceKey(source: .bing, market: .zhCN, localDate: LocalDate(year: 2026, month: 12, day: 2)!)
        func item(_ key: OccurrenceKey, _ wallpaperID: WallpaperID) -> MemoryGalleryItem {
            MemoryGalleryItem(id: "group", occurrenceID: key, wallpaperID: wallpaperID,
                              dateText: "", title: nil, sourceText: nil, isFavorite: false)
        }
        let first = FullPhotoRequestID(item: item(firstKey, wallpaper), revision: 0)
        #expect(first != FullPhotoRequestID(item: item(secondKey, wallpaper), revision: 0))
        #expect(first != FullPhotoRequestID(item: item(firstKey, otherWallpaper), revision: 0))
        #expect(first != FullPhotoRequestID(item: item(firstKey, wallpaper), revision: 1))
    }

    @Test func onlyHorizontalFitScaleDragsTurnPages() {
        #expect(FullPhotoGeometry.pageDirection(translation: CGSize(width: -90, height: 10), scale: 1) == 1)
        #expect(FullPhotoGeometry.pageDirection(translation: CGSize(width: 90, height: 10), scale: 1) == -1)
        #expect(FullPhotoGeometry.pageDirection(translation: CGSize(width: 90, height: 10), scale: 2) == 0)
        #expect(FullPhotoGeometry.pageDirection(translation: CGSize(width: 30, height: 0), scale: 1) == 0)
        #expect(FullPhotoGeometry.pageDirection(translation: CGSize(width: 90, height: 100), scale: 1) == 0)
    }
}
