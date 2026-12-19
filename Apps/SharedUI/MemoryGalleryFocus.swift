import CoreGraphics

/// Geometry shared by carousel placement, snapping and visual focus.
enum MemoryGalleryFocus {
    struct WindowTrack: Equatable {
        let leadingMargin: CGFloat
        let trailingMargin: CGFloat
        let snapOrigin: CGFloat
    }

    /// The scroll viewport already excludes the space occupied by side navigation.
    static func windowTrack(viewportWidth: CGFloat, stride: CGFloat, centerShift: CGFloat) -> WindowTrack {
        let baseMargin = (viewportWidth - stride) / 2
        let leading = baseMargin + centerShift
        return WindowTrack(
            leadingMargin: max(0, leading),
            trailingMargin: max(0, baseMargin - centerShift),
            snapOrigin: max(0, -leading)
        )
    }

    static func nearestIndex(offset: CGFloat, stride: CGFloat, count: Int) -> Int {
        guard count > 1, offset.isFinite, stride > 0 else { return 0 }
        return Int(min(CGFloat(count - 1), max(0, (offset / stride).rounded())))
    }
    static func values(
        firstCardMinX: CGFloat,
        focusCenterX: CGFloat,
        cardWidth: CGFloat,
        spacing: CGFloat,
        orderedIDs: [String]
    ) -> [String: CGFloat] {
        guard firstCardMinX.isFinite, focusCenterX.isFinite,
              cardWidth.isFinite, cardWidth > 0, spacing.isFinite else { return [:] }
        let range = max(cardWidth + spacing, 1)
        var result: [String: CGFloat] = [:]
        result.reserveCapacity(orderedIDs.count)
        for (index, id) in orderedIDs.enumerated() {
            let center = cardCenterX(
                firstCardMinX: firstCardMinX,
                index: index,
                cardWidth: cardWidth,
                spacing: spacing
            )
            result[id] = max(0, min(1, 1 - abs(center - focusCenterX) / range))
        }
        return result
    }
    /// Center of an unscaled card's layout target in the viewport coordinate space.
    static func cardCenterX(
        firstCardMinX: CGFloat,
        index: Int,
        cardWidth: CGFloat,
        spacing: CGFloat
    ) -> CGFloat {
        firstCardMinX + cardWidth / 2 + CGFloat(index) * (cardWidth + spacing)
    }

    static func contentWidth(
        viewportWidth: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat
    ) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else { return 0 }
        let insets = normalizedInsets(
            viewportWidth: viewportWidth,
            leadingInset: leadingInset,
            trailingInset: trailingInset
        )
        return viewportWidth - insets.leading - insets.trailing
    }

    static func focusCenterX(
        viewportWidth: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat
    ) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else { return 0 }
        let insets = normalizedInsets(
            viewportWidth: viewportWidth,
            leadingInset: leadingInset,
            trailingInset: trailingInset
        )
        return insets.leading + (viewportWidth - insets.leading - insets.trailing) / 2
    }

    /// Symmetric scroll-content padding lets either edge card reach the viewport center.
    static func centeringMargin(contentWidth: CGFloat, itemWidth: CGFloat) -> CGFloat {
        max(0, (contentWidth - itemWidth) / 2)
    }

    private static func normalizedInsets(
        viewportWidth: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat
    ) -> (leading: CGFloat, trailing: CGFloat) {
        let leading = leadingInset.isFinite
            ? min(max(leadingInset, 0), viewportWidth)
            : 0
        let trailing = trailingInset.isFinite
            ? min(max(trailingInset, 0), viewportWidth - leading)
            : 0
        return (leading, trailing)
    }
}

/// Sizes cards against gallery width and the enclosing vertical viewport,
/// while accounting for focus scaling when calculating neighboring peeks.
enum MemoryGalleryLayout {
    static let shadowRadius: CGFloat = 10
    static let shadowOffset: CGFloat = 4
    // Leave room for the full falloff on either edge, including flipped render contexts.
    static let verticalInset = 2 * shadowRadius + abs(shadowOffset)
    static let minimumCardScale: CGFloat = 0.8

    static func cardSpacing(cardWidth: CGFloat, reduceMotion: Bool = false) -> CGFloat {
        // The scaled artwork leaves half its lost width on the edge facing
        // the focused card. Subtract that space from the layout gap.
        let gap: CGFloat = 8
        return reduceMotion ? gap : gap - cardWidth * (1 - minimumCardScale) / 2
    }

    private static let wideViewportThreshold: CGFloat = 560
    private static let compactCardFraction: CGFloat = 0.7
    private static let wideCardFraction: CGFloat = 0.6
    private static let maximumCardWidth: CGFloat = 760

    static func captionBelow(width: CGFloat, height: CGFloat?, photoHeight: CGFloat,
                             captionHeight: CGFloat, accessibility: Bool) -> Bool {
        guard !accessibility, !isCompact(viewportWidth: width), let height else { return true }
        return height >= photoHeight + 2 * verticalInset + captionHeight + 12
    }

    static func isCompact(viewportWidth: CGFloat) -> Bool {
        viewportWidth < wideViewportThreshold
    }

    static func cardWidth(
        viewportWidth: CGFloat,
        viewportHeight: CGFloat? = nil,
        compactMobile: Bool = false
    ) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0 else { return 0 }
        let fraction = viewportWidth >= wideViewportThreshold
            ? wideCardFraction
            : (compactMobile ? 0.82 : compactCardFraction)
        let width = min(viewportWidth * fraction, maximumCardWidth)
        guard let viewportHeight, viewportHeight.isFinite, viewportHeight > 0 else {
            return width
        }
        let availableHeight = max(0, viewportHeight - 2 * verticalInset)
        return min(width, availableHeight * 16 / 9)
    }


    /// Visible edge sliver of a neighboring card after its minimum focus scale.
    static func visibleNeighborPeek(
        viewportWidth: CGFloat,
        cardWidth: CGFloat,
        spacing: CGFloat? = nil
    ) -> CGFloat {
        guard viewportWidth.isFinite, viewportWidth > 0,
              cardWidth.isFinite, cardWidth > 0 else { return 0 }
        let spacing = spacing ?? cardSpacing(cardWidth: cardWidth)
        let neighborStart = viewportWidth / 2 + cardWidth + spacing
            - cardWidth * minimumCardScale / 2
        return max(0, viewportWidth - neighborStart)
    }
}
