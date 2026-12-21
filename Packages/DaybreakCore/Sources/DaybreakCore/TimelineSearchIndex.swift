import Foundation

private struct IndexedTimelineSearchField: Sendable {
    let field: TimelineSearchField
    let normalizedText: String
}

private struct TimelineSearchDocument: Sendable {
    let occurrence: WallpaperOccurrence
    let metadata: WallpaperMetadataRecord?
    let wallpaper: WallpaperRecord?
    let storyMatch: StoryMatch?
    let fields: [IndexedTimelineSearchField]
}

private struct ScoredTimelineSearchResult {
    let result: TimelineSearchResult
    let relevance: Int
}

/// Immutable, cancellable search index for one repository snapshot.
///
/// Build this only for Timeline search; gallery-only lookups should continue to
/// use `RepositorySnapshotLookup` without normalizing every searchable string.
public struct TimelineSearchIndex: Sendable {
    private let documents: [TimelineSearchDocument]
    private let favoriteWallpaperIDs: Set<WallpaperID>

    public init(snapshot: RepositorySnapshot) {
        let index = Self.build(snapshot: snapshot, checkCancellation: {})
        self.documents = index.documents
        self.favoriteWallpaperIDs = index.favoriteWallpaperIDs
    }

    public init(cancellableSnapshot snapshot: RepositorySnapshot) throws {
        let index = try Self.build(snapshot: snapshot) {
            try Task.checkCancellation()
        }
        self.documents = index.documents
        self.favoriteWallpaperIDs = index.favoriteWallpaperIDs
    }

    private static func build(
        snapshot: RepositorySnapshot,
        checkCancellation: () throws -> Void
    ) rethrows -> (documents: [TimelineSearchDocument], favoriteWallpaperIDs: Set<WallpaperID>) {
        try checkCancellation()
        let lookup = RepositorySnapshotLookup(snapshot: snapshot)
        try checkCancellation()
        let occurrences = OccurrenceIndex.latest(snapshot.occurrences)
        try checkCancellation()
        var documents: [TimelineSearchDocument] = []
        documents.reserveCapacity(occurrences.count)
        var marketSearchText: [Market: String] = [:]

        for (index, occurrence) in occurrences.enumerated() {
            if index.isMultiple(of: 32) {
                try checkCancellation()
            }
            let metadata = lookup.metadata(for: occurrence.id)
            let wallpaper = lookup.lastWallpaper(for: occurrence.wallpaperID)
            let storyMatch = lookup.attachedStoryMatch(for: occurrence, metadata: metadata)
            var fields: [IndexedTimelineSearchField] = []
            fields.reserveCapacity(11)
            Self.appendSearchField(
                .localDate,
                text: occurrence.localDate.iso8601,
                to: &fields
            )
            let searchableMarket: String
            if let cached = marketSearchText[occurrence.market] {
                searchableMarket = cached
            } else {
                searchableMarket = Self.localizedMarketText(occurrence.market)
                marketSearchText[occurrence.market] = searchableMarket
            }
            Self.appendSearchField(.market, text: searchableMarket, to: &fields)
            Self.appendSearchField(.metadataTitle, text: metadata?.title, to: &fields)
            Self.appendSearchField(.metadataCopyright, text: metadata?.copyright, to: &fields)
            Self.appendSearchField(.wallpaperTitle, text: wallpaper?.canonicalTitle, to: &fields)
            Self.appendSearchField(.wallpaperCopyright, text: wallpaper?.copyright, to: &fields)
            if let story = storyMatch?.story {
                Self.appendSearchField(.storyTitle, text: story.title, to: &fields)
                Self.appendSearchField(.storyHeadline, text: story.headline, to: &fields)
                Self.appendSearchField(.storyBody, text: story.body, to: &fields)
                Self.appendSearchField(.storyQuickFact, text: story.quickFact, to: &fields)
                Self.appendSearchField(.storyCopyright, text: story.copyright, to: &fields)
            }
            documents.append(
                TimelineSearchDocument(
                    occurrence: occurrence,
                    metadata: metadata,
                    wallpaper: wallpaper,
                    storyMatch: storyMatch,
                    fields: fields
                )
            )
        }

        try checkCancellation()
        return (documents, lookup.favoriteWallpaperIDs)
    }

    /// All query terms must occur in searchable text for this occurrence.
    /// Text is Unicode-normalized and case-, diacritic-, and width-insensitive.
    /// Title matches rank before story text, then results sort by date and stable
    /// occurrence identity. Cancellation is checked throughout the scan and sort.
    public func search(
        query: String,
        scope: TimelineSearchScope = .all
    ) async throws -> [TimelineSearchResult] {
        try Task.checkCancellation()
        let terms = Self.normalized(query)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !terms.isEmpty else { return [] }

        var matches: [ScoredTimelineSearchResult] = []
        for (index, document) in documents.enumerated() {
            if index.isMultiple(of: 32) {
                try Task.checkCancellation()
            }
            if let year = scope.year, document.occurrence.localDate.year != year { continue }
            if !scope.markets.isEmpty, !scope.markets.contains(document.occurrence.market) {
                continue
            }
            if scope.favoritesOnly,
               !favoriteWallpaperIDs.contains(document.occurrence.wallpaperID) {
                continue
            }
            guard terms.allSatisfy({ term in
                document.fields.contains { $0.normalizedText.contains(term) }
            }) else {
                continue
            }

            let matchedFields = Set(document.fields.compactMap { indexedField in
                terms.contains { indexedField.normalizedText.contains($0) }
                    ? indexedField.field
                    : nil
            })
            let result = TimelineSearchResult(
                occurrence: document.occurrence,
                metadata: document.metadata,
                wallpaper: document.wallpaper,
                storyMatch: document.storyMatch,
                matchedFields: matchedFields
            )
            matches.append(
                ScoredTimelineSearchResult(
                    result: result,
                    relevance: Self.relevance(for: matchedFields)
                )
            )
        }
        try Task.checkCancellation()

        matches.sort { lhs, rhs in
            if lhs.relevance != rhs.relevance {
                return lhs.relevance > rhs.relevance
            }
            let left = lhs.result.occurrence
            let right = rhs.result.occurrence
            if left.localDate != right.localDate {
                return left.localDate > right.localDate
            }
            if left.id != right.id {
                return left.id < right.id
            }
            if left.wallpaperID != right.wallpaperID {
                return left.wallpaperID < right.wallpaperID
            }
            return left.revision < right.revision
        }
        try Task.checkCancellation()
        return matches.map(\.result)
    }

    private static func localizedMarketText(_ market: Market) -> String {
        var values = [market.rawValue]
        if let regionCode = Locale(identifier: market.rawValue).region?.identifier {
            for localeIdentifier in ["zh-Hans", "en", "ja"] {
                if let name = Locale(identifier: localeIdentifier)
                    .localizedString(forRegionCode: regionCode) {
                    values.append(name)
                }
            }
        }
        return values.joined(separator: " ")
    }

    private static func appendSearchField(
        _ field: TimelineSearchField,
        text: String?,
        to fields: inout [IndexedTimelineSearchField]
    ) {
        guard let text else { return }
        let normalizedText = normalized(text)
        guard !normalizedText.isEmpty else { return }
        fields.append(IndexedTimelineSearchField(field: field, normalizedText: normalizedText))
    }

    private static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .precomposedStringWithCanonicalMapping
    }

    private static func relevance(for fields: Set<TimelineSearchField>) -> Int {
        if fields.contains(.metadataTitle)
            || fields.contains(.wallpaperTitle)
            || fields.contains(.storyTitle)
            || fields.contains(.storyHeadline) {
            return 2
        }
        if fields.contains(.storyBody) || fields.contains(.storyQuickFact) {
            return 1
        }
        return 0
    }
}
