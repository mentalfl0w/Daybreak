import Foundation

/// Selects destinations from the same immutable snapshot that the widget displays.
public enum WidgetPhotoTarget {
    public static func photo(
        occurrence: WallpaperOccurrence?,
        wallpaperID: WallpaperID,
        origin: DaybreakPhotoOrigin,
        fallback: URL
    ) -> URL {
        guard let occurrence, occurrence.wallpaperID == wallpaperID else { return fallback }
        return DaybreakWidgetLink.photo(key: occurrence.id, wallpaperID: wallpaperID, from: origin) ?? fallback
    }

    public static func today(_ image: DaybreakWidgetImageSnapshot?) -> URL {
        guard let image else { return DaybreakWidgetLink.today }
        return photo(occurrence: image.occurrence, wallpaperID: image.wallpaperID,
                     origin: .today, fallback: DaybreakWidgetLink.today)
    }

    public static func favorite(_ image: DaybreakWidgetImageSnapshot) -> URL {
        guard image.occurrence != nil else {
            return DaybreakWidgetLink.favoritePhoto(image.wallpaperID) ?? DaybreakWidgetLink.favorites
        }
        return photo(occurrence: image.occurrence, wallpaperID: image.wallpaperID,
                     origin: .favorites, fallback: DaybreakWidgetLink.favorites)
    }

    public static func favorites(_ images: [DaybreakWidgetImageSnapshot], singlePhoto: Bool) -> URL {
        guard singlePhoto, let first = images.first else { return DaybreakWidgetLink.favorites }
        return favorite(first)
    }

    public static func month(_ recap: DaybreakWidgetRecapSnapshot?) -> URL {
        guard let recap else { return DaybreakWidgetLink.recap }
        return DaybreakWidgetLink.month(year: recap.rangeStart.year, month: recap.rangeStart.month)
    }

    public static func year(_ recap: DaybreakWidgetAnnualRecapSnapshot?) -> URL {
        guard let recap else { return DaybreakWidgetLink.annualRecap }
        return DaybreakWidgetLink.year(recap.rangeStart.year)
    }

    public static func onThisDay(_ recap: DaybreakWidgetOnThisDaySnapshot?) -> URL {
        guard let recap else { return DaybreakWidgetLink.onThisDay }
        return DaybreakWidgetLink.onThisDay(date: recap.asOf, market: recap.market)
    }
}
