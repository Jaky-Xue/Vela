//
//  Theme.swift
//  Vela
//
//  Shared visual tokens. Typography follows system text styles, while sizes
//  distinguish the visible symbol from its touch target.
//
//  A palette is a value, not a set of asset-catalogue colours. That is what lets
//  a palette be swapped at runtime without a relaunch, which is a promise the
//  settings screen makes to the user.
//
//  Every token is a light/dark pair resolved through a dynamic `UIColor`, so a
//  single `palette.chromeBackground` is correct in both appearances and
//  re-resolves without a rebuild. That matters more than the token list
//  suggests: the user can pull Control Centre and switch appearance while the
//  app is on screen, so a palette carrying one set of fixed colours is stuck in
//  whichever mode it was authored for. Nothing in the chrome reads a fixed
//  colour.
//

import SwiftUI
import UIKit

// MARK: - Appearance

/// Which appearance the user asked for.
///
/// iOS offers both a system setting and a per-app override, so the per-app mode
/// is its own setting; `.system` means the window's override is cleared and the
/// system's own choice applies.
public enum AppearanceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return String(localized: "跟随系统", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .light: return String(localized: "浅色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        case .dark: return String(localized: "深色", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale)
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    public var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The style the app is actually rendering in right now.
    ///
    /// In 跟随系统 that is the system's own choice, read from the screen rather
    /// than from a view's trait collection: the view's trait is exactly what
    /// an override changes, so reading it back would report the old forced
    /// mode. This value is what the web views are pinned to, so a page's
    /// `prefers-color-scheme` changes with the chrome instead of on the next
    /// reload.
    @MainActor
    public var effectiveUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system:
            let style = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.screen.traitCollection.userInterfaceStyle
            return style == .dark ? .dark : .light
        }
    }

    /// Applies the choice to every window on the spot.
    ///
    /// This is the only carrier of the choice. `preferredColorScheme` was
    /// removed deliberately: once SwiftUI had been given a scheme it could not
    /// be cleared, so switching back to 跟随系统 left the previous forced
    /// scheme pinned in the view tree while the window had already returned to
    /// the system's. A window override can be cleared — `unspecified` means
    /// the system's choice — and it changes the trait collection immediately,
    /// so every dynamic colour resolves in the new mode in the same run loop,
    /// sheets included.
    @MainActor
    public func applyToAllWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = userInterfaceStyle
                // A presented sheet lives in its own view controller subtree
                // and can keep the trait it was presented under. Walking the
                // presentation chain sets the override where the sheet's
                // dynamic colours actually resolve.
                var presented = window.rootViewController?.presentedViewController
                while let controller = presented {
                    controller.overrideUserInterfaceStyle = userInterfaceStyle
                    controller.view.setNeedsLayout()
                    controller.view.layoutIfNeeded()
                    presented = controller.presentedViewController
                }
                // A Stage Manager window that is not key may not redraw on the
                // trait change alone; laying it out here resolves its dynamic
                // colours in the same pass as the active window.
                window.setNeedsLayout()
                window.layoutIfNeeded()
            }
        }
    }
}

public extension Notification.Name {
    /// Broadcast when the system appearance changes while 跟随系统 is active.
    /// Every window observes it so an inactive Stage Manager window changes
    /// with the active one.
    static let velaSystemAppearanceChanged = Notification.Name("org.vela.system-appearance-changed")
}

// MARK: - Tokens

/// The colour tokens one palette needs, for one appearance.
///
/// Split out from `BrowserPalette` so a palette can ship two complete sets and
/// so a view that needs a *literal* colour for the current scheme (a UIKit
/// backdrop, say) can ask for one instead of a dynamic colour.
struct BrowserColorTokens: Equatable, Sendable {
    /// Selection, links, the progress line.
    var accent: Color
    /// The chrome fill behind the address bar and toolbar materials.
    var chrome: Color
    /// The page background behind web content.
    var surface: Color
    /// The fill of a raised card: the omnibox suggestion list, grouped rows.
    var card: Color
    /// The hairline around a raised card. Without it a dark card on a dark
    /// surface has no edge at all.
    var cardStroke: Color
    var separator: Color
    var primaryText: Color
    var secondaryText: Color
    /// The fill of a control inside the chrome, e.g. the address field.
    var controlFill: Color
    /// The background of the keyboard-highlighted omnibox row.
    var rowHighlight: Color
    /// The background painted behind the substring a query matched.
    var matchHighlight: Color
    /// Text drawn on top of `accent`.
    var onAccent: Color
}

/// A colour palette.
///
/// appearance model described in the file header.
struct BrowserPalette: Equatable, Identifiable, Sendable {
    var id: String
    var displayName: String
    var light: BrowserColorTokens
    var dark: BrowserColorTokens
    var visualStyle: BrowserVisualStyle = .standard

    /// The token set for an explicit appearance.
    ///
    /// Used where a literal colour is required — a UIKit view that is configured
    /// once per update pass, or a preview pinned to one mode.
    func tokens(for scheme: ColorScheme) -> BrowserColorTokens {
        scheme == .dark ? dark : light
    }

    /// Builds a colour that resolves against the current appearance.
    ///
    /// This is the trick the whole file rests on: SwiftUI resolves a
    /// `UIColor`'s dynamic provider against the environment's `colorScheme`, so
    /// one stored `Color` covers both modes and nothing has to be threaded
    /// through the view tree.
    private func adaptive(_ key: KeyPath<BrowserColorTokens, Color>) -> Color {
        let light = light[keyPath: key]
        let dark = dark[keyPath: key]
        return Color(uiColor: UIColor(dynamicProvider: { trait in
            UIColor(trait.userInterfaceStyle == .dark ? dark : light)
        }))
    }

    // MARK: Resolved tokens

    var accent: Color { adaptive(\.accent) }
    /// The chrome background, read by the address bar and the toolbar.
    var chromeBackground: Color { adaptive(\.chrome) }
    var surface: Color { adaptive(\.surface) }
    var card: Color { adaptive(\.card) }
    var cardStroke: Color { adaptive(\.cardStroke) }
    var separator: Color { adaptive(\.separator) }
    var primaryText: Color { adaptive(\.primaryText) }
    var secondaryText: Color { adaptive(\.secondaryText) }
    var controlFill: Color { adaptive(\.controlFill) }
    var rowHighlight: Color { adaptive(\.rowHighlight) }
    var matchHighlight: Color { adaptive(\.matchHighlight) }
    var onAccent: Color { adaptive(\.onAccent) }

    // MARK: Catalogue

    /// Stable catalogue identifiers with appearance and visual-character tokens.
    static let all: [BrowserPalette] = ([
        BrowserPalette(
            id: "default",
            displayName: String(localized: "默认", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            light: BrowserColorTokens(
                accent: Color(red: 0.14, green: 0.45, blue: 0.94),
                chrome: Color(red: 0.949, green: 0.949, blue: 0.969),
                surface: Color(red: 1.0, green: 1.0, blue: 1.0),
                card: Color(red: 1.0, green: 1.0, blue: 1.0),
                cardStroke: Color(red: 0.0, green: 0.0, blue: 0.0).opacity(0.08),
                separator: Color(red: 0.0, green: 0.0, blue: 0.0).opacity(0.10),
                primaryText: Color(red: 0.11, green: 0.11, blue: 0.12),
                secondaryText: Color(red: 0.42, green: 0.42, blue: 0.44),
                controlFill: Color(red: 0.937, green: 0.937, blue: 0.957),
                rowHighlight: Color(red: 0.14, green: 0.45, blue: 0.94).opacity(0.14),
                matchHighlight: Color(red: 0.14, green: 0.45, blue: 0.94).opacity(0.16),
                onAccent: Color(red: 1.0, green: 1.0, blue: 1.0)
            ),
            dark: BrowserColorTokens(
                accent: Color(red: 0.36, green: 0.63, blue: 1.0),
                chrome: Color(red: 0.11, green: 0.11, blue: 0.12),
                surface: Color(red: 0.0, green: 0.0, blue: 0.0),
                card: Color(red: 0.13, green: 0.13, blue: 0.15),
                cardStroke: Color(red: 1.0, green: 1.0, blue: 1.0).opacity(0.12),
                separator: Color(red: 1.0, green: 1.0, blue: 1.0).opacity(0.12),
                primaryText: Color(red: 1.0, green: 1.0, blue: 1.0),
                secondaryText: Color(red: 0.63, green: 0.63, blue: 0.65),
                controlFill: Color(red: 0.17, green: 0.17, blue: 0.19),
                rowHighlight: Color(red: 0.36, green: 0.63, blue: 1.0).opacity(0.24),
                matchHighlight: Color(red: 0.36, green: 0.63, blue: 1.0).opacity(0.28),
                onAccent: Color(red: 1.0, green: 1.0, blue: 1.0)
            )
        ),
        BrowserPalette(
            id: "morandi",
            displayName: String(localized: "莫兰迪", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            light: BrowserColorTokens(
                accent: Color(red: 0.44, green: 0.38, blue: 0.35),
                chrome: Color(red: 0.941, green: 0.929, blue: 0.910),
                surface: Color(red: 0.969, green: 0.961, blue: 0.949),
                card: Color(red: 1.0, green: 0.996, blue: 0.988),
                cardStroke: Color(red: 0.35, green: 0.30, blue: 0.26).opacity(0.16),
                separator: Color(red: 0.35, green: 0.30, blue: 0.26).opacity(0.14),
                primaryText: Color(red: 0.16, green: 0.15, blue: 0.14),
                secondaryText: Color(red: 0.43, green: 0.40, blue: 0.38),
                controlFill: Color(red: 0.914, green: 0.898, blue: 0.878),
                rowHighlight: Color(red: 0.44, green: 0.38, blue: 0.35).opacity(0.18),
                matchHighlight: Color(red: 0.44, green: 0.38, blue: 0.35).opacity(0.18),
                onAccent: Color(red: 1.0, green: 1.0, blue: 1.0)
            ),
            dark: BrowserColorTokens(
                accent: Color(red: 0.80, green: 0.74, blue: 0.69),
                chrome: Color(red: 0.13, green: 0.12, blue: 0.12),
                surface: Color(red: 0.09, green: 0.086, blue: 0.082),
                card: Color(red: 0.16, green: 0.15, blue: 0.14),
                cardStroke: Color(red: 1.0, green: 0.97, blue: 0.93).opacity(0.14),
                separator: Color(red: 1.0, green: 0.97, blue: 0.93).opacity(0.14),
                primaryText: Color(red: 0.949, green: 0.937, blue: 0.921),
                secondaryText: Color(red: 0.66, green: 0.635, blue: 0.61),
                controlFill: Color(red: 0.19, green: 0.18, blue: 0.17),
                rowHighlight: Color(red: 0.80, green: 0.74, blue: 0.69).opacity(0.22),
                matchHighlight: Color(red: 0.80, green: 0.74, blue: 0.69).opacity(0.24),
                onAccent: Color(red: 0.13, green: 0.12, blue: 0.12)
            )
        ),
        BrowserPalette(
            id: "ocean",
            displayName: String(localized: "深海", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            light: BrowserColorTokens(
                accent: Color(red: 0.06, green: 0.38, blue: 0.51),
                chrome: Color(red: 0.906, green: 0.941, blue: 0.949),
                surface: Color(red: 0.961, green: 0.980, blue: 0.984),
                card: Color(red: 1.0, green: 1.0, blue: 1.0),
                cardStroke: Color(red: 0.05, green: 0.25, blue: 0.33).opacity(0.16),
                separator: Color(red: 0.05, green: 0.25, blue: 0.33).opacity(0.14),
                primaryText: Color(red: 0.06, green: 0.15, blue: 0.17),
                secondaryText: Color(red: 0.32, green: 0.42, blue: 0.45),
                controlFill: Color(red: 0.878, green: 0.925, blue: 0.937),
                rowHighlight: Color(red: 0.06, green: 0.38, blue: 0.51).opacity(0.16),
                matchHighlight: Color(red: 0.06, green: 0.38, blue: 0.51).opacity(0.16),
                onAccent: Color(red: 1.0, green: 1.0, blue: 1.0)
            ),
            dark: BrowserColorTokens(
                accent: Color(red: 0.42, green: 0.78, blue: 0.88),
                chrome: Color(red: 0.078, green: 0.149, blue: 0.169),
                surface: Color(red: 0.047, green: 0.102, blue: 0.118),
                card: Color(red: 0.09, green: 0.188, blue: 0.204),
                cardStroke: Color(red: 0.60, green: 0.88, blue: 0.94).opacity(0.16),
                separator: Color(red: 0.60, green: 0.88, blue: 0.94).opacity(0.14),
                primaryText: Color(red: 0.910, green: 0.953, blue: 0.961),
                secondaryText: Color(red: 0.60, green: 0.70, blue: 0.73),
                controlFill: Color(red: 0.118, green: 0.220, blue: 0.243),
                rowHighlight: Color(red: 0.42, green: 0.78, blue: 0.88).opacity(0.22),
                matchHighlight: Color(red: 0.42, green: 0.78, blue: 0.88).opacity(0.24),
                onAccent: Color(red: 0.047, green: 0.102, blue: 0.118)
            )
        ),
        BrowserPalette(
            id: "crimson",
            displayName: String(localized: "朱砂", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
            light: BrowserColorTokens(
                accent: Color(red: 0.72, green: 0.24, blue: 0.20),
                chrome: Color(red: 0.961, green: 0.933, blue: 0.925),
                surface: Color(red: 0.988, green: 0.972, blue: 0.969),
                card: Color(red: 1.0, green: 1.0, blue: 1.0),
                cardStroke: Color(red: 0.45, green: 0.15, blue: 0.13).opacity(0.16),
                separator: Color(red: 0.45, green: 0.15, blue: 0.13).opacity(0.14),
                primaryText: Color(red: 0.17, green: 0.10, blue: 0.09),
                secondaryText: Color(red: 0.44, green: 0.35, blue: 0.34),
                controlFill: Color(red: 0.937, green: 0.906, blue: 0.898),
                rowHighlight: Color(red: 0.72, green: 0.24, blue: 0.20).opacity(0.14),
                matchHighlight: Color(red: 0.72, green: 0.24, blue: 0.20).opacity(0.15),
                onAccent: Color(red: 1.0, green: 1.0, blue: 1.0)
            ),
            dark: BrowserColorTokens(
                accent: Color(red: 0.95, green: 0.49, blue: 0.44),
                chrome: Color(red: 0.165, green: 0.106, blue: 0.098),
                surface: Color(red: 0.102, green: 0.063, blue: 0.059),
                card: Color(red: 0.200, green: 0.129, blue: 0.122),
                cardStroke: Color(red: 0.98, green: 0.72, blue: 0.69).opacity(0.16),
                separator: Color(red: 0.98, green: 0.72, blue: 0.69).opacity(0.14),
                primaryText: Color(red: 0.969, green: 0.929, blue: 0.922),
                secondaryText: Color(red: 0.72, green: 0.62, blue: 0.60),
                controlFill: Color(red: 0.235, green: 0.153, blue: 0.145),
                rowHighlight: Color(red: 0.95, green: 0.49, blue: 0.44).opacity(0.22),
                matchHighlight: Color(red: 0.95, green: 0.49, blue: 0.44).opacity(0.24),
                onAccent: Color(red: 0.102, green: 0.063, blue: 0.059)
            )
        )
    ] + designerPalettes).map { palette in
        var themed = palette
        themed.visualStyle = .forPalette(palette.id)
        return themed
    }

    private static let designerPalettes: [BrowserPalette] = [
        designed("iris", "鸢尾紫", accent: 0x683BB6, bright: 0xC5A6FF, light: 0xFCFAFF, dark: 0x171222),
        designed("jade", "翡翠绿", accent: 0x087363, bright: 0x68DEBC, light: 0xF7FFFC, dark: 0x0D201C),
        designed("amber", "琥珀金", accent: 0x965013, bright: 0xF6C66B, light: 0xFFFCF5, dark: 0x241C10),
        designed("rose", "玫瑰粉", accent: 0xA32E62, bright: 0xFFA3C9, light: 0xFFFAFC, dark: 0x25131D),
        designed("cobalt", "钴蓝", accent: 0x224FC5, bright: 0x96BAFF, light: 0xF8FBFF, dark: 0x101A30),
        designed("slate", "石墨灰", accent: 0x46596B, bright: 0xB5CEDF, light: 0xFAFCFD, dark: 0x141B22)
    ]

    private static func designed(_ id: String, _ name: String, accent: UInt32, bright: UInt32,
                                 light: UInt32, dark: UInt32) -> BrowserPalette {
        func tokens(_ isDark: Bool) -> BrowserColorTokens {
            let a = Color(velaHex: isDark ? bright : accent)
            let surface = Color(velaHex: isDark ? dark : light)
            let ink = Color(velaHex: isDark ? 0xF4F6FA : 0x18212D)
            return BrowserColorTokens(accent: a, chrome: surface, surface: surface,
                card: Color(velaHex: isDark ? 0x26313D : 0xFFFFFF),
                cardStroke: ink.opacity(isDark ? 0.20 : 0.13), separator: ink.opacity(0.15),
                primaryText: ink, secondaryText: Color(velaHex: isDark ? 0xB9C4D0 : 0x4F5D6B),
                controlFill: ink.opacity(isDark ? 0.10 : 0.06), rowHighlight: a.opacity(0.16),
                matchHighlight: a.opacity(0.20), onAccent: Color(velaHex: isDark ? 0x111A23 : 0xFFFFFF))
        }
        return BrowserPalette(id: id, displayName: name, light: tokens(false), dark: tokens(true))
    }

    static let `default` = all[0]
}

// MARK: - Metrics

/// Layout metrics shared by the chrome.
enum BrowserMetrics {
    /// The widest a centred dialog grows.
    static let dialogMaxWidth: CGFloat = 420
    // Omnibox. These are the suggestion card's own metrics.
    static let omniboxRowHeight: CGFloat = 54
    static let omniboxHeaderHeight: CGFloat = 34
    /// The tallest the suggestion card may grow before it scrolls internally,
    /// expressed as a fraction of the space between the chrome and the keyboard
    /// so a short list on a tall screen does not open a card with a lake of
    /// empty material in it.
    static let omniboxCardHeightFraction: CGFloat = 0.62
    /// A hard ceiling for the same card, so an iPad in landscape does not get a
    /// suggestion list taller than the page it is covering.
    static let omniboxCardMaxHeight: CGFloat = 620

    /// The loading line drawn on the address bar's bottom edge.
    static let progressLineHeight: CGFloat = 2
}

/// Corner radii. Named by role rather than by number so a change lands in one
/// place: "the card radius" is a decision, "16" is not.
enum BrowserRadius {
    static let chip: CGFloat = 10
    static let field: CGFloat = 14
    static let card: CGFloat = 16
    static let sheet: CGFloat = 20
    /// The address field. A full capsule — half of the 52 pt bar — so the
    /// field and the cluster pills around it read as one continuous rounded
    /// surface rather than a pill with flattened shoulders. The search page's
    /// taller field carries its own matching radius.
    static let omnibox: CGFloat = 26
    /// The floating bar the toolbar sits in, and every other panel that has to
    /// read as detached from the screen edge rather than as a strip of it.
    static let floating: CGFloat = 26
}

/// The spacing scale, on a 4-point grid.
enum BrowserSpacing {
    static let hairline: CGFloat = 2
    static let tight: CGFloat = 6
    static let inline: CGFloat = 8
    static let compact: CGFloat = 10
    static let row: CGFloat = 12
    static let regular: CGFloat = 16
    static let group: CGFloat = 20
    static let loose: CGFloat = 24
    static let page: CGFloat = 32
}

/// Roles use system text styles so the hierarchy scales with Dynamic Type.
enum BrowserTypography {
    static let largeTitle = Font.largeTitle.weight(.bold)
    static let title = Font.title.weight(.semibold)
    static let headline = Font.headline
    static let body = Font.body
    static let callout = Font.callout
    static let subheadline = Font.subheadline
    static let footnote = Font.footnote
    static let caption = Font.caption
    static let readingLineSpacing = BrowserSpacing.hairline
}

/// Touch bounds and symbol ink are independent. A small glyph can still be a
/// full-size control, and typography can grow without changing its meaning.
enum BrowserControlSize {
    static let touchTarget: CGFloat = 44
    static let listRow: CGFloat = 50
    static let iconTile: CGFloat = 32
    static let toolbarSymbol: CGFloat = 19
    static let inlineSymbol: CGFloat = 17
    static let tileSymbol: CGFloat = 15
    static let emptyBadge: CGFloat = 68
    static let emptySymbol: CGFloat = 30
    static let selectedStroke: CGFloat = 2
    static let stroke: CGFloat = 1
    static let hairline: CGFloat = 0.5
    static let chromeSlot: CGFloat = 34
    static let tabBadge: CGFloat = 21
    static let tabBadgeStroke: CGFloat = 1.6
    static let tabBadgeRadius: CGFloat = 6.5
}

/// Subtle emphasis uses the same values on every shared component.
enum BrowserFeedbackStyle {
    static let badgeStart = 0.20
    static let badgeEnd = 0.04
    static let badgeStroke = 0.18
    static let placeholderRest = 0.55
    static let placeholderPulse = 0.90
    static let toastDuration: Duration = .seconds(2)
    static let pressedScale: CGFloat = 0.94
    static let pressedOpacity = 0.85
    static let disabledInk = 0.35
    static let privateBadge = Color(velaHex: 0xA78BFA)
    static let draggedScale: CGFloat = 1.06
    static let menuTileOpacity = 0.025
}

/// The UIKit refresh indicator uses the same rounded, tokenized affordance
/// as the SwiftUI chrome while staying outside the scroll view's inset.
enum BrowserPullIndicatorStyle {
    static let diameter: CGFloat = 38
    static let armedScale: CGFloat = 1.10
    static let releasedScale: CGFloat = 0.80
    static let rotationTurns: CGFloat = 0.80
    static let finishTurns: CGFloat = 0.995
}

/// Address chrome uses restrained ink for secondary URL parts and separate
/// semantic ink for a cleartext connection.
enum BrowserAddressStyle {
    static let innerHeightInset = BrowserSpacing.inline
    static let securityBadge: CGFloat = 24
    static let securitySymbol: CGFloat = 10
    static let badgeOpacity = 0.14
    static let progressStartOpacity = 0.35
    static let progressMinimumWidth: CGFloat = 24
    static let progressWidthRatio = 0.28
    static let progressOffscreenRatio = 0.30
    static let httpWarning = Color(uiColor: .systemOrange)
}

/// An icon's opaque board keeps logos and fallback letters readable on photos.
enum BrowserSiteIconStyle {
    static let lightBoard = Color(white: 0.94)
    static let darkBoard = Color(white: 0.17)
    static let cornerRatio: CGFloat = 0.22
    static let artworkInset: CGFloat = 0.14
    static let initialRatio: CGFloat = 0.42
    static let edgeOpacity = 0.08

    static func initialColor(hue: Double, dark: Bool) -> Color {
        Color(hue: hue, saturation: dark ? 0.32 : 0.52, brightness: dark ? 0.94 : 0.31)
    }

    static func placeholderColor(hue: Double, dark: Bool, emphasized: Bool) -> Color {
        Color(hue: hue, saturation: dark ? 0.32 : 0.13,
              brightness: dark ? (emphasized ? 0.28 : 0.19) : (emphasized ? 0.96 : 0.90))
    }
}

/// Reading controls preview the same four surface choices as the article.
enum BrowserReaderStyle {
    static let bookWidth: CGFloat = 46
    static let bookHeight: CGFloat = 62

    static func coverColors(hue: Double) -> [Color] {
        [
            Color(hue: hue, saturation: 0.57, brightness: 0.52),
            Color(hue: (hue + 0.10).truncatingRemainder(dividingBy: 1),
                  saturation: 0.62, brightness: 0.38)
        ]
    }

    static func background(for theme: ReaderStyle.Theme) -> Color {
        switch theme {
        case .auto: return Color(uiColor: .systemBackground)
        case .light: return .white
        case .sepia: return Color(red: 0.965, green: 0.937, blue: 0.878)
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.118)
        }
    }
}

/// The insets the floating chrome uses.
///
/// Deliberately not part of the spacing scale: these are the gap between the
/// chrome and the screen edge, and they answer to the hardware's corner radius
/// rather than to the spacing rhythm inside the panels.
enum BrowserChrome {
    /// How far the chrome sits from the side edges.
    ///
    /// Six points, not twelve: the bottom bar is the search surface, and the
    /// wider it reads the more of the address the field shows. Safari's own
    /// iPad bar holds roughly this margin.
    static let sideInset: CGFloat = 6
    /// How far the command bar sits below the safe area.
    static let topInset: CGFloat = 4
    /// The gap between the command bar and the page below it.
    ///
    /// Two points: the bar is the thumb's business and the home indicator
    /// already owns the space beneath it, so a wide strip under the bar only
    /// raised the field away from the hand.
    static let barGap: CGFloat = 2
    /// The command bar's own height.
    ///
    /// Fifty-two rather than forty-six: the field inside the glass read too
    /// thin against the capsule around it, and a search bar is a primary tap
    /// target. The omnibox radius still reads as a capsule at this height.
    static let barHeight: CGFloat = 52
    /// The chrome's total height measured below the status bar, from the top of
    /// the safe area to where the page begins. This is the number the web
    /// view's top content inset is set to, and the number every surface that
    /// sits under the chrome is padded by.
    static let topChromeHeight: CGFloat = topInset + barHeight + barGap
}

/// Elevation. On iOS this is a shadow plus a hairline stroke; the stroke is
/// what keeps a card visible in dark mode, where a black shadow does nothing.
struct BrowserElevation {
    var radius: CGFloat
    var y: CGFloat
    var opacity: Double

    static let card = BrowserElevation(radius: 18, y: 8, opacity: 0.10)
    static let floating = BrowserElevation(radius: 24, y: 12, opacity: 0.16)

    func shadowColor(for scheme: ColorScheme) -> Color {
        // Dark surfaces use their edge stroke to separate from the backdrop.
        .black.opacity(scheme == .dark ? opacity * 0.55 : opacity)
    }
}

// MARK: - Environment

/// Environment value carrying the active palette, so a view deep in the tree
/// does not have to thread it through every initialiser.
private struct BrowserPaletteKey: EnvironmentKey {
    static let defaultValue = BrowserPalette.default
}

extension EnvironmentValues {
    var browserPalette: BrowserPalette {
        get { self[BrowserPaletteKey.self] }
        set { self[BrowserPaletteKey.self] = newValue }
    }
}

// Calibrated Apple-inspired icon badge tones grouped harmoniously by section
// while maintaining WCAG contrast against white glyphs (top >= 3.0, bottom >= 4.5).
extension SettingsDestination {
    var iconTopHex: UInt32 {
        switch self {
        case .login: return 0x2D74E8
        // 常规与外观
        case .general: return 0x6E737D
        case .appearance: return 0x5B58D6
        case .toolbar: return 0x1B7FB8
        case .menuPanel: return 0x256FE0
        // 浏览与内容
        case .searchEngine: return 0x2B6CE6
        case .userAgent: return 0xC96A0A
        case .contentBlocker: return 0x1F8A4C
        case .elementHide: return 0xD93832
        case .userScripts: return 0x1B8599
        // 隐私与安全
        case .privateBrowsing: return 0x6E56CF
        case .safeBrowsing: return 0x1D8C5A
        case .sitePermissions: return 0x2468D4
        case .externalNavigation: return 0xCC6212
        case .webrtc: return 0x17828C
        // 网络
        case .secureDns: return 0x1678C9
        case .proxy: return 0x524FD1
        // 密码与数据
        case .passwords: return 0x676D78
        case .downloads: return 0x1E76DB
        case .dataTransfer: return 0x228748
        case .clearData: return 0xDC342C
        // 关于
        case .about: return 0x5E6470
        }
    }

    var iconBottomHex: UInt32 {
        switch self {
        case .login: return 0x1D56C4
        // 常规与外观
        case .general: return 0x52565E
        case .appearance: return 0x4542B5
        case .toolbar: return 0x116294
        case .menuPanel: return 0x1853B8
        // 浏览与内容
        case .searchEngine: return 0x1B51BD
        case .userAgent: return 0xA65205
        case .contentBlocker: return 0x166B3A
        case .elementHide: return 0xB52520
        case .userScripts: return 0x126678
        // 隐私与安全
        case .privateBrowsing: return 0x553FB0
        case .safeBrowsing: return 0x146E45
        case .sitePermissions: return 0x184EB0
        case .externalNavigation: return 0xA64B08
        case .webrtc: return 0x0F646E
        // 网络
        case .secureDns: return 0x0E5BA1
        case .proxy: return 0x3D3AB0
        // 密码与数据
        case .passwords: return 0x4D525C
        case .downloads: return 0x1359B3
        case .dataTransfer: return 0x176936
        case .clearData: return 0xB8211B
        // 关于
        case .about: return 0x454A54
        }
    }
}
