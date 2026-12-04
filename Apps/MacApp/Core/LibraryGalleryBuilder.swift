import DaybreakCore
import Foundation

/// Calendar month identity for the source-local dates shown by the library.
struct LibraryMonthKey: Hashable, Sendable, Comparable, Identifiable {
    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        let total = year * 12 + (month - 1)
        var normalizedYear = total / 12
        var normalizedMonth = total % 12
        if normalizedMonth < 0 {
            normalizedMonth += 12
            normalizedYear -= 1
        }
        self.year = normalizedYear
        self.month = normalizedMonth + 1
    }

    init(containing date: LocalDate) {
        self.init(year: date.year, month: date.month)
    }

    var id: String { "\(year)-\(month)" }

    func adding(months: Int) -> LibraryMonthKey {
        LibraryMonthKey(year: year, month: month + months)
    }

    static func < (lhs: LibraryMonthKey, rhs: LibraryMonthKey) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

enum LibraryScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case favorites

    var id: String { rawValue }
}

enum LibrarySearchFilter: String, CaseIterable, Identifiable, Sendable {
    case allMarkets
    case currentMarket

    var id: String { rawValue }

    func scope(
        for market: Market,
        favoritesOnly: Bool = false
    ) -> TimelineSearchScope {
        switch self {
        case .allMarkets:
            TimelineSearchScope(markets: [], favoritesOnly: favoritesOnly)
        case .currentMarket:
            TimelineSearchScope(markets: [market], favoritesOnly: favoritesOnly)
        }
    }
}

/// One observed market/date occurrence as displayed in the gallery.
///
/// Flags stay separate: a thumbnail, an original, a story and a favorite are
/// independent facts and none implies another.
struct LibraryGalleryItem: Hashable, Sendable, Identifiable {
    let occurrence: WallpaperOccurrence
    let title: String?
    let copyright: String?
    let hasThumbnail: Bool
    let hasOriginal: Bool
    let isFavorite: Bool
    let hasStory: Bool
    let hasUnavailableStory: Bool

    var id: OccurrenceKey { occurrence.id }
    var wallpaperID: WallpaperID { occurrence.wallpaperID }
    var date: LocalDate { occurrence.localDate }
    var market: Market { occurrence.market }
    var sidecarTitle: String { title ?? wallpaperID.sourceImageID }
}

struct LibrarySearchResultGroup: Identifiable {
    let wallpaperID: WallpaperID
    let results: [TimelineSearchResult]

    var id: WallpaperID { wallpaperID }

    static func groups(from results: [TimelineSearchResult]) -> [LibrarySearchResultGroup] {
        var order: [WallpaperID] = []
        var grouped: [WallpaperID: [TimelineSearchResult]] = [:]
        for result in results {
            let wallpaperID = result.occurrence.wallpaperID
            if grouped[wallpaperID] == nil {
                order.append(wallpaperID)
            }
            grouped[wallpaperID, default: []].append(result)
        }
        return order.map {
            LibrarySearchResultGroup(wallpaperID: $0, results: grouped[$0] ?? [])
        }
    }
}

struct LibraryGallerySection: Hashable, Sendable, Identifiable {
    let key: LibraryMonthKey
    let items: [LibraryGalleryItem]

    var id: LibraryMonthKey { key }

    /// Preserves the input order (newest first) and groups by month.
    static func sections(from items: [LibraryGalleryItem]) -> [LibraryGallerySection] {
        var order: [LibraryMonthKey] = []
        var buckets: [LibraryMonthKey: [LibraryGalleryItem]] = [:]
        for item in items {
            let key = LibraryMonthKey(containing: item.date)
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(item)
        }
        return order.map { LibraryGallerySection(key: $0, items: buckets[$0] ?? []) }
    }
}

enum LibraryGalleryBuilder {
    static func items(snapshot: RepositorySnapshot, market: Market) -> [LibraryGalleryItem] {
        let lookup = RepositorySnapshotLookup(snapshot: snapshot)
        return snapshot.occurrences
            .filter { $0.market == market }
            .sorted { lhs, rhs in
                if lhs.localDate != rhs.localDate {
                    return lhs.localDate > rhs.localDate
                }
                return lhs.wallpaperID < rhs.wallpaperID
            }
            .map { occurrence in
                let key = occurrence.id
                let metadata = lookup.metadata(for: key)
                let wallpaper = lookup.lastWallpaper(for: occurrence.wallpaperID)
                let match = lookup.attachedStoryMatch(
                    for: occurrence,
                    metadata: metadata
                )
                let hasUnavailableStory: Bool
                if let match, case .unavailable = match {
                    hasUnavailableStory = true
                } else {
                    hasUnavailableStory = false
                }
                return LibraryGalleryItem(
                    occurrence: occurrence,
                    title: metadata?.title ?? wallpaper?.canonicalTitle,
                    copyright: metadata?.copyright ?? wallpaper?.copyright,
                    hasThumbnail: lookup.availableThumbnailIDs.contains(occurrence.wallpaperID),
                    hasOriginal: lookup.availableOriginalIDs.contains(occurrence.wallpaperID),
                    isFavorite: snapshot.favoriteWallpaperIDs.contains(occurrence.wallpaperID),
                    hasStory: match?.availableStory != nil,
                    hasUnavailableStory: hasUnavailableStory
                )
            }
    }
}
