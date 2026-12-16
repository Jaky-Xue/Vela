//
//  TabOverviewMetrics.swift
//  Vela
//
//  Pure geometry and gesture-decision helpers for the tab overview:
//  - Screen-proportional deck carousel sizing (iOS App Switcher style)
//  - Adaptive horizontal grid sizing for iPhone and iPad (including Split View,
//    Stage Manager, portrait/landscape, and balanced centering for small counts)
//  - Column-major slot arithmetic for drag reordering
//  - Velocity-aware upward swipe-to-dismiss thresholds and fly-out physics.
//

import CoreGraphics

enum TabOverviewChromeLayout: Equatable {
    /// Portrait phone or narrow Split View: header + floating bottom dock.
    case compactPortrait
    /// Landscape phone (short vertical height): slim single-row top bar and no
    /// bottom dock so landscape cards keep maximum vertical breathing room.
    case compactLandscape
    /// Regular-width iPad (portrait, landscape, or wide multitasking).
    case regular

    static func resolve(
        containerSize: CGSize,
        horizontalSizeClassIsRegular: Bool,
        isPadIdiom: Bool = false
    ) -> TabOverviewChromeLayout {
        let width = containerSize.width
        let height = containerSize.height
        let isLandscape = width > 1 && height > 1 && width > height * 1.05

        // Landscape phones (including Pro Max whose horizontalSizeClass is
        // `.regular`) have short vertical height and must use compactLandscape.
        if height > 1 && height < 500 && isLandscape && !isPadIdiom {
            return .compactLandscape
        }
        if horizontalSizeClassIsRegular
            || (isPadIdiom && width >= 640)
            || (width >= 680 && height >= 520) {
            return .regular
        }
        if isLandscape && height > 1 && height < 520 {
            return .compactLandscape
        }
        return .compactPortrait
    }
}

enum TabOverviewLayoutMode: String, CaseIterable, Equatable {
    /// Single-row horizontal card deck (iOS App Switcher style).
    case deck
    /// Adaptive 1-or-2-row horizontal grid (iPadOS multitasking / Safari style).
    case grid

    static func defaultMode(isRegularWidth: Bool) -> TabOverviewLayoutMode {
        .deck
    }
}

enum TabOverviewMetrics {
    struct HorizontalCardSizing: Equatable {
        var rows: Int
        var cardWidth: CGFloat
        var faceHeight: CGFloat
        var cellHeight: CGFloat
        var aspect: CGFloat
    }

    struct DeckCardSizing: Equatable {
        var cardWidth: CGFloat
        var faceHeight: CGFloat
        var cellHeight: CGFloat
        var aspect: CGFloat
        var cardSpacing: CGFloat
        var horizontalInset: CGFloat
    }

    struct AdaptiveGridSizing: Equatable {
        var rows: Int
        var visibleColumns: Int
        var cardWidth: CGFloat
        var faceHeight: CGFloat
        var cellHeight: CGFloat
        var aspect: CGFloat
        var columnSpacing: CGFloat
        var rowSpacing: CGFloat
        var horizontalInset: CGFloat
        var contentWidth: CGFloat
        var contentHeight: CGFloat
        var shouldCenterHorizontally: Bool
    }

    struct SnapshotLayout: Equatable {
        /// Uniformly scaled image size placed top-centered inside the card face.
        var drawSize: CGSize
        /// Whether the rendered image covers the card's full height.
        var fillsCardHeight: Bool
    }

    /// Card aspect ratio (width / height) matching the real web viewport
    /// proportion across iPhone and iPad in both orientations so snapshots and
    /// Hero transitions land pixel-for-pixel without horizontal cropping.
    static func cardAspect(
        containerSize: CGSize,
        isRegularWidth: Bool
    ) -> CGFloat {
        guard containerSize.width > 1, containerSize.height > 1 else {
            return isRegularWidth ? 0.72 : 0.48
        }
        let ratio = containerSize.width / containerSize.height
        let lower: CGFloat = 0.42
        let upper: CGFloat = 2.25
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

    /// Single-row App Switcher deck sizing: generous cards with symmetric
    /// centering inset so adjacent cards peek cleanly on both edges and every
    /// swipe left/right glides smoothly across portrait and landscape.
    static func deckCardSizing(
        availableSize: CGSize,
        containerSize: CGSize,
        isRegularWidth: Bool,
        headerAllowance: CGFloat,
        chromeLayout: TabOverviewChromeLayout? = nil
    ) -> DeckCardSizing {
        let safeWidth = max(availableSize.width, 320)
        let safeHeight = max(availableSize.height, 180)
        let isLandscape = safeWidth > safeHeight * 1.08
        let layout = chromeLayout ?? (
            isRegularWidth
                ? .regular
                : ((isLandscape && safeHeight < 460) ? .compactLandscape : .compactPortrait)
        )
        let aspect = cardAspect(containerSize: containerSize, isRegularWidth: layout == .regular)

        let verticalMargin: CGFloat
        let minFaceHeight: CGFloat
        let widthFraction: CGFloat
        let maxCardWidthCap: CGFloat
        let spacing: CGFloat

        switch layout {
        case .regular:
            verticalMargin = 56
            minFaceHeight = 160
            widthFraction = isLandscape ? 0.48 : 0.56
            maxCardWidthCap = isLandscape ? 560 : 540
            spacing = 24
        case .compactLandscape:
            verticalMargin = 18
            minFaceHeight = 120
            widthFraction = 0.66
            maxCardWidthCap = 520
            spacing = 16
        case .compactPortrait:
            verticalMargin = 44
            minFaceHeight = 160
            widthFraction = isLandscape ? 0.62 : 0.74
            maxCardWidthCap = isLandscape ? 460 : 340
            spacing = 16
        }

        let maxFaceHeight = max(minFaceHeight, safeHeight - headerAllowance - verticalMargin)
        let targetWidth = min(safeWidth * widthFraction, maxCardWidthCap)
        let widthFromHeight = maxFaceHeight * aspect
        let cardWidth = max(168, min(targetWidth, widthFromHeight))
        let faceHeight = cardWidth / max(aspect, 0.1)
        let cellHeight = faceHeight + headerAllowance
        let inset = max(16, (safeWidth - cardWidth) / 2)

        return DeckCardSizing(
            cardWidth: cardWidth,
            faceHeight: faceHeight,
            cellHeight: cellHeight,
            aspect: aspect,
            cardSpacing: spacing,
            horizontalInset: inset
        )
    }

    /// Adaptive iPad/iPhone horizontal grid sizing:
    /// - Uses 1 vertically-centered row when all tabs fit comfortably in one row
    ///   (avoiding sparse top-left orphans on large iPad canvases).
    /// - Uses 2 horizontally-scrollable rows when more tabs are open and height allows.
    /// - Computes crisp, balanced column widths across iPad mini, iPad Air/Pro
    ///   portrait & landscape, Split View, and iPhone.
    static func adaptiveGridSizing(
        availableSize: CGSize,
        containerSize: CGSize,
        tabCount: Int,
        isRegularWidth: Bool,
        headerAllowance: CGFloat
    ) -> AdaptiveGridSizing {
        let safeWidth = max(availableSize.width, 320)
        let safeHeight = max(availableSize.height, 260)
        let isLandscape = safeWidth > safeHeight * 1.08
        let aspect = cardAspect(containerSize: containerSize, isRegularWidth: isRegularWidth)

        let columnSpacing: CGFloat = isRegularWidth ? 22 : 14
        let rowSpacing: CGFloat = isRegularWidth ? 22 : 16
        let baseInset: CGFloat = isRegularWidth ? 28 : 16
        let verticalPadding: CGFloat = isRegularWidth ? 32 : 20

        let preferredColumns: Int
        if isRegularWidth {
            if safeWidth >= 1120 {
                preferredColumns = 4
            } else if safeWidth >= 780 {
                preferredColumns = 3
            } else {
                preferredColumns = 2
            }
        } else {
            preferredColumns = isLandscape ? 3 : 2
        }

        let maxRows = rowCount(availableHeight: safeHeight, isRegularWidth: isRegularWidth)
        let effectiveRows: Int
        if tabCount <= preferredColumns {
            effectiveRows = 1
        } else {
            effectiveRows = maxRows
        }

        // Compute card width so preferredColumns fit cleanly with balanced gutters
        // (and when overflowing horizontally, leave a gentle peek of the next column).
        let totalColumnsForCount = max(1, (max(tabCount, 1) + effectiveRows - 1) / effectiveRows)
        let overflows = totalColumnsForCount > preferredColumns
        let peekAllowance: CGFloat = overflows ? (isRegularWidth ? 44 : 26) : 0
        let usableWidth = max(220, safeWidth - baseInset * 2 - peekAllowance - columnSpacing * CGFloat(preferredColumns - 1))
        let widthByColumns = usableWidth / CGFloat(preferredColumns)

        let usableHeight = max(160, safeHeight - verticalPadding - rowSpacing * CGFloat(effectiveRows - 1))
        let rawCellHeight = usableHeight / CGFloat(effectiveRows)
        let maxFaceHeight = max(110, rawCellHeight - headerAllowance)
        let widthByHeight = maxFaceHeight * aspect

        // Cap card width on 1-row sparse layouts so a single tab on a 13" iPad
        // doesn't balloon into an oversized poster.
        let singleRowCap: CGFloat = isRegularWidth
            ? min(safeWidth * (isLandscape ? 0.34 : 0.44), 380)
            : min(safeWidth * 0.68, 280)
        let maxCardWidth = effectiveRows == 1 ? min(widthByColumns, singleRowCap) : widthByColumns
        let cardWidth = max(132, min(maxCardWidth, widthByHeight))
        let faceHeight = cardWidth / max(aspect, 0.1)
        let cellHeight = faceHeight + headerAllowance

        let contentWidth = CGFloat(totalColumnsForCount) * cardWidth
            + CGFloat(max(0, totalColumnsForCount - 1)) * columnSpacing
        let actualRows = min(max(tabCount, 1), effectiveRows)
        let contentHeight = CGFloat(actualRows) * cellHeight
            + CGFloat(max(0, actualRows - 1)) * rowSpacing

        let fitsHorizontally = contentWidth + baseInset * 2 <= safeWidth
        let resolvedInset = fitsHorizontally
            ? max(baseInset, (safeWidth - contentWidth) / 2)
            : baseInset

        return AdaptiveGridSizing(
            rows: effectiveRows,
            visibleColumns: preferredColumns,
            cardWidth: cardWidth,
            faceHeight: faceHeight,
            cellHeight: cellHeight,
            aspect: aspect,
            columnSpacing: columnSpacing,
            rowSpacing: rowSpacing,
            horizontalInset: resolvedInset,
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            shouldCenterHorizontally: fitsHorizontally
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

    /// Returns `true` when a UIKit pan velocity/translation should lock into
    /// upward swipe-to-dismiss instead of horizontal scrolling.
    static func shouldLockUpwardDismiss(translation: CGSize, velocity: CGPoint) -> Bool {
        let upwardVelocity = -velocity.y
        let upwardDistance = -translation.height
        if upwardVelocity >= 20 && upwardVelocity > abs(velocity.x) * 1.15 {
            return true
        }
        return upwardDistance >= 6 && upwardDistance > abs(translation.width) * 1.15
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

    /// Velocity-aware App Switcher dismiss decision from UIKit pan gesture.
    static func shouldCommitUpwardDismiss(
        translationY: CGFloat,
        velocityY: CGFloat,
        cardHeight: CGFloat
    ) -> Bool {
        let upward = -translationY
        let upwardVelocity = -velocityY
        let distanceThreshold = min(115, max(72, cardHeight * 0.28))
        if upward >= distanceThreshold {
            return true
        }
        // Fast upward flick (like clearing background apps on iOS)
        if upward >= 24 && upwardVelocity >= 480 {
            return true
        }
        let projected = upward + max(0, upwardVelocity) * 0.16
        return upward >= 32 && projected >= 135
    }

    /// Computes a velocity-matched fly-out duration so fast flicks feel instant
    /// and gentle pulls glide smoothly off the top edge.
    static func dismissFlyOutDuration(velocityY: CGFloat) -> Double {
        let speed = max(0, -velocityY)
        if speed >= 1600 { return 0.14 }
        if speed >= 900 { return 0.17 }
        return 0.21
    }

    /// Computes which tab card should take center focus after `closingID` is
    /// removed from `orderedIDs`.
    ///
    /// Prefers the right-adjacent card (the next older tab that glides into
    /// the vacated slot), falling back to the left-adjacent card when closing
    /// the rightmost card, or `nil` when no tabs remain.
    static func nextCenteredTabID(
        afterClosing closingID: String,
        in orderedIDs: [String]
    ) -> String? {
        guard let index = orderedIDs.firstIndex(of: closingID) else {
            return orderedIDs.first
        }
        var remaining = orderedIDs
        remaining.remove(at: index)
        guard !remaining.isEmpty else { return nil }
        return remaining[min(index, remaining.count - 1)]
    }

    /// Computes anti-crop image draw geometry inside a card face.
    ///
    /// - Same-orientation snapshots whose aspect ratio matches the card (or
    ///   differs by <= 8% due to status-bar strip changes) fill edge-to-edge
    ///   without visible gaps.
    /// - Cross-orientation snapshots (e.g. a landscape capture viewed after
    ///   rotating to portrait, or vice versa) fit cleanly to the full card
    ///   width from the top edge so left and right page content is never
    ///   clipped; any lower uncovered band shows the tab's page background.
    static func snapshotLayout(
        imageSize: CGSize,
        cardSize: CGSize
    ) -> SnapshotLayout {
        guard imageSize.width > 0.5, imageSize.height > 0.5,
              cardSize.width > 0.5, cardSize.height > 0.5 else {
            return SnapshotLayout(drawSize: cardSize, fillsCardHeight: true)
        }
        let imageAspect = imageSize.width / imageSize.height
        let cardAspect = cardSize.width / cardSize.height
        let relativeRatio = imageAspect / cardAspect

        if relativeRatio > 1.0 && relativeRatio <= 1.08 {
            let drawHeight = cardSize.height
            let drawWidth = drawHeight * imageAspect
            return SnapshotLayout(
                drawSize: CGSize(width: drawWidth, height: drawHeight),
                fillsCardHeight: true
            )
        }

        let drawWidth = cardSize.width
        let drawHeight = drawWidth / imageAspect
        return SnapshotLayout(
            drawSize: CGSize(width: drawWidth, height: drawHeight),
            fillsCardHeight: drawHeight >= cardSize.height - 0.5
        )
    }

    /// Estimates the centered card face rect in window coordinates when
    /// entering the tab overview before the scroll deck reports its live frame.
    static func estimatedCenteredCardFrame(
        windowFrame: CGRect,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        isRegularWidth: Bool,
        headerAllowance: CGFloat = 34,
        chromeLayout: TabOverviewChromeLayout? = nil
    ) -> CGRect {
        let isLandscape = windowFrame.width > windowFrame.height * 1.05
        let layout = chromeLayout ?? (
            isRegularWidth
                ? .regular
                : ((isLandscape && windowFrame.height < 500) ? .compactLandscape : .compactPortrait)
        )
        let effectiveHeaderAllowance: CGFloat = layout == .compactLandscape ? 26 : headerAllowance
        let topBarAllowance: CGFloat
        let bottomDockAllowance: CGFloat
        switch layout {
        case .regular:
            topBarAllowance = 64
            bottomDockAllowance = 16
        case .compactLandscape:
            topBarAllowance = 48
            bottomDockAllowance = 8
        case .compactPortrait:
            topBarAllowance = 58
            bottomDockAllowance = 68
        }
        let deckOriginY = windowFrame.minY + safeTop + topBarAllowance
        let deckHeight = max(
            180,
            windowFrame.height - safeTop - safeBottom - topBarAllowance - bottomDockAllowance
        )
        let available = CGSize(width: windowFrame.width, height: deckHeight)
        let sizing = deckCardSizing(
            availableSize: available,
            containerSize: windowFrame.size,
            isRegularWidth: layout == .regular,
            headerAllowance: effectiveHeaderAllowance,
            chromeLayout: layout
        )
        let x = windowFrame.minX + (windowFrame.width - sizing.cardWidth) / 2
        let cellTopY = deckOriginY + (deckHeight - sizing.cellHeight) / 2
        let faceY = cellTopY + effectiveHeaderAllowance
        return CGRect(x: x, y: faceY, width: sizing.cardWidth, height: sizing.faceHeight)
    }
}
