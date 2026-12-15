//
//  TabOverviewLiveHandoffTests.swift
//  VelaTests
//
//  End-to-end UIWindow + WKWebView regression tests verifying:
//  1. Live preview in `TabsOverviewView` sizes the `WKWebView` cleanly to the
//     card face with `.identity` transforms across its entire ancestor chain
//     (preventing WebKit remote compositing tile clipping / partial display).
//  2. Closing `TabsOverviewView` hands the `WKWebView` back to fullscreen
//     `WebViewContainerView` and keeps it attached in the window AFTER the
//     0.30 s SwiftUI exit transition finishes dismantling (preventing the
//     post-fullscreen black screen while audio continues).
//  3. `WebViewContainerView` self-heals if its `WKWebView` is ever externally
//     detached while on screen, and preserves normalized scroll offset across
//     overview round-trips.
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
      <title>Live Handoff Fixture</title>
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

    func testOverviewToFullscreenTransitionKeepsWebViewAttachedUncroppedAndInteractive() async throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let size = isPad ? CGSize(width: 820, height: 940) : CGSize(width: 393, height: 852)

        let server = try LocalHTTPServer(routes: ["/article": .html(Self.tallFixtureHTML)])
        let fixtureURL = try await server.start().appendingPathComponent("article")
        defer { server.stop() }

        let env = AppEnvironment(services: AppServices(), windowId: "LiveHandoff-" + UUID().uuidString)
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

        XCTAssertTrue(webView.superview is WebViewContainerView, "Expected fullscreen WebViewContainerView before opening overview")
        XCTAssertEqual(webView.window, window)
        XCTAssertTrue(webView.isUserInteractionEnabled)
        XCTAssertEqual(tab.loadState, .finished)
        XCTAssertGreaterThanOrEqual(webView.scrollView.contentSize.height, 2000)

        // Scroll down 180 pt in document coordinates before opening overview.
        let initialInsetTop = webView.scrollView.contentInset.top
        webView.scrollView.setContentOffset(CGPoint(x: 0, y: 180 - initialInsetTop), animated: false)
        XCTAssertEqual(webView.scrollView.contentOffset.y + initialInsetTop, 180, accuracy: 0.5)

        // Open Tabs Overview with real animated presentation.
        withAnimation(BrowserMotion.overview(false)) {
            shell.present(.tabsOverview)
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        window.layoutIfNeeded()

        // Verify the centered card hosts the live WKWebView with exact card bounds
        // and `.identity` transforms up its entire ancestor chain (no tile clipping).
        let card = try XCTUnwrap(
            webView.superview as? MiniWindowWebContainerView,
            "Expected centered overview card to host live WKWebView"
        )
        XCTAssertEqual(webView.window, window)
        XCTAssertFalse(webView.isUserInteractionEnabled, "Overview preview must be read-only so card gestures do not conflict")
        XCTAssertEqual(webView.frame, card.bounds)
        XCTAssertGreaterThan(webView.bounds.width, 160)
        XCTAssertLessThan(webView.bounds.width, size.width)
        XCTAssertGreaterThan(webView.bounds.height, 200)

        var cursor: UIView? = webView
        while let current = cursor, current !== window {
            XCTAssertEqual(
                current.transform,
                .identity,
                "Ancestor \(type(of: current)) had non-identity transform \(current.transform), which clips WebKit remote tiles"
            )
            cursor = current.superview
        }

        // Dismiss Tabs Overview (triggers the 0.30 s SwiftUI exit transition
        // that previously stole and orphaned the WKWebView into a black screen).
        withAnimation(BrowserMotion.overview(false)) {
            shell.dismiss(kind: .tabsOverview)
        }

        // Check after 550 ms (well past the 0.30 s exit transition and dismantleUIView).
        try await Task.sleep(nanoseconds: 550_000_000)
        window.layoutIfNeeded()

        XCTAssertEqual(webView.window, window, "WKWebView must remain attached to window after overview exit transition completes")
        XCTAssertTrue(
            webView.superview is WebViewContainerView,
            "WKWebView must remain inside fullscreen WebViewContainerView after overview dismantles, got \(String(describing: webView.superview))"
        )
        XCTAssertTrue(webView.isUserInteractionEnabled, "Fullscreen WKWebView must restore user interaction")
        XCTAssertFalse(webView.isHidden)
        XCTAssertEqual(webView.alpha, 1.0, accuracy: 0.001)
        XCTAssertEqual(webView.transform, .identity)
        XCTAssertEqual(webView.bounds.width, size.width, accuracy: 1.0)

        let restoredDocOffset = webView.scrollView.contentOffset.y + webView.scrollView.contentInset.top
        XCTAssertEqual(restoredDocOffset, 180, accuracy: 4.0, "Normalized document scroll offset should survive overview round-trip")
    }

    func testFullscreenContainerSelfHealsIfWebViewIsExternallyDetached() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let container = WebViewContainerView(frame: window.bounds)
        window.addSubview(container)

        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        container.attach(webView)
        container.layoutIfNeeded()
        XCTAssertTrue(webView.superview === container)

        // Simulate an external preview detaching the web view unexpectedly.
        webView.removeFromSuperview()
        XCTAssertNil(webView.superview)

        // An outgoing fullscreen host must not reclaim a detached web view.
        container.canHostWebView = { false }
        container.setNeedsLayout()
        container.layoutIfNeeded()
        XCTAssertNil(webView.superview)

        // The current fullscreen host self-heals on its next layout pass.
        container.canHostWebView = { true }
        container.setNeedsLayout()
        container.layoutIfNeeded()
        XCTAssertTrue(webView.superview === container)
        XCTAssertTrue(webView.isUserInteractionEnabled)
        XCTAssertEqual(webView.transform, .identity)
    }
}
