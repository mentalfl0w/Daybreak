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
                if let today = entry.snapshot?.today {
                    imageBackground(
                        entry.thumbnailDataByID[today.wallpaperID].flatMap(widgetPlatformImage),
                        symbol: "sun.horizon.fill",
                        size: geometry.size
                    )
                } else {
                    WidgetTheme.background
                }
                LinearGradient(
                    colors: [.clear, .black.opacity(0.84)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                if let image = entry.snapshot?.today {
                    VStack(alignment: .leading, spacing: 4) {
                        if !layout.isCompact {
                            Text("Today's wallpaper")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WidgetTheme.text.opacity(0.88))
                                .lineLimit(1)
                        }
                        widgetTitle(image.title)
                            .font(layout.isCompact ? .headline.weight(.semibold) : .title2.weight(.semibold))
                            .lineLimit(layout.isCompact ? 2 : 3)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(WidgetTheme.text)
                            .accessibilityValue(sourceCaption(image.occurrence))
                        if !layout.isCompact {
                            sourceCaption(image.occurrence)
                                .font(.caption)
                                .lineLimit(2)
                                .foregroundStyle(WidgetTheme.text.opacity(0.9))
                                .accessibilityHidden(true)
                        }
                        if family.hasLargeCanvas,
                           let quickFact = image.quickFact,
                           !quickFact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(quickFact)
                                .font(.caption)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(WidgetTheme.text)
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
        .widgetURL(WidgetPhotoTarget.today(entry.snapshot?.today))
        .environment(\.locale, entry.locale)
        .accessibilityElement(children: .combine)
    }

    private func sourceCaption(_ occurrence: WallpaperOccurrence?) -> Text {
        guard let occurrence else { return Text("No date recorded") }
        return Text(verbatim: DaybreakWidgetPresentation.occurrence(
            occurrence, locale: entry.locale, dateStyle: .medium
        ))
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
        .widgetURL(WidgetPhotoTarget.favorites(
            entry.snapshot?.favorites ?? [],
            singlePhoto: family == .systemSmall
        ))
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
                                    .minimumScaleFactor(0.8)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !compactMetadata, let occurrence = image.occurrence {
                                    Text(DaybreakWidgetPresentation.occurrence(
                                        occurrence,
                                        locale: locale,
                                        dateStyle: compactMetadata ? .short : .medium
                                    ))
                                    .font(.caption2)
                                    .lineLimit(compactMetadata ? 2 : 1)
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
                    .widgetPhotoLink(
                        WidgetPhotoTarget.favorite(image),
                        enabled: family != .systemSmall && index == 0
                    )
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
            if family.hasLargeCanvas,
               let credit = image.credit,
               !credit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(credit)
                    .font(.caption2)
                    .foregroundStyle(WidgetTheme.text.opacity(0.78))
                    .lineLimit(2)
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

