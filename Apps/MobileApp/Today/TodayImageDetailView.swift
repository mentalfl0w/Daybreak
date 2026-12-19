import SwiftUI
import UIKit

private let floatingBottomInset: CGFloat = 12

/// Direct Today photograph with a responsive, draggable source-details drawer.
@MainActor
struct TodayImageDetailView: View {
    let content: TodayDisplayContent
    let store: MobileStore
    let image: UIImage?
    let isLoadingImage: Bool
    let isPreparingPreview: Bool
    let historyItems: [MemoryGalleryItem]
    let onRefresh: () async -> Void
    let onRequestImage: () -> Void
    let onToggleFavorite: () -> Void
    let onPreview: () -> Void
    let onRequestOriginal: () -> Void
    let onOpenTimeline: () -> Void
    let onOpenHistory: (MemoryGalleryItem) -> Void
    @Binding var isDetailsExpanded: Bool
    let historyArtwork: (MemoryGalleryItem, CGFloat) -> AnyView
    var onViewFullPhoto: () -> Void = {}
    var onSearchTimeline: (String) -> Void = { _ in }
    var readingAnchor: Binding<String?> = .constant(nil)
    var focusRestoreToken = 0

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.wideShellTabBarClearance) private var tabBarClearance
    @AccessibilityFocusState private var heroFocused: Bool
    @FocusState private var heroKeyboardFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            // Keep room for the photograph beside a readable column, even
            // when folding or a window resize changes the available width.
            let isWideLayout = geometry.size.width >= (dynamicTypeSize.isAccessibilitySize ? 820 : 600)
            let bottomClearance = tabBarClearance
            let drawer = TodayImageDetailDrawer(
                content: currentContent,
                store: store,
                isPreparingPreview: isPreparingPreview,
                isDownloadingOriginal: store.isDownloadingOriginal,
                historyItems: historyItems,
                onRefresh: onRefresh,
                onToggleFavorite: onToggleFavorite,
                onPreview: onPreview,
                onRequestOriginal: onRequestOriginal,
                onOpenTimeline: onOpenTimeline,
                onOpenHistory: onOpenHistory,
                onSearchTimeline: onSearchTimeline,
                historyArtwork: historyArtwork,
                readingAnchor: readingAnchor,
                isExpanded: $isDetailsExpanded,
                availableSize: geometry.size,
                wideShellTabBarClearance: tabBarClearance,
                isWideLayout: isWideLayout
            )

            ZStack {
                GeometryReader { backgroundGeometry in
                    ZStack {
                        Color(uiColor: .systemBackground)

                        if let image {
                            Button(action: onViewFullPhoto) {
                                Image(uiImage: image)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFill()
                                    .frame(
                                        width: backgroundGeometry.size.width,
                                        height: backgroundGeometry.size.height
                                    )
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .focused($heroKeyboardFocused)
                            .accessibilityLabel(Text(verbatim: imageAccessibilityLabel))
                            .accessibilityAddTraits(.isImage)
                            .accessibilityFocused($heroFocused)
                        }
                    }
                }
                .ignoresSafeArea(edges: .all)

                if image == nil {
                    missingImage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: isWideLayout ? .bottomLeading : .bottom) {
                drawer
                    .padding(.horizontal, 16)
                    .padding(.bottom, bottomClearance + floatingBottomInset)
            }
        }
        .onChange(of: focusRestoreToken) { _, _ in
            heroFocused = true
            heroKeyboardFocused = true
        }
    }

    private var missingImage: some View {
        VStack(spacing: 12) {
            if isLoadingImage {
                ProgressView()
                    .accessibilityLabel("正在载入图片")
                Text("正在载入图片…")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("图片未缓存")
                    .foregroundStyle(.primary)
                Button(action: onRequestImage) {
                    Label("下载图片", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 2)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var currentContent: TodayDisplayContent {
        guard let latest = store.todayDisplayContent,
              latest.key == content.key
        else {
            return content
        }
        return latest
    }

    private var imageAccessibilityLabel: String {
        let content = currentContent
        var parts = [
            MobileLocalizedString.resolve("今日图片", locale: locale),
            content.title ?? MobileLocalizedString.resolve("来源未提供标题", locale: locale)
        ]
        if let copyright = content.copyright, !copyright.isEmpty {
            parts.append(copyright)
        }
        parts.append(TodayFormatting.sourceDate(content.sourceDate, locale: locale))
        if !content.isSourceDateToday {
            parts.append(MobileLocalizedString.resolve("最新来源日期", locale: locale))
            parts.append(TodayFormatting.marketName(content.market, locale: locale))
        }
        return TodayFormatting.list(parts, locale: locale)
    }
}

@MainActor
private struct TodayImageDetailDrawer: View {
    let content: TodayDisplayContent
    let store: MobileStore
    let isPreparingPreview: Bool
    let isDownloadingOriginal: Bool
    let historyItems: [MemoryGalleryItem]
    let onRefresh: () async -> Void
    let onToggleFavorite: () -> Void
    let onPreview: () -> Void
    let onRequestOriginal: () -> Void
    let onOpenTimeline: () -> Void
    let onOpenHistory: (MemoryGalleryItem) -> Void
    let onSearchTimeline: (String) -> Void
    let historyArtwork: (MemoryGalleryItem, CGFloat) -> AnyView
    @Binding var readingAnchor: String?
    @Binding var isExpanded: Bool
    let availableSize: CGSize
    let wideShellTabBarClearance: CGFloat
    let isWideLayout: Bool

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragTranslation: CGFloat?
    @State private var measuredHeaderHeight: CGFloat = 0

    private var animation: Animation? {
        reduceMotion ? nil : .interactiveSpring()
    }

    private var panelWidth: CGFloat {
        if isWideLayout {
            return min(460, max(340, availableSize.width * 0.43))
        }
        return max(0, availableSize.width - 32)
    }

    private var panelHorizontalInset: CGFloat {
        max(16, min(24, panelWidth * 0.05))
    }

    private var panelBottomInset: CGFloat { 12 }

    private var maximumHeight: CGFloat {
        max(0, availableSize.height - 12 - floatingBottomInset - wideShellTabBarClearance)
    }

    private var heights: TodayDrawerHeights {
        let summary = max(measuredHeaderHeight, 72) + panelBottomInset
        let preferred = isWideLayout || maximumHeight < 420
            ? maximumHeight : max(summary + 180, maximumHeight * 0.76)
        return TodayDrawerHeights(summary: summary, preferred: preferred, available: maximumHeight)
    }

    private var drawerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    var body: some View {
        MobileTodayDrawerViewport(
            heights: heights,
            bottomInset: panelBottomInset,
            isExpanded: isExpanded,
            dragTranslation: dragTranslation
        ) {
            panelHeader
        } summary: {
            summary
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, panelHorizontalInset)
                .padding(.bottom, 6)
        } details: {
            drawerBody
        }
        .frame(width: panelWidth)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
            guard !isExpanded, dragTranslation == nil else { return }
            measuredHeaderHeight = max(0, height - panelBottomInset)
        }
        .background { TodayGlassSurface(shape: drawerShape) }
        .clipShape(drawerShape)
        .contentShape(drawerShape)
        .animation(dragTranslation == nil ? animation : nil, value: dragTranslation == nil)
        // Bound the proposal, not the glass or its hit area.
        .frame(height: maximumHeight, alignment: .bottom)
    }

    private var drawerBody: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                summary
                TodayActionsView(
                    content: content,
                    isPreparingPreview: isPreparingPreview,
                    isDownloadingOriginal: isDownloadingOriginal,
                    onToggleFavorite: onToggleFavorite,
                    onPreview: onPreview,
                    onRequestOriginal: onRequestOriginal
                )

                if let credit = content.copyright, !credit.isEmpty {
                    Text(verbatim: credit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Divider()
                TodayStoryView(content: content, showsQuickFact: isExpanded, onSearch: onSearchTimeline)
                Button {
                    onSearchTimeline(content.title ?? "")
                } label: {
                    Label("在时光中查找", systemImage: "magnifyingglass")
                }
                CopyDaybreakLinkButton(occurrence: content.occurrence)
                Button(action: onOpenTimeline) {
                    Label("查看时光", systemImage: "calendar")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("切换到时光并选中这张图片的来源日期")

                if !historyItems.isEmpty {
                    Divider()
                    MemoryStackView(
                        items: historyItems,
                        title: "历史上的今天",
                        artwork: historyArtwork,
                        onOpen: onOpenHistory
                    )
                }
            }
            .padding(.top, panelBottomInset)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, panelHorizontalInset)
        }
        .refreshable { await onRefresh() }
        .scrollIndicators(.visible)
        .scrollPosition(id: $readingAnchor, anchor: .top)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .contentMargins(.trailing, 4, for: .scrollIndicators)
        .frame(width: panelWidth)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title = content.title {
                TimelineSearchText(title, style: .headline, weight: .semibold, search: onSearchTimeline)
            } else {
                Text("来源未提供标题").font(.headline)
            }
            let date = TodayFormatting.sourceDate(content.sourceDate, locale: locale)
            let market = TimelinePresentation.marketShortName(for: content.market, in: locale)
            Text(verbatim: "\(date) · \(market)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !isExpanded,
               let fact = TodaySourceQuickFact.text(from: content.storyMatch, occurrence: content.occurrence) {
                TodaySourceQuickFactView(text: fact, compact: true)
                    .padding(.top, 4)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var panelHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(.secondary)
                .frame(width: 42, height: 5)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, panelHorizontalInset)
        .padding(.top, 9)
        .padding(.bottom, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(drawerDragGesture)
        .focusable()
        .onKeyPress(keys: [.space, .return]) { _ in
            toggleDrawer()
            return .handled
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityLabel(isExpanded ? Text("收起今日介绍") : Text("展开今日介绍"))
        .accessibilityValue(isExpanded ? Text("已展开") : Text("已收起"))
        .accessibilityHint(isExpanded ? Text("收起今日介绍") : Text("展开今日介绍"))
        .accessibilityAction { toggleDrawer() }
    }

    private func toggleDrawer() {
        withAnimation(animation) { isExpanded.toggle() }
    }

    private var drawerDragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragTranslation) { value, translation, transaction in
                let delta = value.translation.height
                guard translation != nil || (abs(delta) > 8 && abs(delta) > abs(value.translation.width)) else {
                    return
                }
                transaction.animation = nil
                translation = delta
            }
            .onEnded { value in
                let translation = value.translation
                let isVerticalDrag = abs(translation.height) > 8
                    && abs(translation.height) > abs(translation.width)
                guard isVerticalDrag || dragTranslation != nil else {
                    if max(abs(translation.height), abs(translation.width)) <= 8 {
                        toggleDrawer()
                    }
                    return
                }
                withAnimation(animation) {
                    isExpanded = heights.settlesExpanded(
                        isExpanded: isExpanded,
                        predictedTranslation: value.predictedEndTranslation.height
                    )
                }
            }
    }
}

/// At rest the header determines the height in the same layout pass, even
/// before the first measurement or when the story arrives after the photo.
struct MobileTodayDrawerViewport<Header: View, Summary: View, Details: View>: View {
    let heights: TodayDrawerHeights
    let bottomInset: CGFloat
    let isExpanded: Bool
    let dragTranslation: CGFloat?
    @ViewBuilder let header: () -> Header
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let details: () -> Details

    var body: some View {
        let revealing = isExpanded || dragTranslation != nil
        let visibleHeight = heights.height(isExpanded: isExpanded, translation: dragTranslation ?? 0)
        VStack(alignment: .leading, spacing: 0) {
            header().fixedSize(horizontal: false, vertical: true)
            if revealing {
                details()
                    .allowsHitTesting(isExpanded && dragTranslation == nil)
                    .accessibilityHidden(!isExpanded)
            } else {
                ViewThatFits(in: .vertical) {
                    summary().fixedSize(horizontal: false, vertical: true)
                    ScrollView { summary() }
                }
                .layoutPriority(1)
            }
        }
        .padding(.bottom, bottomInset)
        // Keep the expanded scroll viewport fixed while dragging. Never use
        // a cached height to clip the resting summary.
        .frame(height: revealing ? heights.expanded : nil, alignment: .top)
        .frame(height: revealing ? visibleHeight : nil, alignment: .top)
    }
}

@MainActor
struct TodayImageDetailToolbar: ToolbarContent {
    let isStatusEnabled: Bool
    let statusNeedsAttention: Bool
    let isRefreshing: Bool
    let onShowStatus: () -> Void
    let onRefresh: () -> Void

    var body: some ToolbarContent {
        if #available(iOS 27.1, *) {
            title.axisBehavior(.horizontalOnly)
            actions.axisBehavior(.verticalPreferred)
        } else {
            title
            actions
        }
    }

    private var title: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Text("今日")
                .font(.title2.bold())
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .fixedSize(horizontal: true, vertical: false)
                .background { TodayGlassSurface(shape: Capsule()) }
                .accessibilityAddTraits(.isHeader)
        }
        .sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: onShowStatus) {
                Label("状态", systemImage: statusNeedsAttention ? "exclamationmark.circle" : "info.circle")
            }
            .accessibilityHint(
                statusNeedsAttention
                    ? Text("更新需要留意，打开状态查看详情")
                    : Text("显示今日图片的获取、缓存与来源详情")
            )
            .disabled(!isStatusEnabled)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: onRefresh) {
                Label("刷新", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: isRefreshing)
            }
            .accessibilityLabel(isRefreshing ? Text("正在刷新") : Text("刷新"))
            .accessibilityHint(Text("重新获取所选地区的今日图片与来源介绍"))
            .disabled(isRefreshing)
            .keyboardShortcut("r", modifiers: .command)
        }
    }
}

@MainActor
private struct TodayGlassSurface<SurfaceShape: Shape>: View {
    let shape: SurfaceShape

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var accessibilityContrast

    var body: some View {
        if reduceTransparency || accessibilityContrast == .increased {
            shape
                .fill(Color(uiColor: .secondarySystemBackground))
                .overlay {
                    shape.stroke(
                        accessibilityContrast == .increased
                            ? Color.primary
                            : Color(uiColor: .separator),
                        lineWidth: 1
                    )
                }
        } else if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
    }
}
