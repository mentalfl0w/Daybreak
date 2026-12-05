import SwiftUI

/// Wallpaper actions sit beside photo details in wide layouts and below the
/// image in compact layouts.
///
/// Preview, share and export live in the full-screen preview; the system set
/// flow is the Shortcuts guide owned by the intents module. Today never claims
/// that the app itself changed the system wallpaper.
@MainActor
struct TodayActionsView: View {
    let content: TodayDisplayContent
    let isPreparingPreview: Bool
    let isDownloadingOriginal: Bool
    let onToggleFavorite: () -> Void
    let onPreview: () -> Void
    let onRequestOriginal: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLayout
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        favoriteButton
                            .frame(minWidth: 120, maxWidth: .infinity)
                        previewButton
                            .frame(minWidth: 120, maxWidth: .infinity)
                        DaybreakSetWallpaperButton(wallpaperID: content.wallpaperID, occurrenceKey: content.key)
                            .frame(minWidth: 120, maxWidth: .infinity)
                    }
                    VStack(spacing: 10) {
                        favoriteButton
                        previewButton
                        DaybreakSetWallpaperButton(wallpaperID: content.wallpaperID, occurrenceKey: content.key)
                    }
                }
                if content.imageAvailability != .original {
                    originalButton
                }
            }

        }
    }

    private var accessibilityLayout: some View {
        VStack(alignment: .leading, spacing: 10) {
            favoriteButton
                .frame(maxWidth: .infinity, alignment: .leading)
            previewButton
                .frame(maxWidth: .infinity, alignment: .leading)
            DaybreakSetWallpaperButton(wallpaperID: content.wallpaperID, occurrenceKey: content.key)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if content.imageAvailability != .original {
                originalButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var favoriteButton: some View {
        Button(action: onToggleFavorite) {
            Label {
                content.isFavorite ? Text("已收藏") : Text("收藏")
            } icon: {
                Image(systemName: content.isFavorite ? "heart.fill" : "heart")
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(content.isFavorite ? Color.pink : Color.daybreakActionTint)
        .accessibilityLabel(content.isFavorite ? Text("取消收藏") : Text("收藏今日图片"))
    }

    private var previewButton: some View {
        Button(action: onPreview) {
            if isPreparingPreview || isDownloadingOriginal {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                    Text(isPreparingPreview ? "准备预览…" : "正在准备原图…")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Label("预览与分享", systemImage: "rectangle.expand.vertical")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .buttonStyle(.bordered)
        .disabled(isPreparingPreview || isDownloadingOriginal || content.imageAvailability == .missing)
        .accessibilityHint("打开全屏预览，可裁切、保存和分享")
    }

    private var originalButton: some View {
        Button(action: onRequestOriginal) {
            if isDownloadingOriginal {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                    Text("正在下载原图…")
                }
            } else if content.imageAvailability == .thumbnail {
                Label("下载原图", systemImage: "arrow.down.circle")
            } else {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        }
        .buttonStyle(.bordered)
        .tint(.daybreakActionTint)
        .disabled(isDownloadingOriginal)
    }
}
