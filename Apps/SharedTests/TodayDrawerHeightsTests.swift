import Testing
#if os(macOS)
@testable import Daybreak
#elseif os(iOS)
@testable import DaybreakMobile
#endif

struct TodayDrawerHeightsTests {
    @Test func draggingFollowsTranslationAndStopsAtTheWindowEdges() {
        let drawer = TodayDrawerHeights(summary: 96, preferred: 480, available: 360)
        #expect(drawer.height(isExpanded: false, translation: -80) == 176)
        #expect(drawer.height(isExpanded: true, translation: 80) == 280)
        #expect(drawer.height(isExpanded: true, translation: -80) == 360)
        #expect(drawer.height(isExpanded: false, translation: 80) == 96)
        #expect(drawer.settlesExpanded(isExpanded: false, predictedTranslation: -150))
        #expect(!drawer.settlesExpanded(isExpanded: true, predictedTranslation: 150))
    }

    @Test func resizingMidDragUsesNewLimitsAndStillAllowsReadingInAShortWindow() {
        let tall = TodayDrawerHeights(summary: 110, preferred: 500, available: 690)
        let short = TodayDrawerHeights(summary: 110, preferred: 180, available: 160)
        #expect(tall.height(isExpanded: false, translation: -100) == 210)
        #expect(short.height(isExpanded: false, translation: -100) == 160)
        let compact = TodayDrawerHeights(summary: 230, preferred: 160, available: 160)
        #expect(compact.settlesExpanded(isExpanded: false, predictedTranslation: -30))
        #expect(!compact.settlesExpanded(isExpanded: true, predictedTranslation: 30))
    }
}
