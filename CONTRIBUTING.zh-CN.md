# 参与 Daybreak 开发

感谢你帮助改进 Daybreak。请控制改动范围，遵守本地优先的产品边界，并如实说明实际验证过的内容。

[English](CONTRIBUTING.md) · [项目概览](README.zh-CN.md) · [文档索引](docs/README.zh-CN.md)

## 开发环境

使用安装了项目所需 Xcode 和 Swift 工具链的 macOS 环境。如本机尚未安装 XcodeGen，请安装 2.40 或更高版本，然后在仓库根目录生成工程：

```sh
xcodegen generate -s Apps/MacApp/project.yml -r . -p .
```

在 Xcode 中打开 `Daybreak.xcodeproj`。macOS 应用使用 `Daybreak` scheme；iOS/iPadOS 应用使用 `DaybreakMobile` scheme。

## 构建与测试

不签名构建 macOS 应用：

```sh
xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

使用已安装的 iOS 设备 SDK 编译应用（不签名）：

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \\
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

<a id="widget-signing-and-verification"></a>

## 小组件签名与验证

### 可选 WidgetKit App Group

`DaybreakMobile` scheme 会嵌入 WidgetKit extension。App Group 默认关闭，
`DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER` 和 `DAYBREAK_WIDGET_ENTITLEMENTS` 均为空。
标准侧载构建不会申请该权限，主应用仍可正常运行。小组件会提示共享存储不可用。

启用小组件时，请使用签名团队能够配置的 App Group 标识。在 Xcode 中，主应用和 Widget extension 两个 target 都要设置这两个构建项。你也可以通过 `xcodebuild` 命令行一次传入两项。不要提交团队标识、描述文件或本机覆盖值。
下面的示例只编译代码。请将示例标识换成你已注册的 App Group：

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \\
  -destination 'generic/platform=iOS' \\
  DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER=group.example.daybreak \\
  DAYBREAK_WIDGET_ENTITLEMENTS=Apps/MobileApp/Widget/DaybreakWidget.entitlements \\
  CODE_SIGNING_ALLOWED=NO build-for-testing
```

安装和验证小组件时，两个 target 必须使用同一 App Group 权限。主应用会在小组件相关的本地仓库数据或界面语言变化、以及返回前台刷新后，发布一个有界原子快照。快照包括“今日”“收藏”、月度/年度回顾和“历史上的今天”；图片只取自应用本地缓存，并在共享前缩小尺寸。

WidgetKit 决定实际刷新时间。“历史上的今天”点击图片后会跳转到该图片准确的来源地区和日期。若侧载签名方式无法配置 App Group，请将两个构建项留空。真机签名、App Group 配置、小组件刷新和点击跳转仍为 **Not tested**。

使用 SideStore 重签 iOS 应用时，选择 `Keep App Extensions (Register App ID for Each Extension)`。该选项会保留 extension，并为每个 extension 注册 App ID；它不代表 SideStore 一定能签入 Daybreak 的 App Group entitlement，也不能证明小组件能读取共享缓存。SideStore 真机签名、App Group 访问、小组件刷新和点击跳转仍为 **Not tested**。
### macOS WidgetKit

`Daybreak` scheme 会嵌入 `DaybreakMacWidget`。它在桌面和通知中心提供“今日”“收藏”“本月回顾”“年度回顾”和“历史上的今天”，支持 `.systemSmall`、`.systemMedium`、`.systemLarge` 和 `.systemExtraLarge`；Apple 文档说明 macOS 支持 extra-large。extension 复用移动端小组件视图，并用 `NSImage` 解码缓存图片。点击后会通过同一套校验过的 `daybreak://` 路由打开 Mac 对应页面；“历史上的今天”保留已存的来源地区和日期。

Mac 主应用会在仓库加载或刷新、地区或界面语言变化、收藏或文件夹同步更新、以及缓存清理后发布 schema v6 快照。它先将有界的本地缩略图写入共享容器，再原子替换快照；主应用和 extension 都不联网抓图。WidgetKit 控制实际刷新时间；数据变化后主应用会请求刷新 timeline，timeline 另有 6 小时后的回退刷新。

Mac 主应用继续保持非沙盒；WidgetKit extension 使用 App Sandbox。主应用 entitlement 只包含 `com.apple.security.application-groups`，extension entitlement 同时包含该 App Group 和 `com.apple.security.app-sandbox = true`。两个 target 的 `CODE_SIGN_ENTITLEMENTS` 分别指向 `Apps/MacApp/DaybreakMacApp.entitlements` 和 `Apps/MacApp/DaybreakMacWidget.entitlements`。

XcodeGen 默认将两个 Mac target 的 App Group 设为 `group.dev.daybreak.widget`，供 CI 使用。CI 先无签名构建，再展开 entitlement 变量，并按“内嵌 framework → extension → 主应用”的顺序进行 ad-hoc 签名。这只验证打包签名与 entitlement 内容，不能证明运行时能访问带真实 Team ID 前缀的 App Group。无签名构建可以编译小组件，但不能访问共享容器。

#### Apple Development 本机签名

本流程使用登录钥匙串中已有的 Apple Development identity 和对应私钥，不导出或上传证书、私钥。先查看本机可用的签名身份：

```sh
security find-identity -v -p codesigning
```

输出会列出 identity hash 和证书名称。`SIGNING_IDENTITY` 填写 Apple Development identity 的 40 位 hash。证书名称括号中的编号可能与实际签名 Team ID 不同，不要直接将它当作 Team ID；以下命令会从签名后的临时可执行文件读取实际 Team ID。

在仓库根目录运行以下命令，并替换签名 identity 的占位值：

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

entitlement 文件中的 `$(DAYBREAK_MAC_APP_GROUP_IDENTIFIER)` 是 Xcode 构建变量，`codesign` 不会展开它。命令会先复制文件，再替换 App Group 值。主应用只签入 App Group entitlement；extension 签入同一 App Group 和 App Sandbox。签名顺序是内嵌 framework、`DaybreakWidget.appex`、`Daybreak.app`。不要对最外层应用使用 `--deep` 签名。

本机探针使用 Apple Development 签名和真实 Team ID 前缀组标识，验证过宿主进程与沙盒进程可以访问同一个共享容器。这只证明容器访问，不代表 WidgetKit 已发现、加载、显示或刷新实际 extension。实际安装、界面呈现、刷新时间和点击跳转仍为 **Not tested**。

<a id="resign-downloaded-macos-app"></a>

#### 重签下载版 macOS App 以启用 WidgetKit

本流程仅适用于同时包含 `DaybreakWidget.appex`，且支持通过主应用与 extension 两侧 Info.plist 的 `DaybreakWidgetAppGroupIdentifier` 使用 Team ID 前缀组标识 `TEAM_ID.dev.daybreak.widget` 的版本。缺少上述组件或字段的旧版本不适用；若检查失败，请停止。

脚本只重签独立副本，不会安装或启动应用。重签会替换发行方签名，可能改变 macOS 隐私或钥匙串授权；Sparkle 更新也可能覆盖该副本或产生不同结果。不要假定系统授权和自动更新会保留。WidgetKit 实际发现、显示和刷新仍为 **Not tested**。

先找到 Apple Development identity，并将其 40 位 hash 填入下方变量。先解压下载的 ZIP 或 DMG，再将 `INPUT_APP` 指向其中的 `Daybreak.app`。脚本会创建唯一输出目录；若目标 App 已存在则拒绝覆盖。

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

全部检查通过后，脚本会打印重签副本的位置。本流程只验证副本结构、签名 Team ID 和已签入的 entitlement；不能证明共享容器访问或真实 Mac 上的 WidgetKit 行为。

只编译 Mac 小组件 target、不签名：

```sh
xcodebuild -project Daybreak.xcodeproj -target DaybreakMacWidget \\
  -configuration Debug -sdk macosx CODE_SIGNING_ALLOWED=NO build
```


测试 macOS 通知时，未签名构建不能等同于已安装的应用。在一次实际测试中，
签名标识为 `dev.daybreak.mac` 的 ad-hoc 构建显示通知已授权。此前失败的原因
和通知是否实际送达仍未确认。如果选择对一次性测试副本签名，请明确使用 bundle identifier
并检查结果；不要重新签名已有的签名应用：

```sh
ditto /path/to/unsigned/Daybreak.app /path/to/test/Daybreak.app
codesign --force --deep --sign - --identifier dev.daybreak.mac /path/to/test/Daybreak.app
codesign --verify --deep --strict /path/to/test/Daybreak.app
codesign -dv /path/to/test/Daybreak.app 2>&1
```

将测试副本安装在固定位置并从该位置启动。Ad-hoc 签名不是 Developer ID 签名；这次一次性通知测试不验证 WidgetKit 或 App Group 访问。分发和系统通知行为仍需单独验证。

修改影响共享核心或 macOS 集成时，运行相应自动化测试：

```sh
swift test --package-path Packages/DaybreakCore
swift test --package-path Platform/MacIntegration
xcodebuild -project Daybreak.xcodeproj -scheme Daybreak \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
```

macOS 的 Xcode 测试 target 会启动应用，可能恢复已保存的壁纸自动化。未经授权更改
壁纸时，不要针对当前配置运行该测试。上述两个 Swift package 测试不会启动应用宿主。

以下合成同步规模测试不启动应用：

```sh
swift test --package-path Packages/DaybreakCore -c release \
  --filter scansSyntheticOperationFolderAtScale
```

1、3、5 年的图库合成数据和中位数基准位于
`Apps/SharedTests/GalleryBuilderOptimizationTests.swift`。后续运行时，使用 Release
测试配置及 `ENABLE_TESTABILITY=YES`，在 Xcode 测试 scheme 的环境变量中设置
`DAYBREAK_GALLERY_BENCHMARK=1`，并在对应现有测试 target 中选择
`releaseGalleryBenchmark`。macOS 测试会启动应用，只有在允许其影响壁纸时才能运行；
移动端需要配置好的真实设备。耗时仅用于诊断，不设跨机器通过阈值；比较时应使用相同
硬件和数据。

如需只编译移动端测试 target 而不运行：

```sh
xcodebuild -project Daybreak.xcodeproj -scheme DaybreakMobile \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build-for-testing
```

编译成功不能证明设备行为正常。不要为本项目安装 iOS 模拟器 runtime。若某项检查需要当前不可用的设备、系统配置或第二台显示器，应如实记录为 **Not tested**；不能用编译或合成测试替代实测结果。

## 项目结构

- `Apps/MacApp` 和 `Apps/MobileApp` 包含原生应用 target 和 XcodeGen 工程规格。
- `Packages/DaybreakCore` 包含共享数据、Provider、仓库、日历、回顾和同步逻辑。
- `Platform/MacIntegration` 包含 macOS 壁纸与显示器集成。
- `Assets` 和 `branding` 包含应用资源与设计素材。
- `docs/DATA_AND_STORY.md` 和 `docs/DATA_AND_STORY.zh-CN.md` 说明数据来源与回顾规则；`docs/DECISIONS.md` 和 `docs/CHANGELOG.md` 说明架构决策与已观察历史。
- `.github/workflows/ci.yml` 会无签名构建 macOS 应用和小组件，再展开 entitlement 变量，并按内嵌 framework、extension、主应用的顺序进行 ad-hoc 签名后打包 DMG。这只验证产物签名，不能证明运行时 App Group 可用；iOS 应用保持未签名并打包为 IPA。

## 实现边界

- 只能使用 Apple 公开 API。不得读取或修改系统私有壁纸数据库，也不得承诺未激活的 Space 会立即更新。
- 多显示器分配与 Space 协调是两种不同的行为。系统行为应由事件触发，并如实说明限制。
- 原壁纸不可读取或为动态壁纸，不得阻止用户明确手动设置新壁纸。自动覆盖未知壁纸需要单独授权。
- iOS 和 iPadOS 通过 App Intents 与快捷指令设置壁纸；应用不得声称能直接设置系统壁纸。
- 同步必须保持可选和本地优先。每台设备保留自己的仓库与授权书签；用户选择的文件夹可承载版本化记录和资源。不得要求后端、CloudKit、应用专属 iCloud 容器或付费能力。
- 不得为系统壁纸新增产品级备份或恢复，也不得把它作为使用或测试的前提。Daybreak 自身缓存/索引的修复和迁移仍属于产品职责。
- 使用合成数据或已获许可的夹具。不得提交真实 Bing 图片、故事正文、凭据、签名身份、描述文件或用户数据。不得编造缺失的来源内容或回顾统计。

## 本地化

界面字符串应放在现有 String Catalog 中；行为变化时同步更新 zh-Hans、en 和 ja 翻译。保留复数规则，并按所选语言格式化日期和数字。应用内显式语言选择应使用现有本地化辅助代码。

Bing 标题、介绍和版权信息属于来源内容，不是界面文案。保留原始语言和来源记录；未来如提供翻译，必须标记为译文，不得覆盖原文。

## Pull request

每个改动应聚焦，并说明用户可见的行为变化或维护需求。列出相关测试或构建命令及其实际结果；适用时说明 SDK 和设备，并明确哪些检查仍未验证。

界面变更可附上真实应用截图，但不得包含用户隐私。不能仅凭构建、测试替身或其他版本的截图声称系统或设备场景已经通过。

CI 会为推送和拉取请求上传构建产物。发布由版本标签或手动流程触发。CI 会对 macOS 内嵌 framework、WidgetKit extension 和主应用分别进行 ad-hoc 签名并验签，供产物打包使用；这不能证明运行时 App Group 可用，也不是 Developer ID 签名。iOS IPA 保持未签名，供用户自行签名。不得提交签名凭据，也不得为了方便而更改签名设置。

macOS 正式版本使用 Sparkle 2.10.1 和 GitHub Release 中的签名 appcast，GitHub DMG 仍可手动下载。未配置更新签名时，正式版本发布会失败。发布标签、应用版本、构建号和更新资源必须一致，工作流会在发布前校验；预发布版本不更新正式 appcast。真实签名 feed、Gatekeeper、安装、重启和权限保留仍为 **Not tested**。

配置更新签名时，在专用发布钥匙串中使用官方 Sparkle 2.10.1 工具。运行 `generate_keys` 创建或查看发布公钥，再运行 `generate_keys -x <安全的私钥文件路径>`，将对应私钥导出到仓库之外。将公钥填写到 GitHub Actions 仓库变量 `SPARKLE_EDDSA_PUBLIC_KEY`，将整个私钥导出文件的 base64 编码填写到仓库 Secret `SPARKLE_EDDSA_PRIVATE_KEY_BASE64`。已有正式发布密钥时不要重新生成或覆盖。若已为仓库配置 GitHub CLI，可将编码后的文件通过管道传给 `gh secret set SPARKLE_EDDSA_PRIVATE_KEY_BASE64 --repo mentalfl0w/Daybreak`，不要在终端打印私钥；公钥变量单独设置。妥善保管导出文件和离线备份。

发布维护者应在安全位置保留 Sparkle EdDSA 私钥的离线备份。启用签名 feed 和解压前验证后，丢失私钥可能使已安装的 ad-hoc 签名版本无法接受后续更新。Sparkle 文档提供 Developer ID 签名磁盘映像作为密钥轮换的后备路径，但 Daybreak 当前的 ad-hoc 分发不具备该条件。不得将私钥提交到仓库、输出到日志或包含在构建产物中。

仓库级实现限制见 [AGENTS.md](AGENTS.md)；维护中的参考文档见[文档索引](docs/README.zh-CN.md)。
