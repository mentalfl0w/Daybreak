# Daybreak product design and copy

## Viewing and returning in 2.0

Select text in a title or story and choose Search Timeline from the system menu. You can edit or clear the selected words in the search field. The separate search button starts with the title. Annual favorites search keeps the recap’s region filter and uses the source year, without changing coverage statistics.

On Mac, the Timeline region menu changes only the browsing scope. Use Set Current Region as Daily Source to change the daily feed. Settings and the menu bar show connected displays only. Disconnecting a display preserves its assignment. A single healthy display gets a one-line summary. For paused updates, distinguish manual protection, another wallpaper and an unreadable wallpaper.

Use aspect fill on Today and aspect fit in the viewer. Keep the original colors and the whole frame. A tap toggles controls; a drag pans a zoomed photo and changes photos only at fit. Keep the close control accessible and the information panel scrollable. Reserve glass for controls, not story text. When space permits, put the title and source date/market below a gallery photo even in a wide window. In a shallow window, keep a compact caption over the photo rather than reducing it to a strip.

Keep each window’s reading position, selection and search separate. A change in available space is not a selection. A recap photo returns to its collection, not automatically to the calendar. Show an explicit action to switch the daily market. For an outdated link, ask before opening a replacement. Explain missing local content without suggesting a link transfers a file.

Group Save Current Crop and Share Current Crop. Set Wallpaper uses the shortcut’s framing. “Run Requested” means the system accepted a request, not that it ran or changed the wallpaper. On Mac, name the affected displays before changing manual assignments. Distinguish the daily policy from the last observed result.


## Content and visual hierarchy

Images, stories and real user results are the primary content on every platform. Use system navigation, toolbars and controls for interaction. Keep normal states quiet by moving cache, provenance and synchronization details into an on-demand status or diagnostic view.

Use one content model across macOS, iPhone, Duo and iPad while allowing each platform to compose it differently. Choose compact, intermediate or expanded layouts from available width and readable content space. Do not infer layout from device names or orientation alone.

Photography surfaces should respect the source composition during browsing. Wallpaper crop and preview controls belong to the wallpaper preview flow. Avoid stacked cards, repeated borders and multiple equally prominent buttons when spacing and native hierarchy can group the content more naturally.

Reserve Liquid Glass or system materials for navigation, floating controls and focused actions. Keep the photograph clear and avoid nesting translucent containers. Support Dynamic Type, VoiceOver, increased contrast, reduced transparency and reduced motion.

## Layout contracts

Treat drawing bounds, safe layout bounds and ordinary content margins as separate contracts. Let image tracks extend beneath an applicable sidebar, toolbar or floating control when native scrolling supports it. Keep titles, metadata, reading text and focused actions inside safe layout bounds. Use `contentMargins`, `safeAreaInset`, `safeAreaPadding` and scroll-edge APIs only at the view layer that owns the corresponding boundary. Avoid fixed device widths, orientation branches and compensating offsets.

Native controls own navigation, focus, material and accessibility behavior. Custom surfaces are limited to product-specific photography presentation and focused information. Every layout must remain usable when the window changes size, Dynamic Type grows, transparency is reduced or motion is reduced.

Visual acceptance requires checking the actual production view at compact, intermediate and expanded widths, including first, middle and last gallery cards, window resizing, long localized labels and VoiceOver labels. Code review, compilation and automated tests are separate evidence from visual or physical-device validation.


## Gallery and action semantics

Monthly Gallery is named “Month in Photos” (月度留影 / 月の写真), so historical months do not imply the current month. All platforms select the same representative occurrences: source-local date descending, preferred current market first for equal dates, deterministic market and identity tie-breakers, then image-level deduplication while retaining the selected occurrence identity. Favorites do not change ordinary date ordering.

The focused card is centered at full scale and opacity; neighboring real cards remain smaller and quieter, with continuous center-distance transitions and no fabricated filler cards. Card size considers both available width and readable height. Native scrolling and platform-specific composition remain intact on macOS, iPhone, Duo and iPad.

Gallery information is a compact two-line layer: title, then source date and market. Liquid Glass is limited to this focused information layer on supported systems, with system Material fallback and reduced-transparency alternatives. Adjacent information fades with focus; long localized titles and accessibility text expand naturally.

User-facing actions describe their purpose. “Set Wallpaper” starts the existing Shortcuts handoff and does not claim final system wallpaper success; “Shortcuts” remains the name for configuring that automation. Preview, favorite, source sharing and wallpaper handoff remain separate actions, and action grids use equal-width cells when space permits.
## Widget presentations

Compact Today shows the photo and title. Larger layouts also show the source date and region. The largest size can show the original quick fact when the story matches the photo, date and region. Omit the section when no matching fact is available.

Favorites stacks distinct saved photos without adding copies to fill empty space. Smaller Monthly Recap widgets show local coverage and, when space permits, recorded dates. Extra-large layouts show up to five distinct photos cached locally for the month. Only the featured photo shows its title, source date and region. Supporting photos have no text overlays. Adapt the arrangement to the available width and height. Base counts and coverage on local records.

VoiceOver retains the source date and region for Today and each Monthly Recap photo, even when the caption is hidden. Use the selected interface language for labels and region names (Simplified Chinese, English or Japanese). Keep the exact market identifier for matching and links.

## States and copy

Normal content should not repeat internal cache or matching status. Loading, empty and error states should state what happened and the next useful action. Warnings belong beside an action that can affect permissions, storage, synchronization or the current wallpaper.

Use natural product language in the interface. Keep implementation details, error codes and architecture decisions in diagnostics or engineering documentation. Preserve exact source, copyright, date, market and wallpaper-result semantics whenever they affect user decisions.

## macOS and mobile composition

The Mac main window switches between Today and Timeline. Press ⌘, for the separate Settings window or ⌘3 for Storage. Open About Daybreak from the menu bar panel or Settings → General, even when the Dock icon is hidden. Opening the main window from the menu bar preserves the browsing position. Keep at least one entry in the Dock or menu bar.

Mac Gallery and Calendar show details beside the selection in wide windows and in place of the list in narrow windows. With Gallery focused, use the arrow keys to select, Space to preview or close, Return for details and Escape to go back. The Photo menu acts on the selection and never substitutes today's photo. Use ⌘F to search Timeline and ⌘R to refresh the current page.

In the Mac photo viewer, Close sits at the top left and Favorite, Info and Download Original at the top right. For collections, the bottom center shows the current position and paging buttons. Hide these for a single photo. Hovering over an icon shows its action.

On iPhone, Duo and iPad, use system tabs for Today, Timeline and Settings. Let the system position the tab bar and reserve its safe area. Do not add a second bottom bar or a sidebar for primary navigation. Timeline and Settings use two columns when the window is at least 760 points wide and 500 points tall. Smaller windows show details in a navigation stack. Keep the selected settings category when resizing. If the user has not chosen a category, the second column shows Language without pushing that page when the window narrows.

Use a menu for the monthly, annual and favorites views of Recap. On Mac, make the heading the menu instead of reserving a row for a picker. Keep month labels and statistics inset, but let the Favorites photo track extend to the window edges. On Mac, Command-R updates Today from the source or reloads local records in Timeline. It does neither in Settings.

On macOS, keep the main window photo-first and let the menu bar offer a small set of daily wallpaper actions. Display selection, overwrite confirmation and automation failures remain available where the user can act on them. On mobile, keep Today as a continuous reading flow and hand system wallpaper changes to Shortcuts with an honest unknown final result.

Timeline, Library and Recap should feel like a visual archive. Thumbnails, representative images and favorites lead the page; coverage and counts support the story without becoming a dashboard.

On mobile, center each day number independently of the favorite and today marks. In narrow Recap galleries, put the title and date below the photo. Photos can extend behind the side toolbar. Keep captions and actions clear of it.

Keep one month/year switch in Calendar. The calendar summary opens the selected month in Recap. Group Gallery photos by source month. Keep each dated record in All, but show each photo only once in Favorites. Keep recorded days, region and coverage visible in monthly and yearly recaps. Show the date range and calculation rules on request. Explain unavailable coverage instead of showing zero percent.

Today fills the window with the photograph. Start each launch and new window with the drawer closed. Keep its state while switching pages or resizing that window. Show the title and actual source date when closed. On mobile, include the region. Show the original Quick Fact only when the source matches the photo, region and date. On Mac, show up to three lines when closed. On mobile, fit the full Quick Fact. If space runs out, keep the handle fixed and let the summary scroll. When open, put the main actions before the credit, full Quick Fact, story and historical photos. Keep the handle accessible when a short window makes the heading scroll with the story. Support a click or tap, dragging, keyboard activation and VoiceOver.

On mobile, Preview and Share opens the photo currently in the full-screen viewer. Drag or use the focus menu to adjust the crop. Saving and sharing use the preview crop. Undated favorites can be exported but cannot be sent to Shortcuts for wallpaper changes. VoiceOver actions support zoom, paging and showing or hiding controls.

The wallpaper button opens the setup guide until the shortcut is configured. It then passes the photo ID, source date and market to Shortcuts. The shortcut uses its own framing settings. A request to run the shortcut does not confirm a wallpaper change. Successful saves and accepted requests show dismissible messages without requiring confirmation.

Keep the mobile glass Today title fixed. Use native toolbar actions for status and refresh. Follow the system toolbar axis where supported. Start with the mobile drawer closed. Expand the drawer along the bottom in narrow windows or on the left in wide windows. Keep controls clear of system bars and scroll indicators. Use one layer of system glass and an opaque fallback for reduced transparency or increased contrast. Preserve Dynamic Type, reduced motion, cached content, offline recovery, sources and history. About uses a cached author portrait when available. Otherwise it loads the public GitHub profile photo, then tries the repository portrait via the GitHub API or jsDelivr. If all sources fail, show initials and allow a retry on mobile. Do not bundle the portrait.

Gallery records and annual recap days have different scopes: the gallery can include older archived records, while recap coverage uses the local observation window. Explain the distinction without changing the underlying counts or implying that unobserved dates had no content.

Timeline search operates on the local archive across all regions by default, with current-region and favorites filters. Group repeated images visually while retaining a selectable result for every matching source date and region. Distinguish an empty query, loading and no matches; leaving search preserves the previous timeline browsing state.
On macOS and mobile, Timeline uses the same three internal modes: Calendar for date navigation, Gallery for the visual archive, and Recap for monthly, annual and favorites coverage. Recap coverage remains based on local observations; gallery history can extend beyond that window.

Open daily source pages in the app without changing the selected date or replacing the underlying reading surface. macOS uses a WebKit sheet; mobile uses the system Safari view. Offer an external browser for pages that cannot load. Validate the initial address and never expose application data through a web bridge.

Storage shows cached originals and thumbnails in separate tabs. Each tab keeps its own stable order and compact pagination, so users can inspect one cache type without mixing file roles or scrolling through an unnecessarily long combined list. Protection and deletion affordances remain on each row.

## Accessibility and localization

Use semantic system controls and labels with at least a 44-point target where the platform requires it. Keep layouts readable under large accessibility sizes and long localized strings. Localize the semantic message rather than translating implementation text literally. Retain keys used by dynamic lookup until all callers are checked.

## Sync

Describe sync as changes written by this device to the user-selected iCloud Drive folder. Completion does not prove another device received, imported or used those changes; propagation timing is outside Daybreak's control.

Each device keeps its own local data. Folder access permission stays on the device that granted it. Turning sync off does not delete local data or existing folder contents. State the actual default and optional synced content without exposing storage implementation details.

## System wallpaper actions

Daybreak hands an image to Apple Shortcuts; the system shortcut performs the wallpaper action and presents its result. Daybreak cannot read or confirm the final wallpaper state. A notification or an opened shortcut is not proof that wallpaper changed.

Keep permission states distinct from operation results. Pair an error with a practical next step, and keep detailed error tokens in opt-in diagnostics.

## Canonical screen names

| Screen | Simplified Chinese | English | Japanese |
| --- | --- | --- | --- |
| Today | 今日 | Today | 今日 |
| Timeline | 时光 | Timeline | タイムライン |
| Monthly Gallery | 月度留影 | Month in Photos | 月の写真 |
| Set Wallpaper | 设置壁纸 | Set Wallpaper | 壁紙を設定 |

Use these names consistently in settings, shortcuts and help. Update all supported catalog translations when changing user-facing copy; retain keys used through dynamic localization lookup unless every caller has been checked.
