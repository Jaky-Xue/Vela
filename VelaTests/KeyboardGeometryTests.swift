//
//  KeyboardGeometryTests.swift
//  VelaTests
//
//  Verifies docked vs. floating keyboard classification and scroll inset math
//  shared across the browser shell, web containers, and login sheet.
//

import CoreGraphics
import XCTest
@testable import Vela

final class KeyboardGeometryTests: XCTestCase {
    private let phoneWindow = CGRect(x: 0, y: 0, width: 393, height: 852)
    private let padWindow = CGRect(x: 0, y: 0, width: 1024, height: 1366)

    func testDockedIPhoneKeyboardOcclusionAndInsetSubtractingSafeArea() {
        let keyboard = CGRect(x: 0, y: 516, width: 393, height: 336)

        XCTAssertTrue(KeyboardGeometry.isDocked(keyboardFrameOnScreen: keyboard, in: phoneWindow))
        XCTAssertEqual(
            KeyboardGeometry.dockedOcclusion(keyboardFrameOnScreen: keyboard, in: phoneWindow),
            336,
            accuracy: 0.001
        )
        XCTAssertEqual(
            KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboard,
                windowFrameOnScreen: phoneWindow,
                viewFrameOnScreen: phoneWindow,
                viewSafeAreaBottom: 0
            ),
            336,
            accuracy: 0.001
        )
        XCTAssertEqual(
            KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboard,
                windowFrameOnScreen: phoneWindow,
                viewFrameOnScreen: phoneWindow,
                viewSafeAreaBottom: 34
            ),
            302,
            accuracy: 0.001
        )
    }

    func testDockedNarrowIPadKeyboardCountsAsDocked() {
        let dockedPadKeyboard = CGRect(x: 112, y: 980, width: 800, height: 386)

        XCTAssertTrue(KeyboardGeometry.isDocked(keyboardFrameOnScreen: dockedPadKeyboard, in: padWindow))
        XCTAssertEqual(
            KeyboardGeometry.dockedOcclusion(keyboardFrameOnScreen: dockedPadKeyboard, in: padWindow),
            386,
            accuracy: 0.001
        )
    }

    func testFloatingIPadKeyboardProducesZeroOcclusion() {
        let detachedFloatingKeyboard = CGRect(x: 620, y: 740, width: 320, height: 260)
        XCTAssertFalse(KeyboardGeometry.isDocked(keyboardFrameOnScreen: detachedFloatingKeyboard, in: padWindow))
        XCTAssertEqual(
            KeyboardGeometry.dockedOcclusion(keyboardFrameOnScreen: detachedFloatingKeyboard, in: padWindow),
            0,
            accuracy: 0.001
        )

        let narrowBottomFloatingKeyboard = CGRect(x: 640, y: 1106, width: 320, height: 260)
        XCTAssertFalse(KeyboardGeometry.isDocked(keyboardFrameOnScreen: narrowBottomFloatingKeyboard, in: padWindow))
        XCTAssertEqual(
            KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: narrowBottomFloatingKeyboard,
                windowFrameOnScreen: padWindow,
                viewFrameOnScreen: padWindow,
                viewSafeAreaBottom: 20
            ),
            0,
            accuracy: 0.001
        )
    }

    func testHiddenOrEmptyFramesProduceZeroInset() {
        let hiddenKeyboard = CGRect(x: 0, y: 852, width: 393, height: 336)
        XCTAssertFalse(KeyboardGeometry.isDocked(keyboardFrameOnScreen: hiddenKeyboard, in: phoneWindow))
        XCTAssertEqual(
            KeyboardGeometry.dockedOcclusion(keyboardFrameOnScreen: hiddenKeyboard, in: phoneWindow),
            0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            KeyboardGeometry.dockedOcclusion(keyboardFrameOnScreen: hiddenKeyboard, in: .zero),
            0,
            accuracy: 0.001
        )
    }

    func testLiftedContainerOnlyAppliesRemainingKeyboardOverlap() {
        let keyboard = CGRect(x: 0, y: 980, width: 1024, height: 386)
        let liftedCard = CGRect(x: 192, y: 120, width: 640, height: 890) // maxY == 1010

        XCTAssertEqual(
            KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboard,
                windowFrameOnScreen: padWindow,
                viewFrameOnScreen: liftedCard,
                viewSafeAreaBottom: 0
            ),
            30,
            accuracy: 0.001
        )

        let clearedCard = CGRect(x: 192, y: 120, width: 640, height: 820) // maxY == 940
        XCTAssertEqual(
            KeyboardGeometry.scrollBottomInset(
                keyboardFrameOnScreen: keyboard,
                windowFrameOnScreen: padWindow,
                viewFrameOnScreen: clearedCard,
                viewSafeAreaBottom: 0
            ),
            0,
            accuracy: 0.001
        )
    }
}
