import SwiftUI
import UIKit

/// The primary, full-width photograph surface. Source details float over the
/// image; when the available width allows, wallpaper operations share that
/// Liquid Glass panel. Compact operations stay below the photograph, and
/// accessibility-sized details move below it for readability.
@MainActor
struct TodayHeroView: View {
    let content: TodayDisplayContent
    let height: CGFloat
    let image: UIImage?
    let isLoadingImage: Bool
    let onRequestImage: () -> Void
    let operations: TodayActionsView?

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 16) {
                photo(operations: nil, showsInformation: false)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                TodayHeroDetailsView(content: content)
            }
        } else {
            photo(operations: operations, showsInformation: true)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    // MARK: Photograph

    private func photo(
        operations: TodayActionsView?,
        showsInformation: Bool
    ) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .accessibilityLabel(accessibilityLabel)
                } else {
                    placeholder
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }

                if showsInformation {
                    informationPanel(
                        operations: operations,
                        maximumWidth: max(0, geometry.size.width - 28)
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .frame(height: max(220, height))
    }

    @ViewBuilder
    private func informationPanel(
        operations: TodayActionsView?,
        maximumWidth: CGFloat
    ) -> some View {
        if let operations {
            informationSurface {
                HStack(alignment: .center, spacing: 20) {
                    TodayHeroDetailsView(content: content)
                        .frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                    operations
                        .frame(maxWidth: 440, alignment: .leading)
                }
                .foregroundStyle(.primary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: min(maximumWidth, 1_120), alignment: .leading)
        } else {
            informationSurface {
                TodayHeroDetailsView(content: content)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: min(maximumWidth, 760), alignment: .leading)
        }
    }

    @ViewBuilder
    private func informationSurface<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if #available(iOS 26.0, *), !reduceTransparency {
            content()
                .glassEffect(.regular, in: shape)
        } else if reduceTransparency {
            content()
                .background(Color(uiColor: .systemBackground), in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
        } else {
            content()
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)

            VStack(spacing: 10) {
                if isLoadingImage {
                    ProgressView()
                        .accessibilityLabel("正在载入图片")
                    Text("正在载入图片…")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("图片未缓存")
                    Button(action: onRequestImage) {
                        Label("下载图片", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 2)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }


    private var resolvedTitle: String {
        content.title ?? MobileLocalizedString.resolve("来源未提供标题", locale: locale)
    }

    private var accessibilityLabel: String {
        var parts = [
            MobileLocalizedString.resolve("今日图片", locale: locale),
            resolvedTitle
        ]
        if let copyright = content.copyright, !copyright.isEmpty {
            parts.append(copyright)
        }
        parts.append(TodayFormatting.sourceDate(content.sourceDate, locale: locale))
        if !content.isSourceDateToday {
            parts.append(MobileLocalizedString.resolve("最新来源日期", locale: locale))
            parts.append(TodayFormatting.marketName(content.market, locale: locale))
        }
        parts.append(content.imageAvailability.heroCacheLabel(locale: locale))
        return TodayFormatting.list(parts, locale: locale)
    }
}

@MainActor
struct TodayHeroDetailsView: View {
    let content: TodayDisplayContent

    @Environment(\.locale) private var locale

    var body: some View {
        let marketName = TodayFormatting.marketName(content.market, locale: locale)

        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: resolvedTitle)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let copyright = content.copyright, !copyright.isEmpty {
                    Text(verbatim: copyright)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: TodayFormatting.sourceDate(content.sourceDate, locale: locale))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !content.isSourceDateToday {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: MobileLocalizedString.resolve("最新来源日期", locale: locale))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(verbatim: marketName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("内容地区：\(marketName)"))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: content.imageAvailability.heroCacheSymbol)
                        .font(.caption2)
                        .accessibilityHidden(true)
                    Text(verbatim: content.imageAvailability.heroCacheLabel(locale: locale))
                        .font(.caption2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var resolvedTitle: String {
        content.title ?? MobileLocalizedString.resolve("来源未提供标题", locale: locale)
    }
}
private extension TodayImageAvailability {
    var heroCacheSymbol: String {
        switch self {
        case .original: "internaldrive"
        case .thumbnail: "photo"
        case .missing: "circle.dashed"
        }
    }

    @MainActor
    func heroCacheLabel(locale: Locale) -> String {
        switch self {
        case .original:
            MobileLocalizedString.resolve("原图已缓存", locale: locale)
        case .thumbnail:
            MobileLocalizedString.resolve("仅有预览图，原图未缓存", locale: locale)
        case .missing:
            MobileLocalizedString.resolve("未缓存", locale: locale)
        }
    }
}
