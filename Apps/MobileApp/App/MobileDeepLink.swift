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
    }

    static func destination(for url: URL) -> Destination? {
        guard url.scheme?.caseInsensitiveCompare("daybreak") == .orderedSame,
              url.path.isEmpty,
              url.fragment == nil,
              url.user == nil,
              url.password == nil,
              url.port == nil,
              let host = url.host?.lowercased()
        else {
            return nil
        }

        switch host {
        case "today":
            return url.query == nil ? .today : nil
        case "favorites":
            return url.query == nil ? .favorites : nil
        case "recap":
            return url.query == nil ? .recap : nil
        case "annual-recap":
            return url.query == nil ? .annualRecap : nil
        case "on-this-day":
            guard let query = url.query else {
                return .onThisDay(date: nil, market: nil)
            }
            guard !query.isEmpty,
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let items = components.queryItems,
                  items.count == 2,
                  Set(items.map(\.name)) == Set(["date", "market"]),
                  let dateString = items.first(where: { $0.name == "date" })?.value,
                  let date = LocalDate(iso8601: dateString),
                  let marketString = items.first(where: { $0.name == "market" })?.value
            else {
                return nil
            }
            let market = Market(marketString)
            guard market.isValid else { return nil }
            return .onThisDay(date: date, market: market)
        default:
            return nil
        }
    }
}
