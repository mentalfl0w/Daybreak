#if os(iOS)
import SwiftUI
import UIKit

/// A viewport background outside the moving scroll content.
struct MemoryGalleryMobileScrollObserver: UIViewRepresentable {
    let onCenterDelta: @MainActor (CGFloat) -> Void

    func makeUIView(context: Context) -> ViewportView {
        let view = ViewportView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ViewportView, context: Context) {
        view.onCenterDelta = onCenterDelta
        view.scheduleMeasurement()
    }

    static func dismantleUIView(_ view: ViewportView, coordinator: ()) {
        view.onCenterDelta = nil
    }

    final class ViewportView: UIView {
        var onCenterDelta: (@MainActor (CGFloat) -> Void)?
        private var measurementScheduled = false
        private var lastDelta: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            lastDelta = nil
            scheduleMeasurement()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleMeasurement()
        }

        func scheduleMeasurement() {
            guard !measurementScheduled else { return }
            measurementScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                measurementScheduled = false
                guard let window, bounds.width > 0 else { return }
                let delta = window.bounds.midX - convert(bounds, to: window).midX
                if let lastDelta, abs(delta - lastDelta) <= 0.125 { return }
                lastDelta = delta
                onCenterDelta?(delta)
            }
        }
    }
}
#endif
