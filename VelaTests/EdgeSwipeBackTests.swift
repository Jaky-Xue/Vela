//
//  EdgeSwipeBackTests.swift
//  VelaTests
//
//  Verifies global edge-swipe-back layer priority, bezel widths, and elastic
//  indicator geometry across browsing, home, and overlay surfaces.
//

import XCTest
import SwiftUI
import UIKit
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

    @MainActor
    func testSurfaceModifierDoesNotClipBottomSafeAreaBleed() async throws {
        let size = CGSize(width: 390, height: 844)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first
        defer { window.isHidden = true }

        // 1. Verify an outer EdgeSwipeBackSurfaceModifier at rest (progress == 0)
        //    never clips an inner `.ignoresSafeArea(.bottom)` child (matching
        //    overlay layers such as TabsOverviewView / NovelReaderView).
        // 2. Verify full-bleed `.ignoresSafeArea(edges: [.bottom, .horizontal])`
        //    applied outside EdgeSwipeBackSurfaceModifier (matching WebViewHost)
        //    paints into the bottom safe area both at rest and mid-swipe.
        enum Placement { case innerIgnoresSafeArea, outerIgnoresSafeArea }
        let cases: [(String, Placement, CGFloat, Int, Int)] = [
            ("idle-inner", .innerIgnoresSafeArea, 0, Int(size.width / 2), Int(size.height - 6)),
            ("idle-outer", .outerIgnoresSafeArea, 0, Int(size.width / 2), Int(size.height - 6)),
            ("active-swipe-outer", .outerIgnoresSafeArea, 0.5, Int(size.width - 20), Int(size.height - 20))
        ]
        for (label, placement, progress, sampleX, sampleY) in cases {
            let root = ZStack {
                Color(red: 0, green: 0, blue: 1)
                    .ignoresSafeArea()

                switch placement {
                case .innerIgnoresSafeArea:
                    ZStack {
                        Color(red: 1, green: 0, blue: 0)
                            .ignoresSafeArea(edges: [.bottom, .horizontal])
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(
                        EdgeSwipeBackSurfaceModifier(
                            progress: progress,
                            isCompleting: false,
                            reduceMotion: false
                        )
                    )
                case .outerIgnoresSafeArea:
                    Color(red: 1, green: 0, blue: 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(
                            EdgeSwipeBackSurfaceModifier(
                                progress: progress,
                                isCompleting: false,
                                reduceMotion: false
                            )
                        )
                        .ignoresSafeArea(edges: [.bottom, .horizontal])
                }
            }

            let controller = UIHostingController(rootView: root)
            controller.additionalSafeAreaInsets = UIEdgeInsets(top: 44, left: 0, bottom: 34, right: 0)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.frame = window.bounds
            controller.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 120_000_000)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let snapshot = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                controller.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }

            let pixel = try XCTUnwrap(
                sampleRGBA(in: snapshot, x: sampleX, y: sampleY),
                "Failed to sample bottom safe-area pixel for \(label)"
            )
            XCTAssertGreaterThan(
                pixel.r, 200,
                "Expected full-bleed surface to paint into bottom safe area during \(label), got RGBA=\(pixel)"
            )
            XCTAssertLessThan(
                pixel.b, 50,
                "Bottom safe area should not be clipped to expose backdrop during \(label), got RGBA=\(pixel)"
            )
        }
    }

    @MainActor
    private func sampleRGBA(
        in image: UIImage,
        x: Int,
        y: Int
    ) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard let cgImage = image.cgImage,
              x >= 0, x < cgImage.width,
              y >= 0, y < cgImage.height,
              let cropped = cgImage.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
            return nil
        }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }
}
