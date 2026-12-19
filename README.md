# Daybreak

<p align="center">
  <img src="branding/Daybreak-AppIcon-Rounded.png" alt="Daybreak app icon" width="180">
</p>

<p align="center">A modern Bing daily wallpaper client for Mac, iPhone and iPad.</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="docs/README.md">Documentation</a> ·
  <a href="CONTRIBUTING.md">Contributing</a> ·
  <a href="CONTRIBUTING.md#resign-downloaded-macos-app">Re-sign downloaded Mac app for WidgetKit</a>
</p>

## See Daybreak

The screenshots below show Daybreak 1.x. Controls and layouts have changed in 2.0.

Daybreak is a modern Bing client for Apple platforms. Browse the daily image and its source-provided introduction, revisit previous days, save favorites, and move images into the system wallpaper workflow.

### Mac

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-mac-today.png" alt="Daybreak for Mac: Today" width="100%"><br><sub>Today</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-mac-timeline.png" alt="Daybreak for Mac: Timeline" width="100%"><br><sub>Timeline</sub></td>
  </tr>
</table>

<details>
  <summary>Mac recaps and favorites</summary>
  <table>
    <tr>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-mac-timeline-recap-%20monthly.png" alt="Daybreak for Mac: Monthly recap" width="100%"><br><sub>Monthly recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-mac-timeline-recap-annually.png" alt="Daybreak for Mac: Annual recap" width="100%"><br><sub>Annual recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-mac-timeline-%20favorite.png" alt="Daybreak for Mac: Favorites" width="100%"><br><sub>Favorites</sub></td>
    </tr>
  </table>
</details>

### iPad

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-ipad-today.png" alt="Daybreak for iPad: Today" width="100%"><br><sub>Today</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-ipad-timeline.png" alt="Daybreak for iPad: Timeline" width="100%"><br><sub>Timeline</sub></td>
  </tr>
</table>

<details>
  <summary>iPad recaps and favorites</summary>
  <table>
    <tr>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-ipad-timeline-recap-%20monthly.png" alt="Daybreak for iPad: Monthly recap" width="100%"><br><sub>Monthly recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-ipad-timeline-recap-annually.png" alt="Daybreak for iPad: Annual recap" width="100%"><br><sub>Annual recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-ipad-timeline-%20favorite.png" alt="Daybreak for iPad: Favorites" width="100%"><br><sub>Favorites</sub></td>
    </tr>
  </table>
</details>

### iPhone Duo

#### Outer display

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-iphone-outer-today.png" alt="iPhone Duo outer display: Today" width="68%"><br><sub>Today</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-iphone-outer-timeline.png" alt="iPhone Duo outer display: Timeline" width="68%"><br><sub>Timeline</sub></td>
  </tr>
</table>

#### Inner display

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-iphone-inner-today.png" alt="iPhone Duo inner display: Today" width="100%"><br><sub>Today</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/daybreak-iphone-inner-timeline.png" alt="iPhone Duo inner display: Timeline" width="100%"><br><sub>Timeline</sub></td>
  </tr>
</table>

<details>
  <summary>iPhone Duo recaps and favorites</summary>
  <table>
    <tr>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-iphone-timeline-recap-%20monthly.png" alt="iPhone Duo: Monthly recap" width="100%"><br><sub>Monthly recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-iphone-timeline-recap-annually.png" alt="iPhone Duo: Annual recap" width="100%"><br><sub>Annual recap</sub></td>
      <td width="33%" align="center"><img src="docs/screenshots/daybreak-iphone-timeline-%20favorite.png" alt="iPhone Duo: Favorites" width="100%"><br><sub>Favorites</sub></td>
    </tr>
  </table>
</details>

### Widget layouts

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/daybreak-widget.png" alt="Daybreak widget layouts" width="100%"><br><sub>Layout image only; see the signing requirements below.</sub></td>
  </tr>
</table>

## Features

- **View the full photo** — tap a photo in Today or a dated detail to see the entire frame, even with only a cached thumbnail. Zooming does not change the crop you save or share.
- **Explore your archive** — revisit the same date in earlier years, search a year’s favorites or filter the gallery to originals on this device. Viewing another market does not change your daily source.
- **Continue on another device** — copy a Daybreak link from a dated photo and open it in Timeline on the other device. The link identifies a local record; it does not transfer the photo. Native Handoff requires compatible signing with the same Apple developer team.
- **Choose displays independently** — keep a photo on one Mac display and resume daily updates on another. The menu bar reports each display’s status.

- **Daily wallpapers and stories** — enjoy Bing's daily image, read its story and explore photo credits and sources.
- **Calendar and recaps** — revisit saved wallpapers and stories by date, collect favorites and look back on your discoveries.
- **Automatic wallpaper on macOS** — set wallpapers across multiple displays and, when automatic management is enabled, reconcile the wallpaper as you switch Spaces.
- **Shortcuts on iPhone and iPad** — run a shortcut to set a wallpaper manually, or create a Shortcuts automation to update it on your schedule.
- **Optional widgets** — iPhone and iPad Home Screen widgets and macOS desktop/Notification Center widgets show cached wallpapers, local monthly and annual recaps, and same-date records from earlier years. They work offline, preserve source-local dates, and open the matching Daybreak view when tapped.
- **Sync across devices** — choose an iCloud Drive folder to share favorites, pinned dates and archived content between Mac, iPhone and iPad.
- **Offline browsing** — enjoy cached images and stories even without a connection.

## Local-first by design

Daybreak has no account system, backend, telemetry or bundled Bing archive. Bing services are unofficial integration points, so dates, images and editorial details may be missing or change at the source. Cached content remains available offline, while recaps describe only what the device actually observed.

Bing images and text remain the property of their respective rights holders. The MIT license covers the project code only. Daybreak is independent and is not affiliated with Microsoft or Bing.

## Platform boundaries

- iOS and iPadOS do not directly change system wallpaper from the app. Shortcuts performs that system action and may require user confirmation, preview or automation configuration.
- macOS updates accessible displays and reconciles wallpaper after public display and Space events. Inactive Spaces are not guaranteed to update immediately.
- Folder sync is opt-in. Real-device propagation, free-account re-signing persistence, complete multi-display reconciliation and full Duo behavior remain device checks rather than claims made by the source build.
- Widgets require the same App Group entitlement on the app and its extension. iOS and iPadOS sharing is off by default; SideStore users must select `Keep App Extensions (Register App ID for Each Extension)`, but this option does not guarantee App Group access. macOS shared-container access requires an Apple Development signature and the real Team ID-prefixed identifier `TEAM_ID.dev.daybreak.widget`; the CI ad-hoc package does not establish runtime access. Real-device iOS widget signing, shared-cache access, and WidgetKit behavior remain **Not tested**. See [widget signing and verification](CONTRIBUTING.md#widget-signing-and-verification).

## Build from source

The Xcode project is generated from `Apps/MacApp/project.yml` with XcodeGen 2.40 or newer:

```sh
xcodegen generate -s Apps/MacApp/project.yml -r . -p .
open Daybreak.xcodeproj
```

Build macOS without signing:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Compile the iOS target against the installed device SDK without signing:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

An unsigned iOS build requires user signing before installation. Test commands and release constraints are documented in [CONTRIBUTING.md](CONTRIBUTING.md) and the [documentation index](docs/README.md).

## License

The project code is available under the [MIT License](LICENSE).
