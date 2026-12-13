import DaybreakCore
import Foundation
import SwiftUI
import WidgetKit

struct TodayWidgetView: View {
    let entry: DaybreakWidgetEntry
    init(entry: DaybreakWidgetEntry) {
        self.entry = entry
    }
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.recapLayout(
                widgetSize: geometry.size,
                hasLargeCanvas: family.hasLargeCanvas,
                isSmallFamily: family == .systemSmall
            )
            ZStack(alignment: .bottomLeading) {
                imageBackground(
                    entry.snapshot?.today.flatMap { entry.thumbnailDataByID[$0.wallpaperID] },
                    symbol: "sun.horizon.fill",
                    size: geometry.size
                )
                LinearGradient(
                    colors: [.clear, .black.opacity(0.84)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                if let image = entry.snapshot?.today {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Today's wallpaper")
                            .font(layout.isCompact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                            .foregroundStyle(WidgetTheme.text.opacity(0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        widgetTitle(image.title)
                            .font(layout.isCompact ? .headline.weight(.semibold) : .title2.weight(.semibold))
                            .lineLimit(layout.isCompact ? 2 : 3)
                            .minimumScaleFactor(0.6)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(WidgetTheme.text)
                        if let occurrence = image.occurrence {
                            Text(DaybreakWidgetPresentation.occurrence(
                                occurrence,
                                locale: entry.locale,
                                dateStyle: layout.isCompact ? .short : .medium
                            ))
                            .font(.caption2)
                            .lineLimit(layout.isCompact ? 2 : 1)
                            .minimumScaleFactor(0.65)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(WidgetTheme.text.opacity(0.9))
                        } else {
                            Text("No date recorded")
                                .font(.caption2)
                                .lineLimit(2)
                                .minimumScaleFactor(0.65)
                                .foregroundStyle(WidgetTheme.text.opacity(0.9))
                        }
                        if family.hasLargeCanvas {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Quick fact")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WidgetTheme.text.opacity(0.88))
                                if let quickFact = image.quickFact,
                                   !quickFact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(quickFact)
                                        .font(.caption)
                                        .lineLimit(4)
                                        .minimumScaleFactor(0.75)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .foregroundStyle(WidgetTheme.text)
                                } else {
                                    Text("No source quick fact available")
                                        .font(.caption)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.75)
                                        .foregroundStyle(WidgetTheme.text.opacity(0.86))
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.black.opacity(0.38),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .accessibilityElement(children: .combine)
                        }
                        if family != .systemSmall,
                           let credit = image.credit,
                           !credit.isEmpty {
                            Text(credit)
                                .font(.caption2)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(WidgetTheme.text.opacity(0.78))
                        }
                    }
                    .padding(layout.contentInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    emptyState(
                        entry: entry,
                        noSnapshot: "Open Daybreak to refresh local widget data",
                        noContent: "No cached wallpaper is available yet",
                        symbol: "sun.horizon"
                    )
                    .padding(layout.contentInset)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .containerBackground(.clear, for: .widget)
        .widgetURL(DaybreakWidgetLink.today)
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .combine)
    }
}

struct FavoritesWidgetView: View {
    let entry: DaybreakWidgetEntry
    init(entry: DaybreakWidgetEntry) {
        self.entry = entry
    }
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.recapLayout(
                widgetSize: geometry.size,
                hasLargeCanvas: family.hasLargeCanvas,
                isSmallFamily: family == .systemSmall
            )
            ZStack {
                if let snapshot = entry.snapshot {
                    if snapshot.totalFavoriteCount == 0 {
                        emptyState(
                            entry: entry,
                            noSnapshot: "Open Daybreak to refresh local widget data",
                            noContent: "No favorites yet",
                            symbol: "star"
                        )
                        .padding(layout.contentInset)
                    } else if snapshot.favorites.isEmpty {
                        emptyState(
                            entry: entry,
                            noSnapshot: "Open Daybreak to refresh local widget data",
                            noContent: "Open Daybreak to refresh local widget data",
                            symbol: "star"
                        )
                        .padding(layout.contentInset)
                    } else {
                        favoritesAlbum(snapshot: snapshot, size: geometry.size)
                    }
                } else {
                    emptyState(
                        entry: entry,
                        noSnapshot: "Open Daybreak to refresh local widget data",
                        noContent: "No favorites yet",
                        symbol: "star"
                    )
                    .padding(layout.contentInset)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .containerBackground(for: .widget) {
            WidgetTheme.background
        }
        .widgetURL(DaybreakWidgetLink.favorites)
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .contain)
    }

    private func favoritesAlbum(
        snapshot: DaybreakWidgetSnapshot,
        size: CGSize
    ) -> some View {
        let layout = DaybreakWidgetPresentation.recapLayout(
            widgetSize: size,
            hasLargeCanvas: family.hasLargeCanvas,
            isSmallFamily: family == .systemSmall
        )
        let images = Array(snapshot.favorites.prefix(family.maximumFavoriteImages))
        let contentSize = CGSize(
            width: max(1, size.width - layout.contentInset * 2),
            height: max(1, size.height - layout.contentInset * 2)
        )
        let isWide = contentSize.width > contentSize.height * 1.5
        let albumHeight = max(1, contentSize.height - (layout.isCompact ? 26 : 32))

        return VStack(alignment: .leading, spacing: layout.isCompact ? 6 : 8) {
            HStack(spacing: 6) {
                Image(systemName: "star.fill")
                    .foregroundStyle(WidgetTheme.accent)
                Text("Favorites")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text(snapshot.totalFavoriteCount, format: .number)
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .allowsTightening(true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .foregroundStyle(WidgetTheme.text)
            .accessibilityElement(children: .combine)

            if isWide, let image = images.first {
                HStack(spacing: 12) {
                    favoriteAlbumStack(
                        images: images,
                        size: CGSize(
                            width: contentSize.width * 0.48,
                            height: albumHeight
                        ),
                        locale: entry.locale,
                        showsMetadata: false
                    )
                    favoriteDetails(image)
                }
                .frame(maxHeight: .infinity)
            } else {
                favoriteAlbumStack(
                    images: images,
                    size: CGSize(
                        width: contentSize.width,
                        height: albumHeight
                    ),
                    locale: entry.locale,
                    showsMetadata: true
                )
                .frame(maxHeight: .infinity)
            }
        }
        .padding(layout.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func favoriteAlbumStack(
        images: [DaybreakWidgetImageSnapshot],
        size: CGSize,
        locale: Locale,
        showsMetadata: Bool
    ) -> some View {
        GeometryReader { geometry in
            let layout = DaybreakWidgetPresentation.favoriteStackLayout(
                in: geometry.size,
                imageCount: images.count
            )
            let cardHeight = layout.cardHeight
            let cardWidth = layout.cardWidth
            let stackStep = layout.stackStep

            ZStack {
                ForEach(Array(images.enumerated()), id: \.element.id) { index, image in
                    let spread = CGFloat(index) - CGFloat(images.count - 1) / 2
                    let compactMetadata = family == .systemSmall || geometry.size.height < 150
                    WidgetImageTile(
                        data: entry.thumbnailDataByID[image.wallpaperID],
                        symbol: "star.fill"
                    ) {
                        if showsMetadata && index == 0 {
                            VStack(alignment: .leading, spacing: 2) {
                                Spacer(minLength: 0)
                                widgetTitle(image.title)
                                    .font(index == 0 ? .caption.weight(.semibold) : .caption2.weight(.medium))
                                    .lineLimit(index == 0 ? 2 : 1)
                                    .minimumScaleFactor(0.65)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let occurrence = image.occurrence {
                                    Text(DaybreakWidgetPresentation.occurrence(
                                        occurrence,
                                        locale: locale,
                                        dateStyle: compactMetadata ? .short : .medium
                                    ))
                                    .font(.caption2)
                                    .lineLimit(compactMetadata ? 2 : 1)
                                    .minimumScaleFactor(0.65)
                                    .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Text("No date recorded")
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.65)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .foregroundStyle(WidgetTheme.text)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        } else {
                            EmptyView()
                        }
                    }
                    .frame(width: cardWidth, height: cardHeight)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(index == 0 ? 0.5 : 0.24), lineWidth: 1)
                    )
                    .rotationEffect(.degrees(Double(spread) * 2.2))
                    .offset(x: spread * stackStep, y: abs(spread) * 2)
                    .zIndex(Double(images.count - index))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(favoriteAccessibilityLabel(image, locale: locale))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(width: size.width, height: size.height)
    }

    private func favoriteDetails(_ image: DaybreakWidgetImageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            widgetTitle(image.title)
                .font(.headline)
                .lineLimit(3)
                .minimumScaleFactor(0.65)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(WidgetTheme.text)
            if let occurrence = image.occurrence {
                Text(DaybreakWidgetPresentation.occurrence(
                    occurrence,
                    locale: entry.locale,
                    dateStyle: .short
                ))
                .font(.caption)
                .foregroundStyle(WidgetTheme.text.opacity(0.78))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No date recorded")
                    .font(.caption)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func favoriteAccessibilityLabel(
        _ image: DaybreakWidgetImageSnapshot,
        locale: Locale
    ) -> String {
        let title = image.title ?? String(localized: "Untitled wallpaper", locale: locale)
        guard let occurrence = image.occurrence else {
            return "\(title), \(String(localized: "No date recorded", locale: locale))"
        }
        return "\(title), \(DaybreakWidgetPresentation.occurrence(occurrence, locale: locale))"
    }
}

