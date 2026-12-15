#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

import Foundation
import DaybreakCore
import SwiftUI

enum AnnualBentoSelection {
    static func representativeKeys(
        from candidates: [OccurrenceKey],
        year: Int,
        asOf: LocalDate,
        observedMonths: Set<Int>,
        preferredMarket: Market? = nil
    ) -> [OccurrenceKey] {
        let ordered = candidates.filter { key in
            key.localDate.year == year
                && key.localDate <= asOf
                && observedMonths.contains(key.localDate.month)
        }
        .sorted { lhs, rhs in
            if lhs.localDate != rhs.localDate {
                return lhs.localDate > rhs.localDate
            }
            if let preferredMarket {
                let lhsPreferred = lhs.market == preferredMarket
                let rhsPreferred = rhs.market == preferredMarket
                if lhsPreferred != rhsPreferred {
                    return lhsPreferred
                }
            }
            if lhs.market != rhs.market {
                return lhs.market < rhs.market
            }
            return lhs < rhs
        }

        var months = Set<Int>()
        months.reserveCapacity(min(12, observedMonths.count))
        var representatives: [OccurrenceKey] = []
        representatives.reserveCapacity(min(12, ordered.count))
        for key in ordered where months.insert(key.localDate.month).inserted {
            representatives.append(key)
        }
        return representatives
    }
}

struct AnnualBentoGalleryView: View {
    let items: [MemoryGalleryItem]
    let artwork: (MemoryGalleryItem, CGFloat) -> AnyView
    let onOpenMonth: (Int, Int) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var availableWidth: CGFloat = 320

    @ViewBuilder
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("年度留影")
                            .font(.headline)
                        Text("\(items.count) 个月")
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
                        Text("\(items.count) 个月")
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

                Text("每个有记录的月份各选一张图片。")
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
        }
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
        let groups = rowGroups(for: items.count, width: width)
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
            ForEach(items) { item in
                accessibilityCard(item: item, width: cardWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func bentoRow(indices: Range<Int>, rowIndex: Int, width: CGFloat) -> some View {
        switch indices.count {
        case 1:
            accessibilityCard(item: items[indices.lowerBound], width: min(width, 760))
        case 2:
            let cardWidth = (width - 12) / 2
            HStack(alignment: .top, spacing: 12) {
                ForEach(items[indices]) { item in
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
        let supportWidth = (usableWidth + 2 * photoInset - (captionHeight + spacing) * 16 / 9) / 3
        let prominentWidth = usableWidth - supportWidth
        let firstSupport = prominentOnLeading ? indices.lowerBound + 1 : indices.lowerBound
        let secondSupport = prominentOnLeading ? indices.lowerBound + 2 : indices.lowerBound + 1
        let prominentIndex = prominentOnLeading ? indices.lowerBound : indices.lowerBound + 2

        return HStack(alignment: .top, spacing: spacing) {
            if prominentOnLeading {
                galleryCard(item: items[prominentIndex], width: prominentWidth, isProminent: true)
                VStack(spacing: spacing) {
                    galleryCard(item: items[firstSupport], width: supportWidth, isProminent: false)
                    galleryCard(item: items[secondSupport], width: supportWidth, isProminent: false)
                }
            } else {
                VStack(spacing: spacing) {
                    galleryCard(item: items[firstSupport], width: supportWidth, isProminent: false)
                    galleryCard(item: items[secondSupport], width: supportWidth, isProminent: false)
                }
                galleryCard(item: items[prominentIndex], width: prominentWidth, isProminent: true)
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
                artwork(item, min(max(width * 2, 240), 1_200))
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                    .padding(photoInset)
                VStack(alignment: .leading, spacing: 5) {
                    Text(monthTitle(for: item))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    galleryTitle(for: item)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(details(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
            .frame(width: width, alignment: .topLeading)
            .background(.quaternary.opacity(0.4), in: cardShape)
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
        .frame(width: width, alignment: .leading)
    }

    private let photoInset: CGFloat = 8
    @ScaledMetric(relativeTo: .body) private var captionHeight: CGFloat = 100

    private func galleryCard(
        item: MemoryGalleryItem,
        width: CGFloat,
        isProminent: Bool
    ) -> some View {
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let imageHeight = (width - 2 * photoInset) * 9 / 16
        let height = imageHeight + captionHeight
        return Button {
            if let occurrenceID = item.occurrenceID {
                onOpenMonth(occurrenceID.localDate.year, occurrenceID.localDate.month)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                artwork(item, min(max(width * 2, 240), 1_200))
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(photoInset)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(monthTitle(for: item))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    galleryTitle(for: item)
                        .font(isProminent ? .headline : .subheadline.weight(.medium))
                        .lineLimit(isProminent ? 2 : 1)
                        .multilineTextAlignment(.leading)
                    Text(details(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .background(.quaternary.opacity(0.4), in: cardShape)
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

    private func details(for item: MemoryGalleryItem) -> String { item.dateText }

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
                        onOpenMonth: { _, _ in }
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
