import DaybreakCore
import Observation
import SwiftUI

/// A preview session is scoped to one window, not to an individual tab.
@MainActor
@Observable
final class WindowWallpaperPreview {
    var presentation: WallpaperPreviewPresentation?
    var alert: TodayPreviewAlert?
    private(set) var isPreparing = false
    private var preparation: Task<Void, Never>?
    private var queuedShortcut: DaybreakWallpaperReference?
    private var viewerRequest: WallpaperPreviewRequest?

    /// Transfer the displayed file's lease before the viewer disappears. Wait
    /// for the first cover to dismiss before presenting a second one.
    func queueFromViewer(_ item: MemoryGalleryItem, file: URL, isOriginal: Bool, lease: MobileAssetUseLease) {
        let key = item.occurrenceID
        viewerRequest = WallpaperPreviewRequest(
            id: item.id, displayImageURL: file, originalImageURL: isOriginal ? file : nil,
            wallpaperID: item.wallpaperID, market: key?.market, sourceDate: key?.localDate,
            title: item.title, assetUseLease: lease
        )
    }

    func viewerDidDismiss() {
        guard let request = viewerRequest else { return }
        viewerRequest = nil
        present(request)
    }

    func start(store: MobileStore, locale: Locale) {
        guard !isPreparing, presentation == nil, alert == nil else { return }
        guard let snapshot = store.today else {
            alert = .failed(MobileLocalizedString.resolve("今日内容尚未载入，无法打开预览。", locale: locale))
            return
        }
        isPreparing = true
        preparation = Task {
            defer { isPreparing = false; preparation = nil }
            let lease: MobileAssetUseLease
            do {
                lease = try await store.acquireAssetUse(for: snapshot.wallpaperID)
            } catch {
                guard !Task.isCancelled else { return }
                alert = .failed(MobileLocalizedString.resolve("图片正在整理，暂时无法打开预览。", locale: locale))
                return
            }
            guard !Task.isCancelled else { await lease.release(); return }

            // Resolve the captured occurrence, never the possibly refreshed Today.
            var original = snapshot.originalURL
            if original == nil {
                if store.today?.occurrence == snapshot.occurrence {
                    original = await store.loadTodayOriginal()
                } else {
                    original = try? await store.ensureImage(kind: .original, for: snapshot.occurrence)
                }
            }
            guard !Task.isCancelled else { await lease.release(); return }
            var display = original ?? snapshot.thumbnailURL
            if display == nil {
                display = await store.displayImageFileURL(for: snapshot.wallpaperID)
            }
            guard !Task.isCancelled else { await lease.release(); return }
            guard let display else {
                await lease.release()
                alert = .failed(MobileLocalizedString.resolve("图片尚未缓存。请刷新或下载图片后再预览。", locale: locale))
                return
            }
            let request = WallpaperPreviewRequest(
                id: "\(snapshot.key)|\(snapshot.wallpaperID)",
                displayImageURL: display,
                originalImageURL: original,
                wallpaperID: snapshot.wallpaperID,
                market: snapshot.market,
                sourceDate: snapshot.sourceDate,
                title: snapshot.title,
                copyright: snapshot.copyright,
                sourcePageURL: snapshot.sourceURL,
                assetUseLease: lease
            )
            guard presentation == nil else { await lease.release(); return }
            if original == nil {
                alert = .originalUnavailable(request)
            } else {
                present(request)
            }
        }
    }

    func present(_ request: WallpaperPreviewRequest, onDismiss: (() -> Void)? = nil) {
        guard presentation == nil else {
            Task { await request.assetUseLease?.release() }
            return
        }
        let apply: (() -> Void)?
        if let wallpaperID = request.wallpaperID, let market = request.market, let date = request.sourceDate {
            let reference = DaybreakWallpaperReference(
                wallpaperID: wallpaperID,
                occurrenceKey: OccurrenceKey(source: wallpaperID.source, market: market, localDate: date)
            )
            apply = { [weak self] in self?.queuedShortcut = reference }
        } else {
            apply = nil
        }
        presentation = WallpaperPreviewPresentation(
            request: request, onSetWallpaperRequested: apply, onDismiss: onDismiss
        )
    }

    /// Only an explicit action in this cover can schedule a handoff on dismissal.
    func takeShortcutRequest() -> DaybreakWallpaperReference? {
        defer { queuedShortcut = nil }
        return queuedShortcut
    }

    func cancel() {
        preparation?.cancel()
        viewerRequest = nil
        if case .originalUnavailable(let request) = alert {
            Task { await request.assetUseLease?.release() }
        }
        alert = nil
    }
}

enum TodayPreviewAlert: Identifiable {
    case originalUnavailable(WallpaperPreviewRequest)
    case failed(String)

    var id: String {
        switch self {
        case .originalUnavailable(let request): "original-\(request.id)"
        case .failed(let message): "failed-\(message)"
        }
    }
}

struct WallpaperPreviewPresentation: Identifiable {
    let request: WallpaperPreviewRequest
    let onSetWallpaperRequested: (() -> Void)?
    let onDismiss: (() -> Void)?
    var id: String { request.id }
}
