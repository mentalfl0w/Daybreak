import CoreGraphics
import Testing

#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

struct MemoryGalleryFocusTests {
    @Test func captionsAvoidCoveringWidePhotosUnlessHeightIsConstrained() {
        for width: CGFloat in [759, 760, 761] {
            for height: CGFloat in [499, 500, 501] {
                let photo = MemoryGalleryLayout.cardWidth(viewportWidth: width, viewportHeight: height * 0.64) * 9 / 16
                #expect(MemoryGalleryLayout.captionBelow(width: width, height: height, photoHeight: photo,
                                                        captionHeight: 84, accessibility: false))
            }
        }
        #expect(!MemoryGalleryLayout.captionBelow(width: 920, height: 240, photoHeight: 130, captionHeight: 84, accessibility: false))
        #expect(MemoryGalleryLayout.captionBelow(width: 920, height: 240, photoHeight: 130, captionHeight: 160, accessibility: true))
    }

    @Test func proposedOffsetsSnapToNearestCardAndClampAtEdges() {
        for count in [1, 2, 3, 5, 17, 31] {
            for stride in [CGFloat(201.15), 432.87, 692] {
                #expect(MemoryGalleryFocus.nearestIndex(offset: -80, stride: stride, count: count) == 0)
                #expect(MemoryGalleryFocus.nearestIndex(offset: CGFloat(count) * stride, stride: stride, count: count) == count - 1)
                for index in 0..<count {
                    let offset = CGFloat(index) * stride
                    #expect(MemoryGalleryFocus.nearestIndex(offset: offset - 0.49 * stride, stride: stride, count: count) == index)
                    #expect(MemoryGalleryFocus.nearestIndex(offset: offset + 0.49 * stride, stride: stride, count: count) == index)
                }
            }
        }
    }

    @Test func windowCenterIsReachableAtBothEndsWithSideNavigation() {
        let viewportWidth: CGFloat = 382
        let stride: CGFloat = 195.74
        for count in [1, 2, 3, 5, 17, 31] {
            for shift in [CGFloat(-42), 0, 42] {
                let track = MemoryGalleryFocus.windowTrack(
                    viewportWidth: viewportWidth, stride: stride, centerShift: shift
                )
                let scrollRange = track.leadingMargin + CGFloat(count) * stride
                    + track.trailingMargin - viewportWidth
                let firstCenter = track.leadingMargin + stride / 2
                let lastCenter = firstCenter + CGFloat(count - 1) * stride - scrollRange
                #expect(abs(firstCenter - (viewportWidth / 2 + shift)) < 0.001)
                #expect(abs(lastCenter - firstCenter) < 0.001)
                #expect(abs(scrollRange - CGFloat(count - 1) * stride) < 0.001)
                #expect(track.snapOrigin == 0)
            }
        }
    }

    @Test func snappingKeepsTheFirstTargetWhenLeadingMarginCannotShrinkFurther() {
        let track = MemoryGalleryFocus.windowTrack(viewportWidth: 240, stride: 200, centerShift: -40)
        #expect(track.leadingMargin == 0)
        #expect(track.trailingMargin == 60)
        #expect(track.snapOrigin == 20)
    }

    @Test func firstAndLastCardsUseActualFocusCenter() {
        let ids = ["first", "middle", "last"]
        let first = MemoryGalleryFocus.values(
            firstCardMinX: 260, focusCenterX: 490,
            cardWidth: 460, spacing: 4, orderedIDs: ids
        )
        #expect(first["first"] == 1)
        #expect(first["middle"] == 0)

        let last = MemoryGalleryFocus.values(
            firstCardMinX: 260, focusCenterX: 1_418,
            cardWidth: 460, spacing: 4, orderedIDs: ids
        )
        #expect(last["last"] == 1)
        #expect(last["middle"] == 0)
    }

    @Test func scrollingChangesFocusContinuously() throws {
        let values = MemoryGalleryFocus.values(
            firstCardMinX: 260, focusCenterX: 722,
            cardWidth: 460, spacing: 4, orderedIDs: ["first", "next"]
        )
        let first = try #require(values["first"])
        let next = try #require(values["next"])
        #expect(first > 0 && first < 1)
        #expect(next > 0 && next < 1)
        #expect(abs(first - next) < 0.001)
    }
    @Test func centeredTargetsAndEdgePaddingCoverBoundaryCountsAndSafeAreas() {
        let viewports: [(width: CGFloat, leading: CGFloat, trailing: CGFloat)] = [
            (320, 0, 0),
            (768, 32, 32),
            (846, 0, 0),
            (1_103, 0, 0),
            (1_200, 192, 36),
            (1_568, 0, 628),
            (1_568, 314, 0)
        ]
        let counts = [1, 2, 3, 5, 17, 31]

        for viewport in viewports {
            let contentWidth = MemoryGalleryFocus.contentWidth(
                viewportWidth: viewport.width,
                leadingInset: viewport.leading,
                trailingInset: viewport.trailing
            )
            let focusCenterX = MemoryGalleryFocus.focusCenterX(
                viewportWidth: viewport.width,
                leadingInset: viewport.leading,
                trailingInset: viewport.trailing
            )
            let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: contentWidth)
            let spacing = MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth)
            let margin = MemoryGalleryFocus.centeringMargin(
                contentWidth: contentWidth,
                itemWidth: cardWidth
            )
            #expect(abs(focusCenterX - (viewport.leading + contentWidth / 2)) < 0.01)
            #expect(abs(margin + cardWidth / 2 - contentWidth / 2) < 0.01)

            for count in counts {
                let ids = (0..<count).map(String.init)
                let firstCardMinX = viewport.leading + margin
                let lastCardMinX = viewport.width - viewport.trailing - margin - cardWidth
                    - CGFloat(count - 1) * (cardWidth + spacing)
                #expect(abs(MemoryGalleryFocus.cardCenterX(
                    firstCardMinX: firstCardMinX,
                    index: 0,
                    cardWidth: cardWidth,
                    spacing: spacing
                ) - focusCenterX) < 0.01)
                #expect(abs(MemoryGalleryFocus.cardCenterX(
                    firstCardMinX: lastCardMinX,
                    index: count - 1,
                    cardWidth: cardWidth,
                    spacing: spacing
                ) - focusCenterX) < 0.01)

                for selectedIndex in [0, count / 2, count - 1] {
                    let centeredFirstCardMinX = focusCenterX - cardWidth / 2
                        - CGFloat(selectedIndex) * (cardWidth + spacing)
                    let values = MemoryGalleryFocus.values(
                        firstCardMinX: centeredFirstCardMinX,
                        focusCenterX: focusCenterX,
                        cardWidth: cardWidth,
                        spacing: spacing,
                        orderedIDs: ids
                    )
                    #expect(values.count == count)
                    #expect(abs((values[ids[selectedIndex]] ?? 0) - 1) < 0.001)
                }
            }
        }
    }

    @Test func centeringPaddingUsesMeasuredScrollViewport() {
        let ancestorWidth: CGFloat = 1_147
        let scrollViewportWidth: CGFloat = 688
        let cardWidth: CGFloat = 688
        let actualInset = MemoryGalleryFocus.centeringMargin(
            contentWidth: scrollViewportWidth,
            itemWidth: cardWidth
        )
        let ancestorInset = MemoryGalleryFocus.centeringMargin(
            contentWidth: ancestorWidth,
            itemWidth: cardWidth
        )
        let targetCenter = MemoryGalleryFocus.cardCenterX(
            firstCardMinX: actualInset,
            index: 0,
            cardWidth: cardWidth,
            spacing: 0
        )

        #expect(actualInset == 0)
        #expect(ancestorInset == 229.5)
        #expect(targetCenter == scrollViewportWidth / 2)
    }

    @Test func targetGeometrySurvivesTwentyResizeRoundTrips() {
        let viewports: [(width: CGFloat, leading: CGFloat, trailing: CGFloat)] = [
            (320, 0, 0),
            (390, 15, 0),
            (768, 32, 32),
            (1_200, 192, 36),
            (1_568, 0, 628),
            (1_568, 314, 0)
        ]
        let roundTrip = viewports + Array(viewports.reversed())
        let ids = (0..<31).map(String.init)
        let selectedIndex = 17
        let selectedID = ids[selectedIndex]

        for _ in 0..<20 {
            for viewport in roundTrip {
                let contentWidth = MemoryGalleryFocus.contentWidth(
                    viewportWidth: viewport.width,
                    leadingInset: viewport.leading,
                    trailingInset: viewport.trailing
                )
                let focusCenterX = MemoryGalleryFocus.focusCenterX(
                    viewportWidth: viewport.width,
                    leadingInset: viewport.leading,
                    trailingInset: viewport.trailing
                )
                let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: contentWidth)
                let spacing = MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth)
                let firstCardMinX = focusCenterX - cardWidth / 2
                    - CGFloat(selectedIndex) * (cardWidth + spacing)
                let values = MemoryGalleryFocus.values(
                    firstCardMinX: firstCardMinX,
                    focusCenterX: focusCenterX,
                    cardWidth: cardWidth,
                    spacing: spacing,
                    orderedIDs: ids
                )

                #expect(abs((values[selectedID] ?? 0) - 1) < 0.001)
            }
        }
    }

    @Test func visualScaleDoesNotChangeLayoutTargetCenter() {
        let viewportWidth: CGFloat = 768
        let focusCenterX = viewportWidth / 2
        let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: viewportWidth)
        let spacing = MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth)
        let selectedIndex = 1
        let firstCardMinX = focusCenterX - cardWidth / 2
            - CGFloat(selectedIndex) * (cardWidth + spacing)
        let ids = ["before", "selected", "after"]
        let targetCenterX = MemoryGalleryFocus.cardCenterX(
            firstCardMinX: firstCardMinX,
            index: selectedIndex,
            cardWidth: cardWidth,
            spacing: spacing
        )

        for scale in [MemoryGalleryLayout.minimumCardScale, 0.9, 1] {
            let renderedFrame = CGRect(
                x: targetCenterX - cardWidth * scale / 2,
                y: 0,
                width: cardWidth * scale,
                height: 100
            )
            #expect(abs(renderedFrame.midX - targetCenterX) < 0.001)
            #expect(abs(targetCenterX - focusCenterX) < 0.001)
            let values = MemoryGalleryFocus.values(
                firstCardMinX: firstCardMinX,
                focusCenterX: focusCenterX,
                cardWidth: cardWidth,
                spacing: spacing,
                orderedIDs: ids
            )
            #expect(abs((values["selected"] ?? 0) - 1) < 0.001)
        }
    }

    @Test func resizeAndSingleCardDoNotRequireSyntheticNeighbors() {
        let values = MemoryGalleryFocus.values(
            firstCardMinX: 70, focusCenterX: 300,
            cardWidth: 460, spacing: 4, orderedIDs: ["only"]
        )
        #expect(values == ["only": 1])
        #expect(MemoryGalleryFocus.values(
            firstCardMinX: 0, focusCenterX: 0,
            cardWidth: 0, spacing: 4, orderedIDs: ["only"]
        ).isEmpty)
    }
    @Test func centeredCardsFitCompactAndWideViewports() {
        let layouts: [(viewport: CGFloat, card: CGFloat)] = [
            (320, 224),
            (390, 273),
            (768, 460.8)
        ]

        for layout in layouts {
            let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: layout.viewport)
            let margin = MemoryGalleryFocus.centeringMargin(contentWidth: layout.viewport, itemWidth: cardWidth)
            #expect(abs(cardWidth - layout.card) < 0.01)
            #expect(abs(margin + cardWidth / 2 - layout.viewport / 2) < 0.01)
        }
    }

    @Test func compactMobileCardsGrowButKeepNeighborPeeks() {
        for viewport in [CGFloat(240), 320, 382, 559] {
            let width = MemoryGalleryLayout.cardWidth(viewportWidth: viewport, compactMobile: true)
            let normalWidth = MemoryGalleryLayout.cardWidth(viewportWidth: viewport)
            let peek = MemoryGalleryLayout.visibleNeighborPeek(viewportWidth: viewport, cardWidth: width)
            #expect(width > normalWidth)
            #expect(peek > 0)
            #expect(MemoryGalleryLayout.isCompact(viewportWidth: viewport))
        }

        let wide: CGFloat = 560
        #expect(!MemoryGalleryLayout.isCompact(viewportWidth: wide))
        #expect(MemoryGalleryLayout.cardWidth(viewportWidth: wide, compactMobile: true)
            == MemoryGalleryLayout.cardWidth(viewportWidth: wide))
    }

    @Test func compactMobileCardsRespectShortViewportAndRemainCentered() {
        let viewport: CGFloat = 382
        for height in [CGFloat(80), 160, 300] {
            let width = MemoryGalleryLayout.cardWidth(
                viewportWidth: viewport, viewportHeight: height, compactMobile: true
            )
            #expect(width * 9 / 16 + 2 * MemoryGalleryLayout.verticalInset <= height + 0.001)
            let stride = width + MemoryGalleryLayout.cardSpacing(cardWidth: width)
            let track = MemoryGalleryFocus.windowTrack(viewportWidth: viewport, stride: stride, centerShift: 0)
            #expect(abs(track.leadingMargin + stride / 2 - viewport / 2) < 0.001)
            #expect(track.leadingMargin == track.trailingMargin)
        }
    }

    @Test func shortViewportsConstrain16By9CardsWithoutClipping() {
        let layouts: [(viewport: CGFloat, height: CGFloat)] = [
            (320, 140),
            (390, 160),
            (768, 220)
        ]

        for layout in layouts {
            let cardWidth = MemoryGalleryLayout.cardWidth(
                viewportWidth: layout.viewport,
                viewportHeight: layout.height
            )
            let imageHeight = cardWidth * 9 / 16
            let clearance = (layout.height - imageHeight) / 2
            let shadowReach = 2 * MemoryGalleryLayout.shadowRadius + abs(MemoryGalleryLayout.shadowOffset)
            #expect(clearance >= shadowReach - 0.01)
            #expect(abs(clearance - MemoryGalleryLayout.verticalInset) < 0.01)
        }
    }

    @Test func compactAndWideLayoutsLeaveVisibleNeighborPeeksAfterScaling() {
        let layouts: [(viewport: CGFloat, card: CGFloat)] = [
            (320, 224),
            (390, 273),
            (768, 460.8),
            (1_568, 760)
        ]
        for layout in layouts {
            let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: layout.viewport)
            let peek = MemoryGalleryLayout.visibleNeighborPeek(
                viewportWidth: layout.viewport,
                cardWidth: cardWidth
            )
            #expect(abs(cardWidth - layout.card) < 0.01)
            let sideRoom = (layout.viewport - cardWidth) / 2
            #expect(abs(sideRoom - peek - 8) < 0.01)
            #expect(peek > 0)
            let staticSpacing = MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth, reduceMotion: true)
            #expect(abs(staticSpacing - 8) < 0.01)
        }
    }

    @Test func resizedViewportKeepsSelectedCardFocused() {
        let ids = ["before", "selected", "after"]
        let selectedIndex = 1

        for viewportWidth in [CGFloat(320), 390, 768] {
            let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: viewportWidth)
            let firstCardMinX = viewportWidth / 2 - cardWidth / 2
                - CGFloat(selectedIndex) * (cardWidth + MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth))
            let focus = MemoryGalleryFocus.values(
                firstCardMinX: firstCardMinX,
                focusCenterX: viewportWidth / 2,
                cardWidth: cardWidth,
                spacing: MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth),
                orderedIDs: ids
            )
            #expect(abs((focus["selected"] ?? 0) - 1) < 0.001)
        }
    }
    @Test func sidebarsAndResizeKeepFocusCenterAndEdgeInsetsAligned() {
        let layouts: [(width: CGFloat, leading: CGFloat, trailing: CGFloat)] = [
            (1_568, 314, 0),
            (1_568, 0, 628),
            (1_200, 0, 400),
            (1_024, 192, 0)
        ]
        let selectedIndex = 1
        let ids = ["first", "selected", "last"]

        for layout in layouts {
            let contentWidth = MemoryGalleryFocus.contentWidth(
                viewportWidth: layout.width,
                leadingInset: layout.leading,
                trailingInset: layout.trailing
            )
            let cardWidth = MemoryGalleryLayout.cardWidth(viewportWidth: contentWidth)
            let focusCenterX = MemoryGalleryFocus.focusCenterX(
                viewportWidth: layout.width,
                leadingInset: layout.leading,
                trailingInset: layout.trailing
            )
            let margin = MemoryGalleryFocus.centeringMargin(contentWidth: contentWidth, itemWidth: cardWidth)
            let firstCardMinX = layout.leading + margin
                - CGFloat(selectedIndex) * (cardWidth + MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth))
            let focus = MemoryGalleryFocus.values(
                firstCardMinX: firstCardMinX,
                focusCenterX: focusCenterX,
                cardWidth: cardWidth,
                spacing: MemoryGalleryLayout.cardSpacing(cardWidth: cardWidth),
                orderedIDs: ids
            )

            #expect(abs((focus["selected"] ?? 0) - 1) < 0.001)
            #expect(abs(layout.leading + margin + cardWidth / 2 - focusCenterX) < 0.01)
            #expect(abs(layout.width - layout.trailing - margin - cardWidth / 2 - focusCenterX) < 0.01)
        }
    }


}
