import SwiftUI

/// Wallpaper actions in the Today drawer.
///
/// Preview, sharing and export remain in the full-screen preview flow; setting
/// wallpaper remains the existing Shortcuts hand-off.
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
        VStack(spacing: 8) {
            setWallpaperButton
            if dynamicTypeSize.isAccessibilitySize {
                secondaryActions
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        favoriteButton
                        previewButton
                        originalMenu
                    }
                    secondaryActions
                }
            }
            if isDownloadingOriginal {
                originalButton
            }
        }
    }

    private var secondaryActions: some View {
        VStack(spacing: 8) {
            favoriteButton
            previewButton
            originalMenu
        }
    }

    @ViewBuilder
    private var originalMenu: some View {
        if content.imageAvailability != .original && !isDownloadingOriginal {
            Menu {
                Button(action: onRequestOriginal) {
                    if content.imageAvailability == .thumbnail {
                        Label("下载原图", systemImage: "arrow.down.circle")
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .tint(.primary)
            .accessibilityLabel(content.imageAvailability == .thumbnail ? Text("下载原图") : Text("刷新"))
        }
    }

    private var setWallpaperButton: some View {
        DaybreakSetWallpaperButton(wallpaperID: content.wallpaperID, occurrenceKey: content.key)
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
        .tint(content.isFavorite ? .pink : .primary)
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
        .tint(.primary)
        .disabled(isPreparingPreview || isDownloadingOriginal || content.imageAvailability == .missing)
        .accessibilityHint("打开全屏预览，可裁切、保存和分享")
    }

    private var originalButton: some View {
        Button(action: onRequestOriginal) {
            Group {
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
            .frame(maxWidth: .infinity, minHeight: 44)
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .disabled(isDownloadingOriginal)
    }

}
