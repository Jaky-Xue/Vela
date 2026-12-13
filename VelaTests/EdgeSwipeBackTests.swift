//
//  EdgeSwipeBackTests.swift
//  VelaTests
//
//  Verifies global edge-swipe-back layer priority, bezel widths, and elastic
//  indicator geometry across browsing, home, and overlay surfaces.
//

import XCTest
import SwiftUI
@testable import Vela

final class EdgeSwipeBackTests: XCTestCase {

    func testResolveRespectsTopDownLayerPriority() {
        // Modal sheet blocks shell-level edge swipe so UIKit sheet dismissal owns it.
        XCTAssertNil(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: true,
                isNovelOpen: true,
                isQRScannerOpen: true,
                isTabsOverviewOpen: true,
                isSearchEditing: true,
                isFindBarOpen: true,
                isPadSidebarOpen: true,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: true,
                openerTabId: "opener-1"
            )
        )

        // Novel reader sits on top of scanner, overview, search, find, sidebar, and page.
        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: true,
                isQRScannerOpen: true,
                isTabsOverviewOpen: true,
                isSearchEditing: true,
                isFindBarOpen: true,
                isPadSidebarOpen: true,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: true,
                openerTabId: "opener-1"
            ),
            .closeNovelReader
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: true,
                isTabsOverviewOpen: true,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .dismissQRScanner
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: true,
                isSearchEditing: true,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .dismissTabsOverview
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: true,
                isFindBarOpen: true,
                isPadSidebarOpen: true,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .dismissSearch
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: true,
                isPadSidebarOpen: true,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .dismissFindBar
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: true,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .dismissPadSidebar
        )
    }

    func testResolveHandlesGlobalWebHistoryOpenerAndHome() {
        // Web pages with history are now handled globally by Vela.
        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: true,
                hasValidOpener: true,
                openerTabId: "tab-0"
            ),
            .webHistoryBack
        )

        // First page of a child tab falls back to opener tab.
        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: false,
                hasValidOpener: true,
                openerTabId: "tab-0"
            ),
            .returnToOpener("tab-0")
        )

        // First page without opener returns to Home.
        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: false,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: false,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .returnToHome
        )

        // Blank home tab has nothing to go back to; home tab with stored page returns to page.
        XCTAssertNil(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: true,
                hasStoredURL: false,
                isFailure: false,
                canWebGoBack: false,
                hasValidOpener: false,
                openerTabId: ""
            )
        )

        XCTAssertEqual(
            EdgeSwipeBackTarget.resolve(
                hasPresentedSheet: false,
                isNovelOpen: false,
                isQRScannerOpen: false,
                isTabsOverviewOpen: false,
                isSearchEditing: false,
                isFindBarOpen: false,
                isPadSidebarOpen: false,
                hasActiveTab: true,
                isHome: true,
                hasStoredURL: true,
                isFailure: false,
                canWebGoBack: false,
                hasValidOpener: false,
                openerTabId: ""
            ),
            .returnToPage
        )
    }

    func testEdgeWidthsAvoidHorizontalGestureConflicts() {
        XCTAssertEqual(EdgeSwipeBackTarget.webHistoryBack.edgeWidth, 44)
        XCTAssertEqual(EdgeSwipeBackTarget.returnToHome.edgeWidth, 44)
        XCTAssertEqual(EdgeSwipeBackTarget.dismissSearch.edgeWidth, 44)
        XCTAssertEqual(EdgeSwipeBackTarget.dismissTabsOverview.edgeWidth, 22)
        XCTAssertEqual(EdgeSwipeBackTarget.closeNovelReader.edgeWidth, 22)
    }

    func testWaveShapeBoundsScaleWithStretch() {
        let rect = CGRect(x: 0, y: 0, width: 28, height: 184)
        let collapsed = EdgeSwipeBackWaveShape(stretch: 0).path(in: rect).boundingRect
        let expanded = EdgeSwipeBackWaveShape(stretch: 1).path(in: rect).boundingRect
        XCTAssertLessThan(collapsed.width, 0.5)
        XCTAssertGreaterThan(expanded.width, 20)
        XCTAssertEqual(expanded.height, 184, accuracy: 0.5)
    }
}
