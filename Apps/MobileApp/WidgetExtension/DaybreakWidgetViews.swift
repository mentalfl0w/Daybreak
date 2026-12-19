import DaybreakCore
import Foundation
import SwiftUI
import WidgetKit
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

struct WidgetEditorialPhotoTile: View {
    let data: Data?
    let title: String?
    let occurrence: WallpaperOccurrence
    let locale: Locale
    let symbol: String
    let isHero: Bool

    private var occurrenceText: String {
        DaybreakWidgetPresentation.occurrence(
            occurrence,
            locale: locale,
            dateStyle: isHero ? .medium : .short
        )
    }

    private var accessibilityText: String {
        let displayTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleText = displayTitle.flatMap { $0.isEmpty ? nil : $0 }
            ?? String(localized: "Untitled wallpaper", locale: locale)
        return "\(titleText), \(DaybreakWidgetPresentation.occurrence(occurrence, locale: locale, dateStyle: .full))"
    }

    var body: some View {
        Group {
            if let data {
                WidgetImageTile(data: data, symbol: symbol, cornerRadius: isHero ? 18 : 12) {
                    if isHero {
                        caption
                    }
                }
            } else {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: isHero ? 18 : 12, style: .continuous)
                        .fill(WidgetTheme.background)
                    Image(systemName: symbol)
                        .font(isHero ? .largeTitle : .title3)
                        .foregroundStyle(WidgetTheme.accent.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if isHero {
                        caption
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: isHero ? 18 : 12, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var caption: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                widgetTitle(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(occurrenceText)
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.84))
                    .lineLimit(2)
            }
            .foregroundStyle(WidgetTheme.text)
            .padding(8)
        }
    }
}

struct MonthlyObservationGrid: View {
    let recap: DaybreakWidgetRecapSnapshot
    let locale: Locale

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = locale
        return value
    }

    private var firstWeekdayOffset: Int {
        var value = calendar
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let firstDay = value.date(from: DateComponents(
            year: recap.rangeStart.year,
            month: recap.rangeStart.month,
            day: 1,
            hour: 12
        )) else {
            return 0
        }
        return (value.component(.weekday, from: firstDay) - value.firstWeekday + 7) % 7
    }

    private var observedDays: Set<Int> {
        Set(recap.observedDates.map(\.date.day))
    }

    var body: some View {
        GeometryReader { geometry in
            let weekCount = max(1, (firstWeekdayOffset + recap.asOf.day + 6) / 7)
            let cellSize = DaybreakWidgetPresentation.monthlyGridCellSize(
                in: geometry.size,
                visibleWeekCount: weekCount
            )
            VStack(alignment: .leading, spacing: 5) {
                Text("Observed dates")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WidgetTheme.text.opacity(0.84))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                let weekdaySymbols = calendar.veryShortStandaloneWeekdaySymbols
                HStack(spacing: 1) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(weekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(WidgetTheme.text.opacity(0.62))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                    }
                }

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7),
                    spacing: 1
                ) {
                    ForEach(0..<firstWeekdayOffset, id: \.self) { _ in
                        Color.clear
                            .frame(width: cellSize, height: cellSize)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                    }
                    ForEach(1...recap.asOf.day, id: \.self) { day in
                        let isObserved = observedDays.contains(day)
                        let dayDate = LocalDate(
                            year: recap.rangeStart.year,
                            month: recap.rangeStart.month,
                            day: day
                        )
                        Text(day, format: .number)
                            .font(.caption2.weight(isObserved ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.text.opacity(isObserved ? 1 : 0.58))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: cellSize, height: cellSize)
                            .background(
                                isObserved ? WidgetTheme.accent.opacity(0.3) : .clear
                            )
                            .clipShape(Circle())
                            .frame(maxWidth: .infinity)
                            .accessibilityElement()
                            .accessibilityLabel(
                                dayDate.map {
                                    Text(verbatim: DaybreakWidgetPresentation.date(
                                        $0,
                                        locale: locale,
                                        dateStyle: .full
                                    ))
                                } ?? Text(day, format: .number)
                            )
                            .accessibilityValue(isObserved ? Text("Observed") : Text("Not observed"))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Monthly observations")
    }
}

struct AnnualRecapPhotoMosaic: View {
    let images: [DaybreakWidgetImageSnapshot]
    let thumbnailDataByID: [WallpaperID: Data]
    let locale: Locale
    let isLandscape: Bool

    var body: some View {
        GeometryReader { geometry in
            let photos = Array(images.prefix(DaybreakWidgetSnapshotStore.maximumAnnualRecapImages))
            if let hero = photos.first, let occurrence = hero.occurrence {
                if isLandscape {
                    HStack(spacing: 6) {
                        WidgetEditorialPhotoTile(
                            data: thumbnailDataByID[hero.wallpaperID],
                            title: hero.title,
                            occurrence: occurrence,
                            locale: locale,
                            symbol: "photo",
                            isHero: true
                        )
                        .frame(
                            width: photos.count > 1 ? geometry.size.width * 0.56 : geometry.size.width,
                            height: geometry.size.height
                        )
                        .widgetPhotoLink(WidgetPhotoTarget.photo(
                            occurrence: occurrence,
                            wallpaperID: hero.wallpaperID,
                            origin: .year,
                            fallback: DaybreakWidgetLink.year(occurrence.localDate.year)
                        ))

                        if photos.count > 1 {
                            LazyVGrid(
                                columns: [GridItem(.flexible())],
                                spacing: 5
                            ) {
                                ForEach(Array(photos.dropFirst()), id: \.wallpaperID) { image in
                                    if let occurrence = image.occurrence {
                                        WidgetEditorialPhotoTile(
                                            data: thumbnailDataByID[image.wallpaperID],
                                            title: image.title,
                                            occurrence: occurrence,
                                            locale: locale,
                                            symbol: "photo",
                                            isHero: false
                                        )
                                        .aspectRatio(2.7, contentMode: .fit)
                                        .widgetPhotoLink(WidgetPhotoTarget.photo(
                                            occurrence: occurrence,
                                            wallpaperID: image.wallpaperID,
                                            origin: .year,
                                            fallback: DaybreakWidgetLink.year(occurrence.localDate.year)
                                        ))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        WidgetEditorialPhotoTile(
                            data: thumbnailDataByID[hero.wallpaperID],
                            title: hero.title,
                            occurrence: occurrence,
                            locale: locale,
                            symbol: "photo",
                            isHero: true
                        )
                        .frame(height: geometry.size.height * 0.4)
                        .widgetPhotoLink(WidgetPhotoTarget.photo(
                            occurrence: occurrence,
                            wallpaperID: hero.wallpaperID,
                            origin: .year,
                            fallback: DaybreakWidgetLink.year(occurrence.localDate.year)
                        ))

                        if photos.count > 1 {
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible()), count: 2),
                                spacing: 5
                            ) {
                                ForEach(Array(photos.dropFirst()), id: \.wallpaperID) { image in
                                    if let occurrence = image.occurrence {
                                        WidgetEditorialPhotoTile(
                                            data: thumbnailDataByID[image.wallpaperID],
                                            title: image.title,
                                            occurrence: occurrence,
                                            locale: locale,
                                            symbol: "photo",
                                            isHero: false
                                        )
                                        .aspectRatio(2.45, contentMode: .fit)
                                        .widgetPhotoLink(WidgetPhotoTarget.photo(
                                            occurrence: occurrence,
                                            wallpaperID: image.wallpaperID,
                                            origin: .year,
                                            fallback: DaybreakWidgetLink.year(occurrence.localDate.year)
                                        ))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct AnnualMonthGrid: View {
    let recap: DaybreakWidgetAnnualRecapSnapshot
    let locale: Locale
    let columns: Int

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = locale
        return value
    }

    private var monthByNumber: [Int: DaybreakWidgetAnnualMonthSnapshot] {
        Dictionary(uniqueKeysWithValues: recap.months.map { ($0.month, $0) })
    }

    var body: some View {
        GeometryReader { geometry in
            let cellHeight = DaybreakWidgetPresentation.annualMonthCellHeight(
                in: geometry.size,
                columnCount: columns
            )
            VStack(alignment: .leading, spacing: 5) {
                Text("Monthly observations")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WidgetTheme.text.opacity(0.84))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns),
                    spacing: 4
                ) {
                    ForEach(1...12, id: \.self) { month in
                        let summary = monthByNumber[month]
                        VStack(spacing: 1) {
                            Text(calendar.shortMonthSymbols[month - 1])
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                            if let summary {
                                Text(verbatim: DaybreakWidgetPresentation.number(
                                    summary.observedDays,
                                    locale: locale
                                ))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.45)
                            } else {
                                Text(verbatim: "—")
                                    .font(.caption)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)
                            }
                        }
                        .foregroundStyle(WidgetTheme.text.opacity(summary == nil ? 0.6 : 1))
                        .frame(maxWidth: .infinity, minHeight: cellHeight)
                        .background(Color.white.opacity(summary == nil ? 0.04 : 0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .accessibilityElement(children: .contain)
    }
}

func widgetTitle(_ title: String?) -> Text {
    guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return Text("Untitled wallpaper")
    }
    return Text(title)
}

struct WidgetImageTile<Content: View>: View {
    let data: Data?
    let symbol: String
    let cornerRadius: CGFloat
    let content: Content

    init(
        data: Data?,
        symbol: String,
        cornerRadius: CGFloat = 12,
        @ViewBuilder content: () -> Content
    ) {
        self.data = data
        self.symbol = symbol
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                imageBackground(data, symbol: symbol, size: geometry.size)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.86)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                content
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

struct WidgetAdaptiveTextStyle: ShapeStyle {
    private let opacity: Double

    init(opacity: Double = 1) {
        self.opacity = opacity
    }

    func opacity(_ value: Double) -> WidgetAdaptiveTextStyle {
        WidgetAdaptiveTextStyle(opacity: opacity * value)
    }

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        if environment.widgetRenderingMode == .fullColor {
            return Color.white.opacity(opacity)
        }
        return Color.primary
    }
}

enum WidgetTheme {
    static let accent = Color(red: 0.92, green: 0.76, blue: 0.53)
    static let text = WidgetAdaptiveTextStyle()

    static let background = LinearGradient(
        colors: [
            Color(red: 0.10, green: 0.12, blue: 0.13),
            Color(red: 0.23, green: 0.18, blue: 0.12)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

private struct EmptyWidgetState: View {
    let entry: DaybreakWidgetEntry
    let noSnapshot: LocalizedStringKey
    let noContent: LocalizedStringKey
    let symbol: String

    private var message: LocalizedStringKey {
        guard entry.hasSharedContainer else { return "Shared widget storage is unavailable" }
        return entry.snapshot == nil ? noSnapshot : noContent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                message,
                systemImage: entry.hasSharedContainer
                    ? (entry.snapshot == nil ? "arrow.clockwise" : symbol)
                    : "square.stack.3d.up.slash"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(WidgetTheme.text)
            .multilineTextAlignment(.leading)
            .lineLimit(4)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)

            if !entry.hasSharedContainer {
                Text("Enable shared storage for Daybreak and its widget")
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.82))
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
func emptyState(
    entry: DaybreakWidgetEntry,
    noSnapshot: LocalizedStringKey,
    noContent: LocalizedStringKey,
    symbol: String
) -> some View {
    EmptyWidgetState(
        entry: entry,
        noSnapshot: noSnapshot,
        noContent: noContent,
        symbol: symbol
    )
}

private func widgetPlatformImage(_ data: Data) -> Image? {
#if canImport(AppKit)
    guard let image = NSImage(data: data) else { return nil }
    return Image(nsImage: image)
#elseif canImport(UIKit)
    guard let image = UIImage(data: data) else { return nil }
    return Image(uiImage: image)
#else
    return nil
#endif
}

@ViewBuilder
private func accentCompatibleImage(_ image: Image) -> some View {
    if #available(macOS 15.0, iOS 18.0, *) {
        image
            .resizable()
            .widgetAccentedRenderingMode(.desaturated)
    } else {
        image.resizable()
    }
}

@ViewBuilder
func imageBackground(_ data: Data?, symbol: String, size: CGSize) -> some View {
    if let data, let image = widgetPlatformImage(data) {
        accentCompatibleImage(image)
            .scaledToFill()
            .frame(width: size.width, height: size.height, alignment: .center)
            .clipped()
    } else {
        ZStack(alignment: .topTrailing) {
            WidgetTheme.background
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .foregroundStyle(WidgetTheme.text.opacity(0.16))
                .frame(width: min(size.width * 0.45, 132), height: min(size.height * 0.5, 96))
                .padding(14)
        }
        .frame(width: size.width, height: size.height)
    }
}

