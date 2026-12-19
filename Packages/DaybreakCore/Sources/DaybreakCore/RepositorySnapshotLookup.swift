import Foundation

/// A searchable text field reported by a Timeline result for UI highlighting.
public enum TimelineSearchField: String, Hashable, Sendable, Codable {
    case localDate
    case market
    case metadataTitle
    case metadataCopyright
    case wallpaperTitle
    case wallpaperCopyright
    case storyTitle
    case storyHeadline
    case storyBody
    case storyQuickFact
    case storyCopyright
}

/// Filters applied after query matching. An empty market set means all markets.
public struct TimelineSearchScope: Hashable, Sendable {
    public let markets: Set<Market>
    public let favoritesOnly: Bool
    public let year: Int?

    public init(markets: Set<Market> = [], favoritesOnly: Bool = false, year: Int? = nil) {
        self.markets = markets
        self.favoritesOnly = favoritesOnly
        self.year = year
    }

    public static let all = TimelineSearchScope()
}

/// One matching local occurrence; the same image can therefore appear in
/// multiple results at different source dates or markets.
public struct TimelineSearchResult: Hashable, Sendable, Identifiable {
    public let occurrence: WallpaperOccurrence
    public let metadata: WallpaperMetadataRecord?
    public let wallpaper: WallpaperRecord?
    /// Present only when StoryMatcher strictly attaches a story to this
    /// occurrence by image identity or trusted URL, always within exact source,
    /// market, and source-local date.
    public let storyMatch: StoryMatch?
    public let matchedFields: Set<TimelineSearchField>

    public var id: OccurrenceKey { occurrence.id }
}



/// Immutable indexes for building gallery items from a repository snapshot.
///
/// Snapshot convenience lookups scan their backing arrays. This value prepares
/// the same lookups once so gallery builders can reuse them across occurrences.
public struct RepositorySnapshotLookup: Sendable {
    private struct WallpaperRecords: Sendable {
        let first: WallpaperRecord
        let last: WallpaperRecord
    }
    private let metadataByKey: [OccurrenceKey: WallpaperMetadataRecord]
    private let wallpapersByID: [WallpaperID: WallpaperRecords]
    private let storiesByOccurrence: [OccurrenceKey: [DailyStoryRecord]]

    public let availableThumbnailIDs: Set<WallpaperID>
    public let availableOriginalIDs: Set<WallpaperID>
    public let favoriteWallpaperIDs: Set<WallpaperID>

    public init(snapshot: RepositorySnapshot) {
        var metadataByKey: [OccurrenceKey: WallpaperMetadataRecord] = [:]
        metadataByKey.reserveCapacity(snapshot.metadata.count)
        for metadata in snapshot.metadata where metadataByKey[metadata.key] == nil {
            metadataByKey[metadata.key] = metadata
        }

        var wallpapersByID: [WallpaperID: WallpaperRecords] = [:]
        wallpapersByID.reserveCapacity(snapshot.wallpapers.count)
        for wallpaper in snapshot.wallpapers {
            if let existing = wallpapersByID[wallpaper.wallpaperID] {
                wallpapersByID[wallpaper.wallpaperID] = WallpaperRecords(
                    first: existing.first,
                    last: wallpaper
                )
            } else {
                wallpapersByID[wallpaper.wallpaperID] = WallpaperRecords(
                    first: wallpaper,
                    last: wallpaper
                )
            }
        }

        var storiesByOccurrence: [OccurrenceKey: [DailyStoryRecord]] = [:]
        storiesByOccurrence.reserveCapacity(snapshot.stories.count)
        for story in snapshot.stories {
            let key = OccurrenceKey(
                source: story.source,
                market: story.market,
                localDate: story.date
            )
            storiesByOccurrence[key, default: []].append(story)
        }


        self.metadataByKey = metadataByKey
        self.wallpapersByID = wallpapersByID
        self.storiesByOccurrence = storiesByOccurrence
        self.availableThumbnailIDs = snapshot.availableThumbnailIDs
        self.availableOriginalIDs = snapshot.availableOriginalIDs
        self.favoriteWallpaperIDs = snapshot.favoriteWallpaperIDs
    }

    /// Matches `RepositorySnapshot.metadata(for:)`: the first matching row wins.
    public func metadata(for key: OccurrenceKey) -> WallpaperMetadataRecord? {
        metadataByKey[key]
    }

    /// Matches a first-match array lookup, used by the mobile gallery builder.
    public func firstWallpaper(for wallpaperID: WallpaperID) -> WallpaperRecord? {
        wallpapersByID[wallpaperID]?.first
    }

    /// Matches the Mac gallery's dictionary construction, where the last row wins.
    public func lastWallpaper(for wallpaperID: WallpaperID) -> WallpaperRecord? {
        wallpapersByID[wallpaperID]?.last
    }


    /// Returns the exact match outcome only when a story attaches to this
    /// occurrence. Gallery badges do not display mismatch diagnostics, so
    /// stories for other dates or markets need not be scanned.
    public func attachedStoryMatch(
        for occurrence: WallpaperOccurrence,
        metadata: WallpaperMetadataRecord?
    ) -> StoryMatch? {
        let candidates = storiesByOccurrence[occurrence.id] ?? []

        return Self.matchAttachedStory(
            for: occurrence,
            metadata: metadata,
            stories: candidates
        )
    }

    private static func matchAttachedStory(
        for occurrence: WallpaperOccurrence,
        metadata: WallpaperMetadataRecord?,
        stories: [DailyStoryRecord]
    ) -> StoryMatch? {
        let match = StoryMatcher.match(
            occurrence: occurrence,
            metadata: metadata,
            stories: stories
        )
        return match.story == nil ? nil : match
    }


}
