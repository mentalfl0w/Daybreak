import AppKit
import DaybreakCore
import SwiftUI

struct MacTodayPhotoButton: View {
    let image: NSImage
    let open: () -> Void

    var body: some View {
        GeometryReader { geometry in
            Button(action: open) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()
            .onKeyPress(.space) { open(); return .handled }
            .accessibilityLabel("查看完整照片")
        }
    }
}

/// Today keeps the source photograph primary and fills the available content
/// viewport with a cropped panorama. Wide windows place its metadata and
/// controls in a left-side floating panel; compact windows move that panel
/// to the bottom. The daily story and history remain in the vertical scroll
/// area, while the window toolbar stays fixed. macOS 26 uses Liquid Glass;
/// older systems use system material, and accessibility settings can make the
/// panel fully opaque or suppress its collapse animation.
struct TodayView: View {
    let model: AppModel
    var library: LibraryModel? = nil
    var recap: RecapScreenModel? = nil
    @Binding var isInformationPanelExpanded: Bool
    @Binding var readingAnchor: String?
    let onOpenHistory: (MemoryGalleryItem) -> Void
    let onSearchTimeline: (String) -> Void
    @State private var overwriteCandidate: WallpaperGuardInfo?
    @State private var isShowingStatusDetails = false
    @State private var historyItems: [MemoryGalleryItem] = []
    @State private var historyArtworkURLs: [WallpaperID: URL] = [:]
    @State private var historySourceKey: String?
    @State private var viewedPhoto: MemoryGalleryItem?
    @State private var viewedPayload: TodayPayload?
    @State private var openingImage: CGImage?
    @FocusState private var photoFocused: Bool
    @AccessibilityFocusState private var photoAccessibilityFocused: Bool
    @GestureState private var informationPanelDragOffset: CGFloat = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            bannerArea

            Group {
                if let payload = model.payload {
                    photoFirstContent(payload)
                } else if isLoadingWithoutContent {
                    loadingState
                } else {
                    emptyState
                }
            }
        }
        .navigationTitle("今日")
        .navigationSubtitle(Text(subtitle))
        .toolbar(removing: replacedTitle)
        .toolbar { toolbarContent }
        .daybreakActivity(
            occurrence: model.payload?.occurrence,
            active: viewedPhoto == nil && !model.isPreparingConsent
                && model.pendingWallpaperConfirmation == nil && !model.isApplyingWallpaper
                && overwriteCandidate == nil && !isShowingStatusDetails
        )
        .photoViewerOverlay(item: $viewedPhoto, onDismiss: {
            openingImage = nil
            viewedPayload = nil
            photoFocused = true
            photoAccessibilityFocused = true
        }) { item, close in
            FullPhotoViewer(
                items: [item],
                initial: item,
                urls: { id in
                    guard let payload = viewedPayload, payload.wallpaperID == id else {
                        return (thumbnail: nil, original: nil)
                    }
                    return (thumbnail: payload.thumbnailURL, original: payload.originalURL)
                },
                isFavorite: { recap?.isFavorite($0) ?? false },
                toggleFavorite: { id in Task { await library?.toggleFavorite(id) } },
                download: { id in
                    guard let payload = viewedPayload, payload.wallpaperID == id,
                          let library else { return }
                    if await library.downloadOriginal(for: payload),
                       let refreshed = await library.service.cachedPayload(
                           for: payload.key, wallpaperID: id
                       ) {
                        viewedPayload = refreshed
                    }
                },
                onSelect: { _ in },
                onClose: close,
                initialImage: openingImage
            )
        }
        .task { model.start() }
        .task(id: historyTaskIdentity) {
            await loadHistoryItems()
        }
        .onChange(of: model.payload?.key) { _, _ in
            isShowingStatusDetails = false
        }
        .alert(
            "确认覆盖当前壁纸？",
            isPresented: overwriteAlertBinding,
            presenting: overwriteCandidate
        ) { block in
            Button("取消", role: .cancel) {
                overwriteCandidate = nil
            }
            Button("确认覆盖", role: .destructive) {
                overwriteCandidate = nil
                model.confirmGuardOverwrite(
                    displayID: block.displayID,
                    observedImageURL: block.observedImageURL
                )
            }
        } message: { block in
            Text(
                "\(block.displayName)\n\n\(block.reason)\n\n当前壁纸：\(block.observedImageURL?.lastPathComponent ?? MacLocalizedString.resolve("无法读取", locale: WallpaperInterfaceLocale.current))\n将替换为：\(block.desiredImageURL?.lastPathComponent ?? MacLocalizedString.resolve("目标壁纸", locale: WallpaperInterfaceLocale.current))\n\n仅修改当前可访问的桌面；如果当前壁纸已经变化，写入会被拒绝。"
            )
        }
        .environment(\.daybreakActivitySuppressed,
                     overwriteCandidate != nil || isShowingStatusDetails
                     || model.isPreparingConsent || model.pendingWallpaperConfirmation != nil
                     || model.isApplyingWallpaper)
    }

    private var overwriteAlertBinding: Binding<Bool> {
        Binding(
            get: { overwriteCandidate != nil },
            set: { newValue in
                if !newValue { overwriteCandidate = nil }
            }
        )
    }

    // MARK: Toolbar

    // Keep the window title for the Window menu, replacing only its visual item.
    private var replacedTitle: ToolbarDefaultItemKind? {
        if #available(macOS 15.0, *), model.payload != nil { return .title }
        return nil
    }

    private var photoHeading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("今日").font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if replacedTitle != nil {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .navigation) {
                    photoHeading
                }
                .sharedBackgroundVisibility(.visible)
            } else {
                ToolbarItem(placement: .navigation) {
                    photoInformationSurface { photoHeading.padding(.vertical, 2) }
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.refreshNow()
            } label: {
                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在刷新")
                } else {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
            .disabled(model.isRefreshing)
            .help("重新获取当前地区的今日图片与介绍（⌘R）")
        }
    }

    private var subtitle: String {
        var parts = [model.marketChoice.displayName(in: locale)]
        if model.payload == nil {
            parts.append(model.statusTitle)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Banner area

    @ViewBuilder
    private var bannerArea: some View {
        if model.errorBanner != nil
            || (model.wallpaperError?.isEmpty == false) {
            VStack(alignment: .leading, spacing: 12) {
                if let error = model.errorBanner {
                    errorBanner(error)
                }
                if let wallpaperError = model.wallpaperError,
                   !wallpaperError.isEmpty {
                    wallpaperAutomationBanner(wallpaperError)
                }
            }
            .frame(maxWidth: 1480, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Content

    private func photoFirstContent(_ payload: TodayPayload) -> some View {
        GeometryReader { geometry in
            photoStage(
                image: model.heroImage,
                payload: payload,
                height: max(geometry.size.height, 1)
            )
        }
    }

    @ViewBuilder
    private func panelContent(for payload: TodayPayload) -> some View {
        photoOperations(for: payload)
            .id("operations")
        if !model.guardBlocks.isEmpty { guardBlocksCard }
        if let copyright = payload.copyright, !copyright.isEmpty {
            Text(verbatim: copyright)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        Divider()
        storySection(for: payload)
            .id("story")
        Button {
            onSearchTimeline(payload.title ?? "")
        } label: {
            Label("在时光中查找", systemImage: "magnifyingglass")
        }
        .disabled(library == nil)
        if historySourceKey == payload.key.description, !historyItems.isEmpty {
            MemoryStackView(
                items: historyItems,
                title: "历史上的今天",
                artwork: { item, maxPixelSize in
                    AnyView(TodayMemoryStackArtwork(
                        url: historyArtworkURLs[item.wallpaperID],
                        maxPixelSize: maxPixelSize
                    ))
                },
                onOpen: { item in
                    if item.occurrenceID != nil { onOpenHistory(item) }
                }
            )
            .id("history")
        }
    }

    private var historyTaskIdentity: String {
        "\(model.service == nil)-\(model.payload?.key.description ?? "none")-\(model.syncDataRevision)"
    }

    private func loadHistoryItems() async {
        guard let service = model.service, let payload = model.payload else {
            historyItems = []
            historyArtworkURLs = [:]
            historySourceKey = nil
            return
        }

        let snapshot = await service.repository.snapshot()
        guard !Task.isCancelled, model.payload?.key == payload.key else { return }

        let occurrences = GalleryOccurrenceSelector.onThisDay(
            snapshot.occurrences,
            sourceDate: payload.sourceDate,
            preferredMarket: payload.market
        )
        let missingAssetIDs = Set(snapshot.missingAssets.map(\.id))
        let repositoryRoot = service.repository.directory.standardizedFileURL
        let repositoryPath = repositoryRoot.path.hasSuffix("/")
            ? repositoryRoot.path
            : repositoryRoot.path + "/"
        var artworkURLs: [WallpaperID: URL] = [:]

        for occurrence in occurrences {
            guard let asset = [AssetKind.original, .thumbnail]
                .compactMap({ snapshot.asset(kind: $0, for: occurrence.wallpaperID) })
                .first(where: { !missingAssetIDs.contains($0.id) })
            else { continue }
            let url = repositoryRoot
                .appendingPathComponent(asset.relativePath)
                .standardizedFileURL
            guard url.path.hasPrefix(repositoryPath) else { continue }
            artworkURLs[occurrence.wallpaperID] = url
        }

        historyItems = occurrences.map { occurrence in
            MemoryGalleryItem(
                id: occurrence.id.description,
                occurrenceID: occurrence.id,
                wallpaperID: occurrence.wallpaperID,
                dateText: historyDateText(for: occurrence.localDate),
                title: snapshot.metadata(for: occurrence.id)?.title
                    ?? snapshot.wallpapers.first {
                        $0.wallpaperID == occurrence.wallpaperID
                    }?.canonicalTitle,
                sourceText: LocalePresentation.marketName(
                    for: occurrence.market,
                    in: locale
                ),
                isFavorite: snapshot.favoriteWallpaperIDs.contains(occurrence.wallpaperID)
            )
        }
        historyArtworkURLs = artworkURLs
        historySourceKey = payload.key.description
    }

    private func historyDateText(for date: LocalDate) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var components = DateComponents()
        components.year = date.year
        components.month = date.month
        components.day = date.day
        guard let instant = calendar.date(from: components) else {
            return date.iso8601
        }
        var style = Date.FormatStyle.dateTime
            .weekday(.wide)
            .year()
            .month(.wide)
            .day()
        style.locale = locale
        style.timeZone = calendar.timeZone
        return instant.formatted(style)
    }

    // MARK: Hero

    private func photoStage(
        image: NSImage?,
        payload: TodayPayload,
        height: CGFloat
    ) -> some View {
        GeometryReader { geometry in
            let usableHeight = max(0, height - 32)
            let wide = geometry.size.width >= 800 && !dynamicTypeSize.isAccessibilitySize
            let heights = TodayDrawerHeights(
                summary: max(94, panelSummaryHeight + 56),
                preferred: wide ? usableHeight : usableHeight * 0.82,
                available: usableHeight
            )
            let panelWidth = wide
                ? min(460, max(340, geometry.size.width * 0.40))
                : min(max(geometry.size.width - 32, 0), 640)

            ZStack(alignment: wide ? .bottomLeading : .bottom) {
                if let image {
                    MacTodayPhotoButton(image: image) {
                        viewedPayload = payload
                        openingImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                        viewedPhoto = MemoryGalleryItem(
                            id: payload.key.description,
                            occurrenceID: payload.key,
                            wallpaperID: payload.wallpaperID,
                            dateText: payload.sourceDate.iso8601,
                            title: payload.title,
                            sourceText: LocalePresentation.marketName(for: payload.market, in: locale),
                            isFavorite: recap?.isFavorite(payload.wallpaperID) ?? false
                        )
                    }
                    .focused($photoFocused)
                    .accessibilityFocused($photoAccessibilityFocused)
                    .ignoresSafeArea(.container, edges: .top)
                } else {
                    placeholderStage(for: payload, height: height)
                }

                photoInformationPanel(for: payload, heights: heights)
                .frame(width: panelWidth)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(width: geometry.size.width, height: height)
            .overlay(alignment: .topTrailing) {
                statusBadge(for: payload)
                    .padding(14)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private func photoInformationPanel(for payload: TodayPayload, heights: TodayDrawerHeights) -> some View {
        let scrollSummary = isInformationPanelExpanded && heights.expanded - heights.collapsed < 140
        // Insets, handle, divider and the stack's gaps. In short windows the title scrolls with the body.
        let chromeHeight: CGFloat = 20 + 28 + 1 + (scrollSummary ? 16 : 24 + expandedTitleHeight)
        let stops = TodayDrawerHeights(summary: heights.collapsed,
                                      preferred: chromeHeight + panelBodyHeight,
                                      available: heights.expanded)
        let height = stops.height(isExpanded: isInformationPanelExpanded, translation: informationPanelDragOffset)
        return photoInformationSurface {
            VStack(alignment: .leading, spacing: 8) {
                Button { settleInformationPanel(to: !isInformationPanelExpanded) } label: {
                    Capsule()
                        .fill(Color.primary.opacity(0.28))
                        .frame(width: 36, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("拖动手柄调整图片信息面板；单击切换展开状态")
                .accessibilityLabel("图片信息面板")
                .accessibilityValue(Text(isInformationPanelExpanded ? "已展开" : "已收起"))
                .accessibilityHint(Text("拖动手柄调整高度；按空格或回车切换展开或收起。"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment:
                        settleInformationPanel(to: true)
                    case .decrement:
                        settleInformationPanel(to: false)
                    default:
                        break
                    }
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 4, coordinateSpace: .global)
                        .updating($informationPanelDragOffset) { value, translation, transaction in
                            transaction.animation = nil
                            translation = value.translation.height
                        }
                        .onEnded { value in
                            settleInformationPanel(to: stops.settlesExpanded(
                                isExpanded: isInformationPanelExpanded,
                                predictedTranslation: value.predictedEndTranslation.height
                            ))
                        }
                )

                if !scrollSummary {
                    photoMetadata(for: payload)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) {
                            expandedTitleHeight = ceil($0)
                            if !isInformationPanelExpanded { panelSummaryHeight = $0 }
                        }
                }

                if isInformationPanelExpanded || height > heights.collapsed {
                    Divider()
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 16) {
                            if scrollSummary { photoMetadata(for: payload) }
                            panelContent(for: payload)
                        }
                        .scrollTargetLayout()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 12)
                        .onGeometryChange(for: CGFloat.self, of: { ceil($0.size.height) }) { measured in
                            if measured > 0 { panelBodyHeight = measured }
                        }
                    }
                    .scrollPosition(id: $readingAnchor)
                    .frame(maxHeight: .infinity)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height, alignment: .top)
            .clipped()
        }
        .animation(reduceMotion || informationPanelDragOffset != 0 ? nil : .interactiveSpring(), value: informationPanelDragOffset == 0)
    }

    @State private var panelSummaryHeight: CGFloat = 0
    @State private var panelBodyHeight: CGFloat = .infinity
    @State private var expandedTitleHeight: CGFloat = 0

    private func photoMetadata(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineSearchText(
                payload.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current),
                style: .title2, weight: .semibold, search: onSearchTimeline
            )
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            sourceDateLabel(for: payload)
            if !isInformationPanelExpanded,
               let fact = TodaySourceQuickFact.text(from: payload.storyMatch, occurrence: payload.occurrence) {
                TodaySourceQuickFactView(text: fact, compact: true)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func photoInformationSurface<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if #available(macOS 26.0, *), !reduceTransparency, colorSchemeContrast != .increased {
            content()
                .glassEffect(.regular, in: shape)
        } else if reduceTransparency || colorSchemeContrast == .increased {
            content()
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.24), lineWidth: 1)
                }
        } else {
            content()
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                }
        }
    }

    private func settleInformationPanel(to expanded: Bool) {
        withAnimation(reduceMotion ? nil : .interactiveSpring()) {
            isInformationPanelExpanded = expanded
        }
    }

    private func placeholderStage(for payload: TodayPayload, height: CGFloat) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                VStack(spacing: 8) {
                    placeholderContent
                }
                .multilineTextAlignment(.center)
                .padding(24)
            }
            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.10))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var placeholderContent: some View {
        if model.isRefreshing || model.isDownloadingOriginal {
            ProgressView()
                .controlSize(.regular)
                .accessibilityLabel("正在载入图片")
            Text("正在载入图片…")
                .font(.callout.weight(.medium))
            Text("图片缓存就绪后在这里显示")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text("图片未缓存")
                .font(.callout.weight(.medium))
            Text("刷新或下载原图后显示")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func photoOperations(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    displayTargetControl
                    applyWallpaperButton
                    favoriteControl(for: payload)
                    PhotoMoreMenu(occurrence: payload.occurrence)
                }
                .fixedSize()
                TodayFlowLayout(spacing: 8, rowSpacing: 6) {
                    displayTargetControl
                    applyWallpaperButton
                    favoriteControl(for: payload).labelStyle(.iconOnly)
                    PhotoMoreMenu(occurrence: payload.occurrence)
                }
            }
            automationProgress

            if let status = model.wallpaperStatusMessage, !status.isEmpty {
                Label(compactWallpaperStatus(status), systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            downloadControl(for: payload)
        }
    }

    private func favoriteControl(for payload: TodayPayload) -> some View {
        let saved = recap?.isFavorite(payload.wallpaperID) == true
        let title: LocalizedStringKey = saved ? "取消收藏" : "收藏"
        return Button {
            Task { await library?.toggleFavorite(payload.wallpaperID) }
        } label: {
            Label(title, systemImage: saved ? "heart.fill" : "heart")
        }
        .help(Text(title))
        .disabled(library == nil)
    }

    @ViewBuilder
    private var displayTargetControl: some View {
        if model.displays.isEmpty {
            Label("未检测到显示器", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Color.primary.opacity(0.05),
                    in: Capsule()
                )
                .accessibilityLabel("未检测到显示器，无法应用壁纸")
        } else {
            HStack(spacing: 4) {
                Image(systemName: "display")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Picker("目标显示器", selection: displayBinding) {
                    ForEach(model.displays) { display in
                        Text(display.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .tag(Optional(display.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 160, alignment: .leading)
                .accessibilityLabel("目标显示器")
                .help("选择要写入的显示器")
            }
        }
    }

    private var applyWallpaperButton: some View {
        Button(action: model.beginApplyWallpaper) {
            Label("设为壁纸…", systemImage: "photo.on.rectangle")
        }
        .modifier(TodayPrimaryActionStyle())
        .controlSize(.regular)
        .fixedSize()
        .disabled(
            !model.canApplyWallpaper
                || model.isPreparingConsent
                || model.displays.isEmpty
                || model.pendingWallpaperConfirmation != nil
        )
        .help("打开一次确认并应用到当前桌面")
    }

    @ViewBuilder
    private var automationProgress: some View {
        if model.isPreparingConsent || model.isApplyingWallpaper || model.isUpdatingAutomation {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(automationProgressLabel)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }

    private var automationProgressLabel: String {
        if model.isApplyingWallpaper {
            return MacLocalizedString.resolve("正在写入壁纸…", locale: WallpaperInterfaceLocale.current)
        }
        if model.isUpdatingAutomation {
            return MacLocalizedString.resolve("正在更新自动同步…", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("正在准备确认…", locale: WallpaperInterfaceLocale.current)
    }

    private func sourceDateLabel(for payload: TodayPayload) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: historyDateText(for: payload.sourceDate))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let isToday = payload.isSourceDateToday, !isToday {
                Text(MacLocalizedString.resolve("最新来源日期", locale: WallpaperInterfaceLocale.current))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }


    @ViewBuilder
    private func downloadControl(for payload: TodayPayload) -> some View {
        if !payload.hasOriginal {
            HStack(spacing: 8) {
                Button(action: model.downloadOriginal) {
                    Label("下载原图", systemImage: "arrow.down.circle")
                }
                .modifier(TodaySecondaryActionStyle())
                .disabled(model.isDownloadingOriginal)

                if model.isDownloadingOriginal {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在下载原图")
                }
            }
        }
    }

    // MARK: Status details

    /// The photograph's original-image badge is also the single entry point
    /// for update, network, and cache state. The popover keeps those details
    /// out of the reading path while leaving them keyboard- and VoiceOver-reachable.
    private func statusBadge(for payload: TodayPayload) -> some View {
        Button {
            isShowingStatusDetails.toggle()
        } label: {
            TodayStatusBadge(
                text: imageBadgeLabel,
                statusColor: badgeStatusColor,
                isShowingDetails: isShowingStatusDetails
            )
        }
        .buttonStyle(.plain)
        .help("查看获取、壁纸与缓存详情")
        .accessibilityLabel(
            "\(imageBadgeLabel)，\(model.statusTitle)，\(model.sourceOriginLabel)"
        )
        .accessibilityHint("显示获取状态与缓存详情")
        .popover(isPresented: $isShowingStatusDetails, arrowEdge: .top) {
            statusDetails(for: payload)
                .padding(18)
                .frame(minWidth: 300, idealWidth: 360, maxWidth: 420)
        }
    }

    private var imageBadgeLabel: String {
        if model.originalImage != nil {
            return MacLocalizedString.resolve("原图", locale: WallpaperInterfaceLocale.current)
        }
        if model.heroImage != nil {
            return MacLocalizedString.resolve("预览图", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("图片未缓存", locale: WallpaperInterfaceLocale.current)
    }

    private func statusDetails(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("图片与获取状态", systemImage: "info.circle")

            statusSummary(for: payload)

            if let wallpaperStatus = model.wallpaperStatusMessage, !wallpaperStatus.isEmpty {
                Divider()
                    .opacity(0.6)
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader("壁纸状态", systemImage: "macwindow")
                    Text(wallpaperStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !model.warnings.isEmpty {
                Divider()
                    .opacity(0.6)
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader("获取提示", systemImage: "exclamationmark.bubble")
                    ForEach(model.warnings, id: \.self) { warning in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                                .foregroundStyle(.tertiary)
                            Text(warning)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if hasCacheDetails(for: payload) {
                Divider()
                    .opacity(0.6)
                cacheDetailRows(for: payload)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func compactWallpaperStatus(_ message: String) -> String {
        let locale = WallpaperInterfaceLocale.current

        if message.hasPrefix(MacLocalizedString.resolve("自动同步目标已更新；已断开的自动目标也会在重新接入时使用新图。将在下次 Space 切换、显示器变化、唤醒，或鼠标进入另一台显示器时应用。", locale: locale)) {
            return MacLocalizedString.resolve("自动同步目标已更新", locale: locale)
        }
        if message == MacLocalizedString.resolve("自动同步已开启，并会在重新启动后继续。已立即检查当前可访问的桌面，并按写入策略应用目标；遇到未知壁纸或手动保护时会暂停并等待确认。之后的内容更新、Space 切换、显示器变化、唤醒，或鼠标进入另一台显示器时会继续检查。未激活的 Space 不会立即更新。", locale: locale) {
            return MacLocalizedString.resolve("自动同步已开启", locale: locale)
        }
        if message == MacLocalizedString.resolve("已更新所选显示器的当前桌面壁纸。", locale: locale)
            || message == MacLocalizedString.resolve("已按确认覆盖当前壁纸。", locale: locale) {
            return MacLocalizedString.resolve("已应用到所选显示器", locale: locale)
        }
        if message == MacLocalizedString.resolve("自动覆盖已开启。自动同步运行时，遇到未知壁纸也会替换当前可访问的桌面，不再逐台确认；手动保护的显示器仍会保留。", locale: locale) {
            return MacLocalizedString.resolve("自动覆盖已开启", locale: locale)
        }
        if message == MacLocalizedString.resolve("自动覆盖已关闭。遇到未知壁纸时会暂停，并等待你按显示器确认。", locale: locale) {
            return MacLocalizedString.resolve("自动覆盖已关闭", locale: locale)
        }
        if message == MacLocalizedString.resolve("自动同步已关闭；不会继续修改壁纸。", locale: locale)
            || message == MacLocalizedString.resolve("自动同步已关闭；清理旧目标失败，下次开启时会重新设置。", locale: locale) {
            return MacLocalizedString.resolve("自动同步已关闭", locale: locale)
        }

        return message
    }

    private func cacheDetailRows(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("缓存与记录")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if let cachedAt = payload.cachedAt {
                Text("本地记录时间：\(StatusFormatter.dateTime(cachedAt, locale: locale))")
            }
            if let storage = model.storageSummary {
                Text("本地图片缓存：\(storage)")
            }
            HStack(spacing: 12) {
                Label(
                    payload.hasThumbnail ? MacLocalizedString.resolve("缩略图已缓存", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("缩略图未缓存", locale: WallpaperInterfaceLocale.current),
                    systemImage: payload.hasThumbnail ? "checkmark.circle" : "circle.dashed"
                )
                Label(
                    payload.hasOriginal ? MacLocalizedString.resolve("原图已缓存", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("原图未缓存", locale: WallpaperInterfaceLocale.current),
                    systemImage: payload.hasOriginal ? "checkmark.circle" : "circle.dashed"
                )
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func hasCacheDetails(for payload: TodayPayload) -> Bool {
        payload.cachedAt != nil
            || model.storageSummary != nil
            || payload.hasThumbnail
            || payload.hasOriginal
    }

    private func statusSummary(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(model.statusTitle)
                    .font(.callout.weight(.medium))
                Text("·")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(model.sourceOriginLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
            }
            if let lastUpdated = model.lastUpdated {
                Text("最近成功获取：\(StatusFormatter.dateTime(lastUpdated, locale: locale))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if let cachedAt = payload.cachedAt {
                Text("本地记录：\(StatusFormatter.dateTime(cachedAt, locale: locale))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusColor: Color {
        switch model.loadState {
        case .ready, .refreshing: return .green
        case .offline: return .orange
        case .failed: return .red
        case .empty, .idle, .loadingCache: return .secondary
        }
    }

    /// The badge always sits on a dark capsule, in both appearances. Neutral
    /// `.secondary` would be too dark there in light mode, so use a fixed gray.
    private var badgeStatusColor: Color {
        switch model.loadState {
        case .empty, .idle, .loadingCache: return .gray
        case .ready, .refreshing, .offline, .failed: return statusColor
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(
                    Color.primary.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func storySection(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("每日介绍")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            switch model.storyPanel ?? .notFetched {
            case .available(let story):
                storyAvailable(story, for: payload)
            case .unavailable(let reason, _, let headline, let copyright, let sourceURL):
                Text("该地区暂无可用介绍")
                    .font(.callout.weight(.semibold))
                Text(StoryCopy.unavailableReason(reason))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let headline = distinctStoryText(headline, from: payload.title) {
                    TimelineSearchText(headline, style: .callout, search: onSearchTimeline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let copyright = distinctStoryText(copyright, from: payload.copyright) {
                    storyMetadata("版权：\(copyright)")
                }
                if let sourceURL {
                    SourceLink(destination: sourceURL, label: Text("查看来源页面"))
                        .font(.caption)
                }
            case .unmatched(let hasCandidates):
                Text(hasCandidates ? MacLocalizedString.resolve("无法确认介绍属于这张图片", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("未取得当日介绍", locale: WallpaperInterfaceLocale.current))
                    .font(.callout.weight(.semibold))
            case .notFetched:
                Text("尚未获取当日介绍")
                    .font(.callout.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private func storyAvailable(_ story: StoryText, for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let heading = distinctStoryHeading(story, from: payload.title) {
                TimelineSearchText(heading, style: .title3, weight: .semibold, search: onSearchTimeline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isInformationPanelExpanded,
               let fact = TodaySourceQuickFact.text(from: payload.storyMatch, occurrence: payload.occurrence) {
                TodaySourceQuickFactView(text: fact, compact: false)
            }

            if let body = story.body, !body.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(body.components(separatedBy: "\n\n").enumerated()), id: \.offset) { index, paragraph in
                        TimelineSearchText(paragraph, style: .body, search: onSearchTimeline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .id("story-paragraph-\(index)")
                    }
                }
                .scrollTargetLayout()
            }

            if let copyright = distinctStoryText(story.copyright, from: payload.copyright) {
                storyMetadata("版权：\(copyright)")
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    storySourceLink(story.sourceURL)
                    Spacer(minLength: 8)
                    storyFetchedLabel(story)
                }
                VStack(alignment: .leading, spacing: 5) {
                    storySourceLink(story.sourceURL)
                    storyFetchedLabel(story)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func distinctStoryHeading(_ story: StoryText, from photoTitle: String?) -> String? {
        distinctStoryText(story.headline, from: photoTitle)
            ?? distinctStoryText(story.title, from: photoTitle)
    }

    private func distinctStoryText(_ text: String?, from photoText: String?) -> String? {
        guard let text else { return nil }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return nil }
        guard let photoText else { return text }

        let trimmedPhotoText = photoText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPhotoText.isEmpty else { return text }
        return trimmedText.compare(
            trimmedPhotoText,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        ) == .orderedSame ? nil : text
    }

    @ViewBuilder
    private func storySourceLink(_ url: URL?) -> some View {
        if let url {
            SourceLink(destination: url, label: Text("查看原文"))
                .font(.caption)
        }
    }

    private func storyFetchedLabel(_ story: StoryText) -> some View {
        Text(StoryCopy.provenance(localeTag: story.locale, fetchedAt: story.fetchedAt, in: locale))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func storyMetadata(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var guardBlocksCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("等待确认的显示器", systemImage: "exclamationmark.shield")

            Text("这些显示器当前是未知或受手动保护的壁纸。只有确认后才会覆盖；系统未返回当前壁纸时无法按图片确认。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(model.guardBlocks) { block in
                VStack(alignment: .leading, spacing: 4) {
                    Text(block.displayName)
                        .font(.callout.weight(.medium))
                    Text(block.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = block.observedImageURL {
                        Text("当前壁纸：\(url.lastPathComponent)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else {
                        Text("系统没有返回当前壁纸，无法按图片确认覆盖。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if block.canConfirm {
                        Button("确认覆盖…") {
                            overwriteCandidate = block
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(model.isApplyingWallpaper)
                        .accessibilityLabel("确认覆盖 \(block.displayName) 的当前壁纸")
                    }
                }
                if block.id != model.guardBlocks.last?.id {
                    Divider()
                        .opacity(0.6)
                }
            }
        }
        .modifier(TodayWarningCardStyle(padding: 16))
    }


    private var displayBinding: Binding<DesktopDisplayID?> {
        Binding(
            get: { model.selectedDisplayID },
            set: { model.selectDisplay($0) }
        )
    }

    // MARK: States and banners

    private var isLoadingWithoutContent: Bool {
        switch model.loadState {
        case .idle, .loadingCache, .refreshing:
            return true
        case .empty, .ready, .offline, .failed:
            return false
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text("正在载入今日照片…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有可显示的今日内容", systemImage: "sunrise")
        } description: {
            Text("本机暂无这一天的照片。请联网后刷新。")
        } actions: {
            Button("刷新今日", action: model.retry)
                .modifier(TodayPrimaryActionStyle())
                .controlSize(.large)
                .disabled(model.isRefreshing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("重试", action: model.retry)
                .disabled(model.isRefreshing)
        }
        .modifier(TodayWarningCardStyle(padding: 14))
    }

    private func wallpaperAutomationBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("壁纸状态")
                    .font(.callout.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                if model.requiresDisableRetry {
                    Text("本次会话已停止自动写入，但保存的设置可能仍为自动同步；重新启动后可能恢复。请重试关闭。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if model.requiresDisableRetry {
                Button("重试关闭") {
                    model.setAutoSync(false)
                }
                .disabled(model.isUpdatingAutomation)
            }
        }
        .modifier(TodayWarningCardStyle(padding: 14))
    }
}

@MainActor
private struct TodayMemoryStackArtwork: View {
    let url: URL?
    let maxPixelSize: CGFloat

    @State private var image: NSImage?
    private static let imageLoader = ImageAssetLoader()

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    GeometryReader { proxy in
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .clipped()
            .task(id: taskIdentity) {
                guard let url else {
                    image = nil
                    return
                }
                let decoded = try? await Self.imageLoader.image(
                    at: url,
                    maxPixelSize: Int(maxPixelSize.rounded(.up))
                )
                guard !Task.isCancelled else { return }
                image = decoded?.image
            }
            .accessibilityHidden(true)
    }

    private var taskIdentity: String {
        "\(url?.path ?? "missing")-\(Int(maxPixelSize.rounded(.up)))"
    }
}

// MARK: - Visual system

private enum TodayMetrics {
    static let cardRadius: CGFloat = 18
}

private struct TodayWarningCardStyle: ViewModifier {
    var padding: CGFloat = 18

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: TodayMetrics.cardRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                shape.fill(Color.orange.opacity(0.10))
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.10), radius: 16, x: 0, y: 6)
    }
}

/// Clickable floating badge on the photograph. It is the single entry point
/// for original-image state and the update/network/cache popover. Liquid Glass
/// keeps the photo visible through the badge on macOS 26; a dark capsule
/// guarantees contrast on older systems and when Reduce Transparency is enabled.
private struct TodayStatusBadge: View {
    let text: String
    let statusColor: Color
    let isShowingDetails: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            label
                .foregroundStyle(.white)
                .glassEffect(.regular.tint(.black.opacity(0.32)), in: Capsule())
        } else {
            label
                .foregroundStyle(.white)
                .background(.black.opacity(0.75), in: Capsule())
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                }
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.semibold))
            Image(systemName: isShowingDetails ? "chevron.up" : "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .opacity(0.85)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .contentShape(Capsule())
    }
}

/// Left-aligned wrapping row for wallpaper controls. Each control keeps its
/// intrinsic size; rows wrap only when the available width cannot fit the next
/// control, so narrow windows never clip a selector or button. Controls of
/// differing intrinsic height (for example a display picker next to a
/// bordered button) are vertically centered within their row so the row
/// reads as one baseline.
private struct TodayFlowLayout: Layout {
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 8

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Groups subviews into rows using intrinsic sizes. The first pass records
    /// each row's used width and tallest control so placement can center every
    /// control on the row's vertical midpoint.
    private func wrappedRows(for subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        var leading: CGFloat = 0

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.indices.isEmpty, leading + size.width > maxWidth {
                rows.append(current)
                current = Row()
                leading = 0
            }
            current.indices.append(index)
            current.width = max(current.width, leading + size.width)
            current.height = max(current.height, size.height)
            leading += size.width + spacing
        }

        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let wrapped = wrappedRows(for: subviews, maxWidth: maxWidth)
        guard !wrapped.isEmpty else {
            return .zero
        }

        let widest = wrapped.map(\.width).max() ?? 0
        let totalHeight = wrapped.reduce(0) { $0 + $1.height }
            + rowSpacing * CGFloat(wrapped.count - 1)

        return CGSize(width: min(widest, maxWidth), height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var y = bounds.minY

        for row in wrappedRows(for: subviews, maxWidth: bounds.width) {
            var leading = bounds.minX
            let centerY = y + row.height / 2

            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: leading, y: centerY),
                    anchor: .leading,
                    proposal: ProposedViewSize(size)
                )
                leading += size.width + spacing
            }

            y += row.height + rowSpacing
        }
    }
}

// MARK: - Action styles

private struct TodayPrimaryActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct TodaySecondaryActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
