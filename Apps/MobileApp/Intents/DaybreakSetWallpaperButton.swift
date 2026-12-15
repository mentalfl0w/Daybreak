import DaybreakCore
import SwiftUI

/// Runs the shortcut with the selected wallpaper and exact occurrence.
struct DaybreakSetWallpaperButton: View {
    let wallpaperReference: DaybreakWallpaperReference

    @Environment(\.openURL) private var openURL
    @AppStorage(DaybreakShortcutGuideStorage.applyConfigured) private var applyConfigured = false
    @Environment(WallpaperShortcutHandoff.self) private var handoff

    init(wallpaperID: WallpaperID, occurrenceKey: OccurrenceKey) {
        self.wallpaperReference = DaybreakWallpaperReference(
            wallpaperID: wallpaperID,
            occurrenceKey: occurrenceKey
        )
    }

    var body: some View {
        Button {
            handoff.run(wallpaperReference, configured: applyConfigured, openURL: openURL)
        } label: {
            Label("设置壁纸", systemImage: "photo.on.rectangle.angled")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.daybreakActionTint)
        .accessibilityHint(
            applyConfigured
                ? "运行 Daybreak Apply 快捷指令，并传入所选图片及其日期、地区。是否设置成功由系统显示。"
                : "打开快捷指令设置说明。Daybreak 不会直接修改系统壁纸。"
        )
    }
}
