import DaybreakCore
import Foundation
import Observation

enum StorageCleanupAction: Identifiable, Equatable, Sendable {
    case clearUnprotectedThumbnails
    case clearUnprotectedOriginals
    case applyDefaultLimits
    case clearStories
    case repairIndex
    case removeAsset(kind: AssetKind, wallpaperID: WallpaperID)

    var id: String {
        switch self {
        case .clearUnprotectedThumbnails:
            return "clear-unprotected-thumbnails"
        case .clearUnprotectedOriginals:
            return "clear-unprotected-originals"
        case .applyDefaultLimits:
            return "apply-default-limits"
        case .clearStories:
            return "clear-stories"
        case .repairIndex:
            return "repair-index"
        case .removeAsset(let kind, let wallpaperID):
            return "remove-asset:\(kind.rawValue):\(wallpaperID.description)"
        }
    }

    var clearsWidgetThumbnails: Bool {
        switch self {
        case .clearUnprotectedThumbnails, .clearUnprotectedOriginals,
             .applyDefaultLimits, .repairIndex, .removeAsset:
            return true
        case .clearStories:
            return false
        }
    }

    var title: String {
        title(in: WallpaperInterfaceLocale.current)
    }

    func title(in locale: Locale) -> String {
        switch self {
        case .clearUnprotectedThumbnails:
            return MacLocalizedString.resolve("清理未受保护缩略图？", locale: locale)
        case .clearUnprotectedOriginals:
            return MacLocalizedString.resolve("清理未受保护原图？", locale: locale)
        case .applyDefaultLimits:
            return MacLocalizedString.resolve("按内置上限清理缓存？", locale: locale)
        case .clearStories:
            return MacLocalizedString.resolve("清除已缓存的介绍文本？", locale: locale)
        case .repairIndex:
            return MacLocalizedString.resolve("修复本地缓存？", locale: locale)
        case .removeAsset(let kind, _):
            return kind == .original
                ? MacLocalizedString.resolve("删除这张原图缓存？", locale: locale)
                : MacLocalizedString.resolve("删除这张缩略图缓存？", locale: locale)
        }
    }

    var message: String {
        message(in: WallpaperInterfaceLocale.current)
    }

    func message(in locale: Locale) -> String {
        switch self {
        case .clearUnprotectedThumbnails:
            return MacLocalizedString.resolve("只删除未被收藏、固定日期或当前壁纸保护的缩略图。原图、图片信息、介绍和收藏都会保留，缩略图可在联网后重新缓存。", locale: locale)
        case .clearUnprotectedOriginals:
            return MacLocalizedString.resolve("只删除未被收藏、固定日期或当前壁纸保护的原图。缩略图、图片信息、介绍和收藏都会保留；删除的原图需要重新下载才能设为壁纸。", locale: locale)
        case .applyDefaultLimits:
            return MacLocalizedString.resolve("按内置默认上限（缩略图 200 MB、原图 800 MB）清理最久未使用的缓存。收藏、固定日期和当前使用的图片不会被删除；介绍文本也会保留。", locale: locale)
        case .clearStories:
            return MacLocalizedString.resolve("删除所有已缓存的每日介绍文本。图片、图片信息、收藏和固定日期保持不变；介绍需要在联网后重新获取。此操作不可撤销。", locale: locale)
        case .repairIndex:
            return MacLocalizedString.resolve("移除缓存中没有任何记录引用的残留文件，并检查记录中缺失的文件。不会删除图片信息、介绍、收藏或受保护图片。", locale: locale)
        case .removeAsset:
            return MacLocalizedString.resolve("只删除这一份缓存文件，图片信息与介绍保持不变。受收藏、固定日期或当前壁纸保护的图片会被拒绝删除。", locale: locale)
        }
    }

    var confirmLabel: String {
        confirmLabel(in: WallpaperInterfaceLocale.current)
    }

    func confirmLabel(in locale: Locale) -> String {
        switch self {
        case .clearUnprotectedThumbnails, .clearUnprotectedOriginals, .applyDefaultLimits:
            return MacLocalizedString.resolve("清理", locale: locale)
        case .clearStories:
            return MacLocalizedString.resolve("清除介绍", locale: locale)
        case .repairIndex:
            return MacLocalizedString.resolve("修复", locale: locale)
        case .removeAsset:
            return MacLocalizedString.resolve("删除缓存", locale: locale)
        }
    }
}

// MARK: - Storage rows

struct StorageAssetRow: Identifiable, Equatable, Sendable {
    let asset: CachedImageAsset
    let title: String?
    let protection: Set<PinReason>
    let isMissing: Bool

    var id: String { asset.id }

    var isProtected: Bool { !protection.isEmpty }

    var protectionLabel: String {
        if protection.isEmpty { return MacLocalizedString.resolve("可清理", locale: WallpaperInterfaceLocale.current) }
        return protection
            .map { RecapCopy.protectionLabel($0) }
            .sorted()
            .joined(separator: " · ")
    }
}

enum StorageScreenError: Error, Equatable, LocalizedError, Sendable {
    case protectedAsset
    case missingAsset
    /// The current desktop wallpaper has not been reconciled yet, so deleting
    /// originals could remove the image that is actually in use.
    case appliedProtectionUnavailable

    var errorDescription: String? {
        description(in: WallpaperInterfaceLocale.current)
    }

    func description(in locale: Locale) -> String {
        switch self {
        case .protectedAsset:
            return MacLocalizedString.resolve("该图片受收藏、固定日期或当前壁纸保护，不能单独删除缓存。请先在对应界面解除保护。", locale: locale)
        case .missingAsset:
            return MacLocalizedString.resolve("该缓存项已不存在，列表已刷新。", locale: locale)
        case .appliedProtectionUnavailable:
            return MacLocalizedString.resolve("暂时无法确认当前桌面壁纸，为避免误删正在使用的原图，本次没有清理原图。请稍后重试。", locale: locale)
        }
    }
}

@MainActor
@Observable
final class StorageScreenModel {
    private(set) var snapshot: RepositorySnapshot?
    private(set) var storageUsage: StorageUsage?
    private(set) var cachedAssets: [StorageAssetRow] = []
    private(set) var pendingCleanup: StorageCleanupAction?
    private(set) var isLoading = false
    private(set) var isPerformingAction = false
    private(set) var actionMessage: String?
    private(set) var actionError: String?
    static let defaultCacheLimits = CacheLimits()

    private let repository: WallpaperRepository
    private let currentWallpaperProtection: CurrentWallpaperProtectionGate?
    @ObservationIgnored private let notifyWidgetDataChanged: @MainActor (Bool) -> Void
    @ObservationIgnored private let repositoryDidChange: @MainActor () async -> Void
    private var loadToken = 0
    private var thumbnails: [WallpaperID: String] = [:]

    init(
        repository: WallpaperRepository,
        currentWallpaperProtection: CurrentWallpaperProtectionGate? = nil,
        notifyWidgetDataChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        repositoryDidChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.repository = repository
        self.currentWallpaperProtection = currentWallpaperProtection
        self.notifyWidgetDataChanged = notifyWidgetDataChanged
        self.repositoryDidChange = repositoryDidChange
    }

    var favoriteImageCount: Int { snapshot?.favoriteWallpaperIDs.count ?? 0 }
    var pinnedDateCount: Int { snapshot?.pinnedOccurrences.count ?? 0 }
    var currentAppliedImageCount: Int { snapshot?.appliedWallpapers.count ?? 0 }

    func thumbnailURL(for wallpaperID: WallpaperID) -> URL? {
        guard let relativePath = thumbnails[wallpaperID] else { return nil }
        let root = repository.directory.standardizedFileURL
        let candidate = root.appendingPathComponent(relativePath).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return candidate.path.hasPrefix(rootPath) ? candidate : nil
    }

    func reload() async {
        loadToken += 1
        let token = loadToken
        isLoading = true
        let snapshot = await repository.snapshot()
        guard token == loadToken else { return }
        let presentation = await Self.presentation(for: snapshot)
        guard token == loadToken else { return }
        self.snapshot = snapshot
        storageUsage = presentation.usage
        thumbnails = presentation.thumbnails
        cachedAssets = presentation.rows
        isLoading = false
    }

    nonisolated private static func presentation(for snapshot: RepositorySnapshot) async -> (
        usage: StorageUsage, rows: [StorageAssetRow], thumbnails: [WallpaperID: String]
    ) {
        let protection = snapshot.protectionByWallpaperID
        var thumbnails: [WallpaperID: String] = [:]
        let titles = Dictionary(
            snapshot.wallpapers.lazy.map { ($0.wallpaperID, $0.canonicalTitle) },
            uniquingKeysWith: { first, _ in first }
        )
        let missing = Set(snapshot.missingAssets.lazy.map(\.id))
        let rows = snapshot.assets.sorted(by: Self.assetSortOrder).map { asset in
            let isMissing = missing.contains(asset.id)
            if asset.kind == .thumbnail, !isMissing {
                thumbnails[asset.wallpaperID] = asset.relativePath
            }
            return StorageAssetRow(
                asset: asset,
                title: titles[asset.wallpaperID] ?? nil,
                protection: protection[asset.wallpaperID] ?? [],
                isMissing: isMissing
            )
        }
        return (snapshot.storageUsage, rows, thumbnails)
    }

    func requestCleanup(_ action: StorageCleanupAction) {
        guard !isPerformingAction else { return }
        actionMessage = nil
        actionError = nil

        switch action {
        case .removeAsset(let kind, let wallpaperID):
            guard let snapshot,
                  snapshot.asset(kind: kind, for: wallpaperID) != nil else {
                actionError = StorageScreenError.missingAsset.localizedDescription
                return
            }
            guard snapshot.pinReasons(for: wallpaperID).isEmpty else {
                actionError = StorageScreenError.protectedAsset.localizedDescription
                return
            }
            if kind == .original, !canDeleteOriginals {
                actionError = StorageScreenError.appliedProtectionUnavailable.localizedDescription
                return
            }
        case .clearUnprotectedOriginals:
            guard canDeleteOriginals else {
                actionError = StorageScreenError.appliedProtectionUnavailable.localizedDescription
                return
            }
        case .clearUnprotectedThumbnails,
             .applyDefaultLimits, .clearStories, .repairIndex:
            break
        }

        pendingCleanup = action
    }

    func cancelPendingCleanup() {
        pendingCleanup = nil
    }

    func confirmPendingCleanup(_ confirmedAction: StorageCleanupAction? = nil) async {
        guard let action = confirmedAction ?? pendingCleanup, !isPerformingAction else { return }
        pendingCleanup = nil
        loadToken += 1
        isPerformingAction = true
        actionMessage = nil
        actionError = nil
        defer { isPerformingAction = false }

        do {
            let message = try await perform(action)
            if action.clearsWidgetThumbnails {
                notifyWidgetDataChanged(true)
            }
            actionMessage = message
        } catch is CancellationError {
            // A cancelled cleanup may already have removed some resources.
        } catch {
            actionError = Self.actionDescription(error, title: MacLocalizedString.resolve("清理失败", locale: WallpaperInterfaceLocale.current))
        }
        await reload()
        await repositoryDidChange()
    }

    func dismissActionFeedback() {
        actionMessage = nil
        actionError = nil
    }

    private func perform(_ action: StorageCleanupAction) async throws -> String {
        switch action {
        case .clearUnprotectedThumbnails:
            let result = try await repository.evictLeastRecentlyUsed(
                limits: CacheLimits(thumbnailBytes: 0, originalBytes: Int.max)
            )
            return Self.evictionMessage(
                result,
                empty: MacLocalizedString.resolve("没有可清理的未受保护缩略图。", locale: WallpaperInterfaceLocale.current)
            )
        case .clearUnprotectedOriginals:
            guard canDeleteOriginals else {
                throw StorageScreenError.appliedProtectionUnavailable
            }
            let result = try await repository.evictLeastRecentlyUsed(
                limits: CacheLimits(thumbnailBytes: Int.max, originalBytes: 0)
            )
            return Self.evictionMessage(
                result,
                empty: MacLocalizedString.resolve("没有可清理的未受保护原图。", locale: WallpaperInterfaceLocale.current)
            )
        case .applyDefaultLimits:
            // Thumbnails can never be the current wallpaper. When the live
            // protection set cannot be proven, still clean them but leave
            // originals untouched and say so instead of silently over-cleaning.
            let originalsAreSafe = canDeleteOriginals
            let result = try await repository.evictLeastRecentlyUsed(
                limits: originalsAreSafe
                    ? Self.defaultCacheLimits
                    : CacheLimits(
                        thumbnailBytes: CacheLimits().thumbnailBytes,
                        originalBytes: Int.max
                    )
            )
            let base: String
            if result.evictedAssets.isEmpty {
                base = MacLocalizedString.resolve("缓存已在内置上限内，没有清理任何文件。", locale: WallpaperInterfaceLocale.current)
            } else {
                base = String(
                    format: MacLocalizedString.resolve("已按内置上限清理 %lld 个缓存文件，释放 %@。", locale: WallpaperInterfaceLocale.current),
                    result.evictedAssets.count,
                    StatusFormatter.bytes(result.evictedBytes)
                )
            }
            guard !originalsAreSafe else { return base }
            return base + MacLocalizedString.resolve(" 当前壁纸尚未确认，已跳过原图清理。", locale: WallpaperInterfaceLocale.current)
        case .clearStories:
            let count = try await repository.clearStories()
            if count == 0 { return MacLocalizedString.resolve("没有已缓存的介绍文本。", locale: WallpaperInterfaceLocale.current) }
            return String(
                format: MacLocalizedString.resolve("已清除 %lld 条介绍文本；图片、图片信息与收藏未受影响。", locale: WallpaperInterfaceLocale.current),
                count
            )
        case .repairIndex:
            let report = try await repository.repair()
            var parts: [String] = [
                String(
                    format: MacLocalizedString.resolve("已移除 %lld 个没有记录的残留文件", locale: WallpaperInterfaceLocale.current),
                    report.orphanedFilesRemoved.count
                )
            ]
            if !report.missingAssets.isEmpty {
                parts.append(String(
                    format: MacLocalizedString.resolve("%lld 条缓存记录缺少文件", locale: WallpaperInterfaceLocale.current),
                    report.missingAssets.count
                ))
            }
            if !report.failedOrphanRemovals.isEmpty {
                parts.append(String(
                    format: MacLocalizedString.resolve("%lld 个文件无法移除", locale: WallpaperInterfaceLocale.current),
                    report.failedOrphanRemovals.count
                ))
            }
            return parts.joined(separator: MacLocalizedString.resolve("；", locale: WallpaperInterfaceLocale.current))
                + MacLocalizedString.resolve("。图片信息、介绍与收藏未被删除。", locale: WallpaperInterfaceLocale.current)
        case .removeAsset(let kind, let wallpaperID):
            let reasons = await repository.pinReasons(for: wallpaperID)
            guard reasons.isEmpty else {
                throw StorageScreenError.protectedAsset
            }
            if kind == .original, !canDeleteOriginals {
                throw StorageScreenError.appliedProtectionUnavailable
            }
            try await repository.removeAsset(kind: kind, for: wallpaperID)
            return kind == .original
                ? MacLocalizedString.resolve("已删除该原图缓存；缩略图、图片信息、介绍与收藏未受影响。", locale: WallpaperInterfaceLocale.current)
                : MacLocalizedString.resolve("已删除该缩略图缓存；原图、图片信息、介绍与收藏未受影响。", locale: WallpaperInterfaceLocale.current)
        }
    }

    private var canDeleteOriginals: Bool { currentWallpaperProtection?.isReconciled ?? false }

    nonisolated private static func assetSortOrder(_ lhs: CachedImageAsset, _ rhs: CachedImageAsset) -> Bool {
        if lhs.kind != rhs.kind {
            return lhs.kind == .original
        }
        if lhs.lastAccessedAt != rhs.lastAccessedAt {
            return lhs.lastAccessedAt > rhs.lastAccessedAt
        }
        return lhs.id < rhs.id
    }

    private static func evictionMessage(
        _ result: CacheEvictionResult,
        empty: String
    ) -> String {
        guard !result.evictedAssets.isEmpty else { return empty }
        return String(
            format: MacLocalizedString.resolve("已清理 %lld 个缓存文件，释放 %@。", locale: WallpaperInterfaceLocale.current),
            result.evictedAssets.count,
            StatusFormatter.bytes(result.evictedBytes)
        )
    }

    private static func actionDescription(_ error: Error, title: String) -> String {
        String(format: MacLocalizedString.resolve("%@：%@", locale: WallpaperInterfaceLocale.current), title, AppErrorCopy.describe(error))
    }
}
