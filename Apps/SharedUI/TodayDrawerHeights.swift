import CoreGraphics
import DaybreakCore
import Foundation
import SwiftUI

/// Only show source text attached to this exact occurrence by the matcher.
enum TodaySourceQuickFact {
    static func text(from match: StoryMatch?, occurrence: WallpaperOccurrence) -> String? {
        guard case .matched(let story, let evidence) = match,
              story.isAvailable,
              story.source == occurrence.source,
              story.source == occurrence.wallpaperID.source,
              story.market == occurrence.market,
              story.date == occurrence.localDate,
              story.associatedWallpaperID == nil || story.associatedWallpaperID == occurrence.wallpaperID,
              evidence != .imageIdentityMarketAndDate || story.associatedWallpaperID == occurrence.wallpaperID,
              let text = story.quickFact,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return text
    }
}

/// The same source label and original text in the compact and full story.
struct TodaySourceQuickFactView: View {
    let text: String
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("来源速览")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Group {
                if compact {
                    Text(verbatim: text)
                        #if os(macOS)
                        .lineLimit(3)
                        #endif
                } else {
                    Text(verbatim: text).textSelection(.enabled)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Both platforms drag up to reveal more. Store the translation, not a sampled
/// height, so a resize during a drag still uses the current window's limits.
struct TodayDrawerHeights {
    let collapsed: CGFloat
    let expanded: CGFloat

    init(summary: CGFloat, preferred: CGFloat, available: CGFloat) {
        collapsed = min(summary, available)
        expanded = min(available, max(collapsed, preferred))
    }

    func height(isExpanded: Bool, translation: CGFloat) -> CGFloat {
        let origin = isExpanded ? expanded : collapsed
        return min(expanded, max(collapsed, origin - translation))
    }

    func settlesExpanded(isExpanded: Bool, predictedTranslation: CGFloat) -> Bool {
        // In a very short window the two stops can coincide. Expanding still
        // moves the summary into the scroll view and exposes the actions.
        if collapsed == expanded { return predictedTranslation < 0 }
        let projected = height(isExpanded: isExpanded, translation: predictedTranslation)
        return projected >= (collapsed + expanded) / 2
    }
}
