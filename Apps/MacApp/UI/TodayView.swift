import AppKit
import DaybreakCore
import SwiftUI

/// Today keeps the source photograph primary. Wide windows place title,
/// copyright, source date and wallpaper controls in one floating panel;
/// compact windows keep information over the photo and operations below.
/// The daily story follows in a readable editorial column. macOS 26 uses
/// Liquid Glass; older systems use system material, and Reduce Transparency
/// uses a solid system surface.
struct TodayView: View {
    let model: AppModel
    let onOpenHistory: (OccurrenceKey) -> Void
    /// Owned by `AppShell` so the window toolbar backdrop can follow the real
    /// scroll offset of this page. True only when content has moved past its
    /// resting top edge; pointer hover never changes it.
    @Binding var isTopScrollOverlap: Bool
    @State private var overwriteCandidate: WallpaperGuardInfo?
    @State private var isShowingStatusDetails = false
    @State private var historyItems: [MemoryGalleryItem] = []
    @State private var historyArtworkURLs: [WallpaperID: URL] = [:]
    @State private var historySourceKey: String?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
        .toolbar { toolbarContent }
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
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
            let contentWidth = min(max(geometry.size.width - 48, 0), 1480)
            let usesWideInformationPanel = contentWidth >= 900
                && !dynamicTypeSize.isAccessibilitySize
            let naturalPhotoHeight = contentWidth * 9.0 / 16.0
            let minimumPhotoHeight = contentWidth < 400
                ? 320
                : TodayMetrics.minimumPhotoHeight
            let heightLimit = max(
                minimumPhotoHeight,
                geometry.size.height - TodayMetrics.floatingNavigationClearance
            )
            let photoHeight = max(
                minimumPhotoHeight,
                min(naturalPhotoHeight, heightLimit)
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroSection(
                        for: payload,
                        photoHeight: photoHeight,
                        includesOperationsInPanel: usesWideInformationPanel
                    )

                    if !model.guardBlocks.isEmpty {
                        guardBlocksCard
                            .frame(maxWidth: 980, alignment: .leading)
                    }

                    storySection(for: payload)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if historySourceKey == payload.key.description, !historyItems.isEmpty {
                        MemoryStackView(
                            items: historyItems,
                            title: "历史上的今天",
                            artwork: { item, maxPixelSize in
                                AnyView(
                                    TodayMemoryStackArtwork(
                                        url: historyArtworkURLs[item.wallpaperID],
                                        maxPixelSize: maxPixelSize
                                    )
                                )
                            },
                            onOpen: { item in
                                if let occurrenceID = item.occurrenceID {
                                    onOpenHistory(occurrenceID)
                                }
                            }
                        )
                        .id(payload.key.description)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: 1480, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
                .background {
                    if #unavailable(macOS 15.0) {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: TodayLegacyScrollOffset.self,
                                value: proxy.frame(in: .named("today-scroll")).minY
                            )
                        }
                    }
                }
            }
            .coordinateSpace(name: "today-scroll")
            .modifier(TodayScrollOverlapReporter(isOverlapping: $isTopScrollOverlap))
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

        let sourceDate = payload.sourceDate
        let snapshot = await service.repository.snapshot()
        guard !Task.isCancelled, model.payload?.key == payload.key else { return }

        let occurrences = GalleryOccurrenceSelector.uniqueSorted(
            snapshot.occurrences.filter {
                $0.localDate.year < sourceDate.year
                    && $0.localDate.month == sourceDate.month
                    && $0.localDate.day == sourceDate.day
            },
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

    private func heroSection(
        for payload: TodayPayload,
        photoHeight: CGFloat,
        includesOperationsInPanel: Bool
    ) -> some View {
        photoCard(
            image: model.heroImage,
            payload: payload,
            photoHeight: photoHeight,
            includesOperationsInPanel: includesOperationsInPanel
        )
    }

    private func photoCard(
        image: NSImage?,
        payload: TodayPayload,
        photoHeight: CGFloat,
        includesOperationsInPanel: Bool
    ) -> some View {
        VStack(spacing: 0) {
            photoStage(
                image: image,
                payload: payload,
                height: photoHeight,
                includesOperationsInPanel: includesOperationsInPanel
            )

            if !includesOperationsInPanel {
                photoOperations(for: payload)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
        }
        .background { photoShape.fill(Color(nsColor: .controlBackgroundColor)) }
        .clipShape(photoShape)
        .overlay {
            photoShape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 22, x: 0, y: 10)
    }

    private var photoShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: TodayMetrics.photoRadius, style: .continuous)
    }

    private func photoStage(
        image: NSImage?,
        payload: TodayPayload,
        height: CGFloat,
        includesOperationsInPanel: Bool
    ) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: height)
                        .clipped()
                        .accessibilityLabel(
                            "今日图片，\(payload.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current))，\(payload.copyright ?? MacLocalizedString.resolve("版权信息不可用", locale: WallpaperInterfaceLocale.current))，来源日期 \(payload.sourceDate.iso8601)，\(model.originalImage != nil ? MacLocalizedString.resolve("原图", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("预览图", locale: WallpaperInterfaceLocale.current))"
                        )
                        .accessibilityAddTraits(.isImage)
                } else {
                    placeholderStage(for: payload, height: height)
                }

                photoInformationPanel(
                    for: payload,
                    includesOperations: includesOperationsInPanel,
                    maximumWidth: max(
                        0,
                        min(
                            geometry.size.width - 28,
                            includesOperationsInPanel ? 1_320 : 760
                        )
                    )
                )
                .padding(14)
            }
            .frame(width: geometry.size.width, height: height)
            .clipped()
            .overlay(alignment: .topTrailing) {
                statusBadge(for: payload)
                    .padding(14)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }

    private func photoInformationPanel(
        for payload: TodayPayload,
        includesOperations: Bool,
        maximumWidth: CGFloat
    ) -> some View {
        photoInformationSurface {
            Group {
                if includesOperations {
                    HStack(alignment: .center, spacing: 24) {
                        photoMetadata(for: payload)
                            .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                        photoOperations(for: payload, alignsTowardTrailingEdge: true)
                            .frame(minWidth: 340, maxWidth: 520, alignment: .trailing)
                    }
                } else {
                    photoMetadata(for: payload)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: maximumWidth, alignment: .leading)
        .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 6)
    }

    private func photoMetadata(for payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(payload.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current))
                .font(.title2.weight(.semibold))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let copyright = payload.copyright, !copyright.isEmpty {
                Text(copyright)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sourceDateLabel(for: payload)
        }
    }

    @ViewBuilder
    private func photoInformationSurface<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if #available(macOS 26.0, *), !reduceTransparency {
            content()
                .glassEffect(.regular, in: shape)
        } else if reduceTransparency {
            content()
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
        } else {
            content()
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }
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


    private func photoOperations(
        for payload: TodayPayload,
        alignsTowardTrailingEdge: Bool = false
    ) -> some View {
        VStack(alignment: alignsTowardTrailingEdge ? .trailing : .leading, spacing: 8) {
            downloadControl(for: payload)

            wallpaperControls
        }
    }

    private var wallpaperControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            TodayFlowLayout(spacing: 10, rowSpacing: 6) {
                displayTargetControl
                applyWallpaperButton
                automationProgress
            }

            if let status = model.wallpaperStatusMessage, !status.isEmpty {
                Label(compactWallpaperStatus(status), systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
                    Text(headline)
                        .font(.callout)
                        .textSelection(.enabled)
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
                Text(heading)
                    .font(.title3.weight(.semibold))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let quickFact = story.quickFact, !quickFact.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("来源速览")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(quickFact)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            if let body = story.body, !body.isEmpty {
                Text(body)
                    .font(.callout)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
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
            Text("正在读取本地缓存并获取今日内容…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有可显示的今日内容", systemImage: "sunrise")
        } description: {
            Text("连接网络后刷新；离线时只会显示已经缓存的内容，不会补造图片或介绍。")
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

/// Publishes the page's real scroll overlap to the window chrome.
///
/// On macOS 15 and later, use the public scroll geometry event. On macOS 14,
/// observe the content origin in the scroll view's coordinate space instead.
private struct TodayScrollOverlapReporter: ViewModifier {
    @Binding var isOverlapping: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                // At the resting top edge the offset cancels the top inset,
                // so the sum is zero. Any real downward scroll makes it
                // positive; rubber-band overscroll above the top stays
                // negative and must not reveal the backdrop.
                geometry.contentOffset.y + geometry.contentInsets.top > 0.5
            } action: { _, newValue in
                guard isOverlapping != newValue else { return }
                isOverlapping = newValue
            }
        } else {
            content.onPreferenceChange(TodayLegacyScrollOffset.self) { offset in
                isOverlapping = offset < -0.5
            }
        }
    }
}

private struct TodayLegacyScrollOffset: SwiftUI.PreferenceKey {
    static var defaultValue: CGFloat { 0 }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private enum TodayMetrics {
    static let cardRadius: CGFloat = 18
    static let photoRadius: CGFloat = 22
    /// Reserved space so the first-screen wallpaper action row clears the
    /// floating bottom navigation that AppShell overlays above the content.
    static let floatingNavigationClearance: CGFloat = 240
    static let minimumPhotoHeight: CGFloat = 240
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
        .padding(.vertical, 5)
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
