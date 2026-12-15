//
//  TabOverviewMetricsTests.swift
//  VelaTests
//
//  Unit tests for screen-proportional horizontal tab grid sizing, column-major
//  slot mapping, and direct upward swipe-to-close thresholds.
//

import CoreGraphics
import XCTest
@testable import Vela

final class TabOverviewMetricsTests: XCTestCase {
    func testCardAspectMatchesScreenProportions() {
        let iPhonePortrait = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 393, height: 852),
            isRegularWidth: false
        )
        XCTAssertEqual(iPhonePortrait, 0.55, accuracy: 0.001)

        let iPhoneLandscape = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 852, height: 393),
            isRegularWidth: false
        )
        XCTAssertEqual(iPhoneLandscape, 1.35, accuracy: 0.001)

        let iPadPortrait = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 834, height: 1194),
            isRegularWidth: true
        )
        XCTAssertEqual(iPadPortrait, 834.0 / 1194.0, accuracy: 0.001)

        let initialCompact = TabOverviewMetrics.cardAspect(
            containerSize: .zero,
            isRegularWidth: false
        )
        XCTAssertEqual(initialCompact, 0.58, accuracy: 0.001)
    }

    func testHorizontalRowCountMatchesPhoneAndPadLayouts() {
        // Portrait iPhone: 2 horizontal rows.
        XCTAssertEqual(
            TabOverviewMetrics.rowCount(availableHeight: 620, isRegularWidth: false),
            2
        )
        // Very short landscape iPhone: 1 row so cards remain readable.
        XCTAssertEqual(
            TabOverviewMetrics.rowCount(availableHeight: 240, isRegularWidth: false),
            1
        )
        // Full-height iPad: 2 rows.
        XCTAssertEqual(
            TabOverviewMetrics.rowCount(availableHeight: 700, isRegularWidth: true),
            2
        )
        // Short split-screen iPad: 1 row.
        XCTAssertEqual(
            TabOverviewMetrics.rowCount(availableHeight: 420, isRegularWidth: true),
            1
        )
    }

    func testHorizontalSlotCenterAndIndexRoundTrip() {
        let origin = CGPoint(x: 16, y: 140)
        let cellWidth: CGFloat = 152
        let cellHeight: CGFloat = 290
        let colSpacing: CGFloat = 14
        let rowSpacing: CGFloat = 16

        for index in 0..<7 {
            guard let center = TabOverviewMetrics.horizontalSlotCenter(
                at: index,
                count: 7,
                rows: 2,
                cellWidth: cellWidth,
                cellHeight: cellHeight,
                origin: origin,
                columnSpacing: colSpacing,
                rowSpacing: rowSpacing
            ) else {
                XCTFail("Expected center for slot \(index)")
                continue
            }
            let hit = TabOverviewMetrics.horizontalSlotIndex(
                at: center,
                count: 7,
                rows: 2,
                cellWidth: cellWidth,
                cellHeight: cellHeight,
                origin: origin,
                columnSpacing: colSpacing,
                rowSpacing: rowSpacing
            )
            XCTAssertEqual(hit, index)
        }
    }

    func testDirectUpwardSwipeDetectionAndCommit() {
        // Predominantly upward drag locks immediately into direct close.
        XCTAssertTrue(
            TabOverviewMetrics.isDirectUpwardSwipe(translation: CGSize(width: 4, height: -14))
        )
        // Horizontal scroll drag must NOT lock into upward close.
        XCTAssertFalse(
            TabOverviewMetrics.isDirectUpwardSwipe(translation: CGSize(width: -28, height: -10))
        )
        // Downward drag must NOT lock into upward close.
        XCTAssertFalse(
            TabOverviewMetrics.isDirectUpwardSwipe(translation: CGSize(width: 0, height: 24))
        )

        // Pulling upward >= 72pt commits close even when released slowly.
        XCTAssertTrue(
            TabOverviewMetrics.shouldCommitDirectUpwardClose(
                translation: CGSize(width: 10, height: -76),
                predictedEndTranslation: CGSize(width: 10, height: -76)
            )
        )
        // Quick upward flick commits close with shorter travel.
        XCTAssertTrue(
            TabOverviewMetrics.shouldCommitDirectUpwardClose(
                translation: CGSize(width: 8, height: -40),
                predictedEndTranslation: CGSize(width: 12, height: -130)
            )
        )
        // Small accidental nudge snaps back instead of closing.
        XCTAssertFalse(
            TabOverviewMetrics.shouldCommitDirectUpwardClose(
                translation: CGSize(width: 5, height: -28),
                predictedEndTranslation: CGSize(width: 5, height: -40)
            )
        )
    }

    func testDefaultLayoutModeUsesLargeDeckStyleAcrossDevices() {
        XCTAssertEqual(TabOverviewLayoutMode.defaultMode(isRegularWidth: false), .deck)
        XCTAssertEqual(TabOverviewLayoutMode.defaultMode(isRegularWidth: true), .deck)
    }

    func testDeckCardSizingCentersCardAndLeavesPeekForHorizontalSwipe() {
        let phone = TabOverviewMetrics.deckCardSizing(
            availableSize: CGSize(width: 393, height: 640),
            containerSize: CGSize(width: 393, height: 852),
            isRegularWidth: false,
            headerAllowance: 34
        )
        XCTAssertGreaterThan(phone.cardWidth, 240)
        XCTAssertLessThan(phone.cardWidth, 320)
        // Symmetric centering inset keeps active card centered while neighbors peek
        XCTAssertEqual(phone.horizontalInset, (393 - phone.cardWidth) / 2, accuracy: 0.5)

        let padLandscape = TabOverviewMetrics.deckCardSizing(
            availableSize: CGSize(width: 1194, height: 700),
            containerSize: CGSize(width: 1194, height: 834),
            isRegularWidth: true,
            headerAllowance: 34
        )
        XCTAssertGreaterThan(padLandscape.cardWidth, 420)
        XCTAssertLessThanOrEqual(padLandscape.cardWidth, 550)
    }

    func testAdaptiveGridSizingCentersSmallCountsOnPadAndExpandsToTwoRows() {
        // iPad landscape with 3 tabs: 1 centered row (no sparse top-left orphan)
        let padSparse = TabOverviewMetrics.adaptiveGridSizing(
            availableSize: CGSize(width: 1194, height: 700),
            containerSize: CGSize(width: 1194, height: 834),
            tabCount: 3,
            isRegularWidth: true,
            headerAllowance: 34
        )
        XCTAssertEqual(padSparse.visibleColumns, 4)
        XCTAssertEqual(padSparse.rows, 1)
        XCTAssertTrue(padSparse.shouldCenterHorizontally)
        XCTAssertGreaterThan(padSparse.horizontalInset, 28)

        // iPad landscape with 8 tabs: 2 balanced rows
        let padDense = TabOverviewMetrics.adaptiveGridSizing(
            availableSize: CGSize(width: 1194, height: 700),
            containerSize: CGSize(width: 1194, height: 834),
            tabCount: 8,
            isRegularWidth: true,
            headerAllowance: 34
        )
        XCTAssertEqual(padDense.rows, 2)
        XCTAssertGreaterThan(padDense.cardWidth, 220)

        // iPad portrait with 6 tabs: 3 columns x 2 rows
        let padPortrait = TabOverviewMetrics.adaptiveGridSizing(
            availableSize: CGSize(width: 834, height: 1020),
            containerSize: CGSize(width: 834, height: 1194),
            tabCount: 6,
            isRegularWidth: true,
            headerAllowance: 34
        )
        XCTAssertEqual(padPortrait.visibleColumns, 3)
        XCTAssertEqual(padPortrait.rows, 2)
    }

    func testVelocityBasedUpwardDismissLockAndCommit() {
        // Horizontal swipe must never lock upward dismiss
        XCTAssertFalse(
            TabOverviewMetrics.shouldLockUpwardDismiss(
                translation: CGSize(width: -24, height: -6),
                velocity: CGPoint(x: -520, y: -40)
            )
        )
        // Downward drag must never lock upward dismiss
        XCTAssertFalse(
            TabOverviewMetrics.shouldLockUpwardDismiss(
                translation: CGSize(width: 0, height: 18),
                velocity: CGPoint(x: 0, y: 220)
            )
        )
        // Clean upward flick locks immediately
        XCTAssertTrue(
            TabOverviewMetrics.shouldLockUpwardDismiss(
                translation: CGSize(width: 3, height: -10),
                velocity: CGPoint(x: 20, y: -420)
            )
        )

        // Fast upward flick commits like iOS App Switcher
        XCTAssertTrue(
            TabOverviewMetrics.shouldCommitUpwardDismiss(
                translationY: -36,
                velocityY: -640,
                cardHeight: 420
            )
        )
        // Gentle pull past threshold commits
        XCTAssertTrue(
            TabOverviewMetrics.shouldCommitUpwardDismiss(
                translationY: -120,
                velocityY: -20,
                cardHeight: 420
            )
        )
        // Tiny bump snaps back
        XCTAssertFalse(
            TabOverviewMetrics.shouldCommitUpwardDismiss(
                translationY: -20,
                velocityY: -80,
                cardHeight: 420
            )
        )

        // Faster flick produces shorter fly-out duration
        XCTAssertLessThan(
            TabOverviewMetrics.dismissFlyOutDuration(velocityY: -1800),
            TabOverviewMetrics.dismissFlyOutDuration(velocityY: -300)
        )
    }

    func testNextCenteredTabIDPrefersRightAdjacentAndFallsBackLeft() {
        let ids = ["newest", "second", "third", "oldest"]

        // Closing a middle card advances to its right-hand (older) neighbour, never jumping to "newest".
        XCTAssertEqual(
            TabOverviewMetrics.nextCenteredTabID(afterClosing: "second", in: ids),
            "third"
        )
        // Closing the newest (leftmost) card advances to the next card.
        XCTAssertEqual(
            TabOverviewMetrics.nextCenteredTabID(afterClosing: "newest", in: ids),
            "second"
        )
        // Closing the rightmost (oldest) card falls back to its left-hand neighbour.
        XCTAssertEqual(
            TabOverviewMetrics.nextCenteredTabID(afterClosing: "oldest", in: ids),
            "third"
        )
        // Closing the last remaining card yields nil.
        XCTAssertNil(
            TabOverviewMetrics.nextCenteredTabID(afterClosing: "only", in: ["only"])
        )
    }

    func testMiniWindowViewportTransformPreservesViewportWidthAndAspect() {
        let phone = TabOverviewMetrics.miniWindowViewportTransform(
            cardFaceSize: CGSize(width: 280, height: 480),
            viewportSize: CGSize(width: 393, height: 852)
        )
        XCTAssertEqual(phone.scale, 280.0 / 393.0, accuracy: 0.0001)
        XCTAssertEqual(phone.logicalSize.width, 393.0, accuracy: 0.01)
        XCTAssertEqual(phone.logicalSize.width * phone.scale, 280.0, accuracy: 0.01)
        XCTAssertEqual(phone.logicalSize.height * phone.scale, 480.0, accuracy: 0.01)

        let pad = TabOverviewMetrics.miniWindowViewportTransform(
            cardFaceSize: CGSize(width: 500, height: 380),
            viewportSize: CGSize(width: 1194, height: 834)
        )
        XCTAssertEqual(pad.scale, 500.0 / 1194.0, accuracy: 0.0001)
        XCTAssertEqual(pad.logicalSize.width, 1194.0, accuracy: 0.01)
        XCTAssertEqual(pad.logicalSize.height * pad.scale, 380.0, accuracy: 0.01)
    }
}
