import SwiftUI
import UIKit
import WebKit

extension BrowserShellView {
    func recordOverviewViewportFrame(_ frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        let current = shell.tabOverviewViewportFrame
        if abs(current.origin.x - frame.origin.x) > 0.5
            || abs(current.origin.y - frame.origin.y) > 0.5
            || abs(current.width - frame.width) > 0.5
            || abs(current.height - frame.height) > 0.5 {
            shell.tabOverviewViewportFrame = frame
        }
    }

    /// Window bounds in SwiftUI `.global` coordinates (`origin == .zero`).
    func resolvedFullWindowRect() -> CGRect {
        if shell.windowFrameOnScreen.width > 1, shell.windowFrameOnScreen.height > 1 {
            return CGRect(origin: .zero, size: shell.windowFrameOnScreen.size)
        }
        let width = max(safeRectWidth, 375)
        let height = max(windowHeight, safeRectHeight + safeTop + safeBottom, 667)
        return CGRect(x: 0, y: 0, width: width, height: height)
    }

    /// Exact `.global` target rect for a tab's fullscreen surface.
    ///
    /// Web pages align to the measured live `WebViewHost` frame (automatically
    /// matching `topProtectionEnabled` and Split View / Stage Manager bounds);
    /// home tabs align to the full window rect.
    func resolvedViewportFrame(for tab: BrowserTabState?) -> CGRect {
        let fullWindow = resolvedFullWindowRect()
        if let tab, !tab.isHome {
            if shell.tabOverviewViewportFrame.width > 1,
               shell.tabOverviewViewportFrame.height > 1 {
                return shell.tabOverviewViewportFrame
            }
            if env.settings.preferences.topProtectionEnabled {
                return CGRect(
                    x: fullWindow.minX,
                    y: fullWindow.minY + safeTop,
                    width: fullWindow.width,
                    height: max(1, fullWindow.height - safeTop)
                )
            }
        }
        return fullWindow
    }

    /// Presents the tab overview with a Safari-style Hero zoom from the live
    /// fullscreen webpage/home into its centered overview card.
    func presentTabsOverview() {
        guard !showTabsOverview || shell.tabOverviewHero?.direction == .exiting else { return }

        shell.resetTabOverviewTransition()
        let generation = shell.tabOverviewTransitionGeneration
        let enteringTab = activeTab

        homePreview = nil
        homePreviewTabId = nil

        shell.tabOverviewTransitionTask = Task { @MainActor in
            var heroImage: UIImage?
            if let tab = enteringTab {
                if tab.isHome, let print = captureHomePreview() {
                    homePreview = print
                    homePreviewTabId = tab.id
                    heroImage = print
                } else if !tab.isHome, !tab.loadState.isFailure {
                    heroImage = await tabManager.capturePreviewIfReady(
                        for: tab.id,
                        timeoutNanoseconds: 120_000_000
                    )
                }
            }

            guard shell.tabOverviewTransitionGeneration == generation else { return }

            let fullWindow = resolvedFullWindowRect()
            let canRunHero: Bool = {
                guard !reduceMotion,
                      let tab = enteringTab,
                      !tab.pinned,
                      !tab.loadState.isFailure,
                      fullWindow.width > 1,
                      fullWindow.height > 1 else {
                    return false
                }
                if tab.privacyMode == .private && env.requiresPrivateAuthentication {
                    return false
                }
                return true
            }()

            guard canRunHero, let tab = enteringTab else {
                shell.tabOverviewChromeOpacity = 1.0
                shell.hiddenHeroTabId = nil
                shell.tabOverviewHero = nil
                withAnimation(BrowserMotion.overview(reduceMotion)) {
                    showTabsOverview = true
                }
                return
            }

            let sourceFrame = resolvedViewportFrame(for: tab)
            let layout = TabOverviewChromeLayout.resolve(
                containerSize: fullWindow.size,
                horizontalSizeClassIsRegular: horizontalSizeClass == .regular,
                isPadIdiom: UIDevice.current.userInterfaceIdiom == .pad
            )
            let estimatedTarget = TabOverviewMetrics.estimatedCenteredCardFrame(
                windowFrame: fullWindow,
                safeTop: safeTop,
                safeBottom: safeBottom,
                isRegularWidth: layout == .regular,
                chromeLayout: layout
            )
            let targetCornerRadius: CGFloat
            switch layout {
            case .regular: targetCornerRadius = 22
            case .compactLandscape: targetCornerRadius = 16
            case .compactPortrait: targetCornerRadius = 20
            }
            let pageBg = Color(cssColor: tab.pageBackground) ?? palette.surface
            let isBlurred = tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews

            var setupTransaction = Transaction()
            setupTransaction.disablesAnimations = true
            withTransaction(setupTransaction) {
                shell.tabOverviewChromeOpacity = 0.0
                shell.hiddenHeroTabId = tab.id
                shell.tabOverviewHero = TabOverviewHeroState(
                    id: UUID(),
                    tabId: tab.id,
                    direction: .entering,
                    image: heroImage,
                    pageBackground: pageBg,
                    isBlurred: isBlurred,
                    isHome: tab.isHome,
                    isPrivate: tab.privacyMode == .private,
                    sourceFrame: sourceFrame,
                    targetFrame: estimatedTarget,
                    sourceCornerRadius: 0,
                    targetCornerRadius: targetCornerRadius,
                    isExpandedToTarget: false
                )
                shell.present(.tabsOverview)
            }

            // Allow one layout pass so the scroll deck reports the exact live
            // window-space card frame before the Hero spring starts.
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard shell.tabOverviewTransitionGeneration == generation else { return }

            if let measured = shell.tabOverviewCardFrames[tab.id],
               measured.width > 40,
               measured.height > 40 {
                var updateTarget = Transaction()
                updateTarget.disablesAnimations = true
                withTransaction(updateTarget) {
                    shell.tabOverviewHero?.targetFrame = measured
                }
            }

            shell.tabOverviewWatchdogTask?.cancel()
            shell.tabOverviewWatchdogTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled,
                      shell.tabOverviewTransitionGeneration == generation,
                      shell.tabOverviewHero != nil else { return }
                var recover = Transaction()
                recover.disablesAnimations = true
                withTransaction(recover) {
                    shell.hiddenHeroTabId = nil
                    shell.tabOverviewHero = nil
                    shell.tabOverviewChromeOpacity = 1.0
                }
            }

            withAnimation(BrowserMotion.overviewHero(reduceMotion)) {
                shell.tabOverviewHero?.isExpandedToTarget = true
                shell.tabOverviewChromeOpacity = 1.0
            } completion: {
                guard shell.tabOverviewTransitionGeneration == generation else { return }
                shell.tabOverviewWatchdogTask?.cancel()
                shell.tabOverviewWatchdogTask = nil
                var finishTransaction = Transaction()
                finishTransaction.disablesAnimations = true
                withTransaction(finishTransaction) {
                    shell.hiddenHeroTabId = nil
                    shell.tabOverviewHero = nil
                }
            }
        }
    }

    /// Expands the tapped/confirmed tab card smoothly into the fullscreen
    /// viewport and reveals the already-mounted live `WKWebView` underneath.
    func dismissTabsOverviewWithHero(_ request: TabOverviewActivationRequest) {
        let tab = request.tab
        let isWarmTarget = tab.isHome || tabManager.webView(for: tab.id) != nil

        // Activate immediately so the fullscreen WebViewHost behind the
        // overview already mounts the target tab before the Hero finishes.
        tabManager.activateTab(id: tab.id)

        guard !reduceMotion,
              request.cardFrame.width > 40,
              request.cardFrame.height > 40 else {
            dismissTabsOverviewImmediately()
            return
        }

        shell.resetTabOverviewTransition()
        let generation = shell.tabOverviewTransitionGeneration

        let targetFrame = resolvedViewportFrame(for: tab)
        let bestImage: UIImage?
        if tab.isHome {
            bestImage = (tab.id == homePreviewTabId ? homePreview : nil) ?? request.previewImage
        } else {
            bestImage = tabManager.cachedPreview(for: tab.id) ?? request.previewImage
        }
        let pageBg = Color(cssColor: tab.pageBackground) ?? palette.surface

        var setupTransaction = Transaction()
        setupTransaction.disablesAnimations = true
        withTransaction(setupTransaction) {
            shell.hiddenHeroTabId = tab.id
            shell.tabOverviewChromeOpacity = 1.0
            shell.tabOverviewHero = TabOverviewHeroState(
                id: UUID(),
                tabId: tab.id,
                direction: .exiting,
                image: bestImage,
                pageBackground: pageBg,
                isBlurred: request.isBlurred,
                isHome: tab.isHome,
                isPrivate: tab.privacyMode == .private,
                sourceFrame: request.cardFrame,
                targetFrame: targetFrame,
                sourceCornerRadius: request.cornerRadius,
                targetCornerRadius: 0,
                isExpandedToTarget: false
            )
        }

        shell.tabOverviewWatchdogTask?.cancel()
        shell.tabOverviewWatchdogTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled,
                  shell.tabOverviewTransitionGeneration == generation,
                  shell.tabOverviewHero != nil else { return }
            var recover = Transaction()
            recover.disablesAnimations = true
            withTransaction(recover) {
                showTabsOverview = false
                shell.hiddenHeroTabId = nil
                shell.tabOverviewHero = nil
                shell.tabOverviewChromeOpacity = 1.0
                homePreview = nil
                homePreviewTabId = nil
            }
        }

        shell.tabOverviewTransitionTask = Task { @MainActor in
            await Task.yield()
            guard shell.tabOverviewTransitionGeneration == generation else { return }

            withAnimation(BrowserMotion.overviewHero(reduceMotion)) {
                shell.tabOverviewHero?.isExpandedToTarget = true
                shell.tabOverviewChromeOpacity = 0.0
            } completion: {
                guard shell.tabOverviewTransitionGeneration == generation else { return }

                var dismissOverview = Transaction()
                dismissOverview.disablesAnimations = true
                withTransaction(dismissOverview) {
                    showTabsOverview = false
                    shell.hiddenHeroTabId = nil
                    shell.tabOverviewChromeOpacity = 1.0
                    homePreview = nil
                    homePreviewTabId = nil
                }

                // Short cross-dissolve onto the live page underneath masks any
                // 1 px subpixel difference on warm tabs and gently reveals
                // freshly loading cold tabs without a white flash.
                let fadeDuration = isWarmTarget ? 0.07 : 0.18
                withAnimation(.easeOut(duration: fadeDuration)) {
                    shell.tabOverviewHero?.isFadingOut = true
                } completion: {
                    guard shell.tabOverviewTransitionGeneration == generation else { return }
                    shell.tabOverviewWatchdogTask?.cancel()
                    shell.tabOverviewWatchdogTask = nil
                    shell.tabOverviewHero = nil
                }
            }
        }
    }

    /// Standard non-Hero dismissal used for pinned tabs, new tab creation,
    /// edge-swipe back, Reduce Motion, and backgrounding.
    func dismissTabsOverviewImmediately() {
        shell.resetTabOverviewTransition()
        withAnimation(BrowserMotion.overview(reduceMotion)) {
            showTabsOverview = false
            homePreview = nil
            homePreviewTabId = nil
        }
    }

    /// Refreshes the active live webpage's preview snapshot after the window
    /// rotates while the tab overview is open so the card immediately reflects
    /// the newly rotated orientation.
    func refreshActiveOverviewPreviewAfterRotation() {
        guard showTabsOverview else { return }
        if shell.tabOverviewHero != nil {
            shell.resetTabOverviewTransition()
        }
        guard let tab = activeTab, !tab.isHome, !tab.loadState.isFailure else { return }
        Task { @MainActor in
            _ = await tabManager.capturePreviewIfReady(
                for: tab.id,
                timeoutNanoseconds: 300_000_000
            )
        }
    }

    /// Captures the visible home surface at full viewport aspect ratio so the
    /// home card and Hero zoom align 1:1 with the live home screen.
    func captureHomePreview() -> UIImage? {
        guard let tab = activeTab, tab.isHome else {
            return nil
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive }
        let window = activeScene?.windows.first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        guard let window, window.bounds.width > 0, window.bounds.height > 0 else {
            return nil
        }

        let bounds = window.bounds
        let snapshot = window.snapshotView(afterScreenUpdates: false)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 2.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        return renderer.image { _ in
            if let snapshot {
                snapshot.frame = bounds
                snapshot.drawHierarchy(in: bounds, afterScreenUpdates: false)
            } else {
                window.drawHierarchy(in: bounds, afterScreenUpdates: false)
            }
        }
    }
}
