//
//  EdgeSwipeBackBridge.swift
//  Vela
//
//  The global screen-edge pan that goes back, bridged to UIKit.
//

import SwiftUI
import UIKit

/// Snapshot of an in-flight left-edge swipe reported to the browser shell.
struct EdgeSwipeBackSample: Equatable {
    /// Positive rightward horizontal drag distance from the touch origin.
    var translation: CGFloat
    /// Finger Y coordinate in the host root view's coordinate space.
    var locationY: CGFloat
    /// Total height of the host root view.
    var containerHeight: CGFloat
}

// MARK: - Screen-edge swipe back

/// The global screen-edge swipe that goes back, bridged to UIKit.
///
/// SwiftUI has no reliable edge-pan gesture, and a SwiftUI overlay strip along
/// the edge would swallow taps along the leading side of web documents and
/// native controls. Instead, a `LeftEdgeBackGestureRecognizer` is attached to
/// the view directly below `UIWindow` so it observes touches across every
/// in-hierarchy browser layer (web pages, home, search, find bar, tab overview,
/// sidebar, QR scanner, and novel reader) without adding a hit-testing overlay.
/// Modal sheets presented by UIKit live in a separate presentation container,
/// so their native sheet gestures stay untouched.
struct EdgeSwipeBackBridge: UIViewRepresentable {
    var isEnabled: Bool
    /// Leading bezel activation width in points. Tighter on horizontal-swipe
    /// surfaces (e.g. tab deck or paged reader) so inner drags never conflict.
    var edgeWidth: CGFloat = 44
    /// Live finger metrics during tracking.
    var onChanged: (EdgeSwipeBackSample) -> Void = { _ in }
    /// The final distance and horizontal velocity at release.
    var onEnded: (CGFloat, CGFloat) -> Void = { _, _ in }
    /// A cancelled or interrupted recognition — spring back cleanly.
    var onCancelled: () -> Void = {}

    func makeUIView(context: Context) -> EdgeSwipeBridgeView {
        let view = EdgeSwipeBridgeView()
        view.backgroundColor = .clear
        // The bridge has no touch role of its own: the recognizer lives on the
        // window-level ancestor, and this probe must never intercept taps.
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onMoveToWindow = { coordinator.attach(from: view) }
        coordinator.parent = self
        return view
    }

    func updateUIView(_ view: EdgeSwipeBridgeView, context: Context) {
        context.coordinator.parent = self
        if let recognizer = context.coordinator.recognizer {
            recognizer.edgeWidth = edgeWidth
            recognizer.isEnabled = isEnabled
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: EdgeSwipeBackBridge?
        var recognizer: LeftEdgeBackGestureRecognizer?

        /// Installs the recognizer on the view directly below `UIWindow` and
        /// re-attaches whenever SwiftUI moves the bridge into a new window.
        func attach(from bridgeView: UIView) {
            if recognizer == nil {
                let edge = LeftEdgeBackGestureRecognizer(
                    target: self,
                    action: #selector(edgePanned(_:))
                )
                edge.edgeWidth = parent?.edgeWidth ?? 44
                edge.delegate = self
                recognizer = edge
            }
            guard let recognizer else { return }

            var root = bridgeView
            while let superview = root.superview, !(superview is UIWindow) {
                root = superview
            }
            if recognizer.view !== root {
                recognizer.view?.removeGestureRecognizer(recognizer)
                root.addGestureRecognizer(recognizer)
            }
            recognizer.edgeWidth = parent?.edgeWidth ?? 44
            recognizer.isEnabled = parent?.isEnabled ?? false
        }

        @objc private func edgePanned(_ sender: LeftEdgeBackGestureRecognizer) {
            let translation = max(0, sender.translation(in: sender.view).x)
            let height = sender.view?.bounds.height ?? 0
            let locationY = sender.currentLocation.y

            switch sender.state {
            case .began, .changed:
                parent?.onChanged(
                    EdgeSwipeBackSample(
                        translation: translation,
                        locationY: locationY,
                        containerHeight: height
                    )
                )
            case .ended:
                let velocity = sender.velocity(in: sender.view).x
                parent?.onEnded(translation, velocity)
            case .cancelled, .failed:
                parent?.onCancelled()
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            false
        }

        /// When a drag starts inside the leading edge band, require competing
        /// pan gestures (such as web carousels or the tab deck scroll view) to
        /// wait the initial 6 pt direction test. Touches outside the edge band
        /// return `false` immediately so normal scrolling has zero added latency.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            guard let edge = gestureRecognizer as? LeftEdgeBackGestureRecognizer,
                  edge.isEnabled,
                  let hostView = edge.view,
                  other is UIPanGestureRecognizer else {
                return false
            }
            guard other.numberOfTouches > 0 else { return false }
            let startX = other.location(in: hostView).x
            return startX <= edge.edgeWidth
        }
    }
}

/// The bridge's view: a passive probe signaling when it enters a window.
final class EdgeSwipeBridgeView: UIView {
    var onMoveToWindow: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onMoveToWindow?() }
    }
}

/// A responsive left-edge rightward pan recognizer.
///
/// `UIScreenEdgePanGestureRecognizer` only accepts touches inside the system's
/// narrow bezel, which feels unreliable inside phone cases. This recognizer
/// accepts a configurable leading strip (`edgeWidth`), commits only on
/// rightward movement (`dx > 6` and `dx >= abs(dy)`), and immediately fails on
/// vertical or leftward motion so page scrolling and horizontal carousels
/// stay silky.
final class LeftEdgeBackGestureRecognizer: UIGestureRecognizer {
    /// How far from the leading edge a touch may start and still count.
    var edgeWidth: CGFloat = 44

    private var startPoint: CGPoint = .zero
    private var previousPoint: CGPoint = .zero
    private(set) var currentLocation: CGPoint = .zero
    private var previousTimestamp: TimeInterval = 0
    private var translationValue: CGPoint = .zero
    private var velocityValue: CGPoint = .zero

    func translation(in view: UIView?) -> CGPoint { translationValue }
    func velocity(in view: UIView?) -> CGPoint { velocityValue }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, let touch = touches.first, let view else {
            state = .failed
            return
        }
        startPoint = touch.location(in: view)
        previousPoint = startPoint
        currentLocation = startPoint
        previousTimestamp = touch.timestamp
        translationValue = .zero
        velocityValue = .zero
        state = startPoint.x <= edgeWidth ? .possible : .failed
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, let view else { return }
        let point = touch.location(in: view)
        currentLocation = point
        translationValue = CGPoint(
            x: point.x - startPoint.x,
            y: point.y - startPoint.y
        )
        let interval = max(touch.timestamp - previousTimestamp, 0.001)
        velocityValue = CGPoint(
            x: (point.x - previousPoint.x) / interval,
            y: (point.y - previousPoint.y) / interval
        )
        previousPoint = point
        previousTimestamp = touch.timestamp

        switch state {
        case .possible:
            // Vertical intent or leftward drags belong to the underlying
            // scroll view or deck. Fail immediately before blocking them.
            if abs(translationValue.y) > abs(translationValue.x),
               abs(translationValue.y) > 6 {
                state = .failed
                return
            }
            if translationValue.x < -6 {
                state = .failed
                return
            }
            if translationValue.x > 6 {
                state = .began
            }
        case .began, .changed:
            state = .changed
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed {
            state = .ended
        } else if state == .possible {
            state = .failed
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .cancelled
    }

    override func reset() {
        super.reset()
        translationValue = .zero
        velocityValue = .zero
    }
}
