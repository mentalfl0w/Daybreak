import DaybreakCore
import Foundation

/// Builds the same bounded local-only publication for the mobile and Mac hosts.
enum DaybreakWidgetSnapshotBuilder {
    static func makePublication(
        repository: RepositorySnapshot,
        market: Market,
        asOf: LocalDate,
        today: WidgetSnapshotImageSource?,
        interfaceLanguageIdentifier: String?,
        thumbnailURL: @escaping @Sendable (WallpaperID) async -> URL?
    ) async -> WidgetSnapshotPublication? {
        guard let monthStart = LocalDate(year: asOf.year, month: asOf.month, day: 1),
              let monthEnd = LocalDate(
                year: asOf.year,
                month: asOf.month,
                day: LocalDate.daysInMonth(year: asOf.year, month: asOf.month)
              ),
              let monthRange = LocalDateRange(start: monthStart, end: monthEnd),
              let yearStart = LocalDate(year: asOf.year, month: 1, day: 1),
              let yearEnd = LocalDate(year: asOf.year, month: 12, day: 31),
              let yearRange = LocalDateRange(start: yearStart, end: yearEnd)
        else {
            return nil
        }

        let favoriteIDs = repository.favoriteWallpaperIDs
        let (
            monthlyData,
            annualData,
            onThisDay,
            favorites,
            annualPhotoCandidates,
            onThisDayImages
        ) = await Task.detached(priority: .utility) {
            let monthly = RecapBuilder.monthly(
                occurrences: repository.occurrences,
                stories: repository.stories,
                metadata: repository.metadata,
                favoriteImageIDs: favoriteIDs,
                range: monthRange,
                asOf: asOf,
                firstObservedDate: repository.firstObservedDate
            )
            let annual = RecapBuilder.yearly(
                occurrences: repository.occurrences,
                stories: repository.stories,
                metadata: repository.metadata,
                favoriteImageIDs: favoriteIDs,
                range: yearRange,
                asOf: asOf,
                firstObservedDate: repository.firstObservedDate
            )
            let onThisDay = RecapBuilder.onThisDay(
                occurrences: repository.occurrences,
                asOf: asOf,
                firstObservedDate: repository.firstObservedDate,
                market: market
            )
            let favorites = RecapBuilder.favorites(
                occurrences: repository.occurrences,
                favoriteImageIDs: favoriteIDs,
                asOf: asOf
            )
            let annualPhotos = DaybreakWidgetPresentation.annualPhotoSample(
                occurrences: repository.occurrences,
                eligibleMonths: annual.months,
                range: yearRange,
                asOf: asOf,
                preferredMarket: market,
                maximumImages: 12
            )
            let onThisDayPhotos = DaybreakWidgetPresentation.onThisDayPhotoSample(
                occurrences: onThisDay.occurrences,
                maximumImages: DaybreakWidgetSnapshotStore.maximumOnThisDayImages
            )
            return (monthly, annual, onThisDay, favorites, annualPhotos, onThisDayPhotos)
        }.value

        let recap = DaybreakWidgetRecapSnapshot(recap: monthlyData)
        let annualRecap = DaybreakWidgetAnnualRecapSnapshot(annualData)
        let favoriteEntries = Array(
            favorites.entries.prefix(DaybreakWidgetSnapshotStore.maximumFavoriteImages)
        )
        let monthlyPhotoOccurrences = Array(
            GalleryOccurrenceSelector.uniqueSorted(
                monthlyData.days.flatMap { $0.occurrences },
                preferredMarket: market
            )
            .prefix(DaybreakWidgetSnapshotStore.maximumMonthlyRecapImages)
        )

        var imageIDs = Set(favoriteEntries.map(\.wallpaperID))
        imageIDs.formUnion(onThisDayImages.map(\.wallpaperID))
        imageIDs.formUnion(monthlyPhotoOccurrences.map(\.wallpaperID))
        imageIDs.formUnion(annualPhotoCandidates.map(\.wallpaperID))
        if let today {
            imageIDs.insert(today.wallpaperID)
        }

        var thumbnailURLs: [WallpaperID: URL] = [:]
        for wallpaperID in imageIDs {
            if let url = await thumbnailURL(wallpaperID) {
                thumbnailURLs[wallpaperID] = url
            }
        }

        var wallpapersByID: [WallpaperID: WallpaperRecord] = [:]
        for record in repository.wallpapers
        where imageIDs.contains(record.wallpaperID) && wallpapersByID[record.wallpaperID] == nil {
            wallpapersByID[record.wallpaperID] = record
        }
        var metadataByKey: [OccurrenceKey: WallpaperMetadataRecord] = [:]
        for metadata in repository.metadata where metadataByKey[metadata.key] == nil {
            metadataByKey[metadata.key] = metadata
        }

        func imageSource(
            wallpaperID: WallpaperID,
            occurrence: WallpaperOccurrence?,
            titleOverride: String? = nil,
            creditOverride: String? = nil,
            quickFactOverride: String? = nil
        ) -> WidgetSnapshotImageSource {
            let record = wallpapersByID[wallpaperID]
            let metadata = occurrence.flatMap { metadataByKey[$0.id] }
            return WidgetSnapshotImageSource(
                wallpaperID: wallpaperID,
                occurrence: occurrence,
                title: titleOverride ?? metadata?.title ?? record?.canonicalTitle,
                thumbnailURL: thumbnailURLs[wallpaperID],
                credit: creditOverride ?? metadata?.copyright ?? record?.copyright,
                quickFact: quickFactOverride
            )
        }

        let todaySource = today.map {
            imageSource(
                wallpaperID: $0.wallpaperID,
                occurrence: $0.occurrence,
                titleOverride: $0.title,
                creditOverride: $0.credit,
                quickFactOverride: $0.quickFact
            )
        }
        let favoriteSources = favoriteEntries.map { entry in
            imageSource(
                wallpaperID: entry.wallpaperID,
                occurrence: entry.occurrences.last
            )
        }
        let onThisDaySources = onThisDayImages.map { occurrence in
            imageSource(
                wallpaperID: occurrence.wallpaperID,
                occurrence: occurrence
            )
        }

        let cachedAnnualCandidates = annualPhotoCandidates.filter {
            thumbnailURLs[$0.wallpaperID] != nil
        }
        let annualPhotoOccurrences = DaybreakWidgetPresentation.annualPhotoSample(
            occurrences: cachedAnnualCandidates,
            eligibleMonths: annualData.months,
            range: yearRange,
            asOf: asOf,
            preferredMarket: market,
            maximumImages: DaybreakWidgetSnapshotStore.maximumAnnualRecapImages
        )
        let annualSources = annualPhotoOccurrences.compactMap { occurrence -> WidgetSnapshotImageSource? in
            guard let thumbnailURL = thumbnailURLs[occurrence.wallpaperID] else { return nil }
            let source = imageSource(
                wallpaperID: occurrence.wallpaperID,
                occurrence: occurrence
            )
            return WidgetSnapshotImageSource(
                wallpaperID: source.wallpaperID,
                occurrence: source.occurrence,
                title: source.title,
                thumbnailURL: thumbnailURL,
                credit: source.credit
            )
        }
        let monthlySources = monthlyPhotoOccurrences.compactMap { occurrence -> WidgetSnapshotImageSource? in
            guard let thumbnailURL = thumbnailURLs[occurrence.wallpaperID] else { return nil }
            let source = imageSource(
                wallpaperID: occurrence.wallpaperID,
                occurrence: occurrence
            )
            return WidgetSnapshotImageSource(
                wallpaperID: source.wallpaperID,
                occurrence: source.occurrence,
                title: source.title,
                thumbnailURL: thumbnailURL
            )
        }

        return WidgetSnapshotPublication(
            today: todaySource,
            favorites: favoriteSources,
            totalFavoriteCount: favorites.favoriteImageCount,
            recap: recap,
            interfaceLanguageIdentifier: interfaceLanguageIdentifier,
            annualRecap: annualRecap,
            annualImages: annualSources,
            onThisDay: WidgetSnapshotOnThisDayPublication(
                recap: onThisDay,
                images: onThisDaySources
            ),
            monthlyImages: monthlySources
        )
    }
}
