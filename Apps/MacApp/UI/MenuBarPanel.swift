import AppKit
import DaybreakCore
import MacIntegration
import SwiftUI

/// A read-only projection of the same published integration snapshot used by
/// settings. A saved automatic assignment is not itself a successful write.
struct DesktopDisplayStatusList: View {
    let model: AppModel

    var body: some View {
        if let snapshot = model.desktopSnapshot {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(snapshot.displays, id: \.displayID) { display in
                    let id = display.displayID
                    let assignment = snapshot.assignments.first { $0.displayID == id }
                    let state = snapshot.coordinatorState?.displayState(for: id)
                    let status = displayStatus(snapshot: snapshot, id: id, source: assignment?.source, state: state)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(display.localizedName)
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let error = model.displayWallpaperErrors[id] {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if let failure = state?.failure {
                                Text(MacWallpaperController.describe(failure))
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        if let assignment, assignment.source != .automatic {
                            Button("恢复每日更新…") { model.resumeDailyUpdates(displayID: id) }
                                .disabled(model.isApplyingWallpaper)
                        }
                    }
                }
            }
        }
    }

    private func displayStatus(
        snapshot: MacDesktopSnapshot,
        id: DesktopDisplayID,
        source: DesktopAssignmentSource?,
        state: DesktopDisplayState?
    ) -> String {
        let locale = WallpaperInterfaceLocale.current
        func text(_ key: String.LocalizationValue) -> String { MacLocalizedString.resolve(key, locale: locale) }
        let policy: String
        switch source {
        case .automatic: policy = model.autoSyncEnabled ? text("每日更新") : text("自动同步已关闭")
        case .manual: policy = text("手动保留")
        case .unknown: policy = text("来源未知的已保存目标")
        case nil: policy = text("未分配")
        }
        if let block = snapshot.guardBlocks.first(where: { $0.displayID == id }) {
            let reason: String
            switch block.reason {
            case .unreadableCurrentWallpaper: reason = text("无法读取当前壁纸，已暂停")
            case .unverifiedExternalWallpaper: reason = text("检测到其他壁纸，已暂停")
            case .manualProtection: reason = text("手动保护中，已暂停")
            }
            return policy + " · " + reason
        }
        if snapshot.manualProtections.contains(where: { $0.displayID == id })
            || state?.status == .manualProtection {
            return policy + " · " + text("手动保护中，已暂停")
        }
        if model.displayWallpaperErrors[id] != nil || state?.status == .failed || state?.status == .retrying {
            return policy + " · " + text("更新失败")
        }
        if snapshot.displaysAwaitingWriteObservation.contains(id) {
            return policy + " · " + text("已提交，等待系统确认")
        }
        switch state?.status {
        case .synchronized: return policy + " · " + text("当前桌面已更新")
        case .failed, .retrying: return policy + " · " + text("更新失败")
        default: return policy + " · " + text("等待检查")
        }
    }
}


/// A failed opt-out needs a retry, not a link to unrelated display settings.
enum MenuBarIssue: Equatable {
    case retryDisable, wallpaperSettings

    static func current(requiresDisableRetry: Bool, hasWallpaperIssue: @autoclosure () -> Bool) -> Self? {
        if requiresDisableRetry { return .retryDisable }
        return hasWallpaperIssue() ? .wallpaperSettings : nil
    }
}

/// Compact menu bar panel for today's wallpaper.
///
/// The write confirmation sheet lives in `TodayView`. This panel therefore
/// never starts a wallpaper write by itself: the parent supplies `onApply`,
/// which must navigate to the Today window before calling
/// `AppModel.beginApplyWallpaper()`.
struct MenuBarPanel: View {
    let model: AppModel
    /// Parent switches navigation to `.today`, opens the window, then calls
    /// `model.beginApplyWallpaper()`. The consent sheet lives in `TodayView`,
    /// so a write must never start before this navigation.
    let onApply: () -> Void
    /// Opens the existing window without starting any write.
    let onOpen: () -> Void

    let onSettings: () -> Void
    let onWallpaperSettings: () -> Void
    @Environment(\.locale) private var locale

    /// Starts at a typical panel height so the menu bar window has a stable
    /// size on its first layout pass; the measured content height replaces it
    /// immediately after.
    @State private var contentHeight: CGFloat = 280
    private static let panelWidth: CGFloat = 380
    private static let maximumVisibleHeight: CGFloat = 640

    var body: some View {
        ScrollView(.vertical) {
            panelContent
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: MenuBarPanelContentHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.panelWidth)
        .frame(height: visibleHeight)
        .onPreferenceChange(MenuBarPanelContentHeightKey.self) { height in
            guard height > 0, abs(height - contentHeight) > 0.5 else { return }
            contentHeight = height
        }
        .task { model.start() }
    }


    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero
            statusSection
            if model.pendingWallpaperConfirmation != nil {
                pendingConfirmationNotice
            }
            quickActions
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The panel grows with its content up to a height that fits below the
    /// menu bar on small displays. Beyond that the panel scrolls rather than
    /// clipping the lower controls.
    private var visibleHeight: CGFloat {
        min(max(contentHeight, 1), Self.maximumVisibleHeight)
    }

    // MARK: Hero

    private var hero: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .background { heroPhoto }
            .overlay {
                if model.heroImage == nil {
                    heroPlaceholder
                }
            }
            .overlay(alignment: .bottomLeading) {
                if model.heroImage != nil {
                    heroCaption
                }
            }
            .clipShape(heroShape)
            .overlay {
                heroShape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.16), radius: 12, x: 0, y: 5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(heroAccessibilityLabel)
    }

    private var heroShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    /// The photo gets its own fixed geometry as a background layer. A
    /// fill-scaled image reports a layout size taller than the 150 pt card;
    /// leaving it in the hero's stack previously enlarged that stack and
    /// pushed the bottom-aligned title and subtitle outside the clipped card.
    private var heroPhoto: some View {
        GeometryReader { proxy in
            ZStack {
                heroShape
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.16))

                if let image = model.heroImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.18), location: 0.5),
                            .init(color: .black.opacity(0.8), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    @ViewBuilder
    private var heroPlaceholder: some View {
        if isLoadingContent {
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在载入今日图片…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 5) {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(heroTitle)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var heroCaption: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(heroTitle)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        }
        .padding(14)
    }


    private var heroTitle: String {
        model.payload?.title ?? MacLocalizedString.resolve("今日内容尚未载入", locale: WallpaperInterfaceLocale.current)
    }

    private var heroAccessibilityLabel: String {
        guard let payload = model.payload else {
            return MacLocalizedString.resolve("今日图片尚未载入，状态：\(model.statusTitle)", locale: WallpaperInterfaceLocale.current)
        }
        return MacLocalizedString.resolve("今日图片：\(payload.title ?? MacLocalizedString.resolve("来源未提供标题", locale: WallpaperInterfaceLocale.current))，来源日期 \(payload.sourceDate.iso8601)，状态：\(model.statusTitle)", locale: WallpaperInterfaceLocale.current)
    }

    private var isLoadingContent: Bool {
        switch model.loadState {
        case .idle, .loadingCache, .refreshing:
            return true
        case .empty, .ready, .offline, .failed:
            return false
        }
    }

    private var subtitle: String {
        var parts = [model.marketChoice.displayName(in: locale)]
        if let payload = model.payload {
            parts.append(payload.sourceDate.iso8601)
            if payload.isSourceDateToday == false {
                parts.append(MacLocalizedString.resolve("非今日来源", locale: locale))
            }
        } else {
            parts.append(model.statusTitle)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Status

    private var statusSection: some View {
        let issue = MenuBarIssue.current(requiresDisableRetry: model.requiresDisableRetry, hasWallpaperIssue: hasWallpaperIssue)
        let automationInfo = automationInfo(for: issue)
        return HStack(spacing: 8) {
            Image(systemName: automationInfo.systemImage)
                .font(.callout)
                .foregroundStyle(automationInfo.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.statusTitle)
                Text(automationInfo.label)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            if model.isUpdatingAutomation
                || model.isPreparingConsent
                || model.isApplyingWallpaper {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在更新壁纸设置")
            } else if issue == .retryDisable {
                Button("重试关闭自动同步") { model.setAutoSync(false) }
                    .controlSize(.small)
            } else if issue == .wallpaperSettings {
                Button("壁纸设置", action: openWallpaperSettings)
                    .controlSize(.small)
            }
        }
    }

    private var hasWallpaperIssue: Bool {
        model.wallpaperError?.isEmpty == false
            || !model.displayWallpaperErrors.isEmpty
            || !model.guardBlocks.isEmpty
            || (model.desktopSnapshot.map { snapshot in
                !snapshot.manualProtections.isEmpty || snapshot.displays.contains { display in
                    let state = snapshot.coordinatorState?.displayState(for: display.displayID)
                    return state?.status == .failed || state?.status == .retrying
                        || state?.status == .manualProtection || state?.failure != nil
                }
            } ?? false)
    }

    private func automationInfo(for issue: MenuBarIssue?) -> (label: String, systemImage: String, color: Color) {
        if model.isUpdatingAutomation || model.isPreparingConsent || model.isApplyingWallpaper {
            return (MacLocalizedString.resolve("正在准备壁纸写入", locale: locale), "hourglass", .secondary)
        }
        if issue == .retryDisable {
            return (MacLocalizedString.resolve("自动写入可能仍在启用", locale: locale), "exclamationmark.triangle.fill", .orange)
        }
        if issue == .wallpaperSettings {
            return (MacLocalizedString.resolve("壁纸需要处理", locale: locale), "exclamationmark.triangle.fill", .orange)
        }
        if model.autoSyncEnabled {
            return (MacLocalizedString.resolve("自动同步已开启", locale: locale), "arrow.triangle.2.circlepath", .secondary)
        }
        return (MacLocalizedString.resolve("自动同步未开启", locale: locale), "pause.circle", .secondary)
    }

    private var pendingConfirmationNotice: some View {
        HStack(spacing: 6) {
            Text("壁纸操作等待确认")
            Spacer(minLength: 8)
            Button("打开主窗口", action: openMainWindow)
                .controlSize(.small)
            Button("取消") {
                model.cancelPendingWallpaperConfirmation()
            }
            .controlSize(.small)
        }
        .font(.caption2)
    }

    // MARK: Actions

    @ViewBuilder
    private var quickActions: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) {
                quickActionButtons
            }
        } else {
            quickActionButtons
        }
    }

    private var quickActionButtons: some View {
        HStack(spacing: 6) {
            Button(action: applyWallpaper) {
                if model.isApplyingWallpaper {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("正在应用壁纸"))
                } else {
                    ViewThatFits(in: .horizontal) {
                        Label("设为壁纸", systemImage: "photo.on.rectangle")
                        Image(systemName: "photo.on.rectangle")
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(minWidth: 52, maxWidth: .infinity)
            .modifier(MenuBarPrimaryActionStyle())
            .disabled(
                !model.canApplyWallpaper
                    || model.isPreparingConsent
                    || model.displays.isEmpty
                    || model.pendingWallpaperConfirmation != nil
            )
            .help(applyHelp)
            .accessibilityLabel(Text("设为壁纸"))

            Button {
                model.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .modifier(MenuBarSecondaryActionStyle())
            .disabled(model.isRefreshing || isLoadingContent)
            .help("刷新")
            .accessibilityLabel(Text("刷新"))

            Button {
                openSettingsPanel()
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("设置", systemImage: "gearshape")
                    Image(systemName: "gearshape")
                }
                .frame(maxWidth: .infinity)
            }
            .frame(minWidth: 44, maxWidth: .infinity)
            .modifier(MenuBarSecondaryActionStyle())
            .help("打开 Daybreak 设置")
            .accessibilityLabel(Text("设置"))

            Button(action: openMainWindow) {
                ViewThatFits(in: .horizontal) {
                    Label("主窗口", systemImage: "macwindow")
                    Image(systemName: "macwindow")
                }
                .frame(maxWidth: .infinity)
            }
            .frame(minWidth: 52, maxWidth: .infinity)
            .modifier(MenuBarSecondaryActionStyle())
            .help("打开 Daybreak 主窗口")
            .accessibilityLabel(Text("主窗口"))

            // Hiding the Dock icon also hides the app menu bar, so the only
            // guaranteed quit affordance sits on the action row. Command-Q
            // still works while the panel is open.
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("退出", systemImage: "power")
                    Image(systemName: "power")
                }
                .frame(maxWidth: .infinity)
            }
            .frame(minWidth: 44, maxWidth: .infinity)
            .modifier(MenuBarSecondaryActionStyle())
            .keyboardShortcut("q", modifiers: .command)
            .help("退出 Daybreak；隐藏 Dock 图标后应用菜单栏不可见")
            .accessibilityLabel(Text("退出"))
        }
    }

    private var applyHelp: String {
        if model.payload == nil { return MacLocalizedString.resolve("先载入今日内容", locale: WallpaperInterfaceLocale.current) }
        if model.displays.isEmpty { return MacLocalizedString.resolve("未检测到已连接的显示器", locale: WallpaperInterfaceLocale.current) }
        if model.pendingWallpaperConfirmation != nil { return MacLocalizedString.resolve("已有等待确认的写入", locale: WallpaperInterfaceLocale.current) }
        if model.isDownloadingOriginal { return MacLocalizedString.resolve("正在下载原图", locale: WallpaperInterfaceLocale.current) }
        return MacLocalizedString.resolve("打开今日窗口并确认一次后应用", locale: WallpaperInterfaceLocale.current)
    }

    private func applyWallpaper() {
        NSApp.activate()
        onApply()
    }

    private func openMainWindow() {
        NSApp.activate()
        onOpen()
    }

    private func openSettingsPanel() {
        NSApp.activate()
        onSettings()
    }

    private func openWallpaperSettings() {
        NSApp.activate()
        onWallpaperSettings()
    }

}

/// Measures the panel's intrinsic content height so the menu bar window can
/// grow with its content up to the cap and scroll beyond it instead of
/// clipping the lower controls.
private struct MenuBarPanelContentHeightKey: SwiftUI.PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Liquid Glass button styles

/// macOS 26 gets native Liquid Glass controls. Older systems use the standard
/// system button materials, which the menu bar window already supplies.
private struct MenuBarPrimaryActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct MenuBarSecondaryActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
