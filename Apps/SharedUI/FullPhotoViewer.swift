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

private struct ViewerGlass<S: Shape>: ViewModifier {
    let shape: S
    let opaque: Bool

    func body(content: Content) -> some View {
        if opaque {
            content.background(Color(white: 0.15), in: shape)
        } else {
            if #available(macOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape)
            }
        }
    }
}

#if os(macOS)
private struct ViewerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 38, height: 38)
            .background {
                if isEnabled && (hovering || configuration.isPressed) {
                    Circle()
                        .fill(.white.opacity(configuration.isPressed ? 0.24 : 0.14))
                        .padding(3)
                }
            }
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .opacity(isEnabled ? 1 : 0.34)
    }
}
#endif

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
    @State private var displayedFile: URL?
    @Environment(WindowWallpaperPreview.self) private var preview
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
        ZStack {
            Color.black.ignoresSafeArea()
            #if os(iOS)
            // The system status area can be on just one side. Fit the image
            // to the whole window, but leave controls in the safe rectangle.
            photoViewport.ignoresSafeArea(.container)
            #else
            photoViewport
            #endif
        }
        .overlay {
            if controlsVisible {
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        #if os(macOS)
                        macControls
                        #else
                        mobileControls
                        #endif
                        Spacer(minLength: 8)
                        if showingInfo {
                            ScrollView { information }
                                .frame(maxHeight: geometry.size.height * 0.55)
                                .defaultScrollAnchor(.bottom)
                        }
                        if items.count > 1, let index {
                            paging(index: index)
                                .padding(.top, 8)
                        }
                    }
                    .padding()
                }
            }
        }
        .onAppear { keyboardFocus = true }
        .focusable()
        .focused($keyboardFocus)
        .onKeyPress(.escape) { close(); return .handled }
        #if os(macOS)
        .onKeyPress(.space) { close(); return .handled }
        #endif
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
        .onDisappear {
            displayedLease = nil
            displayedFile = nil
        }
        #endif
    }

    private var photoViewport: some View {
        GeometryReader { geometry in
            let pixels = FullPhotoGeometry.decodePixels(viewport: geometry.size, displayScale: displayScale, zoom: scale)
            photo(in: geometry.size)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .onChange(of: geometry.size) { old, new in
                    offset = FullPhotoGeometry.resized(offset, from: old, to: new, image: imageSize, scale: scale)
                }
                .task(id: PhotoDecodeRequest(photo: requestID, pixels: pixels)) {
                    guard let pixels else { return }
                    await loadCurrent(pixels: pixels)
                }
        }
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
                        toggleZoom()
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
                #if os(iOS)
                .accessibilityHint(Text(text(items.count > 1
                    ? "使用操作菜单缩放照片或显示和隐藏控制按钮；上下轻扫切换照片。"
                    : "使用操作菜单缩放照片或显示和隐藏控制按钮。")))
                .accessibilityAction(named: Text(text(scale > 1 ? "重置缩放" : "放大照片"))) {
                    toggleZoom()
                }
                .accessibilityAction(named: Text(text(controlsVisible ? "隐藏控制按钮" : "显示控制按钮"))) {
                    controlsVisible.toggle()
                }
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(1)
                    case .decrement: move(-1)
                    @unknown default: break
                    }
                }
                #endif
        } else {
            VStack(spacing: 16) {
                if loading { ProgressView().tint(.white) }
                else {
                    Text(text("照片暂不可用")).foregroundStyle(.white)
                    Button(text("重试")) { reload += 1 }.buttonStyle(.bordered)
                }
                #if os(iOS)
                if !controlsVisible {
                    Button(text("显示控制按钮")) { controlsVisible = true }
                        .buttonStyle(.bordered)
                }
                #endif
            }
        }
    }

    #if os(macOS)
    private var macControls: some View {
        HStack {
            Button(action: close) {
                toolbarLabel("关闭", systemImage: "xmark")
            }
            .keyboardShortcut(.cancelAction)
            .modifier(ViewerGlass(shape: Circle(), opaque: reduceTransparency || contrast == .increased))
            Spacer()
            toolbar
        }
        .buttonStyle(ViewerButtonStyle())
        .labelStyle(.iconOnly)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
    #else
    private var mobileControls: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                toolbarLabel("关闭", systemImage: "xmark")
            }
            .labelStyle(.iconOnly)
            .modifier(ViewerGlass(shape: Circle(), opaque: reduceTransparency || contrast == .increased))
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                toolbar.fixedSize()
                ScrollView(.horizontal) { toolbar }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    #endif

    private func paging(index: Int) -> some View {
        HStack(spacing: 4) {
            Button { move(-1) } label: { toolbarLabel("上一张", systemImage: "chevron.backward") }
                .disabled(index == 0)
            Text(verbatim: "\(index + 1) / \(items.count)")
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
            Button { move(1) } label: { toolbarLabel("下一张", systemImage: "chevron.forward") }
                .disabled(index == items.count - 1)
        }
        #if os(macOS)
        .font(.system(size: 14, weight: .semibold))
        .buttonStyle(ViewerButtonStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .labelStyle(.iconOnly)
        .foregroundStyle(.white)
        .modifier(ViewerGlass(shape: Capsule(), opaque: reduceTransparency || contrast == .increased))
        .environment(\.colorScheme, .dark)
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Button { toggleFavorite(selected.wallpaperID) } label: {
                toolbarLabel(isFavorite(selected.wallpaperID) ? "取消收藏" : "收藏",
                             systemImage: isFavorite(selected.wallpaperID) ? "heart.fill" : "heart")
            }
            Button { showingInfo.toggle() } label: {
                toolbarLabel("照片信息", systemImage: showingInfo ? "info.circle.fill" : "info.circle")
            }
            .accessibilityAddTraits(showingInfo ? .isSelected : [])
            #if os(iOS)
            Button {
                guard let displayedFile, let displayedLease, loadedPhoto == requestID else { return }
                preview.queueFromViewer(selected, file: displayedFile, isOriginal: originalAvailable, lease: displayedLease)
                close()
            } label: {
                toolbarLabel("预览与分享", systemImage: "square.and.arrow.up")
            }
            .disabled(displayedFile == nil || displayedLease == nil || loadedPhoto != requestID)
            #endif
            if !originalAvailable, download != nil {
                Button { downloadRequest = requestID } label: {
                    toolbarLabel("下载原图", systemImage: "arrow.down.circle")
                }
                .disabled(downloadRequest != nil)
            }
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 4)
        .modifier(ViewerGlass(shape: Capsule(), opaque: reduceTransparency || contrast == .increased))
    }

    @ViewBuilder private func toolbarLabel(_ key: String.LocalizationValue, systemImage: String) -> some View {
        #if os(macOS)
        let title = text(key)
        Label(title, systemImage: systemImage)
            .help(title)
        #else
        Label(text(key), systemImage: systemImage)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        #endif
    }

    private func toggleZoom() {
        let update = { scale = scale > 1 ? 1 : 2.5; offset = .zero }
        if reduceMotion { update() } else { withAnimation(.easeInOut(duration: 0.2), update) }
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
            displayedFile = nil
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
                #if os(iOS)
                displayedFile = thumbnail
                #endif
            }
            if isCurrent(), let original = paths.original, let full = await FullPhotoImageLoader.load(original, maxPixels: pixels), isCurrent() {
                image = full; originalAvailable = true
                #if os(iOS)
                displayedFile = original
                #endif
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
