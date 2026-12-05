# Architecture decision log

## Accepted decisions

### Cross-platform UI layout contracts
Production SwiftUI surfaces keep photography content, safe interaction bounds, ordinary content margins and shadow/animation drawing bounds as separate contracts. Shared Gallery views own horizontal scrolling and selection continuity; page hosts own navigation and context-sensitive toolbar actions. Favorites use one title/summary owner and a sibling favorite action, so a detail action never contains another button. This preserves native toolbar behavior, Dynamic Type, VoiceOver and responsive macOS/iPhone/iPad composition without changing recap, repository or wallpaper semantics.

### Public Apple APIs only
macOS wallpaper operations use public `NSWorkspace` and display APIs. The app does not edit Dock or WallpaperAgent databases and does not promise atomic updates across inactive Spaces.

### Local-first repository
Each device owns a local repository. The repository stores versioned metadata, occurrences, stories, thumbnails and local references. Its actor serializes writes within the owning process. On mobile, `WindowGroup` scenes share `MobileStore.shared`; App Intents route through `MobileIntentService.shared` to that process's `MobileDataStore.shared`. If an App Intent runs in another process, `.process-lease` fails closed before it can write. On macOS, the sole production app target creates one `AppModel` shared by its main `Window` and `MenuBarExtra`, with no helper or extension writer. This is a single-owner guarantee for the normal app process, not a cross-process lock: independently launched macOS app copies are unsupported and uncoordinated. Any future app-owned process writer must reuse the existing owner or add cross-process coordination before opening the same directory.

### Optional folder sync
Users can select a shared folder, including an iCloud Drive folder, through public document-picker and file-coordination APIs. Sync exchanges versioned operations and content-addressed assets. It does not require CloudKit, an app-specific container, App Groups or paid entitlements. Bookmarks stay device-local.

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
- Sideload entitlement persistence and optional widget capabilities.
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
