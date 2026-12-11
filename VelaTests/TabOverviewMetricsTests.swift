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
}
