//
//  TabsOverviewView.swift
//  Vela
//
//  Stable page-card identities, screen-proportional card geometry, blurred
//  shimmer loading placeholders, and unified long-press edit / drag-reorder /
//  upward-swipe-to-delete interaction.
//

import SwiftUI
import UIKit
import WebKit

struct TabsOverviewView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    /// A print of the real home surface, taken when the overview was opened
    /// from it. A native SwiftUI home has no `WKWebView` to photograph, and a
    /// drawn-in miniature would be content the user never saved. The print is
    /// the actual surface; `nil` means it could not be taken, in which case
    /// the card shows an honest identity placeholder.
    var homePreview: UIImage? = nil
    /// The home tab the print belongs to. A print from one mode or tab is
    /// never shown on another card.
    var homePreviewTabId: String? = nil
    /// Docked keyboard occlusion above the window's bottom safe area so
    /// searching tabs can scroll all cards clear of the keyboard without
    /// compressing the grid layout.
    var keyboardInset: CGFloat = 0
    /// Closes the overview. The overview is a layer in the shell's own
    /// hierarchy rather than a presented controller, so there is no
    /// presentation to dismiss — the shell owns the flag, and hands the way
    /// out down here.
    var onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browserReduceTransparency) private var reduceTransparency
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showPrivateTabs = false
    @State private var didSyncMode = false
    @State private var pendingPrivateUnlock = false
    @State private var isSearching = false
    @State private var searchQuery = ""
    @Namespace private var modeAnimation
    @FocusState private var searchFieldFocused: Bool

    /// Coordinate space shared by the grid, floating dragged card, delete drop
    /// zone, and floating edit menu.
    private static let tabDragSpace = "vela.tabs.overview.drag"
    private static let gridRowSpacing: CGFloat = 20
    private static let deleteZoneMaxY: CGFloat = 112

    @State private var overviewSize: CGSize = .zero
    @State private var draggingTabID: String?
    @GestureState private var heldTabID: String?
    @State private var tabDragTranslation: CGSize = .zero
    @State private var tabDragPredictedTranslation: CGSize = .zero
    @State private var tabDragFingerLocation: CGPoint = .zero
    @State private var tabDragStartCenter: CGPoint = .zero
    @State private var tabDragStartSize: CGSize = .zero
    @State private var tabDragStartIsTopRow = false
    @State private var isArmedForDelete = false
    @State private var tabGridFrame: CGRect = .zero
    @State private var tabCellHeights: [Int: CGFloat] = [:]
    @State private var suppressTabTap = false
    @State private var menuTabID: String?

    /// A card that was just released in delete state, animated flying upward
    /// while the underlying grid immediately reflows.
    @State private var flyingOutTab: BrowserTabState?
    @State private var flyingOutPosition: CGPoint = .zero
    @State private var flyingOutSize: CGSize = .zero
    @State private var flyingOutAspect: CGFloat = 0.58
    @State private var flyingOutProgress: CGFloat = 0

    private var tabManager: TabManager { env.tabManager }

    private var displaysPrivateTabs: Bool { didSyncMode ? showPrivateTabs : tabManager.activeTab?.privacyMode == .private }

    private var currentMode: BrowserSessionPrivacyMode {
        displaysPrivateTabs ? .private : .regular
    }

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    /// The tabs of the mode on screen, narrowed by the search field when it
    /// has text. The pinned rail and the grid are two views of this one list,
    /// so a search reaches into both.
    private var visibleTabs: [BrowserTabState] {
        let tabs = displaysPrivateTabs ? tabManager.privateTabs : tabManager.regularTabs
        let realTabs = tabs.filter { !$0.isHome }
        let listed: [BrowserTabState] = realTabs.isEmpty ? tabs : realTabs
        guard !searchQuery.isEmpty else { return listed }
        return listed.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(searchQuery)
                || $0.displayHost.localizedCaseInsensitiveContains(searchQuery)
        }
    }

    private func overviewTabCount(_ mode: BrowserSessionPrivacyMode) -> Int {
        let tabs = mode == .private ? tabManager.privateTabs : tabManager.regularTabs
        let realTabs = tabs.filter { !$0.isHome }
        return realTabs.isEmpty ? (tabs.isEmpty ? 0 : 1) : realTabs.count
    }

    private var pinnedTabs: [BrowserTabState] { visibleTabs.filter(\.pinned) }
    private var unpinnedTabs: [BrowserTabState] { visibleTabs.filter { !$0.pinned } }

    private var currentCardAspect: CGFloat {
        TabOverviewMetrics.cardAspect(
            containerSize: overviewSize,
            isRegularWidth: isRegularWidth
        )
    }

    private var currentAspectBucket: Int {
        Int((currentCardAspect * 100).rounded())
    }

    var body: some View {
        Group {
            if displaysPrivateTabs && isLocked {
                lockedState
            } else {
                contentStack
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backgroundLayer }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TabOverviewSizeKey.self,
                    value: proxy.size
                )
            }
        }
        .onPreferenceChange(TabOverviewSizeKey.self) { size in
            overviewSize = size
        }
        .coordinateSpace(.named(Self.tabDragSpace))
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                tabMenuLayer
                    .allowsHitTesting(heldTabID == nil)
                floatingTabLayer
                flyingOutTabLayer
            }
        }
        .overlay(alignment: .top) {
            if draggingTabID != nil {
                deleteDropZoneBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(BrowserMotion.notice(reduceMotion), value: draggingTabID != nil)
        .onChange(of: heldTabID) { previous, current in
            if let current, draggingTabID == nil {
                showTabMenu(id: current)
            } else if current == nil, let previous {
                if draggingTabID == previous {
                    endTabDrag()
                } else {
                    DispatchQueue.main.async { suppressTabTap = false }
                }
            }
        }
        .onChange(of: unpinnedTabs.map(\.id)) { _, ids in
            if let menuTabID, !ids.contains(menuTabID) {
                closeTabMenu()
            }
        }
        .task { await prepare() }
        .sheet(isPresented: $pendingPrivateUnlock) {
            PrivateUnlockSheet(
                onUnlock: { pendingPrivateUnlock = false },
                onCancel: {
                    showPrivateTabs = false
                    pendingPrivateUnlock = false
                }
            )
        }
    }

    private var isLocked: Bool {
        env.requiresPrivateAuthentication
    }

    // MARK: - Background

    private var backgroundLayer: some View {
        ZStack {
            if reduceTransparency {
                palette.surface
            } else {
                Rectangle().fill(.ultraThinMaterial)
                palette.surface.opacity(0.12)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Content

    private var contentStack: some View {
        VStack(spacing: 0) {
            header
            if isSearching {
                searchField
            }
            if !pinnedTabs.isEmpty {
                pinnedRail
            }
            if unpinnedTabs.isEmpty && pinnedTabs.isEmpty {
                emptyState
            } else {
                grid
            }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            HStack {
                Text("标签页").font(.title2.bold()).foregroundStyle(palette.primaryText)
                Spacer(minLength: 8)
                trailingButtons
            }
            HStack(spacing: 12) { modePill; Spacer(minLength: 0); overflowMenu }
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 16)
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                if tabManager.reopenLastClosedTab(privacyMode: currentMode) != nil {
                    onClose()
                }
            } label: {
                Label("重新打开关闭的标签页", systemImage: "arrow.uturn.backward")
            }
            .disabled(tabManager.recentlyClosed.allSatisfy { $0.privacyMode != currentMode })

            Button(role: .destructive) {
                closeTabMenu()
                withAnimation(BrowserMotion.layout(reduceMotion)) {
                    tabManager.closeAllTabs(privacyMode: currentMode)
                }
            } label: {
                Label("关闭全部标签页", systemImage: "trash")
            }
            .disabled(visibleTabs.isEmpty)
        } label: {
            HamburgerGlyph(width: 15, thickness: 1.8, spacing: 3.6)
                .foregroundStyle(palette.primaryText)
                .frame(width: 44, height: 44)
                .overviewGlass(Circle())
        }
        .accessibilityLabel("标签页操作")
    }

    private var trailingButtons: some View {
        HStack(spacing: BrowserSpacing.compact) {
            Button(action: addTab) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("新建标签页")

            Button {
                closeTabMenu()
                if isSearching {
                    withAnimation(BrowserMotion.layout(reduceMotion)) {
                        isSearching = false
                    }
                    searchQuery = ""
                } else {
                    withAnimation(BrowserMotion.layout(reduceMotion)) {
                        isSearching = true
                    }
                    DispatchQueue.main.async { searchFieldFocused = true }
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSearching ? palette.accent : palette.primaryText)
                    .frame(width: 44, height: 44)
                    .background(palette.accent.opacity(isSearching ? 0.2 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索标签页")

            Button {
                onClose()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.onAccent)
                    .frame(width: 44, height: 44)
                    .background(palette.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成")
        }
    }

    private var modePill: some View {
        HStack(spacing: 4) {
            modeSegment(
                title: "普通",
                count: overviewTabCount(.regular),
                isActive: !displaysPrivateTabs
            ) {
                switchMode(to: false)
            }
            modeSegment(
                title: "无痕",
                count: overviewTabCount(.private),
                isActive: displaysPrivateTabs
            ) {
                switchMode(to: true)
            }
        }
        .padding(3)
        .overviewGlass(Capsule())
    }

    private func modeSegment(
        title: String,
        count: Int,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                Text("\(count)")
                    .monospacedDigit()
                    .opacity(0.6)
            }
            .font(.footnote)
            .fontWeight(isActive ? .semibold : .regular)
            .foregroundStyle(isActive ? palette.primaryText : palette.secondaryText)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
                if isActive {
                    if reduceMotion { Capsule().fill(palette.card) }
                    else { Capsule().fill(palette.card).matchedGeometryEffect(id: "mode", in: modeAnimation) }
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)标签页，\(count) 个")
    }

    private func switchMode(to isPrivate: Bool) {
        guard isPrivate != displaysPrivateTabs else { return }
        closeTabMenu()
        withAnimation(BrowserMotion.layout(reduceMotion)) {
            showPrivateTabs = isPrivate
            searchQuery = ""
            isSearching = false
        }
        if isPrivate && isLocked {
            pendingPrivateUnlock = true
        }
    }

    private var searchField: some View {
        HStack(spacing: BrowserSpacing.compact) {
            HStack(spacing: BrowserSpacing.tight) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryText)
                TextField("搜索标签页", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .focused($searchFieldFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .overviewGlass(Capsule())

            Button {
                withAnimation(BrowserMotion.layout(reduceMotion)) {
                    isSearching = false
                    searchQuery = ""
                }
            } label: {
                Text("取消")
                    .font(.subheadline)
                    .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, BrowserSpacing.regular + 4)
        .padding(.top, BrowserSpacing.tight)
    }

    private var pinnedRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: BrowserSpacing.tight) {
                ForEach(pinnedTabs) { tab in
                    Button {
                        activate(tab)
                    } label: {
                        HStack(spacing: BrowserSpacing.tight) {
                            if tab.privacyMode == .private { Image(systemName: "eyeglasses") }
                            else if !tab.isHome {
                                SiteIconView(
                                    host: tab.displayHost,
                                    size: 16,
                                    faviconUrl: tab.faviconUrl.isEmpty ? nil : tab.faviconUrl,
                                    allowsThirdPartyLookup: tab.privacyMode != .private
                                )
                            }
                            Text(tab.privacyMode == .private ? "无痕标签" : (tab.displayHost.isEmpty ? tab.displayTitle : tab.displayHost))
                                .font(.footnote)
                                .lineLimit(1)
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .padding(.horizontal, BrowserSpacing.row)
                        .frame(minHeight: BrowserControlSize.touchTarget)
                        .overviewGlass(Capsule())
                    }
                    .buttonStyle(JellyPressButtonStyle())
                    .hoverEffect(.highlight)
                    .contextMenu {
                        Button("取消固定", systemImage: "pin.slash") {
                            tabManager.setPinned(false, id: tab.id)
                        }
                        Button("关闭标签页", systemImage: "xmark", role: .destructive) {
                            withAnimation(BrowserMotion.layout(reduceMotion)) {
                                tabManager.closeTab(id: tab.id)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, BrowserSpacing.regular + 4)
        }
        .padding(.top, BrowserSpacing.tight)
    }

    // MARK: - Grid

    private var gridHorizontalInset: CGFloat {
        isRegularWidth ? BrowserSpacing.regular + 4 : BrowserSpacing.regular
    }

    private var grid: some View {
        GeometryReader { geo in
            let horizontalInset = gridHorizontalInset
            let availableWidth = max(0, geo.size.width - 2 * horizontalInset)
            let spacing = BrowserSpacing.regular
            let columns = TabOverviewMetrics.columnCount(
                availableWidth: availableWidth,
                isRegularWidth: isRegularWidth,
                spacing: spacing
            )
            let aspect = currentCardAspect
            let bucket = currentAspectBucket

            ScrollView {
                TabOverviewGridLayout(
                    columns: columns,
                    columnSpacing: spacing,
                    rowSpacing: Self.gridRowSpacing
                ) {
                    ForEach(Array(unpinnedTabs.enumerated()), id: \.element.id) { index, tab in
                        tabCardCell(tab, index: index, aspect: aspect, bucket: bucket)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TabGridFrameKey.self,
                            value: proxy.frame(in: CoordinateSpace.named(Self.tabDragSpace))
                        )
                    }
                }
                .onPreferenceChange(TabCellHeightKey.self) { heights in
                    tabCellHeights = heights
                }
                .onPreferenceChange(TabGridFrameKey.self) { frame in
                    tabGridFrame = frame
                }
                .animation(BrowserMotion.layout(reduceMotion), value: unpinnedTabs.map(\.id))
                .padding(.horizontal, horizontalInset)
                .padding(.top, BrowserSpacing.regular - 6)
                .padding(.bottom, BrowserSpacing.loose)
            }
            .scrollDisabled(draggingTabID != nil)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, keyboardInset, for: .scrollContent)
            .contentMargins(.bottom, keyboardInset, for: .scrollIndicators)
        }
    }

    private func tabCardCell(
        _ tab: BrowserTabState,
        index: Int,
        aspect: CGFloat,
        bucket: Int
    ) -> some View {
        Button {
            if suppressTabTap {
                suppressTabTap = false
                return
            }
            guard draggingTabID == nil, heldTabID == nil, menuTabID == nil else { return }
            activate(tab)
        } label: {
            tabCardContent(tab, aspect: aspect, bucket: bucket)
        }
        .buttonStyle(JellyPressButtonStyle(pressedScale: 0.97, pressedOpacity: 0.92))
        .opacity(draggingTabID == tab.id ? 0 : 1)
        .simultaneousGesture(tabDragGesture(tab))
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TabCellHeightKey.self,
                    value: [index: proxy.size.height]
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityHint("长按显示编辑菜单，继续拖动可排序或向上滑动关闭")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(tab.id == tabManager.activeTabId ? .isSelected : [])
        .accessibilityAction { activate(tab) }
        .accessibilityAction(named: Text("关闭标签页")) {
            closeTabWithoutExitingOverview(id: tab.id)
        }
    }

    private func tabCardContent(
        _ tab: BrowserTabState,
        aspect: CGFloat,
        bucket: Int
    ) -> some View {
        TabCard(
            tab: tab,
            aspect: aspect,
            aspectBucket: bucket,
            isActive: tab.id == tabManager.activeTabId,
            blurPreview: tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews,
            homePreview: tab.id == homePreviewTabId ? homePreview : nil
        )
    }

    // MARK: - Edit menu (matches NewTabHomeView's hold-to-show floating menu)

    @ViewBuilder
    private var tabMenuLayer: some View {
        if let anchor = tabMenuAnchor {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { closeTabMenu() }

            TabActionMenu(
                tab: anchor.tab,
                onTogglePin: {
                    closeTabMenu()
                    withAnimation(BrowserMotion.layout(reduceMotion)) {
                        tabManager.setPinned(!anchor.tab.pinned, id: anchor.tab.id)
                    }
                },
                onCopyLink: anchor.tab.isHome || anchor.tab.url.isEmpty ? nil : {
                    UIPasteboard.general.string = anchor.tab.url
                    BrowserHaptics.lightImpact()
                    closeTabMenu()
                },
                onCloseTab: {
                    closeTabMenu()
                    closeTabWithoutExitingOverview(id: anchor.tab.id)
                }
            )
            .position(x: anchor.position.x, y: anchor.position.y)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    private var tabMenuAnchor: (tab: BrowserTabState, position: CGPoint)? {
        guard let id = menuTabID,
              let tab = unpinnedTabs.first(where: { $0.id == id }),
              let index = unpinnedTabs.firstIndex(where: { $0.id == id }),
              let geometry = tabGridGeometry,
              let center = tabSlotCenter(at: index) else { return nil }

        let rowCount = tab.isHome || tab.url.isEmpty ? 2 : 3
        let menuSize = CGSize(width: 186, height: CGFloat(rowCount) * 44 + CGFloat(rowCount - 1) * 0.5)
        let halfRow = geometry.rowHeights[index / geometry.columns] / 2
        let gap: CGFloat = 10
        let halfMenu = menuSize.height / 2
        let above = center.y - halfRow - halfMenu - gap
        let below = center.y + halfRow + halfMenu + gap
        let top = halfMenu + 12
        let bottom = max(overviewSize.height - halfMenu - 12, top)
        let preferredY = above >= top ? above : below
        let y = min(max(preferredY, top), bottom)

        let halfWidth = menuSize.width / 2
        let left = max(gridHorizontalInset + halfWidth, halfWidth + 8)
        let right = max(overviewSize.width - gridHorizontalInset - halfWidth, left)
        let x = min(max(center.x, left), right)
        return (tab, CGPoint(x: x, y: y))
    }

    private func showTabMenu(id: String) {
        guard unpinnedTabs.contains(where: { $0.id == id }) else { return }
        suppressTabTap = true
        BrowserHaptics.lightImpact()
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuTabID = id
        }
    }

    private func closeTabMenu() {
        guard menuTabID != nil else { return }
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuTabID = nil
        }
    }

    // MARK: - Top delete drop zone

    private var deleteDropZoneBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: isArmedForDelete ? "trash.fill" : "arrow.up")
                .font(.system(size: 13, weight: .semibold))
            Text(isArmedForDelete ? "松手关闭标签页" : "向上滑动或拖至此处关闭")
                .font(.footnote.weight(.semibold))
        }
        .foregroundStyle(isArmedForDelete ? Color.white : palette.primaryText)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            if isArmedForDelete {
                Capsule().fill(Color.red)
            } else {
                Capsule().fill(palette.visualStyle.cardMaterial)
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(
                    isArmedForDelete ? Color.red.opacity(0.6) : palette.cardStroke,
                    lineWidth: 0.5
                )
        }
        .shadow(color: Color.black.opacity(isArmedForDelete ? 0.25 : 0.12), radius: 12, y: 4)
        .scaleEffect(isArmedForDelete && !reduceMotion ? 1.05 : 1)
        .animation(BrowserMotion.press(reduceMotion), value: isArmedForDelete)
        .padding(.top, 12)
        .allowsHitTesting(false)
    }

    // MARK: - Floating & flying-out card layers

    @ViewBuilder
    private var floatingTabLayer: some View {
        if let id = draggingTabID,
           let tab = unpinnedTabs.first(where: { $0.id == id }) {
            let upwardPull = max(0, -tabDragTranslation.height)
            let deleteFade = isArmedForDelete
                ? 0.62
                : max(0.75, 1.0 - Double(upwardPull) / 420.0)
            let cardScale: CGFloat = reduceMotion
                ? 1
                : (isArmedForDelete ? 0.88 : 1.04)

            tabCardContent(tab, aspect: currentCardAspect, bucket: currentAspectBucket)
                .frame(width: tabDragStartSize.width, height: tabDragStartSize.height)
                .overlay {
                    if isArmedForDelete {
                        VStack {
                            Label("松手关闭", systemImage: "arrow.up.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.red.opacity(0.92), in: Capsule())
                                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                            Spacer()
                        }
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                    }
                }
                .scaleEffect(cardScale)
                .shadow(color: Color.black.opacity(0.28), radius: 18, y: 8)
                .opacity(deleteFade)
                .allowsHitTesting(false)
                .position(
                    x: tabDragStartCenter.x + tabDragTranslation.width,
                    y: tabDragStartCenter.y + tabDragTranslation.height
                )
                .animation(BrowserMotion.press(reduceMotion), value: isArmedForDelete)
        }
    }

    @ViewBuilder
    private var flyingOutTabLayer: some View {
        if let tab = flyingOutTab {
            tabCardContent(tab, aspect: flyingOutAspect, bucket: currentAspectBucket)
                .frame(width: flyingOutSize.width, height: flyingOutSize.height)
                .scaleEffect(reduceMotion ? 1 : (0.88 - 0.18 * flyingOutProgress))
                .opacity(Double(max(0, 0.72 * (1 - flyingOutProgress))))
                .allowsHitTesting(false)
                .position(
                    x: flyingOutPosition.x,
                    y: flyingOutPosition.y - (reduceMotion ? 0 : 260 * flyingOutProgress)
                )
        }
    }

    // MARK: - Grid geometry & drag gesture

    private struct TabGridGeometry {
        var columns: Int
        var cellWidth: CGFloat
        var rowHeights: [CGFloat]
        var origin: CGPoint
    }

    private var tabGridGeometry: TabGridGeometry? {
        guard tabGridFrame.width > 1, !unpinnedTabs.isEmpty else { return nil }
        let spacing = BrowserSpacing.regular
        let columns = TabOverviewMetrics.columnCount(
            availableWidth: tabGridFrame.width,
            isRegularWidth: isRegularWidth,
            spacing: spacing
        )
        let cellWidth = max(1, (tabGridFrame.width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var rowHeights: [CGFloat] = []
        var index = 0
        while index < unpinnedTabs.count {
            var height: CGFloat = 0
            for cellIndex in index..<min(index + columns, unpinnedTabs.count) {
                height = max(height, tabCellHeights[cellIndex] ?? 0)
            }
            guard height > 0 else { return nil }
            rowHeights.append(height)
            index += columns
        }
        return TabGridGeometry(
            columns: columns,
            cellWidth: cellWidth,
            rowHeights: rowHeights,
            origin: tabGridFrame.origin
        )
    }

    private func tabSlotCenter(at index: Int) -> CGPoint? {
        guard let geometry = tabGridGeometry else { return nil }
        return TabOverviewMetrics.slotCenter(
            at: index,
            count: unpinnedTabs.count,
            columns: geometry.columns,
            cellWidth: geometry.cellWidth,
            rowHeights: geometry.rowHeights,
            origin: geometry.origin,
            columnSpacing: BrowserSpacing.regular,
            rowSpacing: Self.gridRowSpacing
        )
    }

    private func tabSlotIndex(at point: CGPoint) -> Int? {
        guard let geometry = tabGridGeometry else { return nil }
        return TabOverviewMetrics.slotIndex(
            at: point,
            count: unpinnedTabs.count,
            columns: geometry.columns,
            cellWidth: geometry.cellWidth,
            rowHeights: geometry.rowHeights,
            origin: geometry.origin,
            columnSpacing: BrowserSpacing.regular,
            rowSpacing: Self.gridRowSpacing
        )
    }

    private var resolvedDeleteZoneMaxY: CGFloat {
        guard tabGridFrame.minY > 0 else { return Self.deleteZoneMaxY }
        return max(Self.deleteZoneMaxY, min(tabGridFrame.minY + 18, 210))
    }

    private func tabDragGesture(_ tab: BrowserTabState) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.tabDragSpace)))
            .updating($heldTabID) { value, held, _ in
                if case .second(true, _) = value {
                    held = tab.id
                }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                suppressTabTap = true
                guard let drag else { return }
                if draggingTabID == nil {
                    guard hypot(drag.translation.width, drag.translation.height) >= 12 else { return }
                    beginTabDrag(tab)
                    if draggingTabID == tab.id {
                        closeTabMenu()
                    }
                }
                moveTab(
                    tab,
                    translation: drag.translation,
                    predictedEndTranslation: drag.predictedEndTranslation,
                    at: drag.location
                )
            }
            .onEnded { value in
                guard case .second(true, let drag) = value else { return }
                if let drag, draggingTabID == tab.id {
                    tabDragTranslation = drag.translation
                    tabDragPredictedTranslation = drag.predictedEndTranslation
                    tabDragFingerLocation = drag.location
                    endTabDrag()
                }
            }
    }

    private func beginTabDrag(_ tab: BrowserTabState) {
        guard draggingTabID == nil,
              let index = unpinnedTabs.firstIndex(where: { $0.id == tab.id }),
              let center = tabSlotCenter(at: index),
              let geometry = tabGridGeometry else { return }
        tabDragStartCenter = center
        tabDragStartSize = CGSize(
            width: geometry.cellWidth,
            height: geometry.rowHeights[index / geometry.columns]
        )
        tabDragStartIsTopRow = index < geometry.columns
        suppressTabTap = true
        isArmedForDelete = false
        BrowserHaptics.lightImpact()
        draggingTabID = tab.id
    }

    private func moveTab(
        _ tab: BrowserTabState,
        translation: CGSize,
        predictedEndTranslation: CGSize,
        at finger: CGPoint
    ) {
        guard draggingTabID == tab.id else { return }
        tabDragTranslation = translation
        tabDragPredictedTranslation = predictedEndTranslation
        tabDragFingerLocation = finger

        let armed = TabOverviewMetrics.shouldTriggerUpwardDelete(
            fingerY: finger.y,
            deleteZoneMaxY: resolvedDeleteZoneMaxY,
            translation: translation,
            predictedEndTranslation: predictedEndTranslation,
            isTopRow: tabDragStartIsTopRow
        )
        if armed != isArmedForDelete {
            isArmedForDelete = armed
            if armed {
                BrowserHaptics.lightImpact()
            }
        }

        // Do not reorder while armed for deletion or while viewing a filtered search.
        guard !armed, searchQuery.isEmpty else { return }
        guard let sourceSlot = unpinnedTabs.firstIndex(where: { $0.id == tab.id }),
              let targetSlot = tabSlotIndex(at: finger),
              targetSlot != sourceSlot,
              targetSlot < unpinnedTabs.count else { return }

        let targetTab = unpinnedTabs[targetSlot]
        guard let fromIndex = tabManager.tabs.firstIndex(where: { $0.id == tab.id }),
              let toIndex = tabManager.tabs.firstIndex(where: { $0.id == targetTab.id }) else { return }

        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            tabManager.move(fromIndex: fromIndex, toIndex: toIndex)
        }
    }

    private func endTabDrag() {
        guard let id = draggingTabID else { return }
        let shouldDelete = isArmedForDelete || TabOverviewMetrics.shouldTriggerUpwardDelete(
            fingerY: tabDragFingerLocation.y,
            deleteZoneMaxY: resolvedDeleteZoneMaxY,
            translation: tabDragTranslation,
            predictedEndTranslation: tabDragPredictedTranslation,
            isTopRow: tabDragStartIsTopRow
        )

        if shouldDelete, let tab = unpinnedTabs.first(where: { $0.id == id }) {
            let releasePosition = CGPoint(
                x: tabDragStartCenter.x + tabDragTranslation.width,
                y: tabDragStartCenter.y + tabDragTranslation.height
            )
            flyingOutTab = tab
            flyingOutPosition = releasePosition
            flyingOutSize = tabDragStartSize
            flyingOutAspect = currentCardAspect
            flyingOutProgress = 0

            draggingTabID = nil
            tabDragTranslation = .zero
            tabDragPredictedTranslation = .zero
            isArmedForDelete = false

            BrowserHaptics.lightImpact()
            closeTabWithoutExitingOverview(id: tab.id)

            if reduceMotion {
                flyingOutTab = nil
            } else {
                withAnimation(.easeIn(duration: 0.22)) {
                    flyingOutProgress = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                    if flyingOutTab?.id == tab.id {
                        flyingOutTab = nil
                        flyingOutProgress = 0
                    }
                }
            }
        } else {
            withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
                draggingTabID = nil
                tabDragTranslation = .zero
                tabDragPredictedTranslation = .zero
                isArmedForDelete = false
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            suppressTabTap = false
        }
    }

    // MARK: - Empty & locked states

    private var emptyState: some View {
        VStack(spacing: BrowserSpacing.compact) {
            Spacer()
            if searchQuery.isEmpty {
                Image(systemName: "square.on.square")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(palette.secondaryText)
                Text("没有打开的标签页")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                Button("新建标签页") {
                    addTab()
                }
                .font(.subheadline)
                .foregroundStyle(palette.accent)
                .padding(.top, 4)
            } else {
                Text("没有匹配“\(searchQuery)”的标签页")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, keyboardInset)
    }

    private var lockedState: some View {
        ScrollView {
            VStack(spacing: BrowserSpacing.regular) {
                AccentGlyphBadge(systemImage: "lock.fill", size: 64, iconSize: 28)
                Text("无痕标签页已锁定")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text("需要验证身份才能查看无痕标签页。")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                Button("解锁") { pendingPrivateUnlock = true }
                    .buttonStyle(.borderedProminent)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func activate(_ tab: BrowserTabState) {
        closeTabMenu()
        tabManager.activateTab(id: tab.id)
        onClose()
    }

    private func closeTabWithoutExitingOverview(id: String) {
        withAnimation(BrowserMotion.layout(reduceMotion)) {
            tabManager.closeTab(id: id)
        }
    }

    private func addTab() {
        closeTabMenu()
        let tab = tabManager.createTab(
            privacyMode: currentMode,
            openSource: .user
        )
        tabManager.activateTab(id: tab.id)
        onClose()
    }

    private func prepare() async {
        if !didSyncMode {
            didSyncMode = true
            showPrivateTabs = tabManager.activeTab?.privacyMode == .private
        }
    }
}

// MARK: - Tab Card

/// One tab card: clean full-bleed webpage preview with screen-matched aspect,
/// blurred shimmer placeholder while unloaded/loading, and title row below.
private struct TabCard: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var tab: BrowserTabState
    var aspect: CGFloat
    var aspectBucket: Int
    var isActive: Bool
    var blurPreview: Bool
    var homePreview: UIImage?

    @State private var snapshot: UIImage?

    private struct SnapshotTaskKey: Equatable {
        var aspectBucket: Int
        var isLoading: Bool
        var url: String
    }

    private var resolvedSnapshot: UIImage? {
        snapshot ?? env.tabManager.cachedPreview(for: tab.id)
    }

    var body: some View {
        VStack(spacing: BrowserSpacing.tight) {
            cardFace
                .shadow(
                    color: palette.visualStyle.resolvedElevation(.card).shadowColor(for: colorScheme),
                    radius: palette.visualStyle.resolvedElevation(.card).radius,
                    y: palette.visualStyle.resolvedElevation(.card).y
                )

            if tab.privacyMode != .private {
                HStack(spacing: BrowserSpacing.tight) {
                    if !tab.isHome {
                        SiteIconView(
                            host: tab.displayHost,
                            size: BrowserControlSize.tileSymbol,
                            faviconUrl: tab.faviconUrl.isEmpty ? nil : tab.faviconUrl,
                            allowsThirdPartyLookup: true
                        )
                    }
                    Text(tab.displayTitle)
                        .font(BrowserTypography.caption.weight(isActive ? .semibold : .regular))
                        .lineLimit(1)
                        .foregroundStyle(palette.primaryText)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .contentShape(Rectangle())
        .task(id: SnapshotTaskKey(aspectBucket: aspectBucket, isLoading: tab.isLoading, url: tab.url)) {
            guard !tab.isHome else { return }
            if snapshot == nil {
                snapshot = await env.tabManager.previewImage(for: tab.id)
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            if let fresh = await takeSnapshot(), !Task.isCancelled {
                snapshot = fresh
            }
        }
    }

    @ViewBuilder
    private var cardFace: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    thumbnail
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: palette.visualStyle.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: palette.visualStyle.cardRadius, style: .continuous)
                    .strokeBorder(
                        isActive ? palette.accent : palette.cardStroke,
                        lineWidth: isActive ? BrowserControlSize.selectedStroke : BrowserControlSize.hairline
                    )
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    private var thumbnail: some View {
        let currentSnapshot = resolvedSnapshot
        ZStack {
            if !tab.isHome, let currentSnapshot {
                Image(uiImage: currentSnapshot)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: blurPreview ? Self.previewBlurRadius : (tab.isLoading ? 10 : 0))
                    .overlay {
                        if tab.isLoading && !blurPreview {
                            TabCardShimmerOverlay(reduceMotion: reduceMotion)
                        }
                    }
                    .transition(.opacity)
            } else if tab.isHome, let homePreview {
                Image(uiImage: homePreview)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: blurPreview ? Self.previewBlurRadius : 0)
            } else if tab.isHome {
                HomeTabPlaceholder(isPrivate: tab.privacyMode == .private)
            } else {
                TabCardLoadingPlaceholder(reduceMotion: reduceMotion)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: currentSnapshot != nil)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: tab.isLoading)
    }

    static let previewBlurRadius: CGFloat = 30

    private func takeSnapshot() async -> UIImage? {
        guard let webView = env.tabManager.webView(for: tab.id),
              webView.window != nil else {
            return await env.tabManager.previewImage(for: tab.id)
        }
        let fresh: UIImage? = await withCheckedContinuation { continuation in
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = 420
            webView.takeSnapshot(with: config) { image, _ in
                continuation.resume(returning: image)
            }
        }
        if let fresh {
            env.tabManager.storePreview(fresh, for: tab.id)
            return fresh
        }
        return await env.tabManager.previewImage(for: tab.id)
    }
}

// MARK: - Blurred Shimmer Loading Placeholder

/// Frosted blurred surface with a diagonal shimmer sweep for unloaded web pages.
/// Deliberately contains no site icon in the center.
private struct TabCardLoadingPlaceholder: View {
    var reduceMotion: Bool
    @Environment(\.browserPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            palette.surface
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    Circle()
                        .fill(palette.secondaryText.opacity(colorScheme == .dark ? 0.16 : 0.12))
                        .frame(width: w * 0.92, height: w * 0.92)
                        .offset(x: -w * 0.22, y: -h * 0.18)
                    Circle()
                        .fill(palette.accent.opacity(colorScheme == .dark ? 0.14 : 0.10))
                        .frame(width: w * 0.88, height: w * 0.88)
                        .offset(x: w * 0.24, y: h * 0.20)
                }
                .frame(width: w, height: h)
                .blur(radius: 26)
            }
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.65)
            TabCardShimmerOverlay(reduceMotion: reduceMotion)
        }
    }
}

private struct TabCardShimmerOverlay: View {
    var reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var phase: CGFloat = -1.0

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let bandWidth = width * 0.85
            LinearGradient(
                colors: [
                    Color.white.opacity(0),
                    Color.white.opacity(colorScheme == .dark ? 0.18 : 0.36),
                    Color.white.opacity(0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(width: bandWidth)
            .offset(x: reduceMotion ? 0 : phase * (width + bandWidth))
            .onAppear {
                guard !reduceMotion else { return }
                phase = -1.0
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                    phase = 1.2
                }
            }
        }
        .allowsHitTesting(false)
        .clipped()
    }
}

// MARK: - Floating Tab Action Menu

/// Floating glass action menu shown immediately on long-press without lifting
/// the finger, matching `FavoriteActionMenu` on the home screen.
private struct TabActionMenu: View {
    @Environment(\.browserPalette) private var palette

    var tab: BrowserTabState
    var onTogglePin: () -> Void
    var onCopyLink: (() -> Void)?
    var onCloseTab: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(
                tab.pinned ? "取消固定" : "固定标签页",
                tab.pinned ? "pin.slash" : "pin",
                action: onTogglePin
            )
            if let onCopyLink {
                hairline
                row("复制链接", "doc.on.doc", action: onCopyLink)
            }
            hairline
            row("关闭标签页", "trash", tint: .red, action: onCloseTab)
        }
        .frame(width: 186)
        .browserCard(radius: 14, elevation: .floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.displayTitle)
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

// MARK: - Grid Layout & Preference Keys

private struct TabOverviewGridLayout: Layout {
    var columns: Int
    var columnSpacing: CGFloat
    var rowSpacing: CGFloat

    private struct Metrics {
        var columns: Int
        var cellWidth: CGFloat
        var rowHeights: [CGFloat]
    }

    private func metrics(for width: CGFloat, subviews: Subviews) -> Metrics {
        let count = max(1, columns)
        let gapX = max(0, columnSpacing)
        let cellWidth = max(1, (width - gapX * CGFloat(count - 1)) / CGFloat(count))
        var rowHeights: [CGFloat] = []
        var index = 0
        while index < subviews.count {
            let end = min(index + count, subviews.count)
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
        return Metrics(columns: count, cellWidth: cellWidth, rowHeights: rowHeights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 0
        let metrics = metrics(for: width, subviews: subviews)
        guard !metrics.rowHeights.isEmpty else { return CGSize(width: width, height: 0) }
        let height = metrics.rowHeights.reduce(0, +) + max(0, rowSpacing) * CGFloat(metrics.rowHeights.count - 1)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let metrics = metrics(for: bounds.width, subviews: subviews)
        let gapX = max(0, columnSpacing)
        let gapY = max(0, rowSpacing)
        var y = bounds.minY
        for row in metrics.rowHeights.indices {
            let height = metrics.rowHeights[row]
            for column in 0..<metrics.columns {
                let index = row * metrics.columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(
                        x: bounds.minX + CGFloat(column) * (metrics.cellWidth + gapX) + metrics.cellWidth / 2,
                        y: y + height / 2
                    ),
                    anchor: .center,
                    proposal: ProposedViewSize(width: metrics.cellWidth, height: height)
                )
            }
            y += height + gapY
        }
    }
}

private struct TabCellHeightKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct TabGridFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

private struct TabOverviewSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

// MARK: - Private Unlock Sheet

private struct PrivateUnlockSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette

    var onUnlock: () -> Void
    var onCancel: () -> Void

    @State private var errorMessage: String?
    @State private var isVerifying = false

    var body: some View {
        ScrollView {
            VStack(spacing: BrowserSpacing.group) {
                AccentGlyphBadge(systemImage: "lock.shield")
                Text("验证身份")
                    .font(BrowserTypography.title)
                    .foregroundStyle(palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(errorMessage ?? "验证后可查看无痕标签页。")
                    .font(BrowserTypography.subheadline)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)

                Button {
                    Task { await authenticate() }
                } label: {
                    HStack(spacing: BrowserSpacing.inline) {
                        if isVerifying {
                            ProgressView().tint(palette.onAccent)
                                .accessibilityHidden(true)
                        }
                        Text(isVerifying ? "验证中…" : "解锁")
                    }
                    .frame(maxWidth: .infinity, minHeight: BrowserControlSize.touchTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .disabled(isVerifying)

                Button(action: onCancel) {
                    Text("取消")
                        .frame(maxWidth: .infinity, minHeight: BrowserControlSize.touchTarget)
                }
            }
            .padding(BrowserSpacing.loose)
            .frame(maxWidth: BrowserMetrics.dialogMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(palette.surface)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await authenticate() }
    }

    private func authenticate() async {
        guard !isVerifying else { return }
        isVerifying = true
        defer { isVerifying = false }

        switch await env.requestPrivateAccess(reason: "查看无痕标签页") {
        case .granted:
            errorMessage = nil
            onUnlock()
        case .unavailable:
            errorMessage = "此设备未设置密码或生物识别，无法验证身份。"
        case .cancelled:
            errorMessage = "验证已取消。可以重试，或退出无痕标签页。"
        case .failed:
            errorMessage = "验证未通过。"
        }
    }
}

// MARK: - Overview glass

private struct OverviewGlass<S: InsettableShape>: ViewModifier {
    @Environment(\.browserReduceTransparency) private var reduceTransparency
    @Environment(\.browserPalette) private var palette

    var shape: S

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency || palette.visualStyle.surface == .paper {
                    shape.fill(palette.card)
                } else {
                    shape.fill(palette.visualStyle.cardMaterial)
                }
            }
            .overlay {
                shape.strokeBorder(
                    palette.cardStroke,
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
            }
    }
}

private extension View {
    func overviewGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(OverviewGlass(shape: shape))
    }
}

private struct HomeTabPlaceholder: View {
    var isPrivate: Bool
    @Environment(\.browserPalette) private var palette

    var body: some View {
        ZStack {
            palette.surface
            VStack(spacing: 7) {
                Image(systemName: isPrivate ? "eyeglasses" : "house")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(palette.secondaryText.opacity(0.55))
                Text(isPrivate ? "无痕主页" : "主页")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondaryText.opacity(0.7))
            }
        }
    }
}
