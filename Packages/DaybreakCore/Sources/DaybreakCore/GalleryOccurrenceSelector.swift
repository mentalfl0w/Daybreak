import Foundation

/// Selects the representative occurrence for a visual gallery.
///
/// Gallery ordering is newest source-local date first. For equal dates, the
/// preferred market wins, followed by deterministic market, image, and
/// occurrence ordering. Image-level duplicates are removed only after that
/// ordering so the retained occurrence carries the correct source identity.
public enum GalleryOccurrenceSelector {
    public static func uniqueSorted(
        _ occurrences: [WallpaperOccurrence],
        preferredMarket: Market? = nil
    ) -> [WallpaperOccurrence] {
        let sorted = occurrences.sorted { lhs, rhs in
            if lhs.localDate != rhs.localDate {
                return lhs.localDate > rhs.localDate
            }
            if let preferredMarket {
                let lhsPreferred = lhs.market == preferredMarket
                let rhsPreferred = rhs.market == preferredMarket
                if lhsPreferred != rhsPreferred {
                    return lhsPreferred
                }
            }
            if lhs.market != rhs.market {
                return lhs.market < rhs.market
            }
            if lhs.wallpaperID != rhs.wallpaperID {
                return lhs.wallpaperID < rhs.wallpaperID
            }
            return lhs.id < rhs.id
        }

        var seenWallpaperIDs = Set<WallpaperID>()
        return sorted.filter { occurrence in
            seenWallpaperIDs.insert(occurrence.wallpaperID).inserted
        }
    }
}
