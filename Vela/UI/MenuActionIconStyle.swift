//
//  MenuActionIconStyle.swift
//  Vela
//
//  Vibrant, high-contrast semantic color tokens shared by the menu panel,
//  menu editor, and toolbar editor so actions stay visually recognizable
//  across light and dark appearances.
//

import SwiftUI
import UIKit

struct VibrantTileColors {
    let topHex: UInt32
    let bottomHex: UInt32
    /// Brighter luminous ink used on dark-mode translucent tiles so glyphs keep
    /// crisp contrast without washing out.
    let darkGlyphHex: UInt32

    var gradient: LinearGradient {
        LinearGradient(
            colors: [Color(velaHex: topHex), Color(velaHex: bottomHex)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func glyphColor(for colorScheme: ColorScheme) -> Color {
        Color(velaHex: colorScheme == .dark ? darkGlyphHex : bottomHex)
    }

    func tintSurface(for colorScheme: ColorScheme) -> Color {
        Color(velaHex: topHex).opacity(colorScheme == .dark ? 0.22 : 0.11)
    }

    func tintBorder(for colorScheme: ColorScheme) -> Color {
        Color(velaHex: colorScheme == .dark ? darkGlyphHex : topHex)
            .opacity(colorScheme == .dark ? 0.34 : 0.22)
    }
}

extension VelaMenuAction {
    var iconColors: VibrantTileColors {
        switch self {
        case .addBookmark:
            return VibrantTileColors(topHex: 0xF59E0B, bottomHex: 0xC26A00, darkGlyphHex: 0xFCD34D)
        case .share:
            return VibrantTileColors(topHex: 0x2563EB, bottomHex: 0x1D4ED8, darkGlyphHex: 0x60A5FA)
        case .pageTools:
            return VibrantTileColors(topHex: 0x6366F1, bottomHex: 0x4338CA, darkGlyphHex: 0xA5B4FC)
        case .findInPage:
            return VibrantTileColors(topHex: 0x0284C7, bottomHex: 0x0369A1, darkGlyphHex: 0x38BDF8)
        case .novel:
            return VibrantTileColors(topHex: 0x0D9488, bottomHex: 0x0F766E, darkGlyphHex: 0x2DD4BF)
        case .bookshelf:
            return VibrantTileColors(topHex: 0x16A34A, bottomHex: 0x15803D, darkGlyphHex: 0x4ADE80)
        case .passwords:
            return VibrantTileColors(topHex: 0xD97706, bottomHex: 0xB45309, darkGlyphHex: 0xFBBF24)
        case .hideElements:
            return VibrantTileColors(topHex: 0xE11D48, bottomHex: 0xBE123C, darkGlyphHex: 0xFB7185)
        case .desktopSite:
            return VibrantTileColors(topHex: 0x1D4ED8, bottomHex: 0x1E3A8A, darkGlyphHex: 0x60A5FA)
        case .home:
            return VibrantTileColors(topHex: 0x0276D8, bottomHex: 0x0052A3, darkGlyphHex: 0x38BDF8)
        case .bookmarks:
            return VibrantTileColors(topHex: 0xEA580C, bottomHex: 0xC2410C, darkGlyphHex: 0xFB923C)
        case .history:
            return VibrantTileColors(topHex: 0x4F46E5, bottomHex: 0x3730A3, darkGlyphHex: 0x818CF8)
        case .downloads:
            return VibrantTileColors(topHex: 0x0284C7, bottomHex: 0x005BB5, darkGlyphHex: 0x38BDF8)
        case .saveOfflinePage:
            return VibrantTileColors(topHex: 0x0891B2, bottomHex: 0x0E7490, darkGlyphHex: 0x22D3EE)
        case .offlinePages:
            return VibrantTileColors(topHex: 0x059669, bottomHex: 0x047857, darkGlyphHex: 0x34D399)
        case .scanQRCode:
            return VibrantTileColors(topHex: 0xA855F7, bottomHex: 0x7E22CE, darkGlyphHex: 0xC084FC)
        case .privateTab, .leavePrivate:
            return VibrantTileColors(topHex: 0x7C3AED, bottomHex: 0x5B21B6, darkGlyphHex: 0xA78BFA)
        case .reload:
            return VibrantTileColors(topHex: 0x10B981, bottomHex: 0x047857, darkGlyphHex: 0x34D399)
        case .darkMode:
            return VibrantTileColors(topHex: 0x6366F1, bottomHex: 0x3730A3, darkGlyphHex: 0xA5B4FC)
        case .adBlock:
            return VibrantTileColors(topHex: 0x059669, bottomHex: 0x047857, darkGlyphHex: 0x34D399)
        case .secureDns:
            return VibrantTileColors(topHex: 0x0369A1, bottomHex: 0x0C4A6E, darkGlyphHex: 0x38BDF8)
        case .appProxy:
            return VibrantTileColors(topHex: 0x4F46E5, bottomHex: 0x3730A3, darkGlyphHex: 0x818CF8)
        case .userScripts:
            return VibrantTileColors(topHex: 0x16A34A, bottomHex: 0x15803D, darkGlyphHex: 0x4ADE80)
        case .pinchZoom:
            return VibrantTileColors(topHex: 0x0284C7, bottomHex: 0x0369A1, darkGlyphHex: 0x38BDF8)
        case .webrtcGuard:
            return VibrantTileColors(topHex: 0x0891B2, bottomHex: 0x0E7490, darkGlyphHex: 0x22D3EE)
        case .httpsFirst:
            return VibrantTileColors(topHex: 0x0D9488, bottomHex: 0x0F766E, darkGlyphHex: 0x2DD4BF)
        case .searchEngine:
            return VibrantTileColors(topHex: 0x2563EB, bottomHex: 0x1D4ED8, darkGlyphHex: 0x60A5FA)
        case .userAgent:
            return VibrantTileColors(topHex: 0xEA580C, bottomHex: 0xC2410C, darkGlyphHex: 0xFB923C)
        case .appearance:
            return VibrantTileColors(topHex: 0xC026D3, bottomHex: 0x86198F, darkGlyphHex: 0xE879F9)
        case .clearData:
            return VibrantTileColors(topHex: 0xE02424, bottomHex: 0xB01818, darkGlyphHex: 0xF87171)
        case .sitePermissions:
            return VibrantTileColors(topHex: 0x1D4ED8, bottomHex: 0x1E3A8A, darkGlyphHex: 0x60A5FA)
        case .cloudSync:
            return VibrantTileColors(topHex: 0x108A54, bottomHex: 0x0B6B40, darkGlyphHex: 0x34D399)
        case .settings:
            return VibrantTileColors(topHex: 0x636B78, bottomHex: 0x434A54, darkGlyphHex: 0xCBD5E1)
        }
    }
}

extension MenuTile {
    var iconColors: VibrantTileColors {
        switch self {
        case let .action(action):
            return action.iconColors
        case let .shortcut(shortcut):
            let palette: [(UInt32, UInt32, UInt32)] = [
                (0x2563EB, 0x1D4ED8, 0x60A5FA),
                (0x059669, 0x047857, 0x34D399),
                (0x7C3AED, 0x5B21B6, 0xA78BFA),
                (0xE11D48, 0xBE123C, 0xFB7185),
                (0xEA580C, 0xC2410C, 0xFB923C),
                (0x0891B2, 0x0E7490, 0x22D3EE)
            ]
            let idx = IconColorStyle.index(for: shortcut.id) % palette.count
            let entry = palette[idx]
            return VibrantTileColors(topHex: entry.0, bottomHex: entry.1, darkGlyphHex: entry.2)
        }
    }
}

extension ToolbarControl {
    var iconColors: VibrantTileColors {
        switch self {
        case .back:
            return VibrantTileColors(topHex: 0x475569, bottomHex: 0x334155, darkGlyphHex: 0xCBD5E1)
        case .home:
            return VelaMenuAction.home.iconColors
        case .tabs:
            return VibrantTileColors(topHex: 0x2563EB, bottomHex: 0x1D4ED8, darkGlyphHex: 0x60A5FA)
        case .menu:
            return VibrantTileColors(topHex: 0x6366F1, bottomHex: 0x4338CA, darkGlyphHex: 0xA5B4FC)
        case .bookmarks:
            return VelaMenuAction.bookmarks.iconColors
        case .history:
            return VelaMenuAction.history.iconColors
        case .downloads:
            return VelaMenuAction.downloads.iconColors
        case .novel:
            return VelaMenuAction.novel.iconColors
        case .bookshelf:
            return VelaMenuAction.bookshelf.iconColors
        case .passwords:
            return VelaMenuAction.passwords.iconColors
        case .share:
            return VelaMenuAction.share.iconColors
        case .reload:
            return VelaMenuAction.reload.iconColors
        case .find:
            return VelaMenuAction.findInPage.iconColors
        case .settings:
            return VelaMenuAction.settings.iconColors
        case .privateMode:
            return VelaMenuAction.privateTab.iconColors
        }
    }
}
