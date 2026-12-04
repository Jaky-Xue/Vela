//
//  BookmarksBarView.swift
//  Vela
//
//  The iPad layout's bookmarks bar.
//
//  It shows the toolbar root's bookmarks as a horizontal shelf. Folders are
//  flattened for the bar — the bar's job is one-tap destinations, and a
//  hierarchical menu belongs in the bookmark manager — while the leading book
//  button opens that manager.
//
//  A bookmark can be carried along the shelf with a long press and drag. The
//  order is written back to the toolbar root it came from; a bookmark inside a
//  folder can be sorted among its siblings, but the bar does not move it
//  between folders — that is the manager's job, not a sort.
//

import SwiftUI

struct BookmarksBarView: View {
    // The bookmark strip shares the page inset, so visual ink and hover can
    // change independently of its reserved height.
    @Environment(AppEnvironment.self) private var env
    @Environment(\.browserPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onNavigate: (URL) -> Void
    var onOpenManager: () -> Void
    /// The iPad top bar collapses on a downward scroll; the bookmarks strip
    /// collapses with it, so the page takes the space back.
    var isHidden: Bool = false

    /// Long-pressing a bookmark edits it in place: the bar is the one place a
    /// bookmarked site is already in reach, so renaming or fixing its address
    /// should not require opening the manager.
    @State private var editingNode: BookmarkNode?
    @State private var nodeToDelete: BookmarkNode?

    // MARK: - Dragging

    private static let dragSpace = "org.vela.browser.bookmarks-bar"

    /// The bookmark under the finger, once a long press has lifted it.
    @State private var draggingId: String?
    /// The order the shelf is showing while a bookmark is carried. Nil when
    /// the shelf is drawn straight from the store.
    @State private var dragOrder: [String]?
    /// Every visible module's frame in the shelf's own space. The shelf uses a
    /// named space on its content, so these frames do not change while the
    /// strip scrolls.
    @State private var dragFrames: [String: CGRect] = [:]
    @State private var dragOrigin: CGRect?
    @State private var dragTranslation: CGSize = .zero
    /// A long press that moved is a drag, never a tap; the release at the end
    /// of it must not open the bookmark.
    @State private var suppressTap = false

    private var rootId: String? {
        env.bookmarks.rootNodeId(for: .toolbar)
    }

    /// The leaf bookmarks the bar draws, in shelf order, with each one's parent.
    private var content: (nodes: [BookmarkNode], parents: [String: String]) {
        Self.flattened(env.bookmarks.children(of: rootId ?? ""), parentId: rootId)
    }

    private var bookmarks: [BookmarkNode] {
        let nodes = content.nodes
        guard let order = dragOrder else { return nodes }
        let byId = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let known = Set(order)
        return order.compactMap { byId[$0] } + nodes.filter { !known.contains($0.id) }
    }

    private var parentIds: [String: String] {
        content.parents
    }

    /// Whether the strip has anything to show. The shell asks this to size the
    /// page's top content inset: an empty bar must not hold a 36-point band of
    /// the page away from the glass.
    @MainActor
    static func hasVisibleBookmarks(in env: AppEnvironment) -> Bool {
        guard let rootId = env.bookmarks.rootNodeId(for: .toolbar) else { return false }
        return !flattened(env.bookmarks.children(of: rootId), parentId: rootId).nodes.isEmpty
    }

    private static func flattened(
        _ items: [BookmarkTreeItem],
        parentId: String?
    ) -> (nodes: [BookmarkNode], parents: [String: String]) {
        var nodes: [BookmarkNode] = []
        var parents: [String: String] = [:]
        append(items, parentId: parentId, nodes: &nodes, parents: &parents)
        return (nodes, parents)
    }

    private static func append(
        _ items: [BookmarkTreeItem],
        parentId: String?,
        nodes: inout [BookmarkNode],
        parents: inout [String: String]
    ) {
        for item in items {
            if item.node.isFolder {
                append(item.children, parentId: item.node.id, nodes: &nodes, parents: &parents)
            } else if item.node.url != nil {
                nodes.append(item.node)
                if let parentId { parents[item.node.id] = parentId }
            }
        }
    }

    @ViewBuilder
    var body: some View {
        if bookmarks.isEmpty {
            EmptyView()
        } else {
            bar
                .frame(height: isHidden ? 0 : 36)
                .clipped()
                .opacity(isHidden ? 0 : 1)
                .allowsHitTesting(!isHidden)
                // Bookmarks added, removed or reordered while the bar is on
                // screen settle into their new places with the same give the
                // bar itself has.
                .animation(BrowserMotion.jelly(reduceMotion), value: bookmarks.map(\.id))
                .sheet(item: $editingNode) { node in
                    BookmarkEditSheet(node: node) { title, url in
                        env.bookmarks.rename(id: node.id, title: title)
                        if let url, !url.isEmpty {
                            env.bookmarks.updateUrl(id: node.id, url: url)
                        }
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
                        if let node = nodeToDelete {
                            env.bookmarks.removeNode(id: node.id)
                        }
                        nodeToDelete = nil
                    }
                } message: {
                    Text("书签会从所有列表和设备中移除。")
                }
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            moduleButton(symbol: "book", label: "书签管理", action: onOpenManager)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(bookmarks) { node in
                        bookmarkButton(node)
                    }
                }
                .padding(.vertical, 4)
                // The shelf's own space travels with its content, so a module's
                // frame is stable while the strip scrolls and a finger position
                // in this space can be compared with it directly.
                .coordinateSpace(name: Self.dragSpace)
                .overlay(alignment: .topLeading) {
                    floatingBookmark
                }
            }
            .scrollDisabled(draggingId != nil)
            .onPreferenceChange(BookmarkBarFramesKey.self) { dragFrames = $0 }

            Spacer(minLength: 0)

            moduleButton(symbol: "chevron.right", label: "更多书签", action: onOpenManager)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
    }

    /// A fixed control as its own glass module, the shape every bookmark in
    /// the row wears.
    private func moduleButton(
        symbol: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "book" ? 12 : 10, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
                .bookmarkGlassModule()
        }
        .buttonStyle(BookmarkGlassButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }

    private func bookmarkButton(_ node: BookmarkNode) -> some View {
        HStack(spacing: 0) {
            Button {
                // The release that ended a drag is not a tap.
                if suppressTap {
                    suppressTap = false
                    return
                }
                guard draggingId == nil else { return }
                guard let url = BrowserUrlResolver.storedUrl(node.url) else { return }
                onNavigate(url)
            } label: {
                bookmarkLabel(node)
            }
            .buttonStyle(BookmarkGlassButtonStyle())
            .hoverEffect(.highlight)
            .highPriorityGesture(dragGesture(for: node))
            Menu {
                Button("编辑书签", systemImage: "pencil") {
                    editingNode = node
                }
                Button("在新标签页打开", systemImage: "plus.square.on.square") {
                    guard let url = BrowserUrlResolver.storedUrl(node.url) else { return }
                    env.tabManager.openTab(
                        url: url,
                        openSource: .shortcut,
                        activate: false
                    )
                }
                Divider()
                Button("删除书签", systemImage: "trash", role: .destructive) {
                    nodeToDelete = node
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption)
                    .frame(width: 26, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("书签操作")
        }
        // The carried copy is the only module the finger can see; the slot
        // keeps its space as a gap the other bookmarks slide around.
        .opacity(draggingId == node.id ? 0 : 1)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BookmarkBarFramesKey.self,
                    value: [node.id: proxy.frame(in: .named(Self.dragSpace))]
                )
            }
        }
        .accessibilityHint(draggingId == nil ? "长按并拖动可排序" : "")
    }

    /// One bookmark's own piece of glass, without the button. The grid draws it
    /// in its slot, and the floating copy draws the same view at the finger, so
    /// what the user carries is exactly what they lifted.
    private func bookmarkLabel(_ node: BookmarkNode) -> some View {
        HStack(spacing: 5) {
            SiteIconView(host: node.displayHost, size: 14)
            Text(node.title.isEmpty ? node.displayHost : node.title)
                .font(BrowserTypography.caption.weight(.medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .contentShape(Rectangle())
        .bookmarkGlassModule()
    }

    @ViewBuilder
    private var floatingBookmark: some View {
        if let id = draggingId,
           let node = bookmarks.first(where: { $0.id == id }),
           let frame = dragOrigin {
            bookmarkLabel(node)
                .frame(width: frame.width)
                .scaleEffect(reduceMotion ? 1 : 1.06)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                .position(
                    x: frame.midX + dragTranslation.width,
                    y: frame.midY + dragTranslation.height
                )
                .allowsHitTesting(false)
        }
    }

    // MARK: - Reordering

    /// A long press lifts one module, then a drag carries it along the shelf.
    /// The shelf rearranges itself while the module is still moving, and the
    /// order is written once, on release.
    private func dragGesture(for node: BookmarkNode) -> some Gesture {
        LongPressGesture(minimumDuration: 0.32)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.dragSpace)))
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                let dx = drag.translation.width
                let dy = drag.translation.height
                guard draggingId == node.id || dx * dx + dy * dy > 36 else { return }
                beginDragging(node)
                guard draggingId == node.id else { return }
                dragTranslation = drag.translation
                moveDragged(node, fingerX: drag.location.x)
            }
            .onEnded { _ in
                endDragging()
            }
    }

    private func beginDragging(_ node: BookmarkNode) {
        guard draggingId == nil, parentIds[node.id] != nil, let frame = dragFrames[node.id] else { return }
        dragOrigin = frame
        draggingId = node.id
        dragOrder = bookmarks.map(\.id)
        dragTranslation = .zero
        suppressTap = true
        BrowserHaptics.lightImpact()
    }

    private func moveDragged(_ node: BookmarkNode, fingerX: CGFloat) {
        guard let parent = parentIds[node.id],
              let order = dragOrder else { return }

        // The finger decides the slot. Only siblings move past each other: a
        // bookmark inside a folder stays in that folder, so the bar can sort
        // but cannot silently restructure the tree.
        var siblings = order.filter { $0 != node.id && parentIds[$0] == parent }
        let insertion = siblings.firstIndex {
            (dragFrames[$0]?.midX ?? .greatestFiniteMagnitude) > fingerX
        } ?? siblings.count
        siblings.insert(node.id, at: insertion)
        var reordered = siblings.makeIterator()
        let next = order.map { id in
            parentIds[id] == parent ? (reordered.next() ?? id) : id
        }
        guard next != order else { return }
        BrowserHaptics.selection()
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            dragOrder = next
        }
    }

    private func endDragging() {
        guard let id = draggingId else { return }
        if let parent = parentIds[id], let order = dragOrder {
            // The shelf draws only bookmarks, but the folder can also hold
            // folders. Rewrite the parent's whole child list: the visible
            // bookmarks take their new order and every folder keeps the slot
            // it had, so no two siblings end up on the same position.
            let full = env.bookmarks.children(of: parent)
            let leafIds = Set(full.filter { $0.node.url != nil }.map(\.node.id))
            var remaining = order.filter { parentIds[$0] == parent && leafIds.contains($0) }
            // A bookmark that appeared while the drag was in flight is not in
            // the drag order yet; it keeps its place at the end.
            let newLeaves = full
                .filter { $0.node.url != nil && !remaining.contains($0.node.id) }
                .map(\.node.id)
            remaining.append(contentsOf: newLeaves)
            var ids: [String] = []
            for item in full {
                if item.node.url != nil {
                    if remaining.isEmpty { continue }
                    ids.append(remaining.removeFirst())
                } else {
                    ids.append(item.node.id)
                }
            }
            ids.append(contentsOf: remaining)
            if ids != full.map(\.id) {
                env.bookmarks.reorder(parentNodeId: parent, orderedChildIds: ids)
            }
        }
        withAnimation(BrowserMotion.tileDrag(reduceMotion)) {
            draggingId = nil
            dragOrder = nil
            dragOrigin = nil
            dragTranslation = .zero
        }
        // The module is back in its slot as soon as the animation starts; a tap
        // a moment later should open it, but the release that ended the drag
        // must not.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            suppressTap = false
        }
    }
}

/// Every visible module's frame in the shelf's own coordinate space.
private struct BookmarkBarFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// The press feedback for a bookmark module: the jelly gives under the finger
/// and springs back, with a highlight laid over its glass the way a Safari
/// bookmark lights up. A tap that only navigates afterwards leaves the row
/// feeling dead until the page arrives; the jelly is what says it was hit.
struct BookmarkGlassButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browserPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.controlFill.opacity(configuration.isPressed ? 0.45 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 1.06 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(BrowserMotion.jellyPress(reduceMotion), value: configuration.isPressed)
    }
}

private extension View {
    /// One bookmark's own piece of glass.
    ///
    /// The row is a shelf of separate jelly modules rather than one continuous
    /// strip: each bookmark carries the same material, the same light and the
    /// same shadow as the toolbar's pills above it, and the page shows through
    /// the gaps between them.
    func bookmarkGlassModule() -> some View {
        browserFloatingChrome(
            radius: 14,
            material: .thinMaterial,
            tintStrength: 0.2,
            elevation: BrowserElevation(radius: 10, y: 4, opacity: 0.08),
            interactive: false
        )
        .luminousSheen(shape: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
