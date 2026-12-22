# Changelog

[简体中文](CHANGELOG.zh-CN.md) · [Project overview](../README.md)

This changelog consolidates development records. Test and build entries reflect evidence recorded on the dates shown; they do not establish that later edits or every device scenario were verified.

## Unreleased

## 2.1.1 — 2026-12-22

- On Mac, menu bar actions now show both icons and labels. Refresh sits beside the update status. Set Wallpaper and Main Window have their own row, separate from Quit.
- Open About Daybreak from the menu bar panel or the top of Settings → General, whether or not the Dock icon is visible.
- On iPad and iPhone Duo, Settings now adjusts the split view to the system tab bar’s position. This addresses gaps around the status bar, side controls and home indicator. The selected category stays highlighted when you resize the window.

## 2.1.0 — 2026-12-22

- iPhone, Duo and iPad now use system tabs. Settings keeps the selected category when the window changes between one and two columns. Timeline keeps Search visible and groups date, region and link actions under More Actions.
- Open Preview and Share from a full-screen photo. VoiceOver supports zoom and paging, and a menu lets you adjust crop focus. Saving a photo or requesting a shortcut no longer requires dismissing a confirmation. Widgets indicate unavailable thumbnails.

- Mac Settings and About now open separately. Settings remembers the last pane. Use General to choose which icons appear in the Dock and menu bar. The menu bar panel returns to your last browsing position.
- Mac supports narrower windows. Use the arrow keys to select a Gallery photo and Space to preview it. The Photo menu acts on the current selection.

- Mac keeps your place in Timeline when you switch pages. Calendar, Gallery, Recap and region controls now appear in the Timeline header. Search stays in the window toolbar. Both apps reuse unchanged results and release cached images under memory pressure.
- Folder sync batches changes and skips repeat publications when only the fetch time changes. Large local histories upgrade to index v4. Older versions cannot open that local index. Devices using the same folder can update separately.

## 2.0.1 — 2026-12-21

- Today shows the current photo before older thumbnails finish downloading. On Mac, Timeline reuses unchanged gallery and calendar results. Annual statistics load when you open Recap. Both apps limit the memory used by decoded photos.
- After reading a photo, the mobile app removes unprotected cache entries over the storage limit. If notification registration fails while the Mac app runs from a temporary folder, it suggests moving the app to a stable location.

## 2.0.0 — 2026-12-19

- View full photos in the Mac window at a resolution suited to the window, display scale and zoom. Monthly and favorite captions align with the photo. Annual month cards are visible again. Search selected words from titles and stories, or search a year’s favorites in the recap region. Settings and the menu bar list connected displays only.

- Browse a photo from another market without changing the daily source. Open a full photo separately from the crop editor, explore earlier years, filter by local originals, and search favorites by source year. Annual covers use readable local photos from the observation period.
- Widget links identify the displayed period or photo. Copy and paste a Daybreak link to open a matching local record. Native Handoff requires compatible signing by the same team. Neither method transfers the photo.
- Mac confirms the affected displays and lets you resume daily updates on one display. Notification and login choices are separate. On mobile, Apply keeps the selected record through setup and retry. A run request does not confirm a wallpaper change or reproduce the preview crop.
- No repository migration. DaybreakCore (337 tests), MacIntegration (86), Sparkle checks (10) and import boundaries passed. Both hosts and their tests compiled unsigned with Xcode 27.3. Hosted tests, device layouts, real wallpaper writes, external Shortcuts templates, folder propagation and cross-device Handoff: **Not tested**.

## 1.9.2 — 2026-12-17

- On Mac, the Today heading and region have a backdrop over the photo. Calendar thumbnails keep their original brightness outside the date and status labels.

## 1.9.1 — 2026-12-16

- Mobile Calendar separates favorite marks from dates. Tap the month summary to open Recap. Gallery groups photos by source month. In narrow windows, captions sit below the photo and images can extend behind the side toolbar.
- Monthly and yearly recaps keep coverage visible and let you expand the details. Updated the layouts for Today, wallpaper preview, the Mac menu bar and widgets. Simplified settings explanations.

## 1.9.0 — 2026-12-15

- Refined Today, Timeline and Recap layouts across Mac, iPhone and iPad. New windows start with the Today drawer closed and show a matching source Quick Fact when available. On mobile, long Quick Facts fit or scroll.
- Improved photo gallery edges, shadows, annual layouts and the Mac recap selector. About loads the author portrait from the network, with cached and alternate sources.
- Separated Mac storage from recap loading and unified mobile preview handoff to Shortcuts. A preview crop applies to saved or shared files; Shortcuts controls its own wallpaper output.
- Verified unsigned macOS and iOS builds and focused local tests. iPhone, iPad and Duo device layouts, wallpaper handoff and avatar network access remain **Not tested**.

## 1.8.0 — 2026-12-15

- Today on iPhone and iPad displays the wallpaper edge to edge. Drag the Liquid Glass drawer to view the story, wallpaper actions, and history. In wider windows, the drawer sits at the lower left. The native toolbar adapts the status and refresh controls to the available space.
- On macOS, the photo extends behind the title bar. Drag the information drawer to expand or collapse it. The drawer respects Reduce Motion.
- About on both platforms uses the same author portrait and alignment. If the primary image fails, the app tries the repository portrait before showing initials.
- Unsigned Release builds passed for macOS and iOS. Three focused avatar tests covered fallback, response size limits, and cancellation. Device layout, drag behavior, and network reachability were not verified for this release.

## 1.7.1 — 2026-12-14

- Fixed a startup flash of the Dock icon when macOS is configured to hide it. The earlier unsigned macOS build passed; physical-device verification of the Dock flash and the show/hide setting remains unverified. Hosted tests were not run.

## 1.7.0 — 2026-12-13

- Added the native `DaybreakMacWidget` target, covering the five existing widget configurations across the four macOS system families, and a native Favorites gallery for browsing saved images and changing favorite state. The Mac host and mobile host share the schema-v6 snapshot builder; the Mac extension decodes cached images with AppKit and routes taps to the corresponding Mac page.
- The Mac host and widget extension have separate entitlement files for the shared App Group. CI is configured to apply separate ad-hoc signatures, not Team or Developer ID signatures. A local two-process ad-hoc probe confirmed shared-container reads and writes between a host and a sandboxed process. The user's screenshot confirms that a previous Team-signed Mac widget displayed normally.
- XcodeGen project generation succeeded. A targeted Xcode build with signing enabled stopped before compilation because Xcode requested a provisioning profile. The updated CI signing workflow has not run. The new non-focused-window fix and downloaded-package re-signing script remain **Not tested**. CI signing and WidgetKit refresh are also unverified; the screenshot does not verify those changes.

## 1.6.0 — 2026-12-13

- Expanded the optional iOS widget extension to five distinct configurations: Today, Favorites, Monthly Recap, Annual Recap and On This Day. Favorites use only actual saved images in an album stack; Monthly Recap adapts local coverage, metrics and observed dates to the available widget canvas; the largest Today family shows only an exact-match cached source quick fact and reports when none is available. Widget market identifiers remain exact in storage and matching but display as localized region names. All widget copy and Gallery names/descriptions are localized in zh-Hans, English and Japanese. Schema v6 adds optional quick facts, accepts v1-v5 snapshots and limits cached image assets to 22; it retains local coverage and downsampled image limits. All five support small, medium, large and extra-large families, with extra-large portrait on iOS 27.
- `swift test --package-path Packages/DaybreakCore --filter DaybreakWidgetSnapshotStoreTests` passed all 16 focused tests. XcodeGen generation and unsigned generic-iOS `build` plus `build-for-testing` succeeded with the iPhoneOS 27.2 SDK and no Xcode build warnings. The Core test build reports an unrelated unused-variable warning in `RepositoryTests.swift:1838`. No iOS simulator was available, so mobile publisher/deep-link/quick-fact projection tests compiled but did not execute. Physical-device signing, App Group provisioning, visual widget presentation, VoiceOver, refresh and tap-through remain **Not tested**.


## Unreleased — 2026-12-05

- Refined production navigation, Gallery, annual recap, favorites, macOS update settings and menu-bar actions. Subsequent device feedback identified regressions in Gallery focus and toolbar presentation, and a macOS screenshot showed that favorite composition was not yet correct.
- The follow-up removes duplicate favorite headings and the separate removal control, distinguishes return-to-today from calendar navigation, and uses a month-neutral Gallery title. Visual and device acceptance remains pending.
- Added the executable layout, accessibility and localization rules to the English and Chinese product design documents. macOS Debug and unsigned iOS Debug build-for-testing passed with Xcode 27.2 SDKs; DaybreakCore passed 287 tests. Physical-device, VoiceOver, live wallpaper and hosted-app checks remain **Not tested**.

## 1.5.1 — 2026-12-06

- Included the macOS String Catalog in the app target and completed missing zh-Hans, English and Japanese settings, recap and library copy. App-model messages now resolve through the selected interface language.
- Included the iOS asset catalog in the mobile target so the Home Screen `AppIcon` and About `AboutAppIcon` are packaged.
- macOS and iOS unsigned build-for-testing passed with Xcode 27.2. Compiled bundle checks covered 78 macOS update strings and the iOS asset catalog contained both icon sets. Hosted macOS tests and final iOS device UI verification remain **Not tested**.

## 1.4.0 — 2026-12-04

- Added local archive search to Timeline on macOS, iPhone and iPad, with region and favorites filters and grouped image results that retain individual source occurrences. Search does not fetch content or change the repository and sync formats.
- On Xcode 27.2 with the installed macOS 27.2 and iOS 27.2 SDKs, unsigned Release app and test targets compiled. Eight independent Core search tests passed. A 1,826-occurrence synthetic fixture measured 11.50 ms to prepare the index and 13.24 ms median for 21 warm searches on this Mac; measurements are diagnostic, not guarantees.
- macOS search now has independent region and favorites filters. Local archive details use the exact occurrence even when no Bing market profile exists; the market's current date remains unknown without a profile.
- The Release Core search suite passed 12 tests. A synthetic five-year, three-market fixture contained 5,478 occurrences and 1,826 images: index preparation took 23.80 ms; 21 warm high-frequency searches had a median of 18.15 ms and P95 of 18.99 ms. Other tests ran concurrently, so timings are diagnostic.
- Unsigned macOS and iOS Release app and test targets compiled after this refinement. macOS model and local-detail regression tests were compiled but not run because the test target launches the app.
- The macOS settings source-date label follows the selected interface language. Timeline search reuses its index and results when the search inputs are unchanged, and refreshes when indexed content or favorites change.
- After these fixes, 12 Core Release search tests passed, six compiled macOS catalog/date-format checks passed, and unsigned macOS and iOS Release app and test targets compiled. The added macOS model and localization regression tests were compiled, not run; their host can resume wallpaper automation.
- The user reported successful acceptance testing; specific devices and scenarios were not enumerated.
- Hosted tests were not run. Search interaction, accessibility, resizing, multiple windows and wallpaper workflows on physical devices and the live macOS app remain **Not tested**.

## 1.3.3 — 2026-12-04

- Hardened folder-sync publication and limit handling, cache-use protection and Shortcut temporary-file ownership; indexed gallery lookups without changing the wire protocol or storage backend.
- Full independent suites passed: 272 DaybreakCore and 79 MacIntegration tests. Unsigned macOS and iOS Release builds passed; both Release test targets compiled with `ENABLE_TESTABILITY=YES`. Hosted tests were not run.
- The user reported that their acceptance testing found no problems and felt fast; device-specific scenarios were not enumerated.
- The synthetic Release sync probe imported 2,000 favorite operations. Encoded operation files averaged 392 bytes; this fixture's local sync state was 231 bytes and repository index 227,309 bytes. These figures are not representative limits or measured user growth.
- Shared operation history remains append-only. Scanning fails closed above 20,000 files per device or 50,000 total. Publication still verifies retained history on each pass; its long-term iCloud cost is unmeasured. Delivered Shortcut files rely on Shortcuts and system temporary-file cleanup.
- Capacity example, not a user measurement: three devices each independently authoring four operations per day would produce about 4,380, 13,140 and 21,900 files in 1, 3 and 5 years. Real rates, initial history, repeated updates and assets vary. Each local sync checkpoint also has a 4 MiB limit; the sparse probe above does not estimate when it is reached.
- Real-device folder synchronization, delayed downloads, free-account signing, mobile Shortcut and preview behavior, and complete multi-display / Space acceptance remain **Not tested**.

## 2026-11-26 — composition and responsibility boundaries

- Refactored the application and infrastructure boundaries without changing product entry points. macOS display protection now lives in `WallpaperDisplayCoordinator`; repository storage, validation and protection calculations have focused files; Bing transport execution and image validation are separated from the public provider façade.
- Added `scripts/check-import-boundaries.sh` and CI enforcement for Core, platform, mobile, SwiftPM and XcodeGen dependency direction.
- Added timeline market menus across iOS/iPadOS and macOS, limited to supported markets with a locally available thumbnail or original image. Market changes preserve existing navigation state while the selected date remains valid.
- The refactor verification passed 253 DaybreakCore tests, 79 MacIntegration tests, the import-boundary check, an unsigned macOS Release build, and an unsigned iOS Release build.
- Real-device folder synchronization, cross-device propagation, authorization-bookmark persistence after free-account re-signing, complete multi-display and multi-Space acceptance, and full mobile device behavior remain **Not tested**.

## 2026-11-28

- Reduced unused horizontal space on the macOS Today page by centering a wider story column while keeping long body text at a readable measure.
- Split cached originals and thumbnails into separate storage tabs. Each tab uses stable per-kind ordering and independent six-item pagination; protection, deletion and page clamping remain unchanged.
- Verified the macOS refinement build without warnings and ran seven isolated storage pagination tests in a temporary HOME. The refined Today surface was launched once and captured; real storage-tab interaction remains **Not tested**.

## 2026-11-27

- Refined Today, calendar, gallery and recap presentation without changing wallpaper automation or recap counting. Daily source links now use an in-app WebKit or system Safari view; mobile Safari Services cannot enforce or report every subsequent navigation.
- Added macOS Sparkle update integration with an opt-in check/install policy, signed-feed and pre-extraction verification configuration, and a manual DMG fallback. Maintainer public/private key provisioning is required before a stable update feed can be published.
- In a disposable ad-hoc Sparkle test, a signed update changed a scratch app from build 1 to 2 and relaunched it through Launch Services using the documented immediate-install callback. The test used localhost HTTP and an unquarantined app; production HTTPS, Gatekeeper, permissions and data preservation were not verified.
- On the current user's running 1.2.1 application, the gallery showed 11 November records while the yearly recap showed four observed days. Their scopes differ; whether the local observation start explains this particular difference was not determined.
- With Xcode 27.2 and the installed macOS/iPhoneOS SDKs, both unsigned app test targets compiled; DaybreakCore passed 254 tests and MacIntegration passed 79 tests. These results do not establish actual UI, source-page, updater or device behavior.
- Launched the unsigned macOS build once with a temporary HOME and captured the Today surface; the photo, simplified metadata/actions and story remain visible. A sandbox extension message was emitted by direct executable launch; no wallpaper action was triggered. The running user's installed app and settings were not used for this check.

- A macOS ad-hoc build using the bundle identifier as its code-signing identifier showed notification permission as authorized in the user's installed app. The cause of the earlier failure and actual notification delivery remain unverified. The macOS build number was incremented to 5 for the rebuilt 1.2.1.
- CI now ad-hoc signs the macOS app in the release DMG using its `CFBundleIdentifier` as the code-signing identifier, then verifies the signature and identifier. This is not a Developer ID signature; the iOS IPA remains unsigned.
- Refined mobile settings, sync and Shortcuts copy to foreground user-visible outcomes while keeping local folder writes distinct from cross-device propagation and treating the final system wallpaper state as unknown to Daybreak.
- Added the cross-platform product design and copy reference. Mobile and macOS UI changes compile with the unsigned builds recorded below; physical-device and full visual checks remain **Not tested**.

## 2026-11-26

- Added bounded automatic download requests for iCloud-backed sync files that are present but not yet materialized. The sync pass reports pending work and retries after the file provider has had time to finish downloading.
- Added synchronization diagnostics that users can export on request. Reports use a field allowlist and do not automatically upload or include folder paths, bookmarks, device names, or user content.
- File coordination and path-validation changes received synthetic regression coverage. A device report showed repeated `pendingDownloads` before a later pass completed, so the UI and engine treat this as asynchronous file-provider materialization rather than a terminal read error.
- The latest DaybreakCore run passed 254 tests. The iOS Release app compiled without signing against the installed iPhoneOS 27.2 SDK.

## 2026-11-25

- Refined responsive iPhone, iPad, and Duo layouts, image-crop previews, navigation, and app-selected language lookup. These changes do not make the app detect Duo fold state or control the system’s final crop.
- Earlier notes flagged missing English plural forms and the need for native review of translations and safety text; a completed localization audit is not recorded here.
- User feedback reported general mobile use as successful and confirmed Shortcut and automation composition. Device, operating-system, and step-by-step records were not supplied for every scenario, so this is not full device-coverage evidence.
- macOS continues to use public display and Space events. Multi-display behavior and Space reconciliation are separate; full system acceptance, inactive-Space timing, sleep, and restart behavior remain unverified.

## 2026-11-23 onward

- Built the shared Swift 6 data layer for independent image metadata and editorial-story providers, a local repository, bounded caches, calendar history, and recaps based on records actually observed.
- Added native macOS and iOS/iPadOS experiences for browsing, saved history, favorites, and wallpaper workflows. Mobile wallpaper handoff uses App Intents and Shortcuts; it does not directly set the system wallpaper.
- Added local-first protections: missing stories and dates are not fabricated, Bing media is not bundled, and system-wallpaper backup or restore is not part of the product.

## Verification boundaries

Synthetic tests and compilation cover code paths, not system behavior. Do not infer real-device or real-system success from those checks.

Still unverified include physical-device sync and free-account signing behavior; full multi-display and multi-Space acceptance; and the complete range of mobile layout, Shortcut, export, and permission scenarios. Record an unrun scenario as **Not tested**.
