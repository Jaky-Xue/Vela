//
//  HomeFavoriteTile.swift
//  Vela
//
//  One favourite tile: the site's icon, and its name when the tile shows one.
//  Photo-backed labels have an opaque reading surface. The icon and title
//  keep their individual shapes without changing the grid's hit geometry.
//
//  The home grid and the 外观 ▸ 主页图标 preview draw this same view. Keeping
//  one tile means the settings picture cannot show a shape, size or name rule
//  the home itself does not use.
//

import SwiftUI

struct HomeFavoriteTile: View {
    var isPrivate: Bool = false
    var favorite: HomeFavorite
    var showsTitle: Bool
    var iconSize: CGFloat
    /// `nil` keeps `SiteIconView`'s own proportion, which is the 圆角 shape.
    var cornerRadius: CGFloat?
    var titleColor: Color
    var titleShadow: Color = .clear
    var titleHasBackdrop = false
    /// Whether the tile takes an equal share of its row. The home's grid wants
    /// that; a preview with a fixed number of tiles also wants it, so the
    /// default is on.
    var fillsWidth: Bool = true
    /// Bumped when the user manually requests an icon refresh for this tile.
    var iconRefreshToken: Int = 0
    @Environment(\.browserPalette) private var palette

    var body: some View {
        VStack(spacing: BrowserSpacing.tight) {
            SiteIconView(
                host: favorite.displayHost,
                size: iconSize,
                allowsThirdPartyLookup: !isPrivate,
                cornerRadius: cornerRadius,
                // The shelf draws the largest icons in the app, so it is the
                // one place a page's declared 512-pixel icon is worth a fetch.
                allowsPageDiscovery: !isPrivate,
                persistentCacheKey: isPrivate ? nil : favorite.id,
                refreshToken: iconRefreshToken
            )
            .padding(BrowserSpacing.tight)
            .browserFloatingChrome(
                radius: (cornerRadius ?? iconSize * BrowserSiteIconStyle.cornerRatio) + BrowserSpacing.tight,
                elevation: .card
            )

            if showsTitle {
                Text(favorite.displayTitle)
                    .font(BrowserTypography.caption.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(titleHasBackdrop ? palette.primaryText : titleColor)
                    .shadow(color: titleHasBackdrop ? .clear : titleShadow,
                            radius: BrowserSpacing.hairline)
                    .padding(.horizontal, BrowserSpacing.tight)
                    .padding(.vertical, BrowserSpacing.hairline)
                    .background(titleHasBackdrop ? palette.card : .clear, in: Capsule())
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
            }
        }
        .padding(.vertical, BrowserSpacing.hairline)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
    }
}
