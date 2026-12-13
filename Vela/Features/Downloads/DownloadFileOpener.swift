//
//  DownloadFileOpener.swift
//  Vela
//
//  Reliable file preview, "Open In" external app handoff, Files app reveal,
//  and share presentation that always anchor to the topmost view controller
//  (so they work equally well from the browser shell and inside a sheet).
//

import Foundation
import QuickLook
import UIKit

@MainActor
final class DownloadFileOpener: NSObject, UIDocumentInteractionControllerDelegate {
    static let shared = DownloadFileOpener()

    /// Retained while the system Open-In / Options sheet is visible.
    private var activeController: UIDocumentInteractionController?

    /// Returns whether QuickLook can render the file natively.
    static func canQuickLook(url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return QLPreviewController.canPreview(url as NSURL)
    }

    /// Presents iOS's native "Open In / 拷贝到其他 App" menu (`UIDocumentInteractionController`),
    /// falling back to the full options menu and then `UIActivityViewController` if no single-app
    /// handler is registered for the UTI.
    @discardableResult
    func presentOpenInOtherApp(url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              let host = Self.topMostViewController() else {
            return false
        }
        let controller = UIDocumentInteractionController(url: url)
        controller.delegate = self
        activeController = controller

        let anchorRect = CGRect(
            x: host.view.bounds.midX,
            y: max(80, host.view.bounds.maxY - 120),
            width: 1,
            height: 1
        )
        if controller.presentOpenInMenu(from: anchorRect, in: host.view, animated: true) {
            return true
        }
        if controller.presentOptionsMenu(from: anchorRect, in: host.view, animated: true) {
            return true
        }
        activeController = nil
        presentShareSheet(url: url)
        return true
    }

    /// Presents the system share / "Save to Files" sheet from the topmost view controller.
    func presentShareSheet(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              let host = Self.topMostViewController() else {
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(
                x: host.view.bounds.midX,
                y: host.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        host.present(activity, animated: true)
    }

    /// Opens Vela's `Documents/Downloads` directory in the iOS Files app.
    static func openDownloadsFolder(directory: URL) {
        let path = directory.path
        if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "shareddocuments://\(encoded)"),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
            return
        }
        if let root = URL(string: "shareddocuments://"), UIApplication.shared.canOpenURL(root) {
            UIApplication.shared.open(root)
        }
    }

    static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
        var current = window?.rootViewController
        while let presented = current?.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }

    // MARK: - UIDocumentInteractionControllerDelegate

    func documentInteractionControllerViewControllerForPreview(
        _ controller: UIDocumentInteractionController
    ) -> UIViewController {
        Self.topMostViewController() ?? UIViewController()
    }

    func documentInteractionControllerDidDismissOpenInMenu(
        _ controller: UIDocumentInteractionController
    ) {
        if activeController === controller {
            activeController = nil
        }
    }

    func documentInteractionControllerDidDismissOptionsMenu(
        _ controller: UIDocumentInteractionController
    ) {
        if activeController === controller {
            activeController = nil
        }
    }
}
