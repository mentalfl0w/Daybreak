# 架构决策记录

## 已接受的决策

### Mac 窗口与命令

设置和关于使用独立窗口，不替换正在浏览的内容。设置分类和菜单栏可见性仅在本机保存。打开设置不会隐式切换到今日。开启自动覆盖时在设置中确认；手动更换壁纸和开启每日更新仍由主窗口预检并确认。照片命令只使用当前窗口提供的操作，避免误操作另一张图。

### 同步日志与切页

只有抓取时间变化时不再发布新的介绍、元数据或壁纸操作。实际发布和冲突裁决仍使用原始时间。每批本机增量一次提交；扫描共享目录时核验已发布的记录，只补写缺失或损坏的文件。无法确认修复结果时暂停合并。

本地索引 v3 在操作或已接收 ID 累计满 128 条后，于下次写入时升级为 v4。完整分块无损保存，保留所有序号、撤销记录和发布进度；读取时校验长度和校验和，损坏时沿用索引备份恢复。较早版本不能直接打开 v4。共享文件夹协议不变，其他设备不需要同时升级。

Mac 首次打开「时光」后保留页面结构。离开时暂停图片任务，保留已显示的图库缩略图一秒，方便快速切回；返回时重新检查本地文件。「今日」信息面板收起时复用已有照片，展开时离开则释放阅读视图和历史图片。隐藏的页面不提供照片菜单命令。缓存预算只限制可复用的解码结果，不包括正在显示的图像，也不改变壁纸文件。

Mac 将「时光」的视图切换和本地操作放在页内，避免每次切页都让窗口工具栏重新排列这些控件。主导航和原生搜索仍使用窗口工具栏。窄窗口放不下所有控件时，筛选项换到下一行。

### 本地读取与每日刷新

仓库可以复用同一版本的排序结果，但每次读取仍须核实相关图片文件是否存在。清理前重新检查当前桌面和正在写入的图片，不能用页面缓存代替。每日图片记录和介绍先尝试一起保存；一方发生冲突时，另一方仍可单独保存。显示当天照片不必等待往日缩略图。无需迁移索引或同步协议。

### 2.0：本机照片定位与逐屏确认

有日期的目标同时携带记录键和图片 ID，由接收窗口在本机快照中解析。只有缺少图片 ID 的旧链接可以直接选择最新修订。无日期收藏不补造记录。小组件背景定位统计区间，照片定位具体修订。分享链接和 `dev.daybreak.view-photo` 活动不传文件、书签、正文或搜索历史。[系统接力](https://developer.apple.com/documentation/foundation/implementing-handoff-in-your-app)要求两端属于同一开发团队；手动链接不依赖签名方式或文件夹同步。

搜索先按来源记录筛选，再按图片分组。年度封面只从观察范围内选图，不纳入范围外可搜索的回填记录。本机图片是否可读影响封面，不影响记录天数。无需迁移索引、文件夹协议、小组件快照或快捷指令引用。

自动换图确认只覆盖当时的照片和已连接显示器，不授予覆盖未知壁纸的权限。恢复单屏不能解除其他屏幕的保护。启动时只读取通知状态，不申请权限。系统接受快捷指令 URL 不代表运行完成。在外部模板可靠支持构图参数或可校验的回调之前，沿用原有 Apply 输入。

### 时光的照片与统计

日历和图库按来源日期组织照片，不使用下载日期。月历摘要显示有收藏的天数，不当作去重后的照片数。回顾始终显示覆盖率或无法计算的原因，统计细节按需展开。照片轨道可以延伸到系统栏下方，图注和操作控件留在安全区域内。

### 窗口状态与本机记录

宽窗口设置页由 UIKit 分栏管理侧栏和导航栏，设置表单继续使用 SwiftUI。系统标签栏保留在分栏外层，不把导航控件镜像到状态栏区域。

iPhone、Duo 和 iPad 共用系统标签栏，不再根据设备类型切换导航容器。这样可以避免窗口变化时重建页面，也不需要手动估算底栏高度。设置列表和分栏详情共用本窗口选中的分类。全屏查看器关闭后才打开裁切预览，期间保留当前文件的使用保护；仅查看缩略图时标明导出分辨率受限。

移动端的预览和快捷指令交接属于各自的窗口，切换布局时保持不变。只有用户在预览中明确选择设置壁纸，关闭预览后才启动交接。预览构图只用于文件导出。Mac 存储页和回顾页分别读取同一本地仓库，查看存储不计算回顾。清理时仍需检查当前桌面和写入中的图片保护。

“今日”按照片来源日期跨地区筛选往年同月同日的记录，再按图片去重。单地区的历史回顾保留每条匹配记录，按原口径计算覆盖率。

### ADR-001：Swift 6 与 SwiftUI

- 使用 Swift 6、SwiftUI 和共享的 `DaybreakCore` Swift Package，分别构建 macOS 与移动端目标。
- 理由：使用原生渲染能力，减少维护面。

### ADR-002：日历与缓存介绍属于核心体验

- 日历和缓存的每日介绍属于 P0 功能，不只作为小组件能力提供。
- 理由：它们支撑历史浏览和离线使用。

### ADR-003：回顾只统计本机观察记录

- 回顾只使用本机实际归档的记录，并明确展示观察范围。
- 理由：保持离线可用和统计诚实。

### ADR-004：GitHub 开源与用户自行签名

- 项目在 GitHub 开源，不上架 App Store；iOS 和 iPadOS 仍由用户自行签名后侧载。
- CI 发布的 macOS DMG 中应用采用 ad-hoc 签名，签名标识与 `CFBundleIdentifier` 一致；这不是 Developer ID 签名。

### macOS 版本检查与更新

- 使用 Sparkle 2.10.1 从 GitHub Release 的稳定 HTTPS feed 检查 macOS 更新。要求 EdDSA 签名 feed，并在解压前验证更新包；自动检查与安装由用户选择，保留手动下载 GitHub DMG 的途径。未配置公钥的构建无法执行经过身份验证的 Sparkle 更新。Ad-hoc 签名不是 Developer ID 签名。
- 隔离的 ad-hoc 签名宿主使用 Sparkle 2.10.1 时，EdDSA 签名更新包验证通过、篡改后被拒绝。通过 Launch Services 启动的试验使用官方即时安装回调后，临时应用从构建号 1 更新到 2 并重新启动；未使用该回调时只观察到替换，未观察到重启。试验使用 localhost HTTP feed 和用户可写目录中未带隔离标记的应用，不能证明真实 DMG、Gatekeeper、通知身份、用户授权和数据保留均可靠；这些场景和可信发布流程仍需单独验证。

### ADR-005：壁纸与 Space 只使用公开 API

- 不使用私有 API 修改 Space 或壁纸。通过公开事件驱动状态收敛，不承诺所有 Space 原子同步。
- iOS 快捷指令可在系统“设置墙纸照片”之后调用“发送 Daybreak 壁纸通知”，并把 Daybreak 获取图片动作返回的同一张 `IntentFile` 传入；通知根据图片中编码的壁纸身份恢复来源资料，并附加由该图生成的缩略图。用户须在应用的快捷指令指南中授权通知。通知提交不代表系统壁纸动作成功。iCloud 分享快捷指令由外部托管，仓库没有源模板，应用不能静默更新；若分享内容缺少通知动作，用户须按指南手动添加。

### ADR-006：图片元数据和每日介绍分离

- Bing 图片元数据和来源介绍由独立 Provider 获取，并分别保存来源信息。
- 缺失内容保持缺失，不使用虚构文本兜底。

### ADR-007：代码许可证与 Bing 内容权利分离

- MIT 许可证只适用于项目新编写的源代码，Bing 图片和文字的权利仍归各自权利人所有。

### ADR-008：阶段 A 有条件接受

- 阶段 A 有条件接受。设备和系统集成检查延后到相应阶段，仍标记为 `Not tested`，不阻塞阶段 D。
- 多显示器和多 Space 是两个独立的 P0 能力。Space 协调使用公开事件和当前可访问的 Space，不能保证未激活的 Space 立即更新。

### ADR-009：不安装额外模拟器运行时

- 不下载或安装 iOS 模拟器运行时。编译检查使用已安装 SDK，行为验收使用已授权的真机。

## 延后验证

- ADR-PENDING-001：`/hp/api/model` 在 `zh-CN`、`en-US` 和 `ja-JP` 下的长期稳定性、字段约束，以及与 `HPImageArchive` 的准确关联键。
- ADR-PENDING-002：App Intent → 快捷指令 → 设置壁纸的完整链路，以及 Duo 的最终裁切效果。
- ADR-PENDING-003：Space 切换事件、目标壁纸持久性，以及多显示器与 Mission Control 下的完整协调。
- ADR-PENDING-004：适合侧载的签名权限和可选小组件能力。
- ADR-PENDING-005：持久化实现及迁移语义，包括 SwiftData、SQLite 或文件仓库的后续取舍。

新增决策记录时，应包含日期、状态、决策、替代方案、证据、风险、后果和测试。

## ADR-010：单写入者文件仓库

- 日期：2026-11-23；2026-12-03 更新。状态：当前应用已接受，仍不定义通用多进程存储方案。
- 决策：本地版本化索引和独立图片资源由进程内 actor 串行化。macOS 只有 Daybreak 应用目标；正常启动时，`DaybreakMacApp` 的一个 `AppModel` 同时提供给主 `Window` 与 `MenuBarExtra`，没有 helper 或 extension 写入者。iOS/iPadOS 的 `WindowGroup` 窗口共享 `MobileStore.shared`；App Intents 通过 `MobileIntentService.shared` 访问其进程内 `MobileDataStore.shared`，若运行在另一进程，则 `.process-lease` 会在写入前失败关闭。
- 替代方案：SwiftData 或 SQLite 加文件。两者尚未完成基准测试和迁移测试，因此不排除未来用于多进程场景。
- 证据：`Apps/MacApp/DaybreakMacApp.swift`、`Apps/MacApp/project.yml`、`Apps/MacApp/Core/AppModel.swift`、`Apps/MobileApp/App/DaybreakMobileApp.swift`、`Apps/MobileApp/Model/MobileDataStore.swift`、`Apps/MobileApp/Model/MobileIntentService.swift`、`Apps/MobileApp/Model/MobileRepositoryLease.swift`。
- 风险：actor 隔离不能协调独立进程。macOS 当前没有 helper、extension 或其他应用自有写入进程；用户若用 `open -n` 或从另一份拷贝独立启动应用并共用默认仓库目录，属于不受支持且未协调的多进程访问。
- 后果：产品入口始终复用所属进程的 repository owner；新增任何独立进程写入入口前，必须复用同一 owner，或先增加跨进程协调。不要为每个窗口或 App Intent 新建 repository。
- 测试：`MobileRepositoryLeaseTests` 覆盖同一进程重复取得租约时失败关闭，以及释放后重新取得；未启动第二个操作系统进程测试该锁。macOS 独立进程共用仓库不属于当前支持场景。

## ADR-011：不提供系统壁纸备份与恢复

- 日期：2026-11-25，2026-11-26 根据用户意见修订。状态：已接受。
- 决策：Daybreak 不提供系统壁纸的产品级备份、恢复或回滚。只保护当前可访问桌面正在使用的图片、写入中的图片、收藏和固定图片；历史图片按缓存上限正常淘汰。
- 证据：单显示器观察表明，移走源文件并切换 Space 后，原壁纸仍可能显示，但这只是临时平台观察，不是用户可见的备份。
- 风险：Apple 没有公开保证删除源文件后系统壁纸缓存仍会长期保留。睡眠、重启、多显示器和其他系统版本尚未验证。
- 后果：不增加备份或恢复界面；测试只能在明确授权后写入，不能宣称能恢复每个 Space。
- 测试：已覆盖当前图片、写入中的图片、收藏和固定图片的保护，以及迁移和并发清理；系统行为仍有未验证项。

## ADR-012：延后真机和真实系统验收

- 日期：2026-11-25。状态：已接受。
- 决策：真机和真实系统检查，包括多显示器、多 Space、通知、登录项、快捷指令、Duo 和签名，暂时延后并保持 `Not tested`。不要求专用测试机器或永久测试设施，使用现有产品流程和自动化测试目标。
- 替代方案：等待所有系统验收完成后再实现功能。该方案会被授权设备和系统条件阻塞，因此不采用。
- 证据：已有平台探测和自动化测试，设备缺口在更新记录中明确标出。
- 风险：延后的缺陷可能在后续验收中出现，发布说明必须保持状态透明。
- 后果：可以发布未签名构建，但不能把设备证据缺口写成已验证。
- 测试：延后项目没有执行测试。

## ADR-013：无法读取的原壁纸不阻止手动设置

- 日期：2026-11-25。状态：已接受。
- 决策：原壁纸无法读取或属于动态壁纸时，不阻止用户明确发起的手动设置。自动覆盖未知壁纸需要单独授权，并默认关闭。没有 Space 或显示器事件时，两次相同选项的空读取不能证明原壁纸没有变化。
- 替代方案：原壁纸不可读时阻止手动设置，或把重复空读取当作没有变化的证据。这两种做法都超出了公开 API 能确认的范围。
- 证据：公开 API 没有提供原子读取、比较和写入事务。
- 风险：两次读取之间发生的用户修改可能无法被发现，因此自动模式必须保守并提供可观察状态。
- 后果：手动确认仍可用，自动模式默认不覆盖未知壁纸。
- 测试：延后的系统行为尚未执行测试。

## ADR-014：单一自适应 iOS 目标与用户自行签名

- 日期：2026-11-25。状态：已接受。
- 决策：iPhone、iPhone Duo 和 iPad 共用 `DaybreakMobile` iOS App target，部署目标为 iOS 26.0，`TARGETED_DEVICE_FAMILY = 1,2`。产品名为 Daybreak，Swift module 名为 `DaybreakMobile`。工程链接 `AppIntents.framework`，不提交团队标识、证书、描述文件或 entitlements，由用户在本机选择签名团队。
- 替代方案：拆分 iPhone/iPad target，或使用 Mac Catalyst。当前自适应界面和用户侧载方式不需要额外目标。
- 证据：`Apps/MacApp/project.yml`、`Assets/iOS/Assets.xcassets` 和 Apple 账户与分发文档。
- 风险：免费 Personal Team 的 profile 有效期通常为 7 天；不同签名方式下的 App Intents 和快捷指令行为尚未完整验证。
- 后果：工程由 XcodeGen 规范生成，不手动编辑 `Daybreak.xcodeproj`。真机签名、Duo 和 iPad 行为仍待验证。
- 测试：尚未执行签名或真机行为测试。

## ADR-015：Duo 外屏预览比例

- 日期：2026-11-25。状态：已接受。
- 决策：用户选择的 Duo 外屏构图预设采用 Apple 公布的 1398×2034 像素比例，简化为 `233:339`。这是静态预设元数据，不用于检测设备、折叠状态或方向。内屏竖屏和宽屏预设继续使用 3:4 与 4:3，直到另行验证。
- 替代方案：使用通用折叠屏比例，或依据运行时折叠状态选择。公开 API 无法可靠提供后台折叠状态，因此由用户选择目标预设。
- 证据：Apple 的 iPhone Duo 规格和人机界面指南。
- 风险：导出的构图只是参考，用户设置壁纸时 iOS 可能再次裁切；真实设备上的系统行为和实际尺寸预览仍未验证。
- 后果：`WallpaperCropPreset.duoOuter.aspectRatio` 使用 233:339，界面不直接显示原始 `zh-CN` 标签，也不翻译 Bing 的故事和标题。
- 测试：已有 Duo 比例和市场本地化测试，真实设备行为尚未执行。

## ADR-016：文件夹同步不使用 CloudKit

- 日期：2026-11-26。状态：已接受。
- 决策：可选同步在用户选择的文件夹中交换不可变的版本化操作文件和内容寻址图片资源，例如 iCloud Drive 文件夹。每台设备保留独立的 `WallpaperRepository`，共享文件夹不保存实时索引。每台设备的安全范围书签只保存在本机 Application Support，不参与同步。不使用 CloudKit、专用 iCloud 容器、iCloud Key-Value Store、App Group、推送或付费权限。
- 收敛规则：使用每台设备的因果版本向量、寄存器合并、并发收藏和固定的删除优先规则，以及在被支配前保留的墓碑。文件夹为空、文件尚未下载或目录不可读时，不删除本地数据。
- 同步范围：默认同步收藏、固定日期、发生记录、元数据、介绍和缩略图；原图和市场偏好可选。界面语言、缓存上限、壁纸目标、权限和书签保持本地。
- 证据：`Packages/DaybreakCore/Sources/DaybreakSyncController.swift` 及相关同步测试。`.completed` 只表示本机完成一轮处理，不代表其他设备已经接收或应用变更。
- 风险：可写共享文件夹中的其他进程可能注入结构合法但未认证的操作；真实 iCloud 传播和免费团队重签后的书签持久性仍未验证。
- 后果：设备级同步行为在授权设备验收前保持未验证。

## ADR-017：界面语言使用 `LocalizedStringResource`

- 日期：2026-11-26。状态：已接受。
- 决策：macOS 中需要跟随应用界面语言的字符串都通过 `MacLocalizedString.resolve` 查找，由它构造携带 locale 的 `LocalizedStringResource`。移动端使用相同原则的 `MobileLocalizedString`。
- 背景：`String(localized:locale:)` 会使用 locale 格式化插值，但不一定改变资源查找语言，可能使模型文案忽略用户选择的界面语言。
- 后果：字符串 key 保持可提取的字面量，运行时只决定查找语言。新增调用点不得绕过统一查找入口。
- 测试：`DaybreakTests/CoreInterfaceLocaleRegressionTests` 已覆盖 macOS 查找回退问题。

## ADR-018：组合式应用编排与基础设施边界

- 日期：2026-11-26。状态：已接受。
- 决策：使用值类型表达领域身份和快照，使用协议表达平台与外部服务边界，使用 actor 保护共享可变状态，并通过组合拆分应用编排和基础设施职责。保留 `AppModel`、`WallpaperRepository` 和 `BingProvider` 作为稳定入口，把显示器保护、仓库存储与校验、Bing 请求执行和图片校验交给聚焦的协作者。
- 替代方案：增加继承层级，或为每个小操作都增加协议。过度抽象会扩大调用面，降低 SwiftUI 和 Swift 并发代码的可读性，因此不采用。
- 证据：`WallpaperDisplayCoordinator.swift`、`WallpaperRepositoryStorage.swift`、`WallpaperRepositoryValidation.swift`、`WallpaperRepositoryProtection.swift`、`BingRequestExecutor.swift`、`BingHTTPTransport.swift`、`BingImageValidator.swift` 和 `scripts/check-import-boundaries.sh`。
- 后果：应用入口保持稳定，内部职责可以独立测试和演进。新增功能应优先加入已有协作者或新的聚焦协作者，不应继续扩大入口对象。
- 测试：DaybreakCore、MacIntegration、无签名 macOS 与 iOS Release 构建，以及模块边界检查均已执行。
## ADR-019：可选 WidgetKit App Group 共享快照

- 日期：2026-12-12。状态：已接受。
- 决策：App Group 共享作为移动端可选构建能力。默认主应用和嵌入的 WidgetKit extension 均不带 App Group 权限；用户配置已获授权的 group 后，主应用原子发布只读 occurrence 快照和有界缩略图。当前使用 schema v6，可读取 v1-v5 快照；每次最多缓存 22 个图片资源。小组件显示来源地区和来源日期，不把设备日期当作壁纸日期；“今日”只从严格匹配到当前 occurrence 的可用故事读取 QuickFact，并保留来源原文，市场名称按界面语言本地化而内部标识保持精确。
- 替代方案：所有移动端安装都必须具备 App Group 权限，或让 extension 独立联网抓图。前者会排除不具备该签名能力的侧载方式；后者会削弱离线行为并重复 Provider 逻辑，因此不采用。
- 证据：16 项 `DaybreakWidgetSnapshotStore` 定向测试通过；iPhoneOS 27.2 SDK 下 iOS generic-device 无签名 `build` 和 `build-for-testing` 均通过，构建无警告。XcodeGen 项目生成成功。没有可用 iOS Simulator，因此移动端 publisher、deep-link 和 quick-fact 投影测试仅编译、未执行；未安装模拟器运行时。实际 App Group 配置、真机呈现、VoiceOver、刷新和点击跳转仍为 **Not tested**。
- 风险：小组件可用性取决于签名团队的权限配置，WidgetKit 刷新由系统控制。共享容器缺失时只关闭小组件数据共享，不影响主应用。
- 后果：`DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER` 和 `DAYBREAK_WIDGET_ENTITLEMENTS` 默认留空。具备 App Groups 能力的用户可在本机同时配置两项；不得提交团队或描述文件信息。
- 测试：16 项独立快照存储测试通过。真机签名、添加小组件、视觉呈现、VoiceOver、刷新和点击跳转均为 **Not tested**。

## ADR-020：macOS WidgetKit 共享快照

- 日期：2026-12-13。状态：已接受；WidgetKit 系统行为尚未验证。
- 决策：嵌入 macOS `DaybreakMacWidget` extension，复用现有五种小组件、schema v6 快照存储、投影 builder 和 SwiftUI 视图。macOS 支持 `.systemSmall`、`.systemMedium`、`.systemLarge`、`.systemExtraLarge`；图片数据在 macOS 使用 AppKit 解码。主应用在启动和加载缓存、刷新、地区或语言变化、收藏更新、同步导入及缓存清理后，从本地仓库发布快照；extension 不联网抓取内容。点击后打开 Mac 对应页面，“历史上的今天”保留已存的来源地区和日期。
- 签名：主应用继续保持非沙盒，WidgetKit extension 启用 App Sandbox。ad-hoc 发布仍使用 `group.dev.daybreak.widget` 和各自独立的 entitlement。`codesign` 不会展开 entitlement 中的 Xcode 构建变量，因此 CI 会根据已构建 Info.plist 中的组标识生成临时 entitlement plist，校验解析结果后再签名。本机 Apple Development 构建可将组标识覆盖为 `<Team ID>.dev.daybreak.widget`；这条 profile-free macOS 路径已实现，但尚未验证。
- 替代方案：让 extension 读取主应用的 Application Support 私有目录，或由 extension 自行联网缓存。沙盒 extension 不能依赖主应用的私有容器；extension 独立联网会破坏离线体验并重复仓库逻辑，因此不采用。
- 证据：本机双进程探针表明，ad-hoc 签名的宿主进程与另一个带 App Sandbox 的 ad-hoc 进程可以读写同一个 App Group 容器。这只证明容器访问，不代表 WidgetKit 能发现、加载、显示或刷新实际 extension。使用旧 `group.*` 格式的 Xcode 签名构建在编译前因要求 provisioning profile 失败。新的 Team-ID 前缀免 profile 构建路径和更新后的 CI 签名流程尚未运行。
- 风险：默认 ad-hoc `group.*` 标识不绑定签名团队，不能作为团队签名的身份边界。共享容器只存放有界小组件快照和缓存缩略图。WidgetKit 安装、可用性与刷新时间仍为 **Not tested**。
- 后果：主应用保持非沙盒，extension 保持沙盒，并在 CI 中分别附加 entitlements。CI 手动签名前必须解析 entitlement 中的构建变量。`CODE_SIGNING_ALLOWED=NO` 构建只能编译，运行时没有 App Group 访问权限。
- 测试：现有 deep-link 测试已扩展为覆盖两个宿主共用的解析器。未安装 macOS WidgetKit、未启动 extension，也未验证界面呈现或刷新。


