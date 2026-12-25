import SwiftUI
import UIKit
import WebKit

/// Identifies which browser surface layer participates in an active global
/// edge-swipe-back transform.
enum EdgeSwipeBackLayer {
    case baseContent
    case tabsOverview
    case qrScanner
    case novelReader
    case searchPage
    case padSidebar
}

extension BrowserShellView {
    // MARK: - Global screen-edge swipe back

    /// Resolves what a global left-edge swipe back will execute right now across
    /// every in-hierarchy browser layer (overlays, search, find bar, sidebar,
    /// web history, opener tab, and home surface).
    var currentEdgeSwipeBackTarget: EdgeSwipeBackTarget? {
        let tab = activeTab
        let hasValidOpener: Bool = {
            guard let tab, !tab.openerTabId.isEmpty else { return false }
            return tabManager.tabs.contains {
                $0.id == tab.openerTabId && $0.privacyMode == tab.privacyMode
            }
        }()

        return EdgeSwipeBackTarget.resolve(
            hasPresentedSheet: shell.hasPresentedSheet,
            isNovelOpen: novelSession != nil,
            isQRScannerOpen: showQRScanner,
            isTabsOverviewOpen: showTabsOverview,
            isSearchEditing: omnibox.isEditing,
            isFindBarOpen: showFindBar,
            isPadSidebarOpen: showPadSidebar,
            hasActiveTab: tab != nil,
            isHome: tab?.isHome ?? false,
            hasStoredURL: !(tab?.url.isEmpty ?? true),
            isFailure: tab?.loadState.isFailure ?? false,
            canWebGoBack: tab?.canGoBack ?? false,
            hasValidOpener: hasValidOpener,
            openerTabId: tab?.openerTabId ?? ""
        )
    }

    /// Whether the global left-edge swipe may act right now.
    var edgeSwipeBackEnabled: Bool {
        currentEdgeSwipeBackTarget != nil
    }

    /// Bezel width for the active surface. Horizontal-swipe layers (tab deck,
    /// paged novel reader) use a tighter bezel strip so normal card/page swipes
    /// never collide with global edge-back dismissal.
    var edgeSwipeBackWidth: CGFloat {
        (swipeBackActiveTarget ?? currentEdgeSwipeBackTarget)?.edgeWidth ?? 44
    }

    /// Trigger distance in points, tuned so both iPhone and wide iPad screens
    /// feel crisp and effortless.
    private var edgeSwipeCommitDistance: CGFloat {
        let width = max(safeRectWidth, 320)
        return min(width * 0.16, 76)
    }

    /// Normalized 0...1 drag progress used by both the elastic edge indicator
    /// and the interactive predictive-back surface response.
    var swipeBackProgress: CGFloat {
        let span = max(edgeSwipeCommitDistance * 1.45, 96)
        return min(max(swipeBackTranslation / span, 0), 1)
    }

    /// Applies the unified predictive-back depth response to the currently
    /// targeted surface without changing SwiftUI structural view identity.
    @ViewBuilder
    func swipeBackTransformed<V: View>(_ view: V, for layer: EdgeSwipeBackLayer = .baseContent) -> some View {
        let activeTarget = swipeBackActiveTarget
        let matchesLayer: Bool = {
            guard let activeTarget else { return false }
            switch layer {
            case .baseContent:
                return activeTarget.appliesToBaseContent
            case .tabsOverview:
                return activeTarget == .dismissTabsOverview
            case .qrScanner:
                return activeTarget == .dismissQRScanner
            case .novelReader:
                return activeTarget == .closeNovelReader
            case .searchPage:
                return activeTarget == .dismissSearch
            case .padSidebar:
                return activeTarget == .dismissPadSidebar
            }
        }()

        view.modifier(
            EdgeSwipeBackSurfaceModifier(
                progress: matchesLayer ? swipeBackProgress : 0,
                isCompleting: matchesLayer && isSwipeBackCompleting,
                reduceMotion: reduceMotion
            )
        )
    }

    func handleSwipeBackChanged(_ sample: EdgeSwipeBackSample) {
        guard !isSwipeBackCompleting else { return }
        guard let target = swipeBackActiveTarget ?? currentEdgeSwipeBackTarget else { return }

        if swipeBackActiveTarget == nil {
            swipeBackActiveTarget = target
        }
        isSwipeBackTracking = true
        swipeBackTranslation = max(0, sample.translation)
        if sample.containerHeight > 0 {
            swipeBackTouchY = sample.locationY
        }

        let armed = swipeBackTranslation >= edgeSwipeCommitDistance
        if armed != swipeBackArmed {
            swipeBackArmed = armed
            if armed {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } else {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }
        }
    }

    func handleSwipeBackEnded(_ translation: CGFloat, velocity: CGFloat) {
        guard isSwipeBackTracking, !isSwipeBackCompleting else { return }
        let committedTarget = swipeBackActiveTarget ?? currentEdgeSwipeBackTarget
        isSwipeBackTracking = false
        swipeBackArmed = false

        let threshold = edgeSwipeCommitDistance
        // A brisk flick past 24 pt commits just like a steady pull past the arm mark.
        let shouldComplete = translation >= threshold || (translation > 24 && velocity > 420)

        shell.swipeBackGeneration &+= 1
        let generation = shell.swipeBackGeneration
        shell.swipeBackTask?.cancel()

        guard shouldComplete, let committedTarget else {
            withAnimation(BrowserMotion.settle(reduceMotion)) {
                swipeBackTranslation = 0
            }
            shell.swipeBackTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled,
                      shell.swipeBackGeneration == generation,
                      !isSwipeBackTracking,
                      !isSwipeBackCompleting,
                      swipeBackTranslation <= 0.5 else { return }
                swipeBackActiveTarget = nil
                swipeBackTouchY = nil
            }
            return
        }

        let swipedTabId = activeTab?.id
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(BrowserMotion.press(reduceMotion)) {
            isSwipeBackCompleting = true
        }

        let actionDelayNs: UInt64 = reduceMotion ? 0 : 55_000_000
        let settleDelayNs: UInt64 = reduceMotion ? 0 : 110_000_000
        shell.swipeBackTask = Task { @MainActor in
            if actionDelayNs > 0 {
                try? await Task.sleep(nanoseconds: actionDelayNs)
            }
            guard !Task.isCancelled, shell.swipeBackGeneration == generation else {
                finishSwipeBackReset(animated: false)
                return
            }

            if committedTarget.appliesToBaseContent, activeTab?.id != swipedTabId {
                finishSwipeBackReset(animated: false)
                return
            }

            handleEdgeSwipeBack(target: committedTarget)

            if settleDelayNs > 0 {
                try? await Task.sleep(nanoseconds: settleDelayNs)
            }
            guard !Task.isCancelled, shell.swipeBackGeneration == generation else {
                finishSwipeBackReset(animated: false)
                return
            }
            finishSwipeBackReset(animated: !reduceMotion)
        }
    }

    func handleSwipeBackCancelled() {
        guard isSwipeBackTracking else { return }
        isSwipeBackTracking = false
        swipeBackArmed = false
        shell.swipeBackGeneration &+= 1
        let generation = shell.swipeBackGeneration
        shell.swipeBackTask?.cancel()
        withAnimation(BrowserMotion.settle(reduceMotion)) {
            swipeBackTranslation = 0
        }
        shell.swipeBackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled,
                  shell.swipeBackGeneration == generation,
                  !isSwipeBackTracking,
                  !isSwipeBackCompleting,
                  swipeBackTranslation <= 0.5 else { return }
            swipeBackActiveTarget = nil
            swipeBackTouchY = nil
        }
    }

    private func finishSwipeBackReset(animated: Bool) {
        if animated {
            let generation = shell.swipeBackGeneration
            withAnimation(BrowserMotion.settle(reduceMotion)) {
                swipeBackTranslation = 0
                isSwipeBackCompleting = false
            }
            shell.swipeBackTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled,
                      shell.swipeBackGeneration == generation,
                      !isSwipeBackTracking,
                      !isSwipeBackCompleting else { return }
                swipeBackActiveTarget = nil
                swipeBackTouchY = nil
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                shell.resetSwipeBackImmediately()
            }
        }
    }

    func handleEdgeSwipeBack(target: EdgeSwipeBackTarget) {
        switch target {
        case .closeNovelReader:
            withAnimation(BrowserMotion.novelEnter(reduceMotion)) {
                closeNovelSession()
            }
        case .dismissQRScanner:
            withAnimation(BrowserMotion.notice(reduceMotion)) {
                showQRScanner = false
            }
        case .dismissTabsOverview:
            dismissTabsOverviewImmediately()
        case .dismissSearch:
            withAnimation(BrowserMotion.chrome(reduceMotion)) {
                omnibox.endEditing()
            }
        case .dismissFindBar:
            withAnimation(BrowserMotion.chrome(reduceMotion)) {
                showFindBar = false
                findQuery = ""
            }
            env.webCoordinator.clearFindInPage()
        case .dismissPadSidebar:
            closePadSidebar()
        case .webHistoryBack, .returnToOpener, .returnToPage, .returnToHome:
            guard activeTab != nil else { return }
            goBack()
        }
    }

    func handleEdgeSwipeBack() {
        guard let target = currentEdgeSwipeBackTarget else { return }
        handleEdgeSwipeBack(target: target)
    }

    // MARK: - Back and forward availability

    /// Whether the back button should be live.
    ///
    /// True on any page, not only on a page with history: backing out of the
    /// first page of a tab returns to the home surface rather than doing
    /// nothing.
    ///
    /// True on the home surface too, when there is a page behind it.
    var canGoBack: Bool {
        guard let tab = activeTab else { return false }
        if tab.isHome { return !tab.url.isEmpty }
        return true
    }
}
