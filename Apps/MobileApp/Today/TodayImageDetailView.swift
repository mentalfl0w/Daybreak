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
    let historyArtwork: (MemoryGalleryItem, CGFloat) -> AnyView

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.wideShellTabBarClearance) private var tabBarClearance
    @SceneStorage("today.drawer.expanded") private var isDetailsExpanded = false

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
                historyArtwork: historyArtwork,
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
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .frame(
                                    width: backgroundGeometry.size.width,
                                    height: backgroundGeometry.size.height
                                )
                                .clipped()
                                .accessibilityLabel(Text(verbatim: imageAccessibilityLabel))
                                .accessibilityAddTraits(.isImage)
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
    let historyArtwork: (MemoryGalleryItem, CGFloat) -> AnyView
    @Binding var isExpanded: Bool
    let availableSize: CGSize
    let wideShellTabBarClearance: CGFloat
    let isWideLayout: Bool

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var draggedHeight: CGFloat?
    @State private var measuredHeaderHeight: CGFloat = 0

    private var animation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.3, dampingFraction: 0.8)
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

    private var collapsedHeight: CGFloat {
        min(maximumHeight, max(measuredHeaderHeight, 72) + panelBottomInset)
    }

    private var expandedHeight: CGFloat {
        if isWideLayout || maximumHeight < 420 { return maximumHeight }
        return min(maximumHeight, max(collapsedHeight + 180, maximumHeight * 0.76))
    }

    private var restingHeight: CGFloat {
        isExpanded ? expandedHeight : collapsedHeight
    }

    private var drawerHeight: CGFloat {
        draggedHeight ?? restingHeight
    }

    private var drawerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    var body: some View {
        let compactHeader = isExpanded && maximumHeight - collapsedHeight < 140
        // Keep the scroll viewport at its final size. Dragging reveals the
        // existing layout instead of reflowing the story at each touch sample.
        VStack(alignment: .leading, spacing: 0) {
            panelHeader(compact: compactHeader)
                .fixedSize(horizontal: false, vertical: true)

            drawerBody(compactHeader: compactHeader)
                .opacity(drawerHeight > collapsedHeight || isExpanded ? 1 : 0)
                .allowsHitTesting(isExpanded && draggedHeight == nil)
                .accessibilityHidden(!isExpanded)
        }
        .padding(.bottom, panelBottomInset)
        .frame(width: panelWidth, height: expandedHeight, alignment: .topLeading)
        .frame(height: drawerHeight, alignment: .top)
        .background { TodayGlassSurface(shape: drawerShape) }
        .clipShape(drawerShape)
        .contentShape(drawerShape)
        .animation(draggedHeight == nil ? animation : nil, value: draggedHeight == nil)
        .onPreferenceChange(TodayImageDetailDrawerHeaderHeightPreferenceKey.self) { height in
            guard abs(height - measuredHeaderHeight) > 0.5 else { return }
            measuredHeaderHeight = height
        }
    }

    private func drawerBody(compactHeader: Bool) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                if compactHeader { summary }
                TodayStoryView(content: content)

                TodayActionsView(
                    content: content,
                    isPreparingPreview: isPreparingPreview,
                    isDownloadingOriginal: isDownloadingOriginal,
                    onToggleFavorite: onToggleFavorite,
                    onPreview: onPreview,
                    onRequestOriginal: onRequestOriginal,
                    onOpenTimeline: onOpenTimeline
                )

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
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .contentMargins(.trailing, 4, for: .scrollIndicators)
        .frame(width: panelWidth)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: content.title ?? MobileLocalizedString.resolve("来源未提供标题", locale: locale))
                .font(.headline)
            Text(verbatim: TodayFormatting.sourceDate(content.sourceDate, locale: locale))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func panelHeader(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(.secondary)
                .frame(width: 42, height: 5)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

            if !compact {
                summary.lineLimit(2)
            }
        }
        .padding(.horizontal, panelHorizontalInset)
        .padding(.top, 9)
        .padding(.bottom, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(drawerDragGesture)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityLabel(Text("收起今日介绍"), isEnabled: compact)
        .accessibilityHint(isExpanded ? Text("收起今日介绍") : Text("展开今日介绍"))
        .accessibilityAction {
            withAnimation(animation) { isExpanded.toggle() }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TodayImageDetailDrawerHeaderHeightPreferenceKey.self,
                    value: compact ? measuredHeaderHeight : proxy.size.height
                )
            }
        }
    }

    private var drawerDragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($draggedHeight) { value, height, transaction in
                let delta = value.translation.height
                guard height != nil || (abs(delta) > 8 && abs(delta) > abs(value.translation.width)) else {
                    return
                }
                transaction.animation = nil
                height = min(expandedHeight, max(collapsedHeight, restingHeight - delta))
            }
            .onEnded { value in
                let translation = value.translation
                let isVerticalDrag = abs(translation.height) > 8
                    && abs(translation.height) > abs(translation.width)
                guard isVerticalDrag else {
                    withAnimation(animation) {
                        if max(abs(translation.height), abs(translation.width)) <= 8 {
                            isExpanded.toggle()
                        }
                    }
                    return
                }

                let projectedHeight = restingHeight - value.predictedEndTranslation.height
                let midpoint = (collapsedHeight + expandedHeight) / 2

                withAnimation(animation) {
                    isExpanded = projectedHeight >= midpoint
                }
            }
    }
}

private struct TodayImageDetailDrawerHeaderHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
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
