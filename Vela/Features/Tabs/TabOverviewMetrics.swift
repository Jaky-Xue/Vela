//
//  TabOverviewMetrics.swift
//  Vela
//
//  Pure geometry and gesture-decision helpers for the tab overview grid:
//  screen-proportional card aspect, slot arithmetic for drag reordering,
//  and upward-swipe deletion thresholds.
//

import CoreGraphics

enum TabOverviewMetrics {
    /// Minimum column widths for compact (iPhone) and regular (iPad) layouts.
    static let compactMinimumCardWidth: CGFloat = 150
    static let regularMinimumCardWidth: CGFloat = 240

    /// Number of grid columns that fit within `availableWidth`.
    static func columnCount(
        availableWidth: CGFloat,
        isRegularWidth: Bool,
        spacing: CGFloat
    ) -> Int {
        let minimum = isRegularWidth ? regularMinimumCardWidth : compactMinimumCardWidth
        guard availableWidth > 0 else { return 1 }
        return max(1, Int((availableWidth + spacing) / (minimum + spacing)))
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

    /// Center point of a card slot in the drag coordinate space.
    static func slotCenter(
        at index: Int,
        count: Int,
        columns: Int,
        cellWidth: CGFloat,
        rowHeights: [CGFloat],
        origin: CGPoint,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat
    ) -> CGPoint? {
        guard columns > 0, index >= 0, index < count else { return nil }
        let row = index / columns
        guard row < rowHeights.count else { return nil }
        let column = index % columns
        var y = origin.y
        for earlierRow in 0..<row {
            y += rowHeights[earlierRow] + rowSpacing
        }
        return CGPoint(
            x: origin.x + CGFloat(column) * (cellWidth + columnSpacing) + cellWidth / 2,
            y: y + rowHeights[row] / 2
        )
    }

    /// Slot index under a finger point in the drag coordinate space.
    static func slotIndex(
        at point: CGPoint,
        count: Int,
        columns: Int,
        cellWidth: CGFloat,
        rowHeights: [CGFloat],
        origin: CGPoint,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat
    ) -> Int? {
        guard count > 0, columns > 0, !rowHeights.isEmpty else { return nil }
        let pitchX = max(cellWidth + columnSpacing, 1)
        let rawColumn = Int(floor((point.x - origin.x) / pitchX))
        let column = min(max(rawColumn, 0), columns - 1)
        var y = origin.y
        var row = 0
        while row < rowHeights.count - 1, point.y >= y + rowHeights[row] + rowSpacing / 2 {
            y += rowHeights[row] + rowSpacing
            row += 1
        }
        return min(row * columns + column, count - 1)
    }

    /// Distinguishes intentional upward swipe-to-delete from a slow upward
    /// drag meant to reorder a card into an upper row.
    ///
    /// Triggers when any of the following holds:
    /// 1. The finger enters the top delete drop zone (`fingerY <= deleteZoneMaxY`),
    /// 2. The card is already in the top row (`isTopRow`) and pulled predominantly upward, or
    /// 3. The user performs a brisk, predominantly upward flick.
    static func shouldTriggerUpwardDelete(
        fingerY: CGFloat,
        deleteZoneMaxY: CGFloat,
        translation: CGSize,
        predictedEndTranslation: CGSize,
        isTopRow: Bool = false
    ) -> Bool {
        if fingerY <= deleteZoneMaxY {
            return true
        }
        let upwardDistance = -translation.height
        let predictedUpward = -predictedEndTranslation.height
        let horizontalDistance = abs(translation.width)
        let isPredominantlyUpward = upwardDistance > horizontalDistance * 1.1
        guard isPredominantlyUpward else { return false }
        if isTopRow && upwardDistance >= 68 {
            return true
        }
        return upwardDistance >= 52 && predictedUpward >= 125
    }
}
