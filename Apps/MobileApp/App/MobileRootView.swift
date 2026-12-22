import DaybreakCore
import SwiftUI

/// Each window owns its routes and presentations. Resizing changes how the
/// system displays the tabs, not the identity of their content.
@MainActor
struct MobileRootView: View {
    let store: MobileStore
    let navigation: MobileNavigationState

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase

    @State private var timelineModel: TimelineModel
    @State private var timelineWindowSize: CGSize = .zero
    @State private var timelinePath: [TimelineDetailRoute] = []
    @State private var showsSelectedTimelineDetail = false
    @State private var settingsSelection: SettingsCategory?
    @State private var settingsUseSplitLayout: Bool?
    @State private var shortcutHandoff = WallpaperShortcutHandoff()
    @State private var preview = WindowWallpaperPreview()
    @Environment(\.openURL) private var openURL
    @AppStorage(DaybreakShortcutGuideStorage.applyConfigured) private var applyShortcutConfigured = false
    @State private var isTimelineSearchPresented = false
    @State private var searchQuery = ""
    @State private var searchAllMarkets = true
    @State private var searchFavoritesOnly = false
    @State private var searchYear: Int?
    @State private var searchHitID: WallpaperID?
    @State private var searchOrigin: MobileNavigationState.Section = .timeline
    @State private var searchReturnState: TimelineNavigationState?
    @State private var searchReturnPath: [TimelineDetailRoute] = []
    @State private var searchReturnShowsDetail = false
    private struct PreviousSearch {
        let query: String
        let allMarkets: Bool
        let favorites: Bool
        let year: Int?
        let hit: WallpaperID?
        let origin: MobileNavigationState.Section
        let state: TimelineNavigationState?
        let path: [TimelineDetailRoute]
        let showsDetail: Bool
    }
    @State private var previousSearches: [PreviousSearch] = []
    @State private var missingFavoritePhoto = false
    @State private var isTodayDrawerExpanded = false
    @State private var todayReadingAnchor: String?

    init(store: MobileStore, navigation: MobileNavigationState) {
        self.store = store
        self.navigation = navigation
        _timelineModel = State(initialValue: TimelineModel(store: store))
    }

    private var blocksExternalNavigation: Bool {
        preview.presentation != nil || preview.isPreparing || preview.alert != nil
            || isTimelineSearchPresented || navigation.isBlockingModalPresented || shortcutHandoff.isPresentingModal
    }

    var body: some View {
        @Bindable var preview = preview
        MobileSectionTabs(navigation: navigation, locale: store.interfaceLocale, section: section)
        // Measure the window before a tab is selected. Swapping navigation
        // containers on first appearance changes the tab bar's safe area.
        .onGeometryChange(for: Bool.self) { proxy in
            MobileSplitLayout.fits(proxy.size)
        } action: { fits in
            settingsUseSplitLayout = fits
        }
        .environment(shortcutHandoff)
        .daybreakActivity(
            occurrence: activeOccurrence,
            active: activeOccurrence != nil && !navigation.isPhotoViewerPresented,
            fullPhoto: false
        )
        .environment(\.daybreakActivitySuppressed, blocksExternalNavigation || navigation.viewerActionFailed || timelineModel.missingPhoto != nil || timelineModel.changedPhoto != nil)
        .sourceBrowserHost()
        .sheet(isPresented: $isTimelineSearchPresented, onDismiss: restorePreviousSearch) {
            NavigationStack {
                TimelineSearchView(
                    model: timelineModel,
                    onOpenOccurrence: { key, id in openTimelineSearchOccurrence(key, wallpaperID: id) },
                    query: $searchQuery,
                    searchesAllMarkets: $searchAllMarkets,
                    favoritesOnly: $searchFavoritesOnly,
                    year: $searchYear,
                    selectedHitID: $searchHitID
                )
            }
            .environment(timelineModel)
            .task(id: "\(store.dataRevision)-\(store.selectedMarket.rawValue)-\(scenePhase == .active)") {
                guard scenePhase == .active else { return }
                await timelineModel.synchronize()
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        // The preview and handoff belong to this window, not to a particular tab.
        .fullScreenCover(item: $preview.presentation, onDismiss: {
            if let reference = preview.takeShortcutRequest() {
                shortcutHandoff.run(reference, configured: applyShortcutConfigured, openURL: openURL)
            }
        }) { presentation in
            WallpaperPreviewView(
                request: presentation.request,
                onSetWallpaperRequested: presentation.onSetWallpaperRequested
            )
            .onDisappear {
                presentation.onDismiss?()
            }
        }

        .fullScreenCover(item: Binding(
            get: { navigation.viewerPresentation },
            set: { navigation.viewerPresentation = $0 }
        ), onDismiss: {
            navigation.viewerFocusRestoreToken += 1
            preview.viewerDidDismiss()
        }) { presentation in
            FullPhotoViewer(
                items: presentation.items, initial: presentation.initial,
                urls: presentation.urls,
                isFavorite: presentation.isFavorite,
                toggleFavorite: presentation.toggleFavorite,
                download: presentation.download,
                onSelect: { selected in
                    if navigation.returnToSearch { searchHitID = selected.wallpaperID }
                    presentation.onSelect(selected)
                }
            )
            .environment(preview)
        }
        .alert("操作未能完成，请稍后重试。", isPresented: Binding(
            get: { navigation.viewerActionFailed },
            set: { navigation.viewerActionFailed = $0 }
        )) {
            Button("好", role: .cancel) {}
        }
        .alert("这台设备还没有这张收藏", isPresented: $missingFavoritePhoto) {
            Button("好", role: .cancel) {}
        }
        .wallpaperShortcutHandoffHost(shortcutHandoff)
        .onDisappear { preview.cancel() }
        .alert(item: $preview.alert) { alert in
            switch alert {
            case .originalUnavailable(let request):
                return Alert(
                    title: Text("原图未能下载"),
                    message: Text("当前只能使用已缓存的预览图，导出的文件不会是原图。联网后可重新尝试下载原图。"),
                    primaryButton: .cancel(Text("取消")) {
                        Task { await request.assetUseLease?.release() }
                    },
                    secondaryButton: .default(Text("仍要预览")) {
                        preview.present(request)
                    }
                )
            case .failed(let message):
                return Alert(
                    title: Text("无法打开预览"),
                    message: Text(verbatim: message),
                    dismissButton: .default(Text("好"))
                )
            }
        }
        .task(id: blocksExternalNavigation || navigation.isPhotoViewerPresented ? nil : navigation.externalRequest?.id) {
            guard let request = navigation.externalRequest,
                  !blocksExternalNavigation, !navigation.isPhotoViewerPresented else { return }
            navigation.externalRequest = nil
            previousSearches.removeAll()
            navigation.pastPhotoStack.removeAll()
            navigation.open(request.destination, fullPhoto: request.fullPhoto)
        }
        .onChange(of: navigation.selectedSection) { _, newSection in
            if newSection == .timeline {
                navigation.preservingMissingForSync = false
            } else if !(navigation.preservingMissingForSync && newSection == .settings) {
                navigation.cancelPendingNavigation()
                timelineModel.missingPhoto = nil
                timelineModel.changedPhoto = nil
            }
        }
        .onChange(of: navigation.openSyncSettings) { _, requested in
            guard requested else { return }
            settingsSelection = .sync
            navigation.openSyncSettings = false
            navigation.selectedSection = .settings
        }
        .task(id: "\(navigation.widgetTimelineRequest?.id.uuidString ?? "")-\(preview.presentation != nil)-\(preview.isPreparing)-\(navigation.isPhotoViewerPresented)-\(isTimelineSearchPresented)") {
            guard preview.presentation == nil, !preview.isPreparing, preview.alert == nil,
                  !navigation.isPhotoViewerPresented, !isTimelineSearchPresented,
                  let request = navigation.widgetTimelineRequest else { return }
            await timelineModel.synchronize(refreshImages: true)
            guard !Task.isCancelled, timelineModel.hasLoadedOnce,
                  navigation.widgetTimelineRequest?.id == request.id else { return }
            timelinePath.removeAll()
            showsSelectedTimelineDetail = false
            switch request.focus {
            case .favorites:
                timelineModel.setRecapScope(.favorites)
                timelineModel.setSection(.recap)
            case .recap:
                timelineModel.setRecapScope(.month)
                timelineModel.setSection(.recap)
            case .annualRecap:
                timelineModel.setRecapScope(.year)
                timelineModel.setSection(.recap)
            case .month(let year, let month):
                timelineModel.setRecapMarketScope(.allMarkets)
                timelineModel.goToMonth(year: year, month: month)
                timelineModel.setRecapScope(.month)
                timelineModel.setSection(.recap)
            case .year(let year):
                timelineModel.setRecapMarketScope(.allMarkets)
                timelineModel.goToYear(year)
                timelineModel.setRecapScope(.year)
                timelineModel.setSection(.recap)
            case .favoritePhoto(let id):
                timelineModel.setRecapScope(.favorites)
                timelineModel.setSection(.recap)
                if let item = timelineModel.favoriteItem(id, locale: locale) {
                    if let key = item.occurrenceID {
                        navigation.openTimeline(key: key, wallpaperID: id, origin: .favorites)
                    } else {
                        navigation.viewerPresentation = .init(
                            items: [item], initial: item,
                            urls: { await timelineModel.photoURLs(for: $0) },
                            isFavorite: { timelineModel.isFavorite($0) },
                            toggleFavorite: { id in Task { await timelineModel.toggleFavorite(id) } },
                            download: nil, onSelect: { _ in }
                        )
                    }
                } else {
                    missingFavoritePhoto = true
                }
            }
            navigation.widgetTimelineRequest = nil
        }
    }

    private var activeOccurrence: WallpaperOccurrence? {
        switch navigation.selectedSection {
        case .today:
            return store.todayDisplayContent?.occurrence
        case .timeline:
            return showsSelectedTimelineDetail ? timelineModel.detail?.occurrence : nil
        case .settings:
            return nil
        }
    }

    @ViewBuilder
    private func section(_ section: MobileNavigationState.Section) -> some View {
        switch section {
        case .today:
            TodayScreen(
                store: store, navigation: navigation, preview: preview,
                isDetailsExpanded: $isTodayDrawerExpanded,
                readingAnchor: $todayReadingAnchor,
                onSearch: { query in
                    previousSearches.removeAll()
                    navigation.returnToSearch = false
                    searchOrigin = .today
                    searchReturnState = nil
                    searchQuery = query
                    searchHitID = nil
                    searchAllMarkets = true
                    searchFavoritesOnly = false
                    searchYear = nil
                    isTimelineSearchPresented = true
                }
            )
        case .timeline:
            TimelineScreen(
                store: store, navigation: navigation, model: timelineModel,
                currentWindowSize: $timelineWindowSize, path: $timelinePath,
                preview: preview, isTimelineSearchPresented: $isTimelineSearchPresented,
                showsSelectedDetail: $showsSelectedTimelineDetail,
                onShowSearch: {
                    captureSearchOrigin()
                    isTimelineSearchPresented = true
                },
                onReturnSearch: {
                    navigation.selectedSection = searchOrigin
                    restoreSearchOrigin()
                    isTimelineSearchPresented = true
                },
                onSearch: { query, year, favorites in
                    captureSearchOrigin()
                    searchQuery = query
                    searchHitID = nil
                    searchYear = year
                    searchFavoritesOnly = favorites
                    searchAllMarkets = year == nil || timelineModel.recapMarketScope == .allMarkets
                    isTimelineSearchPresented = true
                }
            )
        case .settings:
            if let settingsUseSplitLayout {
                SettingsScreen(
                    store: store,
                    navigation: navigation,
                    selection: $settingsSelection,
                    usesSplitLayout: settingsUseSplitLayout
                )
            }
        }
    }

    private func captureSearchOrigin() {
        if navigation.returnToSearch {
            previousSearches.append(PreviousSearch(
                query: searchQuery, allMarkets: searchAllMarkets, favorites: searchFavoritesOnly,
                year: searchYear, hit: searchHitID, origin: searchOrigin, state: searchReturnState,
                path: searchReturnPath, showsDetail: searchReturnShowsDetail
            ))
            navigation.returnToSearch = false
        }
        searchOrigin = .timeline
        searchReturnState = timelineModel.captureNavigation()
        searchReturnPath = timelinePath
        searchReturnShowsDetail = showsSelectedTimelineDetail
    }

    private func restorePreviousSearch() {
        // Choosing a hit also dismisses the sheet; only cancellation ends a search level.
        guard !navigation.returnToSearch, let previous = previousSearches.popLast() else { return }
        searchQuery = previous.query
        searchAllMarkets = previous.allMarkets
        searchFavoritesOnly = previous.favorites
        searchYear = previous.year
        searchHitID = previous.hit
        searchOrigin = previous.origin
        searchReturnState = previous.state
        searchReturnPath = previous.path
        searchReturnShowsDetail = previous.showsDetail
        navigation.returnToSearch = true
    }

    private func restoreSearchOrigin() {
        guard let state = searchReturnState else { return }
        timelineModel.restoreNavigation(state)
        showsSelectedTimelineDetail = searchReturnShowsDetail
        if !MobileSplitLayout.fits(timelineWindowSize), searchReturnShowsDetail,
           searchReturnPath.isEmpty, let detail = timelineModel.detail {
            timelinePath = [.occurrence(detail.key)]
        } else if MobileSplitLayout.fits(timelineWindowSize), state.section != .recap,
                  navigation.pastPhotoStack.isEmpty {
            timelinePath = []
        } else {
            timelinePath = searchReturnPath
        }
    }

    private func openTimelineSearchOccurrence(_ key: OccurrenceKey, wallpaperID: WallpaperID) {
        timelineModel.selectTarget(.occurrence(key), wallpaperID: wallpaperID)
        showsSelectedTimelineDetail = true
        navigation.returnToSearch = true
        navigation.selectedSection = .timeline
        timelinePath = timelineModel.section == .recap
            ? [.occurrence(key)]
            : TimelineLayout.detailNavigationPath(for: .occurrence(key), in: timelineWindowSize)
        isTimelineSearchPresented = false
    }
}

// MARK: - System navigation

extension MobileNavigationState.Section {
    var pageBackground: UIColor {
        self == .settings ? .systemGroupedBackground : .systemBackground
    }
}

private struct MobileSectionTabs<Content: View>: View {
    let navigation: MobileNavigationState
    let locale: Locale
    let section: (MobileNavigationState.Section) -> Content

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: $navigation.selectedSection) {
            ForEach(MobileNavigationState.Section.allCases) { item in
                Tab(value: item) {
                    section(item)
                } label: {
                    Label(item.localizedTitle(in: locale), systemImage: item.systemImage)
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tabBarMinimizeBehavior(navigation.selectedSection == .today ? .never : .onScrollDown)
        // Duo's outer display can arrange the system tab bar vertically along
        // the trailing edge (27.1 SDK). That column and the home-indicator
        // strip are outside every screen's own background, so the window shows
        // through as plain white. Paint the selected section's page color
        // under the whole shell; the screens keep their own backgrounds.
        .background {
            Color(uiColor: navigation.selectedSection.pageBackground)
                .ignoresSafeArea()
        }
    }
}

// MARK: - Localized navigation titles

extension View {
    /// Sets a navigation title resolved from Daybreak's string catalog in
    /// `locale`.
    ///
    /// `navigationTitle(LocalizedStringKey)` and `navigationTitle(Text)` give
    /// the navigation container an unresolved key. The container keeps the
    /// title string it installed and does not re-resolve the key when only the
    /// interface-language environment changes, so the bar stayed in the launch
    /// language until the stack was rebuilt. Passing the resolved string turns
    /// a language change into an ordinary title change that UIKit applies in
    /// place: the selected tab, navigation path, selected date and any
    /// presented preview are untouched.
    ///
    /// The title is looked up in `locale`, not merely formatted with it:
    /// `String(localized:locale:)` would keep the bundle's launch localization,
    /// while `MobileLocalizedString.resolve` asks for the catalog entry in
    /// `locale` through `LocalizedStringResource`.
    func navigationTitle(_ title: String.LocalizationValue, locale: Locale) -> some View {
        navigationTitle(MobileLocalizedString.resolve(title, locale: locale))
    }
}
