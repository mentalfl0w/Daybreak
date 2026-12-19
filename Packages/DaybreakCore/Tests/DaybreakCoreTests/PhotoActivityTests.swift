#if canImport(Darwin)
import Foundation
import Testing
import DaybreakCore

struct PhotoActivityTests {
    @Test func handoffRoundTripUsesOnlyLocalIdentityAndMode() throws {
        let key = OccurrenceKey(source: .bing, market: .jaJP, localDate: try #require(LocalDate(iso8601: "2024-02-29")))
        let id = WallpaperID(source: .bing, sourceImageID: "SyntheticHandoff")
        let url = try #require(DaybreakWidgetLink.photo(key: key, wallpaperID: id, from: .shared))
        for full in [false, true] {
            let activity = NSUserActivity(activityType: DaybreakPhotoActivity.type)
            DaybreakPhotoActivity.update(activity, url: url, fullPhoto: full)
            let request = try #require(DaybreakPhotoActivity.read(activity))
            #expect(request.destination == .photo(key: key, wallpaperID: id, from: .shared))
            #expect(request.fullPhoto == full)
            #expect(activity.userInfo?.count == 2)
            #expect(!activity.isEligibleForSearch && !activity.isEligibleForPublicIndexing)
            activity.userInfo?["mode"] = "apply"
            #expect(DaybreakPhotoActivity.read(activity) == nil)
        }
    }

    @Test func malformedActivitiesCannotRequestOtherActions() {
        for type in [DaybreakPhotoActivity.type, "other"] {
            let activity = NSUserActivity(activityType: type)
            for url in ["daybreak://today", "daybreak://favorites", "https://example.org", "file:///foo"] {
                activity.userInfo = ["photo": url, "mode": "detail"]
                #expect(DaybreakPhotoActivity.read(activity) == nil)
            }
        }
    }
}
#endif
