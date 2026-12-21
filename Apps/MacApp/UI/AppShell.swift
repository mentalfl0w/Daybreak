import AppKit
import SwiftUI
import DaybreakCore

enum AppPendingAction: Equatable {
    case applyWallpaper
    case enableAutoSync
}

enum AppSection: String, CaseIterable, Identifiable {
    case today, library, settings
    var id: Self { self }
    /// Resolved explicitly because AppKit controls sit outside SwiftUI's
    /// localized-string environment.
    func title(in locale: Locale) -> String {
        switch self {
        case .today: String(localized: LocalizedStringResource("今日", locale: locale))
        case .library: String(localized: LocalizedStringResource("时光", locale: locale))
        case .settings: String(localized: LocalizedStringResource("设置", locale: locale))
        }
    }
    var icon: String {
        switch self {
        case .today: "sun.horizon"
        case .library: "calendar"
        case .settings: "gearshape"
        }
    }
}

struct AppShell: View {
    let model: AppModel
    @Binding var selection: AppSection?
    @Binding var pendingAction: AppPendingAction?
    /// The Settings page owns its tab selection one level above the page, so
    /// commands and cross-page entry points can target a specific tab even
    /// when Settings is already the visible section.
    @Binding var settingsSection: SettingsSection
    @Binding var libraryMode: LibraryBrowseMode
    @Binding var pendingWidgetDestination: DaybreakWidgetDestination?
    @State private var library: LibraryModel?
    @State private var recap: RecapScreenModel?
    @State private var storage: StorageScreenModel?
    @State private var pendingHistoryPhoto: MemoryGalleryItem?
    @State private var pendingFavoritePhoto: WallpaperID?
    @State private var pendingFullPhoto: DaybreakWidgetDestination?
    @State private var pendingRecapDetail = false
    @State private var annualReturnYear: Int?
    @State private var showingLinkedTodayPhoto = false
    @State private var destinationVersion = 0
    @State private var isTodayDrawerExpanded = false
    @State private var todayReadingAnchor: String?
    @State private var libraryReadingAnchor: String?
    @State private var librarySearchPresented = false
    @State private var searchFromToday = false
    @State private var libraryCompactDetail = false
    @State private var libraryReturnToDetail = false
    @State private var libraryReturnToRecap = false
    @State private var librarySearchOrigin: WallpaperOccurrence?
    @State private var libraryRecapDetailPresented = false
    @State private var libraryRecapItems: [MemoryGalleryItem]?
    @State private var returnsToToday = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    private var currentSection: AppSection { selection ?? .today }

    private var defersNavigation: Bool {
        model.isPreparingConsent || model.pendingWallpaperConfirmation != nil || model.isApplyingWallpaper
    }

    private func openWidgetDestination(_ destination: DaybreakWidgetDestination) {
        guard !defersNavigation, destination == .today || (library != nil && recap != nil) else {
            pendingWidgetDestination = destination
            return
        }

        returnsToToday = false
        searchFromToday = false
        librarySearchPresented = false
        libraryReturnToDetail = false
        libraryReturnToRecap = false
        librarySearchOrigin = nil
        libraryRecapDetailPresented = false
        libraryRecapItems = nil
        pendingRecapDetail = false
        pendingFavoritePhoto = nil
        pendingHistoryPhoto = nil
        if pendingFullPhoto != destination { pendingFullPhoto = nil }
        destinationVersion += 1
        annualReturnYear = nil
        showingLinkedTodayPhoto = false
        let version = destinationVersion
        switch destination {
        case .today:
            selection = .today
        case .favorites:
            selection = .library
            libraryMode = .recap
            recap?.selectSection(.favorites)
        case .recap:
            selection = .library
            libraryMode = .recap
            recap?.selectSection(.monthly)
            if let recap {
                Task { await recap.goToCurrentMonth() }
            }
        case .annualRecap:
            selection = .library
            libraryMode = .recap
            recap?.selectSection(.yearly)
            if let recap {
                Task { await recap.goToCurrentYear() }
            }
        case .month(let year, let month):
            selection = .library
            libraryMode = .recap
            if let recap {
                Task {
                    await recap.selectMarket(nil)
                    guard version == destinationVersion else { return }
                    await recap.openMonth(year: year, month: month)
                }
            }
        case .year(let year):
            selection = .library
            libraryMode = .recap
            if let recap {
                Task {
                    await recap.selectMarket(nil)
                    guard version == destinationVersion else { return }
                    await recap.openYear(year)
                }
            }
        case .photo(let key, let wallpaperID, let origin):
            selection = .library
            let usesRecap = origin == .month || origin == .year || origin == .favorites
            showingLinkedTodayPhoto = origin == .today
            if origin == .year { annualReturnYear = key.localDate.year }
            libraryMode = usesRecap ? .recap : .gallery
            if let library, let recap {
                Task {
                    if origin == .favorites {
                        recap.selectSection(.favorites)
                    } else if usesRecap {
                        await recap.selectMarket(nil)
                        guard version == destinationVersion else { return }
                        await recap.openMonth(year: key.localDate.year, month: key.localDate.month)
                    }
                    guard version == destinationVersion else { return }
                    await library.reveal(key: key, wallpaperID: wallpaperID)
                    guard version == destinationVersion else { return }
                    if usesRecap, library.selection?.payload?.key == key,
                       library.selection?.payload?.wallpaperID == wallpaperID {
                        pendingRecapDetail = true
                    }
                }
            }
        case .favoritePhoto(let wallpaperID):
            selection = .library
            libraryMode = .recap
            recap?.selectSection(.favorites)
            pendingFavoritePhoto = wallpaperID
        case .onThisDay(let date, let market):
            selection = .library
            libraryMode = .calendar
            library?.setScope(.all)
            if let library, let date, let market {
                let key = OccurrenceKey(source: .bing, market: market, localDate: date)
                Task { await library.reveal(key: key) }
            } else if let library, let date {
                Task { await library.reveal(date: date) }
            }
        }
        pendingWidgetDestination = nil
    }

    private var sectionPages: some View {
        ZStack {
            page(for: currentSection)
                .id(currentSection)
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.22),
            value: currentSection
        )
    }

    @ViewBuilder
    private func page(for section: AppSection) -> some View {
        switch section {
        case .today:
            todayPage
        case .library:
            libraryPage
        case .settings:
            settingsPage
        }
    }

    private var todayPage: some View {
        TodayView(
            model: model,
            library: library,
            isInformationPanelExpanded: $isTodayDrawerExpanded,
            readingAnchor: $todayReadingAnchor,
            onOpenHistory: { item in
                guard let key = item.occurrenceID else { return }
                returnsToToday = true
                selection = .library
                libraryMode = .gallery
                if let library {
                    Task {
                        await library.reveal(key: key, wallpaperID: item.wallpaperID)
                    }
                } else {
                    pendingHistoryPhoto = item
                }
            },
            onSearchTimeline: { query in
                guard let library else { return }
                library.setSearchMarket(nil)
                library.setSearchFilter(.allMarkets)
                library.setSearchYear(nil)
                library.setSearchFavoritesOnly(false)
                library.setSearchQuery(query)
                librarySearchOrigin = nil
                libraryReturnToRecap = false
                libraryReturnToDetail = false
                libraryRecapDetailPresented = false
                libraryCompactDetail = false
                searchFromToday = true
                librarySearchPresented = true
                selection = .library
            }
        )
            .task(id: pendingAction) {
                guard let action = pendingAction else { return }
                pendingAction = nil
                switch action {
                case .applyWallpaper: model.beginApplyWallpaper()
                case .enableAutoSync: model.setAutoSync(true)
                }
            }
    }

    var body: some View {
        NavigationStack {
            sectionPages
                .modifier(WindowToolbarBackdrop(isToday: currentSection == .today))
        }
        .toolbar {
            if currentSection == .library && returnsToToday {
                ToolbarItem(placement: .navigation) {
                    Button {
                        returnsToToday = false
                        selection = .today
                    } label: {
                        Label("返回今日", systemImage: "chevron.left")
                    }
                }
            }
            ToolbarItem(placement: .principal) {
                IconSegmentedControl(
                    selection: Binding(
                        get: { selection ?? .today },
                        set: {
                            returnsToToday = false
                            selection = $0
                        }
                    ),
                    segments: AppSection.allCases.map {
                        IconSegmentedControl<AppSection>.Segment(
                            value: $0,
                            title: $0.title(in: locale),
                            systemImage: $0.icon
                        )
                    },
                    locale: locale
                )
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .daybreakWindowFrosting()
        .environment(\.daybreakActivitySuppressed, defersNavigation)
        .task(id: model.service != nil) {
            model.start()
            guard let service = model.service, library == nil else { return }
            let archive = RecapScreenModel(
                repository: service.repository,
                noteSyncActivity: model.noteSyncActivity
            )
            recap = archive
            library = LibraryModel(
                service: service,
                market: model.market,
                noteSyncActivity: model.noteSyncActivity,
                favoritesDidChange: { [selection = $selection] in
                    if selection.wrappedValue == .library {
                        await archive.reload()
                    }
                }
            )
            storage = StorageScreenModel(
                repository: service.repository,
                currentWallpaperProtection: model.currentWallpaperProtection,
                notifyWidgetDataChanged: { [model] clearThumbnails in
                    model.noteWidgetSnapshotChange(clearThumbnails: clearThumbnails)
                },
                repositoryDidChange: { [selection = $selection, library, recap] in
                    // A cleanup can finish after the user has returned to Timeline.
                    guard selection.wrappedValue == .library else { return }
                    await library?.reload()
                    await recap?.reload(using: library?.snapshot)
                }
            )
            if let item = pendingHistoryPhoto, let key = item.occurrenceID {
                pendingHistoryPhoto = nil
                await library?.reveal(key: key, wallpaperID: item.wallpaperID)
            }
            if let destination = pendingWidgetDestination {
                openWidgetDestination(destination)
            }
        }
        .onChange(of: defersNavigation) { _, deferred in
            if !deferred, let destination = pendingWidgetDestination {
                openWidgetDestination(destination)
            }
        }
        .onChange(of: pendingWidgetDestination) { _, destination in
            guard let destination else { return }
            openWidgetDestination(destination)
        }
        .receiveDaybreakActivity { destination, fullPhoto in
            pendingFullPhoto = fullPhoto ? destination : nil
            pendingWidgetDestination = destination
            openWidgetDestination(destination)
        }
        .onChange(of: model.market) { _, market in
            library?.updateMarket(market)
        }
        .onChange(of: model.syncDataRevision) { _, _ in
            // Folder sync imported records, favorites, pins or verified assets
            // in the background. Refresh the visible repository-backed page;
            // the other page reloads when it next appears.
            model.noteWidgetSnapshotChange()
            Task {
                if selection == .library {
                    await library?.reload()
                    await recap?.reload(using: library?.snapshot)
                } else if selection == .settings, settingsSection == .storage {
                    await storage?.reload()
                }
            }
        }
        .onChange(of: locale) { _, _ in
            // Model-generated feedback is resolved when it is produced. Clear
            // transient action copy and re-run the existing local read paths so
            // any stored error or load state is regenerated in the newly
            // selected interface language instead of keeping the old language.
            model.interfaceLanguageDidChange()
            recap?.dismissActionFeedback()
            storage?.dismissActionFeedback()
            library?.dismissMessages()
            Task {
                if selection == .library {
                    await library?.reload()
                    await recap?.reload(using: library?.snapshot)
                } else if selection == .settings, settingsSection == .storage {
                    await storage?.reload()
                }
            }
        }
    }

    /// Settings lives in the main window, so consent actions only switch the
    /// current page back to Today. `TodayView` observes `pendingAction` and
    /// starts the preflight there; no second window is opened.
    private func goToToday(_ action: AppPendingAction? = nil) {
        selection = .today
        pendingAction = action
    }


    @ViewBuilder
    private var localDataState: some View {
        if case let .failed(message) = model.loadState, model.service == nil {
            VStack(spacing: 12) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.largeTitle)
                Text("无法读取本地历史")
                    .font(.headline)
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                Button("重试") { model.retry() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("正在载入本地内容…")
        }
    }

    @ViewBuilder
    private var libraryPage: some View {
        if let library, let recap {
            // Recap statistics now live inside 时光; there is no separate
            // recap destination or sub-navigation.
            LibraryView(
                model: library,
                recap: recap,
                appModel: model,
                favoritePhoto: $pendingFavoritePhoto,
                pendingFullPhoto: $pendingFullPhoto,
                pendingRecapDetail: $pendingRecapDetail,
                annualReturnYear: $annualReturnYear,
                navigationVersion: destinationVersion,
                readingAnchor: $libraryReadingAnchor,
                searchPresented: Binding(
                    get: { librarySearchPresented },
                    set: { presented in
                        librarySearchPresented = presented
                        if !presented && searchFromToday {
                            searchFromToday = false
                            selection = .today
                        }
                    }
                ),
                compactDetail: $libraryCompactDetail,
                returnToDetail: $libraryReturnToDetail,
                returnToRecap: $libraryReturnToRecap,
                searchOrigin: $librarySearchOrigin,
                recapDetailPresented: $libraryRecapDetailPresented,
                recapItems: $libraryRecapItems,
                showingLinkedTodayPhoto: $showingLinkedTodayPhoto,
                onGoToLatestToday: {
                    showingLinkedTodayPhoto = false
                    selection = .today
                },
                onOpenDestination: openWidgetDestination,
                onOpenSyncSettings: {
                    settingsSection = .sync
                    selection = .settings
                },
                mode: Binding(
                    get: { libraryMode },
                    set: { libraryMode = $0 }
                )
            )
        } else {
            localDataState
        }
    }

    private var settingsPage: some View {
        SettingsView(
            model: model,
            storage: storage,
            section: $settingsSection,
            onApply: { goToToday(.applyWallpaper) },
            onEnableAutoSync: { goToToday(.enableAutoSync) },
            onOpen: { goToToday() }
        )
    }
}

// MARK: - Section tabs

/// Native icon-and-title segmented control used by the window's toolbar
/// section tabs and the Library browse switch.
///
/// SwiftUI's segmented `Picker` keeps only a segment's text on macOS. The
/// AppKit `NSSegmentedControl` draws both when every segment carries an image
/// and a label, so these two controls use it directly instead of drawing a
/// custom selected background.
///
/// Every current use switches content panes, so the control declares AppKit's
/// native tab role on macOS 27 and later. AppKit then owns the appearance and
/// announces the segments as tabs to VoiceOver. AppKit has no public glass
/// segment style for a content-area control before macOS 27: wrapping this
/// control in `NSGlassEffectView` would add a second glass plate around the
/// control's own bezel, and a hand-drawn selection would not be the system
/// control. Earlier systems therefore keep the stock native appearance with
/// icon and title intact, which is the macOS 14 fallback.
///
/// Settings category switching no longer uses this control: its tabs are a
/// real `TabView` so the system draws the native tab bar and selection.
///
/// `selection` remains the single source of truth: the coordinator writes a
/// tapped segment back to the binding, and `updateNSView` mirrors programmatic
/// changes such as a menu command selecting a section.
/// Callers resolve titles in the interface locale; a locale change updates the
/// installed labels in place, so the control keeps its selection and identity.
struct IconSegmentedControl<Selection: Hashable>: NSViewRepresentable {
    struct Segment {
        let value: Selection
        let title: String
        let systemImage: String
    }

    @Binding var selection: Selection
    let segments: [Segment]
    let locale: Locale

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: segments.map(\.title),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.selectionChanged(_:))
        )
        control.segmentStyle = .automatic
        // Size every segment to its icon-plus-title content instead of
        // distributing unused width, so a crowded toolbar never pulls this
        // control over the centered section tabs.
        control.segmentDistribution = .fit
        control.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)

        for (index, segment) in segments.enumerated() {
            if let image = NSImage(
                systemSymbolName: segment.systemImage,
                accessibilityDescription: nil
            ) {
                control.setImage(image, forSegment: index)
                control.setImageScaling(.scaleProportionallyDown, forSegment: index)
            }
            control.setToolTip(segment.title, forSegment: index)
        }

        // The window's section tabs and the Library browse switch both
        // navigate between content panes. Declaring that intent is what lets
        // AppKit draw its tab treatment on macOS 27 instead of the legacy
        // solid segment bezel; earlier systems ignore it.
        if #available(macOS 27.0, *) {
            control.role = .tabs
        }

        context.coordinator.appliedLocale = locale
        control.selectedSegment = index(of: selection)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self

        if context.coordinator.appliedLocale != locale {
            for (index, segment) in segments.enumerated() {
                control.setLabel(segment.title, forSegment: index)
                control.setToolTip(segment.title, forSegment: index)
            }
            control.invalidateIntrinsicContentSize()
            context.coordinator.appliedLocale = locale
        }

        let selected = index(of: selection)
        if selected >= 0, control.selectedSegment != selected {
            control.selectedSegment = selected
        }
    }

    private func index(of value: Selection) -> Int {
        segments.firstIndex { $0.value == value } ?? -1
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: IconSegmentedControl
        var appliedLocale: Locale?

        init(_ parent: IconSegmentedControl) {
            self.parent = parent
        }

        @objc func selectionChanged(_ sender: NSSegmentedControl) {
            guard sender.selectedSegment >= 0,
                  parent.segments.indices.contains(sender.selectedSegment)
            else { return }
            parent.selection = parent.segments[sender.selectedSegment].value
        }
    }
}

/// The Today photograph extends behind the transparent toolbar; page controls
/// stay in the safe content area and the drawer scrolls independently.
private struct WindowToolbarBackdrop: ViewModifier {
    let isToday: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if !isToday {
            content
        } else if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            // macOS 14 cannot replace the title item with a backed heading.
            content.toolbarBackground(.visible, for: .windowToolbar)
        }
    }
}


// MARK: - Frosted window backdrop

extension View {
    /// Gives the hosting window a native, app-wide frosted backdrop.
    ///
    /// The backdrop uses an `NSVisualEffectView` with `.behindWindow` blending.
    /// The system draws the titlebar material separately for legibility.
    ///
    /// Accessibility:
    /// - Reduce Transparency: the window becomes opaque again and the
    ///   backdrop falls back to `windowBackgroundColor`.
    /// - Increase Contrast: a denser semantic tint sits over the blur.
    func daybreakWindowFrosting() -> some View {
        modifier(DaybreakWindowFrosting())
    }
}

private struct DaybreakWindowFrosting: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    DaybreakFrostedMaterial()
                    Color(nsColor: .windowBackgroundColor)
                        .opacity(contrast == .increased ? 0.32 : 0.12)
                }

                WindowAppearanceBridge(isTranslucent: !reduceTransparency)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }
}

/// Native behind-window material. `.underWindowBackground` is the semantic
/// material for a document-window background; WorkDock's `.hudWindow` is the
/// stronger HUD variant of the same blur.
private struct DaybreakFrostedMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Configures only the window that hosts this view. It never touches system
/// settings, wallpapers or other applications' windows.
private struct WindowAppearanceBridge: NSViewRepresentable {
    let isTranslucent: Bool

    func makeNSView(context: Context) -> WindowAppearanceProbe {
        let view = WindowAppearanceProbe(frame: .zero)
        view.isTranslucent = isTranslucent
        return view
    }

    func updateNSView(_ nsView: WindowAppearanceProbe, context: Context) {
        nsView.isTranslucent = isTranslucent
    }

    final class WindowAppearanceProbe: NSView {
        var isTranslucent = true {
            didSet { applyWindowAppearance(force: false) }
        }

        private weak var configuredWindow: NSWindow?
        private var configuredTranslucency: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyWindowAppearance(force: true)
        }

        func applyWindowAppearance(force: Bool) {
            guard let window else { return }
            let needsUpdate = force
                || configuredWindow !== window
                || configuredTranslucency != isTranslucent
            guard needsUpdate else { return }

            configuredWindow = window
            configuredTranslucency = isTranslucent

            window.isOpaque = !isTranslucent
            window.backgroundColor = isTranslucent ? .clear : .windowBackgroundColor

            // The app paints the frosted window material across the full
            // window. Do not let AppKit add a second titlebar material or its
            // hover-only separator; SwiftUI's window-toolbar background is
            // instead driven explicitly by real scroll overlap in AppShell.
            window.styleMask = window.styleMask.union(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none

            window.invalidateShadow()
        }
    }
}
