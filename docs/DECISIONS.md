# Architecture decision log

## Accepted decisions

### Mac windows and commands

Settings and About open in separate windows to preserve browsing state. The selected settings pane and menu bar preference stay on this Mac. Opening Settings does not navigate to Today. Confirm automatic overwrite in Settings. Manual wallpaper changes and enabling daily updates still use the main window’s preflight and consent flow. Photo commands use only actions from the focused window to avoid targeting the wrong photo.

### Sync history and navigation

A new fetch time alone does not publish metadata, wallpaper or story changes. Operations and conflict resolution retain the original timestamps. Local increments commit as a batch. The folder scan verifies published records. Only missing or damaged records need repair. A pass that cannot verify the repair stops before merging.

Local index v3 upgrades to v4 on a write when either local operations or accepted IDs reach 128 entries. Lossless blocks preserve sequences, removals and publication progress. Reads validate sizes and checksums and use the existing backup recovery path. Older apps cannot open v4 directly. The folder protocol is unchanged, so other devices can upgrade independently.

On Mac, Timeline retains its view structure after the first visit. Leaving Timeline suspends image tasks but keeps displayed gallery thumbnails for one second. Returning rechecks local files. Today reuses the current photo when the drawer is collapsed. Leaving an expanded drawer releases the reader and its history artwork. Hidden pages do not provide photo menu commands. The cache budget applies to reusable decoded images, not visible images or wallpaper files.

On Mac, the Timeline header hosts its view selector and local actions so the window toolbar does not have to reposition them on each page switch. The toolbar keeps the main navigation and native search. Filters move to a second row when space is limited.

### Local reads and daily refresh

The repository can reuse sorted records until the index changes. Each read still checks the relevant files. Cleanup checks current desktops and active writes again instead of relying on a screen snapshot. Daily photo records and stories share a write when possible. A conflict in one does not prevent saving the other. Today can display the current photo before older thumbnails arrive. The index and sync formats do not change.

### 2.0 — Local photo identity and display consent

A dated destination carries both the occurrence key and wallpaper ID. Resolve it against the receiving window’s local snapshot. Only legacy links without an image ID may select the latest revision directly. An undated favorite has no synthetic occurrence. Widget backgrounds identify a period; individual photos identify a revision. A shared link and `dev.daybreak.view-photo` activity contain no file, bookmark, story or search history. [Handoff](https://developer.apple.com/documentation/foundation/implementing-handoff-in-your-app) needs the same development team. Manual links remain independent of signing and folder sync.

Search filters individual source records before grouping by image. Annual covers use the observed interval, not every record searchable in the archive. Local readability determines the cover, never the recorded day count. No index, folder protocol, widget schema or shortcut reference migration is required.

Automatic wallpaper consent covers a specific photo and the connected displays identified at confirmation. It does not authorize overwriting unknown wallpaper. Resuming one display must not remove protection on another. Startup reads notification status without requesting permission. A shortcut URL cannot prove completion. Keep the existing Apply input until a template can reliably accept crop parameters or return a verified callback.

### Cross-platform UI layout contracts
Production SwiftUI surfaces keep photography content, safe interaction bounds, ordinary content margins and shadow/animation drawing bounds as separate contracts. Shared Gallery views own horizontal scrolling and selection continuity; page hosts own navigation and context-sensitive toolbar actions. Favorites use one title/summary owner and a sibling favorite action, so a detail action never contains another button. This preserves native toolbar behavior, Dynamic Type, VoiceOver and responsive macOS/iPhone/iPad composition without changing recap, repository or wallpaper semantics.

Calendar and Gallery group photos by source dates, not download dates. The Calendar summary counts days with favorites, not unique photos. Keep coverage visible in Recap and put its calculation details behind a disclosure control. Photo tracks may extend behind system bars, but text and controls stay in the safe area.

### Window state and local records

Wide Settings windows use a UIKit split view for the sidebar and navigation bars. The settings forms remain in SwiftUI. Keep the system tab bar outside the split view and never mirror navigation controls into the status area.

iPhone, Duo and iPad use one system tab bar. Keeping the same navigation container across window sizes avoids rebuilding pages and estimating bottom bar height. Both Settings layouts use the same window-local category selection. The crop preview opens after the viewer closes and keeps the displayed file protected throughout the transition. When only a thumbnail is shown, the preview identifies the limited export resolution.

Each mobile window owns its preview and Shortcuts handoff across layout changes. Only an explicit request in the preview can start a handoff when that preview closes. Crop settings apply to file export, not to the shortcut. The Mac storage and recap views read the same repository independently. Storage does not calculate recaps. Cleanup must still check protection for the current desktop and active writes.

The Today gallery selects earlier anniversaries of the source date across markets before grouping by image. A single-market recap retains all matching occurrences for its coverage calculation.

### Public Apple APIs only
macOS wallpaper operations use public `NSWorkspace` and display APIs. The app does not edit Dock or WallpaperAgent databases and does not promise atomic updates across inactive Spaces.

### Local-first repository
Each device owns a local repository. The repository stores versioned metadata, occurrences, stories, thumbnails and local references. Its actor serializes writes within the owning process. On mobile, `WindowGroup` scenes share `MobileStore.shared`; App Intents route through `MobileIntentService.shared` to that process's `MobileDataStore.shared`. If an App Intent runs in another process, `.process-lease` fails closed before it can write. On macOS, the sole production app target creates one `AppModel` shared by its main `Window` and `MenuBarExtra`, with no helper or extension writer. This is a single-owner guarantee for the normal app process, not a cross-process lock: independently launched macOS app copies are unsupported and uncoordinated. Any future app-owned process writer must reuse the existing owner or add cross-process coordination before opening the same directory.

### Optional folder sync
Users can select a shared folder, including an iCloud Drive folder, through public document-picker and file-coordination APIs. Sync exchanges versioned operations and content-addressed assets. It does not require CloudKit, an app-specific container, App Groups or paid entitlements. Bookmarks stay device-local.

### Optional mobile WidgetKit snapshot

The mobile app can publish a small, versioned, read-only snapshot and thumbnail to an App Group container. The source occurrence keeps the image, market and source date. The widget does not derive the displayed date from the device clock. Both targets use empty App Group and entitlement settings by default. If the signing team cannot provision App Groups, the main app still works and the widget reports unavailable storage.


### Mobile wallpaper workflow
iOS and iPadOS expose App Intents and Shortcuts integration. The app does not claim that an app API directly changes system wallpaper. System confirmation, preview, automation timing and crop behavior remain platform-dependent. Daybreak Apply and Daybreak Daily can append the `Send Daybreak Wallpaper Notification` App Intent after the system `Set Wallpaper Photo` action, passing the same `IntentFile` returned by the Daybreak image intent; the notification recovers metadata from that file's encoded wallpaper identity and attaches a thumbnail generated from that exact image. Users must authorize notifications in the app's Shortcuts guide. A submitted notification does not verify the system wallpaper action. The iCloud shortcuts are externally hosted, have no source templates in this repository, and cannot be silently updated by the app; users must manually add the action using the guide if a shared shortcut lacks it.

### Honest Bing content
The app preserves source locale and provenance. Missing story content is shown as unavailable. It never fabricates text, dates, image metadata or recap statistics.

### Local archive search
Timeline search uses an immutable in-memory index derived from the local repository snapshot, shared by both app platforms. It does not fetch network content or change repository and sync formats. Search preserves image and occurrence identities and only includes stories associated by source, market, date and image evidence. A fresh snapshot invalidates the previous index.
Local archive details use the stored occurrence's exact source, market and date independently of online provider support. A market without a Bing profile has no inferred current market date; fetching new content still requires a supported profile.

### Distribution
macOS apps in CI DMGs receive an ad-hoc signature whose identifier matches `CFBundleIdentifier`; this is not a Developer ID signature. iOS and iPadOS artifacts remain unsigned IPAs for user signing and sideloading. The project does not use App Store distribution, telemetry, backend services or bundled Bing media.

### macOS release checks
Use Sparkle 2.10.1 for macOS updates from a stable HTTPS GitHub Release appcast. Require an EdDSA-signed feed and verify update archives before extraction. Automatic checks and installation are opt-in; a public GitHub Release DMG remains available as a manual fallback. A build without a provisioned public key cannot perform authenticated Sparkle updates. Ad-hoc signing is not Developer ID signing.

In disposable ad-hoc-signed Sparkle 2.10.1 hosts, an EdDSA-signed archive was accepted and a tampered archive was rejected. A Launch Services test installed an update from build 1 to 2 and relaunched build 2 after the documented immediate-install callback; without that callback, replacement occurred but relaunch was not observed. The test used a localhost HTTP feed and an unquarantined app in a writable user directory. It did not validate Daybreak's production DMG, Gatekeeper, notification identity, user permissions or data preservation; those scenarios and the authenticated release-feed process require separate verification.

## Deferred questions

- Long-term stability and field coverage of the Bing homepage model across `zh-CN`, `en-US` and `ja-JP`.
- End-to-end App Intent, Shortcuts and wallpaper behavior on authorized devices, including Duo crop behavior.
- Complete multi-display and multi-Space reconciliation under display changes and Mission Control.
- Real-device provisioning and refresh behavior for the optional App Group widget; the default no-entitlement build is covered by project configuration and compile checks.
- A future multi-process repository implementation and migration strategy.

## Evidence rule

A build, test or device behavior is reported as verified only when its command or device evidence exists. Unexecuted system scenarios remain untested.

## Composition and responsibility boundaries

- Date: 2026-11-26. Status: accepted.
- Decision: Use value types for domain identities and snapshots, protocols for platform and external-service boundaries, actors for shared mutable state, and composition for application orchestration and infrastructure. Keep `AppModel`, `WallpaperRepository`, and `BingProvider` as stable entry points while delegating display protection, repository storage and validation, request execution, and image validation to focused collaborators.
- Alternative: Add inheritance layers or introduce a protocol for every small operation. Rejected because SwiftUI and Swift concurrency favor composition, value semantics, and explicit actor boundaries. Excessive protocols would widen the call surface without improving behavior.
- Evidence: `WallpaperDisplayCoordinator.swift`, `WallpaperRepositoryStorage.swift`, `WallpaperRepositoryValidation.swift`, `WallpaperRepositoryProtection.swift`, `BingRequestExecutor.swift`, `BingHTTPTransport.swift`, `BingImageValidator.swift`, and `scripts/check-import-boundaries.sh`.
- Consequence: Existing entry points remain stable while internal responsibilities can evolve and be tested independently. New behavior should extend a focused collaborator instead of enlarging an entry-point object.
- Tests: `swift test --package-path Packages/DaybreakCore`, `swift test --package-path Platform/MacIntegration`, unsigned macOS and iOS Release builds, and the import-boundary check were executed.
## Optional WidgetKit App Group transport

- Date: 2026-12-12. Status: accepted for the mobile widget.
- Decision: Keep App Group sharing as an opt-in build capability. The default mobile app and embedded WidgetKit extension have no App Group entitlement. When configured, the host publishes one versioned, read-only schema-v6 aggregate snapshot for Today, Favorites, Monthly Recap, Annual Recap and On This Day, with at most twenty-two cached image assets written before the JSON is atomically replaced. The data comes from one local repository snapshot and recap projections; the extension never fetches network content. Recaps expose local observation coverage, and On This Day matches exact market-local dates across prior stored years, including leap-day eligibility. Today preserves its exact source market and date; a quick fact is available only from an exact, available story match and retains the source text. The widget localizes the display region without changing the exact market used for joins and deep links. Schema v6 accepts v1-v5 snapshots; unknown observation boundaries remain unknown. The extension displays recorded source dates, never a device-derived date.
- Alternative: Require App Groups for all mobile installs, or have the widget fetch network content independently. Rejected because signing capability is not available to every sideload setup, while extension-owned fetches would weaken offline behavior and duplicate provider logic.
- Evidence: 16 focused `DaybreakWidgetSnapshotStore` tests pass; unsigned generic-iOS build and build-for-testing compile the host, extension and mobile test targets with the iPhoneOS 27.2 SDK and no build warnings. XcodeGen project generation succeeds. No iOS Simulator was available, so mobile publisher/deep-link tests were compiled but not executed. App Group provisioning, widget presentation, VoiceOver and tap-through remain **Not tested**.
- Risk: Widget availability depends on developer provisioning and system-controlled WidgetKit refresh timing. Missing group access disables shared content without affecting the host app.
- Consequence: Keep build settings `DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER` and `DAYBREAK_WIDGET_ENTITLEMENTS` empty by default. Users who can provision App Groups may set both locally; do not commit team or provisioning data.
- Tests: Sixteen isolated snapshot-store tests passed. Unsigned generic-iOS `build` and `build-for-testing` passed; mobile publisher, deep-link and quick-fact projection tests compile but were not executed because no iOS Simulator was available. No simulator runtime was downloaded. Physical-device signing, widget installation, visual presentation, VoiceOver, refresh and tap-through remain **Not tested**.

## macOS WidgetKit shared snapshot

- Date: 2026-12-13. Status: accepted; WidgetKit system behavior remains unverified.
- Decision: Embed a macOS `DaybreakMacWidget` extension and reuse the five existing widget configurations, schema-v6 snapshot store, presentation builder, and SwiftUI views. Compile the existing layouts for `.systemSmall`, `.systemMedium`, `.systemLarge`, and `.systemExtraLarge`; decode cached image data with AppKit on macOS. The host publishes from the single local repository after launch/cache load, refresh, market or language changes, favorites, sync imports, and cache invalidation. The extension never fetches network content. Taps route to the corresponding Mac page and preserve the exact market-local date for On This Day.
- Signing: The host remains unsandboxed; the widget extension enables App Sandbox. Ad-hoc releases retain `group.dev.daybreak.widget` and separate entitlements. Because `codesign` does not expand Xcode build-setting tokens, CI resolves each entitlement into a temporary plist using the group read from the built Info.plists, validates the resolved group, and then signs. Local Apple Development builds can override the group with `<Team ID>.dev.daybreak.widget`; this profile-free macOS path is implemented but not yet verified.
- Alternative: Let the extension read the host's application-support path, or have it fetch/cache its own data. The sandboxed extension cannot rely on the host's private container, while extension-owned network access would break offline behavior and duplicate repository logic.
- Evidence: A local two-process probe showed that an ad-hoc host and a separately ad-hoc-signed sandboxed process can read and write the same App Group container on this Mac. This does not prove WidgetKit can discover, load, display, or refresh the real extension. An Xcode signing build with the previous `group.*` form stopped before compilation because it requested a provisioning profile. The Team-ID-prefixed profile-free build and updated CI signing path have not run.
- Risk: The default ad-hoc `group.*` identifier is not tied to a signing team and is not a team-signing identity boundary. Keep the container limited to bounded widget snapshots and cached thumbnails. WidgetKit installation, availability, and refresh timing remain **Not tested**.
- Consequence: Keep the host unsandboxed, the extension sandboxed, and preserve the distinct entitlements in CI. CI must resolve entitlement build-setting tokens before manual signing. A build with `CODE_SIGNING_ALLOWED=NO` compiles but does not grant runtime App Group access.
- Tests: Existing deep-link tests now cover the shared parser used by both hosts. No macOS WidgetKit installation, extension launch, visual presentation, or refresh test was run.


