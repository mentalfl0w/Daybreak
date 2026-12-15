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

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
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
        isTimelineSearchPresented: Binding<Bool>
    ) {
        self.store = store
        self.navigation = navigation
        self.model = model
        _currentWindowSize = currentWindowSize
        _path = path
        self.preview = preview
        _isTimelineSearchPresented = isTimelineSearchPresented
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
            .onChange(of: isWide) { _, _ in
                // The split layout shows the selection inline; a route pushed
                // while compact would otherwise reappear when collapsing back
                // with a different selected day. The model keeps the date and
                // prepared detail across both layouts.
                path.removeAll()
            }
            .onAppear {
                // A chrome swap recreates this screen, so `onChange` above
                // cannot observe the layout change that already happened.
                // Start a wide layout with no pending compact route.
                if isWide, !path.isEmpty {
                    path.removeAll()
                }
            }
        }
        .background {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea(edges: .top)
        }
        .environment(model)
        .task {
            await model.load()
        }
        .task(id: navigation.timelineRequest?.id) {
            await consumeTimelineRequest()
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
            // Content region is configured in Settings. Keeping only the
            // "今天" action avoids the globe pill reading as a language
            // selector in the compact and Duo layouts.
            .toolbar { timelineToolbar }
            .navigationDestination(for: TimelineDetailRoute.self) { _ in
                TimelineDetailScreen(onPreview: handlePreview)
            }
        }
    }

    /// Keep the section picker directly below the inline navigation bar.
    private func wideLayout(availableWidth: CGFloat) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                wideHeader
                Divider()
                contentBody(isWide: true, availableWidth: availableWidth)
            }
            .navigationTitle("时光", locale: locale)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { timelineToolbar }
        }
    }

    @ToolbarContentBuilder
    private var timelineToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isTimelineSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("搜索"))
        }
        if model.section == .recap, model.recapScope != .favorites {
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
            } else if let selectedDate = model.selectedDate, selectedDate.year == model.displayYear {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.goToMonth(year: selectedDate.year, month: selectedDate.month)
                    } label: {
                        Label("月历", systemImage: "calendar")
                    }
                    .accessibilityLabel(Text("打开所选月份的月历"))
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
                    message: Text("Daybreak 暂时无法打开本地索引。已有图片文件不会被删除，可以稍后重试。"),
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
                    TimelineDetailView(isWide: true, onPreview: handlePreview)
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
                onOpenOccurrence: { key in
                    openOccurrence(key, isWide: isWide)
                },
                onOpenMonth: { year, month in
                    model.goToMonth(year: year, month: month)
                    model.setSection(.calendar)
                }
            )
        }
    }

    // MARK: Selection

    private func openDay(_ date: LocalDate, isWide: Bool) {
        let selected = model.selectDate(date)
        if model.section == .recap {
            model.setSection(.calendar)
        }
        if isWide {
            path.removeAll()
            return
        }
        guard selected else { return }
        path.append(.day(date))
    }

    private func openGalleryItem(_ item: TimelineGalleryItem, isWide: Bool) {
        model.selectGalleryItem(item)
        if isWide {
            path.removeAll()
            return
        }
        path.append(.occurrence(item.key))
    }

    private func openOccurrence(_ key: OccurrenceKey, isWide: Bool) {
        model.selectTarget(.occurrence(key))
        if model.section == .recap {
            model.setSection(.calendar)
        }
        if isWide {
            path.removeAll()
            return
        }
        path.append(.occurrence(key))
    }

    // MARK: Hand-off

    private func consumeTimelineRequest() async {
        guard let request = navigation.timelineRequest else { return }
        await model.open(date: request.date, market: request.market)
        guard !Task.isCancelled,
              navigation.timelineRequest?.id == request.id
        else { return }
        navigation.timelineRequest = nil
        path.removeAll()
        guard !TimelineLayout.isWide(currentWindowSize),
              model.detail?.date == request.date
        else { return }
        path.append(.day(request.date))
    }

    private func handlePreview(_ content: TimelinePreviewContent) {
        let request = WallpaperPreviewRequest(
            id: "\(content.wallpaperID)-\(content.date.iso8601)",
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
