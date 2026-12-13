# Contributing to Daybreak

Thank you for helping improve Daybreak. Keep changes focused, preserve the local-first product boundaries, and describe what you actually verified.

[简体中文](CONTRIBUTING.zh-CN.md) · [Project overview](README.md) · [Documentation index](docs/README.md)

## Development setup

Use macOS with Xcode and the Swift toolchain required by the project. Install XcodeGen 2.40 or newer if needed, then generate the project from the repository root:

```sh
xcodegen generate -s Apps/MacApp/project.yml -r . -p .
```

Open `Daybreak.xcodeproj` in Xcode. The macOS app uses the `Daybreak` scheme; the iOS/iPadOS app uses `DaybreakMobile`.

## Build and test

Build the macOS app without signing:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Compile the iOS app against the installed device SDK without signing:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \\
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

<a id="widget-signing-and-verification"></a>

## Widget signing and verification

### Optional WidgetKit App Group

The `DaybreakMobile` scheme embeds a small WidgetKit extension. App Group
sharing is disabled by default. Both
`DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER` and `DAYBREAK_WIDGET_ENTITLEMENTS` are
empty, so a normal sideload build does not request that entitlement. The main
app remains usable. The widget displays an unavailable-storage message.

Use an App Group identifier that your signing team can provision. In Xcode, set
both variables on the app and widget targets. You can also pass both variables
once on the `xcodebuild` command line. Do not commit a team identifier,
provisioning profile or local override. Replace the placeholder with your
registered identifier:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \\
  -destination 'generic/platform=iOS' \\
  DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER=group.example.daybreak \\
  DAYBREAK_WIDGET_ENTITLEMENTS=Apps/MobileApp/Widget/DaybreakWidget.entitlements \\
  CODE_SIGNING_ALLOWED=NO build-for-testing
```

The command above only compiles. To install and test the widget, sign both
targets with the matching App Group capability. The host publishes one bounded,
atomic snapshot after widget-relevant repository or presentation-setting
changes and foreground refreshes. It contains local Today, Favorites, monthly
and annual recap, and On This Day data; all images come from the app's local
cache and are downsampled before sharing. WidgetKit controls refresh timing.
On This Day links to the exact stored market-local date shown by the selected
image. Real-device signing, App Group provisioning, widget refresh and
tap-through remain **Not tested**.

For SideStore, select `Keep App Extensions (Register App ID for Each Extension)`
when you re-sign the iOS app. This option keeps each extension and registers its
App ID. It does not prove that SideStore can sign Daybreak's App Group
entitlement or that the widget can read the shared cache. SideStore signing,
App Group access, widget refresh and tap-through on a real device remain
**Not tested**.
### macOS WidgetKit

The `Daybreak` scheme embeds `DaybreakMacWidget`. It exposes Today, Favorites,
Monthly Recap, Annual Recap, and On This Day on the desktop and in Notification
Center, using `.systemSmall`, `.systemMedium`, `.systemLarge`, and
`.systemExtraLarge` (which Apple supports on macOS). The extension reuses the
mobile widget views and decodes cached image data with `NSImage`. Taps use the
same validated `daybreak://` destinations and open the corresponding Mac page;
On This Day preserves the stored market-local date and market.

The Mac host publishes the schema-v6 local snapshot after repository load and
refresh, market or interface-language changes, favorites and folder-sync
updates, and cache invalidation. It copies only bounded cached thumbnails into
the shared container before atomically replacing the snapshot; neither the host
publisher nor the extension fetches network content. WidgetKit controls refresh
timing. The host requests timeline reloads after changes, and the timeline has
a six-hour fallback.

The host remains unsandboxed to preserve existing Mac file access. The
WidgetKit extension is sandboxed. The host entitlement contains only
`com.apple.security.application-groups`; the extension entitlement contains the
same group plus `com.apple.security.app-sandbox = true`. The target settings
point to `Apps/MacApp/DaybreakMacApp.entitlements` and
`Apps/MacApp/DaybreakMacWidget.entitlements`.

The XcodeGen project defaults both Mac targets to `group.dev.daybreak.widget`
for CI. CI builds unsigned, expands the entitlement token, then signs embedded
frameworks, the extension, and the host in that order with ad-hoc signatures.
Those signatures verify the package and entitlement contents. They do not
establish runtime access to the Team ID-prefixed App Group. An unsigned build
can compile the widget but cannot share its runtime container.

#### Local Apple Development signing

Use an Apple Development identity and its private key that already exist in
your login keychain. This procedure does not export or upload the certificate
or private key. First inspect the valid signing identities:

```sh
security find-identity -v -p codesigning
```

The output shows an identity hash and a certificate name. Set
`SIGNING_IDENTITY` to the 40-character hash for the Apple Development identity.
Do not use the ID in parentheses as the Team ID: it can differ from the
certificate's signing Team ID. The commands below determine the Team ID from a
signed temporary executable.

Run these commands from the repository root. Replace the identity placeholder:

```sh
set -euo pipefail

SIGNING_IDENTITY="YOUR_40_CHARACTER_IDENTITY_HASH"
ENTITLEMENTS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/daybreak-entitlements.XXXXXX")"
cp /usr/bin/true "$ENTITLEMENTS_DIR/signing-probe"
codesign --force --sign "$SIGNING_IDENTITY" "$ENTITLEMENTS_DIR/signing-probe"
TEAM_ID="$(codesign -dv "$ENTITLEMENTS_DIR/signing-probe" 2>&1 | awk -F= '$1 == "TeamIdentifier" { print $2; exit }')"
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Could not determine signing Team ID" >&2; exit 1; }
APP_GROUP_ID="${TEAM_ID}.dev.daybreak.widget"
DERIVED_DATA="$(mktemp -d "${TMPDIR:-/tmp}/daybreak-derived.XXXXXX")"

xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  "DAYBREAK_MAC_APP_GROUP_IDENTIFIER=$APP_GROUP_ID" \
  CODE_SIGNING_ALLOWED=NO build

APP="$DERIVED_DATA/Build/Products/Debug/Daybreak.app"
EXT="$APP/Contents/PlugIns/DaybreakWidget.appex"
HOST_ENTITLEMENTS="$ENTITLEMENTS_DIR/host.entitlements"
WIDGET_ENTITLEMENTS="$ENTITLEMENTS_DIR/widget.entitlements"

cp Apps/MacApp/DaybreakMacApp.entitlements "$HOST_ENTITLEMENTS"
cp Apps/MacApp/DaybreakMacWidget.entitlements "$WIDGET_ENTITLEMENTS"
/usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $APP_GROUP_ID" "$HOST_ENTITLEMENTS"
/usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $APP_GROUP_ID" "$WIDGET_ENTITLEMENTS"
plutil -lint "$HOST_ENTITLEMENTS" "$WIDGET_ENTITLEMENTS"

if [[ -d "$APP/Contents/Frameworks" ]]; then
  for framework in "$APP/Contents/Frameworks/"*.framework; do
    [[ -d "$framework" ]] || continue
    codesign --force --deep --sign "$SIGNING_IDENTITY" "$framework"
  done
fi

codesign --force --sign "$SIGNING_IDENTITY" \
  --identifier dev.daybreak.mac.widget \
  --entitlements "$WIDGET_ENTITLEMENTS" "$EXT"
codesign --force --sign "$SIGNING_IDENTITY" \
  --identifier dev.daybreak.mac \
  --entitlements "$HOST_ENTITLEMENTS" "$APP"

codesign --verify --strict --verbose=2 "$EXT"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign --display --verbose=2 "$APP" 2>&1
codesign --display --verbose=2 "$EXT" 2>&1
codesign --display --entitlements :- "$APP"
codesign --display --entitlements :- "$EXT"
```

The project entitlements contain `$(DAYBREAK_MAC_APP_GROUP_IDENTIFIER)`.
`codesign` does not expand Xcode build-setting tokens, so the commands copy
each file and replace the App Group value before signing. The host receives
only the App Group entitlement; the extension receives that group and App
Sandbox. The command signs each embedded framework first, then
`DaybreakWidget.appex`, then `Daybreak.app`. Do not use `--deep` to sign the
top-level app.

A local probe with Apple Development-signed processes and the real
Team-ID-prefixed group confirmed shared-container access on this Mac. This
checks container access only; it does not prove WidgetKit can discover, load,
display, or refresh the real extension. Widget installation, visual
presentation, refresh timing, and tap-through remain **Not tested**.

<a id="resign-downloaded-macos-app"></a>

#### Re-sign a downloaded macOS app for WidgetKit

Use this only for a release that includes `DaybreakWidget.appex` and supports the Team-ID-prefixed group `TEAM_ID.dev.daybreak.widget` through `DaybreakWidgetAppGroupIdentifier` in both Info.plists. Older releases without these pieces are unsupported; stop if the checks below fail.

The procedure re-signs a separate copy and never installs or launches it. Re-signing replaces the distributor's signature; macOS privacy or Keychain authorization may change, and Sparkle updates may overwrite the copy or behave differently. Do not assume permissions or automatic updates will persist. Actual WidgetKit discovery, display, and refresh remain **Not tested**.

First find an Apple Development identity and set its 40-character hash below. Extract the downloaded ZIP or DMG first, then set `INPUT_APP` to its `Daybreak.app` path. The script creates a unique output directory and refuses to overwrite an existing app.

```sh
#!/bin/bash
set -euo pipefail

security find-identity -v -p codesigning
SIGNING_IDENTITY="YOUR_40_CHARACTER_IDENTITY_HASH"
INPUT_APP="/path/to/unpacked/Daybreak.app"

[[ -d "$INPUT_APP" && -f "$INPUT_APP/Contents/Info.plist" ]] || {
  echo "Set INPUT_APP to an extracted Daybreak.app" >&2
  exit 1
}

OUTPUT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/daybreak-resigned.XXXXXX")"
OUTPUT_APP="$OUTPUT_DIR/Daybreak.app"
[[ ! -e "$OUTPUT_APP" ]] || {
  echo "Refusing to overwrite: $OUTPUT_APP" >&2
  exit 1
}
ditto "$INPUT_APP" "$OUTPUT_APP"

PROBE="$OUTPUT_DIR/signing-probe"
cp /usr/bin/true "$PROBE"
codesign --force --sign "$SIGNING_IDENTITY" "$PROBE"
TEAM_ID="$(codesign --display --verbose=2 "$PROBE" 2>&1 | awk -F= '$1 == "TeamIdentifier" { print $2; exit }')"
rm "$PROBE"
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || {
  echo "Could not determine the signing Team ID from the probe" >&2
  exit 1
}
APP_GROUP_ID="${TEAM_ID}.dev.daybreak.widget"

EXT="$OUTPUT_APP/Contents/PlugIns/DaybreakWidget.appex"
HOST_INFO="$OUTPUT_APP/Contents/Info.plist"
EXT_INFO="$EXT/Contents/Info.plist"
[[ -d "$EXT" && -f "$EXT_INFO" ]] || {
  echo "This download does not contain DaybreakWidget.appex" >&2
  exit 1
}
plutil -lint "$HOST_INFO" "$EXT_INFO"

HOST_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$HOST_INFO")
EXT_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXT_INFO")
EXTENSION_POINT=$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$EXT_INFO")
HOST_INFO_GROUP=$(/usr/libexec/PlistBuddy -c 'Print :DaybreakWidgetAppGroupIdentifier' "$HOST_INFO")
EXT_INFO_GROUP=$(/usr/libexec/PlistBuddy -c 'Print :DaybreakWidgetAppGroupIdentifier' "$EXT_INFO")
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$HOST_INFO")
printf 'Downloaded version: %s\n' "$APP_VERSION"

[[ "$HOST_BUNDLE_ID" == "dev.daybreak.mac" &&
   "$EXT_BUNDLE_ID" == "dev.daybreak.mac.widget" &&
   "$EXTENSION_POINT" == "com.apple.widgetkit-extension" &&
   -n "$HOST_INFO_GROUP" &&
   "$HOST_INFO_GROUP" == "$EXT_INFO_GROUP" ]] || {
  echo "Unsupported or inconsistent host/widget bundle metadata; stop without signing" >&2
  exit 1
}

SIGNING_DIR="$OUTPUT_DIR/signing"
mkdir "$SIGNING_DIR"
HOST_ENTITLEMENTS="$SIGNING_DIR/host.entitlements"
EXT_ENTITLEMENTS="$SIGNING_DIR/widget.entitlements"

extract_entitlements() {
  codesign --display --entitlements :- "$1" 2>&1 |
    awk '/<plist([[:space:]>])/{copy=1} copy{print} /<\/plist>/{exit}'
}
extract_entitlements "$OUTPUT_APP" > "$HOST_ENTITLEMENTS"
extract_entitlements "$EXT" > "$EXT_ENTITLEMENTS"
plutil -lint "$HOST_ENTITLEMENTS" "$EXT_ENTITLEMENTS"

HOST_OLD_GROUP=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$HOST_ENTITLEMENTS")
EXT_OLD_GROUP=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$EXT_ENTITLEMENTS")
EXT_SANDBOX=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$EXT_ENTITLEMENTS")
[[ "$HOST_OLD_GROUP" == "$HOST_INFO_GROUP" &&
   "$EXT_OLD_GROUP" == "$EXT_INFO_GROUP" &&
   "$HOST_OLD_GROUP" == "$EXT_OLD_GROUP" &&
   "$EXT_SANDBOX" == "true" ]] || {
  echo "The signed host/widget entitlements do not match their Info.plists" >&2
  exit 1
}

# Change only the configured group; retain every other extracted entitlement.
for plist in "$HOST_INFO" "$EXT_INFO"; do
  /usr/libexec/PlistBuddy -c "Set :DaybreakWidgetAppGroupIdentifier $APP_GROUP_ID" "$plist"
done
/usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $APP_GROUP_ID" "$HOST_ENTITLEMENTS"
/usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $APP_GROUP_ID" "$EXT_ENTITLEMENTS"
plutil -lint "$HOST_INFO" "$EXT_INFO" "$HOST_ENTITLEMENTS" "$EXT_ENTITLEMENTS"
if grep -Fq '$(' "$HOST_ENTITLEMENTS" "$EXT_ENTITLEMENTS"; then
  echo "Unexpanded build-setting token in entitlements; stop" >&2
  exit 1
fi

# Sign embedded frameworks first, without passing host/widget entitlements to them.
FRAMEWORKS="$OUTPUT_APP/Contents/Frameworks"
if [[ -d "$FRAMEWORKS" ]]; then
  while IFS= read -r -d '' framework; do
    codesign --force --deep --sign "$SIGNING_IDENTITY" "$framework"
  done < <(find "$FRAMEWORKS" -mindepth 1 -maxdepth 1 -type d -name '*.framework' -print0)
fi

codesign --force --sign "$SIGNING_IDENTITY" \
  --identifier "$EXT_BUNDLE_ID" --entitlements "$EXT_ENTITLEMENTS" "$EXT"
codesign --force --sign "$SIGNING_IDENTITY" \
  --identifier "$HOST_BUNDLE_ID" --entitlements "$HOST_ENTITLEMENTS" "$OUTPUT_APP"

codesign --verify --strict --verbose=2 "$EXT"
codesign --verify --deep --strict --verbose=2 "$OUTPUT_APP"

signature_team_id() {
  codesign --display --verbose=2 "$1" 2>&1 |
    awk -F= '$1 == "TeamIdentifier" { print $2; exit }'
}
[[ "$(signature_team_id "$OUTPUT_APP")" == "$TEAM_ID" &&
   "$(signature_team_id "$EXT")" == "$TEAM_ID" ]] || {
  echo "The host/widget signatures do not have the probe's Team ID" >&2
  exit 1
}

HOST_SIGNED_ENTITLEMENTS="$(codesign --display --entitlements :- "$OUTPUT_APP" 2>&1 | tr -d '[:space:]')"
EXT_SIGNED_ENTITLEMENTS="$(codesign --display --entitlements :- "$EXT" 2>&1 | tr -d '[:space:]')"
REQUIRED_GROUP="<string>$APP_GROUP_ID</string>"
[[ "$HOST_SIGNED_ENTITLEMENTS" == *"$REQUIRED_GROUP"* &&
   "$EXT_SIGNED_ENTITLEMENTS" == *"$REQUIRED_GROUP"* &&
   "$EXT_SIGNED_ENTITLEMENTS" == *"<key>com.apple.security.app-sandbox</key><true/>"* ]] || {
  echo "The signed host/widget entitlements do not contain the expected group and sandbox" >&2
  exit 1
}

printf 'Re-signed copy: %s\nTeam ID: %s\nApp Group: %s\n' \
  "$OUTPUT_APP" "$TEAM_ID" "$APP_GROUP_ID"
```

Open the printed output path only after the checks succeed. This verifies the copied bundle, signature Team IDs, and embedded entitlements; it does not prove shared-container access or WidgetKit behavior on a running Mac.


Compile only the Mac widget target without signing:

```sh
xcodebuild -project Daybreak.xcodeproj -target DaybreakMacWidget \\
  -configuration Debug -sdk macosx CODE_SIGNING_ALLOWED=NO build
```


For local notification testing, an unsigned build is not equivalent to the
installed app. On one macOS installation, an ad-hoc build with signing identifier
`dev.daybreak.mac` showed notification permission as authorized. The cause of the
earlier failure and actual notification delivery remain unverified.
If you choose to sign a disposable copy for local testing, explicitly use the
bundle identifier and inspect the result; do not re-sign an existing signed app:

```sh
ditto /path/to/unsigned/Daybreak.app /path/to/test/Daybreak.app
codesign --force --deep --sign - --identifier dev.daybreak.mac /path/to/test/Daybreak.app
codesign --verify --deep --strict /path/to/test/Daybreak.app
codesign -dv /path/to/test/Daybreak.app 2>&1
```

Install the test copy in a stable location and launch it from there. Ad-hoc
signatures are not Developer ID signatures. This disposable notification test
does not validate WidgetKit or App Group access. Distribution and system
notification behavior require separate verification.

Run the platform-independent and macOS integration test suites when your change affects them:

```sh
swift test --package-path Packages/DaybreakCore
swift test --package-path Platform/MacIntegration
xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
```

The macOS Xcode test target launches the application and may resume saved
wallpaper automation. Do not run it against an active configuration unless
changing the wallpaper is authorized. The two Swift package suites above do not
launch the hosted application.

The reproducible synthetic sync probe runs without an app host:

```sh
swift test --package-path Packages/DaybreakCore -c release \
  --filter scansSyntheticOperationFolderAtScale
```

The 1-, 3- and 5-year gallery fixtures and median measurements are in
`Apps/SharedTests/GalleryBuilderOptimizationTests.swift`. To run them later,
use a Release test configuration with `ENABLE_TESTABILITY=YES`, set
`DAYBREAK_GALLERY_BENCHMARK=1` in the Xcode test scheme environment, and select
`releaseGalleryBenchmark` in the appropriate existing test target. The macOS
target is app-hosted; use it only when its wallpaper effects are authorized.
The mobile target requires a suitably configured physical device. Timings are
diagnostic, not pass/fail thresholds; compare the same hardware and workload.

To compile the mobile test target without running it:

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build-for-testing
```

A successful compile does not establish device behavior. Do not install iOS simulator runtimes for this project. If a check requires an unavailable device, system configuration, or second display, report it as **Not tested**; do not substitute compilation or synthetic tests for that result.

## Project map

- `Apps/MacApp` and `Apps/MobileApp` contain the native app targets and XcodeGen project specification.
- `Packages/DaybreakCore` contains shared data, providers, repository, calendar, recap, and synchronization logic.
- `Platform/MacIntegration` contains macOS wallpaper and display integration.
- `Assets` and `branding` contain app resources and design assets.
- `docs/DATA_AND_STORY.md` and `docs/DATA_AND_STORY.zh-CN.md` describe data provenance and recap rules.
- `docs/DECISIONS.md` and `docs/CHANGELOG.md` describe architecture decisions and observed history.
- `.github/workflows/ci.yml` builds the macOS app and widget unsigned, then ad-hoc signs their embedded frameworks, extension, and host with separate entitlements before packaging a DMG. This checks the package signature, not runtime App Group access. CI leaves the iOS app unsigned and packages an IPA.

## Implementation boundaries

- Use Apple public APIs only. Do not read or modify private system wallpaper databases or promise immediate updates to inactive Spaces.
- Treat multi-display assignment and Space reconciliation as separate behaviors. Keep system-dependent behavior event-driven and preserve honest limits.
- An unreadable or dynamic original wallpaper must not block an explicit manual set. Automatically replacing an unknown wallpaper requires independent authorization.
- iOS and iPadOS wallpaper changes go through App Intents and Shortcuts; the app must not claim to set the system wallpaper directly.
- Keep synchronization optional and local-first. Each device keeps its own repository and bookmark; a user-selected folder may carry versioned records and assets. Do not require a backend, CloudKit, an app-specific iCloud container, or a paid capability.
- Do not add product backup or restore for system wallpapers, or make it a precondition for use or testing. Cache/index repair and migration within Daybreak remain product responsibilities.
- Use synthetic or properly licensed fixtures. Never commit real Bing images, story text, credentials, signing identities, provisioning profiles, or user data. Do not invent missing source content or recap statistics.

## Localization

Keep interface strings in the existing String Catalogs and update the supported zh-Hans, en, and ja translations when behavior changes. Preserve plural rules and format dates and numbers for the selected locale. Use the existing localization helpers for app-selected language.

Bing titles, descriptions, and credits are source content, not interface strings. Preserve their original language and provenance; any future translation must be labeled as a translation rather than replacing the source text.

## Pull requests

Keep each change narrow and explain the user-visible behavior or maintenance need. Include relevant tests or build commands and their actual results. State the SDK and device used when applicable, and list checks that remain unverified.

For interface changes, include screenshots only when they reflect the actual app and do not contain private user data. Never claim that a system or device scenario passed based on a build, test double, or screenshot from another version.

CI uploads build artifacts for pushes and pull requests. Release runs are started by a version tag or manually. CI signs the macOS frameworks, WidgetKit extension, and host app with ad-hoc signatures for package verification; these signatures do not establish runtime App Group access and are not Developer ID signatures. The iOS IPA remains unsigned for user signing. Do not commit signing credentials or alter signing settings for convenience.

macOS stable releases use Sparkle 2.10.1 and a signed GitHub Release appcast; the GitHub DMG remains a manual fallback. Stable release publication fails if update signing is not configured. Release tag, bundle version, build number and update assets must agree; the workflow validates these before publication. Prereleases do not update the stable appcast. Production download, Gatekeeper, install, relaunch and permission preservation remain **Not tested** until exercised with a real signed feed and release.

To configure update signing, use the official Sparkle 2.10.1 tools in a dedicated release keychain. Run `generate_keys` to create or display the release public key, then `generate_keys -x <secure-private-key-file>` to export the matching private key outside the repository. Set the GitHub Actions repository variable `SPARKLE_EDDSA_PUBLIC_KEY` to the public key, and set the repository secret `SPARKLE_EDDSA_PRIVATE_KEY_BASE64` to the base64 encoding of the entire exported private-key file. Do not regenerate or overwrite an established release key. For example, with the GitHub CLI authenticated to the repository, pipe the encoded file to `gh secret set SPARKLE_EDDSA_PRIVATE_KEY_BASE64 --repo mentalfl0w/Daybreak` without printing it; configure the public variable separately. Keep the export and offline backup private.

Keep an offline backup of the Sparkle EdDSA private key in a secure location controlled by the release maintainers. With signed feeds and pre-extraction verification, losing this key can prevent existing ad-hoc-signed installations from accepting future updates. Sparkle documents Developer ID-signed disk images as a fallback for key rotation; Daybreak's current ad-hoc distribution does not provide that fallback. Never commit the private key, print it in logs, or include it in build artifacts.

See [AGENTS.md](AGENTS.md) for repository-wide implementation constraints and the [documentation index](docs/README.md) for maintained references.
