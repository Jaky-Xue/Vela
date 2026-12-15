//
//  TabCardGestureBridge.swift
//  Vela
//
//  Native UIKit directional gesture recognizer bridge for tab overview cards.
//
//  Why UIKit instead of SwiftUI `DragGesture` inside `ScrollView(.horizontal)`:
//  - Horizontal drags fail the upward pan recognizer within 6 pt on the very
//    first move event, handing 100 % of left/right browsing straight to
//    `UIScrollView.panGestureRecognizer` at native 120 Hz momentum.
//  - Upward drags lock atomically via `shouldBeRequiredToFailBy`, preventing
//    any sideways scroll jitter while lifting a card to dismiss it.
//  - Real UIKit velocity (`velocity(in:)`) powers silky iOS App Switcher
//    fling-to-close physics without fighting SwiftUI button press states.
//

import SwiftUI
import UIKit

struct TabCardGestureBridge: UIViewRepresentable {
    var isSwipeUpEnabled: Bool
    var isReorderEnabled: Bool
    var onTap: () -> Void
    var onUpwardChanged: (_ translationY: CGFloat, _ velocityY: CGFloat) -> Void
    var onUpwardEnded: (_ translationY: CGFloat, _ velocityY: CGFloat) -> Void
    var onUpwardCancelled: () -> Void
    var onLongPressBegan: () -> Void
    var onLongPressDragChanged: (_ translation: CGSize) -> Void
    var onLongPressEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> TabCardGestureHostView {
        let view = TabCardGestureHostView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isMultipleTouchEnabled = false

        let coordinator = context.coordinator

        let upwardPan = UpwardDismissPanGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleUpwardPan(_:))
        )
        upwardPan.maximumNumberOfTouches = 1
        upwardPan.cancelsTouchesInView = true
        upwardPan.delaysTouchesBegan = false
        upwardPan.delegate = coordinator
        upwardPan.isUpwardEnabled = isSwipeUpEnabled

        let longPress = UILongPressGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.28
        longPress.allowableMovement = 14
        longPress.cancelsTouchesInView = true
        longPress.delegate = coordinator

        let tap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.require(toFail: longPress)
        tap.delegate = coordinator

        view.addGestureRecognizer(upwardPan)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(tap)

        coordinator.upwardPan = upwardPan
        coordinator.longPress = longPress
        coordinator.tap = tap
        return view
    }

    func updateUIView(_ uiView: TabCardGestureHostView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.upwardPan?.isUpwardEnabled = isSwipeUpEnabled
        context.coordinator.longPress?.isEnabled = isReorderEnabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TabCardGestureBridge
        weak var upwardPan: UpwardDismissPanGestureRecognizer?
        weak var longPress: UILongPressGestureRecognizer?
        weak var tap: UITapGestureRecognizer?

        private var isUpwardActive = false
        private var longPressStartInWindow: CGPoint = .zero
        private var isLongPressActive = false

        init(parent: TabCardGestureBridge) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !isUpwardActive, !isLongPressActive else { return }
            parent.onTap()
        }

        @objc func handleUpwardPan(_ recognizer: UIPanGestureRecognizer) {
            guard let host = recognizer.view else { return }
            let translation = recognizer.translation(in: host.window ?? host)
            let velocity = recognizer.velocity(in: host.window ?? host)

            switch recognizer.state {
            case .began:
                isUpwardActive = true
                parent.onUpwardChanged(translation.y, velocity.y)
            case .changed:
                parent.onUpwardChanged(translation.y, velocity.y)
            case .ended:
                isUpwardActive = false
                parent.onUpwardEnded(translation.y, velocity.y)
            case .cancelled, .failed:
                isUpwardActive = false
                parent.onUpwardCancelled()
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            let pointInWindow = recognizer.location(in: recognizer.view?.window)
            switch recognizer.state {
            case .began:
                isLongPressActive = true
                longPressStartInWindow = pointInWindow
                parent.onLongPressBegan()
            case .changed:
                let dx = pointInWindow.x - longPressStartInWindow.x
                let dy = pointInWindow.y - longPressStartInWindow.y
                parent.onLongPressDragChanged(CGSize(width: dx, height: dy))
            case .ended, .cancelled, .failed:
                isLongPressActive = false
                parent.onLongPressEnded()
            default:
                break
            }
        }

        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === upwardPan, let pan = upwardPan {
                guard parent.isSwipeUpEnabled else { return false }
                let target = pan.view?.window ?? pan.view
                let velocity = pan.velocity(in: target)
                let translation = pan.translation(in: target)
                return TabOverviewMetrics.shouldLockUpwardDismiss(
                    translation: CGSize(width: translation.x, height: translation.y),
                    velocity: velocity
                )
            }
            if gestureRecognizer === longPress {
                return parent.isReorderEnabled && !isUpwardActive
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Let our upward pan decide on the first 6 pt of movement before
            // the enclosing UIScrollView's horizontal pan claims the touch.
            // Horizontal drags fail `upwardPan` immediately -> 120 Hz scrolling;
            // upward drags claim the touch -> zero horizontal scroll jitter.
            if gestureRecognizer === upwardPan,
               parent.isSwipeUpEnabled,
               otherGestureRecognizer is UIPanGestureRecognizer {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

final class TabCardGestureHostView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundColor = .clear
    }
}

final class UpwardDismissPanGestureRecognizer: UIPanGestureRecognizer {
    var isUpwardEnabled: Bool = true
    private var initialWindowPoint: CGPoint = .zero
    private var hasInitialPoint = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if !isUpwardEnabled {
            state = .failed
            return
        }
        if let touch = touches.first {
            initialWindowPoint = touch.location(in: view?.window)
            hasInitialPoint = true
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !isUpwardEnabled {
            state = .failed
            return
        }
        if state == .possible, hasInitialPoint, let touch = touches.first {
            let current = touch.location(in: view?.window)
            let dx = current.x - initialWindowPoint.x
            let dy = current.y - initialWindowPoint.y
            if hypot(dx, dy) >= 6 {
                let isUpwardDominant = dy < 0 && (-dy) > abs(dx) * 1.15
                if !isUpwardDominant {
                    state = .failed
                    return
                }
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        initialWindowPoint = .zero
        hasInitialPoint = false
    }
}

/// Attaches a native upward swipe-to-dismiss pan recognizer (and optional long
/// press) onto the enclosing SwiftUI chrome strip's UIKit container without
/// obstructing SwiftUI buttons or text fields inside that strip.
///
/// - Normal taps on buttons / URL fields never trigger the upward pan.
/// - Horizontal drags fail the pan within 6 pt, handing 120 Hz scrolling
///   straight to the enclosing carousel `UIScrollView`.
/// - Upward drags lock atomically and cancel in-flight button presses, driving
///   the same App Switcher fly-out dismissal physics as card-face swipes.
struct CardChromeUpwardPanAttacher: UIViewRepresentable {
    var isSwipeUpEnabled: Bool
    var isLongPressEnabled: Bool = false
    var onUpwardChanged: (_ translationY: CGFloat, _ velocityY: CGFloat) -> Void
    var onUpwardEnded: (_ translationY: CGFloat, _ velocityY: CGFloat) -> Void
    var onUpwardCancelled: () -> Void
    var onLongPressBegan: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ChromeGestureProbeView {
        let probe = ChromeGestureProbeView()
        probe.backgroundColor = .clear
        probe.isUserInteractionEnabled = false
        probe.onHostViewChanged = { [weak coordinator = context.coordinator] host in
            coordinator?.attach(to: host)
        }
        return probe
    }

    func updateUIView(_ uiView: ChromeGestureProbeView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateEnabledState()
        context.coordinator.attach(to: uiView.superview)
    }

    static func dismantleUIView(_ uiView: ChromeGestureProbeView, coordinator: Coordinator) {
        uiView.onHostViewChanged = nil
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CardChromeUpwardPanAttacher
        private weak var attachedHost: UIView?
        private var upwardPan: UpwardDismissPanGestureRecognizer?
        private var longPress: UILongPressGestureRecognizer?
        private var isUpwardActive = false

        init(parent: CardChromeUpwardPanAttacher) {
            self.parent = parent
        }

        func attach(to host: UIView?) {
            guard attachedHost !== host else { return }
            detach()
            guard let host else { return }

            let pan = UpwardDismissPanGestureRecognizer(
                target: self,
                action: #selector(handleUpwardPan(_:))
            )
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = true
            pan.delaysTouchesBegan = false
            pan.delegate = self
            pan.isUpwardEnabled = parent.isSwipeUpEnabled
            host.addGestureRecognizer(pan)
            upwardPan = pan

            if parent.onLongPressBegan != nil {
                let press = UILongPressGestureRecognizer(
                    target: self,
                    action: #selector(handleLongPress(_:))
                )
                press.minimumPressDuration = 0.32
                press.allowableMovement = 14
                press.cancelsTouchesInView = true
                press.delegate = self
                press.isEnabled = parent.isLongPressEnabled
                host.addGestureRecognizer(press)
                longPress = press
            }

            attachedHost = host
        }

        func updateEnabledState() {
            upwardPan?.isUpwardEnabled = parent.isSwipeUpEnabled
            longPress?.isEnabled = parent.isLongPressEnabled
        }

        func detach() {
            if let pan = upwardPan {
                attachedHost?.removeGestureRecognizer(pan)
            }
            if let press = longPress {
                attachedHost?.removeGestureRecognizer(press)
            }
            upwardPan = nil
            longPress = nil
            attachedHost = nil
            isUpwardActive = false
        }

        @objc private func handleUpwardPan(_ recognizer: UIPanGestureRecognizer) {
            guard let host = recognizer.view else { return }
            let translation = recognizer.translation(in: host.window ?? host)
            let velocity = recognizer.velocity(in: host.window ?? host)

            switch recognizer.state {
            case .began:
                isUpwardActive = true
                parent.onUpwardChanged(translation.y, velocity.y)
            case .changed:
                parent.onUpwardChanged(translation.y, velocity.y)
            case .ended:
                isUpwardActive = false
                parent.onUpwardEnded(translation.y, velocity.y)
            case .cancelled, .failed:
                isUpwardActive = false
                parent.onUpwardCancelled()
            default:
                break
            }
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, !isUpwardActive else { return }
            parent.onLongPressBegan?()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === upwardPan, let pan = upwardPan {
                guard parent.isSwipeUpEnabled else { return false }
                let target = pan.view?.window ?? pan.view
                let velocity = pan.velocity(in: target)
                let translation = pan.translation(in: target)
                return TabOverviewMetrics.shouldLockUpwardDismiss(
                    translation: CGSize(width: translation.x, height: translation.y),
                    velocity: velocity
                )
            }
            if gestureRecognizer === longPress {
                return parent.isLongPressEnabled && !isUpwardActive
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === upwardPan,
               parent.isSwipeUpEnabled,
               otherGestureRecognizer is UIPanGestureRecognizer {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

final class ChromeGestureProbeView: UIView {
    var onHostViewChanged: ((UIView?) -> Void)?

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        onHostViewChanged?(superview)
    }
}
