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
    var onOpenTimeline: (() -> Void)? = nil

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
                        DaybreakSetWallpaperButton(
                            wallpaperID: content.wallpaperID,
                            occurrenceKey: content.key
                        )
                        .frame(minWidth: 120, maxWidth: .infinity)
                    }
                    VStack(spacing: 10) {
                        favoriteButton
                        previewButton
                        DaybreakSetWallpaperButton(
                            wallpaperID: content.wallpaperID,
                            occurrenceKey: content.key
                        )
                    }
                }
                supportingActions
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
            if let onOpenTimeline {
                timelineButton(action: onOpenTimeline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var supportingActions: some View {
        if content.imageAvailability != .original || onOpenTimeline != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    if content.imageAvailability != .original {
                        originalButton
                            .frame(minWidth: 120, maxWidth: .infinity)
                    }
                    if let onOpenTimeline {
                        timelineButton(action: onOpenTimeline)
                            .frame(minWidth: 120, maxWidth: .infinity)
                    }
                }
                VStack(spacing: 10) {
                    if content.imageAvailability != .original {
                        originalButton
                    }
                    if let onOpenTimeline {
                        timelineButton(action: onOpenTimeline)
                    }
                }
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
        .tint(.primary)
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

    private func timelineButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("查看时光", systemImage: "calendar")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .accessibilityHint("切换到时光并选中这张图片的来源日期")
    }
}
