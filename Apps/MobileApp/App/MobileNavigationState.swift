import DaybreakCore
import Foundation
import Observation

/// Both master/detail surfaces need room for the list and its detail.
/// A wide but short window still uses a single navigation stack.
enum MobileSplitLayout {
    static func fits(_ size: CGSize) -> Bool {
        size.width >= 760 && size.height >= 500
    }
}

// MARK: - Interface-language lookup

/// Resolves Daybreak string-catalog keys in an explicit interface language.
///
/// `String(localized:locale:)` takes a locale, but Apple documents that it only
/// formats interpolated values with it: “This doesn’t change which locale the
/// system uses to look up the localized string.” A `LocalizedStringResource`
/// stores the locale used for the lookup itself, and the `String(localized:)`
/// initializer that takes a resource honours it, so app-owned copy can follow
/// the in-app interface language without relaunching.
enum MobileLocalizedString {
    /// Returns the string-catalog entry for `key`, looked up in `locale`.
    ///
    /// Keys stay compile-time `String.LocalizationValue` literals, so the
    /// string catalog keeps extracting them; only the lookup locale is decided
    /// at runtime. The resource's default bundle is the app's main bundle,
    /// which is where the compiled catalog lives.
    nonisolated static func resolve(
        _ key: String.LocalizationValue,
        locale: Locale
    ) -> String {
        // `MobileInterfaceLanguage.system` supplies `.autoupdatingCurrent`:
        // there is no explicit override, so defer to the bundle's own language
        // choice. That also honours a per-app language chosen in iOS Settings,
        // which `Locale.current` does not reflect.
        guard locale != .autoupdatingCurrent else {
            return String(localized: key)
        }
        return String(localized: LocalizedStringResource(key, locale: locale))
    }
}

/// Per-window navigation and selection state for the mobile app.
///
/// Exactly one instance exists per `WindowGroup` scene. The shared `MobileStore`
/// is injected once per process, while this object owns the selected primary
/// section and any cross-section request so resizing a window, entering or
/// leaving Duo expanded mode, or opening a second window never shares or loses
/// another scene's navigation.
@MainActor
@Observable
final class MobileNavigationState {
    enum Section: String, CaseIterable, Identifiable, Hashable {
        case today
        case timeline
        case settings

        var id: String { rawValue }

        /// Section title resolved from the string catalog in `locale`.
        ///
        /// The locale selects the lookup itself, not just interpolation
        /// formatting: resolving through `MobileLocalizedString` keeps the
        /// catalog key but asks Foundation for the string in `locale`, so a
        /// language change reaches chrome that was already installed.
        ///
        /// Navigation and tab-bar chrome keep the title *string* they
        /// installed and do not re-resolve a `LocalizedStringKey` when only the
        /// interface-language environment changes. Resolving to a plain string
        /// turns a language change into an ordinary value change, which the
        /// system applies in place without replacing the selected section,
        /// navigation path, date or preview.
        func localizedTitle(in locale: Locale) -> String {
            switch self {
            case .today: MobileLocalizedString.resolve("今日", locale: locale)
            case .timeline: MobileLocalizedString.resolve("时光", locale: locale)
            case .settings: MobileLocalizedString.resolve("设置", locale: locale)
            }
        }

        var systemImage: String {
            switch self {
            case .today: "sunrise.fill"
            case .timeline: "calendar"
            case .settings: "gearshape"
            }
        }
    }

    /// A date the user explicitly asked to inspect in Timeline.
    ///
    /// The request carries its own identity so Timeline can distinguish a new
    /// request for the same date from a request it already handled.
    struct TimelineRequest: Hashable, Identifiable {
        let id = UUID()
        let key: OccurrenceKey
        let wallpaperID: WallpaperID?
        let origin: DaybreakPhotoOrigin?
        var date: LocalDate { key.localDate }
        var market: Market { key.market }
    }

    enum WidgetTimelineFocus: Hashable {
        case favorites
        case recap
        case annualRecap
        case month(year: Int, month: Int)
        case year(Int)
        case favoritePhoto(WallpaperID)
    }

    struct WidgetTimelineRequest: Hashable, Identifiable {
        let id = UUID()
        let focus: WidgetTimelineFocus
    }

    struct FullPhotoRequest: Identifiable {
        let id = UUID()
        let key: OccurrenceKey
        let wallpaperID: WallpaperID
    }

    struct ViewerPresentation: Identifiable {
        let id = UUID()
        let items: [MemoryGalleryItem]
        let initial: MemoryGalleryItem
        let urls: (WallpaperID) async -> (thumbnail: URL?, original: URL?)
        let isFavorite: (WallpaperID) -> Bool
        let toggleFavorite: (WallpaperID) -> Void
        let download: ((WallpaperID) async -> Void)?
        let onSelect: (MemoryGalleryItem) -> Void
    }

    struct ExternalRequest: Identifiable {
        let id = UUID()
        let destination: DaybreakWidgetDestination
        let fullPhoto: Bool
    }

    var selectedSection: Section = .today
    var widgetTimelineRequest: WidgetTimelineRequest?
    var fullPhotoRequest: FullPhotoRequest?
    var pendingFullPhoto: FullPhotoRequest?
    var openSyncSettings = false
    var returnToToday = false
    var returnToSearch = false
    var offersLatestToday = false
    var viewerPresentation: ViewerPresentation?
    var viewerFocusRestoreToken = 0
    var viewerActionFailed = false
    var isBlockingModalPresented = false
    var pastPhotoStack: [TimelineNavigationState] = []
    var annualReturnMonth: (year: Int, month: Int)?
    var galleryScrollAnchor: String?
    var galleryUnfilteredAnchor: String?
    var missingRequestID: UUID?
    var preservingMissingForSync = false
    var isPhotoViewerPresented: Bool { viewerPresentation != nil }
    var externalRequest: ExternalRequest?

    func enqueue(_ destination: DaybreakWidgetDestination, fullPhoto: Bool = false) {
        cancelPendingNavigation()
        externalRequest = ExternalRequest(destination: destination, fullPhoto: fullPhoto)
    }

    func cancelPendingNavigation() {
        externalRequest = nil
        timelineRequest = nil
        widgetTimelineRequest = nil
        pendingFullPhoto = nil
        fullPhotoRequest = nil
        missingRequestID = nil
        preservingMissingForSync = false
        offersLatestToday = false
    }

    func confirmResolvedPhoto(key: OccurrenceKey, wallpaperID: WallpaperID?) {
        guard let pending = pendingFullPhoto,
              pending.key == key, pending.wallpaperID == wallpaperID else { return }
        pendingFullPhoto = nil
        fullPhotoRequest = pending
    }

    /// Pending hand-off from Today to Timeline. Timeline consumes it (sets its
    /// own selected date/market and clears it) and remains the owner of all
    /// later calendar selection.
    var timelineRequest: TimelineRequest?

    /// Shows Timeline, optionally selecting a real stored date and market.
    func openTimeline(date: LocalDate? = nil, market: Market? = nil, wallpaperID: WallpaperID? = nil) {
        fullPhotoRequest = nil
        pendingFullPhoto = nil
        externalRequest = nil
        returnToToday = selectedSection == .today && date != nil && market != nil
        widgetTimelineRequest = nil
        if let date, let market {
            timelineRequest = TimelineRequest(
                key: OccurrenceKey(source: wallpaperID?.source ?? .bing, market: market, localDate: date),
                wallpaperID: wallpaperID,
                origin: nil
            )
        } else {
            timelineRequest = nil
        }
        selectedSection = .timeline
    }

    func openTimeline(key: OccurrenceKey, wallpaperID: WallpaperID, origin: DaybreakPhotoOrigin? = nil) {
        if origin == nil {
            fullPhotoRequest = nil
            pendingFullPhoto = nil
            externalRequest = nil
        }
        returnToToday = false
        widgetTimelineRequest = nil
        timelineRequest = TimelineRequest(key: key, wallpaperID: wallpaperID, origin: origin)
        selectedSection = .timeline
    }

    func open(_ destination: DaybreakWidgetDestination, fullPhoto: Bool = false) {
        returnToSearch = false
        returnToToday = false
        offersLatestToday = false
        if case .photo(_, _, .today) = destination { offersLatestToday = true }
        fullPhotoRequest = nil
        pendingFullPhoto = nil
        if fullPhoto, case .photo(let key, let wallpaperID, _) = destination {
            pendingFullPhoto = FullPhotoRequest(key: key, wallpaperID: wallpaperID)
        }
        switch destination {
        case .today:
            timelineRequest = nil
            widgetTimelineRequest = nil
            selectedSection = .today
        case .favorites: openTimeline(forWidget: .favorites)
        case .recap: openTimeline(forWidget: .recap)
        case .annualRecap: openTimeline(forWidget: .annualRecap)
        case .onThisDay(let date, let market):
            openTimeline(date: date, market: market)
            returnToToday = false
        case .month(let year, let month): openTimeline(forWidget: .month(year: year, month: month))
        case .year(let year): openTimeline(forWidget: .year(year))
        case .photo(let key, let wallpaperID, let origin): openTimeline(key: key, wallpaperID: wallpaperID, origin: origin)
        case .favoritePhoto(let id): openTimeline(forWidget: .favoritePhoto(id))
        }
    }

    func openTimeline(forWidget focus: WidgetTimelineFocus) {
        fullPhotoRequest = nil
        pendingFullPhoto = nil
        externalRequest = nil
        returnToToday = false
        timelineRequest = nil
        widgetTimelineRequest = WidgetTimelineRequest(focus: focus)
        selectedSection = .timeline
    }
}
