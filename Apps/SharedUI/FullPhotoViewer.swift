import DaybreakCore
import ImageIO
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Geometry is expressed in view points, with offset measured from the fitted image center.
enum FullPhotoGeometry {
    /// Ignore the initial zero-sized proposal. Bucket requests to avoid decoding on every resize tick.
    static func decodePixels(viewport: CGSize, displayScale: CGFloat, zoom: CGFloat) -> Int? {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        let pixels = max(viewport.width, viewport.height) * displayScale * max(1, zoom)
        return Int(ceil(min(8192, max(2048, pixels)) / 512)) * 512
    }

    static func fittedSize(image: CGSize, viewport: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return .zero }
        let factor = min(viewport.width / image.width, viewport.height / image.height)
        return CGSize(width: image.width * factor, height: image.height * factor)
    }

    static func clamped(_ offset: CGSize, image: CGSize, viewport: CGSize, scale: CGFloat) -> CGSize {
        let fitted = fittedSize(image: image, viewport: viewport)
        let x = max(0, (fitted.width * scale - viewport.width) / 2)
        let y = max(0, (fitted.height * scale - viewport.height) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }

    static func resized(_ offset: CGSize, from old: CGSize, to new: CGSize, image: CGSize, scale: CGFloat) -> CGSize {
        let before = fittedSize(image: image, viewport: old)
        let after = fittedSize(image: image, viewport: new)
        let scaled = CGSize(width: before.width > 0 ? offset.width * after.width / before.width : 0,
                            height: before.height > 0 ? offset.height * after.height / before.height : 0)
        return clamped(scaled, image: image, viewport: new, scale: scale)
    }

    static func pageDirection(translation: CGSize, scale: CGFloat) -> Int {
        guard scale <= 1.001, abs(translation.width) > 60,
              abs(translation.width) > abs(translation.height) else { return 0 }
        return translation.width < 0 ? 1 : -1
    }
}

struct FullPhotoRequestID: Equatable {
    let itemID: String
    let occurrenceID: OccurrenceKey?
    let wallpaperID: WallpaperID
    let revision: Int

    init(item: MemoryGalleryItem, revision: Int) {
        itemID = item.id
        occurrenceID = item.occurrenceID
        wallpaperID = item.wallpaperID
        self.revision = revision
    }
}

private struct PhotoDecodeRequest: Equatable {
    let photo: FullPhotoRequestID
    let pixels: Int?
}

#if os(macOS)
extension View {
    /// Keep the browsing surface mounted, but give the viewer the window's actual proposal.
    func photoViewerOverlay<Viewer: View>(
        item: Binding<MemoryGalleryItem?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (MemoryGalleryItem, @escaping () -> Void) -> Viewer
    ) -> some View {
        self
            .allowsHitTesting(item.wrappedValue == nil)
            .accessibilityHidden(item.wrappedValue != nil)
            .overlay {
                if let photo = item.wrappedValue {
                    content(photo) { item.wrappedValue = nil }
                        .id(photo.id)
                        .onDisappear { onDismiss?() }
                }
            }
    }
}
#endif

private struct ViewerImage: @unchecked Sendable {
    let image: CGImage
}

private enum FullPhotoImageLoader {
    #if os(macOS)
    static let loader = ImageAssetLoader()
    #endif

    static func load(_ url: URL, maxPixels: Int) async -> ViewerImage? {
        guard url.isFileURL else { return nil }
        #if os(macOS)
        guard let decoded = try? await loader.image(at: url, maxPixelSize: maxPixels),
              let cg = decoded.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return ViewerImage(image: cg)
        #else
        let task = Task.detached(priority: .userInitiated) { () -> ViewerImage? in
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(128, min(maxPixels, 8192)),
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            return Task.isCancelled ? nil : ViewerImage(image: image)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        #endif
    }
}

struct FullPhotoViewer: View {
    let items: [MemoryGalleryItem]
    let urls: (WallpaperID) async -> (thumbnail: URL?, original: URL?)
    let isFavorite: (WallpaperID) -> Bool
    let toggleFavorite: (WallpaperID) -> Void
    let download: ((WallpaperID) async -> Void)?
    let onSelect: (MemoryGalleryItem) -> Void
    let onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var selected: MemoryGalleryItem
    @State private var image: ViewerImage?
    @State private var originalAvailable = false
    @State private var loading = true
    @State private var downloadRequest: FullPhotoRequestID?
    #if os(iOS)
    @State private var displayedLease: MobileAssetUseLease?
    #endif
    @State private var controlsVisible = true
    @State private var showingInfo = false
    @State private var scale: CGFloat = 1
    @State private var gestureScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var loadedPhoto: FullPhotoRequestID?
    @State private var loadedPixels = 0
    @State private var reload = 0
    @FocusState private var keyboardFocus: Bool

    init(items: [MemoryGalleryItem], initial: MemoryGalleryItem,
         urls: @escaping (WallpaperID) async -> (thumbnail: URL?, original: URL?),
         isFavorite: @escaping (WallpaperID) -> Bool,
         toggleFavorite: @escaping (WallpaperID) -> Void,
         download: ((WallpaperID) async -> Void)?,
         onSelect: @escaping (MemoryGalleryItem) -> Void,
         onClose: (() -> Void)? = nil,
         initialImage: CGImage? = nil) {
        self.items = items
        self.urls = urls
        self.isFavorite = isFavorite
        self.toggleFavorite = toggleFavorite
        self.download = download
        self.onSelect = onSelect
        self.onClose = onClose
        _selected = State(initialValue: initial)
        if let initialImage {
            _image = State(initialValue: ViewerImage(image: initialImage))
            _loadedPhoto = State(initialValue: FullPhotoRequestID(item: initial, revision: 0))
        }
    }

    private var imageSize: CGSize {
        guard let image else { return .zero }
        return CGSize(width: image.image.width, height: image.image.height)
    }
    private var requestID: FullPhotoRequestID { FullPhotoRequestID(item: selected, revision: reload) }
    private var index: Int? { items.firstIndex { $0.id == selected.id && $0.wallpaperID == selected.wallpaperID } }

    private func text(_ key: String.LocalizationValue) -> String {
        #if os(macOS)
        MacLocalizedString.resolve(key, locale: locale)
        #else
        MobileLocalizedString.resolve(key, locale: locale)
        #endif
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        GeometryReader { geometry in
            let pixels = FullPhotoGeometry.decodePixels(viewport: geometry.size, displayScale: displayScale, zoom: scale)
            ZStack {
                Color.black.ignoresSafeArea()
                photo(in: geometry.size)
                if controlsVisible {
                    VStack(spacing: 0) {
                        #if os(macOS)
                        macControls
                        #else
                        ViewThatFits(in: .horizontal) {
                            toolbar.fixedSize(horizontal: true, vertical: false)
                            ScrollView(.horizontal) { toolbar }.scrollIndicators(.hidden)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        #endif
                        Spacer(minLength: 8)
                        if showingInfo {
                            ScrollView { information }
                                .frame(maxHeight: geometry.size.height * 0.55)
                                .defaultScrollAnchor(.bottom)
                        }
                    }
                    .padding()
                }
            }
            .onAppear { keyboardFocus = true }
            .onChange(of: geometry.size) { old, new in
                offset = FullPhotoGeometry.resized(offset, from: old, to: new, image: imageSize, scale: scale)
            }
            .task(id: PhotoDecodeRequest(photo: requestID, pixels: pixels)) {
                guard let pixels else { return }
                await loadCurrent(pixels: pixels)
            }
        }
        .focusable()
        .focused($keyboardFocus)
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .daybreakActivity(
            occurrence: selected.occurrenceID.map {
                WallpaperOccurrence(source: $0.source, market: $0.market, localDate: $0.localDate,
                                    wallpaperID: selected.wallpaperID)
            },
            active: selected.occurrenceID != nil,
            fullPhoto: true
        )
        .task(id: downloadRequest) {
            guard let request = downloadRequest, request == requestID, let download else { return }
            await download(request.wallpaperID)
            guard !Task.isCancelled, request == requestID else { return }
            downloadRequest = nil
            reload += 1
        }
        .onChange(of: requestID) { downloadRequest = nil }
        #if os(iOS)
        .onDisappear { displayedLease = nil }
        #endif
    }

    @ViewBuilder private func photo(in size: CGSize) -> some View {
        if let image {
            let effectiveScale = max(1, min(5, scale * gestureScale))
            let currentOffset = FullPhotoGeometry.clamped(
                CGSize(width: offset.width + dragOffset.width, height: offset.height + dragOffset.height),
                image: imageSize, viewport: size, scale: effectiveScale)
            Image(decorative: image.image, scale: 1)
                .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size.width, height: size.height)
                .scaleEffect(effectiveScale)
                .offset(currentOffset)
                .frame(width: size.width, height: size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { result in
                    switch result {
                    case .first:
                        let update = { scale = scale > 1 ? 1 : 2.5; offset = .zero }
                        if reduceMotion { update() } else { withAnimation(.easeInOut(duration: 0.2), update) }
                    case .second:
                        controlsVisible.toggle()
                    }
                })
                .simultaneousGesture(MagnificationGesture().onChanged { gestureScale = $0 }.onEnded { value in
                    scale = max(1, min(5, scale * value)); gestureScale = 1
                    offset = FullPhotoGeometry.clamped(offset, image: imageSize, viewport: size, scale: scale)
                })
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { value in
                    if scale > 1 { dragOffset = value.translation }
                }.onEnded { value in
                    if scale > 1 {
                        offset = FullPhotoGeometry.clamped(CGSize(width: offset.width + value.translation.width,
                                                                  height: offset.height + value.translation.height),
                                                           image: imageSize, viewport: size, scale: scale)
                    } else { move(FullPhotoGeometry.pageDirection(translation: value.translation, scale: scale)) }
                    dragOffset = .zero
                })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: accessibilityDescription))
                .accessibilityAddTraits(.isImage)
        } else {
            VStack(spacing: 16) {
                if loading { ProgressView().tint(.white) }
                else {
                    Text(text("照片暂不可用")).foregroundStyle(.white)
                    Button(text("重试")) { reload += 1 }.buttonStyle(.bordered)
                }
            }
        }
    }

    #if os(macOS)
    private var macControls: some View {
        HStack {
            Button(action: close) {
                Label(text("关闭"), systemImage: "xmark")
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .background(chromeBackground, in: Circle())
            .keyboardShortcut(.cancelAction)
            Spacer()
            toolbar
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
    #endif

    private var toolbar: some View {
        HStack(spacing: 16) {
            #if !os(macOS)
            Button(action: close) { Label(text("关闭"), systemImage: "xmark") }
            #endif
            if let index, index > 0 {
                Button { move(-1) } label: { Label(text("上一张"), systemImage: "chevron.left") }
            }
            if let index, index + 1 < items.count {
                Button { move(1) } label: { Label(text("下一张"), systemImage: "chevron.right") }
            }
            Button { toggleFavorite(selected.wallpaperID) } label: {
                Label(isFavorite(selected.wallpaperID) ? text("取消收藏") : text("收藏"),
                      systemImage: isFavorite(selected.wallpaperID) ? "heart.fill" : "heart")
            }
            Button { showingInfo.toggle() } label: { Label(text("照片信息"), systemImage: "info.circle") }
            if !originalAvailable, download != nil {
                Button { downloadRequest = requestID } label: {
                    Label(text("下载原图"), systemImage: "arrow.down.circle")
                }
                .disabled(downloadRequest != nil)
            }
        }
        .labelStyle(.iconOnly)
        #if os(macOS)
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .frame(minHeight: 34)
        #else
        .buttonStyle(.bordered)
        .padding(8)
        #endif
        .foregroundStyle(.white)
        .background(chromeBackground, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    private var chromeBackground: some ShapeStyle {
        (reduceTransparency || contrast == .increased) ? AnyShapeStyle(Color.black) : AnyShapeStyle(.regularMaterial)
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: selected.title ?? text("未保存标题")).font(.headline)
            Text(verbatim: [selected.dateText, selected.sourceText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            if selected.occurrences.count > 1 {
                ForEach(selected.occurrences) { occurrence in
                    Button {
                        let next = MemoryGalleryItem(id: selected.id, occurrenceID: occurrence.id,
                            wallpaperID: selected.wallpaperID, dateText: occurrence.dateText,
                            title: occurrence.title, sourceText: occurrence.sourceText,
                            isFavorite: isFavorite(selected.wallpaperID), occurrences: selected.occurrences)
                        selected = next
                        onSelect(next)
                    } label: {
                        HStack {
                            Text(verbatim: occurrence.displayText)
                            if occurrence.id == selected.occurrenceID { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            if !originalAvailable && image != nil { Text(text("当前显示缩略图，原图尚未缓存。")).font(.caption) }
        }
        .foregroundStyle(.white)
        .padding()
        .frame(maxWidth: 520, alignment: .leading)
        .background(chromeBackground, in: RoundedRectangle(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
    }

    private var accessibilityDescription: String {
        [selected.title ?? text("未保存标题"), selected.dateText, selected.sourceText,
         isFavorite(selected.wallpaperID) ? text("已收藏") : text("未收藏")]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func move(_ direction: Int) {
        guard direction != 0, let index, items.indices.contains(index + direction) else { return }
        selected = items[index + direction]
        scale = 1; gestureScale = 1; offset = .zero; dragOffset = .zero
        onSelect(selected)
    }

    @MainActor private func loadCurrent(pixels: Int) async {
        let captured = selected
        let request = requestID
        func isCurrent() -> Bool { !Task.isCancelled && request == requestID }
        if loadedPhoto != request {
            image = nil
            loadedPixels = 0
            originalAvailable = false
            loadedPhoto = request
            #if os(iOS)
            displayedLease = nil
            #endif
        } else if loadedPixels >= pixels {
            return
        }
        loading = true
        #if os(iOS)
        let lease: MobileAssetUseLease
        do { lease = try await MobileStore.shared.acquireAssetUse(for: captured.wallpaperID) }
        catch { if isCurrent() { loading = false }; return }
        if !isCurrent() { await lease.release(); return }
        #endif
        let paths = await urls(captured.wallpaperID)
        if isCurrent() {
            if (image == nil || (!originalAvailable && paths.original == nil)),
               let thumbnail = paths.thumbnail, let preview = await FullPhotoImageLoader.load(thumbnail, maxPixels: pixels), isCurrent() {
                image = preview; loading = false
            }
            if isCurrent(), let original = paths.original, let full = await FullPhotoImageLoader.load(original, maxPixels: pixels), isCurrent() {
                image = full; originalAvailable = true
            }
            if isCurrent() {
                loadedPixels = pixels
                loading = false
            }
        }
        #if os(iOS)
        // The last owner dropping the token ends asset protection, including on dismissal.
        if isCurrent(), image != nil {
            displayedLease = lease
        } else {
            await lease.release()
        }
        #endif
    }
}
