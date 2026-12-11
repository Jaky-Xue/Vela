//
//  TabOverviewMetrics.swift
//  Vela
//
//  Pure geometry and gesture-decision helpers for the horizontal tab overview
//  grid: screen-proportional card sizing, row counts (2 rows on iPhone,
//  adaptive 1-2 rows on iPad), column-major slot arithmetic for drag
//  reordering, and direct upward swipe-to-close thresholds.
//

import CoreGraphics

enum TabOverviewMetrics {
    struct HorizontalCardSizing: Equatable {
        var rows: Int
        var cardWidth: CGFloat
        var faceHeight: CGFloat
        var cellHeight: CGFloat
        var aspect: CGFloat
    }

    /// Card aspect ratio (width / height) coordinated with the screen/window
    /// proportion rather than clamped to a chunky near-square.
    static func cardAspect(
        containerSize: CGSize,
        isRegularWidth: Bool
    ) -> CGFloat {
        guard containerSize.width > 1, containerSize.height > 1 else {
            return isRegularWidth ? 0.72 : 0.58
        }
        let ratio = containerSize.width / containerSize.height
        let lower: CGFloat = isRegularWidth ? 0.62 : 0.55
        let upper: CGFloat = 1.35
        return min(upper, max(lower, ratio))
    }

    /// Number of horizontal rows in the tab overview grid:
    /// - Phone (compact): 2 rows in portrait, 1 row in very short landscape.
    /// - iPad (regular): 2 rows when vertical space comfortably fits two rows,
    ///   1 row in shorter split-screen windows.
    static func rowCount(
        availableHeight: CGFloat,
        isRegularWidth: Bool
    ) -> Int {
        if isRegularWidth {
            return availableHeight >= 520 ? 2 : 1
        }
        return availableHeight >= 380 ? 2 : 1
    }

    /// Computes horizontal grid card dimensions so cards keep a screen-matched
    /// proportion, fill the vertical space cleanly across `rows`, and allow
    /// adjacent columns to peek in horizontally.
    static func horizontalCardSizing(
        availableSize: CGSize,
        containerSize: CGSize,
        isRegularWidth: Bool,
        rowSpacing: CGFloat,
        verticalPadding: CGFloat,
        titleAllowance: CGFloat
    ) -> HorizontalCardSizing {
        let rows = rowCount(availableHeight: availableSize.height, isRegularWidth: isRegularWidth)
        let aspect = cardAspect(containerSize: containerSize, isRegularWidth: isRegularWidth)
        let usableHeight = max(140, availableSize.height - verticalPadding - rowSpacing * CGFloat(rows - 1))
        let rawCellHeight = usableHeight / CGFloat(rows)
        let rawFaceHeight = max(100, rawCellHeight - titleAllowance)
        let maxCardWidth = availableSize.width > 1
            ? availableSize.width * (isRegularWidth ? 0.44 : 0.74)
            : 220
        let cardWidth = min(max(124, rawFaceHeight * aspect), max(124, maxCardWidth))
        let faceHeight = cardWidth / max(aspect, 0.1)
        let cellHeight = faceHeight + titleAllowance
        return HorizontalCardSizing(
            rows: rows,
            cardWidth: cardWidth,
            faceHeight: faceHeight,
            cellHeight: cellHeight,
            aspect: aspect
        )
    }

    /// Center point of a card slot in a column-major horizontal grid.
    static func horizontalSlotCenter(
        at index: Int,
        count: Int,
        rows: Int,
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        origin: CGPoint,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat
    ) -> CGPoint? {
        guard rows > 0, index >= 0, index < count else { return nil }
        let column = index / rows
        let row = index % rows
        return CGPoint(
            x: origin.x + CGFloat(column) * (cellWidth + columnSpacing) + cellWidth / 2,
            y: origin.y + CGFloat(row) * (cellHeight + rowSpacing) + cellHeight / 2
        )
    }

    /// Slot index under a finger point in a column-major horizontal grid.
    static func horizontalSlotIndex(
        at point: CGPoint,
        count: Int,
        rows: Int,
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        origin: CGPoint,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat
    ) -> Int? {
        guard count > 0, rows > 0 else { return nil }
        let totalColumns = max(1, (count + rows - 1) / rows)
        let pitchX = max(cellWidth + columnSpacing, 1)
        let pitchY = max(cellHeight + rowSpacing, 1)
        let rawColumn = Int(floor((point.x - origin.x) / pitchX))
        let rawRow = Int(floor((point.y - origin.y) / pitchY))
        let column = min(max(rawColumn, 0), totalColumns - 1)
        let row = min(max(rawRow, 0), rows - 1)
        return min(column * rows + row, count - 1)
    }

    /// Returns `true` when an immediate (no long-press) drag on a card in the
    /// horizontal grid should lock into direct upward swipe-to-close rather
    /// than horizontal scrolling.
    static func isDirectUpwardSwipe(translation: CGSize) -> Bool {
        let upward = -translation.height
        return upward >= 10 && upward > abs(translation.width) * 1.15
    }

    /// Returns `true` when releasing a direct upward drag should close the tab.
    static func shouldCommitDirectUpwardClose(
        translation: CGSize,
        predictedEndTranslation: CGSize
    ) -> Bool {
        let upward = -translation.height
        let predictedUpward = -predictedEndTranslation.height
        guard upward > abs(translation.width) * 0.9 || predictedUpward >= 110 else {
            return false
        }
        return upward >= 72 || (upward >= 32 && predictedUpward >= 110)
    }
}
