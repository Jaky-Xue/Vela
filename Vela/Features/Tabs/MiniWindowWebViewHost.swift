//
//  MiniWindowWebViewHost.swift
//  Vela
//
//  Hosts a live pooled `WKWebView` inside a tab overview card as a read-only,
//  proportionally scaled live preview (keeping animations and playing media
//  alive while letting the overview own 100% of tap/swipe gestures cleanly).
//
//  Design guarantees:
//  - Zero CSS reflow on entering/leaving overview: the `WKWebView` keeps the
//    full screen viewport width inside a `stageView` scaled via
//    `CGAffineTransform`, while `webView.transform` itself remains `.identity`.
//  - Safe single-superview handoff: `detachWebView()` only removes the web view
//    when it is still hosted inside this container's `stageView`, and restores
//    `isUserInteractionEnabled = true` for seamless fullscreen return.
//

import SwiftUI
import UIKit
import WebKit

struct MiniWindowWebViewHost: UIViewRepresentable {
    let webView: WKWebView
    let viewportSize: CGSize
    let pageColor: Color
    let onProgress: (@MainActor (Double) -> Void)?

    func makeUIView(context: Context) -> MiniWindowWebContainerView {
        let container = MiniWindowWebContainerView()
        container.backgroundColor = .clear
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        return container
    }

    func updateUIView(_ container: MiniWindowWebContainerView, context: Context) {
        if context.coordinator.observedWebView !== webView {
            context.coordinator.observe(webView: webView, onProgress: onProgress)
        }

        container.viewportSize = viewportSize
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

final class MiniWindowWebContainerView: UIView {
    private let stageView = UIView()
    private weak var attachedWebView: WKWebView?

    var viewportSize: CGSize = .zero {
        didSet {
            if abs(viewportSize.width - oldValue.width) > 0.5
                || abs(viewportSize.height - oldValue.height) > 0.5 {
                setNeedsLayout()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        stageView.backgroundColor = .clear
        stageView.clipsToBounds = false
        stageView.isUserInteractionEnabled = false
        addSubview(stageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyScaledStageLayout()
    }

    func attach(_ webView: WKWebView) {
        let needsAttach = attachedWebView !== webView || webView.superview !== stageView
        if needsAttach {
            detachWebView()
            webView.removeFromSuperview()
            webView.transform = .identity
            webView.translatesAutoresizingMaskIntoConstraints = true
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            webView.scrollView.contentInset = .zero
            webView.scrollView.verticalScrollIndicatorInsets = .zero
            stageView.addSubview(webView)
            attachedWebView = webView
        }
        webView.isUserInteractionEnabled = false
        applyScaledStageLayout()
    }

    func detachWebView() {
        guard let webView = attachedWebView else { return }
        attachedWebView = nil
        if webView.superview === stageView {
            webView.isUserInteractionEnabled = true
            webView.removeFromSuperview()
        }
    }

    private func applyScaledStageLayout() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let resolvedViewport = viewportSize.width > 1 ? viewportSize : bounds.size
        let transformInfo = TabOverviewMetrics.miniWindowViewportTransform(
            cardFaceSize: bounds.size,
            viewportSize: resolvedViewport
        )
        let targetBounds = CGRect(origin: .zero, size: transformInfo.logicalSize)
        let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        let targetTransform = CGAffineTransform(
            scaleX: transformInfo.scale,
            y: transformInfo.scale
        )

        if stageView.bounds != targetBounds
            || stageView.center != targetCenter
            || stageView.transform != targetTransform {
            stageView.transform = .identity
            stageView.bounds = targetBounds
            stageView.center = targetCenter
            stageView.transform = targetTransform
        }
        if let webView = attachedWebView, webView.frame != stageView.bounds {
            webView.frame = stageView.bounds
        }
    }
}
