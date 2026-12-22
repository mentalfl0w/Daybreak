import AppKit
import DaybreakCore
import SwiftUI

struct LibrarySearchResultsView: View {
    let model: LibraryModel
    let onSelect: () -> Void

    @Environment(\.locale) private var locale

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    var body: some View {
        switch model.searchState {
        case .idle:
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("搜索标题、故事和日期")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 220)
        case .ready:
            if model.searchResults.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.searchResultGroups) { group in
                        LibrarySearchResultGroupView(
                            model: model,
                            group: group,
                            query: query,
                            onSelect: onSelect
                        )
                    }
                }
                .frame(maxWidth: 900, alignment: .leading)
            }
        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.magnifyingglass")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("没有找到结果")
                .font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }
}

private struct LibrarySearchResultGroupView: View {
    let model: LibraryModel
    let group: LibrarySearchResultGroup
    let query: String
    let onSelect: () -> Void

    @State private var image: NSImage?
    @Environment(\.daybreakLibraryActive) private var isActive

    private var representative: TimelineSearchResult? { group.results.first }

    private var title: String {
        representative?.wallpaper?.canonicalTitle
            ?? representative?.metadata?.title
            ?? group.wallpaperID.sourceImageID
    }

    private var copyright: String? {
        representative?.wallpaper?.copyright
            ?? representative?.metadata?.copyright
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                thumbnail

                VStack(alignment: .leading, spacing: 5) {
                    highlightedText(title, query: query)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                    if let copyright, !copyright.isEmpty {
                        Text(verbatim: copyright)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForEach(group.results) { result in
                LibrarySearchOccurrenceRow(
                    model: model,
                    result: result,
                    query: query,
                    onSelect: onSelect
                )
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .task(id: "\(group.wallpaperID)|\(isActive)") {
            guard !Task.isCancelled else { return }
            image = nil
            guard isActive else { return }
            let loaded = await model.searchThumbnail(for: group.wallpaperID)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    private var thumbnail: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle()
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.10))
                    Image(systemName: "photo")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 148, height: 98)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct LibrarySearchOccurrenceRow: View {
    let model: LibraryModel
    let result: TimelineSearchResult
    let query: String
    let onSelect: () -> Void

    @Environment(\.locale) private var locale

    private var dateText: String { result.occurrence.localDate.iso8601 }

    private var marketName: String {
        LocalePresentation.marketName(for: result.occurrence.market, in: locale)
    }

    private var matchLines: [LibrarySearchMatchLine] {
        var lines: [LibrarySearchMatchLine] = []
        let fields = result.matchedFields
        let story = result.storyMatch?.story

        func append(_ id: String, _ label: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            lines.append(LibrarySearchMatchLine(id: id, label: label, value: value))
        }

        if fields.contains(.metadataTitle) {
            append("metadataTitle", "标题匹配", result.metadata?.title)
        }
        if fields.contains(.wallpaperTitle) {
            append("wallpaperTitle", "标题匹配", result.wallpaper?.canonicalTitle)
        }
        if fields.contains(.storyTitle) {
            append("storyTitle", "故事标题匹配", story?.title)
        }
        if fields.contains(.storyHeadline) {
            append("storyHeadline", "故事标题匹配", story?.headline)
        }
        if fields.contains(.storyBody), let body = story?.body {
            append("storyBody", "故事正文匹配", storyExcerpt(body, query: query))
        }
        if fields.contains(.storyQuickFact) {
            append("storyQuickFact", "要点匹配", story?.quickFact)
        }
        if fields.contains(.metadataCopyright) {
            append("metadataCopyright", "署名匹配", result.metadata?.copyright)
        }
        if fields.contains(.wallpaperCopyright) {
            append("wallpaperCopyright", "署名匹配", result.wallpaper?.copyright)
        }
        if fields.contains(.storyCopyright) {
            append("storyCopyright", "署名匹配", story?.copyright)
        }
        if fields.contains(.localDate) {
            append("localDate", "日期匹配", dateText)
        }
        if fields.contains(.market) {
            append(
                "market",
                "地区匹配",
                "\(marketName) (\(result.occurrence.market.rawValue))"
            )
        }
        return lines
    }

    private var accessibilityLabel: String {
        let fragments = [dateText, marketName] + matchLines.map {
            "\(MacLocalizedString.resolve(String.LocalizationValue(stringLiteral: $0.label), locale: locale))：\($0.value)"
        }
        return LocalePresentation.joined(fragments, in: locale)
    }

    var body: some View {
        Button {
            onSelect()
            Task {
                await model.reveal(
                    key: result.occurrence.id,
                    wallpaperID: result.occurrence.wallpaperID
                )
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    highlightedText(dateText, query: query)
                        .font(.caption.monospacedDigit())
                    Text("·")
                        .foregroundStyle(.tertiary)
                    highlightedText("\(marketName) (\(result.occurrence.market.rawValue))", query: query)
                        .font(.caption)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                if !matchLines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(matchLines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(LocalizedStringKey(line.label))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                                highlightedText(line.value, query: query)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(line.id == "storyBody" ? 3 : 2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("打开这一天的图片和介绍")
    }
}

private struct LibrarySearchMatchLine: Identifiable {
    let id: String
    let label: String
    let value: String
}

private func storyExcerpt(_ body: String, query: String) -> String {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    let match = terms.lazy.compactMap { term in
        body.range(
            of: term,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
    }.first

    guard let match else { return String(body.prefix(180)) }
    let start = body.index(match.lowerBound, offsetBy: -56, limitedBy: body.startIndex) ?? body.startIndex
    let end = body.index(match.upperBound, offsetBy: 100, limitedBy: body.endIndex) ?? body.endIndex
    let prefix = start == body.startIndex ? "" : "…"
    let suffix = end == body.endIndex ? "" : "…"
    return prefix + body[start..<end] + suffix
}

private func highlightedText(_ value: String, query: String) -> Text {
    var attributed = AttributedString(value)
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    for term in terms where !term.isEmpty {
        var searchStart = value.startIndex
        while searchStart < value.endIndex,
              let range = value.range(
                of: term,
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                range: searchStart..<value.endIndex,
                locale: Locale(identifier: "en_US_POSIX")
              ) {
            if let attributedRange = Range(range, in: attributed) {
                attributed[attributedRange].foregroundColor = .accentColor
            }
            searchStart = range.upperBound
        }
    }
    return Text(attributed)
}
