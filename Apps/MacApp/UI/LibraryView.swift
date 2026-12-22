import AppKit
import DaybreakCore
import SwiftUI

private struct LibraryRefreshKey: FocusedValueKey {
    typealias Value = @MainActor () -> Void
}

extension FocusedValues {
    var refreshLocalLibrary: (@MainActor () -> Void)? {
        get { self[LibraryRefreshKey.self] }
        set { self[LibraryRefreshKey.self] = newValue }
    }
}

// MARK: - Browsing mode

enum LibraryBrowseMode: String, CaseIterable, Identifiable, Sendable {
    case calendar
    case gallery
    case recap
    var id: String { rawValue }

    /// Resolved explicitly because the AppKit segmented control sits outside
    /// SwiftUI's localized-string environment.
    func title(in locale: Locale) -> String {
        switch self {
        case .gallery: return String(localized: LocalizedStringResource("图库", locale: locale))
        case .calendar: return String(localized: LocalizedStringResource("日历", locale: locale))
        case .recap: return String(localized: LocalizedStringResource("回顾", locale: locale))
        }
    }
    var systemImage: String {
        switch self {
        case .gallery: return "square.grid.2x2"
        case .calendar: return "calendar"
        case .recap: return "chart.bar.xaxis"
        }
    }
}

/// Only the active Timeline installs search and its Find command. Keep native
/// focus changes local to the field rather than invalidating the whole page.
private struct LibrarySearchToolbar: View {
    let model: LibraryModel
    @Binding var isPresented: Bool
    let openSearch: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let host = Color.clear
            .frame(width: 0, height: 0)
            .searchable(
                text: Binding(get: { model.searchQuery }, set: model.setSearchQuery),
                isPresented: $isPresented,
                placement: .toolbar,
                prompt: Text("搜索标题、故事和日期")
            )
            .focusedSceneValue(\.findInLibrary, find)
        if #available(macOS 15, *) {
            host.searchFocused($focused)
        } else {
            host
        }
    }

    private func find() {
        openSearch()
        focused = true
    }
}

extension LibraryModel {
    func windowSubtitle(in locale: Locale) -> String {
        var parts = [
            MacLocalizedString.resolve("本机离线记录", locale: locale),
            LocalePresentation.marketName(for: market, in: locale)
        ]
        if let asOf {
            let date = LibraryDateFormat.longDate(asOf, locale: locale)
            parts.append(MacLocalizedString.resolve("截至 \(date)", locale: locale))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Library
/// Offline 时光 page: an image-led gallery, a complete monthly calendar with
/// explicit per-date state, a dedicated recap mode, and one selected-day detail
/// with strict story association. Nothing is fabricated for dates the repository
/// did not record.
struct LibraryView: View {
    let model: LibraryModel
    /// The recap engine powers the dedicated recap mode.
    let recap: RecapScreenModel
    let appModel: AppModel
    let isActive: Bool
    @Binding private var favoritePhoto: WallpaperID?
    @Binding private var pendingFullPhoto: DaybreakWidgetDestination?
    @Binding private var pendingRecapDetail: Bool
    @Binding private var annualReturnYear: Int?
    private let navigationVersion: Int
    @Binding private var readingAnchor: String?
    @Binding private var showingLinkedTodayPhoto: Bool
    private let onGoToLatestToday: () -> Void
    private let onOpenDestination: (DaybreakWidgetDestination) -> Void
    private let onOpenSyncSettings: () -> Void
    @Environment(\.locale) private var locale

    private let externalMode: Binding<LibraryBrowseMode>?
    @State private var internalMode: LibraryBrowseMode
    @Binding private var isSearchPresented: Bool
    @Binding private var isRecapDetailPresented: Bool
    @Binding private var recapDetailItems: [MemoryGalleryItem]?
    @State private var isLinkSheetPresented = false
    @State private var viewedPhoto: MemoryGalleryItem?
    @State private var viewerItems: [MemoryGalleryItem] = []
    @Binding private var showCompactDetail: Bool
    @Binding private var returnToDetailAfterSearch: Bool
    @Binding private var returnToRecapAfterSearch: Bool
    @Binding private var searchOrigin: WallpaperOccurrence?
    @State private var detailHistory: [(occurrence: WallpaperOccurrence, anchor: String?)] = []
    @State private var searchReadingAnchor: String?
    @State private var searchOriginMarket: Market?
    private struct SearchLevel {
        let query: String
        let filter: LibrarySearchFilter
        let market: Market?
        let favoritesOnly: Bool
        let year: Int?
        let occurrence: WallpaperOccurrence?
        let anchor: String?
        let compactDetail: Bool
    }
    @State private var previousSearches: [SearchLevel] = []
    @State private var restoreGalleryFocus = false
    @State private var keyboardSelectionID: OccurrenceKey?
    @State private var retainsGalleryThumbnails = false
    @State private var galleryFocusRequest: OccurrenceKey?
    @State private var galleryPreviewOrigin: OccurrenceKey?
    @FocusState private var galleryFocus: OccurrenceKey?

    init(
        model: LibraryModel,
        recap: RecapScreenModel,
        appModel: AppModel,
        isActive: Bool = true,
        favoritePhoto: Binding<WallpaperID?> = .constant(nil),
        pendingFullPhoto: Binding<DaybreakWidgetDestination?> = .constant(nil),
        pendingRecapDetail: Binding<Bool> = .constant(false),
        annualReturnYear: Binding<Int?> = .constant(nil),
        navigationVersion: Int = 0,
        readingAnchor: Binding<String?> = .constant(nil),
        searchPresented: Binding<Bool> = .constant(false),
        compactDetail: Binding<Bool> = .constant(false),
        returnToDetail: Binding<Bool> = .constant(false),
        returnToRecap: Binding<Bool> = .constant(false),
        searchOrigin: Binding<WallpaperOccurrence?> = .constant(nil),
        recapDetailPresented: Binding<Bool> = .constant(false),
        recapItems: Binding<[MemoryGalleryItem]?> = .constant(nil),
        showingLinkedTodayPhoto: Binding<Bool> = .constant(false),
        onGoToLatestToday: @escaping () -> Void = {},
        onOpenDestination: @escaping (DaybreakWidgetDestination) -> Void = { _ in },
        onOpenSyncSettings: @escaping () -> Void = {},
        initialMode: LibraryBrowseMode = .gallery,
        mode: Binding<LibraryBrowseMode>? = nil,
    ) {
        self.model = model
        self.recap = recap
        self.appModel = appModel
        self.isActive = isActive
        self._favoritePhoto = favoritePhoto
        self._pendingFullPhoto = pendingFullPhoto
        self._pendingRecapDetail = pendingRecapDetail
        self._annualReturnYear = annualReturnYear
        self.navigationVersion = navigationVersion
        self._readingAnchor = readingAnchor
        self._isSearchPresented = searchPresented
        self._showCompactDetail = compactDetail
        self._returnToDetailAfterSearch = returnToDetail
        self._returnToRecapAfterSearch = returnToRecap
        self._searchOrigin = searchOrigin
        self._isRecapDetailPresented = recapDetailPresented
        self._recapDetailItems = recapItems
        self._showingLinkedTodayPhoto = showingLinkedTodayPhoto
        self.onGoToLatestToday = onGoToLatestToday
        self.onOpenDestination = onOpenDestination
        self.onOpenSyncSettings = onOpenSyncSettings
        self.externalMode = mode
        self._internalMode = State(initialValue: initialMode)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if hasNotices {
                notices
            }
            // Only the browser and the separate recap sheet load artwork or
            // restore focus. Keep activation out of the native header controls.
            content
                .environment(\.daybreakLibraryActive, isActive)
        }
        .overlay {
            if isActive {
                LibrarySearchToolbar(
                    model: model, isPresented: searchPresentationBinding, openSearch: openLibrarySearch
                )
            }
        }
        .task(id: isActive) {
            guard isActive else { return }
            await model.load(onAppearance: true)
            guard !Task.isCancelled else { return }
            await browseCommands.refreshRecap()
        }
        .onChange(of: modeBinding.wrappedValue) { _, mode in
            keyboardSelectionID = nil
            guard isActive, mode == .recap, model.snapshot != nil else { return }
            Task { await browseCommands.refreshRecap() }
        }
        .onChange(of: isSearchPresented) { _, presented in
            if !presented { previousSearches.removeAll() }
        }
        .onChange(of: model.monthKey) { _, _ in
            guard isActive, modeBinding.wrappedValue != .recap else { return }
            Task { await browseCommands.syncRecapMonth() }
        }
        .onChange(of: model.selection) { old, new in
            guard let new else { return }
            if old?.day.id != new.day.id || old?.payload?.wallpaperID != new.payload?.wallpaperID {
                if keyboardSelectionID == nil || new.payload?.key != keyboardSelectionID {
                    keyboardSelectionID = nil
                    showCompactDetail = true
                }
            }
        }
        .onChange(of: navigationVersion) {
            viewedPhoto = nil
            detailHistory = []
        }
        .onChange(of: pendingRecapDetail, initial: true) { _, pending in
            guard pending else { return }
            recapDetailItems = recapItemsForSelection()
            pendingRecapDetail = false
            isRecapDetailPresented = true
        }
        .sheet(isPresented: Binding(
            get: { isActive && isLinkSheetPresented },
            set: { if isActive { isLinkSheetPresented = $0 } }
        )) {
            OpenDaybreakLinkSheet(onOpen: onOpenDestination)
        }
        .photoViewerOverlay(item: viewerBinding(inRecap: false), content: fullPhotoViewer)
        .sheet(isPresented: Binding(
            get: { isActive && isRecapDetailPresented },
            set: { if isActive { isRecapDetailPresented = $0 } }
        )) {
            NavigationStack {
                ScrollView {
                    detailRail
                        .environment(\.daybreakLibraryActive, isActive)
                        .scrollTargetLayout()
                        .padding(28)
                }
                .scrollPosition(id: $readingAnchor)
                .frame(minWidth: 480, minHeight: 480)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("返回") {
                            if let previous = detailHistory.popLast() {
                                readingAnchor = previous.anchor
                                Task {
                                    await model.reveal(
                                        key: previous.occurrence.id,
                                        wallpaperID: previous.occurrence.wallpaperID
                                    )
                                }
                            } else {
                                isRecapDetailPresented = false
                            }
                        }
                    }
                }
            }
            .photoViewerOverlay(item: viewerBinding(inRecap: true), content: fullPhotoViewer)
        }
        .onChange(of: isRecapDetailPresented) { viewedPhoto = nil }
        .onChange(of: viewedPhoto) { _, photo in
            if photo == nil, let origin = galleryPreviewOrigin {
                galleryPreviewOrigin = nil
                galleryFocusRequest = origin
            }
        }
        .onChange(of: isActive) { _, active in
            if !active { isLinkSheetPresented = false }
        }
        .alert("这张照片的记录已变更", isPresented: Binding(
            get: { isActive && model.changedPhoto != nil },
            set: { if isActive && !$0 { model.dismissChangedPhoto() } }
        )) {
            Button("取消", role: .cancel) { model.dismissChangedPhoto() }
            Button("查看新版") {
                guard let occurrence = model.changedPhoto else { return }
                model.dismissChangedPhoto()
                Task {
                    await model.reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID)
                    if modeBinding.wrappedValue == .recap, model.selection?.payload != nil {
                        recapDetailItems = recapItemsForSelection()
                        isRecapDetailPresented = true
                    }
                }
            }
        }
        .focusedSceneValue(\.refreshLocalLibrary, isActive ? browseCommands.refreshLocalLibrary : nil)
        .focusedSceneValue(\.jumpToSourceDate,
                           isActive && model.asOf != nil && model.loadState != .loading ? browseCommands.revealSourceToday : nil)
        .focusedSceneValue(\.libraryBrowseMode, isActive && !isSearchPresented ? browseCommands.toolbarModeBinding : nil)
        .focusedSceneValue(\.libraryPhotoActions, libraryPhotoActions)
        // A completed apply may have downloaded a previously missing original;
        // re-read the local snapshot so the cache badges and detail image stop
        // showing stale state. This never fetches Today's image.
        .onChange(of: appModel.applyingPayloadKey) { oldValue, newValue in
            guard isActive, oldValue != nil, newValue == nil else { return }
            Task {
                await model.load()
                await browseCommands.refreshRecap()
            }
        }
        .alert(
            recap.pendingCleanup?.title ?? MacLocalizedString.resolve("确认操作", locale: WallpaperInterfaceLocale.current),
            isPresented: recapCleanupBinding,
            presenting: recap.pendingCleanup
        ) { action in
            Button("取消", role: .cancel) {
                recap.cancelPendingCleanup()
            }
            Button(role: .destructive) {
                Task {
                    await recap.confirmPendingCleanup(action)
                    await model.load()
                }
            } label: {
                Text(action.confirmLabel)
            }
        } message: { action in
            Text(action.message)
        }
    }

    private var suppressesPhotoActivity: Bool {
        !isActive || isLinkSheetPresented || model.changedPhoto != nil || recap.pendingCleanup != nil
            || appModel.isPreparingConsent || appModel.pendingWallpaperConfirmation != nil
            || appModel.isApplyingWallpaper
    }

    private var recapCleanupBinding: Binding<Bool> {
        Binding(
            get: { isActive && recap.pendingCleanup != nil },
            set: { newValue in
                if isActive && !newValue { recap.cancelPendingCleanup() }
            }
        )
    }

    private func openLibrarySearch() {
        guard isActive, !isSearchPresented else { return }
        searchOrigin = model.selection?.payload?.occurrence
        searchOriginMarket = model.market
        searchReadingAnchor = readingAnchor
        returnToRecapAfterSearch = isRecapDetailPresented
        returnToDetailAfterSearch = showCompactDetail
        isRecapDetailPresented = false
        showCompactDetail = false
        isSearchPresented = true
    }

    private var libraryPhotoActions: MacPhotoActions? {
        guard isActive, !isSearchPresented, !showsRecap, !isRecapDetailPresented,
              !isLinkSheetPresented, viewedPhoto == nil, !model.isLoadingSelection,
              model.changedPhoto == nil, recap.pendingCleanup == nil,
              let selection = model.selection, let payload = selection.payload else { return nil }
        if modeBinding.wrappedValue == .gallery {
            guard keyboardSelectionID == nil || keyboardSelectionID == payload.key,
                  model.visibleGalleryItems.contains(where: {
                      $0.id == payload.key && $0.wallpaperID == payload.wallpaperID
                  }) else { return nil }
        }
        let item = recapPhotoItem(payload.occurrence)
        let busy = appModel.applyingPayloadKey != nil || appModel.isPreparingConsent
            || appModel.isApplyingWallpaper || appModel.isDownloadingOriginal
            || appModel.pendingWallpaperConfirmation != nil
        let download: @MainActor () -> Void = {
            Task {
                if await model.downloadOriginal(for: payload) {
                    await recap.reload()
                }
            }
        }
        let apply: @MainActor () -> Void = { appModel.beginApplyWallpaper(for: payload) }
        return MacPhotoActions(
            preview: {
                if modeBinding.wrappedValue == .gallery {
                    galleryPreviewOrigin = payload.key
                }
                let items = model.visibleGalleryItems.map { recapPhotoItem($0.occurrence) }
                viewerItems = items.contains(where: { $0.id == item.id }) ? items : [item]
                viewedPhoto = item
            },
            favorite: { Task { await model.toggleFavorite(payload.wallpaperID) } },
            isFavorite: selection.day.content?.isFavorite == true,
            download: payload.hasOriginal || model.isDownloadingOriginal(for: payload) ? nil : download,
            apply: busy || appModel.displays.isEmpty ? nil : apply
        )
    }

    // MARK: Header

    private var browseCommands: LibraryBrowseCommands {
        let dismissSearch: (@MainActor () -> Void)? = isSearchPresented ? dismissSearchForToday : nil
        return LibraryBrowseCommands(
            model: model, recap: recap, mode: modeBinding, favoritePhoto: $favoritePhoto,
            isRecapDetailPresented: $isRecapDetailPresented, keyboardSelectionID: $keyboardSelectionID,
            dismissSearch: dismissSearch
        )
    }

    private func dismissSearchForToday() {
        isSearchPresented = false
        searchOrigin = nil
        searchOriginMarket = nil
        searchReadingAnchor = nil
        returnToDetailAfterSearch = false
        returnToRecapAfterSearch = false
    }

    // Keep the browsing controls with the retained content. Rebuilding the
    // window toolbar for every visit also forces AppKit to remeasure its tabs.
    private var header: some View {
        Group {
            if showsRecap {
                HStack(spacing: 12) {
                    recapSectionMenu
                    if recap.section == .favorites, let count = recap.favoriteRecap?.favoriteImageCount {
                        Text("\(count) 张")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 12)
                    browseActions
                }
            } else {
                LibraryHeaderLayout {
                    HStack { browserTitle }
                    HStack { browserControls }
                    browseActions
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, showsRecap ? 10 : 16)
    }

    private var recapSectionMenu: some View {
        Menu {
            Picker("回顾视图", selection: Binding(
                get: { recap.section },
                set: { recap.selectSection($0) }
            )) {
                ForEach(RecapSection.allCases) { section in
                    Text(verbatim: section.title(in: locale)).tag(section)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if recap.section == .favorites {
                Text("收藏图片")
            } else {
                Text(verbatim: recap.section.title(in: locale))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .font(.title2.weight(.semibold))
        .fixedSize()
        .frame(minHeight: 32)
        .accessibilityLabel("回顾视图")
        .accessibilityValue(Text(verbatim: recap.section.title(in: locale)))
        .help("回顾视图")
    }

    private var browseActions: some View {
        LibraryBrowseActions(
            commands: browseCommands, appModel: appModel, isLinkSheetPresented: $isLinkSheetPresented
        )
    }

    @ViewBuilder
    private var browserTitle: some View {
        if isSearchPresented {
            if !previousSearches.isEmpty {
                Button("返回上次搜索", action: restorePreviousSearch)
            } else {
                Text("搜索")
                    .font(.title2.weight(.semibold))
            }
        } else {
            switch modeBinding.wrappedValue {
            case .gallery: galleryTitleBlock
            case .calendar: calendarTitleBlock
            case .recap: EmptyView()
            }
        }
    }

    @ViewBuilder
    private var browserControls: some View {
        if isSearchPresented {
            searchFilterPicker
        } else {
            switch modeBinding.wrappedValue {
            case .gallery: LibraryScopePicker(model: model)
            case .calendar: calendarControls
            case .recap: EmptyView()
            }
        }
    }

    private var searchFilterPicker: some View {
        HStack(spacing: 8) {
            Picker("搜索", selection: searchFilterBinding) {
                Text("全部地区").tag(LibrarySearchFilter.allMarkets)
                Text("当前地区").tag(LibrarySearchFilter.currentMarket)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)

            Toggle(isOn: searchFavoritesBinding) {
                Label("仅收藏", systemImage: "heart.fill")
            }
            .toggleStyle(.button)
            Picker("来源年", selection: Binding(
                get: { model.searchYear },
                set: { model.setSearchYear($0) }
            )) {
                Text("全部年份").tag(Optional<Int>.none)
                ForEach(model.availableSearchYears, id: \.self) { year in
                    Text(String(year)).tag(Optional(year))
                }
            }
            .frame(width: 120)
        }
    }

    private var searchFilterBinding: Binding<LibrarySearchFilter> {
        Binding(
            get: { model.searchFilter },
            set: {
                model.setSearchMarket($0 == .currentMarket ? model.market : nil)
                model.setSearchFilter($0)
            }
        )
    }

    private var searchFavoritesBinding: Binding<Bool> {
        Binding(
            get: { model.searchFavoritesOnly },
            set: { model.setSearchFavoritesOnly($0) }
        )
    }

    private func restorePreviousSearch() {
        guard let level = previousSearches.popLast() else { return }
        model.setSearchMarket(level.market)
        model.setSearchFilter(level.filter)
        model.setSearchFavoritesOnly(level.favoritesOnly)
        model.setSearchYear(level.year)
        model.setSearchQuery(level.query)
        readingAnchor = level.anchor
        showCompactDetail = level.compactDetail
        if let occurrence = level.occurrence {
            Task { await model.reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID) }
        }
    }

    private var searchPresentationBinding: Binding<Bool> {
        Binding(
            get: { isSearchPresented },
            set: { isPresented in
                guard isActive else { return }
                if !isPresented && !previousSearches.isEmpty {
                    restorePreviousSearch()
                    return
                }
                isSearchPresented = isPresented
                if !isPresented {
                    if let occurrence = searchOrigin {
                        searchOrigin = nil
                        Task {
                            await model.reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID)
                        }
                    } else if let market = searchOriginMarket {
                        model.updateMarket(market)
                    }
                    searchOriginMarket = nil
                    readingAnchor = searchReadingAnchor
                    searchReadingAnchor = nil
                    if returnToRecapAfterSearch { isRecapDetailPresented = true }
                    if returnToDetailAfterSearch { showCompactDetail = true }
                    returnToRecapAfterSearch = false
                    returnToDetailAfterSearch = false
                }
            }
        )
    }

    /// The parent can own the gallery, calendar, or recap mode through an
    /// optional binding (for menu commands and window restoration); otherwise
    /// the view keeps local state.
    private var modeBinding: Binding<LibraryBrowseMode> {
        externalMode ?? $internalMode
    }


    // MARK: Notices

    private var hasNotices: Bool {
        model.errorMessage != nil
            || model.message != nil
            || recap.actionError != nil
            || recap.actionMessage != nil
    }

    private var notices: some View {
        VStack(spacing: 0) {
            if let error = model.errorMessage {
                notice(
                    text: error,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    showsRetry: true
                )
                Divider()
            }
            if let message = model.message {
                if model.missingPhotoKey != nil {
                    HStack {
                        Text(message)
                        Spacer()
                        if showingLinkedTodayPhoto {
                            Button("查看最新") { onGoToLatestToday() }
                        }
                        Button("重试") {
                            Task {
                                await model.retryMissingPhoto()
                                if modeBinding.wrappedValue == .recap, model.selection?.payload != nil {
                                    recapDetailItems = recapItemsForSelection()
                                    isRecapDetailPresented = true
                                }
                            }
                        }
                        Button("同步设置") { onOpenSyncSettings() }
                        Button("关闭") { model.dismissMessages() }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
                } else {
                    notice(
                        text: message,
                        systemImage: "heart.fill",
                        tint: .pink,
                        showsRetry: false
                    )
                }
                Divider()
            }
            if let error = recap.actionError {
                notice(
                    text: error,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    showsRetry: false,
                    onDismiss: { recap.dismissActionFeedback() }
                )
                Divider()
            }
            if let message = recap.actionMessage {
                notice(
                    text: message,
                    systemImage: "heart.fill",
                    tint: .pink,
                    showsRetry: false,
                    onDismiss: { recap.dismissActionFeedback() }
                )
                Divider()
            }
        }
    }

    private func notice(
        text: String,
        systemImage: String,
        tint: Color,
        showsRetry: Bool,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if showsRetry {
                Button("重试") {
                    Task { await model.load() }
                }
                .buttonStyle(.link)
                .font(.callout)
            }

            Button {
                if let onDismiss {
                    onDismiss()
                } else {
                    model.dismissMessages()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭提示")
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
        .background(tint.opacity(0.06))
    }

    // MARK: Content

    private var showsRecap: Bool {
        !isSearchPresented && modeBinding.wrappedValue == .recap
    }

    @ViewBuilder
    private var content: some View {
        if showsRecap {
            RecapView(
                model: recap,
                favoritePhoto: $favoritePhoto,
                preferredMarket: appModel.market,
                navigationVersion: navigationVersion,
                annualReturnYear: $annualReturnYear,
                selectedPhoto: model.selection?.payload?.occurrence,
                onOpenPhoto: { item, items in
                    guard let key = item.occurrenceID else { return }
                    detailHistory = []
                    recapDetailItems = items
                    isRecapDetailPresented = true
                    Task { await model.reveal(key: key, wallpaperID: item.wallpaperID) }
                },
                onSearchYear: { year in
                    searchOrigin = model.selection?.payload?.occurrence
                    searchOriginMarket = model.market
                    searchReadingAnchor = readingAnchor
                    model.setSearchMarket(recap.marketFilter)
                    model.setSearchFilter(recap.marketFilter == nil ? .allMarkets : .currentMarket)
                    model.setSearchFavoritesOnly(true)
                    model.setSearchYear(year)
                    model.setSearchQuery("")
                    showCompactDetail = false
                    isSearchPresented = true
                },
                onOpenOccurrence: { occurrenceID, wallpaperID in
                    detailHistory = []
                    recapDetailItems = recapItemsForSelection(selectedID: wallpaperID)
                    isRecapDetailPresented = true
                    Task { await model.reveal(key: occurrenceID, wallpaperID: wallpaperID) }
                },
                onOpenCalendar: {
                    model.goToMonth(year: recap.selectedYear, month: recap.selectedMonth)
                    modeBinding.wrappedValue = .calendar
                },
                onOpenGallery: {
                    model.goToMonth(year: recap.selectedYear, month: recap.selectedMonth)
                    modeBinding.wrappedValue = .gallery
                },
                onDownloadFavorite: { id in
                    guard let entry = recap.favoriteEntry(for: id),
                          let occurrence = recap.latestOccurrence(for: entry),
                          let payload = await model.service.cachedPayload(
                              for: occurrence.id, wallpaperID: id
                          ) else { return }
                    _ = await model.downloadOriginal(for: payload)
                }
            )
            .environment(\.daybreakActivitySuppressed, suppressesPhotoActivity)
        } else if !isSearchPresented && model.month == nil {
            if model.selection != nil || model.isLoadingSelection {
                ScrollView {
                    detailRail
                        .padding(.horizontal, 28)
                        .padding(.top, 24)
                        .padding(.bottom, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch model.loadState {
                case .failed(let message):
                    failureState(message)
                default:
                    loadingState
                }
            }
        } else {
            ScrollViewReader { scrollProxy in
                GeometryReader { proxy in
                    if proxy.size.width >= 900 {
                        wideLayout(detailWidth: 332)
                    } else {
                        compactLayout
                    }
                }
                .onChange(of: galleryFocusRequest) { _, focused in
                    guard let focused else { return }
                    scrollProxy.scrollTo(focused, anchor: .center)
                    Task { @MainActor in
                        await Task.yield()
                        guard galleryFocusRequest == focused else { return }
                        galleryFocus = focused
                        galleryFocusRequest = nil
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Wide windows keep the selected-day detail in a stable trailing rail so
    /// choosing a photo or calendar day never hides the result below the fold.
    private func wideLayout(detailWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                browserColumn
                    .padding(.horizontal, 28)
                    .padding(.top, 24)
                    .padding(.bottom, 36)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsDetailRail {
                Divider()

                ScrollView {
                    detailRail
                        .scrollTargetLayout()
                        .padding(.horizontal, 22)
                        .padding(.top, 24)
                        .padding(.bottom, 36)
                }
                .scrollPosition(id: $readingAnchor)
                .frame(width: detailWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if showCompactDetail && showsDetailRail {
                    Button {
                        restoreGalleryFocus = true
                        showCompactDetail = false
                    } label: {
                        Label("返回列表", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .onExitCommand {
                        restoreGalleryFocus = true
                        showCompactDetail = false
                    }
                    detailRail
                        .frame(maxWidth: 640, alignment: .leading)
                        .onExitCommand {
                            restoreGalleryFocus = true
                            showCompactDetail = false
                        }
                } else {
                    browserColumn
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 36)
        }
        .scrollPosition(id: showCompactDetail ? $readingAnchor : .constant(nil))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var showsDetailRail: Bool {
        model.selection != nil || model.isLoadingSelection
    }

    private func recapItemsForSelection(selectedID: WallpaperID? = nil) -> [MemoryGalleryItem] {
        if recap.section == .favorites, let favorites = recap.favoriteRecap {
            let selectedID = selectedID ?? model.selection?.payload?.wallpaperID
            let month = favorites.months.first { month in
                selectedID.map { month.imageIDs.contains($0) } ?? false
            }
            let entries = favorites.entries.filter { entry in
                if let month { return month.imageIDs.contains(entry.wallpaperID) }
                return !entry.isDated
            }
            return entries.map { entry in
                let occurrence = recap.latestOccurrence(for: entry)
                return MemoryGalleryItem(
                    favorite: entry,
                    dateText: RecapCopy.favoriteDateRange(entry),
                    title: occurrence.flatMap { recap.title(for: $0) } ?? recap.title(for: entry.wallpaperID),
                    sourceText: RecapCopy.marketsLabel(entry.markets, in: locale),
                    isFavorite: recap.isFavorite(entry.wallpaperID),
                    occurrences: entry.occurrences.map {
                        MemoryGalleryOccurrence(
                            id: $0.id,
                            dateText: $0.localDate.iso8601,
                            sourceText: RecapCopy.marketLabel($0.market, in: locale),
                            title: recap.title(for: $0)
                        )
                    }
                )
            }
        }
        let occurrences = GalleryOccurrenceSelector.uniqueSorted(
            recap.monthlyRecap?.days.flatMap(\.occurrences) ?? [],
            preferredMarket: recap.marketFilter
        )
        return occurrences.map(recapPhotoItem)
    }

    private func recapPhotoItem(_ occurrence: WallpaperOccurrence) -> MemoryGalleryItem {
        recap.photoItem(occurrence, locale: locale)
    }

    private func viewerBinding(inRecap: Bool) -> Binding<MemoryGalleryItem?> {
        Binding(
            get: { isActive && isRecapDetailPresented == inRecap ? viewedPhoto : nil },
            set: { if isActive { viewedPhoto = $0 } }
        )
    }

    private func fullPhotoViewer(_ item: MemoryGalleryItem, close: @escaping () -> Void) -> some View {
        FullPhotoViewer(
            items: viewerItems,
            initial: item,
            urls: { id in
                (thumbnail: recap.thumbnailURL(for: id), original: recap.originalURL(for: id))
            },
            isFavorite: { recap.isFavorite($0) },
            toggleFavorite: { id in Task { await model.toggleFavorite(id) } },
            download: { id in
                guard let occurrence = viewerItems.first(where: { $0.wallpaperID == id })?.occurrenceID,
                      let payload = await model.service.cachedPayload(for: occurrence, wallpaperID: id)
                else { return }
                _ = await model.downloadOriginal(for: payload)
            },
            onSelect: { item in
                // A gallery preview must leave the original grid and selection
                // mounted. Only paging from a detail view changes that detail.
                guard galleryPreviewOrigin == nil, let key = item.occurrenceID else { return }
                Task { await model.reveal(key: key, wallpaperID: item.wallpaperID) }
            },
            onClose: close
        )
        .environment(\.daybreakActivitySuppressed, suppressesPhotoActivity)
    }

    private var detailRail: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showingLinkedTodayPhoto {
                Button("查看最新") { onGoToLatestToday() }
            }
            if let previous = detailHistory.last {
                Button("返回上一张") {
                    detailHistory.removeLast()
                    readingAnchor = previous.anchor
                    Task {
                        await model.reveal(
                            key: previous.occurrence.id,
                            wallpaperID: previous.occurrence.wallpaperID
                        )
                    }
                }
            }
            if isRecapDetailPresented, let occurrence = model.selection?.payload?.occurrence {
                Button("在日历中查看") {
                    isRecapDetailPresented = false
                    model.updateMarket(occurrence.market)
                    modeBinding.wrappedValue = .calendar
                    Task { await model.reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID) }
                }
            }
            Text("日期详情")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            LibraryDetailPanel(
                model: model,
                recap: recap,
                appModel: appModel,
                pendingFullPhoto: $pendingFullPhoto,
                collection: isRecapDetailPresented ? recapDetailItems : nil,
                viewedPhoto: $viewedPhoto,
                viewerItems: $viewerItems,
                activityEnabled: !isSearchPresented && !suppressesPhotoActivity,
                onOpenHistory: { occurrence in
                    if let current = model.selection?.payload?.occurrence {
                        detailHistory.append((occurrence: current, anchor: readingAnchor))
                        readingAnchor = nil
                    }
                    Task { await model.reveal(key: occurrence.id, wallpaperID: occurrence.wallpaperID) }
                }
            ) { query in
                if isSearchPresented {
                    previousSearches.append(SearchLevel(
                        query: model.searchQuery, filter: model.searchFilter,
                        market: model.searchMarket ?? model.market,
                        favoritesOnly: model.searchFavoritesOnly, year: model.searchYear,
                        occurrence: model.selection?.payload?.occurrence, anchor: readingAnchor,
                        compactDetail: showCompactDetail
                    ))
                } else {
                    searchOrigin = model.selection?.payload?.occurrence
                    searchOriginMarket = model.market
                    searchReadingAnchor = readingAnchor
                    returnToRecapAfterSearch = isRecapDetailPresented
                    returnToDetailAfterSearch = showCompactDetail
                }
                model.setSearchMarket(nil)
                model.setSearchFilter(.allMarkets)
                model.setSearchYear(nil)
                model.setSearchFavoritesOnly(false)
                model.setSearchQuery(query)
                isRecapDetailPresented = false
                showCompactDetail = false
                isSearchPresented = true
            }
        }
    }

    @ViewBuilder
    private var browserColumn: some View {
        if isSearchPresented {
            LibrarySearchResultsView(model: model, onSelect: { showCompactDetail = true })
        } else {
            switch modeBinding.wrappedValue {
            case .gallery:
                galleryPanel
            case .calendar:
                calendarPanel
            case .recap:
                EmptyView()
            }
        }
    }

    // MARK: Loading and failure

    private var loadingState: some View {
        VStack(spacing: 18) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在读取本地历史…")
                    .font(.callout.weight(.medium))
            }
            Text("只显示本机实际归档的日期，不会补造图片或介绍。")
                .font(.caption)
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 158, maximum: 240), spacing: 16)],
                spacing: 20
            ) {
                ForEach(0..<6, id: \.self) { _ in
                    loadingTile
                }
            }
            .frame(maxWidth: 820)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    private var loadingTile: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.10))
                .aspectRatio(3.0 / 2.0, contentMode: .fit)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.12))
                .frame(width: 86, height: 8)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.08))
                .frame(height: 9)
        }
    }

    private func failureState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("无法读取本地历史")
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: false, vertical: true)
            Button("重新读取") {
                Task { await model.load() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("图库与日历只读取本机缓存，不会联网补造缺失的日期。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    // MARK: Gallery

    private var galleryPanel: some View {
        VStack(alignment: .leading, spacing: 20) {


            if model.originalsOnly && model.isVerifyingOriginals {
                ProgressView("正在检查本机原图…")
            } else if model.originalsOnly && model.visibleGalleryItems.isEmpty {
                emptyOriginals
            } else if model.scope == .favorites && model.visibleGalleryItems.isEmpty && recap.favoriteImageCount > 0 {
                otherFavorites
            } else if model.galleryItems.isEmpty {
                emptyGallery
            } else if model.visibleGalleryItems.isEmpty {
                emptyFavorites
            } else {
                LibraryGalleryGrid(
                    model: model, recap: recap,
                    showsThumbnails: isActive || retainsGalleryThumbnails,
                    galleryFocus: $galleryFocus, restoreGalleryFocus: $restoreGalleryFocus,
                    keyboardSelectionID: $keyboardSelectionID, galleryFocusRequest: $galleryFocusRequest,
                    showCompactDetail: $showCompactDetail, detailHistory: $detailHistory,
                    galleryPreviewOrigin: $galleryPreviewOrigin, viewerItems: $viewerItems, viewedPhoto: $viewedPhoto
                )
            }

            coverageNote
        }
        // Keep the existing image layers across a quick round trip. Stop
        // loading immediately, then release the hidden grid's images together.
        .task(id: isActive) {
            if isActive {
                retainsGalleryThumbnails = true
            } else if retainsGalleryThumbnails {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                retainsGalleryThumbnails = false
            }
        }
    }

    private var galleryTitleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("图库")
                .font(.title2.weight(.semibold))
            Text(gallerySummary)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var gallerySummary: String {
        switch model.scope {
        case .all:
            return MacLocalizedString.resolve("\(model.galleryItems.count) 天 · 按来源日期倒序", locale: WallpaperInterfaceLocale.current)
        case .favorites:
            return MacLocalizedString.resolve("\(model.visibleGalleryItems.count) 张 · 按图片去重", locale: WallpaperInterfaceLocale.current)
        }
    }

    /// Favorites already shown in the selected market's grid are omitted from
    /// the recap disclosure, so the same image is never listed twice on one
    /// screen. Other markets and undated favorites remain available here.
    private var otherRegionFavoriteEntries: [FavoriteEntry] {
        guard let favoriteRecap = recap.favoriteRecap else { return [] }
        let visible = Set(model.visibleGalleryItems.map(\.wallpaperID))
        return favoriteRecap.entries.filter { !visible.contains($0.id) }
    }

    private func favoriteRecapMonths(_ months: [FavoriteMonth]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最早记录月份")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 132, maximum: 200), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(months) { month in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(String(month.year))年\(month.month)月")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        Text("\(month.imageCount) 张")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(nsColor: .quaternaryLabelColor).opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
            }
        }
    }

    private var emptyGallery: some View {
        emptyState(
            systemImage: "photo.on.rectangle.angled",
            title: "本地区还没有本地记录",
            message: "连接网络并在「今日」刷新后，已归档的日期会出现在这里。也可以切换到日历，查看本机哪些日期尚未记录。",
            primaryTitle: "打开日历",
            primaryAction: {
                modeBinding.wrappedValue = .calendar
            },
            secondaryTitle: "重新读取",
            secondaryAction: {
                Task { await model.load() }
            }
        )
    }

    private var emptyOriginals: some View {
        emptyState(
            systemImage: "photo.badge.exclamationmark",
            title: "没有符合条件的本机原图",
            message: "缩略图和其他设备上的原图不计入此筛选。",
            primaryTitle: "清除原图筛选",
            primaryAction: { model.setOriginalsOnly(false) }
        )
    }

    private var otherFavorites: some View {
        VStack(spacing: 12) {
            if let favorites = recap.favoriteRecap, favorites.undatedFavoriteImageCount == favorites.entries.count {
                Text("已收藏 \(favorites.undatedFavoriteImageCount) 张，暂无来源日期")
                    .font(.title3.weight(.semibold))
            } else {
                Text("当前地区没有匹配的收藏")
                    .font(.title3.weight(.semibold))
            }
            Text("其他地区或无日期的收藏可在收藏回顾中查看。")
                .foregroundStyle(.secondary)
            Button("打开收藏回顾") {
                recap.selectSection(.favorites)
                modeBinding.wrappedValue = .recap
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyFavorites: some View {
        emptyState(
            systemImage: "heart",
            title: "本地区还没有收藏图片",
            message: "在所选日期的详情中点击收藏。收藏按图片记录，同一图片出现在多个日期或地区时不会重复计数。",
            primaryTitle: "显示全部记录",
            primaryAction: {
                model.setScope(.all)
            }
        )
    }

    private func emptyState(
        systemImage: String,
        title: LocalizedStringKey,
        message: LocalizedStringKey,
        primaryTitle: LocalizedStringKey? = nil,
        primaryAction: (() -> Void)? = nil,
        secondaryTitle: LocalizedStringKey? = nil,
        secondaryAction: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                    .frame(width: 62, height: 62)
                Image(systemName: systemImage)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)

            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
                .fixedSize(horizontal: false, vertical: true)

            if primaryTitle != nil || secondaryTitle != nil {
                HStack(spacing: 8) {
                    if let primaryTitle, let primaryAction {
                        Button(primaryTitle, action: primaryAction)
                            .buttonStyle(.borderedProminent)
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(secondaryTitle, action: secondaryAction)
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280)
        .padding(.vertical, 20)
    }

    private var coverageNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.caption)
                .accessibilityHidden(true)
            Text("只显示本机实际记录。没有记录不代表 Bing 当天没有发布，也不会在回顾统计中补成 0 张。")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    // MARK: Calendar

    private var calendarPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let month = model.month {
                calendarGrid(month)
            } else {
                Text("正在生成本月日历…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            }

            calendarLegend
            coverageNote
        }
    }

    private var calendarTitleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: LibraryDateFormat.monthTitle(
                year: model.monthKey.year,
                month: model.monthKey.month
            ))
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            if let month = model.month {
                Text(monthSummary(month))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("正在读取本月记录")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func monthSummary(_ month: TimelineMonth) -> String {
        var parts = [
            MacLocalizedString.resolve("有记录 \(month.observedDayCount) 天", locale: WallpaperInterfaceLocale.current),
            MacLocalizedString.resolve("未记录 \(month.notRecordedDayCount) 天", locale: WallpaperInterfaceLocale.current)
        ]
        if month.storyAvailableDayCount > 0 {
            parts.append(MacLocalizedString.resolve("含介绍 \(month.storyAvailableDayCount) 天", locale: WallpaperInterfaceLocale.current))
        }
        if month.futureDayCount > 0 {
            parts.append(MacLocalizedString.resolve("未来 \(month.futureDayCount) 天", locale: WallpaperInterfaceLocale.current))
        }
        if month.beforeObservationStartDayCount > 0 {
            parts.append(MacLocalizedString.resolve("更早 \(month.beforeObservationStartDayCount) 天", locale: WallpaperInterfaceLocale.current))
        }
        return parts.joined(separator: " · ")
    }

    private var calendarControls: some View {
        HStack(spacing: 6) {
            Button {
                model.goToPreviousMonth()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 16)
            }
            .buttonStyle(.bordered)
            .help("上一个月")
            .accessibilityLabel("上一个月")

            Button {
                model.goToNextMonth()
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 16)
            }
            .buttonStyle(.bordered)
            .disabled(!model.canGoToNextMonth)
            .help("下一个月")
            .accessibilityLabel("下一个月")

            Button("本月") {
                model.goToCurrentMonth()
            }
            .buttonStyle(.bordered)
            .disabled(model.isShowingCurrentMonth)
            .help("回到所选地区的当前来源月份")
        }
    }

    private func calendarGrid(_ month: TimelineMonth) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7),
            spacing: 6
        ) {
            ForEach(
                Array(LibraryDateFormat.weekdaySymbols.enumerated()),
                id: \.offset
            ) { _, symbol in
                Text(verbatim: symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            ForEach(
                Array(0..<LibraryCalendarMath.leadingBlankCount(in: month)),
                id: \.self
            ) { _ in
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxHeight: 112)
                    .accessibilityHidden(true)
            }
            ForEach(month.days) { day in
                LibraryCalendarDayCell(
                    model: model,
                    day: day,
                    isSelected: model.selectedDate == day.date,
                    onSelect: {
                        showCompactDetail = true
                        Task { await model.selectDate(day.date) }
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }



    private var calendarLegend: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 116), spacing: 12)],
            alignment: .leading,
            spacing: 6
        ) {
            legendItem(systemImage: "circle.fill", text: "有记录", tint: .accentColor)
            legendItem(systemImage: "photo.fill", text: "图片已缓存", tint: .secondary)
            legendItem(systemImage: "text.book.closed.fill", text: "有介绍", tint: .secondary)
            legendItem(systemImage: "heart.fill", text: "收藏", tint: .pink)
            legendItem(systemImage: "questionmark.circle", text: "未记录", tint: .secondary)
            legendItem(
                systemImage: "circle.dashed",
                text: "未来或更早",
                tint: Color(nsColor: .tertiaryLabelColor)
            )
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    private func legendItem(systemImage: String, text: LocalizedStringKey, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 11)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}


/// Menu commands and the native controls act on the same live bindings.
/// Avoid capturing the whole page (including its activation and focus state)
/// in every button and segment on each window section switch.
@MainActor
private struct LibraryBrowseCommands: DynamicProperty {
    let model: LibraryModel
    let recap: RecapScreenModel
    @Binding var mode: LibraryBrowseMode
    @Binding var favoritePhoto: WallpaperID?
    @Binding var isRecapDetailPresented: Bool
    @Binding var keyboardSelectionID: OccurrenceKey?
    let dismissSearch: (@MainActor () -> Void)?

    /// Toolbar switches inherit the recap month; direct navigation to a date does not.
    var toolbarModeBinding: Binding<LibraryBrowseMode> {
        Binding(
            get: { mode },
            set: { newMode in
                if mode == .recap && newMode != .recap {
                    model.goToMonth(year: recap.selectedYear, month: recap.selectedMonth)
                }
                mode = newMode
            }
        )
    }

    func revealSourceToday() {
        guard let asOf = model.asOf else { return }
        dismissSearch?()
        isRecapDetailPresented = false
        keyboardSelectionID = nil
        mode = .calendar
        model.goToCurrentMonth()
        Task { await model.selectDate(asOf) }
    }

    func refreshLocalLibrary() {
        guard model.loadState != .loading, !recap.isLoading else { return }
        Task {
            await model.load()
            await refreshRecap()
        }
    }

    func refreshRecap() async {
        // RecapView resolves pending favorite links from a fresh repository read.
        guard favoritePhoto == nil else { return }
        if mode != .recap && (recap.selectedYear != model.monthKey.year || recap.selectedMonth != model.monthKey.month) {
            await syncRecapMonth()
        } else {
            await recap.reload(using: model.snapshot, includeYear: mode == .recap)
        }
    }

    func syncRecapMonth() async {
        let key = model.monthKey
        if recap.selectedYear != key.year || recap.selectedMonth != key.month || recap.monthlyRecap == nil {
            await recap.openMonth(year: key.year, month: key.month, using: model.snapshot, includeYear: false)
        }
    }
}

private struct LibraryBrowseActions: View {
    var commands: LibraryBrowseCommands
    let appModel: AppModel
    @Binding var isLinkSheetPresented: Bool
    @Environment(\.locale) private var locale

    private var model: LibraryModel { commands.model }

    var body: some View {
        HStack(spacing: 12) {
            IconSegmentedControl(
                selection: commands.toolbarModeBinding,
                segments: LibraryBrowseMode.allCases.map {
                    IconSegmentedControl<LibraryBrowseMode>.Segment(
                        value: $0, title: $0.title(in: locale), systemImage: $0.systemImage
                    )
                },
                locale: locale
            )
            .fixedSize()
            .help("在照片图库、整月日历与回顾之间切换")
            .accessibilityLabel("图库、日历或回顾")

            ControlGroup {
                marketMenu
                Button(action: commands.revealSourceToday) {
                    Label("跳到来源今天", systemImage: "calendar.badge.clock")
                }
                .disabled(model.asOf == nil || model.loadState == .loading)
                .help(
                    model.asOf.map {
                        MacLocalizedString.resolve("跳到来源今天（\(libraryLongDate($0))）", locale: WallpaperInterfaceLocale.current)
                    } ?? MacLocalizedString.resolve("来源日期未知", locale: WallpaperInterfaceLocale.current)
                )

                Menu {
                    Button {
                        isLinkSheetPresented = true
                    } label: {
                        Label("打开 Daybreak 链接…", systemImage: "link")
                            .labelStyle(.titleAndIcon)
                    }
                    Button(action: commands.refreshLocalLibrary) {
                        Label("刷新本地记录", systemImage: "arrow.clockwise")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(model.loadState == .loading || commands.recap.isLoading)
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .help("更多")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
        }
    }

    private var marketMenuOptions: [Market] {
        if model.market != appModel.market && !model.availableMarkets.contains(appModel.market) {
            return [appModel.market] + model.availableMarkets
        }
        return model.availableMarkets
    }

    private var marketMenu: some View {
        Menu {
            if marketMenuOptions.isEmpty {
                Text("没有已缓存图片的地区")
                    .disabled(true)
            } else {
                ForEach(marketMenuOptions, id: \.self) { market in
                    Button {
                        model.updateMarket(market)
                    } label: {
                        let name = LocalePresentation.marketName(for: market, in: locale)
                        if market == model.market {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: name)
                        }
                    }
                }
            }
            Divider()
            Button("将当前地区设为每日来源") {
                appModel.selectMarket(.explicit(model.market))
            }
        } label: {
            Label("地区", systemImage: "globe")
        }
        .accessibilityValue(Text(verbatim: LocalePresentation.marketName(for: model.market, in: locale)))
        .disabled(appModel.isApplyingWallpaper)
    }
}

private struct LibraryScopePicker: View {
    let model: LibraryModel

    var body: some View {
        HStack {
            Picker("范围", selection: Binding(get: { model.scope }, set: model.setScope)) {
                Text("全部").tag(LibraryScope.all)
                Text("收藏").tag(LibraryScope.favorites)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 136)
            .help("显示全部记录或只显示收藏图片")
            .accessibilityLabel("图库范围")
            Toggle("本机有原图", isOn: Binding(get: { model.originalsOnly }, set: model.setOriginalsOnly))
                .toggleStyle(.button)
        }
    }
}

/// Measure the same native controls we display. Trying two complete headers
/// in ViewThatFits creates a second set of AppKit controls during layout.
private struct LibraryHeaderLayout: Layout {
    private struct Metrics {
        let width: CGFloat
        let title: CGSize
        let filters: CGSize
        let actions: CGSize
        let wraps: Bool
        let firstHeight: CGFloat

        init(width proposedWidth: CGFloat?, subviews: LayoutSubviews) {
            let idealTitle = subviews[0].sizeThatFits(.unspecified)
            filters = subviews[1].sizeThatFits(.unspecified)
            actions = subviews[2].sizeThatFits(.unspecified)
            let idealWidth = idealTitle.width + 44 + filters.width + 16 + actions.width
            width = proposedWidth.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth
            wraps = width < idealWidth
            title = wraps ? subviews[0].sizeThatFits(
                ProposedViewSize(width: max(0, width - actions.width - 44), height: nil)
            ) : idealTitle
            firstHeight = max(title.height, actions.height, wraps ? 0 : filters.height)
        }

        var size: CGSize {
            CGSize(width: width, height: firstHeight + (wraps ? 12 + filters.height : 0))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        Metrics(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = Metrics(width: bounds.width, subviews: subviews)
        let centerY = bounds.minY + m.firstHeight / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: centerY),
                          anchor: .leading, proposal: ProposedViewSize(m.title))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: centerY),
                          anchor: .trailing, proposal: ProposedViewSize(m.actions))
        let filtersOrigin = m.wraps
            ? CGPoint(x: bounds.minX, y: bounds.minY + m.firstHeight + 12 + m.filters.height / 2)
            : CGPoint(x: bounds.maxX - m.actions.width - 16 - m.filters.width, y: centerY)
        subviews[1].place(at: filtersOrigin, anchor: .leading, proposal: ProposedViewSize(m.filters))
    }
}

private struct LibraryMemoryArtwork: View {
    let model: LibraryModel
    let item: LibraryGalleryItem?
    let maxPixelSize: CGFloat

    @Environment(\.daybreakLibraryActive) private var isActive
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.10))

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: item == nil ? "photo" : "photo.on.rectangle")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .task(id: "\(String(describing: item?.id))|\(isActive)") {
            guard !Task.isCancelled else { return }
            image = nil
            guard isActive, let item else { return }
            let loaded = await model.galleryImage(
                for: item,
                maxPixelSize: max(Int(maxPixelSize.rounded()), 1)
            )
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}



private extension RecapScreenModel {
    func photoItem(_ occurrence: WallpaperOccurrence, locale: Locale) -> MemoryGalleryItem {
        MemoryGalleryItem(
            id: occurrence.id.description,
            occurrenceID: occurrence.id,
            wallpaperID: occurrence.wallpaperID,
            dateText: occurrence.localDate.iso8601,
            title: self.title(for: occurrence),
            sourceText: LocalePresentation.marketName(for: occurrence.market, in: locale),
            isFavorite: self.isFavorite(occurrence.wallpaperID)
        )
    }
}

/// Keep the page's toolbar, search and presentation changes out of the lazy
/// grid. Pass the state used by its actions, not closures capturing LibraryView.
private struct LibraryGalleryGrid: View {
    let model: LibraryModel
    let recap: RecapScreenModel
    let showsThumbnails: Bool
    var galleryFocus: FocusState<OccurrenceKey?>.Binding
    @Binding var restoreGalleryFocus: Bool
    @Binding var keyboardSelectionID: OccurrenceKey?
    @Binding var galleryFocusRequest: OccurrenceKey?
    @Binding var showCompactDetail: Bool
    @Binding var detailHistory: [(occurrence: WallpaperOccurrence, anchor: String?)]
    @Binding var galleryPreviewOrigin: OccurrenceKey?
    @Binding var viewerItems: [MemoryGalleryItem]
    @Binding var viewedPhoto: MemoryGalleryItem?
    @Environment(\.locale) private var locale
    @State private var galleryWidth: CGFloat = 0

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            ForEach(model.gallerySections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: LibraryDateFormat.monthTitle(
                            year: section.key.year,
                            month: section.key.month
                        ))
                            .font(.headline.weight(.semibold))
                        Spacer(minLength: 8)
                        Text("\(section.items.count) 天")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                    LazyVGrid(columns: galleryColumns, alignment: .leading, spacing: 16) {
                        ForEach(section.items) { item in
                            LibraryGalleryCell(
                                model: model,
                                item: item,
                                isSelected: isSelected(item),
                                showsThumbnail: showsThumbnails,
                                restoreFocus: $restoreGalleryFocus,
                                galleryFocus: galleryFocus,
                                onMove: { direction in moveGalleryFocus(from: item, direction: direction) },
                                onPreview: { previewGalleryItem(item) },
                                onSelect: {
                                    keyboardSelectionID = nil
                                    detailHistory = []
                                    showCompactDetail = true
                                    Task { await model.selectGalleryItem(item.occurrence) }
                                }
                            )
                            .id(item.id)
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { galleryWidth = $0 }
    }

    private var galleryColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 158, maximum: 240), spacing: 16, alignment: .top)]
    }

    private func isSelected(_ item: LibraryGalleryItem) -> Bool {
        model.selection?.payload?.key == item.occurrence.id
            && model.selection?.payload?.wallpaperID == item.wallpaperID
    }

    private func previewGalleryItem(_ item: LibraryGalleryItem) {
        galleryPreviewOrigin = item.id
        let items = model.visibleGalleryItems.map { recap.photoItem($0.occurrence, locale: locale) }
        viewerItems = items
        viewedPhoto = items.first { $0.occurrenceID == item.id } ?? recap.photoItem(item.occurrence, locale: locale)
    }

    private func moveGalleryFocus(from item: LibraryGalleryItem, direction: MoveCommandDirection) {
        let sections = model.gallerySections
        guard let sectionIndex = sections.firstIndex(where: { $0.items.contains(where: { $0.id == item.id }) }),
              let itemIndex = sections[sectionIndex].items.firstIndex(where: { $0.id == item.id }) else { return }
        let columns = max(1, Int((galleryWidth + 16) / 174))
        let column = itemIndex % columns
        var targetSection = sectionIndex
        var targetIndex = itemIndex
        switch direction {
        case .left:
            targetIndex -= 1
            if targetIndex < 0, targetSection > 0 {
                targetSection -= 1
                targetIndex = sections[targetSection].items.count - 1
            }
        case .right:
            targetIndex += 1
            if targetIndex >= sections[targetSection].items.count, targetSection + 1 < sections.count {
                targetSection += 1
                targetIndex = 0
            }
        case .up:
            targetIndex -= columns
            if targetIndex < 0, targetSection > 0 {
                targetSection -= 1
                let count = sections[targetSection].items.count
                targetIndex = min(((count - 1) / columns) * columns + column, count - 1)
            }
        case .down:
            targetIndex += columns
            let count = sections[targetSection].items.count
            if targetIndex >= count {
                if itemIndex / columns < (count - 1) / columns {
                    targetIndex = count - 1
                } else if targetSection + 1 < sections.count {
                    targetSection += 1
                    targetIndex = min(column, sections[targetSection].items.count - 1)
                }
            }
        @unknown default:
            return
        }
        guard sections[targetSection].items.indices.contains(targetIndex) else { return }
        let target = sections[targetSection].items[targetIndex]
        keyboardSelectionID = target.id
        galleryFocusRequest = target.id
        detailHistory = []
        Task { await model.selectGalleryItem(target.occurrence) }
    }
}

/// Only the focus hook needs the page's activation state, not the cell's
/// caption, accessibility description or context menu.
private struct GalleryFocusRestoration: ViewModifier {
    let id: OccurrenceKey
    let isSelected: Bool
    @Binding var restoreFocus: Bool
    var galleryFocus: FocusState<OccurrenceKey?>.Binding
    @AccessibilityFocusState private var accessibilityFocused: Bool
    @Environment(\.daybreakLibraryActive) private var isActive

    func body(content: Content) -> some View {
        content
            .focused(galleryFocus, equals: id)
            .accessibilityFocused($accessibilityFocused)
            .onAppear {
                if isActive && restoreFocus && isSelected {
                    galleryFocus.wrappedValue = id
                    accessibilityFocused = true
                    restoreFocus = false
                }
            }
    }
}

// MARK: - Gallery cell
private struct LibraryGalleryCell: View {
    let model: LibraryModel
    let item: LibraryGalleryItem
    let isSelected: Bool
    let showsThumbnail: Bool
    @Binding var restoreFocus: Bool
    var galleryFocus: FocusState<OccurrenceKey?>.Binding
    let onMove: (MoveCommandDirection) -> Void
    let onPreview: () -> Void
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                cover
                caption
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .modifier(GalleryFocusRestoration(
            id: item.id, isSelected: isSelected, restoreFocus: $restoreFocus, galleryFocus: galleryFocus
        ))
        .onMoveCommand(perform: onMove)
        .onKeyPress(.return) {
            onSelect()
            return .handled
        }
        .onKeyPress(.space) {
            onPreview()
            return .handled
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .help(MacLocalizedString.resolve("\(libraryLongDate(item.date)) · \(displayTitle)", locale: WallpaperInterfaceLocale.current))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("打开这一天的图片和介绍")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .contextMenu {
            Button {
                Task { await model.toggleFavorite(item.wallpaperID) }
            } label: {
                Label(
                    item.isFavorite ? "取消收藏" : "收藏",
                    systemImage: item.isFavorite ? "heart.slash" : "heart"
                )
            }
            Button("查看这一天", action: onSelect)
        }
    }

    private var cover: some View {
        Rectangle()
        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.10))
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .overlay {
            if showsThumbnail {
                LibraryGalleryThumbnail(model: model, item: item)
                    .id(item.hasThumbnail ? item.wallpaperID : nil)
            }
        }
        .overlay(alignment: .topLeading) {
            if isHovering {
                coverBadges
                    .padding(8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if item.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.pink)
                    .padding(6)
                    .background(.black.opacity(0.42), in: Circle())
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if isSelected || isHovering {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            }
        }
        .shadow(
            color: .black.opacity(isHovering ? 0.14 : 0),
            radius: 10,
            y: 4
        )
    }

    @ViewBuilder
    private var coverBadges: some View {
        HStack(spacing: 5) {
            if item.hasStory {
                coverBadge(systemImage: "text.book.closed.fill")
            } else if item.hasUnavailableStory {
                coverBadge(systemImage: "text.book.closed")
            }
            if item.hasOriginal {
                Text("原图")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.48), in: Capsule())
            }
        }
        .accessibilityHidden(true)
    }

    private func coverBadge(systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(5)
            .background(.black.opacity(0.48), in: Circle())
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(displayTitle)
                .font(.body.weight(.medium))
                .foregroundStyle(item.title == nil ? Color.secondary : Color.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 5) {
                Text(verbatim: libraryMonthDay(item.date))
                    .font(.caption.weight(.medium).monospacedDigit())
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(verbatim: libraryWeekday(item.date))
                    .font(.caption)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
        }
    }

    private var displayTitle: String {
        item.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current)
    }

    private var borderColor: Color {
        if isSelected { return .accentColor }
        return Color(nsColor: .secondaryLabelColor).opacity(0.55)
    }

    private var borderWidth: CGFloat {
        if isSelected { return 2.5 }
        return 1
    }

    private var accessibilityLabel: String {
        var parts = [libraryLongDate(item.date), displayTitle]
        parts.append(item.isFavorite ? MacLocalizedString.resolve("已收藏", locale: WallpaperInterfaceLocale.current) : MacLocalizedString.resolve("未收藏", locale: WallpaperInterfaceLocale.current))
        parts.append(
            item.hasThumbnail
                ? MacLocalizedString.resolve("缩略图已缓存", locale: WallpaperInterfaceLocale.current)
                : MacLocalizedString.resolve("缩略图未缓存", locale: WallpaperInterfaceLocale.current)
        )
        parts.append(
            item.hasOriginal
                ? MacLocalizedString.resolve("原图已缓存", locale: WallpaperInterfaceLocale.current)
                : MacLocalizedString.resolve("原图未缓存", locale: WallpaperInterfaceLocale.current)
        )
        if item.hasStory {
            parts.append(MacLocalizedString.resolve("有介绍", locale: WallpaperInterfaceLocale.current))
        } else if item.hasUnavailableStory {
            parts.append(MacLocalizedString.resolve("介绍暂不可用", locale: WallpaperInterfaceLocale.current))
        } else {
            parts.append(MacLocalizedString.resolve("无介绍记录", locale: WallpaperInterfaceLocale.current))
        }
        return libraryList(parts)
    }
}

/// Loading and discarding a thumbnail must not lay out its caption, rebuild
/// its context menu or start a spinner while the gallery is hidden.
private struct LibraryGalleryThumbnail: View {
    let model: LibraryModel
    let item: LibraryGalleryItem
    @Environment(\.daybreakLibraryActive) private var isActive
    @State private var image: NSImage?
    @State private var didAttempt = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .accessibilityHidden(true)
            } else if isActive {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: isActive) {
            guard isActive, item.hasThumbnail, !Task.isCancelled else { return }
            // Revalidate the file without flashing a placeholder on cache hits.
            let loaded = await model.galleryImage(for: item)
            guard !Task.isCancelled else { return }
            if image !== loaded { image = loaded }
            if !didAttempt { didAttempt = true }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            if item.hasThumbnail && !didAttempt {
                ProgressView()
                    .controlSize(.small)
                Text("载入缩略图…")
                    .font(.caption2)
            } else {
                Image(systemName: item.hasThumbnail ? "photo.badge.exclamationmark" : "photo")
                    .font(.system(size: 20, weight: .light))
                let message: LocalizedStringKey = item.hasThumbnail ? "缓存图片不可读" : "缩略图未缓存"
                Text(message)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
            }
        }
        .foregroundStyle(.secondary)
        .padding(10)
    }
}

// MARK: - Calendar day cell

private struct LibraryCalendarDayCell: View {
    let model: LibraryModel
    let day: TimelineDay
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.daybreakLibraryActive) private var isActive
    @State private var image: NSImage?

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(background)

                if let image, day.state == .observed {
                    GeometryReader { proxy in
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 4) {
                        Text(day.date.day, format: .number)
                            .font(.system(
                                size: 13,
                                weight: day.state == .observed ? .semibold : .regular,
                                design: .rounded
                            ))
                            .monospacedDigit()
                            .foregroundStyle(dayNumberColor)
                            .frame(minWidth: hasPhoto ? 14 : nil)
                            .background { if hasPhoto { labelBackdrop } }
                        Spacer(minLength: 0)
                        if isToday {
                            Text("今日")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.accentColor, in: Capsule())
                                .accessibilityHidden(true)
                        }
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 3) {
                        HStack(spacing: 3) {
                            if day.content?.isFavorite == true {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.pink)
                            }
                            if day.content?.thumbnailCached == true {
                                Image(systemName: day.content?.originalCached == true ? "photo.fill" : "photo")
                                    .font(.system(size: 9, weight: .medium))
                            }
                            if day.content?.story.isAvailable == true {
                                Image(systemName: "text.book.closed.fill")
                                    .font(.system(size: 9, weight: .medium))
                            }
                        }
                        .background { if hasPhoto { labelBackdrop } }
                        Spacer(minLength: 0)
                        if day.state == .notRecorded {
                            Image(systemName: "questionmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(statusIconColor)
                }
                .padding(.leading, hasPhoto ? 10 : 7)
                .padding([.top, .bottom, .trailing], 7)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxHeight: 112)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(strokeColor, style: strokeStyle)
            }
        }
        .buttonStyle(.plain)
        .disabled(day.state == .future)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(day.state == .future ? "" : "查看这一天的详情")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .task(id: "\(imageTaskID)|\(isActive)") {
            guard !Task.isCancelled else { return }
            image = nil
            guard isActive else { return }
            let loaded = await model.calendarImage(for: day)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    private var imageTaskID: String {
        "\(day.id)|\(day.content?.thumbnailCached == true)"
    }

    private var isToday: Bool {
        model.asOf == day.date
    }

    private var background: Color {
        switch day.state {
        case .observed:
            return day.content?.thumbnailCached == true
                ? Color(nsColor: .quaternaryLabelColor).opacity(0.10)
                : Color.accentColor.opacity(0.10)
        case .notRecorded:
            return Color(nsColor: .quaternaryLabelColor).opacity(0.05)
        case .beforeObservationStart, .future:
            return .clear
        }
    }

    private var hasPhoto: Bool {
        image != nil && day.state == .observed
    }

    private var labelBackdrop: some View {
        Capsule()
            .fill(.black.opacity(0.6))
            .padding(.horizontal, -5)
            .padding(.vertical, -3)
    }

    private var dayNumberColor: Color {
        if hasPhoto {
            return .white
        }
        switch day.state {
        case .observed: return .primary
        case .notRecorded: return .secondary
        case .beforeObservationStart, .future:
            return .secondary
        }
    }

    private var statusIconColor: Color {
        hasPhoto ? .white : .secondary
    }

    private var strokeColor: Color {
        if isSelected { return .accentColor }
        if day.state == .notRecorded { return Color(nsColor: .separatorColor) }
        return Color(nsColor: .separatorColor).opacity(0.35)
    }

    private var strokeStyle: StrokeStyle {
        if isSelected {
            return StrokeStyle(lineWidth: 2.5)
        }
        if day.state == .notRecorded {
            return StrokeStyle(lineWidth: 1, dash: [3, 2])
        }
        return StrokeStyle(lineWidth: 0.5)
    }

    private var helpText: String {
        MacLocalizedString.resolve("\(libraryLongDate(day.date)) · \(stateDescription)", locale: WallpaperInterfaceLocale.current)
    }

    private var accessibilityLabel: String {
        var parts = [libraryLongDate(day.date)]
        if isToday {
            parts.append(MacLocalizedString.resolve("来源今天", locale: WallpaperInterfaceLocale.current))
        }
        parts.append(stateDescription)
        return libraryList(parts)
    }

    private var stateDescription: String {
        switch day.state {
        case .observed:
            var parts: [String] = []
            if let content = day.content {
                parts.append(
                    content.thumbnailCached
                        ? MacLocalizedString.resolve("缩略图已缓存", locale: WallpaperInterfaceLocale.current)
                        : MacLocalizedString.resolve("缩略图未缓存", locale: WallpaperInterfaceLocale.current)
                )
                parts.append(
                    content.originalCached
                        ? MacLocalizedString.resolve("原图已缓存", locale: WallpaperInterfaceLocale.current)
                        : MacLocalizedString.resolve("原图未缓存", locale: WallpaperInterfaceLocale.current)
                )
                if content.story.isAvailable {
                    parts.append(MacLocalizedString.resolve("有介绍", locale: WallpaperInterfaceLocale.current))
                } else if content.story.record != nil {
                    parts.append(MacLocalizedString.resolve("介绍暂不可用", locale: WallpaperInterfaceLocale.current))
                } else {
                    parts.append(MacLocalizedString.resolve("无介绍记录", locale: WallpaperInterfaceLocale.current))
                }
                if content.isFavorite {
                    parts.append(MacLocalizedString.resolve("已收藏", locale: WallpaperInterfaceLocale.current))
                }
            } else {
                parts.append(MacLocalizedString.resolve("有记录", locale: WallpaperInterfaceLocale.current))
            }
            return libraryList(parts)
        case .notRecorded:
            return MacLocalizedString.resolve("本机未记录；不代表来源当天没有发布", locale: WallpaperInterfaceLocale.current)
        case .beforeObservationStart:
            return MacLocalizedString.resolve("早于本机首次记录", locale: WallpaperInterfaceLocale.current)
        case .future:
            return MacLocalizedString.resolve("未来日期", locale: WallpaperInterfaceLocale.current)
        }
    }
}

// MARK: - Detail panel

private struct LibraryDetailPanel: View {
    let model: LibraryModel
    let recap: RecapScreenModel
    let appModel: AppModel
    @Binding var pendingFullPhoto: DaybreakWidgetDestination?
    let collection: [MemoryGalleryItem]?
    @Binding var viewedPhoto: MemoryGalleryItem?
    @Binding var viewerItems: [MemoryGalleryItem]
    let activityEnabled: Bool
    let onOpenHistory: (WallpaperOccurrence) -> Void
    let onSearch: (String) -> Void
    @FocusState private var photoFocused: Bool
    @AccessibilityFocusState private var photoAccessibilityFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.daybreakLibraryActive) private var isActive

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let selection = model.selection {
                switch selection {
                case .observed(let day, let payload):
                    observedDetail(day: day, payload: payload)
                case .observedWithoutPayload(let day):
                    stateDetail(
                        day: day,
                        systemImage: "exclamationmark.triangle",
                        title: "记录存在但详情不可读",
                        message: "本机有这一天的记录，但无法读取图片与介绍详情。可以稍后重新读取；不会用相邻日期的内容替代。"
                    )
                case .notRecorded(let day):
                    stateDetail(
                        day: day,
                        systemImage: "questionmark.circle",
                        title: "这一天没有本地记录",
                        message: "本机没有这一天的归档。可能是应用未运行、该地区未启用、网络获取失败，或来源当天没有发布内容。Daybreak 不会补造图片或介绍。"
                    )
                case .beforeObservationStart(let day):
                    stateDetail(
                        day: day,
                        systemImage: "clock.badge.xmark",
                        title: "早于本机首次记录",
                        message: "这一天在本机首次成功归档之前。没有记录是预期状态，回顾统计也不会把它计为缺失。"
                    )
                case .future(let day):
                    stateDetail(
                        day: day,
                        systemImage: "calendar.badge.exclamationmark",
                        title: "未来日期",
                        message: "这一天晚于该地区当前来源日期。不会显示尚未发生的内容。"
                    )
                }
            } else if model.isLoadingSelection {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("读取当天详情…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .top)
            } else {
                emptySelection
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .daybreakActivity(occurrence: model.selection?.payload?.occurrence, active: activityEnabled && viewedPhoto == nil)
        .onChange(of: viewedPhoto) { _, item in
            if isActive && item == nil {
                photoFocused = true
                photoAccessibilityFocused = true
            }
        }
        .task(id: "\(String(describing: pendingFullPhoto))-\(String(describing: model.selection?.payload?.wallpaperID))-\(isActive)") {
            guard isActive, case let .photo(key, wallpaperID, _) = pendingFullPhoto,
                  let payload = model.selection?.payload,
                  payload.key == key,
                  payload.wallpaperID == wallpaperID else { return }
            pendingFullPhoto = nil
            openPhoto(payload.occurrence)
        }
    }

    private func openPhoto(_ occurrence: WallpaperOccurrence) {
        let item = photoItem(occurrence)
        let items = collection ?? (model.hasSearchQuery
            ? searchPhotos(selected: item)
            : model.visibleGalleryItems.map { photoItem($0.occurrence) })
        let match = items.first {
            $0.occurrenceID == item.occurrenceID && $0.wallpaperID == item.wallpaperID
        } ?? items.first { $0.wallpaperID == item.wallpaperID }
        viewerItems = match == nil ? [item] : items
        viewedPhoto = match.map {
            MemoryGalleryItem(
                id: $0.id, occurrenceID: item.occurrenceID, wallpaperID: item.wallpaperID,
                dateText: item.dateText, title: item.title, sourceText: item.sourceText,
                isFavorite: item.isFavorite, occurrences: $0.occurrences
            )
        } ?? item
    }

    private var emptySelection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.08))
                    .frame(width: 52, height: 52)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)

            Text("选择一天")
                .font(.title3.weight(.semibold))
            Text("从图库或日历选择日期，查看当天缓存的图片与介绍。未记录的日期会如实标记，不会补造内容。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .padding(.vertical, 2)

            Text("图库用于连续浏览有记录的图片；日历会显示整月每一天的实际状态。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
    }

    // MARK: Observed day

    private func observedDetail(day: TimelineDay, payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                openPhoto(payload.occurrence)
            } label: {
                LibraryDetailImage(model: model, payload: payload)
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($photoFocused)
            .accessibilityFocused($photoAccessibilityFocused)
            .onKeyPress(.space) {
                openPhoto(payload.occurrence)
                return .handled
            }
            .help("查看完整照片")
            .accessibilityLabel("查看完整照片")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(libraryLongDate(payload.sourceDate)) · \(libraryWeekday(payload.sourceDate))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(LocalePresentation.marketName(for: payload.market, in: locale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Color(nsColor: .quaternaryLabelColor).opacity(0.10),
                        in: Capsule()
                    )
            }

            TimelineSearchText(payloadTitle(payload), style: .title3, weight: .semibold, search: onSearch)
                .fixedSize(horizontal: false, vertical: true)

            if let copyright = payload.copyright, !copyright.isEmpty {
                Text("版权：\(copyright)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                favoriteButton(day: day, payload: payload)
                if model.isUpdatingFavorite {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }

            ArchivedWallpaperApplyControl(appModel: appModel, payload: payload, compact: true)

            cacheStatusRow(day: day, payload: payload)
            originalDownloadControl(payload: payload)

            Divider()
            storySection(payload: payload)
            HStack {
                Button("在时光中查找") { onSearch(payload.title ?? "") }
                PhotoMoreMenu(occurrence: payload.occurrence)
            }
            pastYearsSection(payload: payload)
            Divider()
            provenanceSection(payload: payload)

            if !otherRegionOccurrences(excluding: payload).isEmpty {
                Divider()
                otherRegionDayRecords(excluding: payload)
            }
        }
    }

    private func searchPhotos(selected: MemoryGalleryItem) -> [MemoryGalleryItem] {
        let groups = Dictionary(grouping: model.searchResults, by: { $0.occurrence.wallpaperID })
        var seen = Set<WallpaperID>()
        return model.searchResults.compactMap { result in
            let id = result.occurrence.wallpaperID
            guard seen.insert(id).inserted, let group = groups[id] else { return nil }
            let sources = group.map { hit in
                let occurrence = hit.occurrence
                return MemoryGalleryOccurrence(
                    id: occurrence.id, dateText: occurrence.localDate.iso8601,
                    sourceText: LocalePresentation.marketName(for: occurrence.market, in: locale),
                    title: recap.title(for: occurrence)
                )
            }
            let primary = sources.first { $0.id == selected.occurrenceID } ?? sources[0]
            return MemoryGalleryItem(
                id: id.description, occurrenceID: primary.id, wallpaperID: id,
                dateText: primary.dateText, title: primary.title, sourceText: primary.sourceText,
                isFavorite: recap.isFavorite(id), occurrences: sources
            )
        }
    }

    private func photoItem(_ occurrence: WallpaperOccurrence) -> MemoryGalleryItem {
        MemoryGalleryItem(
            id: occurrence.id.description,
            occurrenceID: occurrence.id,
            wallpaperID: occurrence.wallpaperID,
            dateText: occurrence.localDate.iso8601,
            title: recap.title(for: occurrence),
            sourceText: LocalePresentation.marketName(for: occurrence.market, in: locale),
            isFavorite: recap.isFavorite(occurrence.wallpaperID)
        )
    }

    @ViewBuilder
    private func pastYearsSection(payload: TodayPayload) -> some View {
        if let snapshot = recap.snapshot {
            let matches = GalleryOccurrenceSelector.onThisDay(
                OccurrenceIndex.latest(snapshot.occurrences),
                sourceDate: payload.sourceDate,
                preferredMarket: payload.market
            )
            if !matches.isEmpty {
                MemoryStackView(
                    items: matches.map(photoItem),
                    title: "往年这一天",
                    artwork: { item, size in
                        AnyView(RecapThumbnail(
                            url: recap.originalURL(for: item.wallpaperID),
                            fallbackURL: recap.thumbnailURL(for: item.wallpaperID),
                            maxPixelSize: Int(size.rounded(.up)),
                            cornerRadius: 14
                        ))
                    },
                    onOpen: { item in
                        guard let key = item.occurrenceID,
                              let occurrence = matches.first(where: {
                                  $0.id == key && $0.wallpaperID == item.wallpaperID
                              }) else { return }
                        onOpenHistory(occurrence)
                    }
                )
            }
        }
    }

    // MARK: Other regions on the same date

    private func otherRegionOccurrences(excluding payload: TodayPayload) -> [WallpaperOccurrence] {
        guard let day = recap.monthlyRecap?.days.first(where: {
            $0.date == payload.sourceDate
        }) else {
            return []
        }
        return day.occurrences.filter { $0.id != payload.key }
    }

    /// Keeps the old recap's cross-region day browsing without duplicating the
    /// current market's image. The expandable rows show the real matched story
    /// for each occurrence and apply that region's exact original image.
    private func otherRegionDayRecords(excluding payload: TodayPayload) -> some View {
        let occurrences = otherRegionOccurrences(excluding: payload)
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(occurrences, id: \.id) { occurrence in
                    otherRegionOccurrenceRow(occurrence)
                    if occurrence.id != occurrences.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.top, 10)
        } label: {
            Label("其他地区记录", systemImage: "globe")
                .font(.callout.weight(.semibold))
        }
    }

    private func otherRegionOccurrenceRow(_ occurrence: WallpaperOccurrence) -> some View {
        let payload = recap.applyPayload(for: occurrence)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(LocalePresentation.marketName(for: occurrence.market, in: locale))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Color(nsColor: .quaternaryLabelColor).opacity(0.12),
                        in: Capsule()
                    )

                Text(recap.title(for: occurrence) ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current))
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                otherRegionFavoriteButton(occurrence)
            }

            if let payload {
                Label(
                    payload.hasOriginal
                        ? "原图已缓存"
                        : (payload.hasThumbnail ? "预览已缓存" : "图片未缓存"),
                    systemImage: payload.hasOriginal
                        ? "photo.fill"
                        : (payload.hasThumbnail ? "photo" : "photo.badge.exclamationmark")
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            otherRegionStoryDisclosure(occurrence)

            if let payload {
                ArchivedWallpaperApplyControl(
                    appModel: appModel,
                    payload: payload,
                    compact: true
                )
            }
        }
    }

    @ViewBuilder
    private func otherRegionStoryDisclosure(_ occurrence: WallpaperOccurrence) -> some View {
        switch recap.storyPresentation(for: occurrence) {
        case .available(let story):
            DisclosureGroup {
                RecapStoryDetailView(story: story)
                    .padding(.top, 6)
            } label: {
                Label("本日介绍", systemImage: "text.book.closed")
                    .font(.caption.weight(.semibold))
            }
        default:
            Text("该地区暂无可用介绍")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func otherRegionFavoriteButton(_ occurrence: WallpaperOccurrence) -> some View {
        let isFavorite = recap.isFavorite(occurrence.wallpaperID)
        return Button {
            if isFavorite {
                recap.requestRemoveFavorite(occurrence.wallpaperID)
            } else {
                Task { await recap.addFavorite(occurrence.wallpaperID) }
            }
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
        }
        .buttonStyle(.plain)
        .disabled(recap.isPerformingAction || recap.isLoading)
        .help(isFavorite ? "取消收藏（需要确认）" : "收藏后该图片不会被自动缓存清理")
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private func favoriteButton(day: TimelineDay, payload: TodayPayload) -> some View {
        let isFavorite = day.content?.isFavorite == true
        return Button {
            Task { await model.toggleFavorite(payload.wallpaperID) }
        } label: {
            Label(
                isFavorite ? "已收藏" : "收藏",
                systemImage: isFavorite ? "heart.fill" : "heart"
            )
        }
        .buttonStyle(.bordered)
        .tint(.pink)
        .disabled(model.isUpdatingFavorite)
        .help(isFavorite ? "取消收藏这张图片" : "收藏这张图片")
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }

    private func cacheStatusRow(day: TimelineDay, payload: TodayPayload) -> some View {
        HStack(spacing: 6) {
            LibraryTag(
                text: payload.hasOriginal
                    ? "原图已缓存"
                    : (payload.hasThumbnail ? "预览已缓存" : "图片未缓存"),
                systemImage: payload.hasOriginal
                    ? "photo.fill"
                    : (payload.hasThumbnail ? "photo" : "photo.badge.exclamationmark"),
                active: payload.hasOriginal || payload.hasThumbnail
            )
            LibraryTag(
                text: storyTagText(payload),
                systemImage: payload.storyMatch?.availableStory != nil
                    ? "text.book.closed.fill"
                    : "text.book.closed",
                active: payload.storyMatch?.availableStory != nil
            )
            if day.content?.isFavorite == true {
                LibraryTag(text: "已收藏", systemImage: "heart.fill", active: true)
            }
        }
    }
    @ViewBuilder
    private func originalDownloadControl(payload: TodayPayload) -> some View {
        if !payload.hasOriginal {
            let isDownloading = model.isDownloadingOriginal(for: payload)
            VStack(alignment: .leading, spacing: 8) {
                if let error = model.originalDownloadError(for: payload) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    Task {
                        if await model.downloadOriginal(for: payload) {
                            await recap.reload()
                        }
                    }
                } label: {
                    if isDownloading {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在下载原图")
                        }
                    } else if model.originalDownloadError(for: payload) != nil {
                        Label("重试", systemImage: "arrow.clockwise")
                    } else {
                        Label("下载原图", systemImage: "arrow.down.circle")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isDownloading)
            }
        }
    }


    private func storyTagText(_ payload: TodayPayload) -> LocalizedStringKey {
        if payload.storyMatch?.availableStory != nil { return "介绍已缓存" }
        if payload.storyMatch?.story != nil { return "介绍不可用" }
        return "无介绍记录"
    }

    private func payloadTitle(_ payload: TodayPayload) -> String {
        payload.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current)
    }

    // MARK: Story

    private func storySection(payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("每日介绍", systemImage: "text.book.closed")
                .font(.headline)

            switch StoryPanel.make(from: payload) {
            case .available(let story):
                availableStory(story)
            case .unavailable(let reason, let title, let headline, let copyright, let sourceURL):
                Text("该地区暂无可用介绍")
                    .font(.callout.weight(.semibold))
                Text(StoryCopy.unavailableReason(reason))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let headline, !headline.isEmpty {
                    TimelineSearchText(headline, style: .callout, search: onSearch)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let title, !title.isEmpty {
                    TimelineSearchText(title, style: .callout, weight: .semibold, search: onSearch)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let copyright, !copyright.isEmpty {
                    Text("版权：\(copyright)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let sourceURL {
                    SourceLink(destination: sourceURL, label: Text("查看来源页面"))
                        .font(.caption)
                }
            case .unmatched(let hasCandidates):
                Text(hasCandidates ? "无法确认介绍属于这张图片" : "未取得当日介绍")
                    .font(.callout.weight(.semibold))
                Text(
                    hasCandidates
                        ? "当天有介绍，但无法确认它属于这张图片，因此没有显示，以免错配。"
                        : "该地区可能未提供当日介绍，或本次获取失败。不会用相邻日期或其他地区文本填充。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            case .notFetched:
                Text("尚未缓存当日介绍")
                    .font(.callout.weight(.semibold))
                Text("缺失介绍不会影响图片使用，也不会用虚构文本补齐。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func availableStory(_ story: StoryText) -> some View {
        if let headline = story.headline, !headline.isEmpty {
            TimelineSearchText(headline, style: .headline, search: onSearch)
                .fixedSize(horizontal: false, vertical: true)
        } else if let title = story.title, !title.isEmpty {
            TimelineSearchText(title, style: .headline, search: onSearch)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let quickFact = story.quickFact, !quickFact.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("来源速览")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TimelineSearchText(quickFact, style: .callout, search: onSearch)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 11)
                    .background(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.accentColor.opacity(0.55))
                            .frame(width: 3)
                            .padding(.vertical, 1)
                    }
            }
            .padding(.vertical, 2)
        }

        if let body = story.body, !body.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(body.components(separatedBy: "\n\n").enumerated()), id: \.offset) { index, paragraph in
                    TimelineSearchText(paragraph, style: .callout, search: onSearch)
                        .fixedSize(horizontal: false, vertical: true)
                        .id("story-paragraph-\(index)")
                }
            }
            .scrollTargetLayout()
        }

        if let copyright = story.copyright, !copyright.isEmpty {
            Text("版权：\(copyright)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                if let sourceURL = story.sourceURL {
                    SourceLink(destination: sourceURL, label: Text("查看原文"))
                        .font(.caption)
                }
                Spacer(minLength: 0)
                storyFooter(story)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let sourceURL = story.sourceURL {
                    SourceLink(destination: sourceURL, label: Text("查看原文"))
                        .font(.caption)
                }
                storyFooter(story)
            }
        }
    }

    private func storyFooter(_ story: StoryText) -> some View {
        Text(StoryCopy.provenance(localeTag: story.locale, fetchedAt: story.fetchedAt, in: locale))
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    // MARK: State panels

    private func stateDetail(
        day: TimelineDay,
        systemImage: String,
        title: LocalizedStringKey,
        message: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 38, height: 38)
                    .background(
                        Color(nsColor: .quaternaryLabelColor).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(libraryLongDate(day.date)) · \(libraryWeekday(day.date))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Label("地区 \(LocalePresentation.marketName(for: day.market, in: locale))", systemImage: "globe")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func provenanceSection(payload: TodayPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("来源信息")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 1)
            Text("来源日期 \(payload.sourceDate.iso8601) · 地区 \(LocalePresentation.marketTag(for: payload.market, in: locale))")
            if let cachedAt = payload.cachedAt {
                Text("本地记录 \(StatusFormatter.dateTime(cachedAt, locale: locale))")
            }
            if let sourceURL = payload.sourceURL {
                SourceLink(destination: sourceURL, label: Text("查看图片来源页面"))
            }
            Text("日期按来源地区的日历计算，不根据本机时钟推断。")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Detail image

private struct LibraryDetailImage: View {
    let model: LibraryModel
    let payload: TodayPayload

    @Environment(\.daybreakLibraryActive) private var isActive
    @State private var image: NSImage?
    @State private var didAttempt = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.10))

            if let image {
                // Show the whole wallpaper rather than cropping its edges.
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .accessibilityHidden(true)
            } else if !didAttempt {
                ProgressView()
                    .controlSize(.small)
            } else {
                failurePlaceholder
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 5) {
                LibraryOverlayBadge(
                    text: payload.hasOriginal
                        ? "原图"
                        : (payload.hasThumbnail ? "预览图" : "未缓存")
                )
                if payload.hasOriginal {
                    LibraryOverlayBadge(text: "离线可用")
                }
            }
            .padding(9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.50))
        }
        .task(id: "\(imageTaskID)|\(isActive)") {
            guard !Task.isCancelled else { return }
            image = nil
            didAttempt = false
            guard isActive else { return }
            let loaded = await model.detailImage(for: payload)
            guard !Task.isCancelled else { return }
            image = loaded
            didAttempt = true
        }
    }

    private var failurePlaceholder: some View {
        VStack(spacing: 5) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 22, weight: .light))
            Text(payload.hasOriginal || payload.hasThumbnail ? "缓存图片无法读取" : "图片未缓存")
                .font(.caption.weight(.semibold))
            Text("介绍与来源信息仍可单独使用；不会用占位图伪装成来源图片。")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .padding(12)
    }

    private var imageTaskID: String {
        "\(payload.key)|\(payload.originalURL?.path ?? "")|\(payload.thumbnailURL?.path ?? "")"
    }
}

// MARK: - Small components

private struct LibraryTag: View {
    let text: LocalizedStringKey
    let systemImage: String
    let active: Bool

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                active
                    ? Color.accentColor.opacity(0.10)
                    : Color(nsColor: .quaternaryLabelColor).opacity(0.10),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        active
                            ? Color.accentColor.opacity(0.20)
                            : Color.clear
                    )
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .lineLimit(1)
    }
}

private struct LibraryOverlayBadge: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
    }
}

// MARK: - Date formatting

/// Formats a time-zone-free `LocalDate` through the user's locale so month and
/// weekday names follow the app's language and regional conventions.
///
/// `LocalDate` is anchored at noon in a fixed UTC calendar and formatted in
/// that same zone; this keeps the printed calendar date identical to the
/// source date regardless of the device's time zone or DST rules.
private enum LibraryDateFormat {
    private static let timeZone = TimeZone(secondsFromGMT: 0) ?? .current

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    /// Date names must follow the interface language, which can differ from
    /// the system locale. `.autoupdatingCurrent` would reintroduce the
    /// mixed-language UI this formatter exists to avoid.
    private static func style(for locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
    }

    /// 2024-01-01 was a Monday, matching the Monday-first columns produced by
    /// `LibraryCalendarMath.weekdayIndex(for:)`.
    static var weekdaySymbols: [String] {
        let locale = WallpaperInterfaceLocale.current
        guard let monday = LocalDate(year: 2024, month: 1, day: 1) else { return [] }
        return (0..<7).compactMap { offset in
            guard let localDate = monday.adding(days: offset),
                  let date = date(for: localDate)
            else {
                return nil
            }
            return style(for: locale).weekday(.abbreviated).format(date)
        }
    }

    static func date(for localDate: LocalDate) -> Date? {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = localDate.year
        components.month = localDate.month
        components.day = localDate.day
        components.hour = 12
        return calendar.date(from: components)
    }

    static func longDate(
        _ localDate: LocalDate,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        guard let date = date(for: localDate) else { return localDate.iso8601 }
        return Date.FormatStyle(
            date: .long,
            time: .omitted,
            locale: locale,
            calendar: calendar,
            timeZone: timeZone
        ).format(date)
    }

    static func monthDay(
        _ localDate: LocalDate,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        guard let date = date(for: localDate) else { return localDate.iso8601 }
        return style(for: locale).month(.abbreviated).day().format(date)
    }

    static func monthTitle(
        year: Int,
        month: Int,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        guard let localDate = LocalDate(year: year, month: month, day: 1) else {
            return "\(year)-\(month)"
        }
        guard let date = date(for: localDate) else { return localDate.iso8601 }
        return style(for: locale).year().month(.wide).format(date)
    }

    static func weekday(
        _ localDate: LocalDate,
        width: Date.FormatStyle.Symbol.Weekday = .abbreviated,
        locale: Locale = WallpaperInterfaceLocale.current
    ) -> String {
        guard let date = date(for: localDate) else { return localDate.iso8601 }
        return style(for: locale).weekday(width).format(date)
    }
}

private func libraryLongDate(_ date: LocalDate) -> String {
    LibraryDateFormat.longDate(date)
}

private func libraryMonthDay(_ date: LocalDate) -> String {
    LibraryDateFormat.monthDay(date)
}

private func libraryWeekday(_ date: LocalDate) -> String {
    LibraryDateFormat.weekday(date)
}

/// Joins accessibility fragments with the interface language's list
/// separators instead of the system locale's.
private func libraryList(_ parts: [String]) -> String {
    LocalePresentation.joined(parts, in: WallpaperInterfaceLocale.current)
}

// MARK: - Archived wallpaper apply

/// Applies one archived image through the app-wide wallpaper pipeline.
///
/// The control never selects an image on its own, never substitutes Today's
/// payload, and never presents a second confirmation. `AppModel` resolves this
/// exact payload's original file (downloading it when it is not cached) and
/// the app presents its single shared confirmation. This view only exposes
/// the target display and reports per-item progress or failure.
struct ArchivedWallpaperApplyControl: View {
    let appModel: AppModel
    let payload: TodayPayload
    var compact = false

    @State private var didRequest = false

    private var isThisPayload: Bool {
        appModel.applyingPayloadKey == payload.key
    }

    private var isBusy: Bool {
        appModel.applyingPayloadKey != nil
            || appModel.isPreparingConsent
            || appModel.isApplyingWallpaper
            || appModel.isDownloadingOriginal
            || appModel.pendingWallpaperConfirmation != nil
    }

    private var canApply: Bool {
        !isBusy && !appModel.displays.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                applyButton
                displayTargetControl
                Spacer(minLength: 0)
            }

            if !payload.hasOriginal {
                Text("原图未缓存：应用前会先下载这张历史图片的原图。离线或下载失败时只报错，不会改用今日图片或缩略图。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if appModel.displays.isEmpty {
                Label("没有可用的显示器，无法应用壁纸。", systemImage: "display.trianglebadge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            feedback
        }
        .onChange(of: payload.key) { _, _ in
            didRequest = false
        }
    }

    private var applyButton: some View {
        Button(action: requestApply) {
            if isThisPayload {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(progressLabel)
                }
            } else {
                Label(buttonTitle, systemImage: "photo.on.rectangle")
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(compact ? .small : .regular)
        .disabled(!canApply)
        .help(buttonHelp)
        .accessibilityLabel(buttonTitle)
        .accessibilityHint("只会修改所选显示器当前可访问的桌面，并显示一次确认。")
    }

    @ViewBuilder
    private var displayTargetControl: some View {
        if appModel.displays.count > 1 {
            Menu {
                ForEach(appModel.displays) { display in
                    Button {
                        appModel.selectDisplay(display.id)
                    } label: {
                        if display.id == effectiveDisplay?.id {
                            Label(display.label, systemImage: "checkmark")
                        } else {
                            Text(display.label)
                        }
                    }
                }
            } label: {
                Label(displayTargetLabel, systemImage: "display")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(isBusy)
            .help("选择应用壁纸的显示器；只修改当前可访问的桌面。")
            .accessibilityLabel("应用至 \(displayTargetLabel)")
        } else if !appModel.displays.isEmpty {
            Label(displayTargetLabel, systemImage: "display")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .help("应用至这台显示器；只修改当前可访问的桌面。")
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if didRequest && !isThisPayload {
            if let error = appModel.wallpaperError, !error.isEmpty {
                Label {
                    Text(error)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
            } else if let message = appModel.wallpaperStatusMessage, !message.isEmpty {
                Label {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .font(.caption)
                .foregroundStyle(.green)
            }
        }
    }

    private var effectiveDisplay: DesktopDisplayOption? {
        if let selected = appModel.selectedDisplayID,
           let display = appModel.displays.first(where: { $0.id == selected }) {
            return display
        }
        return appModel.displays.first
    }

    private var displayTargetLabel: String {
        effectiveDisplay?.label ?? MacLocalizedString.resolve("未命名显示器", locale: WallpaperInterfaceLocale.current)
    }

    private var buttonTitle: LocalizedStringKey {
        if payload.hasOriginal {
            return "设为壁纸…"
        }
        return "下载原图并设为壁纸…"
    }

    private var progressLabel: LocalizedStringKey {
        if appModel.isApplyingWallpaper {
            return "正在应用壁纸"
        }
        if !payload.hasOriginal, appModel.pendingWallpaperConfirmation == nil {
            return "正在下载原图"
        }
        return "正在准备写入确认…"
    }

    private var buttonHelp: String {
        guard !appModel.displays.isEmpty else {
            return MacLocalizedString.resolve("没有可用的显示器，无法应用壁纸。", locale: WallpaperInterfaceLocale.current)
        }
        if payload.hasOriginal {
            return MacLocalizedString.resolve("应用这张历史图片的原图；只显示一次确认。", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("先下载这张历史图片的原图，再显示确认。不会改用今日图片。", locale: WallpaperInterfaceLocale.current)
    }

    private func requestApply() {
        didRequest = true
        appModel.beginApplyWallpaper(for: payload)
    }
}
