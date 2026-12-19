#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

import Foundation
import DaybreakCore
import ImageIO
import SwiftUI

enum AnnualBentoSelection {
    static func candidates(
        snapshot: RepositorySnapshot,
        recap: YearlyRecap,
        markets: Set<Market>?,
        preferredMarket: Market?
    ) -> [WallpaperOccurrence] {
        let summary = recap.summary
        let months = Set(recap.months.map(\.id))
        return OccurrenceIndex.latest(snapshot.occurrences).filter { occurrence in
            let date = occurrence.localDate
            return summary.range.contains(date)
                && date <= summary.asOf
                && (summary.firstObservedDate.map { date >= $0 } ?? true)
                && (markets.map { $0.contains(occurrence.market) } ?? true)
                && months.contains(String(format: "%04d-%02d", date.year, date.month))
        }.sorted { lhs, rhs in
            if lhs.localDate != rhs.localDate { return lhs.localDate > rhs.localDate }
            if let preferredMarket {
                let left = lhs.market == preferredMarket
                let right = rhs.market == preferredMarket
                if left != right { return left }
            }
            if lhs.market != rhs.market { return lhs.market < rhs.market }
            if lhs.id != rhs.id { return lhs.id < rhs.id }
            return lhs.wallpaperID < rhs.wallpaperID
        }
    }

    static func firstReadable(
        in items: [MemoryGalleryItem],
        assetURLs: (WallpaperID) async -> [URL],
        isReadable: ([URL]) async -> Bool,
        isolation: isolated (any Actor)? = #isolation
    ) async -> MemoryGalleryItem? {
        for item in items {
            if Task.isCancelled { return nil }
            let urls = await assetURLs(item.wallpaperID)
            if Task.isCancelled { return nil }
            let readable = await isReadable(urls)
            if Task.isCancelled { return nil }
            if readable { return item }
        }
        return nil
    }

    static func groups(_ items: [MemoryGalleryItem]) -> [[MemoryGalleryItem]] {
        var result: [[MemoryGalleryItem]] = []
        var indices: [AnnualMonthAnchor: Int] = [:]
        for item in items {
            guard let key = item.annualAnchor else { continue }
            if let index = indices[key] {
                result[index].append(item)
            } else {
                indices[key] = result.count
                result.append([item])
            }
        }
        return result
    }
}

struct AnnualBentoRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    func usable(inDarkMode: Bool, increasedContrast: Bool) -> Bool {
        guard !increasedContrast else { return false }
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        let ratio = inDarkMode ? (luminance + 0.05) / 0.05 : 1.05 / (luminance + 0.05)
        return ratio >= 3
    }
}

actor AnnualBentoImageCache {
    static let shared = AnnualBentoImageCache()
    private struct Key: Hashable {
        let wallpaperID: WallpaperID
        let url: URL
        let modified: Date
        let size: UInt64
    }
    private var colors: [Key: AnnualBentoRGB] = [:]
    private var order: [Key] = []

    func color(for wallpaperID: WallpaperID, thumbnail: URL) -> AnnualBentoRGB? {
        guard thumbnail.isFileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: thumbnail.path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.uint64Value else { return nil }
        let key = Key(wallpaperID: wallpaperID, url: thumbnail, modified: modified, size: size)
        if let cached = colors[key] { return cached }
        guard let image = Self.thumbnail(at: thumbnail) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard pixel[3] > 0 else { return nil }
        let alpha = Double(pixel[3])
        let value = AnnualBentoRGB(red: Double(pixel[0]) / alpha, green: Double(pixel[1]) / alpha, blue: Double(pixel[2]) / alpha)
        if order.count == 128 {
            colors.removeValue(forKey: order.removeFirst())
        }
        colors[key] = value
        order.append(key)
        return value
    }

    static func thumbnail(at url: URL) -> CGImage? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func readable(_ urls: [URL]) -> Bool {
        urls.contains { Self.thumbnail(at: $0) != nil }
    }
}

struct AnnualMonthAnchor: Hashable {
    let year: Int
    let month: Int
}

private extension MemoryGalleryItem {
    var annualAnchor: AnnualMonthAnchor? {
        occurrenceID.map { AnnualMonthAnchor(year: $0.localDate.year, month: $0.localDate.month) }
    }
}

private struct AnnualCardAnchor: ViewModifier {
    let anchor: AnnualMonthAnchor?

    func body(content: Content) -> some View {
        if let anchor { content.id(anchor) } else { content }
    }
}

struct AnnualBentoGalleryView: View {
    private let groups: [[MemoryGalleryItem]]
    let artwork: (MemoryGalleryItem, CGFloat) -> AnyView
    let onOpenMonth: (Int, Int) -> Void
    let assetURLs: (WallpaperID) async -> [URL]
    let thumbnailURL: (WallpaperID) async -> URL?
    var assetVersion: Int = 0

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var availableWidth: CGFloat = 320
    @State private var resolved: [String: MemoryGalleryItem] = [:]
    @State private var resolvedVersion: Int?
    @State private var readable: Set<String> = []
    private var available: Set<String> { resolvedVersion == assetVersion ? readable : [] }
    @State private var colors: [String: AnnualBentoRGB] = [:]

    init(items: [MemoryGalleryItem], artwork: @escaping (MemoryGalleryItem, CGFloat) -> AnyView,
         onOpenMonth: @escaping (Int, Int) -> Void, assetURLs: @escaping (WallpaperID) async -> [URL],
         thumbnailURL: @escaping (WallpaperID) async -> URL?, assetVersion: Int = 0) {
        groups = AnnualBentoSelection.groups(items)
        self.artwork = artwork
        self.onOpenMonth = onOpenMonth
        self.assetURLs = assetURLs
        self.thumbnailURL = thumbnailURL
        self.assetVersion = assetVersion
    }

    private var displayItems: [MemoryGalleryItem] {
        groups.compactMap { group in
            guard let first = group.first else { return nil }
            return resolvedVersion == assetVersion ? resolved[first.id] ?? first : first
        }
    }

    var body: some View {
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("年度留影")
                            .font(.headline)
                        Text("\(displayItems.count) 个月")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("年度留影")
                            .font(.headline)
                        Spacer(minLength: 8)
                        Text("\(displayItems.count) 个月")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if dynamicTypeSize >= .xxLarge || availableWidth < 400 {
                    singleColumn(width: availableWidth)
                } else {
                    bentoRows(width: availableWidth)
                }

                Text("每个有记录的月份最多显示一张本机图片。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { updateAvailableWidth(proxy.size.width) }
                        .onChange(of: proxy.size.width) { _, width in
                            updateAvailableWidth(width)
                        }
                }
            }
            .task(id: TaskIdentity(groups: groups, assetVersion: assetVersion)) {
                await resolveImages()
            }
        }
    }

    private struct TaskIdentity: Equatable {
        let groups: [[MemoryGalleryItem]]
        let assetVersion: Int
    }

    private func resolveImages() async {
        resolved = [:]
        readable = []
        colors = [:]
        resolvedVersion = assetVersion
        for group in groups {
            guard let first = group.first else { continue }
            guard let item = await AnnualBentoSelection.firstReadable(
                in: group,
                assetURLs: assetURLs,
                isReadable: { await AnnualBentoImageCache.shared.readable($0) }
            ) else {
                if Task.isCancelled { return }
                continue
            }
            guard !Task.isCancelled else { return }
            resolved[first.id] = item
            readable.insert(item.id)
            if let url = await thumbnailURL(item.wallpaperID),
               let color = await AnnualBentoImageCache.shared.color(for: item.wallpaperID, thumbnail: url) {
                if Task.isCancelled { return }
                colors[item.id] = color
            }
        }
    }

    @ViewBuilder
    private func photo(_ item: MemoryGalleryItem, width: CGFloat) -> some View {
        if available.contains(item.id) {
            artwork(item, min(max(width * 2, 240), 1_200))
        } else {
            Color.secondary.opacity(0.08)
        }
    }

    @ViewBuilder
    private func monthLabel(_ item: MemoryGalleryItem) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(markerColor(for: item))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(monthTitle(for: item))
        }
    }

    private func markerColor(for item: MemoryGalleryItem) -> Color {
        guard resolvedVersion == assetVersion, let color = colors[item.id],
              color.usable(inDarkMode: colorScheme == .dark, increasedContrast: contrast == .increased) else {
            return .secondary
        }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }

    private func updateAvailableWidth(_ width: CGFloat) {
        guard width > 0, abs(availableWidth - width) > 0.5 else { return }
        availableWidth = width
    }

    private func rowGroups(for itemCount: Int, width: CGFloat) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var index = 0
        while index < itemCount {
            let remaining = itemCount - index
            let rowSize = remaining == 4 ? 2 : min(width < 680 ? 2 : 3, remaining)
            groups.append(index..<(index + rowSize))
            index += rowSize
        }
        return groups
    }

    private func bentoRows(width: CGFloat) -> some View {
        let groups = rowGroups(for: displayItems.count, width: width)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { rowIndex, indices in
                bentoRow(indices: indices, rowIndex: rowIndex, width: width)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func singleColumn(width: CGFloat) -> some View {
        let cardWidth = min(width, 760)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(displayItems) { item in
                accessibilityCard(item: item, width: cardWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func bentoRow(indices: Range<Int>, rowIndex: Int, width: CGFloat) -> some View {
        switch indices.count {
        case 1:
            accessibilityCard(item: displayItems[indices.lowerBound], width: min(width, 760))
        case 2:
            let cardWidth = (width - 12) / 2
            HStack(alignment: .top, spacing: 12) {
                ForEach(displayItems[indices]) { item in
                    galleryCard(item: item, width: cardWidth, isProminent: true)
                }
            }
        case 3:
            trioRow(indices: indices, rowIndex: rowIndex, width: width)
        default:
            EmptyView()
        }
    }

    private func trioRow(indices: Range<Int>, rowIndex: Int, width: CGFloat) -> some View {
        let spacing: CGFloat = 12
        let prominentOnLeading = rowIndex.isMultiple(of: 2)
        // The smaller column has a second caption and one more gap. Reserve
        // that space when balancing the 16:9 photos, not below the large card.
        let usableWidth = width - spacing
        let supportWidth = (usableWidth - (captionHeight + spacing) * 16 / 9) / 3
        let prominentWidth = usableWidth - supportWidth
        let firstSupport = prominentOnLeading ? indices.lowerBound + 1 : indices.lowerBound
        let secondSupport = prominentOnLeading ? indices.lowerBound + 2 : indices.lowerBound + 1
        let prominentIndex = prominentOnLeading ? indices.lowerBound : indices.lowerBound + 2

        return HStack(alignment: .top, spacing: spacing) {
            if prominentOnLeading {
                galleryCard(item: displayItems[prominentIndex], width: prominentWidth, isProminent: true)
                VStack(spacing: spacing) {
                    galleryCard(item: displayItems[firstSupport], width: supportWidth, isProminent: false)
                    galleryCard(item: displayItems[secondSupport], width: supportWidth, isProminent: false)
                }
            } else {
                VStack(spacing: spacing) {
                    galleryCard(item: displayItems[firstSupport], width: supportWidth, isProminent: false)
                    galleryCard(item: displayItems[secondSupport], width: supportWidth, isProminent: false)
                }
                galleryCard(item: displayItems[prominentIndex], width: prominentWidth, isProminent: true)
            }
        }
    }

    private func accessibilityCard(item: MemoryGalleryItem, width: CGFloat) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let imageHeight = min(max(width * 9 / 16, 180), 520)
        return Button {
            if let occurrenceID = item.occurrenceID {
                onOpenMonth(occurrenceID.localDate.year, occurrenceID.localDate.month)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                photo(item, width: width)
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    monthLabel(item)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if available.contains(item.id) {
                        galleryTitle(for: item)
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("\(observedDayCount(for: item)) 个记录日")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .frame(width: width, alignment: .topLeading)
            .overlay {
                if contrast == .increased {
                    cardShape.strokeBorder(.secondary, lineWidth: 1)
                }
            }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("打开这一月的日期记录"))
        .modifier(AnnualCardAnchor(anchor: item.annualAnchor))
        .frame(width: width, alignment: .leading)
    }

    @ScaledMetric(relativeTo: .body) private var captionHeight: CGFloat = 100

    private func galleryCard(
        item: MemoryGalleryItem,
        width: CGFloat,
        isProminent: Bool
    ) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let imageHeight = width * 9 / 16
        let height = imageHeight + captionHeight
        return Button {
            if let occurrenceID = item.occurrenceID {
                onOpenMonth(occurrenceID.localDate.year, occurrenceID.localDate.month)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                photo(item, width: width)
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    monthLabel(item)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if available.contains(item.id) {
                        galleryTitle(for: item)
                            .font(isProminent ? .headline : .subheadline.weight(.medium))
                            .lineLimit(isProminent ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                    Text("\(observedDayCount(for: item)) 个记录日")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .overlay {
                if contrast == .increased {
                    cardShape.strokeBorder(.secondary, lineWidth: 1)
                }
            }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("打开这一月的日期记录"))
        .modifier(AnnualCardAnchor(anchor: item.annualAnchor))
        .frame(width: width, height: height)
    }


    @ViewBuilder
    private func galleryTitle(for item: MemoryGalleryItem) -> some View {
        if let title = item.title {
            Text(verbatim: title)
        } else {
            Text("未命名图片")
        }
    }

    private func monthTitle(for item: MemoryGalleryItem) -> String {
        guard let sourceDate = item.occurrenceID?.localDate else {
            return item.dateText
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        var components = DateComponents()
        components.year = sourceDate.year
        components.month = sourceDate.month
        components.day = 1
        guard let date = calendar.date(from: components) else {
            return "\(sourceDate.year)-\(sourceDate.month)"
        }

        return date.formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
                .year().month(.wide).locale(locale)
        )
    }

    private func observedDayCount(for item: MemoryGalleryItem) -> Int {
        guard let date = item.occurrenceID?.localDate,
              let group = groups.first(where: {
                  $0.first?.occurrenceID?.localDate.year == date.year
                      && $0.first?.occurrenceID?.localDate.month == date.month
              }) else { return 0 }
        return Set(group.compactMap { $0.occurrenceID?.localDate }).count
    }

}

private struct AnnualBentoPreview: View {
    private let items: [MemoryGalleryItem]

    init() {
        items = (1...12).map { month in
            let date = LocalDate(year: 2025, month: month, day: min(month, 28))!
            let occurrenceID = OccurrenceKey(source: .bing, market: .zhCN, localDate: date)
            return MemoryGalleryItem(
                id: occurrenceID.description,
                occurrenceID: occurrenceID,
                wallpaperID: WallpaperID(source: .bing, sourceImageID: "annual-preview-\(month)"),
                dateText: date.iso8601,
                title: "Synthetic month \(month)",
                sourceText: "Bing",
                isFavorite: month.isMultiple(of: 3)
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach([1, 2, 3, 4, 12], id: \.self) { count in
                    AnnualBentoGalleryView(
                        items: Array(items.prefix(count)),
                        artwork: { item, _ in
                            let color = item.occurrenceID.map {
                                Color(hue: Double($0.localDate.month) / 12, saturation: 0.55, brightness: 0.72)
                            } ?? Color.primary.opacity(0.08)
                            return AnyView(
                                LinearGradient(colors: [color, color.opacity(0.45), .black.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                        },
                        onOpenMonth: { _, _ in },
                        assetURLs: { _ in [] },
                        thumbnailURL: { _ in nil }
                    )
                }
            }
            .padding(20)
        }
        .frame(width: 720, height: 1_200)
    }
}

#Preview("Annual Bento matrix · light") {
    AnnualBentoPreview().preferredColorScheme(.light)
}

#Preview("Annual Bento matrix · dark") {
    AnnualBentoPreview().preferredColorScheme(.dark)
}
