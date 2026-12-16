//
//  TabOverviewLiveHandoffTests.swift
//  VelaTests
//
//  End-to-end UIWindow + WKWebView regression tests verifying the Safari-style
//  snapshot + Hero tab overview architecture:
//  1. Opening and closing `TabsOverviewView` keeps the live `WKWebView`
//     undisturbed at full viewport dimensions inside `WebViewContainerView`
//     with `.identity` transform and exact scroll offset (zero reparenting,
//     zero reflow, zero WebKit remote-tile clipping, zero black screen race).
//  2. `TabManager.capturePreviewIfReady(for:)` stages a viewport-proportional
//     snapshot synchronously in memory before overview presentation.
//  3. `TabOverviewHeroState` and `ShellState.resetTabOverviewTransition()`
//     track enter/exit geometry cleanly and invalidate stale generations.
//  4. `WebViewContainerView` self-heals if its `WKWebView` is ever detached.
//

import SwiftUI
import UIKit
import WebKit
import XCTest
@testable import Vela

@MainActor
final class TabOverviewLiveHandoffTests: XCTestCase {

    private static let tallFixtureHTML = """
    <!doctype html>
    <html>
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Overview Snapshot Hero Fixture</title>
      <style>
        body { margin: 0; font-family: -apple-system, sans-serif; background: #1e3a8a; color: #ffffff; }
        .block { height: 320px; padding: 24px; box-sizing: border-box; border-bottom: 2px solid rgba(255,255,255,0.25); }
      </style>
    </head>
    <body>
      <div class="block">Section 1</div>
      <div class="block">Section 2</div>
      <div class="block">Section 3</div>
      <div class="block">Section 4</div>
      <div class="block">Section 5</div>
      <div class="block">Section 6</div>
      <div class="block">Section 7</div>
      <div class="block">Section 8</div>
      <div class="block">Section 9</div>
      <div class="block">Section 10</div>
    </body>
    </html>
    """

    func testOverviewKeepsFullscreenWebViewUndisturbedAndCapturesUncroppedSnapshot() async throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let size = isPad ? CGSize(width: 820, height: 940) : CGSize(width: 393, height: 852)

        let server = try LocalHTTPServer(routes: ["/article": .html(Self.tallFixtureHTML)])
        let fixtureURL = try await server.start().appendingPathComponent("article")
        defer { server.stop() }

        let env = AppEnvironment(services: AppServices(), windowId: "OverviewHero-" + UUID().uuidString)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = CGRect(origin: .zero, size: size)

        let tab = env.tabManager.createTab(privacyMode: .regular, activate: true)

        let shell = ShellState()
        let hosting = UIHostingController(
            rootView: BrowserShellView(environment: env, shell: shell)
                .environment(env)
                .environment(\.browserPalette, .default)
                .environment(\.browserBackgroundStyle, .solid)
        )
        window.rootViewController = hosting
        window.makeKeyAndVisible()

        defer {
            window.rootViewController = nil
            window.isHidden = true
            for openTab in Array(env.tabManager.tabs) {
                env.tabManager.closeTab(id: openTab.id)
            }
        }

        let webView = env.tabManager.load(url: fixtureURL, in: tab)
        let loadDeadline = ContinuousClock.now + .seconds(12)
        while ContinuousClock.now < loadDeadline {
            window.layoutIfNeeded()
            if webView.superview is WebViewContainerView,
               tab.loadState == .finished,
               webView.scrollView.contentSize.height >= 2000 {
                break
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        window.layoutIfNeeded()

        XCTAssertTrue(webView.superview is WebViewContainerView)
        XCTAssertEqual(webView.window, window)
        XCTAssertEqual(tab.loadState, .finished)
        XCTAssertGreaterThanOrEqual(webView.scrollView.contentSize.height, 2000)

        // Scroll down 180 pt in document coordinates before opening overview.
        let initialInsetTop = webView.scrollView.contentInset.top
        webView.scrollView.setContentOffset(CGPoint(x: 0, y: 180 - initialInsetTop), animated: false)
        XCTAssertEqual(webView.scrollView.contentOffset.y + initialInsetTop, 180, accuracy: 0.5)

        // Bounded live snapshot capture must stage an uncropped preview matching
        // the web view's viewport aspect ratio before presenting the overview.
        let snapshot = await env.tabManager.capturePreviewIfReady(
            for: tab.id,
            timeoutNanoseconds: 2_000_000_000
        )
        let captured = try XCTUnwrap(snapshot, "Expected live WKWebView snapshot before opening overview")
        XCTAssertNotNil(env.tabManager.cachedPreview(for: tab.id))
        let webAspect = webView.bounds.width / max(webView.bounds.height, 1)
        let imageAspect = captured.size.width / max(captured.size.height, 1)
        XCTAssertEqual(imageAspect, webAspect, accuracy: 0.03)

        // Open Tabs Overview: the live WKWebView must stay untouched at full
        // viewport size behind the snapshot overview (zero reparenting/reflow).
        withAnimation(BrowserMotion.overview(false)) {
            shell.present(.tabsOverview)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        window.layoutIfNeeded()

        XCTAssertEqual(webView.window, window)
        XCTAssertTrue(
            webView.superview is WebViewContainerView,
            "Live WKWebView must remain in fullscreen WebViewContainerView while overview is open"
        )
        XCTAssertEqual(webView.bounds.width, size.width, accuracy: 1.0)
        XCTAssertEqual(webView.transform, .identity)

        // Dismiss Tabs Overview and verify the page is immediately interactive
        // with its exact scroll position preserved.
        withAnimation(BrowserMotion.overview(false)) {
            shell.dismiss(kind: .tabsOverview)
        }
        try await Task.sleep(nanoseconds: 450_000_000)
        window.layoutIfNeeded()

        XCTAssertEqual(webView.window, window)
        XCTAssertTrue(webView.superview is WebViewContainerView)
        XCTAssertTrue(webView.isUserInteractionEnabled)
        XCTAssertFalse(webView.isHidden)
        XCTAssertEqual(webView.alpha, 1.0, accuracy: 0.001)
        XCTAssertEqual(webView.transform, .identity)
        XCTAssertEqual(webView.bounds.width, size.width, accuracy: 1.0)

        let restoredDocOffset = webView.scrollView.contentOffset.y + webView.scrollView.contentInset.top
        XCTAssertEqual(restoredDocOffset, 180, accuracy: 2.0)
    }

    func testHeroTransitionStateInterpolatesBetweenCardAndFullscreenAndResetsCleanly() {
        let fullscreen = CGRect(x: 0, y: 0, width: 393, height: 852)
        let card = CGRect(x: 66.5, y: 150, width: 260, height: 564)

        var enterHero = TabOverviewHeroState(
            id: UUID(),
            tabId: "tab-1",
            direction: .entering,
            image: nil,
            pageBackground: .black,
            isBlurred: false,
            isHome: false,
            isPrivate: false,
            sourceFrame: fullscreen,
            targetFrame: card,
            sourceCornerRadius: 0,
            targetCornerRadius: 20,
            isExpandedToTarget: false
        )
        XCTAssertEqual(enterHero.currentFrame, fullscreen)
        XCTAssertEqual(enterHero.currentCornerRadius, 0)
        XCTAssertEqual(enterHero.cardReferenceSize, card.size)

        enterHero.isExpandedToTarget = true
        XCTAssertEqual(enterHero.currentFrame, card)
        XCTAssertEqual(enterHero.currentCornerRadius, 20)

        var exitHero = TabOverviewHeroState(
            id: UUID(),
            tabId: "tab-1",
            direction: .exiting,
            image: nil,
            pageBackground: .black,
            isBlurred: false,
            isHome: false,
            isPrivate: false,
            sourceFrame: card,
            targetFrame: fullscreen,
            sourceCornerRadius: 20,
            targetCornerRadius: 0,
            isExpandedToTarget: false
        )
        XCTAssertEqual(exitHero.currentFrame, card)
        XCTAssertEqual(exitHero.currentCornerRadius, 20)
        XCTAssertEqual(exitHero.cardReferenceSize, card.size)

        exitHero.isExpandedToTarget = true
        XCTAssertEqual(exitHero.currentFrame, fullscreen)
        XCTAssertEqual(exitHero.currentCornerRadius, 0)

        let shell = ShellState()
        let initialGeneration = shell.tabOverviewTransitionGeneration
        shell.tabOverviewHero = exitHero
        shell.hiddenHeroTabId = "tab-1"
        shell.tabOverviewChromeOpacity = 0.0

        shell.resetTabOverviewTransition()
        XCTAssertEqual(shell.tabOverviewTransitionGeneration, initialGeneration + 1)
        XCTAssertNil(shell.tabOverviewHero)
        XCTAssertNil(shell.hiddenHeroTabId)
        XCTAssertEqual(shell.tabOverviewChromeOpacity, 1.0)
    }

    func testFullscreenContainerSelfHealsIfWebViewIsExternallyDetached() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let container = WebViewContainerView(frame: window.bounds)
        window.addSubview(container)

        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        container.attach(webView)
        container.layoutIfNeeded()
        XCTAssertTrue(webView.superview === container)

        // Simulate an external view detaching the web view unexpectedly.
        webView.removeFromSuperview()
        XCTAssertNil(webView.superview)

        // The fullscreen host self-heals on its next layout pass.
        container.setNeedsLayout()
        container.layoutIfNeeded()
        XCTAssertTrue(webView.superview === container)
        XCTAssertTrue(webView.isUserInteractionEnabled)
        XCTAssertEqual(webView.transform, .identity)
    }
}
