import DaybreakCore
import Observation
import SwiftUI

/// Presentation and handoff state belongs to the window that initiated it.
@MainActor
@Observable
final class WallpaperShortcutHandoff {
    var guide: WallpaperShortcutGuide?
    var errorMessage: String?
    var showsFailure = false
    var pendingReference: DaybreakWallpaperReference?

    func run(_ reference: DaybreakWallpaperReference?, configured: Bool, openURL: OpenURLAction) {
        pendingReference = reference
        errorMessage = nil
        guard let reference else {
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
                if accepted {
                    DaybreakShortcutGuideStorage.recordHandoff(
                        name: DaybreakShortcutName.apply,
                        wallpaperID: reference.text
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
                Button("打开设置指南") {
                    handoff.guide = WallpaperShortcutGuide(reference: handoff.pendingReference)
                }
                Button("取消", role: .cancel) {}
            } message: {
                if let errorMessage = handoff.errorMessage {
                    Text(verbatim: errorMessage)
                } else {
                    Text("请确认已安装并命名为“Daybreak Apply”的快捷指令。Daybreak 不会直接修改系统壁纸。")
                }
            }
    }
}

extension View {
    func wallpaperShortcutHandoffHost(_ handoff: WallpaperShortcutHandoff) -> some View {
        modifier(WallpaperShortcutHandoffHost(handoff: handoff))
    }
}
