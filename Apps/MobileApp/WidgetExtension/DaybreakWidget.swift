import DaybreakCore
import Foundation
import SwiftUI
import WidgetKit

private enum DaybreakWidgetKind: Sendable {
    case today
    case favorites
    case recap
    case annualRecap
    case onThisDay
}

struct DaybreakWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: DaybreakWidgetSnapshot?
    let thumbnailDataByID: [WallpaperID: Data]
    let hasSharedContainer: Bool

    var locale: Locale {
        guard let identifier = snapshot?.interfaceLanguageIdentifier else {
            return .autoupdatingCurrent
        }
        return Locale(identifier: identifier)
    }
}

private struct DaybreakWidgetProvider: TimelineProvider {
    /// Resolve per entry so a transient container failure does not persist for
    /// the lifetime of a WidgetKit provider instance.
    private static func resolveStore() -> DaybreakWidgetSnapshotStore? {
        DaybreakWidgetAppGroupIdentifier.resolve()
            .flatMap { DaybreakWidgetSnapshotStore(appGroupIdentifier: $0) }
    }

    let kind: DaybreakWidgetKind

    func placeholder(in context: Context) -> DaybreakWidgetEntry {
        // Widget Gallery placeholders never fabricate wallpaper, date, title or
        // recap data. A real snapshot appears only after the host publishes it.
        DaybreakWidgetEntry(
            date: Date(),
            snapshot: nil,
            thumbnailDataByID: [:],
            hasSharedContainer: true
        )
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (DaybreakWidgetEntry) -> Void
    ) {
        completion(context.isPreview ? placeholder(in: context) : makeEntry(family: context.family))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<DaybreakWidgetEntry>) -> Void
    ) {
        let entry = makeEntry(family: context.family)
        // The host refreshes this cache when local repository data changes;
        // WidgetKit controls whether and when this request is honored.
        completion(Timeline(
            entries: [entry],
            policy: .after(Date().addingTimeInterval(6 * 60 * 60))
        ))
    }

    private func makeEntry(family: WidgetFamily) -> DaybreakWidgetEntry {
        let now = Date()
        guard let store = Self.resolveStore() else {
            return DaybreakWidgetEntry(
                date: now,
                snapshot: nil,
                thumbnailDataByID: [:],
                hasSharedContainer: false
            )
        }

        let snapshot = store.read()
        let visibleImages: [DaybreakWidgetImageSnapshot]
        switch kind {
        case .today:
            visibleImages = snapshot?.today.map { [$0] } ?? []
        case .favorites:
            visibleImages = Array(
                (snapshot?.favorites ?? []).prefix(family.maximumFavoriteImages)
            )
        case .recap:
            visibleImages = family.isMaximumRecapFamily
                ? Array((snapshot?.monthlyImages ?? []).prefix(family.maximumMonthlyRecapImages))
                : []
        case .annualRecap:
            visibleImages = family.isMaximumRecapFamily
                ? Array(
                    (snapshot?.annualImages ?? []).prefix(
                        DaybreakWidgetSnapshotStore.maximumAnnualRecapImages
                    )
                )
                : []
        case .onThisDay:
            visibleImages = (snapshot?.onThisDay?.images ?? [])
                .prefix(family.maximumOnThisDayImages)
                .map { image in
                    DaybreakWidgetImageSnapshot(
                        wallpaperID: image.wallpaperID,
                        occurrence: image.occurrence,
                        title: image.title,
                        credit: image.credit,
                        thumbnailFilename: image.thumbnailFilename
                    )
                }
        }
        var thumbnailDataByID: [WallpaperID: Data] = [:]
        for image in visibleImages where thumbnailDataByID[image.wallpaperID] == nil {
            if let data = store.readThumbnailData(for: image) {
                thumbnailDataByID[image.wallpaperID] = data
            }
        }
        return DaybreakWidgetEntry(
            date: now,
            snapshot: snapshot,
            thumbnailDataByID: thumbnailDataByID,
            hasSharedContainer: true
        )
    }
}

extension View {
     @ViewBuilder
     func widgetPhotoLink(_ destination: URL, enabled: Bool = true) -> some View {
         if enabled {
             Link(destination: destination) { self }
                 .buttonStyle(.plain)
         } else {
             self
         }
     }
 }

extension WidgetFamily {
    private var isExtraLargePortrait: Bool {
#if os(iOS)
        if #available(iOS 27.0, *) {
            return self == .systemExtraLargePortrait
        }
#endif
        return false
    }

    var maximumFavoriteImages: Int {
        if isExtraLargePortrait {
            return 6
        }
        switch self {
        case .systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner: return 1
        case .systemMedium: return 2
        case .systemLarge: return 4
        case .systemExtraLarge: return 6
        default: return 1
        }
    }

    var favoriteColumns: Int {
        if isExtraLargePortrait {
            return 2
        }
        switch self {
        case .systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner: return 1
        case .systemMedium, .systemLarge: return 2
        case .systemExtraLarge: return 3
        default: return 1
        }
    }

    var maximumOnThisDayImages: Int {
        if isExtraLargePortrait {
            return DaybreakWidgetSnapshotStore.maximumOnThisDayImages
        }
        switch self {
        case .systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner: return 1
        case .systemMedium: return 2
        case .systemLarge: return 4
        case .systemExtraLarge: return DaybreakWidgetSnapshotStore.maximumOnThisDayImages
        default: return 1
        }
    }

    var isMaximumRecapFamily: Bool {
        if isExtraLargePortrait {
            return true
        }
        return self == .systemExtraLarge
    }

    var maximumMonthlyRecapImages: Int {
        isMaximumRecapFamily ? DaybreakWidgetSnapshotStore.maximumMonthlyRecapImages : 0
    }

    var recapMonthColumns: Int {
        if isExtraLargePortrait {
            return 6
        }
        switch self {
        case .systemMedium, .systemLarge, .systemExtraLarge: return 6
        default: return 4
        }
    }

    var hasLargeCanvas: Bool {
        if isExtraLargePortrait {
            return true
        }
        return self == .systemLarge || self == .systemExtraLarge
    }
}

private struct DaybreakTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: DaybreakWidgetSnapshotStore.todayWidgetKind,
            provider: DaybreakWidgetProvider(kind: .today)
        ) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's wallpaper")
        .description("See a cached wallpaper with its source market and date.")
        .supportedFamilies(DaybreakWidgetFamilies.supported)
        .contentMarginsDisabled()
    }
}

private struct DaybreakFavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: DaybreakWidgetSnapshotStore.favoritesWidgetKind,
            provider: DaybreakWidgetProvider(kind: .favorites)
        ) { entry in
            FavoritesWidgetView(entry: entry)
        }
        .configurationDisplayName("Favorites")
        .description("See wallpapers you saved on this device.")
        .supportedFamilies(DaybreakWidgetFamilies.supported)
        .contentMarginsDisabled()
    }
}

private struct DaybreakRecapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: DaybreakWidgetSnapshotStore.recapWidgetKind,
            provider: DaybreakWidgetProvider(kind: .recap)
        ) { entry in
            RecapWidgetView(entry: entry)
        }
        .configurationDisplayName("Monthly recap")
        .description("Review this month's locally observed wallpaper records and coverage.")
        .supportedFamilies(DaybreakWidgetFamilies.supported)
        .contentMarginsDisabled()
    }
}

private struct DaybreakAnnualRecapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: DaybreakWidgetSnapshotStore.annualRecapWidgetKind,
            provider: DaybreakWidgetProvider(kind: .annualRecap)
        ) { entry in
            AnnualRecapWidgetView(entry: entry)
        }
        .configurationDisplayName("Annual recap")
        .description("Review this year's locally observed wallpaper records and coverage.")
        .supportedFamilies(DaybreakWidgetFamilies.supported)
        .contentMarginsDisabled()
    }
}

private struct DaybreakOnThisDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: DaybreakWidgetSnapshotStore.onThisDayWidgetKind,
            provider: DaybreakWidgetProvider(kind: .onThisDay)
        ) { entry in
            OnThisDayWidgetView(entry: entry)
        }
        .configurationDisplayName("On This Day")
        .description("See wallpapers recorded on the same date in earlier years.")
        .supportedFamilies(DaybreakWidgetFamilies.supported)
        .contentMarginsDisabled()
    }
}

private enum DaybreakWidgetFamilies {
    static var supported: [WidgetFamily] {
#if os(iOS)
        if #available(iOS 27.0, *) {
            return [
                .systemSmall,
                .systemMedium,
                .systemLarge,
                .systemExtraLarge,
                .systemExtraLargePortrait
            ]
        }
#endif
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
    }
}

@main
struct DaybreakWidgetBundle: WidgetBundle {
    var body: some Widget {
        DaybreakTodayWidget()
        DaybreakFavoritesWidget()
        DaybreakRecapWidget()
        DaybreakAnnualRecapWidget()
        DaybreakOnThisDayWidget()
    }
}
