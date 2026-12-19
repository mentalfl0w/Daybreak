import Foundation

public enum ArchivePhotoResolution: Equatable, Sendable {
    case found(WallpaperOccurrence)
    case changed(WallpaperOccurrence)
    case missing
}

public extension RepositorySnapshot {
    /// A historical revision remains addressable even after a new image replaces it.
    /// A replacement is a suggestion, never implicit consent to show a different image.
    func resolvePhoto(key: OccurrenceKey, wallpaperID: WallpaperID?) -> ArchivePhotoResolution {
        let revisions = occurrences.filter { $0.id == key }
        if let wallpaperID, let exact = revisions.lazy.filter({ $0.wallpaperID == wallpaperID })
            .max(by: { $0.revision < $1.revision }) {
            return .found(exact)
        }
        guard let latest = OccurrenceIndex.latest(revisions).first else { return .missing }
        return wallpaperID == nil ? .found(latest) : .changed(latest)
    }
}
