import DaybreakCore
import Observation
import SwiftUI

/// Timeline tab for iPhone, iPadOS and iPhone Duo.
///
/// The window shell owns the selection model; the shared `MobileStore` owns
/// content and cache. A compact window uses a navigation stack, a wide window
/// shows a calendar/gallery split with the selected day beside it. The model
/// lives above the chrome, so the selected date and prepared detail survive
/// both layouts and a compact/wide change. The preview presentation and its
/// shortcut hand-off do too: a preview opened before a chrome swap must keep
/// its composition, and the button inside it must still reach whichever
/// Timeline screen is current.
struct TimelineScreen<Store: TimelineDataStore>: View {
    private let store: Store
    private let navigation: MobileNavigationState
    /// Owned by the window shell so the selected date, section and prepared
    /// detail survive a compact/wide chrome change.
    private let model: TimelineModel

    @Binding private var path: [TimelineDetailRoute]
    @Binding private var isTimelineSearchPresented: Bool
    /// Presented by the window shell so a chrome swap cannot dismiss it.
    private let preview: WindowWallpaperPreview
    @Binding private var currentWindowSize: CGSize
    @Binding private var showsSelectedDetail: Bool
    private let onShowSearch: () -> Void
    private let onReturnSearch: () -> Void
    private let onSearch: (String, Int?, Bool) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @State private var isLinkSheetPresented = false
    /// Clearance kept by the wide shell's floating tab bar; zero in the
    /// compact shell, where the system tab bar reserves its own space.
    @Environment(\.wideShellTabBarClearance) private var tabBarClearance

    init(
        store: Store,
        navigation: MobileNavigationState,
        model: TimelineModel,
        currentWindowSize: Binding<CGSize>,
        path: Binding<[TimelineDetailRoute]>,
        preview: WindowWallpaperPreview,
        isTimelineSearchPresented: Binding<Bool>,
        showsSelectedDetail: Binding<Bool>,
        onShowSearch: @escaping () -> Void,
        onReturnSearch: @escaping () -> Void,
        onSearch: @escaping (String, Int?, Bool) -> Void
    ) {
        self.store = store
        self.navigation = navigation
        self.model = model
        _currentWindowSize = currentWindowSize
        _path = path
        self.preview = preview
        _isTimelineSearchPresented = isTimelineSearchPresented
        _showsSelectedDetail = showsSelectedDetail
        self.onShowSearch = onShowSearch
        self.onReturnSearch = onReturnSearch
        self.onSearch = onSearch
    }

    var body: some View {
        GeometryReader { proxy in
            let isWide = TimelineLayout.isWide(proxy.size)
            Group {
                if isWide {
                    wideLayout(availableWidth: proxy.size.width)
                } else {
                    narrowLayout
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                currentWindowSize = size
            }
            .onChange(of: isWide) { _, wide in
                if !navigation.pastPhotoStack.isEmpty {
                    showsSelectedDetail = true
                    return
                }
                if wide {
                    showsSelectedDetail = !path.isEmpty
                    if model.section != .recap {
                        path.removeAll()
                    }
                } else if showsSelectedDetail, let detail = model.detail {
                    path = [.occurrence(detail.key)]
                } else {
                    path.removeAll()
                }
            }
            .onChange(of: path) { oldPath, newPath in
                if newPath.count < oldPath.count, let previous = navigation.pastPhotoStack.popLast() {
                    model.restoreNavigation(previous)
                    showsSelectedDetail = true
                    return
                }
                if !isWide, !oldPath.isEmpty, newPath.isEmpty {
                    showsSelectedDetail = false
                    if navigation.returnToSearch {
                        navigation.returnToSearch = false
                        onReturnSearch()
                    } else if navigation.returnToToday {
                        navigation.returnToToday = false
                        navigation.selectedSection = .today
                    }
                }
            }
        }
        .background {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea(edges: .top)
        }
        .environment(model)
        .onChange(of: isLinkSheetPresented) { _, presented in
            navigation.isBlockingModalPresented = presented
        }
        .sheet(isPresented: $isLinkSheetPresented) {
            OpenDaybreakLinkSheet { destination in
                isLinkSheetPresented = false
                navigation.enqueue(destination)
            }
        }
        .alert("这台设备还没有这条记录", isPresented: Binding(
            get: { model.missingPhoto != nil && navigation.selectedSection == .timeline && navigation.externalRequest == nil },
            set: { _ in }
        )) {
            Button("取消", role: .cancel) {
                model.missingPhoto = nil
                navigation.cancelPendingNavigation()
            }
            Button("重试") {
                guard let request = model.missingPhoto else { return }
                let requestID = navigation.missingRequestID
                Task {
                    await model.retryMissingPhoto {
                        navigation.timelineRequest?.id == requestID
                    }
                    guard !Task.isCancelled, navigation.timelineRequest?.id == requestID else { return }
                    if let detail = model.detail, detail.key == request.key,
                       request.wallpaperID == nil || detail.wallpaperID == request.wallpaperID {
                        navigation.timelineRequest = nil
                        navigation.missingRequestID = nil
                        activatePendingFullPhoto(for: detail)
                        showsSelectedDetail = true
                        if !TimelineLayout.isWide(currentWindowSize) || model.section == .recap {
                            path = [.occurrence(detail.key)]
                        }
                    }
                }
            }
            Button("文件夹同步设置") {
                navigation.preservingMissingForSync = true
                navigation.openSyncSettings = true
            }
            if navigation.offersLatestToday {
                Button("查看最新") {
                    model.missingPhoto = nil
                    navigation.cancelPendingNavigation()
                    navigation.selectedSection = .today
                }
            }
        }
        .alert("这张照片的记录已变更", isPresented: Binding(
            get: { model.changedPhoto != nil && navigation.externalRequest == nil },
            set: { _ in }
        )) {
            Button("取消", role: .cancel) {
                model.changedPhoto = nil
                navigation.cancelPendingNavigation()
            }
            Button("查看新版") {
                navigation.pendingFullPhoto = nil
                navigation.fullPhotoRequest = nil
                model.acceptChangedPhoto()
                showsSelectedDetail = true
                if (!TimelineLayout.isWide(currentWindowSize) || model.section == .recap), let detail = model.detail {
                    path = [.occurrence(detail.key)]
                }
            }
            if navigation.offersLatestToday {
                Button("查看最新") {
                    model.changedPhoto = nil
                    navigation.cancelPendingNavigation()
                    navigation.selectedSection = .today
                }
            }
        }
        .task(id: "\(navigation.timelineRequest?.id.uuidString ?? "")-\(navigation.widgetTimelineRequest?.id.uuidString ?? "")-\(preview.presentation != nil)-\(preview.isPreparing)-\(navigation.isPhotoViewerPresented)-\(isTimelineSearchPresented)-\(isLinkSheetPresented)") {
            guard preview.presentation == nil, !preview.isPreparing, preview.alert == nil,
                  !navigation.isPhotoViewerPresented, !isTimelineSearchPresented, !isLinkSheetPresented else { return }
            if navigation.widgetTimelineRequest != nil { return }
            if let request = navigation.timelineRequest, request.id != navigation.missingRequestID {
                await consumeTimelineRequest()
            } else if !model.hasLoadedOnce {
                await model.load()
            }
        }
        .onChange(of: store.dataRevision) { _, revision in
            Task {
                await model.storeDidChange(revision)
            }
        }
        .onChange(of: store.selectedMarket) { _, _ in
            Task {
                await model.refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await model.refresh()
            }
        }
        .overlay(alignment: .bottom) {
            if let banner = model.banner {
                TimelineBannerView(banner: banner)
                    // The banner is drawn above the scroll content, so it has
                    // to clear the floating bar explicitly; the scroll
                    // content margin does not move overlays.
                    .padding(.bottom, 18 + tabBarClearance)
                    .transition(.opacity)
                    .onTapGesture {
                        model.dismissBanner()
                    }
            }
        }
    }

    // MARK: Layouts

    private var narrowLayout: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                TimelineSectionPicker()
                contentBody(isWide: false, availableWidth: currentWindowSize.width)
            }
            .navigationTitle("时光", locale: locale)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { timelineToolbar }
            .navigationDestination(for: TimelineDetailRoute.self) { _ in
                TimelineDetailScreen(onPreview: handlePreview, onSearch: onSearch, onOpenPast: openPast, onOpenCalendar: openDetailCalendar)
            }
        }
    }

    /// Keep the section picker directly below the inline navigation bar.
    private func wideLayout(availableWidth: CGFloat) -> some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                wideHeader
                Divider()
                contentBody(isWide: true, availableWidth: availableWidth)
            }
            .navigationTitle("时光", locale: locale)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { timelineToolbar }
            .navigationDestination(for: TimelineDetailRoute.self) { _ in
                TimelineDetailScreen(onPreview: handlePreview, onSearch: onSearch, onOpenPast: openPast, onOpenCalendar: openDetailCalendar)
            }
        }
    }

    @ViewBuilder
    private var returnButton: some View {
        if navigation.offersLatestToday {
            Button("查看最新") {
                navigation.cancelPendingNavigation()
                navigation.selectedSection = .today
            }
        } else if navigation.returnToSearch {
            Button {
                navigation.returnToSearch = false
                path.removeAll()
                onReturnSearch()
            } label: {
                Label("返回搜索结果", systemImage: "chevron.backward")
            }
        } else if model.section == .recap, model.recapScope == .month,
                  let year = model.annualRecapReturnYear {
            Button {
                model.annualRecapReturnYear = nil
                model.goToYear(year)
                model.setRecapScope(.year)
            } label: {
                Label("返回年度回顾", systemImage: "chevron.backward")
            }
        } else if navigation.returnToToday {
            Button {
                navigation.returnToToday = false
                showsSelectedDetail = false
                path.removeAll()
                navigation.selectedSection = .today
            } label: {
                Label("返回今日", systemImage: "chevron.backward")
            }
        }
    }

    @ToolbarContentBuilder
    private var timelineToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { returnButton }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    isLinkSheetPresented = true
                } label: {
                    Label("打开 Daybreak 链接…", systemImage: "link")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                onShowSearch()
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("搜索"))
        }
        if model.section == .calendar {
            ToolbarItem(placement: .topBarTrailing) {
                TimelineMarketMenu()
            }
        } else if model.section == .recap, model.recapScope != .favorites {
            ToolbarItem(placement: .topBarTrailing) {
                recapMarketScopeMenu
            }
        }
        contextualCalendarButton
        ToolbarItem(placement: .topBarTrailing) {
            todayButton
        }
    }

    private var wideHeader: some View {
        TimelineSectionPicker()
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    /// The previous icon-only `arrow.uturn.backward` control was read as a back
    /// button and did nothing when today was already selected. A labelled
    /// "今天" action that disables itself at the root state is unambiguous.
    ///
    /// No button style is applied here: both the compact and split layouts
    /// host this control in the navigation toolbar, which already provides
    /// the system's Liquid Glass container. Applying `.bordered` inside a
    /// toolbar nests a second capsule in the system glass background.
    @ToolbarContentBuilder
    private var contextualCalendarButton: some ToolbarContent {
        switch model.section {
        case .recap:
            if model.recapScope == .month {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.setSection(.calendar)
                        model.goToMonth(year: model.monthKey.year, month: model.monthKey.month)
                    } label: {
                        Label("月历", systemImage: "calendar")
                    }
                    .accessibilityLabel(Text("打开当前回顾月份的月历"))
                }
            } else if model.recapScope == .year {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.setSection(.calendar)
                        model.goToYear(model.displayYear)
                    } label: {
                        Label("年历", systemImage: "square.grid.3x3")
                    }
                    .accessibilityLabel(Text("打开当前回顾年份的年历"))
                }
            }
        case .gallery:
            if let selectedDate = model.selectedGalleryDate {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.setSection(.calendar)
                        model.goToMonth(year: selectedDate.year, month: selectedDate.month)
                    } label: {
                        Label("月历", systemImage: "calendar")
                    }
                    .accessibilityLabel(Text("打开当前记录月份的月历"))
                }
            }
        case .calendar:
            if model.display == .month {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.setDisplay(.year)
                    } label: {
                        Label("年历", systemImage: "square.grid.3x3")
                    }
                    .accessibilityLabel(Text("打开年历"))
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let year = model.displayYear
                        let lastMonth = year == model.asOf.year ? model.asOf.month : 12
                        model.goToMonth(year: year, month: min(model.monthKey.month, lastMonth))
                    } label: {
                        Label("月历", systemImage: "calendar")
                    }
                    .accessibilityLabel(Text("切换到月视图"))
                }
            }
        }
    }

    /// The previous icon-only `arrow.uturn.backward` control was read as a back
    /// button and did nothing when today was already selected. A labelled
    /// "今天" action that disables itself at the root state is unambiguous.
    ///
    /// No button style is applied here: both the compact and split layouts
    /// host this control in the navigation toolbar, which already provides
    /// the system's Liquid Glass container. Applying `.bordered` inside a
    /// toolbar nests a second capsule in the system glass background.
    private var todayButton: some View {
        Button {
            navigation.cancelPendingNavigation()
            navigation.pastPhotoStack.removeAll()
            path.removeAll()
            model.selectToday()
        } label: {
            Label("今天", systemImage: "clock.arrow.circlepath")
        }
        .disabled(isShowingToday)
        .accessibilityHint(Text("回到当前地区今天并显示月历"))
    }
    private var recapMarketScopeMenu: some View {
        Menu {
            Button {
                model.setRecapMarketScope(.allMarkets)
            } label: {
                if model.recapMarketScope == .allMarkets {
                    Label("所有地区", systemImage: "checkmark")
                } else {
                    Text("所有地区")
                }
            }
            Button {
                model.setRecapMarketScope(.currentMarket)
            } label: {
                if model.recapMarketScope == .currentMarket {
                    Label("当前地区", systemImage: "checkmark")
                } else {
                    Text("当前地区")
                }
            }
        } label: {
            Label {
                Text(model.recapMarketScope == .allMarkets ? "所有地区" : "当前地区")
            } icon: {
                Image(systemName: "globe")
            }
        }
        .accessibilityLabel(Text("统计范围"))
        .accessibilityValue(
            Text(model.recapMarketScope == .allMarkets ? "所有地区" : "当前地区")
        )
    }


    private var isShowingToday: Bool {
        path.isEmpty
            && model.section == .calendar
            && model.display == .month
            && model.selectedDate == model.asOf
    }

    // MARK: Content

    @ViewBuilder
    private func contentBody(isWide: Bool, availableWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            if let error = model.error, model.hasLoadedOnce {
                TimelineErrorBanner(failure: error) {
                    model.dismissError()
                }
                .padding(.vertical, 6)
            }

            if !model.hasLoadedOnce, model.loadState == .loading {
                ProgressView("正在读取本地时光")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Text("正在读取本地时光"))
            } else if !model.hasLoadedOnce, model.loadState == .failed {
                TimelineStateCard(
                    systemImage: "externaldrive.badge.exclamationmark",
                    title: Text("无法读取本地时光"),
                    message: Text("暂时无法读取本地记录。已保存的照片仍在，请稍后重试。"),
                    actionTitle: Text("重试"),
                    action: {
                        Task {
                            await model.load()
                        }
                    }
                )
                .padding(16)
                .frame(maxHeight: .infinity, alignment: .top)
            } else if isWide, model.section != .recap {
                HStack(spacing: 0) {
                    sectionContent(isWide: true)
                        .frame(width: TimelineLayout.listColumnWidth(for: max(availableWidth, 760)))
                        .clipped()
                    Divider()
                    TimelineDetailView(isWide: true, onPreview: handlePreview, onSearch: onSearch, onOpenPast: openPast)
                        .frame(maxWidth: .infinity)
                }
            } else {
                sectionContent(isWide: isWide)
            }
        }
        .onChange(of: model.section) { oldSection, newSection in
            if oldSection == .recap,
               newSection == .calendar,
               model.recapScope == .month {
                model.setDisplay(.month)
            }
        }

    }

    @ViewBuilder
    private func sectionContent(isWide: Bool) -> some View {
        switch model.section {
        case .calendar:
            TimelineCalendarView(isWide: isWide) { date in
                openDay(date, isWide: isWide)
            }
        case .gallery:
            TimelineGalleryView(isWide: isWide) { item in
                openGalleryItem(item, isWide: isWide)
            }
        case .recap:
            TimelineRecapView(
                onOpenOccurrence: { key, id in
                    openOccurrence(key, wallpaperID: id, isWide: isWide)
                },
                onOpenMonth: { year, month in
                    model.annualRecapReturnYear = year
                    navigation.annualReturnMonth = (year, month)
                    model.goToMonth(year: year, month: month)
                    model.setRecapScope(.month)
                    model.setSection(.recap)
                },
                onSearchYear: {
                    onSearch("", model.displayYear, true)
                }
            )
        }
    }

    // MARK: Selection

    private func openDetailCalendar() {
        guard let date = model.detail?.date else { return }
        navigation.pastPhotoStack.removeAll()
        model.setSection(.calendar)
        model.goToMonth(year: date.year, month: date.month)
        _ = model.selectDate(date)
        showsSelectedDetail = false
        path.removeAll()
    }

    private func openPast(_ item: MemoryGalleryItem, _ items: [MemoryGalleryItem]) {
        guard let key = item.occurrenceID else { return }
        navigation.pastPhotoStack.append(model.captureNavigation())
        model.activeViewerCollection = items
        model.selectTarget(.occurrence(key), wallpaperID: item.wallpaperID)
        path.append(.occurrence(key))
    }

    private func openDay(_ date: LocalDate, isWide: Bool) {
        navigation.cancelPendingNavigation()
        navigation.pastPhotoStack.removeAll()
        let selected = model.selectDate(date)
        guard selected else { return }
        showsSelectedDetail = true
        if model.section == .recap {
            model.setSection(.calendar)
        }
        if isWide {
            path.removeAll()
            return
        }
        path = [.day(date)]
    }

    private func openGalleryItem(_ item: TimelineGalleryItem, isWide: Bool) {
        navigation.cancelPendingNavigation()
        navigation.pastPhotoStack.removeAll()
        model.selectGalleryItem(item)
        showsSelectedDetail = true
        if isWide {
            path.removeAll()
            return
        }
        path = [.occurrence(item.key)]
    }

    private func openOccurrence(_ key: OccurrenceKey, wallpaperID: WallpaperID, isWide: Bool) {
        navigation.cancelPendingNavigation()
        navigation.pastPhotoStack.removeAll()
        model.selectTarget(.occurrence(key), wallpaperID: wallpaperID)
        showsSelectedDetail = true
        if isWide && model.section != .recap {
            path.removeAll()
            return
        }
        path = [.occurrence(key)]
    }

    // MARK: Hand-off

    private func consumeTimelineRequest() async {
        guard let request = navigation.timelineRequest else { return }
        await model.open(key: request.key, wallpaperID: request.wallpaperID, origin: request.origin)
        guard !Task.isCancelled,
              navigation.timelineRequest?.id == request.id
        else { return }
        if request.origin == .year {
            navigation.annualReturnMonth = (request.key.localDate.year, request.key.localDate.month)
        }
        if model.missingPhoto != nil {
            navigation.missingRequestID = request.id
        } else {
            navigation.timelineRequest = nil
            navigation.missingRequestID = nil
        }
        path.removeAll()
        guard let detail = model.detail,
              detail.key == request.key,
              request.wallpaperID == nil || detail.wallpaperID == request.wallpaperID
        else { return }
        activatePendingFullPhoto(for: detail)
        showsSelectedDetail = true
        guard !TimelineLayout.isWide(currentWindowSize) || model.section == .recap else { return }
        path = [.occurrence(detail.key)]
    }

    private func activatePendingFullPhoto(for detail: TimelineDayDetail) {
        navigation.confirmResolvedPhoto(key: detail.key, wallpaperID: detail.wallpaperID)
    }

    private func handlePreview(_ content: TimelinePreviewContent) {
        let request = WallpaperPreviewRequest(
            id: "\(content.wallpaperID)-\(content.market.rawValue)-\(content.date.iso8601)",
            displayImageURL: content.displayImageURL,
            originalImageURL: content.originalImageURL,
            wallpaperID: content.wallpaperID,
            market: content.market,
            sourceDate: content.date,
            title: content.title,
            copyright: content.copyright,
            sourcePageURL: content.sourcePageURL,
            assetUseLease: content.assetUseLease
        )
        preview.present(request) {
            Task { await model.refresh() }
        }
    }

}
