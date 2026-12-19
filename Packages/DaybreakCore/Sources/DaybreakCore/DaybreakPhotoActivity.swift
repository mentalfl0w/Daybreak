#if canImport(Darwin)
import Foundation

/// Both applications accept exactly the same read-only locator as a pasted link.
public struct DaybreakPhotoActivity: Sendable {
    public static let type = "dev.daybreak.view-photo"
    public let destination: DaybreakWidgetDestination
    public let fullPhoto: Bool

    public static func update(_ activity: NSUserActivity, url: URL, fullPhoto: Bool) {
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        activity.isEligibleForHandoff = true
        activity.userInfo = ["photo": url.absoluteString, "mode": fullPhoto ? "full" : "detail"]
        activity.requiredUserInfoKeys = ["photo", "mode"]
    }

    public static func read(_ activity: NSUserActivity) -> Self? {
        guard activity.activityType == type, let info = activity.userInfo,
              let raw = info["photo"] as? String, raw.utf8.count <= 2048,
              let url = URL(string: raw, encodingInvalidCharacters: false),
              let destination = DaybreakWidgetLink.destination(for: url),
              case .photo(_, _, .shared) = destination,
              let mode = info["mode"] as? String, mode == "detail" || mode == "full" else { return nil }
        return Self(destination: destination, fullPhoto: mode == "full")
    }
}
#endif
