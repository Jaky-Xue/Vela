//
//  TabsOverviewView.swift
//  Vela
//
//  Unified interactive mini-window App Switcher tab overview for iPhone & iPad:
//  - Silky horizontal card deck with peeking adjacent cards, centered snapping,
//    and subtle depth parallax via `.visualEffect`.
//  - Each centered card is a live, proportionally scaled `WKWebView` mini-window
//    supporting direct scrolling, link taps, video playback, back/forward,
//    reload/stop, and inline URL/search navigation without leaving the overview.
//  - Zero-flicker App Switcher swipe-up-to-close on top header, bottom mini
//    toolbar, and non-interactive card faces; no redundant top-right `X` button.
//  - Adjacent-card focus progression on close: removing a card glides smoothly
//    to its right-hand neighbour (or left-hand neighbour when closing the last).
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
    @State private var centeredDeckTabID: String? = nil
    @State private var didScrollInitialDeck = false
    @State private var editingURLTabID: String? = nil
    @Namespace private var modeAnimation
    @FocusState private var searchFieldFocused: Bool

    private static let tabDragSpace = "vela.tabs.overview.drag"
    private static let topHeaderHeight: CGFloat = 32
    private static let topHeaderSpacing: CGFloat = 6
    private static let bottomToolbarHeight: CGFloat = 46
    private static let cardChromeAllowance: CGFloat = topHeaderHeight + topHeaderSpacing + bottomToolbarHeight

    @State private var overviewSize: CGSize = .zero
    @State private var canvasSize: CGSize = .zero

    // Long-press floating edit menu state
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

    private var resolvedViewportSize: CGSize {
        if overviewSize.width > 1, overviewSize.height > 1 {
            return overviewSize
        }
        return CGSize(
            width: max(fallbackCanvasSize.width, 390),
            height: max(fallbackCanvasSize.height, 844)
        )
    }

    var body: some View {
        let _ = env.settings.appLanguage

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
            tabMenuLayer
        }
        .onChange(of: unpinnedTabs.map(\.id)) { oldIDs, newIDs in
            if let menuTabID, !newIDs.contains(menuTabID) {
                closeTabMenu()
            }
            if let editingURLTabID, !newIDs.contains(editingURLTabID) {
                self.editingURLTabID = nil
            }
            if let centered = centeredDeckTabID, !newIDs.contains(centered) {
                if let candidate = TabOverviewMetrics.nextCenteredTabID(afterClosing: centered, in: oldIDs),
                   newIDs.contains(candidate) {
                    centeredDeckTabID = candidate
                } else {
                    centeredDeckTabID = newIDs.first
                }
            }
        }
        .onChange(of: centeredDeckTabID) { oldID, newID in
            if let oldID, oldID != newID {
                tabManager.capturePreview(for: oldID)
                if editingURLTabID == oldID {
                    editingURLTabID = nil
                }
            }
        }
        .task(id: centeredDeckTabID) {
            await wakeCenteredColdTabIfNeeded()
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
            } else {
                deckCarousel
            }

            if !isRegularWidth && keyboardInset < 1 && editingURLTabID == nil {
                compactBottomDock
            }
        }
        .animation(BrowserMotion.layout(reduceMotion), value: isSearching)
    }

    // MARK: - Regular (iPad) Single-Row Header

    private var regularHeader: some View {
        ZStack {
            modePill

            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Text("标签页")
                        .font(.title2.bold())
                        .foregroundStyle(palette.primaryText)

                    Text(dockStatusLabel)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryText)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .overviewGlass(Capsule())
                }

                Spacer(minLength: 16)

                HStack(spacing: 8) {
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

            Button(action: finishOverview) {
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
        if let centered = centeredDeckTabID,
           let idx = unpinnedTabs.firstIndex(where: { $0.id == centered }) {
            return "\(idx + 1) / \(unpinnedTabs.count)"
        }
        return "1 / \(unpinnedTabs.count)"
    }

    // MARK: - Shared Header Controls

    private var searchToggleButton: some View {
        Button {
            closeTabMenu()
            editingURLTabID = nil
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
        Button(action: finishOverview) {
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
            editingURLTabID = nil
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
                title: String(localized: "普通", locale: AppLocalization.currentLocale),
                count: overviewTabCount(.regular),
                isActive: !displaysPrivateTabs
            ) {
                switchMode(to: false)
            }
            modeSegment(
                title: String(localized: "无痕", locale: AppLocalization.currentLocale),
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
        editingURLTabID = nil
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
                            Text(tab.privacyMode == .private
                                 ? String(localized: "无痕标签", locale: AppLocalization.currentLocale)
                                 : (tab.displayHost.isEmpty ? tab.displayTitle : tab.displayHost))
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
                                tabManager.closeTab(id: tab.id, preferAdjacent: true)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, isRegularWidth ? 28 : 16)
        }
        .padding(.bottom, 6)
    }

    // MARK: - Horizontal Mini-Window Card Deck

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
                headerAllowance: Self.cardChromeAllowance
            )
            let bucket = Int((sizing.aspect * 100).rounded())
            let isMotionReduced = reduceMotion
            let fallbackViewportWidth = available.width
            let activeCenteredID = centeredDeckTabID ?? unpinnedTabs.first?.id

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: sizing.cardSpacing) {
                    ForEach(unpinnedTabs) { tab in
                        let isCentered = tab.id == activeCenteredID
                        TabOverviewCardItem(
                            tab: tab,
                            cardWidth: sizing.cardWidth,
                            faceHeight: sizing.faceHeight,
                            cellHeight: sizing.cellHeight,
                            topHeaderHeight: Self.topHeaderHeight,
                            topHeaderSpacing: Self.topHeaderSpacing,
                            bottomToolbarHeight: Self.bottomToolbarHeight,
                            viewportSize: resolvedViewportSize,
                            aspectBucket: bucket,
                            cornerRadius: isRegularWidth ? 22 : 20,
                            isActive: tab.id == tabManager.activeTabId,
                            isCentered: isCentered,
                            blurPreview: tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews,
                            homePreview: tab.id == homePreviewTabId ? homePreview : nil,
                            isEditingURL: editingURLTabID == tab.id,
                            isSwipeUpEnabled: menuTabID == nil && editingURLTabID == nil,
                            isMenuOpen: menuTabID != nil,
                            onActivate: { activate(tab) },
                            onFocusCenter: { focusCard(id: tab.id) },
                            onCommitClose: { commitCloseTab(id: tab.id) },
                            onLongPressBegan: { showTabMenu(id: tab.id) },
                            onBeginEditingURL: {
                                closeTabMenu()
                                if !isCentered {
                                    focusCard(id: tab.id)
                                }
                                editingURLTabID = tab.id
                            },
                            onEndEditingURL: {
                                if editingURLTabID == tab.id {
                                    editingURLTabID = nil
                                }
                            },
                            onSubmitURL: { input in
                                submitMiniWindowURL(input, for: tab)
                            }
                        )
                        .id(tab.id)
                        .visualEffect { content, proxy in
                            let frame = proxy.frame(in: .scrollView(axis: .horizontal))
                            let viewportWidth = proxy.bounds(of: .scrollView(axis: .horizontal))?.width ?? fallbackViewportWidth
                            let distance = abs(frame.midX - viewportWidth / 2) / max(viewportWidth, 1)
                            let scale: CGFloat = isMotionReduced ? 1.0 : max(0.92, 1.0 - distance * 0.10)
                            let opacity: Double = isMotionReduced ? 1.0 : max(0.84, 1.0 - Double(distance) * 0.22)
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

    private func focusCard(id: String) {
        guard centeredDeckTabID != id else { return }
        withAnimation(BrowserMotion.layout(reduceMotion)) {
            centeredDeckTabID = id
        }
    }

    private func wakeCenteredColdTabIfNeeded() async {
        guard let targetID = centeredDeckTabID else { return }
        // 200 ms settle debounce so fast flinging across many tabs does not
        // trigger redundant WebKit loads.
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled, centeredDeckTabID == targetID else { return }
        guard let tab = unpinnedTabs.first(where: { $0.id == targetID }) else { return }
        guard !tab.isHome else { return }
        if tab.privacyMode == .private && env.settings.preferences.blurPrivateTabPreviews {
            return
        }
        if tabManager.webView(for: tab.id) == nil || tab.needsPageFetch {
            tabManager.wakeWebViewForMiniWindow(tabId: tab.id)
        }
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
              let tab = unpinnedTabs.first(where: { $0.id == id }) else { return nil }

        let rowCount = tab.isHome || tab.url.isEmpty ? 2 : 3
        let menuSize = CGSize(width: 186, height: CGFloat(rowCount) * 44 + CGFloat(rowCount - 1) * 0.5)
        let x = overviewSize.width / 2
        let y = max(menuSize.height / 2 + 80, overviewSize.height * 0.5)
        return (tab, CGPoint(x: x, y: y))
    }

    private func showTabMenu(id: String) {
        guard unpinnedTabs.contains(where: { $0.id == id }) else { return }
        editingURLTabID = nil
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
        editingURLTabID = nil
        tabManager.activateTab(id: tab.id)
        onClose()
    }

    /// Tapping "完成" enters whichever mini-window card is currently centered,
    /// matching the user's continuous browsing focus inside the overview.
    private func finishOverview() {
        closeTabMenu()
        editingURLTabID = nil
        if let centeredID = centeredDeckTabID,
           let centeredTab = unpinnedTabs.first(where: { $0.id == centeredID }) {
            tabManager.activateTab(id: centeredTab.id)
        } else if let first = unpinnedTabs.first {
            tabManager.activateTab(id: first.id)
        }
        onClose()
    }

    /// Smoothly removes a tab from the collection and advances focus to the
    /// adjacent card (right-hand neighbour first, falling back to left-hand
    /// neighbour when closing the rightmost card) instead of snapping back to
    /// the newest tab.
    private func commitCloseTab(id: String) {
        let orderedIDs = unpinnedTabs.map(\.id)
        let shouldUpdateCenter = centeredDeckTabID == id
        let nextCentered = shouldUpdateCenter
            ? TabOverviewMetrics.nextCenteredTabID(afterClosing: id, in: orderedIDs)
            : centeredDeckTabID

        if editingURLTabID == id {
            editingURLTabID = nil
        }

        let animation: Animation? = reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.34, dampingFraction: 0.86)
        withAnimation(animation) {
            tabManager.closeTab(id: id, preferAdjacent: true)
            if shouldUpdateCenter {
                centeredDeckTabID = nextCentered
            }
        }
    }

    private func submitMiniWindowURL(_ input: String, for tab: BrowserTabState) {
        let engine = env.settings.preferences.searchEngine.activeEngine
        editingURLTabID = nil

        switch BrowserUrlResolver.resolve(input: input, searchEngine: engine) {
        case let .navigate(url):
            loadMiniWindowURL(url, in: tab)

        case let .handOff(url):
            UIApplication.shared.open(url)

        case let .search(url):
            if !(env.settings.preferences.historyNotRetained ?? false) {
                try? env.searchHistory.record(
                    query: input,
                    searchEngineId: engine.id,
                    boundary: tab.dataBoundary
                )
            }
            loadMiniWindowURL(url, in: tab)

        case .rejected:
            break
        }
    }

    private func loadMiniWindowURL(_ url: URL, in tab: BrowserTabState) {
        if let scheme = url.scheme?.lowercased(),
           BrowserUrlResolver.externalSchemes.contains(scheme) {
            UIApplication.shared.open(url)
            return
        }
        tabManager.load(url: url, in: tab)
    }

    private func addTab() {
        closeTabMenu()
        editingURLTabID = nil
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

// MARK: - Per-Card Mini-Window Item (Live Web + Isolated Swipe-Up Dismiss)

private struct TabOverviewCardItem: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browserReduceTransparency) private var reduceTransparency

    var tab: BrowserTabState
    var cardWidth: CGFloat
    var faceHeight: CGFloat
    var cellHeight: CGFloat
    var topHeaderHeight: CGFloat
    var topHeaderSpacing: CGFloat
    var bottomToolbarHeight: CGFloat
    var viewportSize: CGSize
    var aspectBucket: Int
    var cornerRadius: CGFloat
    var isActive: Bool
    var isCentered: Bool
    var blurPreview: Bool
    var homePreview: UIImage?
    var isEditingURL: Bool
    var isSwipeUpEnabled: Bool
    var isMenuOpen: Bool
    var onActivate: () -> Void
    var onFocusCenter: () -> Void
    var onCommitClose: () -> Void
    var onLongPressBegan: () -> Void
    var onBeginEditingURL: () -> Void
    var onEndEditingURL: () -> Void
    var onSubmitURL: (String) -> Void

    /// Owned per-card so dismissing NEVER resets back to 0 during `ForEach`
    /// removal (eliminating the flash-back flicker) and multiple cards can be
    /// flicked away consecutively like iOS App Switcher.
    @State private var dragY: CGFloat = 0
    @State private var isDismissing = false
    @State private var isArmed = false
    @State private var snapshot: UIImage?
    @State private var urlDraft: String = ""
    @FocusState private var urlFieldFocused: Bool

    private struct SnapshotTaskKey: Equatable {
        var aspectBucket: Int
        var isLoading: Bool
        var url: String
    }

    private var liveWebView: WKWebView? {
        guard !tab.isHome, !blurPreview else { return nil }
        return env.tabManager.webView(for: tab.id)
    }

    private var isInteractiveWebFace: Bool {
        isCentered
            && liveWebView != nil
            && !tab.loadState.isFailure
            && !isEditingURL
            && !isMenuOpen
            && !isDismissing
    }

    private var resolvedSnapshot: UIImage? {
        snapshot ?? env.tabManager.cachedPreview(for: tab.id)
    }

    private var canGoBack: Bool {
        liveWebView?.canGoBack ?? tab.canGoBack
    }

    private var canGoForward: Bool {
        liveWebView?.canGoForward ?? tab.canGoForward
    }

    private var currentDisplayURL: String {
        if tab.isHome { return "" }
        return tab.pendingUrl.isEmpty ? tab.url : tab.pendingUrl
    }

    private var compactAddressLabel: String {
        if tab.isHome || currentDisplayURL.isEmpty {
            return String(localized: "搜索或输入网址", locale: AppLocalization.currentLocale)
        }
        if !tab.displayHost.isEmpty {
            return tab.displayHost
        }
        return tab.displayTitle
    }

    private var isSecureURL: Bool {
        currentDisplayURL.lowercased().hasPrefix("https://")
    }

    private var pullFraction: Double {
        min(1.0, Double(max(0, -dragY)) / Double(max(faceHeight * 0.72, 160)))
    }

    private var dismissScale: CGFloat {
        guard !reduceMotion else { return 1 }
        if isDismissing { return 0.86 }
        return 1.0 - CGFloat(pullFraction) * 0.08
    }

    private var dismissOpacity: Double {
        if isDismissing { return 0 }
        if pullFraction <= 0.25 { return 1.0 }
        let fade = (pullFraction - 0.25) / 0.75
        return max(0.25, 1.0 - fade * 0.75)
    }

    var body: some View {
        VStack(spacing: topHeaderSpacing) {
            topHeaderBar
            miniWindowShell
        }
        .frame(width: cardWidth, height: cellHeight, alignment: .top)
        .offset(y: dragY)
        .scaleEffect(dismissScale, anchor: .center)
        .opacity(dismissOpacity)
        .zIndex((dragY < -2 || isDismissing) ? 20 : 0)
        // Crucial: when dismissed, the card is already offscreen at opacity 0;
        // `.identity` prevents SwiftUI from injecting a competing scale/fade snap.
        .transition(isDismissing ? .identity : .opacity)
        .onChange(of: isEditingURL) { _, editing in
            if editing {
                urlDraft = currentDisplayURL
                DispatchQueue.main.async {
                    urlFieldFocused = true
                }
            } else {
                urlFieldFocused = false
            }
        }
        .onChange(of: urlFieldFocused) { _, focused in
            if !focused && isEditingURL {
                onEndEditingURL()
            }
        }
        .task(id: SnapshotTaskKey(aspectBucket: aspectBucket, isLoading: tab.isLoading, url: tab.url)) {
            guard !tab.isHome else { return }
            if snapshot == nil {
                snapshot = await env.tabManager.previewImage(for: tab.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAction(named: Text("展开全屏")) {
            onActivate()
        }
        .accessibilityAction(named: Text("关闭标签页")) {
            dismissWithAnimation()
        }
    }

    // MARK: - Top Window Header (No X button; Expand button on trailing side)

    private var topHeaderBar: some View {
        HStack(spacing: 7) {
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

                Text(tab.privacyMode == .private && blurPreview
                     ? String(localized: "无痕标签页", locale: AppLocalization.currentLocale)
                     : tab.displayTitle)
                    .font(.caption.weight(isCentered || isActive ? .semibold : .medium))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isDismissing else { return }
                onActivate()
            }

            Button {
                guard !isDismissing else { return }
                onActivate()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .frame(width: 28, height: 28)
                    .background(palette.controlFill.opacity(0.92), in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(palette.cardStroke, lineWidth: 0.5)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("展开全屏")
        }
        .frame(height: topHeaderHeight)
        .padding(.horizontal, 4)
        .background {
            CardChromeUpwardPanAttacher(
                isSwipeUpEnabled: isSwipeUpEnabled && !isDismissing,
                isLongPressEnabled: !isDismissing && !isEditingURL,
                onUpwardChanged: handleUpwardChanged,
                onUpwardEnded: handleUpwardEnded,
                onUpwardCancelled: handleUpwardCancelled,
                onLongPressBegan: onLongPressBegan
            )
        }
    }

    // MARK: - Mini-Window Shell (Live Web Face + Integrated Bottom Mini Toolbar)

    private var miniWindowShell: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isHighlighted = isCentered || isActive

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                webFaceContent
                    .frame(width: cardWidth, height: faceHeight)
                    .clipped()

                if tab.isLoading && !blurPreview {
                    loadingProgressHairline
                }

                if !isInteractiveWebFace {
                    TabCardGestureBridge(
                        isSwipeUpEnabled: isSwipeUpEnabled && !isDismissing,
                        isReorderEnabled: !isDismissing && !isEditingURL,
                        onTap: {
                            guard !isDismissing else { return }
                            if !isCentered {
                                onFocusCenter()
                            } else {
                                onActivate()
                            }
                        },
                        onUpwardChanged: handleUpwardChanged,
                        onUpwardEnded: handleUpwardEnded,
                        onUpwardCancelled: handleUpwardCancelled,
                        onLongPressBegan: onLongPressBegan,
                        onLongPressDragChanged: { _ in },
                        onLongPressEnded: {}
                    )
                }
            }
            .frame(width: cardWidth, height: faceHeight)

            Divider()
                .overlay(palette.separator.opacity(0.55))

            miniBrowserBottomBar
        }
        .frame(width: cardWidth, height: faceHeight + bottomToolbarHeight)
        .background(palette.card)
        .clipShape(shape)
        .overlay {
            shape
                .strokeBorder(
                    isHighlighted ? palette.accent : palette.cardStroke,
                    lineWidth: isHighlighted ? 2.0 : 0.6
                )
                .allowsHitTesting(false)
        }
        .shadow(
            color: isHighlighted
                ? palette.accent.opacity(colorScheme == .dark ? 0.28 : 0.18)
                : Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12),
            radius: isHighlighted ? 18 : 14,
            y: isHighlighted ? 8 : 6
        )
    }

    @ViewBuilder
    private var webFaceContent: some View {
        if let webView = liveWebView {
            if tab.loadState.isFailure, let failure = tab.lastFailure {
                miniWindowErrorFace(failure: failure)
            } else {
                MiniWindowWebViewHost(
                    webView: webView,
                    viewportSize: viewportSize,
                    pageColor: Color(cssColor: tab.pageBackground) ?? palette.surface,
                    isInteractive: isInteractiveWebFace,
                    onProgress: { progress in
                        env.tabManager.updateProgress(progress, id: tab.id)
                    }
                )
            }
        } else {
            staticThumbnailFace
        }
    }

    private func miniWindowErrorFace(failure: TabNavigationFailure) -> some View {
        VStack(spacing: 10) {
            Spacer(minLength: 12)
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            Text(failure.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .multilineTextAlignment(.center)
            if !failure.detail.isEmpty {
                Text(failure.detail)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            Button {
                _ = env.tabManager.reload(tab: tab)
            } label: {
                Text("重试")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface)
    }

    @ViewBuilder
    private var staticThumbnailFace: some View {
        let currentSnapshot = resolvedSnapshot
        ZStack {
            if !tab.isHome, let currentSnapshot {
                Image(uiImage: currentSnapshot)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: blurPreview ? Self.previewBlurRadius : (tab.isLoading ? 8 : 0))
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

            if blurPreview {
                VStack(spacing: 8) {
                    Image(systemName: "eyeglasses")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(BrowserFeedbackStyle.privateBadge)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                    Text("无痕标签页")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: currentSnapshot != nil)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: tab.isLoading)
    }

    private var loadingProgressHairline: some View {
        GeometryReader { geo in
            let clamped = max(0.06, min(1.0, tab.estimatedProgress))
            Rectangle()
                .fill(palette.accent)
                .frame(width: geo.size.width * clamped, height: 2.2)
                .animation(.easeOut(duration: 0.18), value: clamped)
        }
        .frame(height: 2.2)
        .allowsHitTesting(false)
    }

    // MARK: - Bottom Mini-Browser Toolbar (Back / Forward / Inline URL / Reload + Swipe-Up Zone)

    private var miniBrowserBottomBar: some View {
        VStack(spacing: 3) {
            Capsule()
                .fill(palette.secondaryText.opacity(0.28))
                .frame(width: 28, height: 3)
                .padding(.top, 4)

            if isEditingURL {
                inlineURLEditorRow
            } else {
                miniToolbarControlsRow
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 5)
        .frame(width: cardWidth, height: bottomToolbarHeight)
        .background {
            if reduceTransparency {
                palette.card
            } else {
                Rectangle().fill(.ultraThinMaterial)
                palette.card.opacity(0.45)
            }
        }
        .background {
            CardChromeUpwardPanAttacher(
                isSwipeUpEnabled: isSwipeUpEnabled && !isDismissing && !isEditingURL,
                isLongPressEnabled: false,
                onUpwardChanged: handleUpwardChanged,
                onUpwardEnded: handleUpwardEnded,
                onUpwardCancelled: handleUpwardCancelled
            )
        }
    }

    private var miniToolbarControlsRow: some View {
        HStack(spacing: 4) {
            miniNavButton(
                symbol: "chevron.left",
                enabled: canGoBack,
                label: String(localized: "后退", locale: AppLocalization.currentLocale)
            ) {
                liveWebView?.goBack()
            }

            miniNavButton(
                symbol: "chevron.right",
                enabled: canGoForward,
                label: String(localized: "前进", locale: AppLocalization.currentLocale)
            ) {
                liveWebView?.goForward()
            }

            Button {
                guard !isDismissing else { return }
                onBeginEditingURL()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.isHome || currentDisplayURL.isEmpty
                          ? "magnifyingglass"
                          : (isSecureURL ? "lock.fill" : "globe"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)

                    Text(compactAddressLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tab.isHome ? palette.secondaryText : palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(palette.controlFill.opacity(0.85), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(palette.cardStroke.opacity(0.7), lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索或输入网址")

            miniNavButton(
                symbol: tab.isLoading ? "xmark" : "arrow.clockwise",
                enabled: !tab.isHome,
                label: tab.isLoading
                    ? String(localized: "停止", locale: AppLocalization.currentLocale)
                    : String(localized: "刷新", locale: AppLocalization.currentLocale)
            ) {
                if tab.isLoading {
                    env.tabManager.stopLoading(tab: tab)
                } else {
                    _ = env.tabManager.reload(tab: tab)
                }
            }
        }
    }

    private var inlineURLEditorRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)

                TextField("搜索或输入网址", text: $urlDraft)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .focused($urlFieldFocused)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        let submitted = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        urlFieldFocused = false
                        if !submitted.isEmpty {
                            onSubmitURL(submitted)
                        } else {
                            onEndEditingURL()
                        }
                    }

                if !urlDraft.isEmpty {
                    Button {
                        urlDraft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(palette.controlFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(palette.accent.opacity(0.75), lineWidth: 1)
            }

            Button {
                urlFieldFocused = false
                onEndEditingURL()
            } label: {
                Text("取消")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)
        }
    }

    private func miniNavButton(
        symbol: String,
        enabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            guard !isDismissing, enabled else { return }
            BrowserHaptics.lightImpact()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? palette.primaryText : palette.secondaryText.opacity(0.35))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: - Upward Swipe-to-Dismiss Physics

    private func handleUpwardChanged(_ translationY: CGFloat, _ velocityY: CGFloat) {
        guard !isDismissing else { return }
        if translationY <= 0 {
            dragY = translationY
        } else {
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
    }

    private func handleUpwardEnded(_ translationY: CGFloat, _ velocityY: CGFloat) {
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
    }

    private func handleUpwardCancelled() {
        guard !isDismissing else { return }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
            dragY = 0
            isArmed = false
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
        let removeDelay = max(0.11, duration * 0.78)
        DispatchQueue.main.asyncAfter(deadline: .now() + removeDelay) {
            onCommitClose()
        }
    }

    private func dismissWithAnimation() {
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

    static let previewBlurRadius: CGFloat = 30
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
                tab.pinned
                    ? String(localized: "取消固定", locale: AppLocalization.currentLocale)
                    : String(localized: "固定标签页", locale: AppLocalization.currentLocale),
                tab.pinned ? "pin.slash" : "pin",
                action: onTogglePin
            )
            if let onCopyLink {
                hairline
                row(String(localized: "复制链接", locale: AppLocalization.currentLocale), "doc.on.doc", action: onCopyLink)
            }
            hairline
            row(String(localized: "关闭标签页", locale: AppLocalization.currentLocale), "trash", tint: .red, action: onCloseTab)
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

// MARK: - Preference Keys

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
                Text(errorMessage ?? String(localized: "验证后可查看无痕标签页。", locale: AppLocalization.currentLocale))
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
                        Text(isVerifying
                             ? String(localized: "验证中…", locale: AppLocalization.currentLocale)
                             : String(localized: "解锁", locale: AppLocalization.currentLocale))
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

        switch await env.requestPrivateAccess(reason: String(localized: "查看无痕标签页", locale: AppLocalization.currentLocale)) {
        case .granted:
            errorMessage = nil
            onUnlock()
        case .unavailable:
            errorMessage = String(localized: "此设备未设置密码或生物识别，无法验证身份。", locale: AppLocalization.currentLocale)
        case .cancelled:
            errorMessage = String(localized: "验证已取消。可以重试，或退出无痕标签页。", locale: AppLocalization.currentLocale)
        case .failed:
            errorMessage = String(localized: "验证未通过。", locale: AppLocalization.currentLocale)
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
                Text(isPrivate
                     ? String(localized: "无痕主页", locale: AppLocalization.currentLocale)
                     : String(localized: "主页", locale: AppLocalization.currentLocale))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }
}
