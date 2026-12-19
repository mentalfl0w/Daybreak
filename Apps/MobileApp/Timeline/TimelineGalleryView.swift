import DaybreakCore
import SwiftUI

struct TimelineGalleryView: View {
    let isWide: Bool
    let onOpenItem: (TimelineGalleryItem) -> Void

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(MobileNavigationState.self) private var navigation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if model.isCheckingOriginals {
                    ProgressView("正在检查本机原图")
                        .frame(maxWidth: .infinity, minHeight: 96)
                } else if model.galleryItems.isEmpty && model.visibleUndatedFavoriteIDs.isEmpty {
                    emptyState
                } else {
                    if !model.galleryItems.isEmpty { grid }
                    if !model.visibleUndatedFavoriteIDs.isEmpty { undatedGallery }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollPosition(id: Binding(
            get: { navigation.galleryScrollAnchor },
            set: { navigation.galleryScrollAnchor = $0 }
        ), anchor: .top)
        .refreshable {
            await model.refresh()
        }
        .wideShellTabBarInset()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(
                "图库范围",
                selection: Binding(
                    get: { model.galleryScope },
                    set: { model.setGalleryScope($0) }
                )
            ) {
                Text("全部").tag(TimelineGalleryScope.all)
                Text("收藏").tag(TimelineGalleryScope.favorites)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("图库范围"))

            Toggle("本机有原图", isOn: Binding(
                get: { model.originalsOnly },
                set: { enabled in
                    if enabled {
                        navigation.galleryUnfilteredAnchor = navigation.galleryScrollAnchor
                    }
                    model.setOriginalsOnly(enabled)
                    if !enabled {
                        navigation.galleryScrollAnchor = navigation.galleryUnfilteredAnchor
                        navigation.galleryUnfilteredAnchor = nil
                    }
                }
            ))

            HStack(spacing: 8) {
                Text(countText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                if model.galleryScope == .favorites {
                    Button {
                        model.setRecapScope(.favorites)
                        model.setSection(.recap)
                    } label: {
                        Label("收藏回顾", systemImage: "heart.text.square")
                            .font(.footnote)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var countText: LocalizedStringKey {
        switch model.galleryScope {
        case .all:
            let region = TimelinePresentation.marketShortName(for: model.market, in: locale)
            return "\(region) · \(model.galleryItems.count) 条记录"
        case .favorites:
            return "\(model.galleryItems.count + model.visibleUndatedFavoriteIDs.count) 张收藏图片"
        }
    }

    private var grid: some View {
        let date = TimelineDateText(locale: locale, timeZone: model.timeZone)
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: isWide ? 148 : 132), spacing: 8)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(model.galleryMonths) { month in
                Section {
                    ForEach(month.items) { item in
                        TimelineGalleryCell(
                            item: item,
                            showsMarket: model.galleryScope == .favorites,
                            onOpen: { onOpenItem(item) }
                        )
                        .id(item.id.description)
                    }
                } header: {
                    date.month(month.id)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .scrollTargetLayout()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: model.galleryScope == .favorites ? "heart" : "photo.on.rectangle.angled")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(model.originalsOnly ? "本机没有符合条件的原图" : (model.galleryScope == .favorites ? "还没有收藏" : "没有图库记录"))
                .font(.headline)
            if model.originalsOnly {
                Button("清除原图筛选") {
                    model.setOriginalsOnly(false)
                    navigation.galleryScrollAnchor = navigation.galleryUnfilteredAnchor
                    navigation.galleryUnfilteredAnchor = nil
                }
            } else {
                Text(
                    model.galleryScope == .favorites
                        ? "在今日或图片详情中收藏图片后，会在这里按图片去重显示。"
                        : "本机还没有保存这个地区的壁纸。联网刷新今日页后再回来查看。"
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
    }

    private var undatedGallery: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已收藏 \(model.visibleUndatedFavoriteIDs.count) 张，暂无来源日期")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 12) {
                ForEach(model.visibleUndatedFavoriteIDs, id: \.self) { id in
                    Button {
                        if let item = model.favoriteItem(id, locale: locale) {
                            let items = model.visibleUndatedFavoriteIDs.compactMap { model.favoriteItem($0, locale: locale) }
                            navigation.viewerPresentation = .init(
                                items: items, initial: item,
                                urls: { await model.photoURLs(for: $0) },
                                isFavorite: { model.isFavorite($0) },
                                toggleFavorite: { id in Task { await model.toggleFavorite(id) } },
                                download: nil, onSelect: { _ in }
                            )
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            TimelineThumbnailView(wallpaperID: id, maxPixelSize: 320)
                                .aspectRatio(3 / 2, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            Text(verbatim: model.displayTitle(for: id) ?? MobileLocalizedString.resolve("未保存标题", locale: locale))
                                .font(.caption)
                                .lineLimit(2)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct TimelineGalleryCell: View {
    let item: TimelineGalleryItem
    let showsMarket: Bool
    let onOpen: () -> Void

    @Environment(TimelineModel.self) private var model
    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                artwork

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.date.day, format: .number)
                        .monospacedDigit()
                    if showsMarket {
                        Text(verbatim: TimelinePresentation.marketShortName(for: item.market, in: locale))
                    }
                    if !item.hasThumbnail && !item.hasOriginal, let title = item.title {
                        Text(verbatim: title)
                            .lineLimit(2)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
        .accessibilityValue(Text(verbatim: accessibilityValue))
        .accessibilityHint(Text("打开图片与介绍"))
        .accessibilityIdentifier("timeline.gallery.\(item.date.iso8601).\(item.market.rawValue)")
    }

    /// The grid column proposes the cell width, so `Color.clear` fixes the
    /// artwork to that width before the 3:2 ratio derives its height. Badges
    /// and the decoded thumbnail are then clipped to the same rectangle: a
    /// `scaledToFill` image wider than its 3:2 slot can no longer bleed into
    /// the grid gutter and visually join the neighbouring card on Duo.
    private var artwork: some View {
        Color.clear
            .aspectRatio(3.0 / 2.0, contentMode: .fit)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemFill))
            }
            .overlay {
                TimelineThumbnailView(
                    wallpaperID: item.wallpaperID,
                    maxPixelSize: 320,
                    showsPlaceholder: false
                )
            }
            .overlay {
                if !item.hasThumbnail && !item.hasOriginal {
                    VStack(spacing: 3) {
                        Image(systemName: "icloud.slash")
                            .font(.caption)
                        Text("未缓存")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !showsMarket && model.isFavorite(item.wallpaperID) {
                    Image(systemName: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.pink)
                        .padding(5)
                        .background(.regularMaterial, in: Circle())
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var accessibilityLabel: String {
        let date = TimelinePresentation.fullDate(
            item.date,
            locale: locale,
            timeZone: model.timeZone
        )
        let title = item.title ?? MobileLocalizedString.resolve("未保存标题", locale: locale)
        if showsMarket {
            let market = TimelinePresentation.marketName(for: item.market, in: locale)
            return "\(date)，\(market)，\(title)"
        }
        return "\(date)，\(title)"
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if model.isFavorite(item.wallpaperID) {
            parts.append(MobileLocalizedString.resolve("已收藏", locale: locale))
        }
        parts.append(
            item.hasThumbnail
                ? MobileLocalizedString.resolve("缩略图已缓存", locale: locale)
                : MobileLocalizedString.resolve("缩略图未缓存", locale: locale)
        )
        if item.hasOriginal {
            parts.append(MobileLocalizedString.resolve("原图已缓存", locale: locale))
        }
        if item.hasAvailableStory {
            parts.append(MobileLocalizedString.resolve("介绍可用", locale: locale))
        }
        return parts.joined(separator: MobileLocalizedString.resolve("，", locale: locale))
    }
}
