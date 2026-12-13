//
//  TabsOverviewView.swift
//  Vela
//
//  Adaptive tab switcher:
//  - iPhone (compact): silky horizontal App Switcher card deck with peeking
//    neighbors, subtle depth parallax, and 1-tap toggle to grid view.
//  - iPad (regular): unified single-row top bar and vertically/horizontally
//    balanced adaptive 1-or-2-row horizontal grid (centering small tab counts
//    instead of stranding them top-left), plus 1-tap toggle to deck view.
//  - Zero-flicker App Switcher swipe-up-to-close: each card owns its own
//    dismissal offset/opacity state driven by native UIKit velocity physics,
//    never resetting on removal while siblings glide smoothly into place.
//

import SwiftUI
import UIKit
import WebKit

struct TabsOverviewView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browserReduceTransparency) private var reduceTransparency
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var homePreview: UIImage? = nil
    var homePreviewTabId: String? = nil
    var keyboardInset: CGFloat = 0
    var onClose: () -> Void

    @State private var showPrivateTabs = false
    @State private var didSyncMode = false
    @State private var pendingPrivateUnlock = false
    @State private var isSearching = false
    @State private var searchQuery = ""
    @State private var layoutModeOverride: TabOverviewLayoutMode? = nil
    @State private var centeredDeckTabID: String? = nil
    @State private var didScrollInitialDeck = false
    @Namespace private var modeAnimation
    @FocusState private var searchFieldFocused: Bool

    private static let tabDragSpace = "vela.tabs.overview.drag"
    private static let cardHeaderAllowance: CGFloat = 34

    @State private var overviewSize: CGSize = .zero
    @State private var canvasSize: CGSize = .zero
    @State private var tabGridFrame: CGRect = .zero

    // Long-press edit menu & drag-to-reorder state
    @State private var draggingTabID: String?
    @State private var tabDragTranslation: CGSize = .zero
    @State private var tabDragStartCenter: CGPoint = .zero
    @State private var tabDragStartSize: CGSize = .zero
    @State private var menuTabID: String?

    private var tabManager: TabManager { env.tabManager }

    private var displaysPrivateTabs: Bool {
        didSyncMode ? showPrivateTabs : tabManager.activeTab?.privacyMode == .private
    }

    private var currentMode: BrowserSessionPrivacyMode {
        displaysPrivateTabs ? .private : .regular
    }

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular || overviewSize.width >= 680
    }

    private var activeLayoutMode: TabOverviewLayoutMode {
        layoutModeOverride ?? TabOverviewLayoutMode.defaultMode(isRegularWidth: isRegularWidth)
    }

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

    private var fallbackCanvasSize: CGSize {
        CGSize(
            width: max(overviewSize.width, 375),
            height: max(overviewSize.height - (isRegularWidth ? 110 : 168), 320)
        )
    }

    private var resolvedCanvasSize: CGSize {
        canvasSize.height > 1 ? canvasSize : fallbackCanvasSize
    }

    private var deckSizing: TabOverviewMetrics.DeckCardSizing {
        TabOverviewMetrics.deckCardSizing(
            availableSize: resolvedCanvasSize,
            containerSize: overviewSize,
            isRegularWidth: isRegularWidth,
            headerAllowance: Self.cardHeaderAllowance
        )
    }

    private var gridSizing: TabOverviewMetrics.AdaptiveGridSizing {
        TabOverviewMetrics.adaptiveGridSizing(
            availableSize: resolvedCanvasSize,
            containerSize: overviewSize,
            tabCount: max(1, unpinnedTabs.count),
            isRegularWidth: isRegularWidth,
            headerAllowance: Self.cardHeaderAllowance
        )
    }

    private var currentCardAspect: CGFloat {
        activeLayoutMode == .deck ? deckSizing.aspect : gridSizing.aspect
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
                floatingTabLayer
            }
        }
        .onChange(of: unpinnedTabs.map(\.id)) { _, ids in
            if let menuTabID, !ids.contains(menuTabID) {
                closeTabMenu()
            }
            if let centered = centeredDeckTabID, !ids.contains(centered) {
                centeredDeckTabID = ids.first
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
                palette.surface.opacity(0.18)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Content Shell

    private var contentStack: some View {
        VStack(spacing: 0) {
            if isRegularWidth {
                regularHeader
            } else {
                compactHeader
            }

            if isSearching {
                searchField
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !pinnedTabs.isEmpty {
                pinnedRail
            }

            if unpinnedTabs.isEmpty && pinnedTabs.isEmpty {
                emptyState
            } else if unpinnedTabs.isEmpty {
                pinnedOnlyHint
            } else if activeLayoutMode == .deck {
                deckCarousel
            } else {
                adaptiveHorizontalGrid
            }

            if !isRegularWidth && keyboardInset < 1 {
                compactBottomDock
            }
        }
        .animation(BrowserMotion.layout(reduceMotion), value: isSearching)
        .animation(BrowserMotion.layout(reduceMotion), value: activeLayoutMode)
    }

    // MARK: - Regular (iPad) Single-Row Header

    private var regularHeader: some View {
        ZStack {
            // Centered mode segmented pill (iPadOS Safari / Stage Manager rhythm)
            modePill

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Text("标签页")
                        .font(.title2.bold())
                        .foregroundStyle(palette.primaryText)

                    Text("\(overviewTabCount(currentMode))")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .overviewGlass(Capsule())
                }

                Spacer(minLength: 16)

                HStack(spacing: 8) {
                    layoutToggleButton
                    searchToggleButton
                    newTabHeaderButton
                    overflowMenu
                    doneButton
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Compact (iPhone) Header & Bottom Dock

    private var compactHeader: some View {
        HStack(spacing: 10) {
            modePill

            Spacer(minLength: 4)

            layoutToggleButton
            searchToggleButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var compactBottomDock: some View {
        HStack(spacing: 12) {
            Button(action: addTab) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .frame(width: 48, height: 48)
                    .browserFloatingChrome(
                        radius: 24,
                        material: .regularMaterial,
                        tintStrength: 0.32,
                        elevation: .card
                    )
            }
            .buttonStyle(JellyPressButtonStyle())
            .accessibilityLabel("新建标签页")

            Spacer(minLength: 8)

            Menu {
                overflowMenuContent
            } label: {
                HStack(spacing: 7) {
                    Text(dockStatusLabel)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.primaryText)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .browserFloatingChrome(
                    radius: 22,
                    material: .regularMaterial,
                    tintStrength: 0.32,
                    elevation: .card
                )
            }
            .accessibilityLabel("标签页操作")

            Spacer(minLength: 8)

            Button {
                onClose()
            } label: {
                Text("完成")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 20)
                    .frame(height: 48)
                    .background(palette.accent, in: Capsule())
                    .shadow(color: palette.accent.opacity(0.28), radius: 10, y: 4)
            }
            .buttonStyle(JellyPressButtonStyle())
            .accessibilityLabel("完成")
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var dockStatusLabel: String {
        guard !unpinnedTabs.isEmpty else {
            return "\(overviewTabCount(currentMode)) 个标签页"
        }
        if activeLayoutMode == .deck,
           let centered = centeredDeckTabID,
           let idx = unpinnedTabs.firstIndex(where: { $0.id == centered }) {
            return "\(idx + 1) / \(unpinnedTabs.count)"
        }
        return "\(overviewTabCount(currentMode)) 个标签页"
    }

    // MARK: - Shared Header Controls

    private var layoutToggleButton: some View {
        let isDeck = activeLayoutMode == .deck
        return Button {
            closeTabMenu()
            BrowserHaptics.selection()
            withAnimation(BrowserMotion.layout(reduceMotion)) {
                layoutModeOverride = isDeck ? .grid : .deck
            }
        } label: {
            Image(systemName: isDeck ? "square.grid.2x2" : "rectangle.stack")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .frame(width: 40, height: 40)
                .overviewGlass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel(isDeck ? "切换为网格视图" : "切换为卡片滑动视图")
    }

    private var searchToggleButton: some View {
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
                .foregroundStyle(isSearching ? palette.onAccent : palette.primaryText)
                .frame(width: 40, height: 40)
                .background {
                    if isSearching {
                        Circle().fill(palette.accent)
                    } else {
                        Circle().fill(Color.clear).overviewGlass(Circle())
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel("搜索标签页")
    }

    private var newTabHeaderButton: some View {
        Button(action: addTab) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .frame(width: 40, height: 40)
                .overviewGlass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(JellyPressButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel("新建标签页")
    }

    private var doneButton: some View {
        Button {
            onClose()
        } label: {
            Text("完成")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(palette.accent, in: Capsule())
        }
        .buttonStyle(JellyPressButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel("完成")
    }

    @ViewBuilder
    private var overflowMenuContent: some View {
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
    }

    private var overflowMenu: some View {
        Menu {
            overflowMenuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .frame(width: 40, height: 40)
                .overviewGlass(Circle())
        }
        .hoverEffect(.highlight)
        .accessibilityLabel("标签页操作")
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
                    .opacity(0.65)
            }
            .font(.footnote)
            .fontWeight(isActive ? .semibold : .regular)
            .foregroundStyle(isActive ? palette.primaryText : palette.secondaryText)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
                if isActive {
                    if reduceMotion {
                        Capsule().fill(palette.card)
                    } else {
                        Capsule().fill(palette.card).matchedGeometryEffect(id: "mode", in: modeAnimation)
                    }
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
            didScrollInitialDeck = false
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
        .frame(maxWidth: isRegularWidth ? 520 : .infinity)
        .padding(.horizontal, isRegularWidth ? 28 : 16)
        .padding(.bottom, 8)
    }

    private var pinnedRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: BrowserSpacing.tight) {
                ForEach(pinnedTabs) { tab in
                    Button {
                        activate(tab)
                    } label: {
                        HStack(spacing: BrowserSpacing.tight) {
                            if tab.privacyMode == .private {
                                Image(systemName: "eyeglasses")
                            } else if !tab.isHome {
                                SiteIconView(
                                    host: tab.displayHost,
                                    size: 16,
                                    faviconUrl: tab.faviconUrl.isEmpty ? nil : tab.faviconUrl,
                                    allowsThirdPartyLookup: tab.privacyMode != .private
                                )
                            }
                            Text(tab.privacyMode == .private ? "无痕标签" : (tab.displayHost.isEmpty ? tab.displayTitle : tab.displayHost))
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .padding(.horizontal, BrowserSpacing.row)
                        .frame(minHeight: 36)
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
            .padding(.horizontal, isRegularWidth ? 28 : 16)
        }
        .padding(.bottom, 6)
    }

    // MARK: - Mode 1: Horizontal App Switcher Card Deck

    private var deckCarousel: some View {
        GeometryReader { geo in
            let available = CGSize(
                width: geo.size.width,
                height: max(220, geo.size.height - keyboardInset)
            )
            let sizing = TabOverviewMetrics.deckCardSizing(
                availableSize: available,
                containerSize: overviewSize,
                isRegularWidth: isRegularWidth,
                headerAllowance: Self.cardHeaderAllowance
            )
            let bucket = Int((sizing.aspect * 100).rounded())
            let isMotionReduced = reduceMotion
            let fallbackViewportWidth = available.width

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: sizing.cardSpacing) {
                    ForEach(unpinnedTabs) { tab in
                        TabOverviewCardItem(
                            tab: tab,
                            cardWidth: sizing.cardWidth,
                            faceHeight: sizing.faceHeight,
                            cellHeight: sizing.cellHeight,
                            aspect: sizing.aspect,
                            aspectBucket: bucket,
                            cornerRadius: isRegularWidth ? 22 : 20,
                            isActive: tab.id == tabManager.activeTabId,
                            blurPreview: tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews,
                            homePreview: tab.id == homePreviewTabId ? homePreview : nil,
                            isDraggingThis: draggingTabID == tab.id,
                            isSwipeUpEnabled: draggingTabID == nil && menuTabID == nil,
                            isReorderEnabled: true,
                            onActivate: { activate(tab) },
                            onCommitClose: { commitCloseTab(id: tab.id) },
                            onLongPressBegan: { showDeckTabMenu(id: tab.id) },
                            onLongPressDragChanged: { _ in },
                            onLongPressEnded: {}
                        )
                        .id(tab.id)
                        .visualEffect { content, proxy in
                            let frame = proxy.frame(in: .scrollView(axis: .horizontal))
                            let viewportWidth = proxy.bounds(of: .scrollView(axis: .horizontal))?.width ?? fallbackViewportWidth
                            let distance = abs(frame.midX - viewportWidth / 2) / max(viewportWidth, 1)
                            let scale: CGFloat = isMotionReduced ? 1.0 : max(0.92, 1.0 - distance * 0.11)
                            let opacity: Double = isMotionReduced ? 1.0 : max(0.82, 1.0 - Double(distance) * 0.24)
                            return content
                                .scaleEffect(scale, anchor: .center)
                                .opacity(opacity)
                        }
                    }
                }
                .scrollTargetLayout()
                .frame(minHeight: available.height, alignment: .center)
                .padding(.horizontal, sizing.horizontalInset)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centeredDeckTabID, anchor: .center)
            .scrollClipDisabled()
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Color.clear.preference(key: TabGridAvailableSizeKey.self, value: available)
            }
            .onPreferenceChange(TabGridAvailableSizeKey.self) { size in
                canvasSize = size
            }
            .onAppear {
                scrollDeckToActiveTabIfNeeded()
            }
            .onChange(of: displaysPrivateTabs) { _, _ in
                scrollDeckToActiveTabIfNeeded()
            }
        }
        .padding(.bottom, keyboardInset)
    }

    private func scrollDeckToActiveTabIfNeeded() {
        guard !didScrollInitialDeck else { return }
        didScrollInitialDeck = true
        if unpinnedTabs.contains(where: { $0.id == tabManager.activeTabId }) {
            centeredDeckTabID = tabManager.activeTabId
        } else {
            centeredDeckTabID = unpinnedTabs.first?.id
        }
    }

    // MARK: - Mode 2: Adaptive Horizontal Grid (iPadOS / Multi-card)

    private var adaptiveHorizontalGrid: some View {
        GeometryReader { geo in
            let available = CGSize(
                width: geo.size.width,
                height: max(200, geo.size.height - keyboardInset)
            )
            let sizing = TabOverviewMetrics.adaptiveGridSizing(
                availableSize: available,
                containerSize: overviewSize,
                tabCount: max(1, unpinnedTabs.count),
                isRegularWidth: isRegularWidth,
                headerAllowance: Self.cardHeaderAllowance
            )
            let bucket = Int((sizing.aspect * 100).rounded())

            ScrollView(.horizontal, showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    TabOverviewHorizontalGridLayout(
                        rows: sizing.rows,
                        cellWidth: sizing.cardWidth,
                        cellHeight: sizing.cellHeight,
                        columnSpacing: sizing.columnSpacing,
                        rowSpacing: sizing.rowSpacing
                    ) {
                        ForEach(unpinnedTabs) { tab in
                            TabOverviewCardItem(
                                tab: tab,
                                cardWidth: sizing.cardWidth,
                                faceHeight: sizing.faceHeight,
                                cellHeight: sizing.cellHeight,
                                aspect: sizing.aspect,
                                aspectBucket: bucket,
                                cornerRadius: isRegularWidth ? 18 : 16,
                                isActive: tab.id == tabManager.activeTabId,
                                blurPreview: tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews,
                                homePreview: tab.id == homePreviewTabId ? homePreview : nil,
                                isDraggingThis: draggingTabID == tab.id,
                                isSwipeUpEnabled: draggingTabID == nil && menuTabID == nil,
                                isReorderEnabled: true,
                                onActivate: { activate(tab) },
                                onCommitClose: { commitCloseTab(id: tab.id) },
                                onLongPressBegan: { showTabMenu(id: tab.id) },
                                onLongPressDragChanged: { translation in
                                    handleGridLongPressDrag(tab, translation: translation)
                                },
                                onLongPressEnded: {
                                    if draggingTabID == tab.id {
                                        endTabDrag()
                                    }
                                }
                            )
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
                    .onPreferenceChange(TabGridFrameKey.self) { frame in
                        tabGridFrame = frame
                    }

                    Spacer(minLength: 0)
                }
                .frame(minHeight: available.height)
                .padding(.horizontal, sizing.horizontalInset)
            }
            .scrollDisabled(draggingTabID != nil)
            .scrollClipDisabled()
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Color.clear.preference(key: TabGridAvailableSizeKey.self, value: available)
            }
            .onPreferenceChange(TabGridAvailableSizeKey.self) { size in
                canvasSize = size
            }
        }
        .padding(.bottom, keyboardInset)
    }

    // MARK: - Edit Menu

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
                    commitCloseTab(id: anchor.tab.id)
                }
            )
            .position(x: anchor.position.x, y: anchor.position.y)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    private var tabMenuAnchor: (tab: BrowserTabState, position: CGPoint)? {
        guard let id = menuTabID,
              let tab = unpinnedTabs.first(where: { $0.id == id }),
              let index = unpinnedTabs.firstIndex(where: { $0.id == id }) else { return nil }

        let rowCount = tab.isHome || tab.url.isEmpty ? 2 : 3
        let menuSize = CGSize(width: 186, height: CGFloat(rowCount) * 44 + CGFloat(rowCount - 1) * 0.5)

        if activeLayoutMode == .deck {
            let x = overviewSize.width / 2
            let y = max(menuSize.height / 2 + 80, overviewSize.height * 0.5)
            return (tab, CGPoint(x: x, y: y))
        }

        guard let center = tabSlotCenter(at: index) else { return nil }
        let halfCardH = gridSizing.cellHeight / 2
        let gap: CGFloat = 10
        let halfMenu = menuSize.height / 2
        let above = center.y - halfCardH - halfMenu - gap
        let below = center.y + halfCardH + halfMenu + gap
        let top = halfMenu + 12
        let bottom = max(overviewSize.height - halfMenu - 12, top)
        let preferredY = above >= top ? above : below
        let y = min(max(preferredY, top), bottom)

        let halfWidth = menuSize.width / 2
        let left = max(gridSizing.horizontalInset + halfWidth, halfWidth + 8)
        let right = max(overviewSize.width - gridSizing.horizontalInset - halfWidth, left)
        let x = min(max(center.x, left), right)
        return (tab, CGPoint(x: x, y: y))
    }

    private func showDeckTabMenu(id: String) {
        showTabMenu(id: id)
    }

    private func showTabMenu(id: String) {
        guard unpinnedTabs.contains(where: { $0.id == id }) else { return }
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

    // MARK: - Floating Card Layer (Grid Reorder)

    @ViewBuilder
    private var floatingTabLayer: some View {
        if let id = draggingTabID,
           let tab = unpinnedTabs.first(where: { $0.id == id }) {
            TabCardFaceStack(
                tab: tab,
                aspect: gridSizing.aspect,
                aspectBucket: currentAspectBucket,
                cornerRadius: isRegularWidth ? 18 : 16,
                isActive: tab.id == tabManager.activeTabId,
                blurPreview: tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews,
                homePreview: tab.id == homePreviewTabId ? homePreview : nil,
                onHeaderTap: nil,
                onCloseTap: nil
            )
            .frame(width: tabDragStartSize.width, height: tabDragStartSize.height)
            .scaleEffect(reduceMotion ? 1 : 1.05)
            .shadow(color: Color.black.opacity(0.28), radius: 18, y: 8)
            .opacity(0.95)
            .allowsHitTesting(false)
            .position(
                x: tabDragStartCenter.x + tabDragTranslation.width,
                y: tabDragStartCenter.y + tabDragTranslation.height
            )
        }
    }

    // MARK: - Grid Slot Geometry & Drag Reordering

    private func tabSlotCenter(at index: Int) -> CGPoint? {
        guard tabGridFrame.width > 1 else { return nil }
        let sizing = gridSizing
        return TabOverviewMetrics.horizontalSlotCenter(
            at: index,
            count: unpinnedTabs.count,
            rows: sizing.rows,
            cellWidth: sizing.cardWidth,
            cellHeight: sizing.cellHeight,
            origin: tabGridFrame.origin,
            columnSpacing: sizing.columnSpacing,
            rowSpacing: sizing.rowSpacing
        )
    }

    private func tabSlotIndex(at point: CGPoint) -> Int? {
        guard tabGridFrame.width > 1 else { return nil }
        let sizing = gridSizing
        return TabOverviewMetrics.horizontalSlotIndex(
            at: point,
            count: unpinnedTabs.count,
            rows: sizing.rows,
            cellWidth: sizing.cardWidth,
            cellHeight: sizing.cellHeight,
            origin: tabGridFrame.origin,
            columnSpacing: sizing.columnSpacing,
            rowSpacing: sizing.rowSpacing
        )
    }

    private func handleGridLongPressDrag(_ tab: BrowserTabState, translation: CGSize) {
        if draggingTabID == nil {
            guard hypot(translation.width, translation.height) >= 12 else { return }
            beginTabDrag(tab)
            if draggingTabID == tab.id {
                closeTabMenu()
            }
        }
        guard draggingTabID == tab.id else { return }
        tabDragTranslation = translation
        let finger = CGPoint(
            x: tabDragStartCenter.x + translation.width,
            y: tabDragStartCenter.y + translation.height
        )
        moveTab(tab, at: finger)
    }

    private func beginTabDrag(_ tab: BrowserTabState) {
        guard draggingTabID == nil,
              let index = unpinnedTabs.firstIndex(where: { $0.id == tab.id }),
              let center = tabSlotCenter(at: index) else { return }
        tabDragStartCenter = center
        tabDragStartSize = CGSize(width: gridSizing.cardWidth, height: gridSizing.cellHeight)
        BrowserHaptics.lightImpact()
        draggingTabID = tab.id
    }

    private func moveTab(_ tab: BrowserTabState, at finger: CGPoint) {
        guard draggingTabID == tab.id, searchQuery.isEmpty else { return }
        guard let sourceSlot = unpinnedTabs.firstIndex(where: { $0.id == tab.id }),
              let targetSlot = tabSlotIndex(at: finger),
              targetSlot != sourceSlot,
              targetSlot < unpinnedTabs.count else { return }

        let targetTab = unpinnedTabs[targetSlot]
        guard let fromIndex = tabManager.tabs.firstIndex(where: { $0.id == tab.id }),
              let toIndex = tabManager.tabs.firstIndex(where: { $0.id == targetTab.id }) else { return }

        BrowserHaptics.selection()
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            tabManager.move(fromIndex: fromIndex, toIndex: toIndex)
        }
    }

    private func endTabDrag() {
        guard draggingTabID != nil else { return }
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            draggingTabID = nil
            tabDragTranslation = .zero
        }
    }

    // MARK: - Empty & Locked States

    private var emptyState: some View {
        VStack(spacing: BrowserSpacing.compact) {
            Spacer()
            if searchQuery.isEmpty {
                Image(systemName: "square.on.square")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(palette.secondaryText)
                Text("没有打开的标签页")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                Button("新建标签页") {
                    addTab()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(palette.accent, in: Capsule())
                .padding(.top, 6)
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

    private var pinnedOnlyHint: some View {
        VStack(spacing: 8) {
            Spacer()
            Text("所有标签页已固定在上方")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryText)
            Spacer()
        }
        .frame(maxWidth: .infinity)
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

    /// Smoothly removes a tab from the collection. Because the dismissed card
    /// owns its own off-screen state and never resets it, sibling cards glide
    /// into place with zero flicker.
    private func commitCloseTab(id: String) {
        let animation: Animation? = reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.34, dampingFraction: 0.86)
        withAnimation(animation) {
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

// MARK: - Per-Card Isolated Swipe-Up Dismiss Item (Zero Flicker)

private struct TabOverviewCardItem: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var tab: BrowserTabState
    var cardWidth: CGFloat
    var faceHeight: CGFloat
    var cellHeight: CGFloat
    var aspect: CGFloat
    var aspectBucket: Int
    var cornerRadius: CGFloat
    var isActive: Bool
    var blurPreview: Bool
    var homePreview: UIImage?
    var isDraggingThis: Bool
    var isSwipeUpEnabled: Bool
    var isReorderEnabled: Bool
    var onActivate: () -> Void
    var onCommitClose: () -> Void
    var onLongPressBegan: () -> Void
    var onLongPressDragChanged: (CGSize) -> Void
    var onLongPressEnded: () -> Void

    /// Owned per-card so dismissing NEVER resets back to 0 during `ForEach`
    /// removal (eliminating the flash-back flicker) and multiple cards can be
    /// flicked away consecutively like iOS App Switcher.
    @State private var dragY: CGFloat = 0
    @State private var isDismissing = false
    @State private var isArmed = false

    private var pullFraction: Double {
        min(1.0, Double(max(0, -dragY)) / Double(max(faceHeight * 0.72, 160)))
    }

    private var dismissScale: CGFloat {
        guard !reduceMotion else { return 1 }
        if isDismissing { return 0.86 }
        return 1.0 - CGFloat(pullFraction) * 0.08
    }

    private var dismissOpacity: Double {
        if isDraggingThis { return 0 }
        if isDismissing { return 0 }
        if pullFraction <= 0.25 { return 1.0 }
        let fade = (pullFraction - 0.25) / 0.75
        return max(0.25, 1.0 - fade * 0.75)
    }

    var body: some View {
        TabCardFaceStack(
            tab: tab,
            aspect: aspect,
            aspectBucket: aspectBucket,
            cornerRadius: cornerRadius,
            isActive: isActive,
            blurPreview: blurPreview,
            homePreview: homePreview,
            onHeaderTap: {
                guard !isDismissing else { return }
                onActivate()
            },
            onCloseTap: {
                dismissWithButtonAnimation()
            }
        )
        .overlay {
            // Sits over the card face; the header bar's close button lives
            // in the top header row outside this face overlay or above it.
            VStack(spacing: 0) {
                // Leave top header row (close button) untouched for direct SwiftUI taps,
                // while still allowing swipe-up / tap on the entire preview face below.
                Color.clear
                    .frame(height: 30)
                    .allowsHitTesting(false)

                TabCardGestureBridge(
                    isSwipeUpEnabled: isSwipeUpEnabled && !isDismissing,
                    isReorderEnabled: isReorderEnabled && !isDismissing,
                    onTap: {
                        guard !isDismissing else { return }
                        onActivate()
                    },
                    onUpwardChanged: { translationY, velocityY in
                        guard !isDismissing else { return }
                        if translationY <= 0 {
                            dragY = translationY
                        } else {
                            // Soft rubber-band when user pulls slightly back down
                            dragY = translationY * 0.16
                        }
                        let armed = TabOverviewMetrics.shouldCommitUpwardDismiss(
                            translationY: translationY,
                            velocityY: velocityY,
                            cardHeight: faceHeight
                        )
                        if armed != isArmed {
                            isArmed = armed
                            if armed {
                                BrowserHaptics.lightImpact()
                            }
                        }
                    },
                    onUpwardEnded: { translationY, velocityY in
                        guard !isDismissing else { return }
                        let shouldClose = TabOverviewMetrics.shouldCommitUpwardDismiss(
                            translationY: translationY,
                            velocityY: velocityY,
                            cardHeight: faceHeight
                        )
                        if shouldClose {
                            commitFlyOutDismiss(velocityY: velocityY)
                        } else {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                dragY = 0
                                isArmed = false
                            }
                        }
                    },
                    onUpwardCancelled: {
                        guard !isDismissing else { return }
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                            dragY = 0
                            isArmed = false
                        }
                    },
                    onLongPressBegan: onLongPressBegan,
                    onLongPressDragChanged: onLongPressDragChanged,
                    onLongPressEnded: onLongPressEnded
                )
            }
        }
        .frame(width: cardWidth, height: cellHeight)
        .offset(y: dragY)
        .scaleEffect(dismissScale, anchor: .center)
        .opacity(dismissOpacity)
        .zIndex((dragY < -2 || isDismissing) ? 20 : 0)
        // Crucial: when dismissed, the card is already offscreen at opacity 0;
        // `.identity` prevents SwiftUI from injecting a competing scale/fade snap.
        .transition(isDismissing ? .identity : .opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityHint("左右滑动切换标签页，向上轻扫关闭标签页")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityAction { onActivate() }
        .accessibilityAction(named: Text("关闭标签页")) {
            dismissWithButtonAnimation()
        }
    }

    private func commitFlyOutDismiss(velocityY: CGFloat) {
        guard !isDismissing else { return }
        BrowserHaptics.lightImpact()
        isDismissing = true
        isArmed = false

        if reduceMotion {
            onCommitClose()
            return
        }

        let duration = TabOverviewMetrics.dismissFlyOutDuration(velocityY: velocityY)
        let targetY = -(faceHeight + 340)
        withAnimation(.easeOut(duration: duration)) {
            dragY = targetY
        }
        // Trigger collection removal once the card has glided out of sight;
        // DO NOT reset `dragY` or `isDismissing` so the exiting view never flashes back.
        let removeDelay = max(0.11, duration * 0.78)
        DispatchQueue.main.asyncAfter(deadline: .now() + removeDelay) {
            onCommitClose()
        }
    }

    private func dismissWithButtonAnimation() {
        guard !isDismissing else { return }
        BrowserHaptics.lightImpact()
        isDismissing = true
        if reduceMotion {
            onCommitClose()
            return
        }
        withAnimation(.easeOut(duration: 0.17)) {
            dragY = -(faceHeight * 0.45 + 120)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            onCommitClose()
        }
    }
}

// MARK: - Refined App-Switcher Tab Card (Header Above Face)

private struct TabCardFaceStack: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var tab: BrowserTabState
    var aspect: CGFloat
    var aspectBucket: Int
    var cornerRadius: CGFloat
    var isActive: Bool
    var blurPreview: Bool
    var homePreview: UIImage?
    var onHeaderTap: (() -> Void)?
    var onCloseTap: (() -> Void)?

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
        VStack(spacing: 6) {
            // App-switcher header row above the preview card
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if tab.privacyMode == .private {
                        Image(systemName: "eyeglasses")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(BrowserFeedbackStyle.privateBadge)
                    } else if !tab.isHome {
                        SiteIconView(
                            host: tab.displayHost,
                            size: 16,
                            faviconUrl: tab.faviconUrl.isEmpty ? nil : tab.faviconUrl,
                            allowsThirdPartyLookup: true
                        )
                    } else {
                        Image(systemName: "house.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }

                    Text(tab.privacyMode == .private && blurPreview ? "无痕标签页" : tab.displayTitle)
                        .font(.caption.weight(isActive ? .semibold : .medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onHeaderTap?()
                }

                if let onCloseTap {
                    Button(action: onCloseTap) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(palette.controlFill.opacity(0.9), in: Circle())
                            .overlay {
                                Circle()
                                    .strokeBorder(palette.cardStroke, lineWidth: 0.5)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel("关闭 \(tab.displayTitle)")
                }
            }
            .frame(height: 28)
            .padding(.horizontal, 4)

            cardFace
                .shadow(
                    color: isActive
                        ? palette.accent.opacity(colorScheme == .dark ? 0.28 : 0.18)
                        : Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12),
                    radius: isActive ? 18 : 14,
                    y: isActive ? 8 : 6
                )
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
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    thumbnail
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .clipped()
                }
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(
                        isActive ? palette.accent : palette.cardStroke,
                        lineWidth: isActive ? 2.4 : 0.6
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
            config.snapshotWidth = 480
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

// MARK: - Horizontal Column-Major Grid Layout & Preference Keys

private struct TabOverviewHorizontalGridLayout: Layout {
    var rows: Int
    var cellWidth: CGFloat
    var cellHeight: CGFloat
    var columnSpacing: CGFloat
    var rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let count = subviews.count
        let rowCount = max(1, rows)
        guard count > 0 else { return .zero }
        let columns = (count + rowCount - 1) / rowCount
        let actualRows = min(count, rowCount)
        let width = CGFloat(columns) * cellWidth + CGFloat(max(0, columns - 1)) * max(0, columnSpacing)
        let height = CGFloat(actualRows) * cellHeight + CGFloat(max(0, actualRows - 1)) * max(0, rowSpacing)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rowCount = max(1, rows)
        let gapX = max(0, columnSpacing)
        let gapY = max(0, rowSpacing)
        for index in subviews.indices {
            let column = index / rowCount
            let row = index % rowCount
            subviews[index].place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(column) * (cellWidth + gapX) + cellWidth / 2,
                    y: bounds.minY + CGFloat(row) * (cellHeight + gapY) + cellHeight / 2
                ),
                anchor: .center,
                proposal: ProposedViewSize(width: cellWidth, height: cellHeight)
            )
        }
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

private struct TabGridAvailableSizeKey: PreferenceKey {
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

// MARK: - Overview Glass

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
            LinearGradient(
                colors: [
                    palette.surface,
                    palette.accent.opacity(isPrivate ? 0.14 : 0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 10) {
                Image(systemName: isPrivate ? "eyeglasses" : "house.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(isPrivate ? BrowserFeedbackStyle.privateBadge : palette.accent)
                    .frame(width: 52, height: 52)
                    .background(
                        (isPrivate ? BrowserFeedbackStyle.privateBadge : palette.accent).opacity(0.14),
                        in: Circle()
                    )
                Text(isPrivate ? "无痕主页" : "主页")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }
}
