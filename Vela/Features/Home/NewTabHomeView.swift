//
//  NewTabHomeView.swift
//  Vela
//
//  The native new-tab surface: the user's own favourites, and nothing else.
//
//  The home is deliberately quiet. No section titles, counts, folds or
//  recently-closed list: once a tile has been added, the shelf is the page.
//  The empty home is the only place with words, and it is where the first
//  tile is added; afterwards a long press on the page is the door in.
//
//  The surface is native rather than a web document because there is no
//  custom-homepage runtime to load one into.
//
//  Favourites are their own store, not a view of the bookmarks. The old grid
//  held bookmark ids, so a bookmark rename or deletion reached the home and a
//  home edit reached the bookmarks; the two lists were one list seen twice.
//  A tile is a copy now — its own name, address and name-visibility — and both
//  directions are independent. A bookmark can still be saved *to* the home in
//  the add sheet, but from that moment the tile belongs to the home.
//

import SwiftUI
import UIKit

struct NewTabHomeView: View {
    var settings: SettingsService
    var favoritesService: HomeFavoritesService
    var tabManager: TabManager
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether this surface is the private mode's home — the ordinary home
    /// and the private one are the same view. The private one has no tiles
    /// and no way to add one, and its empty state names the mode.
    var isPrivate: Bool = false

    var onNavigate: (URL) -> Void
    /// A vertical drag on the surface, handed the distance the finger moved:
    /// negative is upward (the page pushed down, the bar away), positive is
    /// downward. The home has no document scroll to read — a short home never
    /// scrolls, and its bounce reports offsets that return to zero — so its
    /// drags are what the command bar listens to.
    var onChromeSwipe: ((CGFloat) -> Void)? = nil
    /// The tile being edited, and whether the sheet is creating a new one.
    @State private var editingFavorite: HomeFavorite?
    @State private var showingNewFavorite = false

    /// The coordinate space the shelf reports its slots in, and the one a
    /// carried tile is drawn in.
    private static let favoriteDragSpace = "vela.home.favorites"
    /// The tile under the finger, once a long press has lifted it.
    @State private var draggingFavoriteID: String?
    @GestureState private var heldFavoriteID: String?
    @State private var favoriteDragTranslation: CGSize = .zero
    @State private var favoriteDragStartCenter: CGPoint = .zero
    @State private var favoriteDragStartSize: CGSize = .zero
    /// The shelf's frame and the height each cell asked for, both in
    /// `favoriteDragSpace`. Slot geometry is derived from these rather than
    /// from the tiles' own frames, which are mid-flight during a reorder.
    @State private var favoriteGridFrame: CGRect = .zero
    @State private var favoriteCellHeights: [Int: CGFloat] = [:]
    /// A drag ends by lifting the finger: that release is not a tap, and its
    /// vertical travel is not a chrome swipe either.
    @State private var suppressFavoriteTap = false
    @State private var suppressChromeSwipe = false
    /// The tile whose edit menu appeared during a stationary hold.
    @State private var menuFavoriteID: String?
    /// Per-favorite token bumped when the user manually refreshes its cached icon.
    @State private var iconRefreshTokens: [String: Int] = [:]
    /// The page's own height, so the blank-page add door can fill it.
    @State private var homeViewportHeight: CGFloat = 0
    /// The custom background, reloaded whenever the settings document's stamp
    /// moves — which happens the moment a picture is saved or cleared behind
    /// the settings sheet, so the change is live without leaving the screen.
    @State private var backgroundImage: UIImage?
    /// Whether the custom picture is bright enough to need dark text.
    @State private var backgroundIsLight = true

    var body: some View {
        ScrollView {
            ZStack(alignment: .topLeading) {
                // The blank page's long press is a sibling of the shelf, never
                // an ancestor of it. A context menu attached to the whole
                // surface competes with the long press that lifts a tile —
                // the tile stays down and the shelf cannot be rearranged —
                // so the add door fills the viewport behind the tiles, where
                // it only answers presses that no tile took.
                homeAddSurface

                VStack(alignment: .leading, spacing: BrowserSpacing.loose) {
                    // Icons, and nothing else, once there is a tile. The one
                    // place the home carries words is the empty state.
                    if favorites.isEmpty {
                        emptyHome
                    } else {
                        favoritesShelf
                    }
                }
                .padding(.horizontal, BrowserSpacing.regular)
                .padding(.top, BrowserSpacing.regular)
                // The extra run of bottom padding is what lets the last block
                // sit clear of the home indicator even though the surface
                // itself runs edge to edge below the safe area.
                .padding(.bottom, BrowserSpacing.loose + 12)
            }
        }
        // The surface reaches the bottom edge of the screen: a strip of dead
        // background above the home indicator reads as something sitting on
        // top of the page, which is exactly what the user called occlusion.
        .ignoresSafeArea(edges: .bottom)
        .coordinateSpace(.named(Self.favoriteDragSpace))
        // The carried tile is a sibling of the scroll view rather than a child
        // of it, so the shelf's own clip cannot cut it off at the edge. The
        // edit menu is drawn in the same layer, above it.
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                favoriteMenuLayer
                    .allowsHitTesting(heldFavoriteID == nil)
                floatingFavoriteLayer
            }
        }
        // The carried tile owns the finger; a scroll underneath it would move
        // every slot the tile is being aimed at.
        .scrollDisabled(draggingFavoriteID != nil)
        .background { homeBackground }
        // The blank-page add door is as tall as the page it sits behind, and
        // the scroll content is only as tall as the tiles it holds, so the
        // page's own height is measured rather than guessed.
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: HomeViewportHeightKey.self,
                    value: proxy.size.height
                )
            }
        }
        .onPreferenceChange(HomeViewportHeightKey.self) { height in
            homeViewportHeight = height
        }
        .onChange(of: heldFavoriteID) { previous, current in
            if let current, draggingFavoriteID == nil {
                showFavoriteMenu(id: current)
            } else if current == nil, let previous {
                if draggingFavoriteID == previous {
                    endFavoriteDrag()
                } else {
                    DispatchQueue.main.async { suppressFavoriteTap = false }
                }
            }
        }
        // A tile that disappears — removed, or reordered away — must not leave
        // its menu floating over the shelf.
        .onChange(of: favorites.count) { _, _ in
            closeFavoriteMenu()
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: settings.preferences.backgroundImageStamp) {
            reloadBackgroundImage()
        }
        .sheet(item: $editingFavorite) { favorite in
            HomeFavoriteEditSheet(settings: settings, favorite: favorite) { title, url, showsTitle in
                favoritesService.update(
                    id: favorite.id,
                    title: title,
                    url: url,
                    showsTitle: showsTitle
                )
            }
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
        .sheet(isPresented: $showingNewFavorite) {
            HomeFavoriteEditSheet(settings: settings, favorite: nil) { title, url, showsTitle in
                favoritesService.add(url: url, title: title, showsTitle: showsTitle)
            }
            .browserAmbientSheet()
            .presentationSizing(.page)
        }
    }

    // MARK: - Start page

    /// The empty shelf gives the first shortcut one prominent touch target.
    private var emptyHome: some View {
        VStack(spacing: BrowserSpacing.row) {
            AccentGlyphBadge(
                systemImage: isPrivate ? "eyeglasses" : "safari"
            )
            Text(isPrivate ? String(localized: "无痕浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "开始浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                .font(BrowserTypography.title)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(homePrimaryText)
            Text(isPrivate ? String(localized: "不留下访问记录", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "输入网址开始浏览", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
                .font(BrowserTypography.subheadline)
                .foregroundStyle(homeSecondaryText)
                .multilineTextAlignment(.center)

            Button {
                showingNewFavorite = true
            } label: {
                Label("添加图标", systemImage: "plus")
                    .font(BrowserTypography.callout.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, BrowserSpacing.regular)
                    .frame(minHeight: BrowserControlSize.touchTarget)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(JellyPressButtonStyle())
            .hoverEffect(.highlight)
        }
        .shadow(color: homeTextShadow, radius: 8, y: 1)
        .frame(maxWidth: .infinity)
        .onTapGesture { onChromeSwipe?(60) }
        .simultaneousGesture(chromeSwipeGesture)
        .padding(.vertical, BrowserSpacing.page)
    }

    // MARK: - Add door

    /// The blank page's long press: the only 添加图标 door once the shelf has
    /// tiles. It sits behind the shelf rather than around it, so pressing a
    /// tile reaches the tile's own long press and pressing the space beside
    /// the tiles reaches this one.
    private var homeAddSurface: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: homeViewportHeight)
            .contentShape(Rectangle())
            .onTapGesture { onChromeSwipe?(60) }
            .simultaneousGesture(chromeSwipeGesture)
            .contextMenu {
                Button("添加图标", systemImage: "plus") {
                    showingNewFavorite = true
                }
            }
    }

    // MARK: - Command bar

    /// The bar hides on a drag the way it hides on a page's scroll: up moves
    /// the page out of the way, down brings it back. The flick's predicted
    /// distance joins in so a short throw still carries.
    ///
    /// It hangs off the blank page rather than the scroll view. A drag
    /// attached to the scroll view is an ancestor of every tile, and an
    /// ancestor drag competes with the one that carries a tile; the blank
    /// page has no tile on it to carry.
    private var chromeSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                // Carrying a tile up or down the shelf is a reorder, not a
                // request to push the command bar away.
                guard !suppressChromeSwipe else { return }
                let vertical = value.translation.height
                guard abs(vertical) > abs(value.translation.width) else { return }
                let predicted = value.predictedEndTranslation.height
                onChromeSwipe?(abs(predicted) > abs(vertical) ? predicted : vertical)
            }
    }

    // MARK: - Background

    /// The home has no backdrop of its own.
    ///
    /// The shell draws the custom picture full-bleed, behind the top bar as
    /// well as the home, and the ambient field when there is no picture. A
    /// second copy here would be scaled to a different rectangle and leave a
    /// seam under the chrome, so the home stays clear.
    private var homeBackground: some View {
        Color.clear
            .ignoresSafeArea()
    }

    /// Text that sits directly on the picture gets its ink from the picture.
    ///
    /// The palette's ink is a reliable contrast against the palette surface,
    /// but not against a photograph: dark-mode white text over a bright sky
    /// disappears. The mean luminance picks black or white, and a soft shadow
    /// in the opposite tone keeps the edge readable across clouds.
    private var homePrimaryText: Color {
        guard backgroundImage != nil else { return palette.primaryText }
        return backgroundIsLight ? Color(white: 0.08) : .white
    }

    private var homeSecondaryText: Color {
        guard backgroundImage != nil else { return palette.secondaryText }
        return backgroundIsLight ? Color(white: 0.26) : .white.opacity(0.86)
    }

    private var homeTextShadow: Color {
        guard backgroundImage != nil else { return .clear }
        return backgroundIsLight ? .white.opacity(0.45) : .black.opacity(0.45)
    }

    private func reloadBackgroundImage() {
        guard let stamp = settings.preferences.backgroundImageStamp,
              let image = BackgroundImageStore.load(stamp: stamp) else {
            backgroundImage = nil
            backgroundIsLight = true
            return
        }
        backgroundImage = image
        backgroundIsLight = ChromeBackdrop.topStripIsLight(image) ?? true
    }

    // MARK: - Favourites

    /// The home's own shelf. Reading the service directly is what makes a
    /// rename, a name-visibility flip or a removal repaint the grid without a
    /// reload call at the call site.
    private var favorites: [HomeFavorite] {
        favoritesService.favorites
    }

    /// Whether one tile draws its name. A tile that has never been edited
    /// follows the 外观 ▸ 主页图标 default; once it has an opinion of its own,
    /// that wins.
    private func showsTitle(for favorite: HomeFavorite) -> Bool {
        favorite.showsTitle ?? (settings.preferences.homeTileShowsTitle ?? false)
    }

    /// The width the grid gives one tile.
    private var tileCellWidth: CGFloat {
        HomeTileStyle.cellWidth(iconSize: tileIconSize)
    }

    /// The shelf is the home: no title, count or fold sits above it, so the
    /// tiles are what the page shows.
    private var favoritesShelf: some View {
        // Laid out in eager rows rather than a lazy grid. A lazy grid that
        // survives a rotation keeps the cell geometry it laid out for the
        // old width — the stranded-rows failure the tab overview fixes by
        // re-keying — and the odd misplaced tile after a turn is exactly
        // that. A favourites collection is short, so laziness buys nothing
        // here and determinism is worth more. Each cell is the same fixed
        // width and the row starts at the page's leading edge, so the
        // spacing between icons is the number the setting names and a
        // short last row still lines up with the rows above it.
        //
        // The same fixed-width cells the lazy grid drew, but placed by the
        // layout itself so a reorder is one animated frame change per tile
        // and the rows shift together.
        HomeFavoriteGridLayout(
            cellWidth: tileCellWidth,
            spacing: tileSpacing
        ) {
            ForEach(Array(favorites.enumerated()), id: \.element.id) { index, favorite in
                favoriteCell(favorite, index: index)
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: HomeFavoriteGridFrameKey.self,
                    value: proxy.frame(in: CoordinateSpace.named(Self.favoriteDragSpace))
                )
            }
        }
        .onPreferenceChange(HomeFavoriteCellHeightKey.self) { heights in
            favoriteCellHeights = heights
        }
        .onPreferenceChange(HomeFavoriteGridFrameKey.self) { frame in
            favoriteGridFrame = frame
        }
        // Tiles appearing and disappearing animate; a reorder is already
        // inside its own spring and is not keyed on the count.
        .animation(BrowserMotion.layout(reduceMotion), value: favorites.count)
    }

    /// The tile customisation from 外观 ▸ 主页图标, resolved to concrete values.
    private var tileIconSize: CGFloat {
        CGFloat(settings.preferences.homeTileIconSize ?? 40)
    }

    private var tileSpacing: CGFloat {
        CGFloat(settings.preferences.homeTileSpacing ?? 12)
    }

    private var tileCornerRadius: CGFloat? {
        HomeTileStyle.cornerRadius(
            shape: settings.preferences.homeTileShape,
            iconSize: tileIconSize
        )
    }

    /// A favourite tile. The icon is the tile; the name below it is a choice
    /// the long-press editor owns. Size, shape and spacing answer to 主页设置;
    /// the tile itself is the shared `HomeFavoriteTile`, so the settings
    /// preview draws the same thing.
    private func favoriteCell(_ favorite: HomeFavorite, index: Int) -> some View {
        let titleVisible = showsTitle(for: favorite)
        return Button {
            // A long press already carried this tile; the release that ended
            // it is not a tap.
            if suppressFavoriteTap {
                suppressFavoriteTap = false
                return
            }
            guard draggingFavoriteID == nil, heldFavoriteID == nil, menuFavoriteID == nil else { return }
            guard let url = BrowserUrlResolver.storedUrl(favorite.url) else { return }
            onNavigate(url)
        } label: {
            favoriteTileLabel(favorite, showsTitle: titleVisible)
        }
        .frame(width: tileCellWidth)
        .buttonStyle(HomeTileButtonStyle())
        // The carried copy is the only tile the finger can see; the slot keeps
        // its space as a gap the other tiles slide around.
        .opacity(draggingFavoriteID == favorite.id ? 0 : 1)
        .simultaneousGesture(favoriteDragGesture(favorite))
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: HomeFavoriteCellHeightKey.self,
                    value: [index: proxy.size.height]
                )
            }
        }
        // No context menu on the tile: a context menu's long press is exactly
        // the gesture that lifts a tile, and whichever of the two wins the
        // press, the other one is lost. The long press here is the lift; a
        // lift that ends where it began offers the same actions.
        .accessibilityLabel(favorite.displayTitle)
        .accessibilityHint("长按显示编辑菜单，继续移动可排序")
        .accessibilityAction(named: Text("编辑图标")) { editingFavorite = favorite }
    }

    /// The tile itself, without the button or the gesture: the shelf draws it
    /// in its slot, and the floating copy draws the same view at the finger.
    private func favoriteTileLabel(_ favorite: HomeFavorite, showsTitle: Bool) -> some View {
        HomeFavoriteTile(
            isPrivate: isPrivate,
            favorite: favorite,
            showsTitle: showsTitle,
            iconSize: tileIconSize,
            cornerRadius: tileCornerRadius,
            titleColor: homePrimaryText,
            titleShadow: homeTextShadow,
            titleHasBackdrop: backgroundImage != nil,
            iconRefreshToken: iconRefreshTokens[favorite.id] ?? 0
        )
        .contentShape(Rectangle())
    }

    // MARK: - Edit menu

    /// The held press's menu: a small glass panel over the tile, the way a
    /// desktop shows a context menu. Tap an action or the page to close it.
    @ViewBuilder
    private var favoriteMenuLayer: some View {
        if let anchor = favoriteMenuAnchor {
            // Everything outside the panel dismisses it, including the page.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { closeFavoriteMenu() }

            FavoriteActionMenu(
                favorite: anchor.favorite,
                showsTitle: showsTitle(for: anchor.favorite),
                onOpenInNewTab: {
                    closeFavoriteMenu()
                    guard let url = BrowserUrlResolver.storedUrl(anchor.favorite.url) else { return }
                    tabManager.openTab(
                        url: url,
                        privacyMode: isPrivate ? .private : .regular,
                        openSource: .shortcut,
                        activate: false
                    )
                },
                onEdit: {
                    closeFavoriteMenu()
                    editingFavorite = anchor.favorite
                },
                onRefreshIcon: {
                    let target = anchor.favorite
                    closeFavoriteMenu()
                    refreshFavoriteIcon(target)
                },
                onToggleTitle: {
                    let visible = showsTitle(for: anchor.favorite)
                    closeFavoriteMenu()
                    favoritesService.setShowsTitle(id: anchor.favorite.id, value: !visible)
                },
                onRemove: {
                    closeFavoriteMenu()
                    favoritesService.remove(id: anchor.favorite.id)
                }
            )
            .position(x: anchor.position.x, y: anchor.position.y)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    /// Where the panel sits: centred on the tile's column, above it when there
    /// is room and below it when there is not, kept inside the page.
    private var favoriteMenuAnchor: (favorite: HomeFavorite, position: CGPoint)? {
        guard let id = menuFavoriteID,
              let favorite = favorites.first(where: { $0.id == id }),
              let index = favorites.firstIndex(where: { $0.id == id }),
              let geometry = favoriteGridGeometry,
              let center = favoriteSlotCenter(at: index) else { return nil }

        let halfRow = geometry.rowHeights[index / geometry.columns] / 2
        let gap: CGFloat = 10
        let halfMenu = Self.menuSize.height / 2
        let above = center.y - halfRow - halfMenu - gap
        let below = center.y + halfRow + halfMenu + gap
        let top = halfMenu + 8
        let bottom = homeViewportHeight - halfMenu - 8
        let preferredY = below <= bottom ? below : above
        let y = min(max(preferredY, top), max(bottom, top))

        let halfWidth = Self.menuSize.width / 2
        let left = favoriteGridFrame.minX + halfWidth
        let right = max(favoriteGridFrame.maxX - halfWidth, left)
        let x = min(max(center.x, left), right)
        return (favorite, CGPoint(x: x, y: y))
    }

    /// The panel's size: five 44-point rows and four hairlines.
    private static let menuSize = CGSize(width: 186, height: 222)

    private func refreshFavoriteIcon(_ favorite: HomeFavorite) {
        HomeFavoriteIconStore.shared.remove(forKey: favorite.id)
        SiteIconView.clearMemoryCache()
        Task { @MainActor in
            await SiteIconDiscovery.shared.clear(forHost: favorite.displayHost)
            await SiteIconLoader.shared.clearFailures(forHost: favorite.displayHost)
            iconRefreshTokens[favorite.id, default: 0] += 1
        }
    }

    private func closeFavoriteMenu() {
        guard menuFavoriteID != nil else { return }
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuFavoriteID = nil
        }
    }

    // MARK: - Carrying a favourite

    /// The tile the finger is carrying, drawn at the finger rather than in its
    /// slot, exactly like the menu panel's tiles.
    @ViewBuilder
    private var floatingFavoriteLayer: some View {
        if let id = draggingFavoriteID,
           let favorite = favorites.first(where: { $0.id == id }) {
            favoriteTileLabel(favorite, showsTitle: showsTitle(for: favorite))
                .frame(width: favoriteDragStartSize.width, height: favoriteDragStartSize.height)
                .scaleEffect(reduceMotion ? 1 : 1.06)
                .shadow(color: Color.black.opacity(0.3), radius: 14, y: 7)
                .opacity(0.94)
                .allowsHitTesting(false)
                .position(
                    x: favoriteDragStartCenter.x + favoriteDragTranslation.width,
                    y: favoriteDragStartCenter.y + favoriteDragTranslation.height
                )
                .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    /// The shelf's cell geometry, derived from what the grid reported.
    private struct FavoriteGridGeometry {
        var columns: Int
        var cellWidth: CGFloat
        var rowHeights: [CGFloat]
        var origin: CGPoint
    }

    private var favoriteGridGeometry: FavoriteGridGeometry? {
        guard favoriteGridFrame.width > 1, !favorites.isEmpty else { return nil }
        let columns = HomeTileStyle.columnCount(
            width: favoriteGridFrame.width,
            cellWidth: tileCellWidth,
            spacing: tileSpacing
        )
        var rowHeights: [CGFloat] = []
        var index = 0
        while index < favorites.count {
            var height: CGFloat = 0
            for cellIndex in index..<min(index + columns, favorites.count) {
                height = max(height, favoriteCellHeights[cellIndex] ?? 0)
            }
            // The first frame has not measured the cells yet; a drag that
            // cannot compute a slot must not start.
            guard height > 0 else { return nil }
            rowHeights.append(height)
            index += columns
        }
        return FavoriteGridGeometry(
            columns: columns,
            cellWidth: tileCellWidth,
            rowHeights: rowHeights,
            origin: favoriteGridFrame.origin
        )
    }

    private func favoriteSlotCenter(at index: Int) -> CGPoint? {
        guard let geometry = favoriteGridGeometry, index < favorites.count else { return nil }
        let row = index / geometry.columns
        let column = index % geometry.columns
        var y = geometry.origin.y
        for earlierRow in 0..<row {
            y += geometry.rowHeights[earlierRow] + tileSpacing
        }
        return CGPoint(
            x: geometry.origin.x + CGFloat(column) * (geometry.cellWidth + tileSpacing) + geometry.cellWidth / 2,
            y: y + geometry.rowHeights[row] / 2
        )
    }

    private func favoriteSlotIndex(at point: CGPoint, count: Int) -> Int? {
        guard let geometry = favoriteGridGeometry, count > 0, !geometry.rowHeights.isEmpty else { return nil }
        let column = min(
            max(Int((point.x - geometry.origin.x) / (geometry.cellWidth + tileSpacing)), 0),
            geometry.columns - 1
        )
        var y = geometry.origin.y
        var row = 0
        while row < geometry.rowHeights.count - 1, point.y >= y + geometry.rowHeights[row] + tileSpacing / 2 {
            y += geometry.rowHeights[row] + tileSpacing
            row += 1
        }
        return min(row * geometry.columns + column, count - 1)
    }

    private func favoriteDragGesture(_ favorite: HomeFavorite) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.favoriteDragSpace)))
            .updating($heldFavoriteID) { value, held, _ in
                // The first phase starts at touch-down. Only the second
                // phase confirms that the minimum hold elapsed.
                if case .second(true, _) = value {
                    held = favorite.id
                }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                suppressFavoriteTap = true
                guard let drag else { return }
                if draggingFavoriteID == nil {
                    guard hypot(drag.translation.width, drag.translation.height) >= 12 else { return }
                    beginFavoriteDrag(favorite)
                    if draggingFavoriteID == favorite.id {
                        closeFavoriteMenu()
                    }
                }
                moveFavorite(favorite, translation: drag.translation, at: drag.location)
            }
    }

    private func showFavoriteMenu(id: String) {
        guard favorites.contains(where: { $0.id == id }) else { return }
        suppressFavoriteTap = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuFavoriteID = id
        }
    }

    private func beginFavoriteDrag(_ favorite: HomeFavorite) {
        guard draggingFavoriteID == nil,
              let index = favorites.firstIndex(where: { $0.id == favorite.id }),
              let center = favoriteSlotCenter(at: index),
              let geometry = favoriteGridGeometry else { return }
        favoriteDragStartCenter = center
        favoriteDragStartSize = CGSize(
            width: geometry.cellWidth,
            height: geometry.rowHeights[index / geometry.columns]
        )
        suppressFavoriteTap = true
        suppressChromeSwipe = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        draggingFavoriteID = favorite.id
    }

    private func moveFavorite(_ favorite: HomeFavorite, translation: CGSize, at finger: CGPoint) {
        guard draggingFavoriteID == favorite.id else { return }
        favoriteDragTranslation = translation
        guard let source = favorites.firstIndex(where: { $0.id == favorite.id }),
              let slot = favoriteSlotIndex(at: finger, count: favorites.count),
              slot != source else { return }
        // SwiftUI's move semantics: an item moving forwards lands after the
        // slot it was dragged over, one moving backwards lands on it.
        let destination = source < slot ? slot + 1 : slot
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            favoritesService.move(fromOffsets: IndexSet(integer: source), toOffset: destination)
        }
    }

    private func endFavoriteDrag() {
        guard draggingFavoriteID != nil else { return }
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            draggingFavoriteID = nil
            favoriteDragTranslation = .zero
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            suppressFavoriteTap = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            suppressChromeSwipe = false
        }
    }
}

// MARK: - Grid layout

/// Places the favourites shelf in fixed-width cells, one row at a time.
///
/// `LazyVGrid` laid the shelf out before; it only places the cells it has
/// built, and a reorder across rows it never built cannot animate as one
/// movement. Every slot here is arithmetic, so dragging a tile moves the whole
/// shelf — including the rows below — in the same spring. Rows keep their own
/// heights because a tile may hide its name, which is why the pitch is not a
/// single constant.
private struct HomeFavoriteGridLayout: Layout {
    var cellWidth: CGFloat
    var spacing: CGFloat

    private var gap: CGFloat { max(0, spacing) }

    private struct Metrics {
        var columns: Int
        var rowHeights: [CGFloat]
    }

    private func metrics(for width: CGFloat, subviews: Subviews) -> Metrics {
        let columns = HomeTileStyle.columnCount(width: width, cellWidth: cellWidth, spacing: gap)
        var rowHeights: [CGFloat] = []
        var index = 0
        while index < subviews.count {
            let end = min(index + columns, subviews.count)
            var height: CGFloat = 0
            for cellIndex in index..<end {
                height = max(
                    height,
                    subviews[cellIndex].sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
                )
            }
            rowHeights.append(height)
            index = end
        }
        return Metrics(columns: columns, rowHeights: rowHeights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 0
        let metrics = metrics(for: width, subviews: subviews)
        guard !metrics.rowHeights.isEmpty else { return CGSize(width: width, height: 0) }
        let height = metrics.rowHeights.reduce(0, +) + gap * CGFloat(metrics.rowHeights.count - 1)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let metrics = metrics(for: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in metrics.rowHeights.indices {
            let height = metrics.rowHeights[row]
            for column in 0..<metrics.columns {
                let index = row * metrics.columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(
                        x: bounds.minX + CGFloat(column) * (cellWidth + gap) + cellWidth / 2,
                        y: y + height / 2
                    ),
                    anchor: .center,
                    proposal: ProposedViewSize(width: cellWidth, height: height)
                )
            }
            y += height + gap
        }
    }
}

/// The height one cell asked for, by its place in the shelf. Heights do not
/// change while a drag animates, which is what lets the slot arithmetic ignore
/// the tiles' moving frames.
private struct HomeFavoriteCellHeightKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Where the shelf itself sits on the home, once its width has settled.
private struct HomeFavoriteGridFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// How tall the page itself is. The add door behind the shelf fills that
/// height, so the blank part of the page stays the place a tile is added from
/// without the door becoming an ancestor of the tiles.
private struct HomeViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The actions a held press offers, drawn as a small glass panel over the
/// shelf rather than a system context menu.
///
private struct FavoriteActionMenu: View {
    @Environment(\.browserPalette) private var palette

    var favorite: HomeFavorite
    var showsTitle: Bool
    var onOpenInNewTab: () -> Void
    var onEdit: () -> Void
    var onRefreshIcon: () -> Void
    var onToggleTitle: () -> Void
    var onRemove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(String(localized: "在新标签页打开", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "plus.square.on.square", action: onOpenInNewTab)
            hairline
            row(String(localized: "编辑", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "pencil", action: onEdit)
            hairline
            row(String(localized: "刷新图标", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "arrow.clockwise", action: onRefreshIcon)
            hairline
            row(
                showsTitle ? "隐藏名称" : "显示名称",
                showsTitle ? "eye.slash" : "eye",
                action: onToggleTitle
            )
            hairline
            // Removing a tile removes the tile and nothing else: the store is
            // the home's, and the bookmark list is a different inventory.
            row(String(localized: "从主页移除", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale), "minus.square", tint: .red, action: onRemove)
        }
        .frame(width: 186)
        .browserCard(radius: 14, elevation: .floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(favorite.displayTitle)
    }

    private var hairline: some View {
        Rectangle()
            .fill(palette.separator)
            .frame(height: 0.5)
            .padding(.leading, 38)
    }

    private func row(
        _ title: String,
        _ symbol: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(tint ?? palette.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(JellyPressButtonStyle(pressedScale: 0.98, pressedOpacity: 0.7))
    }
}

/// The press feedback for a home tile.
private struct HomeTileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(BrowserMotion.jellyPress(reduceMotion), value: configuration.isPressed)
    }
}
