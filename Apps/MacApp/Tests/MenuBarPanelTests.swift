import Testing
@testable import Daybreak

@Suite("Menu bar issue recovery")
struct MenuBarPanelTests {
    @Test("A failed opt-out keeps its retry action even with a display warning")
    func failedOptOutTakesPrecedence() {
        #expect(MenuBarIssue.current(requiresDisableRetry: true, hasWallpaperIssue: true) == .retryDisable)
        #expect(MenuBarIssue.current(requiresDisableRetry: false, hasWallpaperIssue: true) == .wallpaperSettings)
        #expect(MenuBarIssue.current(requiresDisableRetry: false, hasWallpaperIssue: false) == nil)
    }
}
