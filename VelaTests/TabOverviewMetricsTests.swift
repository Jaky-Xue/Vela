//
//  TabOverviewMetricsTests.swift
//  VelaTests
//
//  Unit tests for screen-proportional tab card sizing, drag slot mapping,
//  and upward-swipe deletion vs upward-reorder discrimination.
//

import CoreGraphics
import XCTest
@testable import Vela

final class TabOverviewMetricsTests: XCTestCase {
    func testCardAspectMatchesScreenProportions() {
        // Portrait iPhone: tall card (~0.55), no longer squashed into a 0.72 square.
        let iPhonePortrait = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 393, height: 852),
            isRegularWidth: false
        )
        XCTAssertEqual(iPhonePortrait, 0.55, accuracy: 0.001)

        // Landscape iPhone: wide card clamped cleanly at 1.35.
        let iPhoneLandscape = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 852, height: 393),
            isRegularWidth: false
        )
        XCTAssertEqual(iPhoneLandscape, 1.35, accuracy: 0.001)

        // Portrait iPad: follows exact screen ratio (~0.70).
        let iPadPortrait = TabOverviewMetrics.cardAspect(
            containerSize: CGSize(width: 834, height: 1194),
            isRegularWidth: true
        )
        XCTAssertEqual(iPadPortrait, 834.0 / 1194.0, accuracy: 0.001)

        // Unmeasured first frame falls back cleanly without flashing square.
        let initialCompact = TabOverviewMetrics.cardAspect(
            containerSize: .zero,
            isRegularWidth: false
        )
        XCTAssertEqual(initialCompact, 0.58, accuracy: 0.001)
    }

    func testColumnCountRespectsDeviceWidth() {
        XCTAssertEqual(
            TabOverviewMetrics.columnCount(availableWidth: 361, isRegularWidth: false, spacing: 16),
            2
        )
        XCTAssertEqual(
            TabOverviewMetrics.columnCount(availableWidth: 1000, isRegularWidth: true, spacing: 16),
            3
        )
    }

    func testSlotCenterAndSlotIndexRoundTripAcrossRows() {
        let origin = CGPoint(x: 16, y: 140)
        let rowHeights: [CGFloat] = [300, 300, 300]
        let cellWidth: CGFloat = 172
        let colSpacing: CGFloat = 16
        let rowSpacing: CGFloat = 20

        for index in 0..<5 {
            guard let center = TabOverviewMetrics.slotCenter(
                at: index,
                count: 5,
                columns: 2,
                cellWidth: cellWidth,
                rowHeights: rowHeights,
                origin: origin,
                columnSpacing: colSpacing,
                rowSpacing: rowSpacing
            ) else {
                XCTFail("Expected center for slot \(index)")
                continue
            }
            let hit = TabOverviewMetrics.slotIndex(
                at: center,
                count: 5,
                columns: 2,
                cellWidth: cellWidth,
                rowHeights: rowHeights,
                origin: origin,
                columnSpacing: colSpacing,
                rowSpacing: rowSpacing
            )
            XCTAssertEqual(hit, index)
        }
    }

    func testUpwardDeleteTriggersInTopZoneOrOnBriskUpwardFlick() {
        // Entering top delete drop zone always arms deletion.
        XCTAssertTrue(
            TabOverviewMetrics.shouldTriggerUpwardDelete(
                fingerY: 140,
                deleteZoneMaxY: 160,
                translation: CGSize(width: 0, height: -40),
                predictedEndTranslation: CGSize(width: 0, height: -50)
            )
        )

        // Pulling a top-row card upward arms deletion without requiring a fast flick.
        XCTAssertTrue(
            TabOverviewMetrics.shouldTriggerUpwardDelete(
                fingerY: 220,
                deleteZoneMaxY: 160,
                translation: CGSize(width: 8, height: -72),
                predictedEndTranslation: CGSize(width: 8, height: -72),
                isTopRow: true
            )
        )

        // Brisk predominantly upward flick arms deletion even in lower rows.
        XCTAssertTrue(
            TabOverviewMetrics.shouldTriggerUpwardDelete(
                fingerY: 360,
                deleteZoneMaxY: 160,
                translation: CGSize(width: 12, height: -60),
                predictedEndTranslation: CGSize(width: 18, height: -150),
                isTopRow: false
            )
        )

        // Slow upward drag from a lower row to reorder into an upper row must NOT delete.
        XCTAssertFalse(
            TabOverviewMetrics.shouldTriggerUpwardDelete(
                fingerY: 260,
                deleteZoneMaxY: 160,
                translation: CGSize(width: -20, height: -90),
                predictedEndTranslation: CGSize(width: -25, height: -100),
                isTopRow: false
            )
        )

        // Horizontal drag must NOT delete.
        XCTAssertFalse(
            TabOverviewMetrics.shouldTriggerUpwardDelete(
                fingerY: 300,
                deleteZoneMaxY: 160,
                translation: CGSize(width: -140, height: -60),
                predictedEndTranslation: CGSize(width: -240, height: -90),
                isTopRow: true
            )
        )
    }
}
