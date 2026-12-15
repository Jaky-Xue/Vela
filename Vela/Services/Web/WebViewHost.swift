//
//  WebViewHost.swift
//  Vela
//
//  Hosts a tab's pooled `WKWebView` inside SwiftUI.
//  Refresh styling stays on the host's indicator, outside the page's insets.
//
//  The web surface belongs to the tab, not to the view tree, so the
//  representable here is an attachment point rather than an owner — and an
//  attachment point is *all* it is. It does not start loads.
//
//  That is a correction, not a simplification. This view used to load the tab's
//  URL itself whenever the hosted web view had no committed URL, on the theory
//  that a tab could arrive on screen with a URL and no page. Two things were
//  wrong with it:
//
//    * `webView.url == nil` stays true after a *failed* provisional navigation,
//      so the guard re-armed every time a load failed. A failure sets
//      `tab.isLoading` back to false, the shell observes that, the body
//      re-evaluates, and the view issued the request again — an unbounded retry
//      loop that also cleared `lastError` on each attempt, which is why a site
//      that could not be reached showed a permanently blank page rather than an
//      error.
//    * On success it raced `TabManager.load(url:in:)`, which had already issued
//      the same request, because `isLoading` is not reliably true at the instant
//      the request is handed over.
//
//  Starting the load belongs to the tab's lifecycle, where it happens whether or
//  not the tab is on screen. `TabManager` starts it and `activateTab` re-starts
//  it for a cold tab; see `BrowserTabState.needsPageFetch`.
//
//  Why a container view rather than returning the `WKWebView` directly from
//  `makeUIView`: SwiftUI calls `makeUIView` once per representable identity, but
//  `TabManager` creates and replaces a tab's web view under memory pressure. A
//  container lets the host swap which web view is attached without SwiftUI
//  tearing the representable down, which is what keeps the page from reloading
//  every time the tab strip changes.
//

import SwiftUI
import UIKit
import WebKit

struct WebViewHost: UIViewRepresentable {
    @Environment(\.browserReduceTransparency) private var reduceTransparency
    @Environment(\.browserPalette) private var palette
    /// The web view to display. May change between updates when a tab is
    /// discarded and rebuilt.
    let webView: WKWebView
    /// Where the page's content should start, measured from the *window's*
    /// top edge.
    ///
    /// Absolute rather than a scroll inset because the host cannot assume
    /// where SwiftUI places it: the shell asks for an edge-to-edge host, but
    /// whether the representable actually starts at the window's top edge or
    /// at the safe-area rectangle is a layout detail. The container subtracts
    /// its own position from this value, so the same number produces the
    /// right inset in either arrangement — and, together with the reserved
    /// strip, never double-counts the status bar.
    let topContentOffset: CGFloat
    /// Whether 全局顶部保护 is on: the page starts below the status bar and
    /// never paints under the clock.
    ///
    /// The strip is measured from the *window*, and from the container's own
    /// position in it: the shell is laid out inside the safe area, so a
    /// `GeometryReader` placed in it reports zero insets, and a host that is
    /// already below the status bar must not reserve the strip a second time.
    ///
    /// Off, the web view owns the whole container and the page scrolls under
    /// the clock with only the scroll inset keeping its first line clear.
    /// On, the web view's own frame is pulled below the uncovered part of the
    /// strip and the container clips, so the page never renders there at all
    /// and the shell's surface colour shows.
    let protectsStatusBar: Bool
    /// The status-bar strip, measured from the window's top edge.
    ///
    /// Passed by the shell as well as read from the window: the two come from
    /// different measurements, and a first layout pass can see either one as
    /// zero. Taking the larger of the two is what keeps 全局顶部保护 from
    /// deciding there is no strip to reserve and leaving the page under the
    /// clock.
    let statusBarStrip: CGFloat
    // The page owns the whole bottom edge. Nothing is reserved for the
    // command bar and nothing for the home indicator: the page paints to the
    // screen's edge, and the bar floats over it as separate glass pieces.
    // The strip that used to be reserved here was visible as a band that did
    // not belong to the page; the bottom could not be given back without it.
    /// The colour the page paints behind itself, used behind the document
    /// while it bounces. The page itself covers the screen, so the bar samples
    /// the document rather than a painted strip.
    let pageColor: Color
    /// Whether 强制网页缩放 is on. It does not pick a factor; it removes the
    /// page's zoom lock so the standard pinch gesture works.
    let allowsGestureZoom: Bool
    /// Reports scroll offset changes so the toolbar can react without a message
    /// round-trip on every frame.
    let onScroll: ((Double) -> Void)?
    /// Reports load progress in 0...1.
    ///
    /// Observed from the web view rather than read off the tab, because the tab
    /// only ever learns that a load started and that it finished — so a progress
    /// line fed from the tab sits at zero and then snaps to full.
    let onProgress: ((Double) -> Void)?
    /// 下拉刷新. Called when the page is pulled down past its top by more than
    /// the trigger distance and released; nil turns the gesture off.
    ///
    /// Drawn and detected by the host rather than with a `UIRefreshControl`:
    /// a refresh control works by changing the scroll view's top inset, and
    /// the top inset here is owned by the container (`updateTopLayout`), which
    /// would fight it on every layout pass.
    var onPullToRefresh: (() -> Void)? = nil
    var canHostWebView: @MainActor () -> Bool = { true }

    func makeUIView(context: Context) -> WebViewContainerView {
        let container = WebViewContainerView()
        container.backgroundColor = .clear
        return container
    }

    func updateUIView(_ container: WebViewContainerView, context: Context) {
        container.canHostWebView = canHostWebView
        guard canHostWebView() else { return }
        // Restart the observation whenever the hosted web view changes, which
        // happens when a tab is discarded and rebuilt.
        if context.coordinator.observedWebView !== webView {
            context.coordinator.observe(webView: webView, onScroll: onScroll, onProgress: onProgress)
        }
        container.attach(webView)
        container.topContentOffset = topContentOffset
        container.protectsStatusBar = protectsStatusBar
        container.statusBarStrip = statusBarStrip
        container.pullReducesTransparency = reduceTransparency
        container.pullSurface = UIColor(palette.card)
        container.pullAccent = UIColor(palette.accent)
        context.coordinator.configurePullToRefresh(
            webView: webView,
            container: container,
            handler: onPullToRefresh
        )

        let pageColour = UIColor(pageColor)
        // Overscroll shows the colour WebKit paints behind the document;
        // matching it to the page keeps a dark site from flashing white at
        // either end of a bounce.
        if webView.underPageBackgroundColor != pageColour {
            webView.underPageBackgroundColor = pageColour
        }
        // The view's own background is the second place white comes from: a
        // page's composited layer that is transparent in the wrong spot — a
        // rounded card, an embedded frame, a dialog's backdrop — shows this
        // colour, and it is white until someone says otherwise. It is the
        // app's canvas, not the page's: a page's own sample can name a white
        // surface it paints in a corner, and painting that behind the whole
        // document is exactly how a dark page grows a pale rectangle. The
        // web view's forced appearance resolves this colour, so the canvas is
        // black in dark mode and white in light.
        let canvasColour = UIColor.systemBackground
        if webView.backgroundColor != canvasColour {
            webView.backgroundColor = canvasColour
        }
        // The scroll view sits between the page and that background, and it
        // carries a surface of its own. Left as it was, a page layer that is
        // transparent in the wrong spot shows the scroll view instead of the
        // canvas — the third place a pale rectangle can come from.
        if webView.scrollView.backgroundColor != .clear {
            webView.scrollView.backgroundColor = .clear
        }

        let scrollView = webView.scrollView
        // WebKit's own inset adjustment is off: the container owns the top,
        // because it is the only view that knows where it sits relative to the
        // window's status bar.
        if scrollView.contentInsetAdjustmentBehavior != .never {
            scrollView.contentInsetAdjustmentBehavior = .never
        }

        // Applying the zoom is deliberately not part of this update path.
        // SwiftUI re-runs it for every shell change — opening the omnibox,
        // raising the keyboard, a tab switch — and touching the scroll view's
        // zoom on each of those was enough to keep the layout machinery
        // re-entering itself. The host configures the limits once per hosted
        // web view/switch pair; the coordinator re-establishes them after each
        // document load, when WebKit resets them.
        context.coordinator.applyGestureZoomIfNeeded(webView, enabled: allowsGestureZoom)
    }

    static func dismantleUIView(_ container: WebViewContainerView, coordinator: Coordinator) {
        // Detach without destroying: the web view belongs to the tab pool and
        // outlives this view.
        container.detachWebView()
        coordinator.stopObserving()
        coordinator.stopPullToRefresh()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// Observes a hosted web view's scroll offset and load progress.
    ///
    /// KVO on `contentOffset` rather than the injected scroll script: the offset
    /// is a property of the view, so observing it directly is both simpler and
    /// immune to a page that swallows scroll events or never installs the
    /// script. Progress is observed for the same reason — `estimatedProgress` is
    /// a `WKWebView` property, so there is nothing for a page to opt out of.
    final class Coordinator: NSObject {
        private(set) var observedWebView: WKWebView?

        // 下拉刷新 state.
        private weak var pullWebView: WKWebView?
        private weak var pullContainer: WebViewContainerView?
        private var pullHandler: (() -> Void)?
        /// Whether the current drag began with the page at its top. A drag that
        /// began mid-page and bounced at the top is a fling, not a pull.
        private var pullBeganAtTop = false
        private var pullArmed = false
        private var pullFeedback: UISelectionFeedbackGenerator?
        static let pullTriggerDistance: CGFloat = 84

        @MainActor
        func configurePullToRefresh(
            webView: WKWebView,
            container: WebViewContainerView,
            handler: (() -> Void)?
        ) {
            pullHandler = handler
            pullContainer = container
            guard pullWebView !== webView else { return }
            pullWebView?.scrollView.panGestureRecognizer.removeTarget(self, action: #selector(handlePullPan(_:)))
            pullWebView = webView
            webView.scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePullPan(_:)))
        }

        @MainActor
        func stopPullToRefresh() {
            pullWebView?.scrollView.panGestureRecognizer.removeTarget(self, action: #selector(handlePullPan(_:)))
            pullWebView = nil
            pullHandler = nil
            pullBeganAtTop = false
            pullArmed = false
            pullContainer?.endPullIndicator(triggered: false)
        }

        @MainActor
        @objc private func handlePullPan(_ pan: UIPanGestureRecognizer) {
            guard let webView = pullWebView, let container = pullContainer else { return }
            let scrollView = webView.scrollView
            let distance = -(scrollView.contentOffset.y + scrollView.contentInset.top)
            let trigger = Self.pullTriggerDistance

            switch pan.state {
            case .began:
                pullBeganAtTop = pullHandler != nil && distance >= -1
                pullArmed = false
                if pullBeganAtTop {
                    if pullFeedback == nil { pullFeedback = UISelectionFeedbackGenerator() }
                    pullFeedback?.prepare()
                }
            case .changed:
                guard pullBeganAtTop else { return }
                container.updatePullIndicator(distance: distance, trigger: trigger)
                if distance >= trigger, !pullArmed {
                    pullArmed = true
                    pullFeedback?.selectionChanged()
                } else if distance < trigger * 0.8, pullArmed {
                    pullArmed = false
                }
            case .ended:
                guard pullBeganAtTop else { return }
                pullBeganAtTop = false
                let fire = distance >= trigger && pullHandler != nil
                container.endPullIndicator(triggered: fire)
                pullArmed = false
                if fire { pullHandler?() }
            default:
                guard pullBeganAtTop else { return }
                pullBeganAtTop = false
                pullArmed = false
                container.endPullIndicator(triggered: false)
            }
        }
        private var offsetObservation: NSKeyValueObservation?
        private var pendingOffset: Double?
        private var scrollDeliveryTask: Task<Void, Never>?
        private var progressObservation: NSKeyValueObservation?
        /// Progress arrives on every WebKit tick. The shell is an observable
        /// object, so writing each tick invalidates the whole view tree tens of
        /// times a second. Deliver at most ten per second, except for the two
        /// edges (start and finish) which must be immediate.
        private var latestProgress: Double = 0
        private var lastProgressDelivery: TimeInterval = 0
        private var progressDeliveryTask: Task<Void, Never>?
        private var progressHandler: ((Double) -> Void)?

        private var zoomedWebView: WKWebView?
        private var appliedGestureZoom: Bool?
        private var zoomedUrl: String?
        /// The scroll view's own limits before 强制缩放 changed them, so
        /// turning the switch off restores what the page asked for.
        private var originalZoomRange: (min: CGFloat, max: CGFloat)?

        func observe(webView: WKWebView, onScroll: ((Double) -> Void)?, onProgress: ((Double) -> Void)?) {
            stopObserving()
            observedWebView = webView
            progressHandler = onProgress
            // A different web view has its own scroll view and its own zoom.
            zoomedWebView = nil
            appliedGestureZoom = nil
            zoomedUrl = nil
            originalZoomRange = nil

            if let onScroll {
                offsetObservation = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                    // Normalised against the top inset, so the number the shell
                    // sees is the distance from the document's own top rather
                    // than the raw offset — which starts at minus the inset,
                    // since the scroll view rests there when the page is at
                    // its top.
                    let offset = Double(scrollView.contentOffset.y + scrollView.contentInset.top)
                    let enqueue: @MainActor () -> Void = { [weak self] in
                        guard let self else { return }
                        self.pendingOffset = offset
                        guard self.scrollDeliveryTask == nil else { return }
                        self.scrollDeliveryTask = Task { @MainActor [weak self] in
                            guard !Task.isCancelled, let self else { return }
                            let latest = self.pendingOffset
                            self.pendingOffset = nil
                            self.scrollDeliveryTask = nil
                            if let latest { onScroll(latest) }
                        }
                    }
                    if Thread.isMainThread {
                        MainActor.assumeIsolated { enqueue() }
                    } else {
                        Task { @MainActor in enqueue() }
                    }
                }
            }

            if let onProgress {
                // `initial` so a tab that is already mid-load when it becomes
                // visible reports where it actually is rather than waiting for
                // the next change.
                progressObservation = webView.observe(\.estimatedProgress, options: [.new, .initial]) { [weak self] webView, _ in
                    let progress = webView.estimatedProgress
                    let applyProgress: @MainActor () -> Void = { [weak self] in
                        guard let self else { return }
                        // A new load resets WebKit's scroll view limits; drop the
                        // cache so the next update re-establishes them.
                        if progress <= 0.01 {
                            self.zoomedWebView = nil
                            self.appliedGestureZoom = nil
                            self.zoomedUrl = nil
                        }
                        self.receiveProgress(progress)
                    }
                    if Thread.isMainThread {
                        MainActor.assumeIsolated { applyProgress() }
                    } else {
                        Task { @MainActor in applyProgress() }
                    }
                }
            }
        }

        /// Configures the pinch limits once per web view/switch pair.
        ///
        /// Nothing is applied on every layout pass: opening the omnibox or
        /// raising the keyboard re-runs the host, and touching the scroll
        /// view's zoom on each of those was what made input focus unstable.
        func applyGestureZoomIfNeeded(_ webView: WKWebView, enabled: Bool) {
            let url = webView.url?.absoluteString ?? ""
            if zoomedWebView === webView,
               appliedGestureZoom == enabled,
               zoomedUrl == url {
                return
            }
            let scrollView = webView.scrollView
            guard webView.window != nil, scrollView.bounds.width > 0 else { return }

            if enabled {
                if originalZoomRange == nil {
                    originalZoomRange = (scrollView.minimumZoomScale, scrollView.maximumZoomScale)
                }
                scrollView.minimumZoomScale = 0.5
                scrollView.maximumZoomScale = 3.0
                scrollView.pinchGestureRecognizer?.isEnabled = true
            } else {
                if let original = originalZoomRange {
                    if abs(scrollView.zoomScale - 1) > 0.001 {
                        scrollView.setZoomScale(1, animated: false)
                    }
                    scrollView.minimumZoomScale = original.min
                    scrollView.maximumZoomScale = original.max
                    originalZoomRange = nil
                }
                // Never forced on this view: leave the page's own limits alone.
            }
            zoomedWebView = webView
            appliedGestureZoom = enabled
            zoomedUrl = url
        }

        func stopObserving() {
            offsetObservation?.invalidate()
            offsetObservation = nil
            scrollDeliveryTask?.cancel()
            scrollDeliveryTask = nil
            pendingOffset = nil
            progressObservation?.invalidate()
            progressObservation = nil
            progressDeliveryTask?.cancel()
            progressDeliveryTask = nil
            progressHandler = nil
            latestProgress = 0
            lastProgressDelivery = 0
            observedWebView = nil
            zoomedWebView = nil
            appliedGestureZoom = nil
            zoomedUrl = nil
            originalZoomRange = nil
        }

        private func receiveProgress(_ progress: Double) {
            guard progressHandler != nil else { return }
            latestProgress = progress
            let now = Date().timeIntervalSinceReferenceDate
            let isEdge = progress <= 0.01 || progress >= 0.999
            if isEdge || now - lastProgressDelivery >= 0.1 {
                deliverProgress()
            } else if progressDeliveryTask == nil {
                progressDeliveryTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled else { return }
                    self?.progressDeliveryTask = nil
                    self?.deliverProgress()
                }
            }
        }

        private func deliverProgress() {
            progressDeliveryTask?.cancel()
            progressDeliveryTask = nil
            guard let handler = progressHandler else { return }
            lastProgressDelivery = Date().timeIntervalSinceReferenceDate
            let value = latestProgress
            Task { @MainActor in
                handler(value)
            }
        }

        deinit {
            scrollDeliveryTask?.cancel()
            offsetObservation?.invalidate()
            progressObservation?.invalidate()
            progressDeliveryTask?.cancel()
        }
    }
}

/// A view that hosts exactly zero or one pooled web view as a subview.
final class WebViewContainerView: UIView {
    private weak var attachedWebView: WKWebView?
    /// The top constraint's constant carries `reservedTop` across re-attaches,
    /// so a web view swapped in under memory pressure lands below the strip
    /// the previous one was held to.
    private var topConstraint: NSLayoutConstraint?

    /// Where the page's content should start, from the window's top edge.
    var topContentOffset: CGFloat = 0 {
        didSet { if abs(topContentOffset - oldValue) > 0.5 { updateTopLayout() } }
    }

    /// Whether the page is held below the status bar.
    var protectsStatusBar: Bool = false {
        didSet { if protectsStatusBar != oldValue { updateTopLayout() } }
    }

    /// The status-bar strip as the shell measured it. The window's own inset is
    /// used as well; the larger of the two wins, so a first pass that reads
    /// either as zero cannot leave the page under the clock.
    var statusBarStrip: CGFloat = 0 {
        didSet { if abs(statusBarStrip - oldValue) > 0.5 { updateTopLayout() } }
    }

    /// How much of the container's top the web view is held below.
    private var reservedTop: CGFloat = 0 {
        didSet { topConstraint?.constant = reservedTop }
    }

    /// Observes the window's safe area, so a pass that ran before the insets
    /// resolved is corrected even if no frame change follows.
    private var safeAreaObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var keyboardChangeObserver: NSObjectProtocol?
    private nonisolated(unsafe) var keyboardHideObserver: NSObjectProtocol?
    private var lastKeyboardFrameOnScreen: CGRect?
    private var keyboardBottomInset: CGFloat = 0

    private var pendingRestoredDocumentOffsetY: CGFloat?
    var canHostWebView: @MainActor () -> Bool = { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        safeAreaObservation?.invalidate()
        safeAreaObservation = window?.observe(\.safeAreaInsets, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.setNeedsLayout()
            }
        }
        if window != nil {
            installKeyboardObserversIfNeeded()
            healDetachedWebViewIfNeeded()
        } else {
            removeKeyboardObservers()
            lastKeyboardFrameOnScreen = nil
        }
        guard canHostWebView() else { return }
        updateTopLayout()
        applyKeyboardBottomInset(animatedDuration: 0)
        restorePendingDocumentOffsetIfReady()
    }

    deinit {
        if let keyboardChangeObserver {
            NotificationCenter.default.removeObserver(keyboardChangeObserver)
        }
        if let keyboardHideObserver {
            NotificationCenter.default.removeObserver(keyboardHideObserver)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard canHostWebView() else { return }
        // The container's position and the window's safe area can change
        // without a window change: rotation, a call banner, the status bar
        // coming back from a fullscreen video, a Stage Manager resize.
        healDetachedWebViewIfNeeded()
        updateTopLayout()
        applyKeyboardBottomInset(animatedDuration: 0)
        restorePendingDocumentOffsetIfReady()
    }

    /// Resolves both halves of the top layout from the window.
    ///
    /// * The **reserved strip** is the part of the status bar this container
    ///   does not already sit below. A host SwiftUI placed edge to edge needs
    ///   the full inset; one already laid out inside the safe area needs
    ///   nothing. Reserving the full inset without this subtraction doubled
    ///   the gap.
    /// * The **scroll inset** is whatever remains between the web view's top
    ///   and the requested content offset. It is applied only when it changes,
    ///   so a layout pass cannot chase itself.
    private func updateTopLayout() {
        guard let window else { return }

        let originY = convert(CGPoint.zero, to: window).y
        let resolved = Self.topLayout(
            originY: originY,
            safeTop: window.safeAreaInsets.top,
            statusBarStrip: statusBarStrip,
            desiredContentTop: topContentOffset,
            protectsStatusBar: protectsStatusBar
        )
        if abs(reservedTop - resolved.reserved) > 0.5 {
            reservedTop = resolved.reserved
        }
        clipsToBounds = resolved.reserved > 0.5

        if let scrollView = attachedWebView?.scrollView,
           abs(scrollView.contentInset.top - resolved.inset) > 0.5 {
            scrollView.contentInset.top = resolved.inset
            scrollView.verticalScrollIndicatorInsets.top = resolved.inset
        }
    }

    /// The pure arithmetic behind the top layout.
    ///
    /// Split out so the four arrangements — edge-to-edge or already inside the
    /// safe area, protection on or off — are pinned by tests rather than only
    /// by trying them on a device.
    nonisolated static func topLayout(
        originY: CGFloat,
        safeTop: CGFloat,
        statusBarStrip: CGFloat? = nil,
        desiredContentTop: CGFloat,
        protectsStatusBar: Bool
    ) -> (reserved: CGFloat, inset: CGFloat) {
        // Two measurements of the same strip, taken in different places. The
        // larger one wins: a zero from either source is a timing artefact, not
        // an answer.
        let strip = max(0, max(safeTop, statusBarStrip ?? 0))
        let reserved = protectsStatusBar ? max(0, strip - originY) : 0
        let desired = max(0, desiredContentTop)
        let inset = max(0, desired - (originY + reserved))
        return (reserved, inset)
    }

    /// Attaches `webView` as the sole subview, adding it when it is not
    /// already attached or if an external preview container detached it.
    ///
    /// Re-adding the same instance when it is already a subview would reset its
    /// frame and, on a web view mid-load, can drop the current input connection.
    func attach(_ webView: WKWebView) {
        guard canHostWebView() else { return }
        if attachedWebView === webView, webView.superview === self {
            return
        }
        if attachedWebView === webView {
            attachedWebView = nil
            topConstraint = nil
        } else {
            detachWebView()
        }

        (webView.superview as? MiniWindowWebContainerView)?.detachWebView()
        pendingRestoredDocumentOffsetY = MiniWindowWebContainerView.consumeSavedDocumentOffset(for: webView)

        webView.removeFromSuperview()
        webView.isHidden = false
        webView.alpha = 1
        webView.transform = .identity
        webView.isUserInteractionEnabled = true
        webView.autoresizingMask = []
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        let top = webView.topAnchor.constraint(equalTo: topAnchor, constant: reservedTop)
        NSLayoutConstraint.activate([
            top,
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        topConstraint = top
        attachedWebView = webView
        webView.scrollView.keyboardDismissMode = .interactive
        // A re-attached web view inherits this container's current strip and
        // any active docked keyboard scroll inset (without shrinking viewport).
        updateTopLayout()
        applyKeyboardBottomInset(animatedDuration: 0)
        setNeedsLayout()
    }

    private func healDetachedWebViewIfNeeded() {
        guard window != nil, let webView = attachedWebView, webView.superview !== self else {
            return
        }
        attachedWebView = nil
        topConstraint = nil
        attach(webView)
    }

    private func restorePendingDocumentOffsetIfReady() {
        guard let docY = pendingRestoredDocumentOffsetY,
              bounds.width > 1,
              bounds.height > 1,
              let webView = attachedWebView,
              webView.superview === self,
              abs(webView.bounds.width - bounds.width) <= 1.0 else {
            return
        }
        pendingRestoredDocumentOffsetY = nil
        let targetY = docY - webView.scrollView.contentInset.top
        webView.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
    }

    private func installKeyboardObserversIfNeeded() {
        if keyboardChangeObserver == nil {
            keyboardChangeObserver = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.handleKeyboardWillChangeFrame(notification)
                }
            }
        }
        if keyboardHideObserver == nil {
            keyboardHideObserver = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.handleKeyboardWillHide(notification)
                }
            }
        }
    }

    private func removeKeyboardObservers() {
        if let keyboardChangeObserver {
            NotificationCenter.default.removeObserver(keyboardChangeObserver)
            self.keyboardChangeObserver = nil
        }
        if let keyboardHideObserver {
            NotificationCenter.default.removeObserver(keyboardHideObserver)
            self.keyboardHideObserver = nil
        }
    }

    private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        lastKeyboardFrameOnScreen = value?.cgRectValue
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
        applyKeyboardBottomInset(animatedDuration: duration)
    }

    private func handleKeyboardWillHide(_ notification: Notification) {
        lastKeyboardFrameOnScreen = nil
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
        applyKeyboardBottomInset(animatedDuration: duration)
    }

    private func applyKeyboardBottomInset(animatedDuration: TimeInterval) {
        let inset: CGFloat
        if let window,
           !KeyboardGeometry.hasPresentedModal(in: window),
           let keyboardFrameOnScreen = lastKeyboardFrameOnScreen {
            let windowOnScreen = window.convert(window.bounds, to: window.screen.coordinateSpace)
            let viewOnScreen = convert(bounds, to: window.screen.coordinateSpace)
            // WebViewHost sets `contentInsetAdjustmentBehavior = .never`, so
            // UIKit does not add safeAreaInsets.bottom automatically.
            inset = KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboardFrameOnScreen,
                windowFrameOnScreen: windowOnScreen,
                viewFrameOnScreen: viewOnScreen,
                viewSafeAreaBottom: 0
            )
        } else {
            inset = 0
        }

        keyboardBottomInset = inset
        guard let webView = attachedWebView, webView.superview === self else { return }
        let scrollView = webView.scrollView
        guard abs(scrollView.contentInset.bottom - inset) > 0.5
                || abs(scrollView.verticalScrollIndicatorInsets.bottom - inset) > 0.5 else {
            return
        }

        let apply = {
            scrollView.contentInset.bottom = inset
            scrollView.verticalScrollIndicatorInsets.bottom = inset
        }
        if animatedDuration > 0.01 {
            UIView.animate(withDuration: animatedDuration, delay: 0, options: [.beginFromCurrentState]) {
                apply()
            }
        } else {
            apply()
        }
    }

    // MARK: 下拉刷新 indicator
    // Only the rendered indicator consumes theme values. The scroll
    // recognizer and inset calculations have no dependency on its styling.

    private var pullIndicator: UIVisualEffectView?
    private var pullIcon: UIImageView?
    var pullReducesTransparency = false
    var pullSurface: UIColor = .secondarySystemBackground
    var pullAccent: UIColor?

    private func makePullIndicator() -> UIVisualEffectView {
        if let pullIndicator { return pullIndicator }
        let indicator = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        indicator.layer.cornerRadius = BrowserPullIndicatorStyle.diameter / 2
        indicator.layer.cornerCurve = .continuous
        indicator.clipsToBounds = true
        indicator.isUserInteractionEnabled = false
        indicator.isAccessibilityElement = false
        indicator.alpha = 0
        let icon = UIImageView(image: UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: BrowserControlSize.tileSymbol, weight: .semibold)
        ))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .center
        icon.frame = CGRect(x: 0, y: 0, width: BrowserPullIndicatorStyle.diameter,
                            height: BrowserPullIndicatorStyle.diameter)
        indicator.contentView.addSubview(icon)
        addSubview(indicator)
        pullIndicator = indicator
        pullIcon = icon
        return indicator
    }

    /// Places the indicator under the page's top edge, following the pull.
    func updatePullIndicator(distance: CGFloat, trigger: CGFloat) {
        let indicator = makePullIndicator()
        bringSubviewToFront(indicator)
        let progress = max(0, min(1, distance / trigger))
        let size = BrowserPullIndicatorStyle.diameter
        let inset = attachedWebView?.scrollView.contentInset.top ?? 0
        let travel = min(max(0, distance), trigger * 1.4)
        indicator.layer.removeAllAnimations()
        indicator.transform = .identity
        indicator.frame = CGRect(
            x: (bounds.width - size) / 2,
            y: reservedTop + inset + max(6, travel / 2 - size / 2),
            width: size,
            height: size
        )
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        if pullReducesTransparency {
            if indicator.effect != nil { indicator.effect = nil }
            indicator.contentView.backgroundColor = pullSurface
        } else {
            if indicator.effect == nil { indicator.effect = UIBlurEffect(style: .systemThickMaterial) }
            indicator.contentView.backgroundColor = .clear
        }
        indicator.alpha = pullReducesTransparency && progress > 0 ? 1 : progress
        let armed = distance >= trigger
        pullIcon?.layer.removeAllAnimations()
        pullIcon?.transform = reduceMotion ? .identity
            : CGAffineTransform(rotationAngle: progress * 2 * .pi * BrowserPullIndicatorStyle.rotationTurns)
        pullIcon?.tintColor = armed ? (pullAccent ?? tintColor) : .secondaryLabel
        let scale = BrowserPullIndicatorStyle.armedScale
        indicator.transform = armed && !reduceMotion ? CGAffineTransform(scaleX: scale, y: scale) : .identity
    }

    /// Takes the indicator away: a quick spin when the pull fired, a fade
    /// when it was let go short of the trigger.
    func endPullIndicator(triggered: Bool) {
        guard let indicator = pullIndicator, indicator.alpha > 0 else { return }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        if triggered, !reduceMotion {
            UIView.animate(withDuration: BrowserMotion.pullSpin(reduceMotion), delay: 0, options: [.curveEaseInOut]) {
                self.pullIcon?.transform = CGAffineTransform(rotationAngle: 2 * .pi * BrowserPullIndicatorStyle.finishTurns)
            }
        }
        UIView.animate(
            withDuration: BrowserMotion.pullFade(reduceMotion),
            delay: triggered ? BrowserMotion.pullSpin(reduceMotion) : 0,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            indicator.alpha = 0
            let scale = BrowserPullIndicatorStyle.releasedScale
            indicator.transform = reduceMotion ? .identity : CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    /// Removes the web view from the hierarchy without releasing it.
    ///
    /// The removal is guarded on the web view still being *this* container's
    /// subview, because the ordering of SwiftUI teardown is not guaranteed: a
    /// tab switch builds the new host — which attaches the same pooled web view,
    /// moving it out of this one — before the old representable is dismantled.
    /// Removing unconditionally there would detach the web view from the host
    /// that just claimed it, and the tab would go blank until the next update
    /// pass happened to re-attach it.
    func detachWebView() {
        guard let webView = attachedWebView else { return }
        attachedWebView = nil
        if webView.superview === self {
            webView.scrollView.contentInset.bottom = 0
            webView.scrollView.verticalScrollIndicatorInsets.bottom = 0
            webView.removeFromSuperview()
        }
    }
}
