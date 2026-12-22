import AppKit
import Testing
@testable import Daybreak

@Suite("Decoded image budgets")
@MainActor
struct DecodedImageCacheTests {
    private func key(_ name: String, _ category: MacDecodedImageCache.Category) -> MacDecodedImageCache.Key {
        MacDecodedImageCache.Key(
            path: name, maxPixelSize: 512, modifiedAt: nil,
            fileNumber: nil, fileSize: nil, category: category
        )
    }

    private func image() -> DecodedImage {
        DecodedImage(image: NSImage(size: NSSize(width: 1, height: 1)), pixelWidth: 1, pixelHeight: 1)
    }

    @Test func galleryEvictionDoesNotEvictHeroAndOversizedImagesAreNotRetained() {
        let cache = MacDecodedImageCache()
        let hero = key("hero", .hero)
        let first = key("first", .gallery)
        let second = key("second", .gallery)
        let oversized = key("oversized", .gallery)
        let generation = cache.lookup(hero).1
        cache.insert(image(), cost: 64 * 1_024 * 1_024, for: hero, generation: generation)
        cache.insert(image(), cost: 20 * 1_024 * 1_024, for: first, generation: generation)
        cache.insert(image(), cost: 20 * 1_024 * 1_024, for: second, generation: generation)
        cache.insert(image(), cost: 33 * 1_024 * 1_024, for: oversized, generation: generation)

        #expect(cache.lookup(hero).0 != nil)
        #expect(cache.lookup(first).0 == nil)
        #expect(cache.lookup(second).0 != nil)
        #expect(cache.lookup(oversized).0 == nil)
    }

    @Test func clearingRejectsAnInFlightDecode() {
        let cache = MacDecodedImageCache()
        let key = key("photo", .hero)
        let oldGeneration = cache.lookup(key).1
        cache.insert(image(), cost: 4, for: key, generation: oldGeneration)
        cache.removeAll()
        cache.insert(image(), cost: 4, for: key, generation: oldGeneration)
        #expect(cache.lookup(key).0 == nil)

        let newGeneration = cache.lookup(key).1
        cache.insert(image(), cost: 4, for: key, generation: newGeneration)
        #expect(cache.lookup(key).0 != nil)
    }
}
