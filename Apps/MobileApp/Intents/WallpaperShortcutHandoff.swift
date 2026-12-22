import DaybreakCore
import Observation
import SwiftUI
import UIKit

/// Presentation and handoff state belongs to the window that initiated it.
@MainActor
@Observable
final class WallpaperShortcutHandoff {
    var guide: WallpaperShortcutGuide?
    var errorMessage: String?
    var showsFailure = false
    var showsRequested = false
    var pendingReference: DaybreakWallpaperReference?
    private var currentRequest: UUID?

    var isPresentingModal: Bool { guide != nil || showsFailure }

    func run(_ reference: DaybreakWallpaperReference?, configured: Bool, openURL: OpenURLAction) {
        let request = UUID()
        currentRequest = request
        pendingReference = reference
        errorMessage = nil
        showsRequested = false
        showsFailure = false
        guard let reference else {
            errorMessage = MobileLocalizedString.resolve("这张照片缺少来源日期，无法准确交给快捷指令。", locale: DaybreakShortcutLocale.current)
            showsFailure = true
            return
        }
        guard configured else {
            guide = WallpaperShortcutGuide(reference: reference)
            return
        }
        guard let url = DaybreakShortcutURL.runShortcutURL(
            name: DaybreakShortcutName.apply,
            textInput: reference.text
        ) else {
            errorMessage = MobileLocalizedString.resolve("无法构造运行快捷指令的链接。", locale: DaybreakShortcutLocale.current)
            showsFailure = true
            return
        }
        openURL(url) { accepted in
            Task { @MainActor in
                guard self.currentRequest == request else { return }
                self.currentRequest = nil
                if accepted {
                    DaybreakShortcutGuideStorage.recordHandoff(
                        name: DaybreakShortcutName.apply,
                        wallpaperID: reference.text
                    )
                    self.showsRequested = true
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: MobileLocalizedString.resolve(
                            "已请求运行 Daybreak Apply。运行结果未知，Daybreak 无法确认系统壁纸是否更换。",
                            locale: DaybreakShortcutLocale.current
                        )
                    )
                } else {
                    self.errorMessage = MobileLocalizedString.resolve("无法运行快捷指令。请确认名称完全一致，并且已安装“快捷指令”App。", locale: DaybreakShortcutLocale.current)
                    self.showsFailure = true
                }
            }
        }
    }
}

struct WallpaperShortcutGuide: Identifiable {
    let reference: DaybreakWallpaperReference?
    var id: String { reference?.text ?? "none" }
}

private struct WallpaperShortcutHandoffHost: ViewModifier {
    @Bindable var handoff: WallpaperShortcutHandoff
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .sheet(item: $handoff.guide) { guide in
                NavigationStack {
                    ScrollView {
                        ShortcutsGuideView(selectedWallpaperReference: guide.reference)
                            .padding()
                    }
                    .navigationTitle("快捷指令设置壁纸", locale: locale)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { handoff.guide = nil }
                        }
                    }
                }
            }
            .alert("无法打开快捷指令", isPresented: $handoff.showsFailure) {
                if handoff.pendingReference != nil {
                    Button("重试") {
                        handoff.run(handoff.pendingReference, configured: true, openURL: openURL)
                    }
                    Button("打开设置指南") {
                        handoff.guide = WallpaperShortcutGuide(reference: handoff.pendingReference)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                if let errorMessage = handoff.errorMessage {
                    Text(verbatim: errorMessage)
                } else {
                    Text("请确认已安装并命名为“Daybreak Apply”的快捷指令。Daybreak 不会直接修改系统壁纸。")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if handoff.showsRequested {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "arrow.up.forward.app")
                            .accessibilityHidden(true)
                        Text("已请求运行 Daybreak Apply。运行结果未知，Daybreak 无法确认系统壁纸是否更换。")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            handoff.showsRequested = false
                        } label: {
                            Image(systemName: "xmark")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("关闭")
                    }
                    .padding(.leading, 16)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
    }
}

extension View {
    func wallpaperShortcutHandoffHost(_ handoff: WallpaperShortcutHandoff) -> some View {
        modifier(WallpaperShortcutHandoffHost(handoff: handoff))
    }
}
