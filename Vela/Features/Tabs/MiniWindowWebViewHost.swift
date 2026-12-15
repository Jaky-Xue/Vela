//
//  MiniWindowWebViewHost.swift
//  Vela
//
//  Hosts a live pooled `WKWebView` inside the centered tab overview card as a
//  read-only live preview while preserving 100% deterministic ownership handoff
//  back to fullscreen `WebViewHost`.
//
//  Why no `CGAffineTransform` on `WKWebView` or an intermediate stage view:
//  - On iOS WebKit, scaling a `WKWebView` via `UIView.transform` inside a
//    clipped card causes WebKit's remote compositing tile calculation to clip
//    visible tiles to the unscaled card bounds (cropping the right and bottom
//    edges of the webpage).
//  - Sizing `webView.frame` directly to `container.bounds` with `.identity`
//    transform paints 100% of the card cleanly, and non-responsive wide pages
//    are fitted via `UIScrollView` visual zoom (`setZoomScale`), which works on
//    both mobile and desktop viewports.
//  - The shell's overlay state gates ownership through the SwiftUI transition.
//

import SwiftUI
import UIKit
import WebKit

struct MiniWindowWebViewHost: UIViewRepresentable {
    let webView: WKWebView
    let pageColor: Color
    let canHostWebView: @MainActor () -> Bool
    let onProgress: (@MainActor (Double) -> Void)?

    func makeUIView(context: Context) -> MiniWindowWebContainerView {
        let container = MiniWindowWebContainerView()
        container.backgroundColor = .clear
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        return container
    }

    func updateUIView(_ container: MiniWindowWebContainerView, context: Context) {
        container.canHostWebView = canHostWebView

        guard canHostWebView() else {
            container.detachWebView()
            context.coordinator.stopObserving()
            return
        }

        if context.coordinator.observedWebView !== webView {
            context.coordinator.observe(webView: webView, onProgress: onProgress)
        }

        container.attach(webView)

        let pageColour = UIColor(pageColor)
        if webView.underPageBackgroundColor != pageColour {
            webView.underPageBackgroundColor = pageColour
        }
        let canvasColour = UIColor.systemBackground
        if webView.backgroundColor != canvasColour {
            webView.backgroundColor = canvasColour
        }
        if webView.scrollView.backgroundColor != .clear {
            webView.scrollView.backgroundColor = .clear
        }
        if webView.scrollView.contentInsetAdjustmentBehavior != .never {
            webView.scrollView.contentInsetAdjustmentBehavior = .never
        }
    }

    static func dismantleUIView(_ container: MiniWindowWebContainerView, coordinator: Coordinator) {
        container.detachWebView()
        coordinator.stopObserving()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject {
        private(set) var observedWebView: WKWebView?
        private var progressObservation: NSKeyValueObservation?
        private var progressHandler: (@MainActor (Double) -> Void)?

        func observe(webView: WKWebView, onProgress: (@MainActor (Double) -> Void)?) {
            stopObserving()
            observedWebView = webView
            progressHandler = onProgress
            guard onProgress != nil else { return }

            progressObservation = webView.observe(\.estimatedProgress, options: [.new, .initial]) { [weak self] webView, _ in
                let progress = webView.estimatedProgress
                let deliver: @MainActor () -> Void = { [weak self] in
                    self?.progressHandler?(progress)
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { deliver() }
                } else {
                    Task { @MainActor in deliver() }
                }
            }
        }

        func stopObserving() {
            progressObservation?.invalidate()
            progressObservation = nil
            progressHandler = nil
            observedWebView = nil
        }

        deinit {
            progressObservation?.invalidate()
        }
    }
}

@MainActor
final class MiniWindowWebContainerView: UIView {
    private static let savedScrollOffsets = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()

    /// Consumes the normalized document scroll offset captured before entering
    /// the overview so fullscreen `WebViewContainerView` restores the exact
    /// reading position.
    static func consumeSavedDocumentOffset(for webView: WKWebView) -> CGFloat? {
        guard let number = savedScrollOffsets.object(forKey: webView) else { return nil }
        savedScrollOffsets.removeObject(forKey: webView)
        return CGFloat(number.doubleValue)
    }

    var canHostWebView: @MainActor () -> Bool = { true }

    private weak var attachedWebView: WKWebView?
    private var savedZoom: (scale: CGFloat, min: CGFloat, max: CGFloat)?
    private var didApplyFitZoom = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard canHostWebView() else {
            detachWebView()
            return
        }
        applyDirectCardLayout()
    }

    func attach(_ webView: WKWebView) {
        guard canHostWebView() else {
            detachWebView()
            return
        }
        // Never yank a web view out of an active HTML5 fullscreen media session.
        if webView.fullscreenState != .notInFullscreen {
            return
        }

        let needsAttach = attachedWebView !== webView || webView.superview !== self
        if needsAttach {
            detachWebView()
            (webView.superview as? MiniWindowWebContainerView)?.detachWebView()

            let scrollView = webView.scrollView
            if Self.savedScrollOffsets.object(forKey: webView) == nil {
                let docOffsetY = max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
                Self.savedScrollOffsets.setObject(NSNumber(value: Double(docOffsetY)), forKey: webView)
            }

            webView.removeFromSuperview()
            webView.isHidden = false
            webView.alpha = 1
            webView.transform = .identity
            // Disable autoresizingMask so initial `0x0 -> cardBounds` layout
            // transitions never double or distort the web view's frame.
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.autoresizingMask = []

            savedZoom = (scrollView.zoomScale, scrollView.minimumZoomScale, scrollView.maximumZoomScale)
            didApplyFitZoom = false
            scrollView.contentInset = .zero
            scrollView.verticalScrollIndicatorInsets = .zero

            addSubview(webView)
            attachedWebView = webView

            if let savedNumber = Self.savedScrollOffsets.object(forKey: webView) {
                let docY = CGFloat(savedNumber.doubleValue)
                scrollView.setContentOffset(CGPoint(x: 0, y: docY), animated: false)
            }
        }

        webView.isUserInteractionEnabled = false
        applyDirectCardLayout()
    }

    func detachWebView() {
        guard let webView = attachedWebView else { return }
        attachedWebView = nil
        let originalZoom = savedZoom
        let restoreZoom = didApplyFitZoom
        savedZoom = nil
        didApplyFitZoom = false
        guard webView.superview === self else { return }

        if restoreZoom, let originalZoom {
            let scrollView = webView.scrollView
            scrollView.maximumZoomScale = max(scrollView.maximumZoomScale, originalZoom.max)
            scrollView.minimumZoomScale = min(scrollView.minimumZoomScale, originalZoom.min)
            scrollView.setZoomScale(originalZoom.scale, animated: false)
            scrollView.minimumZoomScale = originalZoom.min
            scrollView.maximumZoomScale = originalZoom.max
        }
        webView.isUserInteractionEnabled = true
        webView.removeFromSuperview()
    }

    private func applyDirectCardLayout() {
        guard bounds.width > 1, bounds.height > 1,
              let webView = attachedWebView, webView.superview === self else { return }
        let targetFrame = CGRect(origin: .zero, size: bounds.size)
        if webView.frame != targetFrame {
            webView.frame = targetFrame
            webView.setNeedsLayout()
            webView.layoutIfNeeded()
        }

        // If a fixed-width / desktop document overflows the narrower card
        // horizontally at 1x zoom, visually zoom the scroll view down so 100%
        // of the horizontal page width remains visible without right-edge crop.
        let scrollView = webView.scrollView
        let contentWidth = scrollView.zoomScale > 0.01
            ? (scrollView.contentSize.width / scrollView.zoomScale)
            : scrollView.contentSize.width
        if contentWidth > bounds.width + 6 {
            let fitScale = max(0.35, min(1.0, bounds.width / contentWidth))
            if abs(scrollView.zoomScale - fitScale) > 0.01 {
                if scrollView.maximumZoomScale < fitScale {
                    scrollView.maximumZoomScale = fitScale
                }
                if scrollView.minimumZoomScale > fitScale {
                    scrollView.minimumZoomScale = fitScale
                }
                scrollView.setZoomScale(fitScale, animated: false)
                didApplyFitZoom = true
            }
        }
    }
}
