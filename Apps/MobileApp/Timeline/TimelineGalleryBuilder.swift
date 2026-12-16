import DaybreakCore
import Foundation

enum TimelineGalleryScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case favorites

    var id: String { rawValue }
}

struct TimelineGalleryItem: Identifiable, Sendable {
    let key: OccurrenceKey
    let wallpaperID: WallpaperID
    let title: String?
    let copyright: String?
    let hasThumbnail: Bool
    let hasOriginal: Bool
    let isFavorite: Bool
    let hasAvailableStory: Bool
    let hasUnavailableStory: Bool

    var id: OccurrenceKey { key }
    var date: LocalDate { key.localDate }
    var market: Market { key.market }
}

struct TimelineGalleryMonth: Identifiable, Sendable {
    let id: TimelineMonthKey
    let items: ArraySlice<TimelineGalleryItem>
}

enum TimelineGalleryBuilder {
    static func items(
        snapshot: RepositorySnapshot,
        market: Market,
        asOf: LocalDate,
        scope: TimelineGalleryScope
    ) -> [TimelineGalleryItem] {
        let lookup = RepositorySnapshotLookup(snapshot: snapshot)
        let latest = OccurrenceIndex.latest(snapshot.occurrences)
        let candidates: [WallpaperOccurrence]
        switch scope {
        case .all:
            candidates = latest.filter { $0.market == market && $0.localDate <= asOf }
        case .favorites:
            candidates = latest.filter {
                snapshot.favoriteWallpaperIDs.contains($0.wallpaperID)
                    && $0.localDate <= asOf
            }
        }

        let ordered = candidates.sorted { lhs, rhs in
            if lhs.localDate != rhs.localDate { return lhs.localDate > rhs.localDate }
            if lhs.market != rhs.market { return lhs.market < rhs.market }
            return lhs.wallpaperID < rhs.wallpaperID
        }

        var seenFavorites: Set<WallpaperID> = []
        var items: [TimelineGalleryItem] = []
        items.reserveCapacity(ordered.count)
        for occurrence in ordered {
            if scope == .favorites,
               !seenFavorites.insert(occurrence.wallpaperID).inserted {
                continue
            }
            items.append(item(for: occurrence, lookup: lookup))
        }
        return items
    }

    // `items` is already newest first. Slice its storage once per refresh, not per render.
    static func months(in items: [TimelineGalleryItem]) -> [TimelineGalleryMonth] {
        var months: [TimelineGalleryMonth] = []
        var start = items.startIndex
        while start < items.endIndex {
            let key = TimelineMonthKey(containing: items[start].date)
            var end = start + 1
            while end < items.endIndex, items[end].date.year == key.year, items[end].date.month == key.month {
                end += 1
            }
            months.append(TimelineGalleryMonth(id: key, items: items[start..<end]))
            start = end
        }
        return months
    }

    static func undatedFavoriteCount(
        snapshot: RepositorySnapshot,
        asOf: LocalDate
    ) -> Int {
        let dated = Set(
            OccurrenceIndex.latest(snapshot.occurrences)
                .filter { $0.localDate <= asOf }
                .map(\.wallpaperID)
        )
        return snapshot.favoriteWallpaperIDs.subtracting(dated).count
    }

    private static func item(
        for occurrence: WallpaperOccurrence,
        lookup: RepositorySnapshotLookup
    ) -> TimelineGalleryItem {
        let key = occurrence.id
        let metadata = lookup.metadata(for: key)
        let wallpaper = lookup.firstWallpaper(for: occurrence.wallpaperID)
        let match = lookup.attachedStoryMatch(for: occurrence, metadata: metadata)
        let hasUnavailableStory: Bool
        if let match, case .unavailable = match {
            hasUnavailableStory = true
        } else {
            hasUnavailableStory = false
        }
        return TimelineGalleryItem(
            key: key,
            wallpaperID: occurrence.wallpaperID,
            title: metadata?.title ?? wallpaper?.canonicalTitle,
            copyright: metadata?.copyright ?? wallpaper?.copyright,
            hasThumbnail: lookup.availableThumbnailIDs.contains(occurrence.wallpaperID),
            hasOriginal: lookup.availableOriginalIDs.contains(occurrence.wallpaperID),
            isFavorite: lookup.favoriteWallpaperIDs.contains(occurrence.wallpaperID),
            hasAvailableStory: match?.availableStory != nil,
            hasUnavailableStory: hasUnavailableStory
        )
    }
}
