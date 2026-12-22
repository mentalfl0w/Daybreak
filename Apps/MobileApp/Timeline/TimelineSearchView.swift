import DaybreakCore
import Foundation
import SwiftUI

@MainActor
struct TimelineSearchView: View {
    let model: TimelineModel
    let onOpenOccurrence: (OccurrenceKey, WallpaperID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @FocusState private var searchFieldFocused: Bool
    @Binding var query: String
    @Binding var searchesAllMarkets: Bool
    @Binding var favoritesOnly: Bool
    @Binding var year: Int?
    @Binding var selectedHitID: WallpaperID?
    @State private var retryToken = 0
    @State private var groups: [TimelineSearchGroup] = []
    @State private var resultsRequest: TimelineSearchRequest?
    @State private var failedRequest: TimelineSearchRequest?

    private var request: TimelineSearchRequest {
        TimelineSearchRequest(
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            market: model.market,
            isAllMarkets: searchesAllMarkets,
            favoritesOnly: favoritesOnly,
            year: year,
            snapshotRevision: model.searchSnapshotRevision,
            isReady: model.hasLoadedOnce,
            retryToken: retryToken
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            searchScope
            Divider()
            searchContent
        }
        .navigationTitle("搜索", locale: locale)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    dismiss()
                }
            }
        }
        .task(id: request) {
            await search(request)
        }
        .onAppear {
            searchFieldFocused = selectedHitID == nil
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("搜索标题、故事和日期", text: $query)
                .frame(minHeight: 44)
                .onChange(of: query) { _, _ in selectedHitID = nil }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFieldFocused)
                .accessibilityIdentifier("timeline.search.field")

            if !query.isEmpty {
                Button {
                    query = ""
                    searchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("清除搜索"))
                .accessibilityIdentifier("timeline.search.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            Color(uiColor: .secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var searchScope: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                marketScopeMenu
                Spacer(minLength: 8)
                favoritesToggle
                yearScope
            }

            VStack(alignment: .leading, spacing: 8) {
                marketScopeMenu
                favoritesToggle
                yearScope
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var marketScopeMenu: some View {
        Menu {
            Button {
                searchesAllMarkets = false
            } label: {
                if searchesAllMarkets {
                    Text("当前地区")
                } else {
                    Label("当前地区", systemImage: "checkmark")
                }
            }

            Button {
                searchesAllMarkets = true
            } label: {
                if searchesAllMarkets {
                    Label("全部地区", systemImage: "checkmark")
                } else {
                    Text("全部地区")
                }
            }
        } label: {
            Label(
                searchesAllMarkets ? "全部地区" : "当前地区",
                systemImage: "globe"
            )
            .font(.subheadline.weight(.medium))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("timeline.search.marketScope")
    }

    private var yearScope: some View {
        Menu {
            Button("所有年份") { year = nil }
            ForEach(Array(model.browsableYears.reversed()), id: \.self) { value in
                Button(String(value)) { year = value }
            }
        } label: {
            Label(year.map(String.init) ?? MobileLocalizedString.resolve("所有年份", locale: locale), systemImage: "calendar")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("来源年份"))
    }

    private var favoritesToggle: some View {
        Toggle("仅收藏", isOn: $favoritesOnly)
            .tint(.daybreakActionTint)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("timeline.search.favoritesOnly")
    }

    @ViewBuilder
    private var searchContent: some View {
        if !model.hasLoadedOnce {
            if model.loadState == .failed {
                TimelineStateCard(
                    systemImage: "externaldrive.badge.exclamationmark",
                    title: Text("无法读取本地时光"),
                    message: Text("暂时无法读取本地记录。已保存的照片仍在，请稍后重试。"),
                    actionTitle: Text("重试"),
                    action: {
                        Task {
                            await model.load()
                        }
                    }
                )
                .padding(16)
            } else {
                ProgressView("正在读取本地时光")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if request.query.isEmpty {
            emptyQueryState
        } else if failedRequest == request {
            searchFailureState
        } else if resultsRequest != request {
            ProgressView("正在搜索")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            noResultsState
        } else {
            resultsList
        }
    }

    private var emptyQueryState: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("搜索标题、故事和日期")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var noResultsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("没有找到结果")
                .font(.headline)
            Text("换个关键词，或调整地区和收藏筛选。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var searchFailureState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("操作未完成")
                .font(.headline)
            Button("重试") {
                retryToken &+= 1
            }
            .buttonStyle(.bordered)
            .tint(.daybreakActionTint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(groups) { group in
                    TimelineSearchWallpaperGroupView(
                        group: group,
                        query: request.query,
                        onOpenOccurrence: { key, wallpaperID in
                            selectedHitID = wallpaperID
                            model.activeViewerCollection = groups.compactMap { group in
                                let result = group.results.first { $0.occurrence.id == key && $0.occurrence.wallpaperID == wallpaperID }
                                    ?? group.results.first
                                guard let result else { return nil }
                                let occurrence = result.occurrence
                                let alternatives = group.results.map { result in
                                    MemoryGalleryOccurrence(
                                        id: result.occurrence.id,
                                        dateText: TimelinePresentation.fullDate(result.occurrence.localDate, locale: locale, timeZone: model.timeZone),
                                        sourceText: TimelinePresentation.marketShortName(for: result.occurrence.market, in: locale),
                                        title: result.metadata?.title ?? result.wallpaper?.canonicalTitle
                                    )
                                }
                                return MemoryGalleryItem(
                                    id: group.wallpaperID.description,
                                    occurrenceID: occurrence.id,
                                    wallpaperID: occurrence.wallpaperID,
                                    dateText: TimelinePresentation.fullDate(occurrence.localDate, locale: locale, timeZone: model.timeZone),
                                    title: result.metadata?.title ?? result.wallpaper?.canonicalTitle,
                                    sourceText: TimelinePresentation.marketShortName(for: occurrence.market, in: locale),
                                    isFavorite: model.isFavorite(occurrence.wallpaperID),
                                    occurrences: alternatives
                                )
                            }
                            onOpenOccurrence(key, wallpaperID)
                        }
                    )
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollPosition(id: $selectedHitID, anchor: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func search(_ request: TimelineSearchRequest) async {
        groups = []
        resultsRequest = nil
        failedRequest = nil

        guard request.isReady, !request.query.isEmpty else {
            resultsRequest = request
            return
        }

        do {
            try await Task.sleep(for: .milliseconds(280))
            try Task.checkCancellation()
            let found = try await model.search(query: request.query, scope: request.scope)
            try Task.checkCancellation()
            guard request == self.request else { return }
            groups = Self.group(found)
            if let selectedHitID, !groups.contains(where: { $0.id == selectedHitID }) {
                self.selectedHitID = nil
            }
            resultsRequest = request
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, request == self.request else { return }
            failedRequest = request
        }
    }

    private static func group(_ results: [TimelineSearchResult]) -> [TimelineSearchGroup] {
        var positions: [WallpaperID: Int] = [:]
        var groups: [TimelineSearchGroup] = []
        groups.reserveCapacity(results.count)

        for result in results {
            let wallpaperID = result.occurrence.wallpaperID
            if let position = positions[wallpaperID] {
                groups[position].results.append(result)
            } else {
                positions[wallpaperID] = groups.count
                groups.append(TimelineSearchGroup(wallpaperID: wallpaperID, results: [result]))
            }
        }
        return groups
    }
}

private struct TimelineSearchRequest: Hashable {
    let query: String
    let market: Market
    let isAllMarkets: Bool
    let favoritesOnly: Bool
    let year: Int?
    let snapshotRevision: Int
    let isReady: Bool
    let retryToken: Int

    var scope: TimelineSearchScope {
        TimelineSearchScope(
            markets: isAllMarkets ? [] : [market],
            favoritesOnly: favoritesOnly,
            year: year
        )
    }
}

private struct TimelineSearchGroup: Identifiable {
    let wallpaperID: WallpaperID
    var results: [TimelineSearchResult]

    var id: WallpaperID { wallpaperID }
}

@MainActor
private struct TimelineSearchWallpaperGroupView: View {
    let group: TimelineSearchGroup
    let query: String
    let onOpenOccurrence: (OccurrenceKey, WallpaperID) -> Void

    @Environment(\.locale) private var locale

    private var firstResult: TimelineSearchResult? { group.results.first }

    private var title: String? {
        guard let firstResult else { return nil }
        let fields = firstResult.matchedFields
        if fields.contains(.metadataTitle), let title = firstResult.metadata?.title {
            return title
        }
        if fields.contains(.wallpaperTitle), let title = firstResult.wallpaper?.canonicalTitle {
            return title
        }
        return firstResult.metadata?.title ?? firstResult.wallpaper?.canonicalTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                TimelineThumbnailView(
                    wallpaperID: group.wallpaperID,
                    maxPixelSize: 200,
                    allowNonTimelineSection: true
                )
                .frame(width: 76, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(verbatim: title ?? MobileLocalizedString.resolve("未保存标题", locale: locale))
                    .font(.headline)
                    .foregroundStyle(title == nil ? .secondary : .primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(12)

            ForEach(group.results) { result in
                Divider()
                TimelineSearchOccurrenceView(
                    result: result,
                    query: query,
                    onOpen: {
                        onOpenOccurrence(result.occurrence.id, result.occurrence.wallpaperID)
                    }
                )
            }
        }
        .background(
            Color(uiColor: .secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private struct TimelineSearchOccurrenceView: View {
    let result: TimelineSearchResult
    let query: String
    let onOpen: () -> Void

    @Environment(\.locale) private var locale
    @Environment(TimelineModel.self) private var model

    private var fields: Set<TimelineSearchField> { result.matchedFields }

    private var dateText: String {
        if fields.contains(.localDate) {
            return result.occurrence.localDate.iso8601
        }
        let timeZone = BingMarketProfile.profile(for: result.occurrence.market)?.timeZone
            ?? model.timeZone
        return TimelinePresentation.shortDate(
            result.occurrence.localDate,
            locale: locale,
            timeZone: timeZone
        )
    }

    private var marketText: String {
        let market = result.occurrence.market
        if isMarketMatch {
            return TimelinePresentation.marketName(for: market, in: locale)
        }
        return TimelinePresentation.marketShortName(for: market, in: locale)
    }

    private var isMarketMatch: Bool {
        fields.contains(.market)
    }

    private var matchedAttributions: [String] {
        var candidates: [String?] = []
        if fields.contains(.metadataCopyright) {
            candidates.append(result.metadata?.copyright)
        }
        if fields.contains(.wallpaperCopyright) {
            candidates.append(result.wallpaper?.copyright)
        }
        if fields.contains(.storyCopyright) {
            candidates.append(result.storyMatch?.story?.copyright)
        }

        var seen: Set<String> = []
        return candidates.compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: dateText)
                        .font(.subheadline.weight(fields.contains(.localDate) ? .semibold : .medium))
                        .foregroundStyle(fields.contains(.localDate) ? Color.accentColor : Color.primary)
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: marketText)
                            .font(.caption.weight(isMarketMatch ? .semibold : .regular))
                            .foregroundStyle(isMarketMatch ? Color.accentColor : Color.secondary)
                        if isMarketMatch {
                            Text(verbatim: result.occurrence.market.rawValue)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }

                matchedFieldBadges
                matchingStoryText

                if !matchedAttributions.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(matchedAttributions, id: \.self) { attribution in
                            matchingCopy(attribution)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: TimelinePresentation.marketName(
            for: result.occurrence.market,
            in: locale
        )))
        .accessibilityHint(Text("打开图片与介绍"))
        .accessibilityIdentifier("timeline.search.occurrence.\(result.occurrence.id)")
    }

    @ViewBuilder
    private var matchedFieldBadges: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)],
            alignment: .leading,
            spacing: 6
        ) {
            if fields.contains(.metadataTitle) || fields.contains(.wallpaperTitle) {
                TimelineSearchMatchBadge(title: "标题匹配")
            }
            if fields.contains(.storyTitle) || fields.contains(.storyHeadline) {
                TimelineSearchMatchBadge(title: "故事标题匹配")
            }
            if fields.contains(.storyBody) {
                TimelineSearchMatchBadge(title: "故事正文匹配")
            }
            if fields.contains(.metadataCopyright)
                || fields.contains(.wallpaperCopyright)
                || fields.contains(.storyCopyright) {
                TimelineSearchMatchBadge(title: "署名匹配")
            }
            if fields.contains(.storyQuickFact) {
                TimelineSearchMatchBadge(title: "要点匹配")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var matchingStoryText: some View {
        if let story = result.storyMatch?.story {
            VStack(alignment: .leading, spacing: 4) {
                if fields.contains(.storyTitle), let title = story.title {
                    matchingCopy(title)
                }
                if fields.contains(.storyHeadline), let headline = story.headline,
                   headline != story.title {
                    matchingCopy(headline)
                }
                if fields.contains(.storyQuickFact), let quickFact = story.quickFact {
                    matchingCopy(quickFact)
                }
                if fields.contains(.storyBody), let body = story.body {
                    matchingCopy(body)
                }
            }
        }
    }

    private func matchingCopy(_ copy: String) -> some View {
        Text(verbatim: visibleExcerpt(copy, query: query))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func visibleExcerpt(_ text: String, query: String) -> String {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let options: String.CompareOptions = [
            .caseInsensitive,
            .diacriticInsensitive,
            .widthInsensitive
        ]
        let ranges = terms.compactMap { text.range(of: $0, options: options) }
        guard let match = ranges.min(by: { $0.lowerBound < $1.lowerBound }) else {
            let prefix = String(text.prefix(180))
            return text.count > prefix.count ? prefix + "…" : prefix
        }

        let start = text.index(match.lowerBound, offsetBy: -48, limitedBy: text.startIndex)
            ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: 112, limitedBy: text.endIndex)
            ?? text.endIndex
        let prefix = start == text.startIndex ? "" : "…"
        let suffix = end == text.endIndex ? "" : "…"
        return prefix + String(text[start..<end]) + suffix
    }
}

private struct TimelineSearchMatchBadge: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Color.accentColor.opacity(0.12),
                in: Capsule(style: .continuous)
            )
            .fixedSize(horizontal: true, vertical: false)
    }
}
