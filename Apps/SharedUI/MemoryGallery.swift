#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import DaybreakCore
import Foundation
import ImageIO
import SwiftUI

/// A stored observation available from a gallery card.
struct MemoryGalleryOccurrence: Hashable, Sendable, Identifiable {
    let id: OccurrenceKey
    let dateText: String
    let sourceText: String
    let title: String?

    var displayText: String {
        [dateText, sourceText, title]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// A platform-neutral gallery record. The caller supplies the existing
/// platform image loader so this view never decides which asset to decode.
struct MemoryGalleryItem: Identifiable, Hashable, Sendable {
    let id: String
    let occurrenceID: OccurrenceKey?
    let occurrences: [MemoryGalleryOccurrence]
    let wallpaperID: WallpaperID
    let dateText: String
    let title: String?
    let sourceText: String?
    let isFavorite: Bool

    init(
        id: String,
        occurrenceID: OccurrenceKey?,
        wallpaperID: WallpaperID,
        dateText: String,
        title: String?,
        sourceText: String?,
        isFavorite: Bool,
        occurrences: [MemoryGalleryOccurrence] = []
    ) {
        self.id = id
        self.occurrenceID = occurrenceID
        self.occurrences = occurrences
        self.wallpaperID = wallpaperID
        self.dateText = dateText
        self.title = title
        self.sourceText = sourceText
        self.isFavorite = isFavorite
    }

    init(
        favorite entry: FavoriteEntry,
        dateText: String,
        title: String?,
        sourceText: String?,
        isFavorite: Bool = true,
        occurrences: [MemoryGalleryOccurrence]
    ) {
        self.init(
            id: entry.wallpaperID.description,
            occurrenceID: entry.occurrences.last?.id,
            wallpaperID: entry.wallpaperID,
            dateText: dateText,
            title: title,
            sourceText: sourceText,
            isFavorite: isFavorite,
            occurrences: occurrences
        )
    }

    fileprivate var displayTitle: Text {
        title.map { Text(verbatim: $0) } ?? Text("未保存标题")
    }

    fileprivate var dateAndSource: Text {
        Text(verbatim: sourceText.map { "\(dateText) · \($0)" } ?? dateText)
    }

    fileprivate var spokenTitle: Text {
        Text("\(displayTitle), \(dateAndSource)")
    }
}
enum MemoryGallerySelection {
    static func reconcile(
        selectedID: String?,
        previousItems: [MemoryGalleryItem],
        updatedItems: [MemoryGalleryItem],
        monthChanged: Bool = false
    ) -> String? {
        guard let firstID = updatedItems.first?.id else { return nil }
        guard !monthChanged, let selectedID else { return firstID }
        if updatedItems.contains(where: { $0.id == selectedID }) {
            return selectedID
        }
        guard let oldIndex = previousItems.firstIndex(where: { $0.id == selectedID }) else {
            return firstID
        }

        let updatedIDs = Set(updatedItems.map(\.id))
        for item in previousItems.dropFirst(oldIndex + 1) where updatedIDs.contains(item.id) {
            return item.id
        }
        for item in previousItems[..<oldIndex].reversed() where updatedIDs.contains(item.id) {
            return item.id
        }
        return updatedItems[min(oldIndex, updatedItems.count - 1)].id
    }
}


private struct MemoryGalleryViewportGeometry: Equatable {
    let width: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
}

private struct MemoryGalleryCenteredTargetBehavior: ScrollTargetBehavior {
    let stride: CGFloat
    let count: Int
    var origin: CGFloat = 0

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let index = MemoryGalleryFocus.nearestIndex(offset: target.rect.minX - origin, stride: stride, count: count)
        target.rect.origin.x = origin + CGFloat(index) * stride
        target.rect.size.width = context.containerSize.width
        target.anchor = .topLeading
    }
}


struct MemoryGalleryView: View {
    let items: [MemoryGalleryItem]
    let monthID: String
    var title: LocalizedStringKey = "回忆"
    var showsHeader: Bool = true
    var contentMargin: CGFloat = 24
    var viewportHeight: CGFloat? = nil
    let artwork: (MemoryGalleryItem, CGFloat) -> AnyView
    let onOpen: (MemoryGalleryItem) -> Void
    var onOpenOccurrence: ((OccurrenceKey, WallpaperID) -> Void)? = nil
    var onToggleFavorite: ((MemoryGalleryItem) -> Void)? = nil
    var requestedItemID: String? = nil
    @FocusState private var focusedCard: String?
    @AccessibilityFocusState private var spokenCard: String?
    @State private var openedCard: String?
    @State private var selectedID: String?
    @State private var lastSelectedID: String?
    @State private var selectedMonthID: String?
    @State private var visibleID: String?
    @State private var scrollRequest = 0
    @State private var viewportGeometry = MemoryGalleryViewportGeometry(
        width: 320,
        leadingInset: 0,
        trailingInset: 0
    )
    @State private var focusOffset: CGFloat?
    @State private var indexByID: [String: Int] = [:]
    #if os(iOS)
    @State private var scrollPosition = ScrollPosition()
    @State private var windowCenterDelta: CGFloat = 0
    @Environment(\.layoutDirection) private var layoutDirection
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var captionHeight: CGFloat = 84

    private var safeContentWidth: CGFloat {
        safeContentWidth(for: viewportGeometry)
    }
    private func safeContentWidth(for geometry: MemoryGalleryViewportGeometry) -> CGFloat {
        MemoryGalleryFocus.contentWidth(
            viewportWidth: geometry.width,
            leadingInset: geometry.leadingInset,
            trailingInset: geometry.trailingInset
        )
    }
    private var cardWidth: CGFloat {
        cardWidth(for: viewportGeometry)
    }
    private var compactMobile: Bool {
        #if os(iOS)
        MemoryGalleryLayout.isCompact(viewportWidth: safeContentWidth)
        #else
        false
        #endif
    }
    private func cardWidth(for geometry: MemoryGalleryViewportGeometry) -> CGFloat {
        #if os(iOS)
        let compact = MemoryGalleryLayout.isCompact(viewportWidth: safeContentWidth(for: geometry))
        #else
        let compact = false
        #endif
        let height = viewportHeight.map { max($0 * (compact ? 0.85 : 0.64), 128) }
        return MemoryGalleryLayout.cardWidth(
            viewportWidth: safeContentWidth(for: geometry),
            viewportHeight: height,
            compactMobile: compact
        )
    }
    private var centeringMargin: CGFloat {
        MemoryGalleryFocus.centeringMargin(contentWidth: safeContentWidth, itemWidth: stride)
    }
    private var cardSpacing: CGFloat {
        MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth, reduceMotion: reduceMotion)
    }
    private var stride: CGFloat { max(1, cardWidth + cardSpacing) }
    private var requestedIndex: Int { selectedID.flatMap { indexByID[$0] } ?? 0 }
    private var imageHeight: CGFloat { cardWidth * 9 / 16 }
    private var captionBelow: Bool {
        MemoryGalleryLayout.captionBelow(width: safeContentWidth, height: viewportHeight,
                                         photoHeight: imageHeight, captionHeight: captionHeight,
                                         accessibility: dynamicTypeSize.isAccessibilitySize)
    }

    private var focusedIndex: Int {
        guard let selectedID = visibleID ?? selectedID,
              let index = indexByID[selectedID]
        else { return 0 }
        return index
    }

    var body: some View {
        if items.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if showsHeader {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        if items.count > 1 {
                            Text("\(focusedIndex + 1) / \(items.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, contentMargin)
                }

                galleryTrack
                .frame(height: imageHeight + 2 * MemoryGalleryLayout.verticalInset)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(title))
                #if os(macOS)
                .focusable()
                .onMoveCommand { direction in
                    switch direction {
                    case .left:
                        moveSelection(by: -1)
                    case .right:
                        moveSelection(by: 1)
                    default:
                        break
                    }
                }
                #endif
                .onGeometryChange(for: MemoryGalleryViewportGeometry.self) { proxy in
                    MemoryGalleryViewportGeometry(
                        width: proxy.size.width,
                        leadingInset: proxy.safeAreaInsets.leading,
                        trailingInset: proxy.safeAreaInsets.trailing
                    )
                } action: { geometry in
                    guard geometry.width.isFinite, geometry.width > 0, viewportGeometry != geometry else { return }
                    selectedID = visibleID ?? selectedID
                    viewportGeometry = geometry
                    scrollRequest += 1
                }

                if captionBelow {
                    let focusedItem = items[focusedIndex]
                    let reserveLines = compactMobile && !dynamicTypeSize.isAccessibilitySize
                    VStack(alignment: .leading, spacing: 4) {
                        focusedItem.displayTitle
                            .font(.headline)
                            .lineLimit(reserveLines ? 2 : nil)
                        focusedItem.dateAndSource
                            .font(compactMobile ? .subheadline : .body)
                            .foregroundStyle(.secondary)
                            .lineLimit(reserveLines ? 2 : nil)
                    }
                    .frame(minHeight: reserveLines ? captionHeight : nil, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .frame(width: cardWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    #else
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, contentMargin + (compactMobile ? viewportGeometry.leadingInset : 0))
                    .padding(.trailing, contentMargin + (compactMobile ? viewportGeometry.trailingInset : 0))
                    #endif
                    .padding(.top, compactMobile ? -MemoryGalleryLayout.verticalInset : 0)
                    .accessibilityHidden(true)
                }
            }
            .onAppear {
                indexByID = Dictionary(items.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { _, last in last })
                let monthChanged = selectedMonthID != monthID
                selectedID = MemoryGallerySelection.reconcile(
                    selectedID: visibleID ?? selectedID ?? lastSelectedID,
                    previousItems: items,
                    updatedItems: items,
                    monthChanged: monthChanged
                )
                lastSelectedID = selectedID
                selectedMonthID = monthID
                if let requestedItemID, items.contains(where: { $0.id == requestedItemID }) {
                    selectedID = requestedItemID
                    visibleID = nil
                }
                if openedCard != nil {
                    focusedCard = selectedID
                    spokenCard = selectedID
                    openedCard = nil
                }
                scrollRequest += 1
            }
            .onChange(of: requestedItemID) { _, id in
                guard let id, items.contains(where: { $0.id == id }) else { return }
                selectedID = id
                visibleID = nil
                if openedCard != nil {
                    focusedCard = id
                    spokenCard = id
                }
                scrollRequest += 1
            }
            .onChange(of: monthID) { _, newMonthID in
                selectedID = MemoryGallerySelection.reconcile(
                    selectedID: selectedID,
                    previousItems: items,
                    updatedItems: items,
                    monthChanged: true
                )
                lastSelectedID = selectedID
                selectedMonthID = newMonthID
                visibleID = nil
                scrollRequest += 1
            }
            .onChange(of: items) { oldItems, updatedItems in
                let monthChanged = selectedMonthID != monthID
                guard monthChanged || oldItems.map(\.id) != updatedItems.map(\.id) else { return }
                indexByID = Dictionary(updatedItems.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { _, last in last })
                selectedID = MemoryGallerySelection.reconcile(
                    selectedID: visibleID ?? selectedID ?? lastSelectedID,
                    previousItems: oldItems,
                    updatedItems: updatedItems,
                    monthChanged: monthChanged
                )
                if let openedCard, !updatedItems.contains(where: { $0.id == openedCard }) {
                    self.openedCard = selectedID
                    focusedCard = selectedID
                    spokenCard = selectedID
                }
                lastSelectedID = selectedID
                selectedMonthID = monthID
                visibleID = nil
                scrollRequest += 1
            }
            .onChange(of: stride) {
                selectedID = visibleID ?? selectedID
                scrollRequest += 1
            }
            .onChange(of: reduceMotion) {
                if !reduceMotion {
                    focusOffset = CGFloat(focusedIndex) * stride
                }
            }
        }
    }

    private var galleryTrack: some View {
        ScrollView(.horizontal) {
            // These edges are part of the scrollable track. Scroll view insets
            // move the coordinate origin used by point-based positioning.
            HStack(spacing: 0) {
                trackEdge(width: leadingTrackMargin)
                galleryCards
                trackEdge(width: trailingTrackMargin)
            }
            .padding(.vertical, MemoryGalleryLayout.verticalInset)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(MemoryGalleryCenteredTargetBehavior(stride: stride, count: items.count, origin: snapOrigin))
        #if os(iOS)
        .scrollPosition($scrollPosition)
        .onChange(of: scrollRequest) {
            scrollPosition.scrollTo(x: snapOrigin + CGFloat(requestedIndex) * stride)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            if layoutDirection == .rightToLeft {
                let end = geometry.contentSize.width - geometry.containerSize.width
                    + geometry.contentInsets.leading
                return end - geometry.contentOffset.x - snapOrigin
            }
            return geometry.contentOffset.x + geometry.contentInsets.leading - snapOrigin
        } action: { _, offset in
            updateFocus(at: offset)
        }
        .background {
            MemoryGalleryMobileScrollObserver(onCenterDelta: updateWindowCenterDelta)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #endif
    }

    private var leadingTrackMargin: CGFloat {
        #if os(iOS)
        windowTrack.leadingMargin
        #else
        centeringMargin
        #endif
    }

    private var trailingTrackMargin: CGFloat {
        #if os(iOS)
        windowTrack.trailingMargin
        #else
        centeringMargin
        #endif
    }

    private var snapOrigin: CGFloat {
        #if os(iOS)
        windowTrack.snapOrigin
        #else
        0
        #endif
    }

    private func trackEdge(width: CGFloat) -> some View {
        Color.clear.frame(width: width, height: 0)
            .accessibilityHidden(true)
    }

    private var galleryCards: some View {
        // Give the lazy layout fixed-width slots. The artwork can extend past
        // its slot so the scaled neighbors still have the intended visual gap.
        LazyHStack(alignment: .center, spacing: 0) {
            ForEach(items) { item in
                let index = indexByID[item.id] ?? 0
                let focus = focus(for: item.id, index: index)
                ZStack {
                    MemoryGalleryCard(
                        item: item,
                        width: cardWidth,
                        imageHeight: imageHeight,
                        artwork: artwork,
                        focus: focus,
                        showsOverlay: !captionBelow,
                        position: index + 1,
                        count: items.count,
                        focusedCard: $focusedCard,
                        spokenCard: $spokenCard,
                        onOpen: {
                            openedCard = item.id
                            onOpen(item)
                        },
                        onOpenOccurrence: onOpenOccurrence,
                        onToggleFavorite: onToggleFavorite.map { toggle in { toggle(item) } }
                    )
                    .scaleEffect(
                        reduceMotion ? 1
                            : MemoryGalleryLayout.minimumCardScale + focus * (1 - MemoryGalleryLayout.minimumCardScale),
                        anchor: .center
                    )
                    .opacity(0.75 + focus * 0.25)
                }
                .frame(width: stride, height: imageHeight)
                .id(item.id)
            }
        }
        #if os(macOS)
        .background {
            MemoryGalleryMacScrollObserver(
                request: .init(
                    index: requestedIndex,
                    revision: scrollRequest,
                    stride: stride,
                    count: items.count
                ),
                onOffset: updateFocus
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #endif
    }

    #if os(iOS)
    private var windowTrack: MemoryGalleryFocus.WindowTrack {
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        return MemoryGalleryFocus.windowTrack(
            viewportWidth: viewportGeometry.width,
            stride: stride,
            centerShift: direction * windowCenterDelta
        )
    }

    private func updateWindowCenterDelta(_ delta: CGFloat) {
        guard abs(delta - windowCenterDelta) > 0.125 else { return }
        selectedID = visibleID ?? selectedID
        windowCenterDelta = delta
        scrollRequest += 1
    }
    #endif

    private func updateFocus(at offset: CGFloat) {
        guard !items.isEmpty else { return }
        let index = MemoryGalleryFocus.nearestIndex(offset: offset, stride: stride, count: items.count)
        let id = items[index].id
        if visibleID != id {
            visibleID = id
        }
        if lastSelectedID != id {
            lastSelectedID = id
        }
        if !reduceMotion, offset.isFinite, focusOffset != offset {
            focusOffset = offset
        }
    }

    private func focus(for id: String, index: Int) -> CGFloat {
        let selectionFocus: CGFloat = id == (visibleID ?? selectedID ?? items.first?.id) ? 1 : 0
        guard !reduceMotion, let focusOffset else { return selectionFocus }
        return MemoryGalleryFocus.value(
            firstCardMinX: -focusOffset,
            focusCenterX: cardWidth / 2,
            cardWidth: cardWidth,
            spacing: cardSpacing,
            index: index
        ) ?? selectionFocus
    }

    private func moveSelection(by offset: Int) {
        let nextIndex = focusedIndex + offset
        guard items.indices.contains(nextIndex) else { return }
        let nextID = items[nextIndex].id
        if reduceMotion {
            selectedID = nextID
            scrollRequest += 1
        } else {
            withAnimation(.snappy(duration: 0.25)) {
                selectedID = nextID
                scrollRequest += 1
            }
        }
    }
}


private struct MemoryGalleryCard: View {
    let item: MemoryGalleryItem
    let width: CGFloat
    let imageHeight: CGFloat
    let artwork: (MemoryGalleryItem, CGFloat) -> AnyView
    let focus: CGFloat
    let showsOverlay: Bool
    let position: Int
    let count: Int
    let focusedCard: FocusState<String?>.Binding
    let spokenCard: AccessibilityFocusState<String?>.Binding
    let onOpen: () -> Void
    let onOpenOccurrence: ((OccurrenceKey, WallpaperID) -> Void)?
    let onToggleFavorite: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button(action: onOpen) {
                    cardArtwork
                }
                .buttonStyle(.plain)
                .focused(focusedCard, equals: item.id)
                .accessibilityElement(children: .ignore)
                .accessibilityFocused(spokenCard, equals: item.id)
                .accessibilityLabel(item.spokenTitle)
                .accessibilityValue(item.isFavorite ? Text("\(position) / \(count), 已收藏") : Text("\(position) / \(count)"))
                .accessibilityHint(Text("打开这张图片的详情"))

                if let onOpenOccurrence, item.occurrences.count > 1 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            occurrenceMenu(onOpenOccurrence)
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                }

                if let onToggleFavorite {
                    Button(action: onToggleFavorite) {
                        Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(item.isFavorite ? .pink : .secondary)
                            .padding(9)
                            .background(.regularMaterial, in: Circle())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.isFavorite ? "取消收藏" : "收藏")
                    .accessibilityLabel(
                        item.isFavorite
                            ? Text("取消收藏 \(item.displayTitle)")
                            : Text("收藏")
                    )
                    .accessibilityHint(Text("只更改收藏状态"))
                    .padding(12)
                } else if item.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.pink)
                        .padding(9)
                        .background(.regularMaterial, in: Circle())
                        .padding(12)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var cardArtwork: some View {
        ZStack(alignment: .bottomLeading) {
            artwork(item, width * 1.5)
                .frame(width: width, height: imageHeight)
                .clipped()

            if showsOverlay && !dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    item.displayTitle.font(.headline).lineLimit(2)
                    item.dateAndSource.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .memoryGalleryGlass(cornerRadius: 12)
                .padding(10)
                .opacity(Double(focus * focus))
            }
        }
        .frame(width: width, height: imageHeight)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        }
        .shadow(
            color: .black.opacity(0.18),
            radius: MemoryGalleryLayout.shadowRadius,
            y: MemoryGalleryLayout.shadowOffset
        )
    }

    private func occurrenceMenu(
        _ onOpenOccurrence: @escaping (OccurrenceKey, WallpaperID) -> Void
    ) -> some View {
        Menu {
            ForEach(item.occurrences) { occurrence in
                Button {
                    onOpenOccurrence(occurrence.id, item.wallpaperID)
                } label: {
                    Text(verbatim: occurrence.displayText)
                }
            }
        } label: {
            Label {
                HStack(spacing: 6) {
                    Text("出现次数")
                    Text(verbatim: "\(item.occurrences.count)")
                        .monospacedDigit()
                }
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .font(.caption.weight(.medium))
            .padding(8)
            .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .help("打开这张图片的详情")
        .accessibilityLabel(Text("出现次数"))
        .accessibilityValue(Text(verbatim: "\(item.occurrences.count)"))
        .accessibilityHint(Text("打开这张图片的详情"))
    }
}


struct MemoryStackView: View {
    let items: [MemoryGalleryItem]
    var title: LocalizedStringKey = "记忆卡片"
    let artwork: (MemoryGalleryItem, CGFloat) -> AnyView
    let onOpen: (MemoryGalleryItem) -> Void
    private let initialIndex: Int

    @State private var index: Int
    @State private var availableWidth: CGFloat = 320
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currentIndex: Int { min(index, max(items.count - 1, 0)) }

    init(
        items: [MemoryGalleryItem],
        title: LocalizedStringKey = "记忆卡片",
        initialIndex: Int = 0,
        artwork: @escaping (MemoryGalleryItem, CGFloat) -> AnyView,
        onOpen: @escaping (MemoryGalleryItem) -> Void
    ) {
        self.items = items
        self.title = title
        self.initialIndex = initialIndex
        self.artwork = artwork
        self.onOpen = onOpen
        self._index = State(initialValue: min(max(initialIndex, 0), max(items.count - 1, 0)))
    }
    private var cardWidth: CGFloat {
        min(max(availableWidth * 0.76, 1), 520)
    }

    private var cardHeight: CGFloat { cardWidth * 9 / 16 }
    // Reserve only the actual rotated rear-card bounds and shadow clearance.
    private var stackHeight: CGFloat {
        guard visibleItems.count > 1 else { return cardHeight + 24 }
        let angle = CGFloat(7 * Double.pi / 180)
        let rotatedHeight = 0.94 * (cardHeight * cos(angle) + cardWidth * sin(angle))
        return max(cardHeight, rotatedHeight + 8) + 24
    }

    private var visibleItems: ArraySlice<MemoryGalleryItem> {
        guard !items.isEmpty else { return [] }
        let end = min(currentIndex + 3, items.count)
        return items[currentIndex..<end]
    }

    var body: some View {
        if items.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if items.count > 1 {
                        Button { retreat() } label: {
                            Image(systemName: "chevron.backward")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("上一张"))
                        .disabled(currentIndex == 0)

                        Text("\(currentIndex + 1) / \(items.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Button { advance() } label: {
                            Image(systemName: "chevron.forward")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("下一张"))
                        .disabled(currentIndex + 1 == items.count)
                    }
                }

                ZStack {
                    ForEach(Array(visibleItems.enumerated()).reversed(), id: \.element.id) { offset, item in
                        stackCard(item, width: cardWidth, height: cardHeight, offset: offset)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: stackHeight)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            if value.translation.width < -60 {
                                advance()
                            } else if value.translation.width > 60 {
                                retreat()
                            }
                        }
                )

                if dynamicTypeSize.isAccessibilitySize {
                    let item = items[currentIndex]
                    VStack(alignment: .leading, spacing: 4) {
                        historyTitle(for: item).font(.headline)
                        item.displayTitle.foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { availableWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, width in
                            availableWidth = width
                        }
                }
            }
            .onChange(of: items) { _, updatedItems in
                index = min(index, max(updatedItems.count - 1, 0))
            }
        }
    }

    private func stackCard(
        _ item: MemoryGalleryItem,
        width: CGFloat,
        height: CGFloat,
        offset: Int
    ) -> some View {
        let scale: CGFloat = offset == 0 ? 1 : (offset == 1 ? 0.94 : 0.91)
        let direction: CGFloat = offset == 1 ? -1 : 1
        let x: CGFloat = offset == 0 ? 0 : direction * width * 0.09
        let y: CGFloat = offset == 0 ? 0 : 4
        let rotation: Double = offset == 0 ? 0 : (offset == 1 ? -7 : 7)

        return Button {
            if offset == 0 {
                onOpen(item)
            }
        } label: {
            ZStack(alignment: .bottom) {
                artwork(item, width * 1.5)
                    .frame(width: width, height: height)
                    .clipped()

                if offset == 0, !dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            historyTitle(for: item).font(.headline)
                            item.displayTitle
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .memoryGalleryGlass(cornerRadius: 16)
                    .padding(10)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(offset == 0 ? 0.18 : 0.10), lineWidth: 1)
            }
            .shadow(
                color: .black.opacity(offset == 0 ? 0.14 : 0.10),
                radius: offset == 0 ? 10 : 7,
                y: 5
            )
        }
        .buttonStyle(.plain)
        .disabled(offset != 0)
        .scaleEffect(scale)
        .offset(x: x, y: y)
        .rotationEffect(.degrees(rotation))
        .zIndex(Double(3 - offset))
        .accessibilityLabel(item.spokenTitle)
        .accessibilityHint(Text("打开这张图片的详情"))
        .accessibilityValue(Text("\(currentIndex + 1) / \(items.count)"))
        .accessibilityAdjustableAction { direction in
            guard offset == 0 else { return }
            switch direction {
            case .increment:
                advance()
            case .decrement:
                retreat()
            @unknown default:
                break
            }
        }
        .accessibilityHidden(offset != 0)

    }
    private func historyTitle(for item: MemoryGalleryItem) -> Text {
        guard let occurrenceID = item.occurrenceID else {
            return item.dateAndSource
        }
        return Text("\(String(occurrenceID.localDate.year)) 年的今天")
    }

    private func advance() {
        guard currentIndex + 1 < items.count else { return }
        changeIndex(currentIndex + 1)
    }

    private func retreat() {
        guard currentIndex > 0 else { return }
        changeIndex(currentIndex - 1)
    }

    private func changeIndex(_ newIndex: Int) {
        if reduceMotion {
            index = newIndex
        } else {
            withAnimation(.snappy(duration: 0.32)) {
                index = newIndex
            }
        }
    }
}

private struct MemoryGalleryGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            #if os(macOS)
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
            #else
            content.background(Color(uiColor: .systemBackground), in: shape)
            #endif
        } else if #available(macOS 26, iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private extension View {
    func memoryGalleryGlass(cornerRadius: CGFloat) -> some View {
        modifier(MemoryGalleryGlassModifier(cornerRadius: cornerRadius))
    }
}

private struct MemoryStackPreviewMatrix: View {
    private let records: [MemoryGalleryItem]

    init() {
        records = [2025, 2024, 2023, 2022].map { year in
            let date = LocalDate(year: year, month: 12, day: 5)!
            let occurrenceID = OccurrenceKey(source: .bing, market: .zhCN, localDate: date)
            return MemoryGalleryItem(
                id: occurrenceID.description,
                occurrenceID: occurrenceID,
                wallpaperID: WallpaperID(source: .bing, sourceImageID: "memory-preview-\(year)"),
                dateText: date.iso8601,
                title: "Synthetic memory · \(year)",
                sourceText: "Bing",
                isFavorite: false
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                previewCase("Empty", items: [], width: 320)
                previewCase("One card · compact", items: Array(records.prefix(1)), width: 320)
                previewCase("Two cards · wide", items: Array(records.prefix(2)), width: 560)
                previewCase("Three cards", items: Array(records.prefix(3)), width: 440)
                previewCase("Four cards · second card", items: records, width: 440, initialIndex: 1)
            }
            .padding(20)
        }
        .frame(width: 640, height: 1_020)
    }

    @ViewBuilder
    private func previewCase(
        _ label: String,
        items: [MemoryGalleryItem],
        width: CGFloat,
        initialIndex: Int = 0
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            MemoryStackView(
                items: items,
                title: "历史上的今天",
                initialIndex: initialIndex,
                artwork: previewArtwork,
                onOpen: { _ in }
            )
            .frame(width: width)
        }
    }

    private func previewArtwork(_ item: MemoryGalleryItem, _ size: CGFloat) -> AnyView {
        let filename = item.occurrenceID.map { "memory-\($0.localDate.year).jpg" } ?? "memory-undated.jpg"
        let path = "/tmp/daybreak-memory-stack-preview/\(filename)"
#if os(macOS)
        if let image = NSImage(contentsOfFile: path) {
            return AnyView(
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            )
        }
#elseif canImport(UIKit)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let image = UIImage(data: data) {
            return AnyView(
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            )
        }
#endif
        return AnyView(Color.black.opacity(0.82))
    }
}

#Preview("Memory stack matrix · light") {
    MemoryStackPreviewMatrix().preferredColorScheme(.light)
}

#Preview("Memory stack matrix · dark") {
    MemoryStackPreviewMatrix().preferredColorScheme(.dark)
}

// MARK: - About portrait

/// The About screen owns the request, not a recyclable row in a List or Form.
struct AuthorAvatarView: View {
    private static let diameter: CGFloat = 58
    let image: CGImage?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.22),
                    Color.accentColor.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.diameter, height: Self.diameter)
                    .clipped()
            } else {
                Text("DL")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The last endpoint serves the same repository portrait without requiring
/// connectivity to either GitHub host. No portrait is bundled in the app.
@MainActor
enum AuthorAvatarImageLoader {
    typealias Fetch = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    nonisolated static let maximumImageBytes = 64 * 1024
    private static let maximumPixelDimension = 512

    static let primaryURL = URL(
        string: "https://avatars.githubusercontent.com/u/30333935?v=4&s=116"
    )!
    static let fallbackURL = URL(
        string: "https://api.github.com/repos/mentalfl0w/Daybreak/git/blobs/106f12ad5ef0f7fe11c5be97f7d27bb458139787"
    )!

    static let mirrorURL = URL(
        string: "https://cdn.jsdelivr.net/gh/mentalfl0w/Daybreak@9587f7a802d4ef852429c817e52355bdf6110c68/Assets/iOS/Assets.xcassets/AuthorAvatar.imageset/AuthorAvatar@2x.png"
    )!

    private struct Endpoint {
        let url: URL
        let accept: String
        let contentTypes: Set<String>
    }

    private static let endpoints = [
        Endpoint(
            url: primaryURL,
            accept: "image/png,image/jpeg",
            contentTypes: ["image/png", "image/jpeg"]
        ),
        Endpoint(
            url: fallbackURL,
            accept: "application/vnd.github.raw+json",
            contentTypes: ["application/octet-stream", "image/png"]
        ),
        Endpoint(url: mirrorURL, accept: "image/png", contentTypes: ["image/png"])
    ]

    static func load() async -> CGImage? {
        // A previously validated response is usable offline, even when the
        // profile server asks for revalidation. Never reuse an error page.
        for endpoint in endpoints {
            guard !Task.isCancelled else { return nil }
            let request = request(for: endpoint)
            if let cached = await cachedResponse(for: request),
               let image = avatar(cached.data, response: cached.response, endpoint: endpoint) {
                return image
            }
        }
        return await load { request in
            try await download(request)
        }
    }

    @concurrent
    nonisolated private static func cachedResponse(for request: URLRequest) async -> CachedURLResponse? {
        URLCache.shared.cachedResponse(for: request)
    }

    private static func request(for endpoint: Endpoint) -> URLRequest {
        var request = URLRequest(url: endpoint.url, timeoutInterval: 3)
        request.setValue(endpoint.accept, forHTTPHeaderField: "Accept")
        return request
    }

    private static func avatar(_ data: Data, response: URLResponse, endpoint: Endpoint) -> CGImage? {
        guard let response = response as? HTTPURLResponse,
              response.statusCode == 200,
              response.url == endpoint.url,
              data.count <= maximumImageBytes,
              let contentType = normalizedContentType(response),
              endpoint.contentTypes.contains(contentType)
        else { return nil }
        return decodeImage(data)
    }

    static func load(fetch: Fetch) async -> CGImage? {
        for endpoint in endpoints {
            do {
                try Task.checkCancellation()

                let (data, response) = try await fetch(request(for: endpoint))
                try Task.checkCancellation()
                if let image = avatar(data, response: response, endpoint: endpoint) { return image }
            } catch is CancellationError {
                return nil
            } catch {
                // URLSession can surface task cancellation as URLError.cancelled.
                if Task.isCancelled { return nil }
            }
        }

        return nil
    }

    nonisolated private static func download(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let expectedLength = response.expectedContentLength
        guard expectedLength < 0 || expectedLength <= Int64(maximumImageBytes) else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        var data = Data()
        data.reserveCapacity(expectedLength > 0 ? Int(expectedLength) : 16 * 1024)
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumImageBytes else {
                throw URLError(.dataLengthExceedsMaximum)
            }
            data.append(byte)
        }

        return (data, response)
    }

    private static func normalizedContentType(_ response: HTTPURLResponse) -> String? {
        response.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";", maxSplits: 1)
            .first
            .map {
                String($0)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            }
    }

    private static func decodeImage(_ data: Data) -> CGImage? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0,
            height > 0,
            width <= maximumPixelDimension,
            height <= maximumPixelDimension
        else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelDimension,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
