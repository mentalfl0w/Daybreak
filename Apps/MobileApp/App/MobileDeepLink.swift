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
        }
    }
}
