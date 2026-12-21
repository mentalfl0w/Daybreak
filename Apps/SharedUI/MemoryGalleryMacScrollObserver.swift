#if os(macOS)
import AppKit
import SwiftUI

/// Observes the real clip view rather than SwiftUI's initially stale card frames.
/// The marker is the unpadded LazyHStack, so its leading edge identifies the
/// first slot in the same coordinate space as the clip view's visible bounds.
struct MemoryGalleryMacScrollObserver: NSViewRepresentable {
    struct Request: Equatable {
        let index: Int
        let revision: Int
        let stride: CGFloat
        let count: Int
    }

    let request: Request
    let onOffset: @MainActor (CGFloat) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.update(request: request, onOffset: onOffset)
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.update(request: request, onOffset: onOffset)
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.stopObserving()
    }

    final class ObserverView: NSView {
        private var request: Request?
        private var needsPosition = true
        private var onOffset: (@MainActor (CGFloat) -> Void)?
        private weak var observedClipView: NSClipView?
        private var reportScheduled = false
        private var lastReportedOffset: CGFloat?

        func update(request: Request, onOffset: @escaping @MainActor (CGFloat) -> Void) {
            if self.request != request {
                self.request = request
                needsPosition = true
            }
            self.onOffset = onOffset
            scheduleReport()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            observeClipView()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeClipView()
        }

        override func layout() {
            super.layout()
            observeClipView()
            scheduleReport()
        }

        func stopObserving() {
            NotificationCenter.default.removeObserver(self)
            observedClipView = nil
            lastReportedOffset = nil
            onOffset = nil
        }

        private func observeClipView() {
            let scrollView = enclosingScrollView
            let clipView = scrollView?.contentView
            guard clipView !== observedClipView else { return }
            NotificationCenter.default.removeObserver(self)
            observedClipView = clipView
            lastReportedOffset = nil
            guard let clipView, let scrollView else { return }
            needsPosition = true
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipBoundsChanged),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(didEndLiveScroll),
                name: NSScrollView.didEndLiveScrollNotification,
                object: scrollView
            )
            scheduleReport()
        }

        @objc private func clipBoundsChanged(_ notification: Notification) {
            scheduleReport()
        }

        @objc private func didEndLiveScroll(_ notification: Notification) {
            guard let clipView = observedClipView, let request else { return }
            let index = MemoryGalleryFocus.nearestIndex(
                offset: offset(in: clipView, stride: request.stride),
                stride: request.stride,
                count: request.count
            )
            center(index: index, request: request, in: clipView)
        }

        private func offset(in clipView: NSClipView, stride: CGFloat) -> CGFloat {
            clipView.bounds.midX - convert(bounds, to: clipView).minX - stride / 2
        }

        private func center(index: Int, request: Request, in clipView: NSClipView) {
            let delta = CGFloat(index) * request.stride - offset(in: clipView, stride: request.stride)
            guard abs(delta) > 0.25 else { return }
            let origin = clipView.bounds.origin
            clipView.scroll(to: CGPoint(x: origin.x + delta, y: origin.y))
            enclosingScrollView?.reflectScrolledClipView(clipView)
        }

        /// Deliver after the current layout transaction, without a timer.
        func scheduleReport() {
            guard !reportScheduled else { return }
            reportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reportScheduled = false
                guard let clipView = self.observedClipView, let request = self.request,
                      self.bounds.width > 0, clipView.bounds.width > 0 else { return }
                if self.needsPosition {
                    self.needsPosition = false
                    self.center(index: request.index, request: request, in: clipView)
                }
                let offset = self.offset(in: clipView, stride: request.stride)
                guard offset.isFinite, self.lastReportedOffset != offset else { return }
                self.lastReportedOffset = offset
                self.onOffset?(offset)
            }
        }
    }
}
#endif
