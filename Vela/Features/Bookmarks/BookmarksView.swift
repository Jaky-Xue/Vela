//
//  BookmarksView.swift
//  Vela
//
//  The bookmark manager.
//
//  Two roots, one list. A folder opens in place rather than pushing a screen,
//  which is what keeps the toolbar counts meaningful at every depth.
//
//  Inside a folder a bookmark can be sorted with a long press and drag, the
//  same gesture the home shelf and the menu grid use. The 排序 button remains
//  for the system's own editing controls; the drag is the direct path.
//

//  Folders and sites share one title hierarchy, with a separate mark for folders.

import SwiftUI
import UIKit

struct BookmarksView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    var onClose: () -> Void

    @State private var listEditMode: EditMode = .inactive
    @State private var path: [String] = []
    @State private var searchText = ""
    @GestureState private var heldNodeID: String?
    @State private var menuNodeID: String?
    @State private var listSize: CGSize = .zero
    @State private var editingNode: BookmarkNode?
    @State private var showingNewFolder = false
    @State private var newFolderName = ""
    @State private var nodeToDelete: BookmarkNode?
    /// Whether the current folder's contents are unfolded. A `@AppStorage`
    /// value rather than `@State`, so the choice survives leaving the screen,
    /// which is what makes it a preference rather than an accident.
    @AppStorage("org.vela.browser.bookmarks-contents-expanded") private var contentsExpanded = true

    // MARK: - Dragging

    private static let listSpace = "org.vela.browser.bookmarks-list"

    /// The row under the finger, once a long press has lifted it.
    @State private var draggingId: String?
    /// The order the list is showing while a row is carried. Nil when the list
    /// is drawn straight from the store.
    @State private var dragOrder: [String]?
    /// Every visible row's frame, in the list's own space. A reference box
    /// rather than `@State`: rows measure themselves on every scroll frame, and
    /// publishing that dictionary would rebuild the list at the scroll rate.
    @State private var dragRects = BookmarkDragRectStore()
    @State private var dragOrigin: CGRect?
    @State private var dragFolderId: String?
    @State private var dragOffset: CGFloat = 0
    /// A long press that moved is a drag, never a tap; the release that ended
    /// it must not open the bookmark.
    @State private var suppressTap = false

    private var bookmarks: BookmarkService { env.bookmarks }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The folder currently being browsed, or nil at a root.
    private var currentFolderId: String? {
        path.last
    }

    private var currentItems: [BookmarkTreeItem] {
        if isSearching {
            return bookmarks.search(searchText).map {
                BookmarkTreeItem(node: $0, position: 0)
            }
        }
        guard let folderId = currentFolderId else {
            return [bookmarks.toolbarTree, bookmarks.otherTree].compactMap { $0 }
        }
        return bookmarks.children(of: folderId)
    }

    /// The list as it is drawn. While a row is carried, the local order wins so
    /// the list can reflow under the finger before the order is persisted.
    private var displayItems: [BookmarkTreeItem] {
        guard let order = dragOrder else { return currentItems }
        let byId = Dictionary(uniqueKeysWithValues: currentItems.map { ($0.id, $0) })
        let known = Set(order)
        return order.compactMap { byId[$0] } + currentItems.filter { !known.contains($0.id) }
    }

    /// Sorting is a folder's job. At the two roots the rows are the roots
    /// themselves, and in a search result the order is not the folder's.
    private var canDrag: Bool {
        !isSearching
            && currentFolderId != nil
            && listEditMode != .active
    }

    /// Whether manual drag-reorder is available in the current folder.
    private var canManualReorder: Bool {
        !isSearching && currentFolderId != nil && currentItems.count >= 2
    }

    /// Whether there are at least two items in the current folder (or in either
    /// root when viewing the top level) that can be sorted.
    private var canSortCurrentScope: Bool {
        guard !isSearching else { return false }
        if currentFolderId != nil {
            return currentItems.count >= 2
        }
        let toolbarCount = bookmarks.toolbarRootNodeId.map { bookmarks.children(of: $0).count } ?? 0
        let otherCount = bookmarks.otherRootNodeId.map { bookmarks.children(of: $0).count } ?? 0
        return toolbarCount >= 2 || otherCount >= 2
    }

    private var currentTitle: String {
        guard let folderId = currentFolderId else { return "书签" }
        return bookmarks.allBookmarks.first { $0.id == folderId }?.title ?? "书签"
    }

    var body: some View {
        let items = displayItems
        return List {
            if items.isEmpty {
                EmptyState(
                    systemImage: "bookmark",
                    title: isSearching ? String(localized: "没有匹配的书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "还没有书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale),
                    message: isSearching
                        ? "换个关键词试试。"
                        : "点菜单里的「添加到书签」即可保存。"
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    // Search results show regardless of the fold: the fold is
                    // the folder view's control, and hiding rows a search just
                    // found is a list that answers a question with nothing.
                    if isSearching || contentsExpanded || currentFolderId == nil {
                        ForEach(items) { item in
                            row(for: item)
                        }
                        .onDelete(perform: deleteItems)
                        .onMove(perform: moveItems)
                        .deleteDisabled(currentFolderId == nil)
                        .moveDisabled(isSearching || currentFolderId == nil)
                    }
                } header: {
                    contentsHeader(count: items.count)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSeparator(.hidden)
        .scrollContentBackground(.hidden)
        .toolbarBackground(.hidden, for: .navigationBar)
        .searchable(text: $searchText, prompt: "搜索书签")
        .navigationTitle(isSearching ? String(localized: "搜索结果", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : currentTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !path.isEmpty, !isSearching {
                    Button {
                        path.removeLast()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                } else {
                    Button("完成", action: onClose)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if listEditMode == .active {
                    Button("完成") {
                        withAnimation {
                            listEditMode = .inactive
                        }
                    }
                    .fontWeight(.semibold)
                } else {
                    Menu {
                        if canManualReorder {
                            Button("手动拖动排序", systemImage: "line.3.horizontal") {
                                contentsExpanded = true
                                withAnimation {
                                    listEditMode = .active
                                }
                            }
                            Divider()
                        }
                        Button("按名称 (A → Z)", systemImage: "textformat.abc") {
                            applySort(.nameAscending)
                        }
                        Button("按名称 (Z → A)", systemImage: "arrow.up.arrow.down") {
                            applySort(.nameDescending)
                        }
                        Button("按最新添加", systemImage: "clock.arrow.circlepath") {
                            applySort(.newestFirst)
                        }
                        Button("按最早添加", systemImage: "clock") {
                            applySort(.oldestFirst)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("排序")
                    .disabled(!canSortCurrentScope)
                }

                Menu {
                    if let folderId = currentFolderId {
                        Button("新建文件夹", systemImage: "folder.badge.plus") {
                            newFolderName = ""
                            showingNewFolder = true
                        }
                        Button("清空此文件夹", systemImage: "trash", role: .destructive) {
                            bookmarks.reorder(parentNodeId: folderId, orderedChildIds: [])
                            for item in currentItems {
                                bookmarks.removeNode(id: item.node.id)
                            }
                        }
                    }
                    Divider()
                    Button("清空书签栏", systemImage: "trash", role: .destructive) {
                        bookmarks.clearRoot(.toolbar)
                    }
                    Button("清空其他书签", systemImage: "trash", role: .destructive) {
                        bookmarks.clearRoot(.other)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .environment(\.editMode, $listEditMode)
        .onChange(of: path) { _, _ in
            closeBookmarkMenu()
            if listEditMode != .inactive { listEditMode = .inactive }
        }
        .onChange(of: searchText) { _, _ in
            closeBookmarkMenu()
            if listEditMode != .inactive { listEditMode = .inactive }
        }
        .onChange(of: heldNodeID) { previous, current in
            if let current, draggingId == nil {
                showBookmarkMenu(id: current)
            } else if current == nil, let previous {
                if draggingId == previous {
                    endDragging()
                } else {
                    DispatchQueue.main.async { suppressTap = false }
                }
            }
        }
        .onChange(of: displayItems.map(\.id)) { _, ids in
            if let menuNodeID, !ids.contains(menuNodeID) {
                closeBookmarkMenu()
            }
        }
        .coordinateSpace(name: Self.listSpace)
        .scrollDisabled(draggingId != nil)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: BookmarkListSizeKey.self, value: proxy.size)
            }
        }
        .onPreferenceChange(BookmarkListSizeKey.self) { listSize = $0 }
        .onPreferenceChange(BookmarkRowRectsKey.self) { dragRects.values = $0 }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                bookmarkMenuLayer
                    .allowsHitTesting(heldNodeID == nil)
                floatingRow
            }
        }
        .alert("新建文件夹", isPresented: $showingNewFolder) {
            TextField("名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                bookmarks.addFolder(title: name, parentNodeId: currentFolderId)
            }
        }
        .alert(
            "删除「\(nodeToDelete?.title ?? "")」？",
            isPresented: Binding(
                get: { nodeToDelete != nil },
                set: { if !$0 { nodeToDelete = nil } }
            )
        ) {
            Button("取消", role: .cancel) { nodeToDelete = nil }
            Button("删除", role: .destructive) {
                if let node = nodeToDelete { bookmarks.removeNode(id: node.id) }
                nodeToDelete = nil
            }
        } message: {
            if nodeToDelete?.isFolder == true {
                Text("文件夹里的内容会一起删除。")
            }
        }
        .sheet(item: $editingNode) { node in
            BookmarkEditSheet(node: node) { title, url in
                bookmarks.rename(id: node.id, title: title)
                if let url, url != node.url {
                    bookmarks.updateUrl(id: node.id, url: url)
                }
            }
            .presentationSizing(.page)
        }
    }

    // MARK: - Rows

    /// The section header.
    ///
    /// Inside a folder the header folds the contents away, which is the case
    /// that matters: a folder is the only place this list can run long. At a
    /// root it is a plain label, because the list *is* the two roots and folding
    /// it would hide the only two rows there are.
    @ViewBuilder
    private func contentsHeader(count: Int) -> some View {
        if currentFolderId == nil && !isSearching {
            Text("书签")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .textCase(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            CollapsibleSectionHeader(
                title: isSearching ? String(localized: "搜索结果", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : currentTitle,
                count: count,
                isExpanded: contentsExpanded,
                onToggle: {
                    withAnimation(BrowserMotion.hint(reduceMotion)) { contentsExpanded.toggle() }
                }
            )
            .textCase(nil)
        }
    }

    @ViewBuilder
    private func row(for item: BookmarkTreeItem) -> some View {
        let node = item.node
        Button {
            // The release that ended a drag is not a tap.
            if suppressTap {
                suppressTap = false
                return
            }
            guard draggingId == nil, heldNodeID == nil, menuNodeID == nil else { return }
            if node.isFolder {
                path.append(node.id)
            } else if let url = Self.resolvedUrl(node.url) {
                openInBrowser(url)
            }
        } label: {
            BrowserListRow(
                title: node.title,
                subtitle: node.isFolder ? "\(item.descendantCount) 项" : node.displayHost
            ) {
                nodeIcon(node)
            } trailing: {
                EmptyView()
            }
            .padding(.horizontal, BrowserSpacing.compact)
            .background(palette.controlFill, in: RoundedRectangle(cornerRadius: BrowserRadius.field, style: .continuous))
        }
        .buttonStyle(BookmarkGlassButtonStyle())
        .simultaneousGesture(dragGesture(for: item), including: listEditMode == .active ? .subviews : .all)
        .accessibilityAction(named: Text("书签操作")) { showBookmarkMenu(id: node.id) }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .opacity(draggingId == node.id ? 0 : 1)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BookmarkRowRectsKey.self,
                    value: [node.id: proxy.frame(in: .named(Self.listSpace))]
                )
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                nodeToDelete = node
            } label: {
                Label("删除", systemImage: "trash")
            }
            if !node.isFolder {
                Button {
                    editingNode = node
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .tint(.orange)
            }
        }
        .accessibilityHint(canDrag ? String(localized: "长按显示书签操作，继续移动可排序", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "长按显示书签操作", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
    }

    private func nodeIcon(_ node: BookmarkNode) -> some View {
        Group {
            if node.isFolder {
                Image(systemName: "folder.fill")
                    .font(.system(size: BrowserControlSize.inlineSymbol))
                    .foregroundStyle(palette.accent)
                    .frame(width: BrowserControlSize.iconTile, height: BrowserControlSize.iconTile)
            } else {
                SiteIconView(host: node.displayHost, size: BrowserControlSize.iconTile)
            }
        }
    }

    /// The carried row, drawn at the finger while its slot stays open.
    @ViewBuilder
    private var floatingRow: some View {
        if let id = draggingId,
           let item = displayItems.first(where: { $0.id == id }),
           let rect = dragOrigin {
            let node = item.node
            BrowserListRow(
                title: node.title,
                subtitle: node.isFolder ? "\(item.descendantCount) 项" : node.displayHost
            ) {
                nodeIcon(node)
            } trailing: {
                EmptyView()
            }
            .padding(.horizontal, BrowserSpacing.compact)
            .background(palette.controlFill, in: RoundedRectangle(cornerRadius: BrowserRadius.field, style: .continuous))
            .frame(width: rect.width)
            .scaleEffect(reduceMotion ? 1 : 1.03)
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .position(x: rect.midX, y: rect.midY + dragOffset)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Edit menu (matches NewTabHomeView's hold-to-show floating menu)

    @ViewBuilder
    private var bookmarkMenuLayer: some View {
        if let id = menuNodeID,
           let item = displayItems.first(where: { $0.id == id }),
           let rect = dragRects.values[id] {
            let node = item.node
            let rowCount = node.isFolder ? 2 : 4
            let menuWidth: CGFloat = 186
            let menuHeight = CGFloat(rowCount) * 44 + CGFloat(rowCount - 1) * 0.5
            let gap: CGFloat = 8
            let halfMenuH = menuHeight / 2
            let above = rect.minY - halfMenuH - gap
            let below = rect.maxY + halfMenuH + gap
            let top = halfMenuH + 12
            let bottom = max(listSize.height - halfMenuH - 12, top)
            let preferredY = below <= bottom ? below : above
            let anchorY = min(max(preferredY, top), bottom)
            let halfMenuW = menuWidth / 2
            let left = halfMenuW + 16
            let right = max(listSize.width - halfMenuW - 16, left)
            let anchorX = min(max(rect.midX, left), right)

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { closeBookmarkMenu() }

            BookmarkRowActionMenu(
                node: node,
                onOpenInNewTab: node.isFolder ? nil : {
                    closeBookmarkMenu()
                    guard let url = Self.resolvedUrl(node.url) else { return }
                    env.tabManager.openTab(
                        url: url,
                        openSource: .bookmark,
                        activate: false
                    )
                },
                onCopyUrl: node.isFolder ? nil : {
                    UIPasteboard.general.string = node.url
                    BrowserHaptics.lightImpact()
                    closeBookmarkMenu()
                },
                onEdit: {
                    closeBookmarkMenu()
                    editingNode = node
                },
                onDelete: {
                    closeBookmarkMenu()
                    nodeToDelete = node
                }
            )
            .position(x: anchorX, y: anchorY)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    private func showBookmarkMenu(id: String) {
        guard displayItems.contains(where: { $0.id == id }) else { return }
        suppressTap = true
        BrowserHaptics.lightImpact()
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuNodeID = id
        }
    }

    private func closeBookmarkMenu() {
        guard menuNodeID != nil else { return }
        withAnimation(BrowserMotion.jelly(reduceMotion)) {
            menuNodeID = nil
        }
    }

    // MARK: - Dragging a row

    /// A long press shows the edit menu immediately without lifting the finger;
    /// moving >= 12pt hides the menu and lifts the row for drag-reordering.
    private func dragGesture(for item: BookmarkTreeItem) -> some Gesture {
        LongPressGesture(minimumDuration: 0.22, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.listSpace)))
            .updating($heldNodeID) { value, held, _ in
                if case .second(true, _) = value { held = item.node.id }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                suppressTap = true
                guard let drag else { return }
                if draggingId == nil {
                    guard canDrag, hypot(drag.translation.width, drag.translation.height) >= 12 else { return }
                    beginDragging(item)
                    if draggingId == item.node.id {
                        closeBookmarkMenu()
                    }
                }
                guard draggingId == item.node.id else { return }
                dragOffset = drag.translation.height
                moveDragged(item, fingerY: drag.location.y)
            }
            .onEnded { _ in
                if draggingId != nil {
                    endDragging()
                }
            }
    }

    private func beginDragging(_ item: BookmarkTreeItem) {
        guard canDrag, draggingId == nil, let folderId = currentFolderId,
              let rect = dragRects.values[item.id] else { return }
        dragOrigin = rect
        dragFolderId = folderId
        draggingId = item.node.id
        dragOrder = currentItems.map(\.id)
        dragOffset = 0
        suppressTap = true
        BrowserHaptics.lightImpact()
    }

    private func moveDragged(_ item: BookmarkTreeItem, fingerY: CGFloat) {
        guard let order = dragOrder else { return }
        let id = item.node.id
        var next = order.filter { $0 != id }
        // Only visible rows have a measured frame. Anchoring the move to one
        // of them keeps the operation correct when the folder runs past the
        // bottom of the screen and the list has nothing to compare against.
        let measured = next.filter { dragRects.values[$0] != nil }
        guard !measured.isEmpty else { return }
        if let anchor = measured.first(where: { dragRects.values[$0]!.midY > fingerY }),
           let index = next.firstIndex(of: anchor) {
            next.insert(id, at: index)
        } else if let anchor = measured.last,
                  let index = next.firstIndex(of: anchor) {
            next.insert(id, at: index + 1)
        } else {
            return
        }
        guard next != order else { return }
        BrowserHaptics.selection()
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            dragOrder = next
        }
    }

    private func endDragging() {
        guard draggingId != nil else { return }
        if let folderId = dragFolderId, folderId == currentFolderId, !isSearching,
           let order = dragOrder, order != currentItems.map(\.id) {
            bookmarks.reorder(parentNodeId: folderId, orderedChildIds: order)
        }
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            draggingId = nil
            dragOrder = nil
            dragOrigin = nil
            dragFolderId = nil
            dragOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            suppressTap = false
        }
    }

    // MARK: - Actions

    private func openInBrowser(_ url: URL) {
        guard let tab = env.tabManager.activeTab else { return }
        env.tabManager.load(url: url, in: tab)
        onClose()
    }

    /// The address a stored bookmark opens, repaired when it does not parse
    /// as stored. The one shared repair lives on `BrowserUrlResolver`; this
    /// is the bookmark rows' name for it.
    static func resolvedUrl(_ raw: String?) -> URL? {
        BrowserUrlResolver.storedUrl(raw)
    }

    private func deleteItems(at offsets: IndexSet) {
        // The offsets are row positions the list snapshotted; `currentItems`
        // is recomputed on every access, and a search that landed between the
        // swipe and the callback would answer those positions with different
        // rows. Resolving against the list as it stands and dropping any
        // offset it no longer answers keeps the delete on the row the user
        // swiped — an unguarded index here is both a wrong-row deletion and
        // an out-of-range crash waiting on a fast typist.
        let items = currentItems
        for index in offsets where items.indices.contains(index) {
            bookmarks.removeNode(id: items[index].node.id)
        }
    }

    /// Drag-reorder inside the current folder.
    ///
    /// SwiftUI's own edit-mode move writes the same order the long-press drag
    /// does; both go through the repository so the database stays dense.
    private func moveItems(from source: IndexSet, to destination: Int) {
        guard !isSearching, let folderId = currentFolderId else { return }
        var items = currentItems
        items.move(fromOffsets: source, toOffset: destination)
        bookmarks.reorder(
            parentNodeId: folderId,
            orderedChildIds: items.map(\.node.id)
        )
    }

    private func applySort(_ order: BookmarkSortOrder) {
        BrowserHaptics.selection()
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            bookmarks.sortChildren(of: currentFolderId, by: order)
        }
    }
}

/// Every visible row's frame in the manager's own coordinate space.
private struct BookmarkRowRectsKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct BookmarkListSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct BookmarkRowActionMenu: View {
    @Environment(\.browserPalette) private var palette

    var node: BookmarkNode
    var onOpenInNewTab: (() -> Void)?
    var onCopyUrl: (() -> Void)?
    var onEdit: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let onOpenInNewTab {
                row("在新标签页打开", "plus.square.on.square", action: onOpenInNewTab)
                hairline
            }
            if let onCopyUrl {
                row("拷贝网址", "doc.on.doc", action: onCopyUrl)
                hairline
            }
            row("编辑", "pencil", action: onEdit)
            hairline
            row("删除", "trash", tint: .red, action: onDelete)
        }
        .frame(width: 186)
        .browserCard(radius: 14, elevation: .floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(node.title.isEmpty ? node.displayHost : node.title)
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

/// Holds the measured row frames without publishing them as view state.
private final class BookmarkDragRectStore {
    var values: [String: CGRect] = [:]
}

/// A navigation-bar title that keeps the room it is given.
///
/// The iPad bookmarks sidebar is narrower than a phone's sheet, and a title
/// squeezed between the leading and trailing controls used to be clipped. A
/// marquee holds exactly the same slot and moves the text through it instead
/// of cutting it off; a title that fits stays centred and never moves.
struct MarqueeTitleText: View {
    var text: String
    var font: Font = .headline

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .headline) private var titleHeight: CGFloat = 24
    @State private var textWidth: CGFloat = 0
    @State private var started = Date()
    private static let slot: CGFloat = 176

    var body: some View {
        GeometryReader { proxy in
            let overflow = max(0, textWidth - proxy.size.width)
            if overflow > 0.5 && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let duration = max(1.4, Double(overflow) / 30)
                    let pause = 0.7
                    let cycle = 2 * (duration + pause)
                    let elapsed = max(0, context.date.timeIntervalSince(started))
                    let phase = elapsed.truncatingRemainder(dividingBy: cycle)
                    let distance = min(1, max(0, (min(phase, cycle - phase) - pause) / duration))
                    title
                        .offset(x: -overflow * CGFloat(distance))
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                }
            } else {
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .frame(maxWidth: Self.slot)
        .frame(height: titleHeight)
        .clipped()
        .background(alignment: .leading) {
            title
                .hidden()
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: MarqueeTextWidthKey.self, value: proxy.size.width)
                    }
                }
        }
        .onPreferenceChange(MarqueeTextWidthKey.self) { width in
            textWidth = width
            started = Date()
        }
        .onChange(of: text) { _, _ in started = Date() }
        .accessibilityLabel(text)
    }

    private var title: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

private struct MarqueeTextWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Editing one bookmark.
struct BookmarkEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    var node: BookmarkNode
    var onSave: (String, String?) -> Void

    @State private var title: String
    @State private var url: String

    init(node: BookmarkNode, onSave: @escaping (String, String?) -> Void) {
        self.node = node
        self.onSave = onSave
        _title = State(initialValue: node.title)
        _url = State(initialValue: node.url ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("名称", text: $title)
                }
                if !node.isFolder {
                    Section("网址") {
                        TextField("网址", text: $url)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                }
            }
            .navigationTitle(node.isFolder ? String(localized: "编辑文件夹", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale) : String(localized: "编辑书签", bundle: AppLocalization.currentBundle, locale: AppLocalization.currentLocale))
            .navigationBarTitleDisplayMode(.inline)
            .browserListSurface()
            .scrollDismissesKeyboard(.interactively)
            .browserKeyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(title, node.isFolder ? nil : url)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
