import DaybreakCore
import Foundation

/// The widget's supported app destinations. Unknown or extended URLs are
/// ignored rather than interpreted as arbitrary navigation commands.
enum MobileDeepLink {
    enum Destination: Equatable {
        case today
        case favorites
        case recap
        case annualRecap
        case onThisDay(date: LocalDate?, market: Market?)
        case month(year: Int, month: Int)
        case year(Int)
        case photo(key: OccurrenceKey, wallpaperID: WallpaperID, from: DaybreakPhotoOrigin)
        case favoritePhoto(WallpaperID)
    }

    static func destination(for url: URL) -> Destination? {
        guard let destination = DaybreakWidgetLink.destination(for: url) else {
            return nil
        }
        switch destination {
        case .today:
            return .today
        case .favorites:
            return .favorites
        case .recap:
            return .recap
        case .annualRecap:
            return .annualRecap
        case .onThisDay(let date, let market):
            return .onThisDay(date: date, market: market)
        case .month(let year, let month):
            return .month(year: year, month: month)
        case .year(let year):
            return .year(year)
        case .photo(let key, let wallpaperID, let from):
            return .photo(key: key, wallpaperID: wallpaperID, from: from)
        case .favoritePhoto(let wallpaperID):
            return .favoritePhoto(wallpaperID)
        }
    }
}
