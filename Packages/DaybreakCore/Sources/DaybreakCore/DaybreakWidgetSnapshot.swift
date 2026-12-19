import Foundation

/// Deep links exposed by the optional mobile widgets.
public enum DaybreakWidgetLink {
    public static let today = URL(string: "daybreak://today")!
    public static let favorites = URL(string: "daybreak://favorites")!
    public static let recap = URL(string: "daybreak://recap")!
    public static let annualRecap = URL(string: "daybreak://annual-recap")!
    public static let onThisDay = URL(string: "daybreak://on-this-day")!

    public static func onThisDay(for occurrence: WallpaperOccurrence?) -> URL {
        guard let occurrence else { return onThisDay }
        return onThisDay(date: occurrence.localDate, market: occurrence.market)
    }

    public static func onThisDay(date: LocalDate, market: Market) -> URL {
        var components = URLComponents()
        components.scheme = "daybreak"
        components.host = "on-this-day"
        components.queryItems = [
            URLQueryItem(name: "date", value: date.iso8601),
            URLQueryItem(name: "market", value: market.rawValue)
        ]
        guard let url = components.url, destination(for: url) == .onThisDay(date: date, market: market)
        else { return onThisDay }
        return url
    }
}

public enum DaybreakPhotoOrigin: String, CaseIterable, Sendable {
    case today, month, year, favorites, shared
    case onThisDay = "on-this-day"
}

/// A validated destination shared by the mobile app and the Mac widget host.
public enum DaybreakWidgetDestination: Equatable, Sendable {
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

public extension DaybreakWidgetLink {
    static func month(year: Int, month: Int) -> URL {
        link("recap", ["year": String(year), "month": String(month), "scope": "all"],
             matching: .month(year: year, month: month)) ?? recap
    }

    static func year(_ year: Int) -> URL {
        link("annual-recap", ["year": String(year), "scope": "all"], matching: .year(year)) ?? annualRecap
    }

    static func photo(key: OccurrenceKey, wallpaperID: WallpaperID, from: DaybreakPhotoOrigin) -> URL? {
        link("photo", ["source": key.source.rawValue, "market": key.market.rawValue,
                       "date": key.localDate.iso8601, "image": wallpaperID.sourceImageID, "from": from.rawValue],
             matching: .photo(key: key, wallpaperID: wallpaperID, from: from))
    }

    static func favoritePhoto(_ id: WallpaperID) -> URL? {
        link("favorite-photo", ["source": id.source.rawValue, "image": id.sourceImageID],
             matching: .favoritePhoto(id))
    }

    private static func link(_ host: String, _ values: [String: String], matching expected: DaybreakWidgetDestination) -> URL? {
        var components = URLComponents()
        components.scheme = "daybreak"
        components.host = host
        components.queryItems = values.keys.sorted().map { URLQueryItem(name: $0, value: values[$0]) }
        guard let url = components.url, destination(for: url) == expected else { return nil }
        return url
    }

    static func destination(for url: URL) -> DaybreakWidgetDestination? {
        let raw = url.absoluteString
        guard raw.utf8.count <= 2048,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              raw.prefix(while: { $0 != "?" }).lowercased() == "daybreak://" + host,
              components.fragment == nil else { return nil }

        guard let items = components.queryItems else {
            switch host {
            case "today": return .today
            case "favorites": return .favorites
            case "recap": return .recap
            case "annual-recap": return .annualRecap
            case "on-this-day": return .onThisDay(date: nil, market: nil)
            default: return nil
            }
        }
        var fields: [String: String] = [:]
        for item in items {
            guard let value = item.value, !value.isEmpty, fields[item.name] == nil else { return nil }
            fields[item.name] = value
        }
        switch host {
        case "recap", "annual-recap":
            guard fields["scope"] == "all", let y = fields["year"], y.count == 4,
                  let year = Int(y), (1000...9999).contains(year), String(year) == y else { return nil }
            if host == "annual-recap" { return fields.count == 2 ? .year(year) : nil }
            guard fields.count == 3, let m = fields["month"], let month = Int(m),
                  (1...12).contains(month), String(month) == m else { return nil }
            return .month(year: year, month: month)
        case "photo", "on-this-day", "favorite-photo":
            if host == "favorite-photo" {
                guard fields.count == 2, let id = imageID(fields) else { return nil }
                return .favoritePhoto(id)
            }
            guard let d = fields["date"], let date = LocalDate(iso8601: d),
                  let tag = fields["market"], tag.wholeMatch(of: /[a-z]{2,3}(?:-[A-Z][a-z]{3})?-(?:[A-Z]{2}|[0-9]{3})/) != nil
            else { return nil }
            let market = Market(tag)
            if host == "on-this-day" { return fields.count == 2 ? .onThisDay(date: date, market: market) : nil }
            guard fields.count == 5, let id = imageID(fields), let value = fields["from"],
                  let origin = DaybreakPhotoOrigin(rawValue: value) else { return nil }
            return .photo(key: OccurrenceKey(source: id.source, market: market, localDate: date),
                          wallpaperID: id, from: origin)
        default: return nil
        }
    }

    private static func imageID(_ fields: [String: String]) -> WallpaperID? {
        guard fields["source"] == SourceID.bing.rawValue, let token = fields["image"],
              token.utf8.count <= 512, token.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9._: &+-]*/) != nil,
              !token.hasSuffix(" ") else { return nil }
        return WallpaperID(source: .bing, sourceImageID: token)
    }
}

/// One local image candidate before the host copies a bounded thumbnail into
/// the shared widget cache. Favorites without a stored occurrence remain
/// representable without inventing a date or market.
public struct DaybreakWidgetImageInput: Sendable {
    public let wallpaperID: WallpaperID
    public let occurrence: WallpaperOccurrence?
    public let title: String?
    public let credit: String?
    public let thumbnailData: Data?
    public let quickFact: String?

    public init(
        wallpaperID: WallpaperID,
        occurrence: WallpaperOccurrence?,
        title: String?,
        credit: String? = nil,
        thumbnailData: Data? = nil,
        quickFact: String? = nil
    ) {
        self.wallpaperID = wallpaperID
        self.occurrence = occurrence
        self.title = title
        self.credit = credit
        self.thumbnailData = thumbnailData
        self.quickFact = quickFact
    }

}

/// A capped set of source-local occurrences for the On This Day widget.
public struct DaybreakWidgetOnThisDayInput: Sendable {
    public let asOf: LocalDate
    public let market: Market
    public let firstObservedDate: LocalDate?
    public let eligibleYearCount: Int?
    /// All distinct prior years with a matching local occurrence, including
    /// archive years before the observation boundary.
    public let observedYearCount: Int
    /// Matching years inside the local observation window; nil when unknown.
    public let eligibleObservedYearCount: Int?
    /// Matching archive years before the local observation boundary; nil when
    /// the boundary is unknown or unusable.
    public let preObservationArchiveYearCount: Int?
    public let images: [DaybreakWidgetImageInput]

    public init(
        asOf: LocalDate,
        market: Market,
        firstObservedDate: LocalDate?,
        eligibleYearCount: Int?,
        observedYearCount: Int,
        images: [DaybreakWidgetImageInput],
        eligibleObservedYearCount: Int? = nil,
        preObservationArchiveYearCount: Int? = nil
    ) {
        self.asOf = asOf
        self.market = market
        self.firstObservedDate = firstObservedDate
        self.eligibleYearCount = eligibleYearCount
        self.observedYearCount = observedYearCount
        self.eligibleObservedYearCount = eligibleObservedYearCount
        self.preObservationArchiveYearCount = preObservationArchiveYearCount
        self.images = images
    }

    public var isValid: Bool {
        guard market.isValid,
              images.count <= DaybreakWidgetSnapshotStore.maximumOnThisDayImages,
              onThisDayCoverageIsValid(
                  firstObservedDate: firstObservedDate,
                  asOf: asOf,
                  eligibleYearCount: eligibleYearCount,
                  observedYearCount: observedYearCount,
                  eligibleObservedYearCount: eligibleObservedYearCount,
                  preObservationArchiveYearCount: preObservationArchiveYearCount,
                  visibleOccurrences: images.compactMap(\.occurrence)
              )
        else {
            return false
        }

        return images.allSatisfy { image in
            guard let occurrence = image.occurrence else { return false }
            return occurrence.isValid
                && occurrence.wallpaperID == image.wallpaperID
                && occurrence.market == market
                && occurrence.localDate.year < asOf.year
                && occurrence.localDate.month == asOf.month
                && occurrence.localDate.day == asOf.day
        }
    }
}

private func onThisDayCoverageIsValid(
    firstObservedDate: LocalDate?,
    asOf: LocalDate,
    eligibleYearCount: Int?,
    observedYearCount: Int,
    eligibleObservedYearCount: Int?,
    preObservationArchiveYearCount: Int?,
    visibleOccurrences: [WallpaperOccurrence]
) -> Bool {
    guard observedYearCount >= 0 else { return false }

    let visibleYears = Set(visibleOccurrences.map(\.localDate.year))
    guard observedYearCount >= visibleYears.count else { return false }

    guard let firstObservedDate, firstObservedDate <= asOf else {
        return eligibleYearCount == nil
            && eligibleObservedYearCount == nil
            && preObservationArchiveYearCount == nil
    }
    guard let eligibleYearCount, eligibleYearCount >= 0 else { return false }

    switch (eligibleObservedYearCount, preObservationArchiveYearCount) {
    case let (.some(eligibleObserved), .some(preObservationArchive)):
        let visibleEligibleYears = Set(
            visibleOccurrences.lazy
                .filter { $0.localDate >= firstObservedDate }
                .map(\.localDate.year)
        )
        let visibleArchiveYears = Set(
            visibleOccurrences.lazy
                .filter { $0.localDate < firstObservedDate }
                .map(\.localDate.year)
        )
        return eligibleObserved >= 0
            && eligibleObserved <= eligibleYearCount
            && eligibleObserved <= observedYearCount
            && eligibleObserved >= visibleEligibleYears.count
            && preObservationArchive >= visibleArchiveYears.count
            && preObservationArchive == observedYearCount - eligibleObserved
    case (nil, nil):
        // Older snapshots used observedYearCount for local coverage. They
        // could only be published when it fit the eligible denominator.
        return observedYearCount <= eligibleYearCount
    default:
        return false
    }
}

/// One complete publication from the mobile repository to all widget kinds.
/// A single aggregate file keeps Today, Favorites and Recap on the same source
/// revision when WidgetKit reads the shared cache.
public struct DaybreakWidgetSnapshotInput: Sendable {
    public let today: DaybreakWidgetImageInput?
    public let favorites: [DaybreakWidgetImageInput]
    public let totalFavoriteCount: Int
    public let recap: DaybreakWidgetRecapSnapshot?
    /// A bounded sample of real, locally cached images from the recap month.
    public let monthlyImages: [DaybreakWidgetImageInput]
    public let annualRecap: DaybreakWidgetAnnualRecapSnapshot?
    /// A bounded sample of distinct, locally cached images across the recap year.
    public let annualImages: [DaybreakWidgetImageInput]
    public let onThisDay: DaybreakWidgetOnThisDayInput?
    /// Nil follows the system locale; explicit app choices use `zh-Hans`, `en`
    /// or `ja` and are applied by the widget extension.
    public let interfaceLanguageIdentifier: String?

    public init(
        today: DaybreakWidgetImageInput?,
        favorites: [DaybreakWidgetImageInput],
        totalFavoriteCount: Int,
        recap: DaybreakWidgetRecapSnapshot?,
        interfaceLanguageIdentifier: String? = nil,
        annualRecap: DaybreakWidgetAnnualRecapSnapshot? = nil,
        annualImages: [DaybreakWidgetImageInput] = [],
        onThisDay: DaybreakWidgetOnThisDayInput? = nil,
        monthlyImages: [DaybreakWidgetImageInput] = []
    ) {
        self.today = today
        self.favorites = favorites
        self.totalFavoriteCount = totalFavoriteCount
        self.recap = recap
        self.monthlyImages = monthlyImages
        self.annualRecap = annualRecap
        self.annualImages = annualImages
        self.onThisDay = onThisDay
        self.interfaceLanguageIdentifier = interfaceLanguageIdentifier
    }

}

/// One observed calendar date with its locally recorded content counts.
public struct DaybreakWidgetObservedDaySnapshot: Codable, Hashable, Sendable {
    public let date: LocalDate
    public let uniqueImageCount: Int
    public let favoriteImageCount: Int

    public init(date: LocalDate, uniqueImageCount: Int, favoriteImageCount: Int) {
        self.date = date
        self.uniqueImageCount = uniqueImageCount
        self.favoriteImageCount = favoriteImageCount
    }

    public var isValid: Bool {
        uniqueImageCount > 0
            && favoriteImageCount >= 0
            && favoriteImageCount <= uniqueImageCount
    }
}
/// Minimal monthly recap projection. Counts and coverage come directly from a
/// `RecapSummary`; `eligibleDays == nil` means the local observation start is
/// unknown, not that the source published zero images.
public struct DaybreakWidgetRecapSnapshot: Codable, Hashable, Sendable {
    public let rangeStart: LocalDate
    public let rangeEnd: LocalDate
    public let asOf: LocalDate
    public let eligibleDays: Int?
    public let observedDays: Int
    public let uniqueImageCount: Int
    public let favoriteImageCount: Int
    public let coverageState: CoverageState
    /// Observed dates only. Unobserved dates are not fabricated as records.
    public let observedDates: [DaybreakWidgetObservedDaySnapshot]

    public init(
        summary: RecapSummary
    ) {
        self.init(
            rangeStart: summary.range.start,
            rangeEnd: summary.range.end,
            asOf: summary.asOf,
            eligibleDays: summary.eligibleDays,
            observedDays: summary.observedDays,
            uniqueImageCount: summary.uniqueImageCount,
            favoriteImageCount: summary.favoriteImageCount,
            coverageState: summary.coverageState,
            observedDates: []
        )
    }

    public init(
        recap: MonthlyRecap
    ) {
        self.init(
            rangeStart: recap.summary.range.start,
            rangeEnd: recap.summary.range.end,
            asOf: recap.summary.asOf,
            eligibleDays: recap.summary.eligibleDays,
            observedDays: recap.summary.observedDays,
            uniqueImageCount: recap.summary.uniqueImageCount,
            favoriteImageCount: recap.summary.favoriteImageCount,
            coverageState: recap.summary.coverageState,
            observedDates: recap.days.map { day in
                DaybreakWidgetObservedDaySnapshot(
                    date: day.date,
                    uniqueImageCount: day.imageCount,
                    favoriteImageCount: day.favoriteImageIDs.count
                )
            }
        )
    }

    public init(
        rangeStart: LocalDate,
        rangeEnd: LocalDate,
        asOf: LocalDate,
        eligibleDays: Int?,
        observedDays: Int,
        uniqueImageCount: Int,
        favoriteImageCount: Int,
        coverageState: CoverageState,
        observedDates: [DaybreakWidgetObservedDaySnapshot] = []
    ) {
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.asOf = asOf
        self.eligibleDays = eligibleDays
        self.observedDays = observedDays
        self.uniqueImageCount = uniqueImageCount
        self.favoriteImageCount = favoriteImageCount
        self.coverageState = coverageState
        self.observedDates = observedDates
    }

    public var isValid: Bool {
        guard let range = LocalDateRange(start: rangeStart, end: rangeEnd),
              range.contains(asOf),
              observedDays >= 0,
              uniqueImageCount >= 0,
              favoriteImageCount >= 0,
              favoriteImageCount <= uniqueImageCount,
              observedDates.count <= range.dayCount,
              observedDates.map(\.date) == observedDates.map(\.date).sorted(),
              Set(observedDates.map(\.date)).count == observedDates.count,
              observedDates.allSatisfy({ range.contains($0.date) && $0.date <= asOf && $0.isValid })
        else {
            return false
        }

        if let eligibleDays {
            guard eligibleDays >= 0,
                  eligibleDays <= range.dayCount,
                  observedDays <= eligibleDays
            else {
                return false
            }
            if eligibleDays == 0 || observedDays == 0 {
                return coverageState == .noObservation
            }
            if observedDays == eligibleDays {
                return coverageState == .complete
            }
            return coverageState == .partial
        }
        return coverageState == .firstObservedDateUnknown
    }

    private enum CodingKeys: String, CodingKey {
        case rangeStart
        case rangeEnd
        case asOf
        case eligibleDays
        case observedDays
        case uniqueImageCount
        case favoriteImageCount
        case coverageState
        case observedDates
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rangeStart: try container.decode(LocalDate.self, forKey: .rangeStart),
            rangeEnd: try container.decode(LocalDate.self, forKey: .rangeEnd),
            asOf: try container.decode(LocalDate.self, forKey: .asOf),
            eligibleDays: try container.decodeIfPresent(Int.self, forKey: .eligibleDays),
            observedDays: try container.decode(Int.self, forKey: .observedDays),
            uniqueImageCount: try container.decode(Int.self, forKey: .uniqueImageCount),
            favoriteImageCount: try container.decode(Int.self, forKey: .favoriteImageCount),
            coverageState: try container.decode(CoverageState.self, forKey: .coverageState),
            observedDates: try container.decodeIfPresent(
                [DaybreakWidgetObservedDaySnapshot].self,
                forKey: .observedDates
            ) ?? []
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rangeStart, forKey: .rangeStart)
        try container.encode(rangeEnd, forKey: .rangeEnd)
        try container.encode(asOf, forKey: .asOf)
        try container.encodeIfPresent(eligibleDays, forKey: .eligibleDays)
        try container.encode(observedDays, forKey: .observedDays)
        try container.encode(uniqueImageCount, forKey: .uniqueImageCount)
        try container.encode(favoriteImageCount, forKey: .favoriteImageCount)
        try container.encode(coverageState, forKey: .coverageState)
        try container.encode(observedDates, forKey: .observedDates)
    }
}

/// One observed month in an annual recap.
public struct DaybreakWidgetAnnualMonthSnapshot: Codable, Hashable, Sendable, Identifiable {
    public let year: Int
    public let month: Int
    public let observedDays: Int
    public let uniqueImageCount: Int
    public let favoriteImageCount: Int

    public var id: String {
        String(format: "%04d-%02d", year, month)
    }

    public init(_ month: RecapMonth) {
        self.init(
            year: month.year,
            month: month.month,
            observedDays: month.observedDays,
            uniqueImageCount: month.uniqueImageCount,
            favoriteImageCount: month.favoriteImageCount
        )
    }

    public init(
        year: Int,
        month: Int,
        observedDays: Int,
        uniqueImageCount: Int,
        favoriteImageCount: Int
    ) {
        self.year = year
        self.month = month
        self.observedDays = observedDays
        self.uniqueImageCount = uniqueImageCount
        self.favoriteImageCount = favoriteImageCount
    }

    public var isValid: Bool {
        (1...12).contains(month)
            && observedDays > 0
            && uniqueImageCount > 0
            && favoriteImageCount >= 0
            && favoriteImageCount <= uniqueImageCount
    }
}

/// Yearly local observation summary and observed-month breakdown.
public struct DaybreakWidgetAnnualRecapSnapshot: Codable, Hashable, Sendable {
    public let rangeStart: LocalDate
    public let rangeEnd: LocalDate
    public let asOf: LocalDate
    public let eligibleDays: Int?
    public let observedDays: Int
    public let uniqueImageCount: Int
    public let favoriteImageCount: Int
    public let coverageState: CoverageState
    /// Months with stored occurrences only; absent months are not zero records.
    public let months: [DaybreakWidgetAnnualMonthSnapshot]

    public init(_ recap: YearlyRecap) {
        self.init(summary: recap.summary, months: recap.months)
    }

    public init(summary: RecapSummary, months: [RecapMonth]) {
        self.init(
            rangeStart: summary.range.start,
            rangeEnd: summary.range.end,
            asOf: summary.asOf,
            eligibleDays: summary.eligibleDays,
            observedDays: summary.observedDays,
            uniqueImageCount: summary.uniqueImageCount,
            favoriteImageCount: summary.favoriteImageCount,
            coverageState: summary.coverageState,
            months: months.map { DaybreakWidgetAnnualMonthSnapshot($0) }
        )
    }

    public init(
        rangeStart: LocalDate,
        rangeEnd: LocalDate,
        asOf: LocalDate,
        eligibleDays: Int?,
        observedDays: Int,
        uniqueImageCount: Int,
        favoriteImageCount: Int,
        coverageState: CoverageState,
        months: [DaybreakWidgetAnnualMonthSnapshot]
    ) {
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.asOf = asOf
        self.eligibleDays = eligibleDays
        self.observedDays = observedDays
        self.uniqueImageCount = uniqueImageCount
        self.favoriteImageCount = favoriteImageCount
        self.coverageState = coverageState
        self.months = months
    }

    public var isValid: Bool {
        guard let range = LocalDateRange(start: rangeStart, end: rangeEnd),
              range.contains(asOf),
              rangeStart.year == rangeEnd.year,
              rangeStart.month == 1,
              rangeStart.day == 1,
              rangeEnd.month == 12,
              rangeEnd.day == 31,
              recapCoverageIsValid(
                range: range,
                asOf: asOf,
                eligibleDays: eligibleDays,
                observedDays: observedDays,
                uniqueImageCount: uniqueImageCount,
                favoriteImageCount: favoriteImageCount,
                coverageState: coverageState
              ),
              months.count <= 12,
              months.map(\.month) == months.map(\.month).sorted(),
              Set(months.map(\.month)).count == months.count,
              months.allSatisfy({ $0.year == rangeStart.year && $0.isValid }),
              months.reduce(0, { $0 + $1.observedDays }) == observedDays
        else {
            return false
        }
        return true
    }
}

private func recapCoverageIsValid(
    range: LocalDateRange,
    asOf: LocalDate,
    eligibleDays: Int?,
    observedDays: Int,
    uniqueImageCount: Int,
    favoriteImageCount: Int,
    coverageState: CoverageState
) -> Bool {
    guard range.contains(asOf),
          observedDays >= 0,
          observedDays <= range.dayCount,
          uniqueImageCount >= 0,
          favoriteImageCount >= 0,
          favoriteImageCount <= uniqueImageCount
    else {
        return false
    }

    if let eligibleDays {
        guard eligibleDays >= 0,
              eligibleDays <= range.dayCount,
              observedDays <= eligibleDays
        else {
            return false
        }
        if eligibleDays == 0 || observedDays == 0 {
            return coverageState == .noObservation
        }
        if observedDays == eligibleDays {
            return coverageState == .complete
        }
        return coverageState == .partial
    }
    return coverageState == .firstObservedDateUnknown
}

/// One prior-year occurrence with occurrence-level identity for repeated images.
public struct DaybreakWidgetOnThisDayImageSnapshot: Codable, Hashable, Sendable, Identifiable {
    public let wallpaperID: WallpaperID
    public let occurrence: WallpaperOccurrence
    public let title: String?
    public let credit: String?
    public let thumbnailFilename: String?

    public var id: OccurrenceKey { occurrence.id }

    public init(
        wallpaperID: WallpaperID,
        occurrence: WallpaperOccurrence,
        title: String?,
        credit: String?,
        thumbnailFilename: String?
    ) {
        self.wallpaperID = wallpaperID
        self.occurrence = occurrence
        self.title = title
        self.credit = credit
        self.thumbnailFilename = thumbnailFilename
    }

    public var isValid: Bool {
        wallpaperID.isValid
            && occurrence.isValid
            && occurrence.wallpaperID == wallpaperID
            && (title?.utf8.count ?? 0) <= 2_048
            && (credit?.utf8.count ?? 0) <= 2_048
            && (thumbnailFilename.map(DaybreakWidgetImageSnapshot.isSafeThumbnailFilename) ?? true)
    }
}

/// Exact market-local date plus a bounded sample of prior-year images.
public struct DaybreakWidgetOnThisDaySnapshot: Codable, Hashable, Sendable {
    public let asOf: LocalDate
    public let market: Market
    public let firstObservedDate: LocalDate?
    public let eligibleYearCount: Int?
    /// All distinct prior years with a matching local occurrence, including
    /// archive years before the observation boundary.
    public let observedYearCount: Int
    /// Matching years inside the local observation window; nil when unknown.
    public let eligibleObservedYearCount: Int?
    /// Matching archive years before the local observation boundary; nil when
    /// the boundary is unknown or unusable.
    public let preObservationArchiveYearCount: Int?
    public let images: [DaybreakWidgetOnThisDayImageSnapshot]

    public init(
        asOf: LocalDate,
        market: Market,
        firstObservedDate: LocalDate?,
        eligibleYearCount: Int?,
        observedYearCount: Int,
        images: [DaybreakWidgetOnThisDayImageSnapshot],
        eligibleObservedYearCount: Int? = nil,
        preObservationArchiveYearCount: Int? = nil
    ) {
        self.asOf = asOf
        self.market = market
        self.firstObservedDate = firstObservedDate
        self.eligibleYearCount = eligibleYearCount
        self.observedYearCount = observedYearCount
        self.eligibleObservedYearCount = eligibleObservedYearCount
        self.preObservationArchiveYearCount = preObservationArchiveYearCount
        self.images = images
    }

    public var isValid: Bool {
        guard market.isValid,
              images.count <= DaybreakWidgetSnapshotStore.maximumOnThisDayImages,
              Set(images.map(\.id)).count == images.count,
              images.allSatisfy({
                  $0.isValid
                      && $0.occurrence.market == market
                      && $0.occurrence.localDate.year < asOf.year
                      && $0.occurrence.localDate.month == asOf.month
                      && $0.occurrence.localDate.day == asOf.day
              }),
              onThisDayCoverageIsValid(
                  firstObservedDate: firstObservedDate,
                  asOf: asOf,
                  eligibleYearCount: eligibleYearCount,
                  observedYearCount: observedYearCount,
                  eligibleObservedYearCount: eligibleObservedYearCount,
                  preObservationArchiveYearCount: preObservationArchiveYearCount,
                  visibleOccurrences: images.map(\.occurrence)
              )
        else {
            return false
        }
        return true
    }
}

/// One widget-renderable image. Source occurrence identity stays separate from
/// content identity so the same wallpaper may appear on several dates/markets.
public struct DaybreakWidgetImageSnapshot: Codable, Hashable, Sendable, Identifiable {
    public let wallpaperID: WallpaperID
    public let occurrence: WallpaperOccurrence?
    public let title: String?
    public let credit: String?
    public let quickFact: String?
    public let thumbnailFilename: String?

    public var id: WallpaperID { wallpaperID }

    public init(
        wallpaperID: WallpaperID,
        occurrence: WallpaperOccurrence?,
        title: String?,
        credit: String? = nil,
        thumbnailFilename: String?,
        quickFact: String? = nil
    ) {
        self.wallpaperID = wallpaperID
        self.occurrence = occurrence
        self.title = title
        self.credit = credit
        self.quickFact = quickFact
        self.thumbnailFilename = thumbnailFilename
    }

    public var isValid: Bool {
        wallpaperID.isValid
            && (occurrence.map { $0.isValid && $0.wallpaperID == wallpaperID } ?? true)
            && (title?.utf8.count ?? 0) <= 2_048
            && (credit?.utf8.count ?? 0) <= 2_048
            && (quickFact?.utf8.count ?? 0) <= DaybreakWidgetSnapshotStore.maximumQuickFactBytes
            && (thumbnailFilename.map(Self.isSafeThumbnailFilename) ?? true)
    }

    static func isSafeThumbnailFilename(_ filename: String) -> Bool {
        guard filename.hasPrefix("thumbnail-"), filename.hasSuffix(".asset") else {
            return false
        }
        let identifier = filename.dropFirst("thumbnail-".count).dropLast(".asset".count)
        return UUID(uuidString: String(identifier)) != nil
    }
}

/// Read-only aggregate consumed by all five WidgetKit configurations.
public struct DaybreakWidgetSnapshot: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 6

    public let schemaVersion: Int
    public let today: DaybreakWidgetImageSnapshot?
    /// Most recently observed favorites, capped for WidgetKit's small cache.
    public let favorites: [DaybreakWidgetImageSnapshot]
    /// Count across the full local favorite set, including undated favorites.
    public let totalFavoriteCount: Int
    public let recap: DaybreakWidgetRecapSnapshot?
    /// Real source occurrences from the recap month, with optional cached photos.
    public let monthlyImages: [DaybreakWidgetImageSnapshot]
    /// Distinct, locally cached source occurrences sampled across the recap year.
    public let annualImages: [DaybreakWidgetImageSnapshot]
    public let annualRecap: DaybreakWidgetAnnualRecapSnapshot?
    public let onThisDay: DaybreakWidgetOnThisDaySnapshot?
    public let interfaceLanguageIdentifier: String?

    public var allImageSnapshots: [DaybreakWidgetImageSnapshot] {
        (today.map { [$0] } ?? [])
            + favorites
            + (onThisDay?.images.map {
                DaybreakWidgetImageSnapshot(
                    wallpaperID: $0.wallpaperID,
                    occurrence: $0.occurrence,
                    title: $0.title,
                    credit: $0.credit,
                    thumbnailFilename: $0.thumbnailFilename
                )
            } ?? [])
            + monthlyImages
            + annualImages
    }

    public init(
        today: DaybreakWidgetImageSnapshot?,
        favorites: [DaybreakWidgetImageSnapshot],
        totalFavoriteCount: Int,
        recap: DaybreakWidgetRecapSnapshot?,
        interfaceLanguageIdentifier: String?,
        annualRecap: DaybreakWidgetAnnualRecapSnapshot? = nil,
        annualImages: [DaybreakWidgetImageSnapshot] = [],
        onThisDay: DaybreakWidgetOnThisDaySnapshot? = nil,
        monthlyImages: [DaybreakWidgetImageSnapshot] = []
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.today = today
        self.favorites = favorites
        self.totalFavoriteCount = totalFavoriteCount
        self.recap = recap
        self.monthlyImages = monthlyImages
        self.annualRecap = annualRecap
        self.annualImages = annualImages
        self.onThisDay = onThisDay
        self.interfaceLanguageIdentifier = interfaceLanguageIdentifier
    }

    /// Rejects unknown versions, invalid identities, oversized text and any
    /// thumbnail path that could escape the widget cache directory.
    public var isValid: Bool {
        schemaVersion == Self.currentSchemaVersion
            && (today.map { $0.isValid && $0.occurrence != nil } ?? true)
            && favorites.count <= DaybreakWidgetSnapshotStore.maximumFavoriteImages
            && favorites.allSatisfy(\.isValid)
            && Set(favorites.map(\.wallpaperID)).count == favorites.count
            && totalFavoriteCount >= favorites.count
            && totalFavoriteCount >= 0
            && (recap?.isValid ?? true)
            && monthlyImages.count <= DaybreakWidgetSnapshotStore.maximumMonthlyRecapImages
            && Set(monthlyImages.map(\.wallpaperID)).count == monthlyImages.count
            && monthlyImages.allSatisfy(\.isValid)
            && monthlyImages.allSatisfy { image in
                guard let occurrence = image.occurrence,
                      let recap = self.recap,
                      let range = LocalDateRange(start: recap.rangeStart, end: recap.rangeEnd)
                else {
                    return false
                }
                return range.contains(occurrence.localDate) && occurrence.localDate <= recap.asOf
            }
            && annualImages.count <= DaybreakWidgetSnapshotStore.maximumAnnualRecapImages
            && Set(annualImages.map(\.wallpaperID)).count == annualImages.count
            && annualImages.allSatisfy(\.isValid)
            && annualImages.allSatisfy { image in
                guard let occurrence = image.occurrence,
                      let recap = self.annualRecap,
                      let range = LocalDateRange(start: recap.rangeStart, end: recap.rangeEnd)
                else {
                    return false
                }
                return range.contains(occurrence.localDate)
                    && occurrence.localDate <= recap.asOf
                    && recap.months.contains {
                        $0.year == occurrence.localDate.year && $0.month == occurrence.localDate.month
                    }
            }
            && (annualRecap?.isValid ?? true)
            && (onThisDay?.isValid ?? true)
            && (interfaceLanguageIdentifier.map(Self.isSupportedLanguage) ?? true)
    }

    static func isSupportedLanguage(_ identifier: String) -> Bool {
        ["zh-Hans", "en", "ja"].contains(identifier)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case today
        case favorites
        case totalFavoriteCount
        case recap
        case monthlyImages
        case annualImages
        case annualRecap
        case onThisDay
        case interfaceLanguageIdentifier
        // Version 1 stored only these Today fields at the top level.
        case occurrence
        case title
        case thumbnailFilename
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        switch version {
        case 1:
            let occurrence = try container.decode(WallpaperOccurrence.self, forKey: .occurrence)
            self.init(
                today: DaybreakWidgetImageSnapshot(
                    wallpaperID: occurrence.wallpaperID,
                    occurrence: occurrence,
                    title: try container.decodeIfPresent(String.self, forKey: .title),
                    thumbnailFilename: try container.decodeIfPresent(String.self, forKey: .thumbnailFilename)
                ),
                favorites: [],
                totalFavoriteCount: 0,
                recap: nil,
                interfaceLanguageIdentifier: nil
            )
        case 2, 3, 4, 5, Self.currentSchemaVersion:
            self.init(
                today: try container.decodeIfPresent(DaybreakWidgetImageSnapshot.self, forKey: .today),
                favorites: try container.decode([DaybreakWidgetImageSnapshot].self, forKey: .favorites),
                totalFavoriteCount: try container.decode(Int.self, forKey: .totalFavoriteCount),
                recap: try container.decodeIfPresent(DaybreakWidgetRecapSnapshot.self, forKey: .recap),
                interfaceLanguageIdentifier: try container.decodeIfPresent(
                    String.self,
                    forKey: .interfaceLanguageIdentifier
                ),
                annualRecap: try container.decodeIfPresent(
                    DaybreakWidgetAnnualRecapSnapshot.self,
                    forKey: .annualRecap
                ),
                annualImages: try container.decodeIfPresent(
                    [DaybreakWidgetImageSnapshot].self,
                    forKey: .annualImages
                ) ?? [],
                onThisDay: try container.decodeIfPresent(
                    DaybreakWidgetOnThisDaySnapshot.self,
                    forKey: .onThisDay
                ),
                monthlyImages: try container.decodeIfPresent(
                    [DaybreakWidgetImageSnapshot].self,
                    forKey: .monthlyImages
                ) ?? []
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Unsupported Daybreak widget snapshot schema version"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encodeIfPresent(today, forKey: .today)
        try container.encode(favorites, forKey: .favorites)
        try container.encode(totalFavoriteCount, forKey: .totalFavoriteCount)
        try container.encodeIfPresent(recap, forKey: .recap)
        try container.encode(monthlyImages, forKey: .monthlyImages)
        try container.encode(annualImages, forKey: .annualImages)
        try container.encodeIfPresent(annualRecap, forKey: .annualRecap)
        try container.encodeIfPresent(onThisDay, forKey: .onThisDay)
        try container.encodeIfPresent(interfaceLanguageIdentifier, forKey: .interfaceLanguageIdentifier)
    }
}

