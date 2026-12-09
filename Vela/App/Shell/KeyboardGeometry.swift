//
//  KeyboardGeometry.swift
//  Vela
//
//  Pure keyboard dock/occlusion arithmetic and UIKit responder helpers shared
//  by the browser shell, web containers, login sheet, and editor toolbars.
//

import CoreGraphics
import UIKit

enum KeyboardGeometry {
    /// Whether `keyboardFrameOnScreen` is attached to the bottom edge of
    /// `windowFrameOnScreen` and spans enough of its width to occlude content
    /// rather than being an undocked floating iPad keyboard.
    nonisolated static func isDocked(
        keyboardFrameOnScreen: CGRect,
        in windowFrameOnScreen: CGRect,
        minimumWidthRatio: CGFloat = 0.5
    ) -> Bool {
        guard !windowFrameOnScreen.isEmpty, !keyboardFrameOnScreen.isEmpty else { return false }
        let intersection = windowFrameOnScreen.intersection(keyboardFrameOnScreen)
        guard !intersection.isNull, intersection.height > 1 else { return false }
        return intersection.maxY >= windowFrameOnScreen.maxY - 2
            && intersection.width >= windowFrameOnScreen.width * minimumWidthRatio
    }

    /// How many vertical points of `windowFrameOnScreen` a docked keyboard covers.
    nonisolated static func dockedOcclusion(
        keyboardFrameOnScreen: CGRect,
        in windowFrameOnScreen: CGRect,
        minimumWidthRatio: CGFloat = 0.5
    ) -> CGFloat {
        guard isDocked(
            keyboardFrameOnScreen: keyboardFrameOnScreen,
            in: windowFrameOnScreen,
            minimumWidthRatio: minimumWidthRatio
        ) else {
            return 0
        }
        return max(0, windowFrameOnScreen.intersection(keyboardFrameOnScreen).height)
    }

    /// Bottom scroll inset needed so a scroll view framed at `viewFrameOnScreen`
    /// keeps its bottom content reachable above a docked keyboard, subtracting
    /// any bottom safe area already managed by the scroll view.
    nonisolated static func scrollBottomInset(
        keyboardFrameOnScreen: CGRect,
        windowFrameOnScreen: CGRect,
        viewFrameOnScreen: CGRect,
        viewSafeAreaBottom: CGFloat,
        minimumWidthRatio: CGFloat = 0.5
    ) -> CGFloat {
        guard isDocked(
            keyboardFrameOnScreen: keyboardFrameOnScreen,
            in: windowFrameOnScreen,
            minimumWidthRatio: minimumWidthRatio
        ) else {
            return 0
        }
        let overlap = max(0, viewFrameOnScreen.maxY - keyboardFrameOnScreen.minY)
        return max(0, overlap - max(0, viewSafeAreaBottom))
    }

    /// Key or active window frame in screen coordinates.
    @MainActor
    static func activeKeyWindowFrameOnScreen() -> CGRect {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
            .flatMap(\.windows)
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else {
            return .zero
        }
        return window.screen.coordinateSpace.convert(window.bounds, from: window)
    }

    /// Whether the window's root view controller currently presents a modal
    /// sheet/cover/alert that owns any active keyboard.
    @MainActor
    static func hasPresentedModal(in window: UIWindow?) -> Bool {
        window?.rootViewController?.presentedViewController != nil
    }

    /// Resigns the active first responder so the software keyboard dismisses.
    @MainActor
    static func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
