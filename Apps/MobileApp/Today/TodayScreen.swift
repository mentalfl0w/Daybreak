import DaybreakCore
import SwiftUI
import UIKit

/// Direct, full-window Today photograph and adaptive information drawer.
///
/// The screen owns scene-local image and history loading. The existing window
/// shell continues to own section navigation and the crop/export preview.
@MainActor
struct TodayScreen: View {
    let store: MobileStore
    let navigation: MobileNavigationState
    let preview: WindowWallpaperPreview
    @Binding var isDetailsExpanded: Bool
    @Binding var readingAnchor: String?
    var onSearch: (String) -> Void = { _ in }

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase

    @State private var didStart = false
    @State private var heroImage: UIImage?
    @State private var heroImageKey: OccurrenceKey?
    @State private var heroImageVersion: TodayImageResourceVersion?
    @State private var isLoadingHeroImage = false
    @State private var imageGeneration = 0
    @State private var isShowingStatus = false
    @State private var historyItems: [MemoryGalleryItem] = []
    @State private var historySourceKey: String?

    var body: some View {
        NavigationStack {
            placeTodayActions(
                on: ZStack {
                    Color(uiColor: .systemBackground)
                        .ignoresSafeArea(edges: .all)

                    if let content = store.todayDisplayContent {
                        TodayImageDetailView(
                            content: content,
                            store: store,
                            image: heroImageKey == content.key ? heroImage : nil,
                            isLoadingImage: isLoadingHeroImage || store.isDownloadingOriginal,
                            isPreparingPreview: preview.isPreparing,
                            historyItems: historySourceKey == historyContentIdentity ? historyItems : [],
                            onRefresh: { await store.refreshToday() },
                            onRequestImage: requestImage,
                            onToggleFavorite: {
                                Task { await store.toggleTodayFavorite() }
                            },
                            onPreview: { preview.start(store: store, locale: locale) },
                            onRequestOriginal: requestImage,
                            onOpenTimeline: {
                                navigation.openTimeline(date: content.sourceDate, market: content.market, wallpaperID: content.wallpaperID)
                            },
                            onOpenHistory: openHistoryItem,
                            isDetailsExpanded: $isDetailsExpanded,
                            historyArtwork: { item, maxPixelSize in
                                AnyView(
                                    TodayMemoryStackArtwork(
                                        store: store,
                                        wallpaperID: item.wallpaperID,
                                        maxPixelSize: maxPixelSize
                                    )
                                )
                            },
                            onViewFullPhoto: {
                                let item = MemoryGalleryItem(
                                    id: content.key.description,
                                    occurrenceID: content.key,
                                    wallpaperID: content.wallpaperID,
                                    dateText: TodayFormatting.sourceDate(content.sourceDate, locale: locale),
                                    title: content.title,
                                    sourceText: TodayFormatting.marketName(content.market, locale: locale),
                                    isFavorite: content.isFavorite
                                )
                                let occurrence = content.occurrence
                                navigation.viewerPresentation = .init(
                                    items: [item], initial: item,
                                    urls: { id in
                                        (thumbnail: await store.timelineAssetURL(kind: .thumbnail, wallpaperID: id),
                                         original: await store.timelineAssetURL(kind: .original, wallpaperID: id))
                                    },
                                    isFavorite: { store.favoriteWallpaperIDs.contains($0) },
                                    toggleFavorite: { id in
                                        Task {
                                            do {
                                                try await store.timelineSetFavorite(id, isFavorite: !store.favoriteWallpaperIDs.contains(id))
                                            } catch {
                                                navigation.viewerActionFailed = true
                                            }
                                        }
                                    },
                                    download: { id in
                                        guard occurrence.wallpaperID == id else { return }
                                        do {
                                            _ = try await store.timelineEnsureAsset(kind: .original, for: occurrence, allowNetwork: true)
                                        } catch {
                                            navigation.viewerActionFailed = true
                                        }
                                    },
                                    onSelect: { _ in }
                                )
                            },
                            onSearchTimeline: onSearch,
                            readingAnchor: $readingAnchor,
                            focusRestoreToken: navigation.selectedSection == .today ? navigation.viewerFocusRestoreToken : 0
                        )
                    } else {
                        unavailableContent
                            .padding(.horizontal, 24)
                            .frame(maxWidth: 640, maxHeight: .infinity)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbarBackground(.hidden, for: .navigationBar)
            )
        }
        .task {
            await store.start()
            didStart = true
        }
        .task(id: historyTaskIdentity) {
            guard didStart, navigation.selectedSection == .today, scenePhase == .active else { return }
            await loadHistoryItems()
        }
        .task(id: imageTaskIdentity) {
            guard navigation.selectedSection == .today, scenePhase == .active else { return }
            await loadHeroImage()
        }
        .onChange(of: store.todayDisplayContent?.key) { _, _ in
            readingAnchor = nil
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await store.refreshIfNeeded() }
        }
        .sheet(isPresented: $isShowingStatus) {
            TodayStatusSheet(store: store)
        }
        .onChange(of: isShowingStatus) { _, presented in
            navigation.isBlockingModalPresented = presented
        }
    }

    @ViewBuilder
    private func placeTodayActions<Content: View>(on content: Content) -> some View {
        let isStatusEnabled = store.today != nil
        let statusNeedsAttention = store.lastErrorMessage != nil
            || !store.todayRefreshWarnings.isEmpty
        let isRefreshing = store.isRefreshing
        let showStatus: () -> Void = { isShowingStatus = true }
        let refresh: () -> Void = { Task { await store.refreshToday() } }

        let page = content.toolbar {
            TodayImageDetailToolbar(
                isStatusEnabled: isStatusEnabled,
                statusNeedsAttention: statusNeedsAttention,
                isRefreshing: isRefreshing,
                onShowStatus: showStatus,
                onRefresh: refresh
            )
        }
        if #available(iOS 27, *) {
            page.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            page
        }
    }

    private var historyContentIdentity: String {
        "\(store.dataRevision)-\(store.todayDisplayContent?.key.description ?? "none")-\(locale.identifier)"
    }

    private var historyTaskIdentity: String {
        "\(didStart)-\(navigation.selectedSection == .today)-\(scenePhase == .active)-\(historyContentIdentity)"
    }

    private func loadHistoryItems() async {
        let identity = historyContentIdentity
        guard historySourceKey != identity else { return }
        guard let content = store.todayDisplayContent else {
            historyItems = []
            historySourceKey = nil
            return
        }

        do {
            let snapshot = try await store.timelineSnapshot()
            guard !Task.isCancelled, historyContentIdentity == identity,
                  store.todayDisplayContent?.key == content.key
            else {
                return
            }

            let market = content.market
            let sourceDate = content.sourceDate
            let currentLocale = locale
            let preparation = Task.detached(priority: .userInitiated) { () -> [MemoryGalleryItem] in
                guard !Task.isCancelled else { return [] }
                let timeZone = BingMarketProfile.profile(for: market)?.timeZone ?? .current
                let occurrences = GalleryOccurrenceSelector.onThisDay(
                    snapshot.occurrences,
                    sourceDate: sourceDate,
                    preferredMarket: market
                )
                guard !Task.isCancelled else { return [] }
                let lookup = RepositorySnapshotLookup(snapshot: snapshot)
                guard !Task.isCancelled else { return [] }
                return occurrences.map { occurrence in
                    MemoryGalleryItem(
                        id: occurrence.id.description,
                        occurrenceID: occurrence.id,
                        wallpaperID: occurrence.wallpaperID,
                        dateText: TimelinePresentation.fullDate(
                            occurrence.localDate,
                            locale: currentLocale,
                            timeZone: timeZone
                        ),
                        title: lookup.metadata(for: occurrence.id)?.title
                            ?? lookup.firstWallpaper(for: occurrence.wallpaperID)?.canonicalTitle,
                        sourceText: TimelinePresentation.marketShortName(
                            for: occurrence.market,
                            in: currentLocale
                        ),
                        isFavorite: snapshot.favoriteWallpaperIDs.contains(occurrence.wallpaperID)
                    )
                }
            }
            let items = await withTaskCancellationHandler {
                await preparation.value
            } onCancel: {
                preparation.cancel()
            }
            guard !Task.isCancelled, historyContentIdentity == identity else { return }
            historyItems = items
            historySourceKey = identity
        } catch {
            guard !Task.isCancelled, historyContentIdentity == identity,
                  store.todayDisplayContent?.key == content.key
            else {
                return
            }
            historyItems = []
            historySourceKey = nil
        }
    }

    private func openHistoryItem(_ item: MemoryGalleryItem) {
        guard let occurrenceID = item.occurrenceID else { return }
        navigation.openTimeline(
            date: occurrenceID.localDate, market: occurrenceID.market, wallpaperID: item.wallpaperID
        )
    }

    // MARK: States

    @ViewBuilder
    private var unavailableContent: some View {
        if !didStart || (store.today == nil && (store.isLoadingCache || store.isRefreshing)) {
            loadingState
        } else if let message = store.lastErrorMessage, store.today == nil {
            failureState(message)
        } else {
            emptyState
        }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("正在载入今日照片…")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有可显示的今日内容", systemImage: "sunrise")
        } description: {
            Text("本机暂无这一天的照片。请联网后刷新。")
        } actions: {
            Button {
                Task { await store.refreshToday() }
            } label: {
                Label("刷新今日", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.isRefreshing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failureState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("无法载入今日内容", systemImage: "wifi.exclamationmark")
        } description: {
            Text(verbatim: message)
        } actions: {
            Button {
                Task { await store.refreshToday() }
            } label: {
                Label("重试", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.isRefreshing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Image loading

    private var imageTaskIdentity: String {
        guard let snapshot = store.today else { return "none" }
        return [
            snapshot.key.description,
            snapshot.thumbnailURL?.path ?? "",
            snapshot.originalURL?.path ?? "",
            String(store.dataRevision),
            String(navigation.selectedSection == .today),
            String(scenePhase == .active)
        ].joined(separator: "|")
    }

    private func loadHeroImage() async {
        imageGeneration += 1
        let generation = imageGeneration

        guard let snapshot = store.today else {
            heroImage = nil
            heroImageKey = nil
            heroImageVersion = nil
            isLoadingHeroImage = false
            return
        }

        if heroImageKey != snapshot.key {
            heroImage = nil
            heroImageKey = snapshot.key
            heroImageVersion = nil
        }

        guard snapshot.originalURL != nil || snapshot.thumbnailURL != nil else {
            heroImage = nil
            heroImageVersion = nil
            isLoadingHeroImage = false
            return
        }

        let originalVersion: TodayImageResourceVersion? = if let url = snapshot.originalURL {
            await TodayImageDecoder.resourceVersion(at: url)
        } else {
            nil
        }
        let thumbnailVersion: TodayImageResourceVersion? = if let url = snapshot.thumbnailURL {
            await TodayImageDecoder.resourceVersion(at: url)
        } else {
            nil
        }
        guard generation == imageGeneration, !Task.isCancelled else { return }
        if heroImage != nil, let version = heroImageVersion,
           (version == originalVersion || (snapshot.originalURL == nil && version == thumbnailVersion)) {
            isLoadingHeroImage = false
            return
        }

        isLoadingHeroImage = true
        var cgImage: CGImage?
        var decodedVersion: TodayImageResourceVersion?
        if let data = await store.imageData(
            for: snapshot.wallpaperID,
            variant: .original
        ) {
            cgImage = await TodayImageDecoder.downsample(
                data: data,
                maxPixelSize: 2600
            )
            if cgImage != nil { decodedVersion = originalVersion }
        }
        guard !Task.isCancelled else { return }
        if cgImage == nil,
           let data = await store.imageData(
               for: snapshot.wallpaperID,
               variant: .thumbnail
           ) {
            cgImage = await TodayImageDecoder.downsample(
                data: data,
                maxPixelSize: 2600
            )
            if cgImage != nil { decodedVersion = thumbnailVersion }
        }
        guard generation == imageGeneration, !Task.isCancelled else { return }

        heroImage = TodayImageDecoder.image(from: cgImage)
        heroImageVersion = decodedVersion
        isLoadingHeroImage = false
    }

    private func requestImage() {
        Task {
            if store.today?.hasOriginal == true {
                return
            }
            if store.today?.hasThumbnail == true {
                _ = await store.loadTodayOriginal()
            } else {
                await store.refreshToday()
            }
        }
    }
}

@MainActor
private struct TodayMemoryStackArtwork: View {
    let store: MobileStore
    let wallpaperID: WallpaperID
    let maxPixelSize: CGFloat

    @Environment(MobileNavigationState.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: TimelineDecodedImage?
    @State private var displayedWallpaperID: WallpaperID?

    var body: some View {
        Color.clear
            .overlay {
                if let image, displayedWallpaperID == wallpaperID {
                    Image(decorative: image.cgImage, scale: 1)
                        .resizable()
                        .scaledToFill()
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
                guard navigation.selectedSection == .today, scenePhase == .active else { return }
                var url = await store.timelineAssetURL(
                    kind: .original,
                    wallpaperID: wallpaperID
                )
                if url == nil {
                    url = await store.timelineAssetURL(
                        kind: .thumbnail,
                        wallpaperID: wallpaperID
                    )
                }
                let decoded: TimelineDecodedImage?
                if let url {
                    decoded = try? await TimelineImageLoader.shared.image(
                        at: url,
                        maxPixelSize: Int(maxPixelSize.rounded(.up))
                    )
                } else {
                    decoded = nil
                }
                guard !Task.isCancelled else { return }
                image = decoded
                displayedWallpaperID = wallpaperID
            }
            .accessibilityHidden(true)
    }

    private var taskIdentity: String {
        "\(wallpaperID.description)-\(Int(maxPixelSize.rounded(.up)))-\(store.dataRevision)-\(navigation.selectedSection == .today)-\(scenePhase == .active)"
    }
}

@MainActor
private struct TodayStatusSheet: View {
    let store: MobileStore

    var body: some View {
        if let content = store.todayDisplayContent {
            TodayStatusView(
                content: content,
                phase: phase,
                errorMessage: store.lastErrorMessage,
                warnings: store.todayRefreshWarnings,
                lastUpdated: store.lastUpdated == content.cachedAt ? nil : store.lastUpdated,
                isRefreshing: store.isRefreshing,
                onRefresh: {
                    Task { await store.refreshToday() }
                },
                onToggleFavorite: {
                    Task { await store.toggleTodayFavorite() }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var phase: TodayLoadPhase {
        switch store.todayPhase {
        case .idle: .idle
        case .loadingCache: .loadingCache
        case .refreshing: .refreshing
        case .ready: .ready
        case .empty: .empty
        case .failed(let message): .failed(message)
        }
    }
}
